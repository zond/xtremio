// `node --test` from functions/: `tmdb.js` against a Firestore and a TMDB
// that live in this file. Nothing here needs node_modules.
//
// `fixtures/tmdb-movie.json` is an invented film in TMDB's shape, and
// `fixtures/tmdb-person.json` an invented person with `combined_credits`
// and `external_ids` appended. Both shapes were checked against TMDB's
// live answers on 2026-12-15. Real answers are not kept here: TMDB's
// terms allow nothing of its content to be stored past six months.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const {
  titleFor,
  titleAnswer,
  personAnswer,
  personOf,
  recordOf,
  creditsOf,
  credentials,
  MAX_AGE_DAYS,
  SETTLED_DAYS,
  RECENT_DAYS,
  UNKNOWN_DAYS,
  RETRY_MINUTES,
  PEOPLE,
  LIVING_DAYS,
  LATE_DAYS,
  PARTIAL_HOURS,
  PAIR_DAYS,
  PAIR_NONE_DAYS,
  TITLES,
  IN_FLIGHT,
  TRANSLATE_SECONDS,
  PASSES,
  BATCH,
  CAPS,
} = require('../tmdb');

const fixture = (name) =>
  fs.readFileSync(path.join(__dirname, 'fixtures', name), 'utf8');
const MOVIE = JSON.parse(fixture('tmdb-movie.json'));
const PERSON = JSON.parse(fixture('tmdb-person.json'));

// A v4 read access token is a JWT: three dotted parts.
const TOKEN = 'eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiJ0aGUtdG9rZW4ifQ.c2VjcmV0LXNpZw';
const V3_KEY = '0123456789abcdef0123456789abcdef';
const ID = 'tt9900001';
const DAY = 24 * 60 * 60 * 1000;
const START = Date.UTC(2026, 11, 15, 12);

/** A series in TMDB's shape: `aggregate_credits`, keywords in `results`. */
const SERIES = {
  id: 770001,
  name: 'Night Ferry',
  original_language: 'sv',
  overview: 'A ferry crew keeps a secret across one long winter.',
  first_air_date: '2026-09-01',
  episode_run_time: [52],
  genres: [{id: 18, name: 'Drama'}],
  spoken_languages: [{english_name: 'Swedish', iso_639_1: 'sv'}],
  production_countries: [{iso_3166_1: 'SE', name: 'Sweden'}],
  created_by: [{id: 31, name: 'Karin Maker'}],
  aggregate_credits: {
    cast: [
      {id: 42, name: 'Guest Star', order: 9, total_episode_count: 1,
        profile_path: null,
        roles: [{character: 'Passenger', episode_count: 1}]},
      {id: 41, name: 'Lead Actor', order: 0, total_episode_count: 8,
        profile_path: '/lead.jpg',
        roles: [
          {character: 'Young Captain', episode_count: 2},
          {character: 'The Captain', episode_count: 6},
        ]},
    ],
    crew: [
      {id: 51, name: 'Staff Writer', department: 'Writing',
        total_episode_count: 3, profile_path: null,
        jobs: [{job: 'Writer', episode_count: 3}]},
      {id: 31, name: 'Karin Maker', department: 'Writing',
        total_episode_count: 8, profile_path: '/karin.jpg',
        jobs: [{job: 'Story Editor', episode_count: 1},
          {job: 'Writer', episode_count: 8}]},
      {id: 52, name: 'Episode Director', department: 'Directing',
        total_episode_count: 4, profile_path: null,
        jobs: [{job: 'Director', episode_count: 4}]},
    ],
  },
  keywords: {results: [{id: 1, name: 'ferry'}, {id: 2, name: 'winter'}]},
  external_ids: {imdb_id: 'tt7700001'},
};

/** A Firestore in memory, with what `tmdb.js` uses of it. */
function fakeDb() {
  const docs = new Map();
  const doc = (name, id) => ({
    path: `${name}/${id}`,
    async get() {
      const p = `${name}/${id}`;
      return {exists: docs.has(p), data: () => structuredClone(docs.get(p))};
    },
    async set(data) {
      docs.set(`${name}/${id}`, structuredClone(data));
    },
  });
  const db = {
    docs,
    batches: [],
    collection: (name) => ({doc: (id) => doc(name, id)}),
    getAll: async (...refs) => Promise.all(refs.map((ref) => ref.get())),
    batch: () => {
      const writes = [];
      return {
        set: (ref, data) => writes.push([ref, data]),
        async commit() {
          // Firestore refuses a batch of more than 500 writes.
          if (writes.length > 500) throw new Error('batch too large');
          db.batches.push(writes.length);
          for (const [ref, data] of writes) await ref.set(data);
        },
      };
    },
    runTransaction: async (fn) => fn({
      get: (ref) => ref.get(),
      set: (ref, data) => docs.set(ref.path, structuredClone(data)),
    }),
  };
  return db;
}

function response(status, body) {
  return {status, ok: status >= 200 && status < 300, json: async () => body};
}

/** Deps whose TMDB answers [routes]: a path prefix to a response or an
 * Error to throw. Every request is kept in `calls`. */
function deps(routes, db = fakeDb()) {
  const clock = {t: START};
  const d = {
    db,
    clock,
    calls: [],
    now: () => clock.t,
    fetch: async (url, init) => {
      d.calls.push({url, init});
      const at = url.slice('https://api.themoviedb.org/3/'.length);
      const hit = Object.keys(routes).find((prefix) => at.startsWith(prefix));
      let answer = hit ? routes[hit] : response(404, {});
      if (typeof answer === 'function') answer = await answer(at, d);
      if (answer instanceof Error) throw answer;
      return answer;
    },
  };
  return d;
}

const FILM_ROUTES = {
  'find/': response(200, {movie_results: [{id: 990001}], tv_results: []}),
  'movie/990001': response(200, MOVIE),
};
const SERIES_ROUTES = {
  'find/': response(200, {movie_results: [], tv_results: [{id: 770001}]}),
  'tv/770001': response(200, SERIES),
};

async function quietly(fn) {
  const lines = [];
  const [log, warn] = [console.log, console.warn];
  console.log = console.warn = (...args) => lines.push(args.join(' '));
  try {
    await fn();
  } finally {
    console.log = log;
    console.warn = warn;
  }
  return lines;
}

test('a film is found by its IMDb id and fetched in one request', async () => {
  const d = deps(FILM_ROUTES);
  const record = await titleFor(d, TOKEN, 'movie', ID);
  assert.equal(record.tmdbId, 990001);
  assert.equal(record.kind, 'film');
  assert.deepEqual(d.calls.map((c) => c.url), [
    `https://api.themoviedb.org/3/find/${ID}?external_source=imdb_id`,
    'https://api.themoviedb.org/3/movie/990001?append_to_response=' +
      'credits%2Ckeywords%2Cexternal_ids',
  ]);
});

test('a series is asked for as TMDB shapes a series', async () => {
  const d = deps(SERIES_ROUTES);
  const record = await titleFor(d, TOKEN, 'series', 'tt7700001');
  assert.equal(d.calls[1].url, 'https://api.themoviedb.org/3/tv/770001' +
    '?append_to_response=aggregate_credits%2Ckeywords%2Cexternal_ids');
  assert.equal(record.kind, 'series');
  assert.equal(record.runtime, 52);
  assert.deepEqual(record.creators, ['Karin Maker']);
  assert.deepEqual(record.cast.map((p) => p.name),
      ['Lead Actor', 'Guest Star']);
});

test('a film id is not answered with a series of the same id', async () => {
  const d = deps(SERIES_ROUTES);
  assert.equal(await titleFor(d, TOKEN, 'movie', 'tt7700001'), null);
  assert.equal(d.calls.length, 1, 'nothing fetched for it');
});

test('cast and crew carry person id, name, role and photo', () => {
  const film = creditsOf(recordOf('movie', MOVIE));
  assert.deepEqual(film.cast[0], {id: 12, name: 'First Billed',
    character: 'Marta', photo: '/first.jpg'});
  assert.deepEqual(film.cast.map((c) => c.name).slice(0, 3),
      ['First Billed', 'Second Billed', 'Third Billed']);
  assert.deepEqual(film.crew[0], {id: 22, name: 'Ola Director',
    job: 'Director', department: 'Directing', photo: '/ola.jpg'});
  // The jobs a viewer looks for come first, then other directing credits.
  assert.deepEqual(film.crew.map((c) => c.job), ['Director', 'Screenplay',
    'Screenplay', 'Story', 'Original Music Composer', 'Second Unit Director']);

  const series = creditsOf(recordOf('series', SERIES));
  assert.deepEqual(series.cast[0], {id: 41, name: 'Lead Actor',
    character: 'The Captain', photo: '/lead.jpg', episodes: 8});
  assert.deepEqual(series.crew.map((c) => [c.name, c.job, c.episodes]), [
    ['Episode Director', 'Director', 4],
    ['Karin Maker', 'Writer', 8],
    ['Staff Writer', 'Writer', 3],
  ]);
  assert.deepEqual(creditsOf(null), {cast: [], crew: []});
});

test('a title TMDB does not know is null, and is not asked about again '
    + 'for a while', async () => {
  const d = deps({'find/': response(200, {movie_results: [], tv_results: []})});
  assert.equal(await titleFor(d, TOKEN, 'movie', ID), null);
  assert.equal(await titleFor(d, TOKEN, 'movie', ID), null);
  assert.equal(d.calls.length, 1);
  d.clock.t += UNKNOWN_DAYS * DAY + 1;
  assert.equal(await titleFor(d, TOKEN, 'movie', ID), null);
  assert.equal(d.calls.length, 2);
});

test('a settled title is kept for months, a recent one for days',
    async () => {
      const film = deps(FILM_ROUTES);
      await titleFor(film, TOKEN, 'movie', ID);
      film.clock.t += SETTLED_DAYS * DAY - 1;
      await titleFor(film, TOKEN, 'movie', ID);
      assert.equal(film.calls.length, 2, 'still fresh');
      film.clock.t += 2;
      await titleFor(film, TOKEN, 'movie', ID);
      assert.equal(film.calls.length, 3, 'fetched again, the id remembered');
      assert.match(film.calls[2].url, /\/movie\/990001\?/);

      const series = deps(SERIES_ROUTES);
      await titleFor(series, TOKEN, 'series', 'tt7700001');
      series.clock.t += RECENT_DAYS * DAY - 1;
      await titleFor(series, TOKEN, 'series', 'tt7700001');
      assert.equal(series.calls.length, 2);
      series.clock.t += 2;
      await titleFor(series, TOKEN, 'series', 'tt7700001');
      assert.equal(series.calls.length, 3);
    });

test('no lifetime is longer than TMDB\'s terms allow', () => {
  assert.ok(MAX_AGE_DAYS <= 183);
  assert.ok(SETTLED_DAYS <= MAX_AGE_DAYS);
  assert.ok(RECENT_DAYS < SETTLED_DAYS);
});

test('a failed fetch serves what is stored and holds the title back',
    async () => {
      const db = fakeDb();
      await titleFor(deps(FILM_ROUTES, db), TOKEN, 'movie', ID);
      const d = deps({'movie/': response(503, {})}, db);
      d.clock.t += SETTLED_DAYS * DAY + 1;
      const lines = await quietly(async () => {
        const record = await titleFor(d, TOKEN, 'movie', ID);
        assert.equal(record.title, 'The Salt Road');
        await titleFor(d, TOKEN, 'movie', ID);
      });
      assert.equal(d.calls.length, 1, 'held back after the failure');
      assert.deepEqual(lines, [`tmdb movie ${ID}: TMDB answered 503`]);
      d.clock.t += RETRY_MINUTES * 60 * 1000 + 1;
      await quietly(() => titleFor(d, TOKEN, 'movie', ID));
      assert.equal(d.calls.length, 2);
    });

test('a failed fetch with nothing stored is refused, and held back',
    async () => {
      const d = deps({'find/': response(500, {})});
      await quietly(async () => {
        await assert.rejects(titleFor(d, TOKEN, 'movie', ID),
            {status: 502, message: 'TMDB answered 500'});
        await assert.rejects(titleFor(d, TOKEN, 'movie', ID),
            {status: 502, message: 'TMDB held back'});
      });
      assert.equal(d.calls.length, 1);
    });

test('nothing older than six months is served, even when TMDB is down',
    async () => {
      const db = fakeDb();
      await titleFor(deps(FILM_ROUTES, db), TOKEN, 'movie', ID);
      const d = deps({'movie/': response(503, {}),
        'find/': response(503, {})}, db);
      d.clock.t += MAX_AGE_DAYS * DAY + 1;
      await quietly(() => assert.rejects(titleFor(d, TOKEN, 'movie', ID),
          {status: 502}));
      assert.equal(db.docs.get(`tmdb/movie_${ID}`).record, undefined,
          'and it is no longer stored');
    });

test('only a Cinemeta movie or series id is looked up', async () => {
  const d = deps(FILM_ROUTES);
  for (const [type, id] of [['person', ID], ['movie', 'tt1/../x'],
    ['movie', '990001'], ['__proto__', ID]]) {
    await assert.rejects(titleFor(d, TOKEN, type, id), {status: 400});
  }
  assert.equal(d.calls.length, 0);
});

test('a read access token goes in the header, never in the URL',
    async () => {
      const d = deps(FILM_ROUTES);
      await titleFor(d, TOKEN, 'movie', ID);
      for (const call of d.calls) {
        assert.equal(call.init.headers.Authorization, `Bearer ${TOKEN}`);
        assert.ok(!call.url.includes(TOKEN), call.url);
        assert.ok(!call.url.includes('api_key'), call.url);
      }
    });

test('a v3 key goes in the query, as TMDB takes it, and in no header', () => {
  assert.deepEqual(credentials(V3_KEY),
      {headers: {}, query: `api_key=${V3_KEY}`});
  assert.deepEqual(credentials(` ${TOKEN}\n`),
      {headers: {Authorization: `Bearer ${TOKEN}`}, query: ''});
  assert.throws(() => credentials(''), {status: 500});
});

test('neither kind of key reaches a log line or an error', async () => {
  for (const key of [TOKEN, V3_KEY]) {
    // A fetch error that quotes the whole request, as undici's cause can.
    const leak = (url) => new TypeError(`fetch failed ${url} Bearer ${key}`);
    const d = deps({});
    d.fetch = async (url) => {
      throw leak(url);
    };
    const errors = [];
    const lines = await quietly(async () => {
      await titleFor(d, key, 'movie', ID).catch((e) => errors.push(e));
      const bad = deps({'find/': response(401, {status_message: key})});
      await titleFor(bad, key, 'movie', 'tt2').catch((e) => errors.push(e));
    });
    assert.equal(errors.length, 2);
    assert.ok(lines.length >= 2);
    for (const text of [...lines, ...errors.map((e) => e.message)]) {
      assert.ok(!text.includes(key), text);
      assert.ok(!text.includes('api_key'), text);
    }
    assert.equal(errors[0].message, 'TMDB unreachable (TypeError)');
  }
});

// --- titleAnswer: currency, adult titles, the crew cut, the day's count -----

test('an answer says whether it is current, and when it was fetched',
    async () => {
      const db = fakeDb();
      const first = await titleAnswer(deps(FILM_ROUTES, db), TOKEN, 'movie', ID);
      assert.equal(first.fresh, true);
      assert.equal(first.fetchedAt, START);
      assert.equal(first.record.title, 'The Salt Road');
      const stored = await titleAnswer(deps({}, db), TOKEN, 'movie', ID);
      assert.equal(stored.fresh, true, 'from the store, and still current');
      const d = deps({'movie/': response(503, {})}, db);
      d.clock.t += SETTLED_DAYS * DAY + 1;
      await quietly(async () => {
        const old = await titleAnswer(d, TOKEN, 'movie', ID);
        assert.equal(old.fresh, false, 'TMDB failed: the stored one, not current');
        assert.equal(old.fetchedAt, START);
        assert.equal(old.record.title, 'The Salt Road');
        const held = await titleAnswer(d, TOKEN, 'movie', ID);
        assert.equal(held.fresh, false, 'held back: still not current');
      });
    });

test('a title TMDB flags adult is answered as one it does not know',
    async () => {
      const d = deps({
        'find/': FILM_ROUTES['find/'],
        'movie/990001': response(200, {...MOVIE, adult: true}),
      });
      assert.equal(await titleFor(d, TOKEN, 'movie', ID), null);
      assert.equal(d.db.docs.get(`tmdb/movie_${ID}`).record, null);
    });

test('a crew too large to keep loses its tail, not its heads of department',
    () => {
      const extra = Array.from({length: PEOPLE + 20}, (_, i) => ({
        id: 5000 + i, name: `Driver ${i}`, job: 'Driver',
        department: 'Crew', profile_path: null,
      }));
      const late = [
        {id: 7001, name: 'Dana Photo', job: 'Director of Photography',
          department: 'Camera', profile_path: null},
        {id: 7002, name: 'Edit Cutter', job: 'Editor',
          department: 'Editing', profile_path: null},
        {id: 7003, name: 'Pat Producer', job: 'Producer',
          department: 'Production', profile_path: null},
      ];
      const record = recordOf('movie', {...MOVIE,
        credits: {cast: [], crew: [...extra, ...MOVIE.credits.crew, ...late]}});
      assert.equal(record.crew.length, PEOPLE);
      assert.deepEqual(record.crew.slice(0, 8).map((c) => c.job), [
        'Director', 'Screenplay', 'Screenplay', 'Story', 'Producer',
        'Director of Photography', 'Original Music Composer', 'Editor']);
      // After the named jobs: other directing credits, then the rest.
      assert.equal(record.crew[8].job, 'Second Unit Director');
      assert.equal(record.crew[9].job, 'Driver');
    });

test('a day\'s first fetches of titles are counted, and stop at the cap',
    async () => {
      const db = fakeDb();
      const d = deps(FILM_ROUTES, db);
      d.caps = {titles: 2};
      await titleFor(d, TOKEN, 'movie', ID);
      await titleFor(d, TOKEN, 'movie', ID);
      assert.deepEqual(db.docs.get('tmdbAsks/2026-12-15'), {titles: 1},
          'a stored answer costs nothing');
      await titleFor(d, TOKEN, 'movie', 'tt2');
      const calls = d.calls.length;
      await assert.rejects(titleFor(d, TOKEN, 'movie', 'tt3'),
          {status: 503, message: 'no more titles today'});
      assert.equal(d.calls.length, calls, 'TMDB is not asked past the cap');
      assert.equal(db.docs.has('tmdb/movie_tt3'), false,
          'and the title is not held back for it');
      // What is stored is still served past the cap, as not current.
      d.clock.t += RECENT_DAYS * DAY - 60 * 1000;
      const old = deps(FILM_ROUTES, db);
      old.caps = {titles: 0};
      old.clock.t = START + (SETTLED_DAYS + 1) * DAY;
      const answer = await titleAnswer(old, TOKEN, 'movie', ID);
      assert.equal(answer.fresh, false);
      assert.equal(answer.record.title, 'The Salt Road');
      assert.equal(old.calls.length, 0);
      // The next day has its own count.
      d.clock.t = START + DAY;
      await titleFor(d, TOKEN, 'movie', 'tt3');
      assert.deepEqual(db.docs.get('tmdbAsks/2026-12-16'), {titles: 1});
    });

test('the caps are what the file says', () => {
  assert.deepEqual(CAPS, {titles: 5000, people: 2000, pairs: 150000});
});

// --- A person ---------------------------------------------------------------

/** The IMDb id TMDB gives each title of the fixture person. */
const IDS = {
  'movie/990001': 'tt9900001',
  'tv/770001': 'tt7700001',
  'tv/770002': 'tt7700002',
  'movie/990002': 'tt9900002',
  'movie/990004': null,
  'movie/990005': 'tt9900005',
  'movie/990006': 'tt9900006',
};

/** TMDB answering for [person], and `external_ids` from [ids]. */
function personRoutes(person = PERSON, ids = IDS) {
  const routes = {[`person/${person.id}`]: response(200, person)};
  const idsOf = (at) => {
    const m = /^(movie|tv)\/(\d+)\/external_ids/.exec(at);
    const k = m && `${m[1]}/${m[2]}`;
    if (!k || !Object.hasOwn(ids, k)) return response(404, {});
    const answer = ids[k];
    if (typeof answer === 'function') return answer();
    return response(200, {id: Number(m[2]), imdb_id: answer});
  };
  routes['movie/'] = idsOf;
  routes['tv/'] = idsOf;
  return routes;
}

/** A person with [n] films, `movie/1`..`movie/n`, the first the best known. */
function prolific(n, id = 4402) {
  return {
    ...PERSON,
    id,
    combined_credits: {
      crew: [],
      cast: Array.from({length: n}, (_, i) => ({
        adult: false, genre_ids: [], id: i + 1, title: `Film ${i + 1}`,
        poster_path: null, release_date: '2001-01-01', popularity: 1,
        vote_count: n - i, character: 'Extra', media_type: 'movie',
      })),
    },
  };
}
const filmIds = (n) => Object.fromEntries(Array.from({length: n},
    (_, i) => [`movie/${i + 1}`, `tt${1000 + i}`]));
const translated = (record) =>
  record.titles.filter((t) => t.imdb !== undefined).length;

test('a person is one title each, with what they did there', () => {
  const person = personOf(PERSON);
  assert.deepEqual({...person, titles: undefined}, {
    id: 4401,
    name: 'Ola Director',
    known: 'Directing',
    photo: '/ola.jpg',
    born: '1970-02-03',
    died: null,
    birthplace: 'Visby, Sweden',
    biography: PERSON.biography,
    imdb: 'nm9900022',
    titles: undefined,
  });
  // The best known first; the adult title is not there at all.
  assert.deepEqual(person.titles.map((t) => `${t.media}/${t.tmdbId}`), [
    'movie/990001', 'movie/990005', 'tv/770001', 'tv/770002',
    'movie/990002', 'movie/990006', 'movie/990004']);
  assert.deepEqual(person.titles[0], {
    media: 'movie',
    tmdbId: 990001,
    name: 'The Salt Road',
    date: '2019-03-01',
    poster: '/salt.jpg',
    votes: 900,
    popularity: 9.5,
    factual: false,
    cast: [{character: 'The Ferryman'}],
    crew: [
      {department: 'Directing', job: 'Director'},
      {department: 'Writing', job: 'Screenplay'},
      {department: 'Writing', job: 'Story'},
    ],
  });
  const ferry = person.titles[2];
  assert.equal(ferry.name, 'Night Ferry');
  assert.equal(ferry.date, '2026-09-01');
  assert.deepEqual(ferry.cast, [
    {character: 'Harbour Master', episodes: 2},
    {character: 'Radio Voice (voice)', episodes: 1},
  ]);
  assert.deepEqual(ferry.crew, [
    {department: 'Creator', job: 'Creator'},
    {department: 'Production', job: 'Executive Producer', episodes: 8},
  ]);
  // A talk show and a documentary are marked; a date TMDB left empty and
  // a missing character are null.
  assert.deepEqual(person.titles.map((t) => t.factual),
      [false, false, false, true, true, false, false]);
  assert.equal(person.titles[6].date, null);
  assert.deepEqual(person.titles[4].cast, [{character: null}]);
  for (const t of person.titles) assert.ok(!('imdb' in t));
});

test('a person\'s own ids and dates are kept only in their proper form',
    () => {
      const odd = personOf({...PERSON, birthday: '1970', deathday: 'unknown',
        imdb_id: 'tt1', external_ids: {imdb_id: 'https://x.example/nm1'},
        known_for_department: '', place_of_birth: null, profile_path: null});
      assert.equal(odd.born, null);
      assert.equal(odd.died, null);
      assert.equal(odd.imdb, null);
      assert.equal(odd.known, null);
      assert.equal(odd.birthplace, null);
      assert.equal(odd.photo, null);
      // With no `external_ids`, the person's own `imdb_id` is read.
      assert.equal(personOf({...PERSON, external_ids: undefined}).imdb,
          'nm9900022');
      // A title with no name, an id that is no number, or a kind that is
      // neither a film nor a series, is not a title.
      const cast = [
        {id: 1, title: ' ', media_type: 'movie', character: 'A'},
        {id: '2', title: 'Two', media_type: 'movie', character: 'A'},
        {id: 3, title: 'Three', media_type: 'person', character: 'A'},
        {id: 4, title: 'Four', media_type: 'movie', character: 'A'},
      ];
      assert.deepEqual(
          personOf({...PERSON, combined_credits: {cast, crew: []}})
              .titles.map((t) => t.name),
          ['Four']);
    });

test('only the best known titles of a very long list are kept', () => {
  const person = personOf(prolific(TITLES + 30));
  assert.equal(person.titles.length, TITLES);
  assert.equal(person.titles[0].name, 'Film 1');
  assert.equal(person.titles[TITLES - 1].name, `Film ${TITLES}`);
  // Equal votes: the more popular first.
  const tied = prolific(2);
  tied.combined_credits.cast.forEach((c, i) => {
    c.vote_count = 5;
    c.popularity = i;
  });
  assert.deepEqual(personOf(tied).titles.map((t) => t.name),
      ['Film 2', 'Film 1']);
});

test('a person is fetched in one request, then one request a title',
    async () => {
      const d = deps(personRoutes());
      const answer = await personAnswer(d, TOKEN, '4401');
      assert.equal(answer.fresh, true);
      assert.equal(answer.partial, false);
      assert.equal(answer.fetchedAt, START);
      assert.equal(d.calls[0].url, 'https://api.themoviedb.org/3/person/4401' +
        '?append_to_response=combined_credits%2Cexternal_ids');
      assert.deepEqual(d.calls.slice(1).map((c) => c.url).sort(), [
        'movie/990001', 'movie/990002', 'movie/990004', 'movie/990005',
        'movie/990006', 'tv/770001', 'tv/770002',
      ].map((t) => `https://api.themoviedb.org/3/${t}/external_ids?`));
      for (const call of d.calls) {
        assert.equal(call.init.headers.Authorization, `Bearer ${TOKEN}`);
      }
      assert.deepEqual(
          Object.fromEntries(answer.record.titles
              .map((t) => [`${t.media}/${t.tmdbId}`, t.imdb])),
          IDS);
      // Asked again: from the store.
      const again = await personAnswer(d, TOKEN, '4401');
      assert.equal(d.calls.length, 8);
      assert.deepEqual(again, answer);
    });

test('a title\'s IMDb id is paid for once, whoever it is listed for',
    async () => {
      const db = fakeDb();
      await personAnswer(deps(personRoutes(), db), TOKEN, '4401');
      assert.deepEqual(db.docs.get('tmdbPairs/movie_990001'),
          {imdb: 'tt9900001', at: START});
      assert.deepEqual(db.docs.get('tmdbPairs/movie_990004'),
          {imdb: null, at: START});
      assert.deepEqual(db.docs.get('tmdbAsks/2026-12-15'),
          {people: 1, pairs: 7});
      // Somebody else in two of the same titles, and one new one.
      const other = {...PERSON, id: 4403, combined_credits: {crew: [], cast: [
        ...PERSON.combined_credits.cast.slice(0, 2),
        {adult: false, id: 990009, title: 'Another', media_type: 'movie',
          release_date: '2000-01-01', vote_count: 1, character: 'A'},
      ]}};
      const d = deps(personRoutes(other, {...IDS, 'movie/990009': 'tt9900009'}),
          db);
      const answer = await personAnswer(d, TOKEN, '4403');
      assert.deepEqual(d.calls.map((c) => c.url.split('/3/')[1]), [
        'person/4403?append_to_response=combined_credits%2Cexternal_ids',
        'movie/990009/external_ids?',
      ]);
      assert.deepEqual(answer.record.titles.map((t) => t.imdb).sort(),
          ['tt7700001', 'tt9900001', 'tt9900009']);
      assert.deepEqual(db.docs.get('tmdbAsks/2026-12-15'),
          {people: 2, pairs: 8});
    });

test('a stored IMDb id is used for six months less a day, and "none" for '
    + 'two weeks', async () => {
  const db = fakeDb();
  const one = (n) => ({...PERSON, id: n, deathday: null, combined_credits: {
    crew: [], cast: [PERSON.combined_credits.cast[0],
      PERSON.combined_credits.cast[6]]}});
  await personAnswer(deps(personRoutes(one(1)), db), TOKEN, '1');
  const asked = async (n, after) => {
    const d = deps(personRoutes(one(n)), db);
    d.clock.t = START + after;
    await personAnswer(d, TOKEN, String(n));
    return d.calls.slice(1).map((c) => c.url.split('/3/')[1]);
  };
  assert.deepEqual(await asked(2, PAIR_NONE_DAYS * DAY - 1), []);
  assert.deepEqual(await asked(3, PAIR_NONE_DAYS * DAY + 1),
      ['movie/990004/external_ids?']);
  // By now "none" has been asked for again; the id itself still stands.
  assert.deepEqual(await asked(4, PAIR_DAYS * DAY - 1),
      ['movie/990004/external_ids?']);
  assert.deepEqual(await asked(5, PAIR_DAYS * DAY + 1),
      ['movie/990001/external_ids?']);
  assert.ok(PAIR_DAYS < MAX_AGE_DAYS);
  assert.ok(PAIR_NONE_DAYS < PAIR_DAYS);
});

test('an IMDb id that is not one is "none", from TMDB or from the store',
    async () => {
      const db = fakeDb();
      const d = deps(personRoutes(PERSON,
          {...IDS, 'movie/990001': 'tt1/../x', 'tv/770001': ''}), db);
      const answer = await personAnswer(d, TOKEN, '4401');
      const by = Object.fromEntries(answer.record.titles
          .map((t) => [`${t.media}/${t.tmdbId}`, t.imdb]));
      assert.equal(by['movie/990001'], null);
      assert.equal(by['tv/770001'], null);
      assert.deepEqual(db.docs.get('tmdbPairs/movie_990001'),
          {imdb: null, at: START});
      // A stored pair somebody tampered with is not passed on either.
      db.docs.set('tmdbPairs/movie_990009', {imdb: '<script>', at: START});
      const other = {...PERSON, id: 4403, combined_credits: {crew: [], cast: [
        {adult: false, id: 990009, title: 'Another', media_type: 'movie',
          release_date: '2000-01-01', vote_count: 1, character: 'A'}]}};
      const second = await personAnswer(deps(personRoutes(other, {}), db),
          TOKEN, '4403');
      assert.equal(second.record.titles[0].imdb, null);
    });

test('when the time for translating runs out the answer is partial, and '
    + 'the next ask goes on from there', async () => {
  const n = 60;
  const db = fakeDb();
  const d = deps(personRoutes(prolific(n), filmIds(n)), db);
  // Every translation takes a second of the clock: IN_FLIGHT a second.
  const routes = personRoutes(prolific(n), filmIds(n));
  let asked = 0;
  d.fetch = async (url, init) => {
    d.calls.push({url, init});
    const at = url.slice('https://api.themoviedb.org/3/'.length);
    if (at.startsWith('person/')) return routes['person/4402'];
    if (++asked % IN_FLIGHT === 0) d.clock.t += 5000;
    return routes['movie/'](at);
  };
  const first = await personAnswer(d, TOKEN, '4402');
  assert.equal(first.partial, true);
  assert.equal(first.fresh, true);
  // Two rounds fit in TRANSLATE_SECONDS (8) at five seconds a round.
  assert.equal(translated(first.record), 2 * IN_FLIGHT);
  // The best known were translated first.
  assert.deepEqual(first.record.titles.slice(0, 2).map((t) => t.imdb),
      ['tt1000', 'tt1001']);
  assert.equal(first.record.titles[n - 1].imdb, undefined);
  assert.ok(!('imdb' in db.docs.get('tmdbPeople/4402').record.titles[n - 1]),
      'nothing undefined is stored');
  assert.equal(TRANSLATE_SECONDS, 8);

  const before = d.calls.length;
  const read = [];
  const getAll = db.getAll;
  db.getAll = (...refs) => {
    read.push(refs.length);
    return getAll(...refs);
  };
  const second = await personAnswer(d, TOKEN, '4402');
  assert.deepEqual(read, [n - 2 * IN_FLIGHT],
      'only the untranslated titles are looked up in the store');
  assert.equal(second.partial, false);
  assert.equal(translated(second.record), n);
  assert.equal(d.calls.length - before, n - 2 * IN_FLIGHT,
      'only the rest was asked for, and the list not fetched again');
  assert.equal(second.fetchedAt, first.fetchedAt);
  assert.deepEqual(db.docs.get('tmdbAsks/2026-12-15'),
      {people: 1, pairs: n + n - 2 * IN_FLIGHT},
      'allowance is taken for what is about to be asked');
});

test('no more than IN_FLIGHT translations are in flight at once', async () => {
  const n = 3 * IN_FLIGHT;
  const d = deps(personRoutes(prolific(n), filmIds(n)));
  const routes = personRoutes(prolific(n), filmIds(n));
  let flying = 0;
  let most = 0;
  d.fetch = async (url) => {
    const at = url.slice('https://api.themoviedb.org/3/'.length);
    if (at.startsWith('person/')) return routes['person/4402'];
    most = Math.max(most, ++flying);
    await new Promise((resolve) => setImmediate(resolve));
    flying--;
    return routes['movie/'](at);
  };
  const answer = await personAnswer(d, TOKEN, '4402');
  assert.equal(translated(answer.record), n);
  assert.equal(most, IN_FLIGHT);
  assert.equal(IN_FLIGHT, 20);
});

test('a long list is written in batches Firestore accepts', async () => {
  const n = TITLES;
  const db = fakeDb();
  const d = deps(personRoutes(prolific(n), filmIds(n)), db);
  const answer = await personAnswer(d, TOKEN, '4402');
  assert.equal(translated(answer.record), n);
  assert.equal(db.batches.reduce((a, b) => a + b, 0), n);
  assert.ok(BATCH < 500);
  assert.ok(db.batches.every((size) => size <= BATCH), `${db.batches}`);
  assert.equal(db.docs.get(`tmdbPairs/movie_${n}`).imdb, `tt${1000 + n - 1}`);
});

test('a partial list is worked from for a day, then fetched again',
    async () => {
      const db = fakeDb();
      const slow = deps(personRoutes(), db);
      slow.translateSeconds = 0;
      const first = await personAnswer(slow, TOKEN, '4401');
      assert.equal(first.partial, true);
      assert.equal(translated(first.record), 0);
      const lists = (d) => d.calls
          .filter((c) => c.url.includes('/person/')).length;
      slow.clock.t += PARTIAL_HOURS * 60 * 60 * 1000 - 1;
      await personAnswer(slow, TOKEN, '4401');
      assert.equal(lists(slow), 1);
      // Past the day with no allowance left: the stored list, said to be
      // neither current nor whole.
      slow.clock.t += 2;
      slow.caps = {people: 0};
      const held = await personAnswer(slow, TOKEN, '4401');
      assert.equal(held.fresh, false);
      assert.equal(held.partial, true);
      assert.equal(lists(slow), 1);
      slow.caps = undefined;
      await personAnswer(slow, TOKEN, '4401');
      assert.equal(lists(slow), 2);
    });

test('titles TMDB keeps failing on are given up after PASSES, and the '
    + 'person is then whole', async () => {
  const db = fakeDb();
  const d = deps(personRoutes(PERSON,
      {...IDS, 'tv/770002': () => response(500, {})}), db);
  for (let pass = 1; pass < PASSES; pass++) {
    const answer = await personAnswer(d, TOKEN, '4401');
    assert.equal(answer.partial, true, `pass ${pass}`);
    assert.equal(translated(answer.record), 6);
  }
  const calls = d.calls.length;
  const last = await personAnswer(d, TOKEN, '4401');
  assert.equal(last.partial, false);
  assert.equal(d.calls.length, calls + 1);
  await personAnswer(d, TOKEN, '4401');
  assert.equal(d.calls.length, calls + 1, 'and it is served from the store');
  assert.equal(db.docs.has('tmdbPairs/tv_770002'), false,
      'a failure is not stored as "none"');
  assert.equal(db.docs.get('tmdbPeople/4401').retryAt, undefined,
      'and does not hold the person back');
});

test('one refusal for asking too fast stops the translating', async () => {
  const n = 2 * IN_FLIGHT;
  const ids = filmIds(n);
  ids['movie/3'] = () => response(429, {});
  const d = deps(personRoutes(prolific(n), ids));
  const answer = await personAnswer(d, TOKEN, '4402');
  assert.equal(answer.partial, true);
  // The first round was already in flight; no second one was started.
  assert.equal(d.calls.length, 1 + IN_FLIGHT);
  assert.equal(translated(answer.record), IN_FLIGHT - 1);
});

test('translations are counted against the day, and stop at the cap',
    async () => {
      const db = fakeDb();
      const d = deps(personRoutes(), db);
      d.caps = {pairs: 4};
      const answer = await personAnswer(d, TOKEN, '4401');
      assert.equal(answer.partial, true);
      assert.equal(translated(answer.record), 4);
      assert.equal(d.calls.length, 1 + 4);
      assert.deepEqual(db.docs.get('tmdbAsks/2026-12-15'),
          {people: 1, pairs: 4});
      const again = await personAnswer(d, TOKEN, '4401');
      assert.equal(translated(again.record), 4);
      assert.equal(d.calls.length, 1 + 4, 'nothing more today');
    });

test('first fetches of people are counted, and stop at the cap', async () => {
  const db = fakeDb();
  const d = deps(personRoutes(), db);
  d.caps = {people: 1};
  await personAnswer(d, TOKEN, '4401');
  await assert.rejects(personAnswer(d, TOKEN, '4409'),
      {status: 503, message: 'no more people today'});
  assert.equal(d.calls.filter((c) => c.url.includes('/person/')).length, 1);
  // The stored one is served past the cap when it is due again.
  d.clock.t += LIVING_DAYS * DAY + 1;
  d.caps = {people: 0};
  const old = await personAnswer(d, TOKEN, '4401');
  assert.equal(old.fresh, false);
  assert.equal(old.record.name, 'Ola Director');
});

test('a living person is kept a week and a late one two months', async () => {
  const living = deps(personRoutes());
  await personAnswer(living, TOKEN, '4401');
  const lists = (d) => d.calls.filter((c) => c.url.includes('/person/')).length;
  living.clock.t += LIVING_DAYS * DAY - 1;
  await personAnswer(living, TOKEN, '4401');
  assert.equal(lists(living), 1);
  living.clock.t += 2;
  const next = await personAnswer(living, TOKEN, '4401');
  assert.equal(lists(living), 2);
  assert.equal(next.partial, false);
  assert.equal(living.calls.length, 9, 'the ids come from the store');

  const late = deps(personRoutes({...PERSON, deathday: '2024-05-06'}));
  await personAnswer(late, TOKEN, '4401');
  late.clock.t += LATE_DAYS * DAY - 1;
  await personAnswer(late, TOKEN, '4401');
  assert.equal(lists(late), 1);
  late.clock.t += 2;
  await personAnswer(late, TOKEN, '4401');
  assert.equal(lists(late), 2);
  assert.ok(LATE_DAYS <= MAX_AGE_DAYS && LIVING_DAYS < LATE_DAYS);
});

test('a person TMDB does not know, or flags adult, is null for a while',
    async () => {
      const d = deps({});
      const answer = await personAnswer(d, TOKEN, '77');
      assert.deepEqual(answer,
          {record: null, fresh: true, partial: false, fetchedAt: START});
      await personAnswer(d, TOKEN, '77');
      assert.equal(d.calls.length, 1);
      d.clock.t += UNKNOWN_DAYS * DAY + 1;
      await personAnswer(d, TOKEN, '77');
      assert.equal(d.calls.length, 2);

      const adult = deps(personRoutes({...PERSON, adult: true}));
      assert.equal((await personAnswer(adult, TOKEN, '4401')).record, null);
      assert.equal(adult.calls.length, 1, 'and no title of theirs is asked for');
      const nameless = deps(personRoutes({...PERSON, name: ' '}));
      assert.equal((await personAnswer(nameless, TOKEN, '4401')).record, null);
    });

test('a failed fetch of a person serves what is stored and holds them back',
    async () => {
      const db = fakeDb();
      await personAnswer(deps(personRoutes(), db), TOKEN, '4401');
      const d = deps({'person/': response(503, {})}, db);
      d.clock.t += LIVING_DAYS * DAY + 1;
      const lines = await quietly(async () => {
        const answer = await personAnswer(d, TOKEN, '4401');
        assert.equal(answer.fresh, false);
        assert.equal(answer.partial, false);
        assert.equal(answer.record.name, 'Ola Director');
        assert.equal(answer.fetchedAt, START);
        await personAnswer(d, TOKEN, '4401');
      });
      assert.equal(d.calls.length, 1, 'held back after the failure');
      assert.deepEqual(lines, ['tmdb person 4401: TMDB answered 503']);
      d.clock.t += RETRY_MINUTES * 60 * 1000 + 1;
      await quietly(() => personAnswer(d, TOKEN, '4401'));
      assert.equal(d.calls.length, 2);

      // With nothing stored it is a refusal, and held back all the same.
      const none = deps({'person/': response(500, {})});
      await quietly(async () => {
        await assert.rejects(personAnswer(none, TOKEN, '5'),
            {status: 502, message: 'TMDB answered 500'});
        await assert.rejects(personAnswer(none, TOKEN, '5'),
            {status: 502, message: 'TMDB held back'});
      });
      assert.equal(none.calls.length, 1);
    });

test('no person older than six months is served, even when TMDB is down',
    async () => {
      const db = fakeDb();
      await personAnswer(deps(personRoutes(), db), TOKEN, '4401');
      const d = deps({'person/': response(503, {})}, db);
      d.clock.t += MAX_AGE_DAYS * DAY + 1;
      await quietly(() => assert.rejects(personAnswer(d, TOKEN, '4401'),
          {status: 502}));
      assert.equal(db.docs.get('tmdbPeople/4401').record, undefined);
    });

test('only a plain TMDB person id is looked up', async () => {
  const d = deps(personRoutes());
  for (const id of ['', '0', '04401', '4401/../x', 'nm0000001', '1e3', '-1',
    '12345678901', '__proto__', ' 4401']) {
    await assert.rejects(personAnswer(d, TOKEN, id),
        {status: 400, message: 'a TMDB person id'});
  }
  assert.equal(d.calls.length, 0);
  assert.equal(d.db.docs.size, 0);
});
