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

const wikipairs = require('../wikipairs');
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
  SERIES_SHAPE,
  RECENT_DAYS,
  UNKNOWN_DAYS,
  RETRY_MINUTES,
  PEOPLE,
  LIVING_DAYS,
  LATE_DAYS,
  PARTIAL_HOURS,
  PAIR_DAYS,
  PAIR_MARGIN_DAYS,
  HEAD_START_MS,
  REFIND_DAYS,
  CLIENT_CAPS,
  PASS_MINUTES,
  GIVE_UP,
  WAIT_SECONDS,
  DOC_BYTES,
  PARTS,
  gate,
  fitted,
  spend,
  PAIR_NONE_DAYS,
  DELETE_MARGIN_DAYS,
  CANARY,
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
  created_by: [{id: 31, name: 'Karin Maker', profile_path: '/karin.jpg',
    credit_id: 'abc', gender: 1, original_name: 'Karin Maker'}],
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
    async delete() {
      docs.delete(`${name}/${id}`);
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

/** The stored document [name] without the field Firestore deletes it by. */
function kept(db, name) {
  if (!db.docs.has(name)) return undefined;
  const {expiresAt, ...rest} = db.docs.get(name);
  return rest;
}

/** The hour START is in, as the counters are named. */
const HOUR = '2026-12-15T12';

function response(status, body) {
  return {status, ok: status >= 200 && status < 300, json: async () => body};
}

/** Wikidata's query service, answering from `d.wikidata`. */
async function wikidataAnswer(d, url, init) {
  d.queries.push({url, init});
  // A function is awaited first: a Wikidata that takes its time.
  const known = typeof d.wikidata === 'function' ?
    await d.wikidata() : d.wikidata;
  if (known instanceof Error) throw known;
  if (typeof known.status === 'number') return known;
  // The query is POSTed as a form.
  const query = new URLSearchParams(init?.body ?? '').get('query') ?? '';
  const bindings = [];
  const ids = (name) => [...(new RegExp(`VALUES \\?${name} \\{([^}]*)\\}`)
      .exec(query)?.[1] ?? '').matchAll(/"(\d+)"/g)].map((id) => id[1]);
  const [movies, tvs] = [ids('m'), ids('t')];
  for (const [media, name, ids] of [['movie', 'm', movies], ['tv', 't', tvs]]) {
    for (const id of ids) {
      for (const imdb of [known[`${media}/${id}`] ?? []].flat()) {
        bindings.push({[name]: {value: id}, i: {value: imdb}});
      }
    }
  }
  return response(200, {results: {bindings}});
}

/** Deps whose TMDB answers [routes]: a path prefix to a response or an
 * Error to throw. Every request is kept in `calls`. */
function deps(routes, db = fakeDb()) {
  const clock = {t: START};
  let tmdb = async (url, init) => {
    d.calls.push({url, init});
    const at = url.slice('https://api.themoviedb.org/3/'.length);
    const hit = Object.keys(routes).find((prefix) => at.startsWith(prefix));
    let answer = hit ? routes[hit] : response(404, {});
    if (typeof answer === 'function') answer = await answer(at, d);
    if (answer instanceof Error) throw answer;
    return answer;
  };
  const d = {
    db,
    clock,
    calls: [],
    now: () => clock.t,
    // What Wikidata's query service knows: `movie/1` to an IMDb id (or
    // several), a response, or an Error. Its requests are in `queries`.
    wikidata: {},
    queries: [],
  };
  // A test that sets `fetch` stands in for TMDB alone: Wikidata's query
  // service is always the one above.
  Object.defineProperty(d, 'fetch', {
    enumerable: true,
    get: () => (url, init) =>
      (url.startsWith('https://query.wikidata.org/') ?
        wikidataAnswer(d, url, init) : tmdb(url, init)),
    set: (stand) => {
      tmdb = stand;
    },
  });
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
    ['Karin Maker', 'Creator', undefined],
    ['Karin Maker', 'Writer', 8],
    ['Staff Writer', 'Writer', 3],
  ]);
  assert.deepEqual(creditsOf(null), {cast: [], crew: []});
});

test('who created a series is among its crew, from the series itself',
    () => {
      // TMDB's roll-up of episodes has the creator only as a writer of
      // them. That they created it is on the series, under `created_by`.
      assert.ok(!SERIES.aggregate_credits.crew
          .some((c) => c.department === 'Creator'));
      const {crew} = creditsOf(recordOf('series', SERIES));
      assert.deepEqual(crew.filter((c) => c.department === 'Creator'), [
        {id: 31, name: 'Karin Maker', job: 'Creator', department: 'Creator',
          photo: '/karin.jpg'},
      ]);
      // Nobody flagged adult, nobody without a name, and no series
      // without creators.
      const odd = recordOf('series', {...SERIES, created_by: [
        {id: 32, name: 'Hidden', adult: true}, {id: 33, name: '  '}]});
      assert.deepEqual(odd.crew.filter((c) => c.department === 'Creator'), []);
      const none = recordOf('series', {...SERIES, created_by: undefined});
      assert.deepEqual(none.crew.map((c) => c.job),
          ['Director', 'Writer', 'Writer']);
      // A film has no such thing, whatever its answer carries.
      const film = recordOf('movie', {...MOVIE, created_by: SERIES.created_by});
      assert.ok(!film.crew.some((c) => c.job === 'Creator'));
    });

test('a series stored before its creators were kept is fetched again when '
    + 'next asked for, and a film is not', async () => {
  const db = fakeDb();
  const id = 'tt7700001';
  const first = deps(SERIES_ROUTES, db);
  await titleFor(first, TOKEN, 'series', id);
  assert.equal(kept(db, `tmdb/series_${id}`).shape, SERIES_SHAPE);
  await titleFor(first, TOKEN, 'series', id);
  assert.equal(first.calls.length, 2, 'stored in this shape: not asked again');

  // As it was stored before: no shape, and nobody who created it.
  const old = db.docs.get(`tmdb/series_${id}`);
  delete old.shape;
  old.record.crew = old.record.crew.filter((c) => c.job !== 'Creator');
  const again = deps(SERIES_ROUTES, db);
  const record = await titleFor(again, TOKEN, 'series', id);
  assert.deepEqual(again.calls.map((c) => c.url.split('?')[0]),
      ['https://api.themoviedb.org/3/tv/770001'], 'one request, the id known');
  assert.ok(record.crew.some((c) => c.job === 'Creator'));
  assert.equal(kept(db, `tmdb/series_${id}`).shape, SERIES_SHAPE);

  // TMDB out of reach: the old record is served, and said not to be
  // current.
  delete db.docs.get(`tmdb/series_${id}`).shape;
  const down = deps({'tv/': response(503, {})}, db);
  await quietly(async () => {
    const answer = await titleAnswer(down, TOKEN, 'series', id);
    assert.equal(answer.fresh, false);
    assert.equal(answer.record.title, 'Night Ferry');
  });

  // A film's record is what it always was.
  const films = deps(FILM_ROUTES, db);
  await titleFor(films, TOKEN, 'movie', ID);
  delete db.docs.get(`tmdb/movie_${ID}`).shape;
  await titleFor(films, TOKEN, 'movie', ID);
  assert.equal(films.calls.length, 2, 'not fetched again');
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
      assert.equal(film.calls.length, 4,
          'fetched again, and its id looked up again: it is too old to use');
      assert.match(film.calls[2].url, /\/find\//);
      assert.ok(SETTLED_DAYS > REFIND_DAYS);

      const series = deps(SERIES_ROUTES);
      await titleFor(series, TOKEN, 'series', 'tt7700001');
      series.clock.t += RECENT_DAYS * DAY - 1;
      await titleFor(series, TOKEN, 'series', 'tt7700001');
      assert.equal(series.calls.length, 2);
      series.clock.t += 2;
      await titleFor(series, TOKEN, 'series', 'tt7700001');
      assert.equal(series.calls.length, 3, 'fetched again, the id remembered');
      assert.match(series.calls[2].url, /\/tv\/770001\?/);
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
      const d = deps({'find/': FILM_ROUTES['find/'],
        'movie/': response(503, {})}, db);
      d.clock.t += SETTLED_DAYS * DAY + 1;
      const lines = await quietly(async () => {
        const record = await titleFor(d, TOKEN, 'movie', ID);
        assert.equal(record.title, 'The Salt Road');
        await titleFor(d, TOKEN, 'movie', ID);
      });
      assert.equal(d.calls.length, 2, 'held back after the failure');
      assert.deepEqual(lines, [`tmdb movie ${ID}: TMDB answered 503`]);
      d.clock.t += RETRY_MINUTES * 60 * 1000 + 1;
      await quietly(() => titleFor(d, TOKEN, 'movie', ID));
      assert.equal(d.calls.length, 4);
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
      d.caps = {titles: 0};
      await assert.rejects(titleFor(d, TOKEN, 'movie', ID), {status: 503});
      assert.equal(db.docs.has(`tmdb/movie_${ID}`), false,
          'and it is deleted when found, before anything else is tried');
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
      await titleFor(bad, key, 'movie', 'tt0000002')
          .catch((e) => errors.push(e));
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
      const d = deps({'find/': FILM_ROUTES['find/'],
        'movie/': response(503, {})}, db);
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

test('an hour\'s first fetches of titles are counted, and stop at the cap',
    async () => {
      const db = fakeDb();
      const d = deps(FILM_ROUTES, db);
      d.caps = {titles: 2};
      await titleFor(d, TOKEN, 'movie', ID);
      await titleFor(d, TOKEN, 'movie', ID);
      assert.deepEqual(kept(db, `tmdbAsks/${HOUR}`), {titles: 1},
          'a stored answer costs nothing');
      await titleFor(d, TOKEN, 'movie', 'tt0000002');
      const calls = d.calls.length;
      await assert.rejects(titleFor(d, TOKEN, 'movie', 'tt0000003'),
          {status: 503, message: 'no more titles this hour'});
      assert.equal(d.calls.length, calls, 'TMDB is not asked past the cap');
      assert.equal(db.docs.has('tmdb/movie_tt0000003'), false,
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
      // The next hour has its own count: a spent one is not the day's end.
      d.clock.t = START + 60 * 60 * 1000;
      await titleFor(d, TOKEN, 'movie', 'tt0000003');
      assert.deepEqual(kept(db, 'tmdbAsks/2026-12-15T13'), {titles: 1});
      // The count is deleted by Firestore two hours on.
      assert.deepEqual(db.docs.get('tmdbAsks/2026-12-15T13').expiresAt,
          new Date(Date.UTC(2026, 11, 15, 15)));
    });

test('the caps are what the file says', () => {
  assert.deepEqual(CAPS, {titles: 2000, people: 600, pairs: 40000});
  assert.deepEqual(CLIENT_CAPS, {titles: 120, people: 50, pairs: 4000});
  for (const kind of Object.keys(CAPS)) {
    assert.ok(CLIENT_CAPS[kind] < CAPS[kind], kind);
  }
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
      assert.deepEqual(kept(db, 'tmdbPairs/movie_990001'),
          {imdb: 'tt9900001', at: START, source: 'tmdb'});
      assert.deepEqual(kept(db, 'tmdbPairs/movie_990004'),
          {imdb: null, at: START, source: 'tmdb'});
      assert.deepEqual(kept(db, `tmdbAsks/${HOUR}`),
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
      assert.deepEqual(kept(db, `tmdbAsks/${HOUR}`),
          {people: 2, pairs: 8});
    });

test('a stored IMDb id is used until eight days before its six months '
    + 'less a day, and "none" for two weeks', async () => {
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
  const use = (PAIR_DAYS - PAIR_MARGIN_DAYS) * DAY;
  assert.deepEqual(await asked(4, use - 1), ['movie/990004/external_ids?']);
  assert.deepEqual(await asked(5, use + 1), ['movie/990001/external_ids?']);
  assert.ok(PAIR_DAYS < MAX_AGE_DAYS);
  assert.ok(PAIR_MARGIN_DAYS > LIVING_DAYS);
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
      assert.deepEqual(kept(db, 'tmdbPairs/movie_990001'),
          {imdb: null, at: START, source: 'tmdb'});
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
  assert.deepEqual(read, [n - 2 * IN_FLIGHT, n - 2 * IN_FLIGHT],
      'only the untranslated titles are looked up, in each of the two stores');
  assert.equal(second.partial, false);
  assert.equal(translated(second.record), n);
  assert.equal(d.calls.length - before, n - 2 * IN_FLIGHT,
      'only the rest was asked for, and the list not fetched again');
  assert.equal(second.fetchedAt, first.fetchedAt);
  assert.deepEqual(kept(db, `tmdbAsks/${HOUR}`),
      {people: 1, pairs: n},
      'allowance is counted for what was asked, not for what was planned');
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

test('titles TMDB keeps failing on are given up after PASSES whole '
    + 'passes ten minutes apart, and the person is then whole', async () => {
  const db = fakeDb();
  const d = deps(personRoutes(PERSON,
      {...IDS, 'tv/770002': () => response(500, {})}), db);
  for (let pass = 1; pass < PASSES; pass++) {
    const answer = await personAnswer(d, TOKEN, '4401');
    assert.equal(answer.partial, true, `pass ${pass}`);
    assert.equal(translated(answer.record), 6);
    // Asked again at once, the list rests: nothing is asked of TMDB, and
    // no pass is counted for it.
    const calls = d.calls.length;
    const resting = await personAnswer(d, TOKEN, '4401');
    assert.equal(resting.partial, true);
    assert.equal(d.calls.length, calls, `resting after pass ${pass}`);
    assert.equal(db.docs.get('tmdbPeople/4401').record.passes, pass);
    d.clock.t += PASS_MINUTES * 60 * 1000;
  }
  const calls = d.calls.length;
  const last = await personAnswer(d, TOKEN, '4401');
  assert.equal(last.partial, false);
  // The title, and the canary that says TMDB answers other titles.
  assert.deepEqual(d.calls.slice(calls).map((c) => c.url.split('/3/')[1]),
      ['tv/770002/external_ids?', `${CANARY}?`]);
  assert.equal(CANARY, 'movie/550/external_ids');
  await personAnswer(d, TOKEN, '4401');
  assert.equal(d.calls.length, calls + 2, 'and it is served from the store');
  assert.equal(db.docs.has('tmdbPairs/tv_770002'), false,
      'a failure is not stored as "none"');
  assert.equal(db.docs.get('tmdbPeople/4401').retryAt, undefined,
      'and does not hold the person back');
  assert.equal(PASSES * PASS_MINUTES, 60);
});

test('TMDB refusing every translation never makes a person whole',
    async () => {
      const n = 30;
      const db = fakeDb();
      const ids = Object.fromEntries(Object.keys(filmIds(n))
          .map((k) => [k, () => response(429, {})]));
      const d = deps(personRoutes(prolific(n), ids), db);
      for (let ask = 0; ask < 2 * PASSES; ask++) {
        const answer = await personAnswer(d, TOKEN, '4402');
        assert.equal(answer.partial, true, `ask ${ask}`);
        assert.equal(translated(answer.record), 0);
        d.clock.t += WAIT_SECONDS * 1000;
      }
      assert.equal(db.docs.get('tmdbPeople/4402').record.passes, undefined);
      // Between two tries it rests a minute, and asks nothing.
      const calls = d.calls.length;
      d.clock.t -= 1;
      await personAnswer(d, TOKEN, '4402');
      assert.equal(d.calls.length, calls);
    });

test('TMDB failing on more titles than GIVE_UP gives nothing up', async () => {
  const n = GIVE_UP + 5;
  const db = fakeDb();
  const ids = filmIds(n);
  for (let i = 1; i <= GIVE_UP + 1; i++) {
    ids[`movie/${i}`] = () => response(500, {});
  }
  const d = deps(personRoutes(prolific(n), ids), db);
  for (let ask = 0; ask < 2 * PASSES; ask++) {
    const answer = await personAnswer(d, TOKEN, '4402');
    assert.equal(answer.partial, true, `ask ${ask}`);
    d.clock.t += PASS_MINUTES * 60 * 1000;
  }
  assert.equal(db.docs.get('tmdbPeople/4402').record.passes, undefined);
  // One fewer failing is a few titles failing, and those are given up.
  ids[`movie/${GIVE_UP + 1}`] = `tt${5000}`;
  for (let pass = 0; pass < PASSES; pass++) {
    await personAnswer(d, TOKEN, '4402');
    d.clock.t += PASS_MINUTES * 60 * 1000;
  }
  const done = await personAnswer(d, TOKEN, '4402');
  assert.equal(done.partial, false);
  assert.equal(translated(done.record), n - GIVE_UP);
});

test('a spent count never makes a person whole', async () => {
  const db = fakeDb();
  const d = deps(personRoutes(), db);
  d.caps = {pairs: 0};
  for (let ask = 0; ask < 2 * PASSES; ask++) {
    const answer = await personAnswer(d, TOKEN, '4401');
    assert.equal(answer.partial, true, `ask ${ask}`);
    assert.equal(translated(answer.record), 0);
    d.clock.t += PASS_MINUTES * 60 * 1000;
  }
  assert.equal(d.calls.length, 1, 'the list, and nothing else');
  // With the count back, it is finished.
  d.caps = undefined;
  const done = await personAnswer(d, TOKEN, '4401');
  assert.equal(done.partial, false);
  assert.equal(translated(done.record), 7);
});

test('a pass that ran out of time goes on at once, and counts for nothing',
    async () => {
      const db = fakeDb();
      const d = deps(personRoutes(), db);
      d.translateSeconds = 0;
      for (let ask = 0; ask < 2 * PASSES; ask++) {
        const answer = await personAnswer(d, TOKEN, '4401');
        assert.equal(answer.partial, true);
      }
      const record = db.docs.get('tmdbPeople/4401').record;
      assert.equal(record.passes, undefined);
      assert.equal(record.again, undefined);
      d.translateSeconds = undefined;
      assert.equal((await personAnswer(d, TOKEN, '4401')).partial, false);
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
  assert.deepEqual(kept(d.db, `tmdbAsks/${HOUR}`),
      {people: 1, pairs: IN_FLIGHT},
      'what was not asked about is given back to the hour\'s count');
});

test('translations are counted against the hour, and stop at the cap',
    async () => {
      const db = fakeDb();
      const d = deps(personRoutes(), db);
      d.caps = {pairs: 4};
      const answer = await personAnswer(d, TOKEN, '4401');
      assert.equal(answer.partial, true);
      assert.equal(translated(answer.record), 4);
      assert.equal(d.calls.length, 1 + 4);
      assert.deepEqual(kept(db, `tmdbAsks/${HOUR}`),
          {people: 1, pairs: 4});
      d.clock.t += WAIT_SECONDS * 1000;
      const again = await personAnswer(d, TOKEN, '4401');
      assert.equal(translated(again.record), 4);
      assert.equal(d.calls.length, 1 + 4, 'nothing more this hour');
    });

test('first fetches of people are counted, and stop at the cap', async () => {
  const db = fakeDb();
  const d = deps(personRoutes(), db);
  d.caps = {people: 1};
  await personAnswer(d, TOKEN, '4401');
  await assert.rejects(personAnswer(d, TOKEN, '4409'),
      {status: 503, message: 'no more people this hour'});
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
      assert.deepEqual(answer, {record: null, fresh: true, partial: false,
        fetchedAt: START, until: START + MAX_AGE_DAYS * DAY});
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
      d.caps = {people: 0};
      await assert.rejects(personAnswer(d, TOKEN, '4401'), {status: 503});
      assert.equal(db.docs.has('tmdbPeople/4401'), false,
          'and they are deleted when found');
    });

test('only a plain TMDB person id is looked up', async () => {
  const d = deps(personRoutes());
  for (const id of ['', '0', '04401', '4401/../x', 'nm0000001', '1e3', '-1',
    '123456789', '__proto__', ' 4401']) {
    await assert.rejects(personAnswer(d, TOKEN, id),
        {status: 400, message: 'a TMDB person id'});
  }
  assert.equal(d.calls.length, 0);
  assert.equal(d.db.docs.size, 0);
});

// --- Six months, counted from the oldest part --------------------------------

test('a person\'s list is as old as the oldest stored id in it', async () => {
  const db = fakeDb();
  const late = {...PERSON, deathday: '2020-01-01'};
  await personAnswer(deps(personRoutes(late), db), TOKEN, '4401');
  // Somebody else, late too, first asked about when those ids are 165
  // days old: they are still used.
  const other = {...late, id: 4403};
  const d = deps(personRoutes(other), db);
  const asked = START + 165 * DAY;
  d.clock.t = asked;
  const first = await personAnswer(d, TOKEN, '4403');
  assert.equal(d.calls.length, 2, 'the list, and the one "none" grown old');
  assert.equal(first.until, START + MAX_AGE_DAYS * DAY,
      'six months from when the ids were fetched, not the list');
  assert.equal(db.docs.get('tmdbPeople/4403').record.oldest, START);
  // Firestore is told to delete it three days short of that: it removes
  // a document up to a day or so late.
  assert.deepEqual(db.docs.get('tmdbPeople/4403').expiresAt,
      new Date(START + (MAX_AGE_DAYS - DELETE_MARGIN_DAYS) * DAY));
  assert.equal(DELETE_MARGIN_DAYS, 3);
  // Kept two months as a late person is, it would be served at 230 days.
  // It is not: at 180 it is gone, fetched again, and its ids with it.
  d.clock.t = START + MAX_AGE_DAYS * DAY - 1;
  assert.equal((await personAnswer(d, TOKEN, '4403')).fetchedAt, asked);
  assert.equal(d.calls.length, 2);
  d.clock.t = START + MAX_AGE_DAYS * DAY;
  const again = await personAnswer(d, TOKEN, '4403');
  assert.equal(again.fetchedAt, d.clock.t);
  // The list and its six ids. The "none" of fifteen days ago has had
  // its fourteen, and is asked about again.
  assert.equal(d.calls.length, 2 + 1 + 7);
  assert.equal(again.until, d.clock.t + MAX_AGE_DAYS * DAY);
  // And with TMDB down at that moment nothing is served at all.
  const down = deps({'person/': response(503, {})}, db);
  down.clock.t = again.until;
  await quietly(() => assert.rejects(personAnswer(down, TOKEN, '4403'),
      {status: 502}));
});

test('a title\'s record is as old as TMDB\'s id for it', async () => {
  const db = fakeDb();
  const d = deps(SERIES_ROUTES, db);
  await titleAnswer(d, TOKEN, 'series', 'tt7700001');
  d.clock.t = START + (REFIND_DAYS - 1) * DAY;
  const second = await titleAnswer(d, TOKEN, 'series', 'tt7700001');
  assert.equal(d.calls.length, 3, 'the id from the first fetch was used');
  assert.equal(second.fetchedAt, d.clock.t);
  assert.equal(second.until, START + MAX_AGE_DAYS * DAY);
  assert.deepEqual(db.docs.get('tmdb/series_tt7700001').expiresAt,
      new Date(START + (MAX_AGE_DAYS - DELETE_MARGIN_DAYS) * DAY));
  // Past eighty days the id is looked up again, and the clock starts over.
  d.clock.t = START + (REFIND_DAYS + 7) * DAY;
  const third = await titleAnswer(d, TOKEN, 'series', 'tt7700001');
  assert.equal(d.calls.length, 5);
  assert.equal(third.until, d.clock.t + MAX_AGE_DAYS * DAY);
  // TMDB down from then on: served until six months from that fetch.
  const down = deps({'find/': response(503, {})}, db);
  down.clock.t = third.until - 1;
  await quietly(async () => {
    assert.equal((await titleAnswer(down, TOKEN, 'series', 'tt7700001')).fresh,
        false);
    down.clock.t = third.until;
    await assert.rejects(titleAnswer(down, TOKEN, 'series', 'tt7700001'));
  });
});

test('everything stored says when Firestore is to delete it, within six '
    + 'months of its fetch', async () => {
  const db = fakeDb();
  const films = deps({
    'find/tt0000404': response(200, {movie_results: [], tv_results: []}),
    ...FILM_ROUTES}, db);
  await titleFor(films, TOKEN, 'movie', ID);
  await titleFor(films, TOKEN, 'movie', 'tt0000404');
  const d = deps(personRoutes(), db);
  await personAnswer(d, TOKEN, '4401');
  await personAnswer(d, TOKEN, '77');
  await quietly(() => personAnswer(deps({'person/': response(500, {})}, db),
      TOKEN, '78').catch(() => {}));
  const names = [...db.docs.keys()];
  for (const group of ['tmdb/', 'tmdbPeople/', 'tmdbPairs/', 'tmdbAsks/']) {
    assert.ok(names.some((n) => n.startsWith(group)), group);
  }
  for (const [name, doc] of db.docs) {
    assert.ok(doc.expiresAt instanceof Date, name);
    assert.ok(doc.expiresAt > new Date(START), name);
    assert.ok(doc.expiresAt <= new Date(START + MAX_AGE_DAYS * DAY), name);
  }
  assert.deepEqual(db.docs.get('tmdbPairs/movie_990001').expiresAt,
      new Date(START + PAIR_DAYS * DAY));
  assert.equal(PAIR_DAYS, MAX_AGE_DAYS - DELETE_MARGIN_DAYS);
  assert.deepEqual(db.docs.get('tmdbPairs/movie_990004').expiresAt,
      new Date(START + PAIR_NONE_DAYS * DAY));
  // A hold with nothing behind it goes in a day.
  assert.deepEqual(db.docs.get('tmdbPeople/78').expiresAt,
      new Date(START + DAY));
  // "TMDB does not know it" is not kept six months.
  assert.deepEqual(db.docs.get('tmdbPeople/77').expiresAt,
      new Date(START + 30 * DAY));
  assert.deepEqual(db.docs.get('tmdb/movie_tt0000404').expiresAt,
      new Date(START + 30 * DAY));
});

// --- Requests at once --------------------------------------------------------

test('requests answered at once share the IN_FLIGHT requests to TMDB',
    async () => {
      const n = 2 * IN_FLIGHT;
      const db = fakeDb();
      const door = gate(IN_FLIGHT);
      let flying = 0;
      let most = 0;
      const ask = (id) => {
        const routes = personRoutes(prolific(n, id), filmIds(n));
        const d = deps(routes, db);
        d.gate = door;
        d.fetch = async (url) => {
          const at = url.slice('https://api.themoviedb.org/3/'.length);
          most = Math.max(most, ++flying);
          await new Promise((resolve) => setImmediate(resolve));
          flying--;
          return at.startsWith('person/') ? routes[`person/${id}`] :
            response(200, {imdb_id: `tt${id}${at.split('/')[1]}`});
        };
        return personAnswer(d, TOKEN, String(id));
      };
      // Different titles for each, so none is spared by the others' ids.
      const answers = await Promise.all([4402, 4403, 4404].map(ask));
      assert.equal(most, IN_FLIGHT);
      assert.ok(answers.every((a) => a.record.titles.length === n));
    });

test('a request whose turn at TMDB comes after its time is not made',
    async () => {
      const n = IN_FLIGHT + 5;
      const d = deps(personRoutes(prolific(n), filmIds(n)));
      // One slot: every translation waits its turn behind the one before.
      d.gate = gate(1);
      const routes = personRoutes(prolific(n), filmIds(n));
      let asked = 0;
      d.fetch = async (url) => {
        const at = url.slice('https://api.themoviedb.org/3/'.length);
        if (at.startsWith('person/')) return routes['person/4402'];
        if (++asked === 3) d.clock.t += TRANSLATE_SECONDS * 1000;
        return routes['movie/'](at);
      };
      const answer = await personAnswer(d, TOKEN, '4402');
      assert.equal(asked, 3, 'those waiting when time ran out asked nothing');
      assert.equal(answer.partial, true);
      assert.equal(translated(answer.record), 3);
      assert.deepEqual(kept(d.db, `tmdbAsks/${HOUR}`), {people: 1, pairs: 3});
      assert.equal(answer.record.again, undefined, 'and it goes on at once');
    });

test('two asks at once for one person or title are one fetch', async () => {
  const d = deps({...FILM_ROUTES, ...personRoutes()});
  const [a, b] = await Promise.all([
    personAnswer(d, TOKEN, '4401'), personAnswer(d, TOKEN, '4401')]);
  assert.equal(d.calls.length, 8);
  assert.deepEqual(a, b);
  assert.notEqual(a.record, b.record, 'each has its own copy');
  const before = d.calls.length;
  await Promise.all([titleFor(d, TOKEN, 'movie', ID),
    titleFor(d, TOKEN, 'movie', ID)]);
  assert.equal(d.calls.length, before + 2);
  // And a failure is not remembered as the answer to the next ask.
  const bad = deps({'person/': response(500, {})});
  await quietly(async () => {
    await Promise.all([personAnswer(bad, TOKEN, '9').catch(() => {}),
      personAnswer(bad, TOKEN, '9').catch(() => {})]);
  });
  assert.equal(bad.calls.length, 1);
});

test('a failed fetch does not erase what another request stored meanwhile',
    async () => {
      for (const [ask, name, routes, failing] of [
        [(d) => personAnswer(d, TOKEN, '4401'), 'tmdbPeople/4401',
          personRoutes(), 'person/'],
        [(d) => titleFor(d, TOKEN, 'movie', ID), `tmdb/movie_${ID}`,
          FILM_ROUTES, 'find/'],
      ]) {
        const db = fakeDb();
        // In another instance, so the two do not share one fetch: the
        // good request finishes while the bad one's fetch is on its way.
        const good = deps(routes, db);
        const bad = deps({}, db);
        bad.fetch = async () => {
          await ask(good);
          return response(500, {});
        };
        // Each instance sees its own flights: give the bad one its own.
        bad.db = Object.create(db);
        await quietly(() => assert.rejects(ask(bad), {status: 502}));
        const stored = db.docs.get(name);
        assert.ok(stored.record, `${name} is still there`);
        assert.equal(stored.retryAt, undefined, `${name} is not held back`);
        const calls = good.calls.length;
        await ask(good);
        assert.equal(good.calls.length, calls, 'and is served');
      }
    });

test('a failed fetch holds back and keeps what was stored before it',
    async () => {
      const db = fakeDb();
      await personAnswer(deps(personRoutes(), db), TOKEN, '4401');
      const before = structuredClone(db.docs.get('tmdbPeople/4401'));
      const d = deps({'person/': response(503, {})}, db);
      d.clock.t += LIVING_DAYS * DAY + 1;
      await quietly(() => personAnswer(d, TOKEN, '4401'));
      assert.deepEqual(db.docs.get('tmdbPeople/4401'),
          {...before, retryAt: d.clock.t + RETRY_MINUTES * 60 * 1000});
    });

test('two requests translating one list do not undo each other', async () => {
  const n = 2 * IN_FLIGHT;
  const db = fakeDb();
  const routes = personRoutes(prolific(n), filmIds(n));
  const first = deps(routes, db);
  first.translateSeconds = 0;
  await personAnswer(first, TOKEN, '4402');
  // Another instance finishes the list while this one, working from the
  // same stored list, has only time for some of it.
  const other = deps(routes, db);
  const slow = deps(routes, db);
  slow.db = Object.create(db);
  let asked = 0;
  slow.fetch = async (url) => {
    const at = url.slice('https://api.themoviedb.org/3/'.length);
    if (++asked === 1) {
      // Time runs out for this request during its first round.
      slow.clock.t += TRANSLATE_SECONDS * 1000;
      const pairs = new Map([...db.docs].filter(([k]) =>
        k.startsWith('tmdbPairs/')));
      await personAnswer(other, TOKEN, '4402');
      // As if the other's ids were not yet readable when this one looked.
      for (const k of [...db.docs.keys()]) {
        if (k.startsWith('tmdbPairs/') && !pairs.has(k)) db.docs.delete(k);
      }
    }
    return routes['movie/'](at);
  };
  const answer = await personAnswer(slow, TOKEN, '4402');
  assert.equal(asked, 1, 'this request had time for one title');
  assert.equal(translated(answer.record), n);
  assert.equal(answer.partial, false);
  assert.equal(translated(db.docs.get('tmdbPeople/4402').record), n,
      'the other request\'s ids are still stored');
});

// --- A counter that cannot be written ----------------------------------------

test('a count that cannot be written is "not this time", and holds nothing '
    + 'back', async () => {
  const db = fakeDb();
  const d = deps({...FILM_ROUTES, ...personRoutes()}, db);
  const run = db.runTransaction;
  let failing = true;
  db.runTransaction = async (fn) => {
    if (failing) throw Object.assign(new Error('contention'), {name: 'Aborted'});
    return run(fn);
  };
  const lines = await quietly(async () => {
    assert.deepEqual(await spend(d, 'titles'), {got: 0, why: 'busy'});
    await assert.rejects(titleFor(d, TOKEN, 'movie', ID),
        {status: 503, message: 'busy, ask again'});
    await assert.rejects(personAnswer(d, TOKEN, '4401'),
        {status: 503, message: 'busy, ask again'});
  });
  assert.deepEqual(lines, [
    'tmdb count titles: not written (Aborted)',
    'tmdb count titles: not written (Aborted)',
    'tmdb count people: not written (Aborted)',
  ]);
  assert.equal(d.calls.length, 0);
  assert.equal(db.docs.size, 0, 'nothing is held back for it');
  failing = false;
  assert.equal((await personAnswer(d, TOKEN, '4401')).partial, false);
  // Failing while a list is being translated: it stays partial, unheld.
  failing = true;
  const p = deps(personRoutes({...PERSON, id: 4403}), db);
  failing = false;
  db.docs.clear();
  let n = 0;
  db.runTransaction = async (fn) => {
    // The person's count is written; the translations' is not.
    if (++n === 2) throw new Error('contention');
    return run(fn);
  };
  const answer = await quietly(async () => {
    const got = await personAnswer(p, TOKEN, '4403');
    assert.equal(got.partial, true);
    assert.equal(translated(got.record), 0);
  });
  assert.equal(answer.length, 1);
  assert.equal(db.docs.get('tmdbPeople/4403').retryAt, undefined);
});

test('what was taken and not used is given back, and never below nothing',
    async () => {
      const d = deps({});
      assert.deepEqual(await spend(d, 'pairs', 10), {got: 10, why: null});
      assert.deepEqual(await spend(d, 'pairs', -4), {got: -4, why: null});
      assert.deepEqual(kept(d.db, `tmdbAsks/${HOUR}`), {pairs: 6});
      assert.deepEqual(await spend(d, 'pairs', -100), {got: -6, why: null});
      assert.deepEqual(kept(d.db, `tmdbAsks/${HOUR}`), {pairs: 0});
      d.client = 'abc';
      d.clientCaps = {pairs: 3};
      assert.deepEqual(await spend(d, 'pairs', 5), {got: 3, why: 'client'});
      d.caps = {pairs: 4};
      d.client = 'def';
      assert.deepEqual(await spend(d, 'pairs', 5), {got: 1, why: 'cap'});
      assert.deepEqual(await spend(d, 'pairs', 5), {got: 0, why: 'cap'});
    });

// --- Adult people, and text without end --------------------------------------

test('a person TMDB flags adult is left out of a title\'s cast and crew',
    () => {
      const film = recordOf('movie', {...MOVIE, credits: {
        cast: [{...MOVIE.credits.cast[0], adult: true}, MOVIE.credits.cast[1]],
        crew: [{...MOVIE.credits.crew[0], adult: true}, MOVIE.credits.crew[1]],
      }});
      assert.deepEqual(film.cast.map((c) => c.name),
          [MOVIE.credits.cast[1].name]);
      assert.deepEqual(film.crew.map((c) => c.name),
          [MOVIE.credits.crew[1].name]);
      const cast = SERIES.aggregate_credits.cast;
      const crew = SERIES.aggregate_credits.crew;
      const series = recordOf('series', {...SERIES, aggregate_credits: {
        cast: [{...cast[0], adult: true}, cast[1]],
        crew: [{...crew[0], adult: true}, crew[1], crew[2]],
      }});
      assert.deepEqual(series.cast.map((c) => c.name), ['Lead Actor']);
      assert.ok(!series.crew.some((c) => c.name === 'Staff Writer'));
      // Who is left of the episodes' crew, and who created it.
      assert.deepEqual(series.crew.map((c) => c.job),
          ['Director', 'Creator', 'Writer']);
    });

test('none of TMDB\'s text is kept without a bound', () => {
  const long = 'x'.repeat(100000);
  const film = recordOf('movie', {...MOVIE,
    title: long, overview: long, release_date: long,
    original_language: long,
    genres: Array.from({length: 500}, (_, i) => ({name: `${i}${long}`})),
    keywords: {keywords: Array.from({length: 500},
        (_, i) => ({name: `k${i}${long}`}))},
    production_countries: Array.from({length: 500},
        (_, i) => ({name: `c${i}${long}`})),
    credits: {
      cast: Array.from({length: 400}, (_, i) => ({id: i, name: `n${i}${long}`,
        character: long, order: i, profile_path: `/${long}.jpg`})),
      crew: Array.from({length: 400}, (_, i) => ({id: i, name: `n${i}${long}`,
        job: long, department: long, profile_path: '/../x'})),
    }});
  assert.equal(film.cast.length, PEOPLE);
  assert.equal(film.crew.length, PEOPLE);
  assert.equal(film.cast[0].name.length, 120);
  assert.equal(film.cast[0].character.length, 160);
  assert.equal(film.cast[0].photo, null);
  assert.equal(film.crew[0].job.length, 80);
  assert.equal(film.crew[0].photo, null, 'a path that is not a picture\'s');
  assert.equal(film.genres.length, 30);
  assert.equal(film.overview.length, 1000);
  const size = Buffer.byteLength(JSON.stringify(film));
  assert.ok(size < 200 * 1000, `${size}`);

  const person = personOf({...PERSON, name: long, biography: long,
    place_of_birth: long, known_for_department: long,
    profile_path: 'https://elsewhere.example/a.jpg',
    combined_credits: {
      cast: Array.from({length: 6000}, (_, i) => ({id: i % 600 + 1,
        media_type: 'movie', title: `t${i}${long}`, character: `${i}${long}`,
        poster_path: '/p.jpg', vote_count: i})),
      crew: Array.from({length: 6000}, (_, i) => ({id: i % 600 + 1,
        media_type: 'movie', title: 't', job: `${i}${long}`,
        department: long})),
    }});
  assert.equal(person.name.length, 120);
  assert.equal(person.photo, null);
  assert.equal(person.biography.length, 4000);
  assert.equal(person.titles.length, TITLES);
  assert.equal(person.titles[0].name.length, 200);
  assert.equal(person.titles[0].poster, '/p.jpg');
  // Ten parts and ten jobs in each title: six of each are kept.
  assert.equal(person.titles[0].cast.length, PARTS);
  assert.equal(person.titles[0].crew.length, PARTS);
  assert.equal(PARTS, 6);
  assert.equal(person.titles[0].cast[0].character.length, 160);
  assert.equal(person.titles[0].crew[0].job.length, 80);
});

test('a person too large for one document loses their least known titles',
    async () => {
      const long = 'y'.repeat(100000);
      const huge = {...PERSON, id: 4402, biography: long, combined_credits: {
        crew: [],
        cast: Array.from({length: 6 * TITLES}, (_, i) => ({
          id: i % TITLES + 1, media_type: 'movie',
          title: `Film ${i % TITLES + 1} ${long}`, character: `${i}${long}`,
          vote_count: TITLES - i % TITLES, release_date: '2001-01-01'})),
      }};
      const worst = personOf(huge);
      const size = Buffer.byteLength(JSON.stringify(worst));
      assert.ok(size < 1024 * 1024,
          `the bounds alone keep the worst list under Firestore's: ${size}`);
      assert.ok(size > DOC_BYTES, 'and this one is over ours');
      // The cut falls on the least known.
      const cut = fitted(personOf(huge));
      assert.ok(cut.titles.length < TITLES);
      assert.ok(cut.titles.length >= TITLES * 0.9 * 0.9);
      assert.equal(cut.titles[0].name.slice(0, 7), 'Film 1 ');
      assert.ok(Buffer.byteLength(JSON.stringify(cut)) <= DOC_BYTES);
      // And it is what is stored: the write is one Firestore accepts.
      const db = fakeDb();
      const d = deps(personRoutes(huge, filmIds(TITLES)), db);
      const answer = await personAnswer(d, TOKEN, '4402');
      assert.equal(answer.record.titles.length, cut.titles.length);
      assert.ok(Buffer.byteLength(JSON.stringify(
          db.docs.get('tmdbPeople/4402'))) < DOC_BYTES + 50 * 1000);
      assert.equal(fitted(personOf(PERSON)).titles.length, 7);
      assert.ok(DOC_BYTES < 1024 * 1024 * 0.8);
      assert.equal(fitted(null), null);
    });

test('an id IMDb could not have given is refused before anything is '
    + 'counted, fetched or stored', async () => {
  const d = deps(FILM_ROUTES);
  for (const id of ['tt1', 'tt123456', 'tt12345678901']) {
    await assert.rejects(titleFor(d, TOKEN, 'movie', id), {status: 400});
  }
  assert.equal(d.calls.length, 0);
  assert.equal(d.db.docs.size, 0);
});

// --- Ids from Wikidata first -------------------------------------------------

test('Wikidata is asked first, in one request, and TMDB for the rest',
    async () => {
      const db = fakeDb();
      const d = deps(personRoutes(), db);
      d.wikidata = {'movie/990001': 'tt9900001', 'tv/770001': 'tt7700001',
        'movie/990002': 'tt9900002'};
      const answer = await personAnswer(d, TOKEN, '4401');
      assert.equal(d.queries.length, 1);
      assert.deepEqual(d.calls.slice(1).map((c) => c.url.split('/3/')[1]).sort(),
          ['movie/990004', 'movie/990005', 'movie/990006', 'tv/770002']
              .map((t) => `${t}/external_ids?`));
      assert.equal(answer.partial, false);
      assert.deepEqual(
          Object.fromEntries(answer.record.titles
              .map((t) => [`${t.media}/${t.tmdbId}`, t.imdb])),
          IDS);
      // Only what TMDB was asked counts against the hour.
      assert.deepEqual(kept(db, `tmdbAsks/${HOUR}`), {people: 1, pairs: 4});
      // What Wikidata gave is stored apart from what TMDB gave, says where
      // it is from, and is kept a year: it is not TMDB's.
      assert.deepEqual(db.docs.get('wikidataPairs/movie_990001'), {
        imdb: 'tt9900001', at: START, source: 'wikidata',
        expiresAt: new Date(START + 365 * DAY)});
      assert.equal(wikipairs.DAYS, 365);
      assert.equal(db.docs.has('tmdbPairs/movie_990001'), false);
      assert.equal(db.docs.has('wikidataPairs/movie_990005'), false);
      assert.equal(db.docs.get('tmdbPairs/movie_990005').source, 'tmdb');
      // The query names every title and nothing else of TMDB's, and goes
      // with our User-Agent and without TMDB's token.
      const {url, init} = d.queries[0];
      // A POST with the query in its body: 500 ids are too long for a URL.
      assert.equal(url, 'https://query.wikidata.org/sparql');
      assert.equal(init.method, 'POST');
      assert.equal(init.headers['Content-Type'],
          'application/x-www-form-urlencoded');
      const form = new URLSearchParams(init.body);
      assert.deepEqual([...form.keys()], ['query', 'format']);
      assert.equal(form.get('format'), 'json');
      const query = form.get('query');
      assert.equal(query, wikipairs.queryFor(answer.record.titles));
      assert.match(query, /VALUES \?m \{ ("9900\d\d" ?){5}\}/);
      assert.match(query, /VALUES \?t \{ ("77000\d" ?){2}\}/);
      assert.match(init.headers['User-Agent'], /^xtremio-xervice\//);
      assert.equal(init.headers.Authorization, undefined);
      assert.ok(!JSON.stringify([url, init.headers, init.body])
          .includes(TOKEN));
      assert.ok(!init.body.includes('Ola'), 'no name goes to Wikidata');
    });

test('an id from Wikidata does not age a list, and is read again after a '
    + 'year', async () => {
  const db = fakeDb();
  const late = {...PERSON, deathday: '2020-01-01'};
  const all = Object.fromEntries(Object.entries(IDS)
      .filter(([, v]) => v).map(([k, v]) => [k, v]));
  const first = deps(personRoutes(late), db);
  first.wikidata = all;
  await personAnswer(first, TOKEN, '4401');
  assert.equal(first.calls.length, 2, 'the list, and the one Wikidata lacks');
  // Somebody else in the same titles, 300 days on: no query, no request
  // to TMDB but for the "none", and the list is as old as itself.
  const d = deps(personRoutes({...late, id: 4403}), db);
  d.wikidata = all;
  d.clock.t = START + 300 * DAY;
  const answer = await personAnswer(d, TOKEN, '4403');
  assert.equal(d.queries.length, 1);
  assert.match(new URLSearchParams(d.queries[0].init.body).get('query'),
      /^SELECT \* WHERE \{ \{ VALUES \?m \{ "990004" \} \?x wdt:P4947 \?m \} \?x wdt:P345 \?i \}$/,
      'Wikidata is asked only about the one title no store has');
  assert.equal(d.calls.length, 2);
  assert.equal(answer.until, d.clock.t + MAX_AGE_DAYS * DAY,
      'nothing in it is older than the list and the "none" just fetched');
  assert.equal(translated(answer.record), 7);
  // Past the year they are read from Wikidata again.
  const next = deps(personRoutes({...late, id: 4404}), db);
  next.wikidata = {...all, 'movie/990001': 'tt9911111'};
  next.clock.t = START + 365 * DAY;
  const corrected = await personAnswer(next, TOKEN, '4404');
  assert.equal(next.queries.length, 1);
  assert.equal(corrected.record.titles
      .find((t) => t.tmdbId === 990001).imdb, 'tt9911111',
  'a correction made on Wikidata arrives');
});

test('Wikidata\'s id is taken only when it is one title id', async () => {
  const answer = (rows) => ({results: {bindings: rows.map(([k, id, imdb]) =>
    ({[k]: {value: id}, i: {value: imdb}}))}});
  assert.deepEqual([...wikipairs.pairsIn(answer([
    ['m', '1', 'tt0000001'],
    // The same one twice is one.
    ['m', '1', 'tt0000001'],
    // Two different ones: a mistake somewhere, left for TMDB.
    ['m', '2', 'tt0000002'], ['m', '2', 'tt0000003'],
    // A person's id, a path and markup are not a title's id, and are
    // passed over: the title id beside one stands.
    ['m', '3', 'nm0000004'], ['m', '3', 'tt0000005'],
    ['m', '4', 'tt0000006/episodes'], ['m', '5', '<script>'],
    // A film and a series may share a number.
    ['t', '1', 'tt0000007'],
    // An id that is not a number is nobody's.
    ['m', '../x', 'tt0000008'], ['t', '', 'tt0000009'],
  ]))], [['movie_1', 'tt0000001'], ['movie_3', 'tt0000005'],
    ['tv_1', 'tt0000007']]);
  for (const junk of [null, {}, {results: {bindings: 'x'}},
    {results: {bindings: [null, {}, {m: {}}, {i: {value: 'tt1'}}]}}]) {
    assert.equal(wikipairs.pairsIn(junk).size, 0);
  }
  // Through a person: the doubtful title is asked of TMDB.
  const d = deps(personRoutes());
  d.wikidata = {'movie/990001': ['tt9900001', 'tt0000001'],
    'movie/990002': 'nm0000001', 'tv/770001': 'tt7700001'};
  const person = await personAnswer(d, TOKEN, '4401');
  assert.equal(d.calls.length, 1 + 6);
  assert.equal(person.record.titles.find((t) => t.tmdbId === 990001).imdb,
      'tt9900001', 'TMDB\'s own');
  assert.equal(d.db.docs.has('wikidataPairs/movie_990001'), false);
  assert.equal(d.db.docs.has('wikidataPairs/movie_990002'), false);
});

test('only whole positive numbers go into the query', () => {
  const q = wikipairs.queryFor([{media: 'movie', tmdbId: 7},
    {media: 'movie', tmdbId: '8" } DROP'}, {media: 'movie', tmdbId: -1},
    {media: 'movie', tmdbId: 1.5}, {media: 'tv', tmdbId: 9},
    {media: 'person', tmdbId: 10}]);
  assert.equal(q, 'SELECT * WHERE { { VALUES ?m { "7" } ?x wdt:P4947 ?m }'
    + ' UNION { VALUES ?t { "9" } ?x wdt:P4983 ?t } ?x wdt:P345 ?i }');
  // A kind with no ids is left out: the query service does not answer a
  // query with an empty list in time.
  assert.equal(wikipairs.queryFor([{media: 'tv', tmdbId: 9}]),
      'SELECT * WHERE { { VALUES ?t { "9" } ?x wdt:P4983 ?t } ?x wdt:P345 ?i }');
  assert.doesNotMatch(wikipairs.queryFor([{media: 'movie', tmdbId: 7}]),
      /\?t/);
  assert.equal(wikipairs.queryFor([{media: 'movie', tmdbId: 0}]), '');
  assert.deepEqual(wikipairs.PROPERTY, {movie: 'P4947', tv: 'P4983'});
  assert.equal(wikipairs.IMDB, 'P345');
  assert.equal(wikipairs.IDS, TITLES);
});

test('where TMDB\'s own answer is stored and Wikidata differs, TMDB\'s '
    + 'stands', async () => {
  const db = fakeDb();
  await personAnswer(deps(personRoutes(), db), TOKEN, '4401');
  const d = deps(personRoutes({...PERSON, id: 4403}), db);
  d.wikidata = {'movie/990001': 'tt0000099', 'movie/990004': 'tt9900004'};
  const answer = await personAnswer(d, TOKEN, '4403');
  const by = Object.fromEntries(answer.record.titles
      .map((t) => [t.tmdbId, t.imdb]));
  assert.equal(by[990001], 'tt9900001');
  assert.equal(by[990004], null, 'and so does a fresh "none" from TMDB');
  assert.equal(d.queries.length, 0, 'nothing was left to ask Wikidata');
});

test('a Wikidata that fails, refuses or is slow costs nothing: TMDB answers',
    async () => {
      const header = (value) => ({get: (name) =>
        (name === 'retry-after' ? value : null)});
      for (const [wikidata, line] of [
        [response(500, {}), 'wikidata pairs: Wikimedia answered 500'],
        [new TypeError('fetch failed https://query.wikidata.org/x'),
          'wikidata pairs: Wikimedia unreachable (TypeError)'],
        [{status: 200, ok: true, json: async () => {
          throw new SyntaxError('bad');
        }}, 'wikidata pairs: Wikimedia answer not understood'],
        [response(200, {results: 'x'}), null],
      ]) {
        const d = deps(personRoutes());
        d.wikidata = wikidata;
        let answer;
        const lines = await quietly(async () => {
          answer = await personAnswer(d, TOKEN, '4401');
        });
        assert.deepEqual(lines, line ? [line] : []);
        assert.equal(answer.partial, false);
        assert.equal(d.calls.length, 8);
        assert.equal(d.db.docs.has('wiki/_sparql'), false);
        assert.ok(!lines.join().includes('query.wikidata.org'));
      }
      // Refused for asking too fast: written down, and left alone until
      // it says.
      const db = fakeDb();
      const d = deps(personRoutes(), db);
      // It asks for five seconds. The request has eight, and still does
      // not sit them out: the query has four at most.
      d.wikidata = {status: 429, ok: false, headers: header('5'),
        json: async () => ({})};
      d.sleep = async () => {
        d.clock.t += 5000;
      };
      const lines = await quietly(async () => {
        const answer = await personAnswer(d, TOKEN, '4401');
        assert.equal(answer.partial, false);
      });
      assert.deepEqual(lines, ['wikidata pairs: Wikimedia busy']);
      assert.equal(d.queries.length, 1, 'a wait longer than its time is not sat out');
      assert.deepEqual(db.docs.get('wiki/_sparql'),
          {until: d.clock.t + 5 * 1000});
      const other = deps(personRoutes({...PERSON, id: 4403}), db);
      other.wikidata = {'movie/990004': 'tt9900004'};
      other.clock.t = d.clock.t + 4 * 1000;
      db.docs.delete('tmdbPairs/movie_990004');
      await personAnswer(other, TOKEN, '4403');
      assert.equal(other.queries.length, 0, 'resting');
      assert.equal(other.calls.length, 2);
      const later = deps(personRoutes({...PERSON, id: 4404}), db);
      later.wikidata = {'movie/990004': 'tt9900004'};
      later.clock.t = d.clock.t + 6 * 1000;
      db.docs.delete('tmdbPairs/movie_990004');
      await personAnswer(later, TOKEN, '4404');
      assert.equal(later.queries.length, 1);
      assert.equal(later.calls.length, 1);
    });

test('the query ends in four seconds or at the request\'s deadline, '
    + 'whichever is first', async () => {
  const d = deps(personRoutes());
  let left;
  const titles = [{media: 'movie', tmdbId: 1}];
  const real = AbortSignal.timeout;
  AbortSignal.timeout = (ms) => {
    left = ms;
    return real.call(AbortSignal, ms);
  };
  try {
    await wikipairs.wikidataPairs(d, titles, START + 60 * 1000);
    assert.equal(left, wikipairs.SECONDS * 1000);
    await wikipairs.wikidataPairs(d, titles, START + 1500);
    assert.equal(left, 1500);
    const lines = await quietly(async () => {
      // No answer is `null`, not "Wikidata has none of them".
      assert.equal(await wikipairs.wikidataPairs(d, titles, START), null);
    });
    assert.deepEqual(lines, ['wikidata pairs: Wikimedia too slow']);
    assert.equal(d.queries.length, 2, 'with no time left it is not asked');
    assert.equal((await wikipairs.wikidataPairs(d, [], START + 9)).size, 0);
    assert.equal((await wikipairs.wikidataPairs(d,
        [{media: 'movie', tmdbId: -1}], START + 9)).size, 0);
    assert.equal(d.queries.length, 2, 'nor with nothing to ask');
  } finally {
    AbortSignal.timeout = real;
  }
  assert.equal(wikipairs.SECONDS, 4);
});

test('the Wikidata pairings are loaded by the TMDB code alone', () => {
  const read = (name) =>
    fs.readFileSync(path.join(__dirname, '..', name), 'utf8');
  const users = fs.readdirSync(path.join(__dirname, '..'))
      .filter((name) => name.endsWith('.js'))
      .filter((name) => /require\(['"]\.\/wikipairs['"]\)/.test(read(name)));
  assert.deepEqual(users, ['tmdb.js']);
  // It reads Wikidata through the same request code as the facts do, and
  // that code does not load it back.
  assert.match(read('wikipairs.js'), /require\('\.\/wiki'\)/);
  assert.doesNotMatch(read('wiki.js'),
      /require\(['"]\.\/(wikipairs|tmdb|credits)['"]\)/);
});

test('a slow Wikidata gets a head start and no more: TMDB is asked '
    + 'meanwhile, least known first', async () => {
  const n = 3 * IN_FLIGHT;
  const db = fakeDb();
  const routes = personRoutes(prolific(n), filmIds(n));
  const d = deps(routes, db);
  d.headStartMs = 0;
  // Wikidata knows the best known twenty, and answers only when let.
  let answer;
  const waiting = new Promise((resolve) => {
    answer = resolve;
  });
  const known = Object.fromEntries(Array.from({length: IN_FLIGHT},
      (_, i) => [`movie/${i + 1}`, `tt${9000 + i}`]));
  d.wikidata = () => waiting.then(() => known);
  const asked = [];
  d.fetch = async (url) => {
    const at = url.slice('https://api.themoviedb.org/3/'.length);
    if (at.startsWith('person/')) return routes['person/4402'];
    asked.push(Number(at.split('/')[1]));
    // Wikidata answers while the first round to TMDB is on its way, and
    // that round comes back after it.
    if (asked.length === IN_FLIGHT) answer();
    if (asked.length <= IN_FLIGHT) {
      await waiting;
      await new Promise((resolve) => setImmediate(resolve));
    }
    return routes['movie/'](at);
  };
  const got = await personAnswer(d, TOKEN, '4402');
  assert.equal(got.partial, false);
  // The first round went to the least known twenty, from the end.
  assert.deepEqual(asked.slice(0, IN_FLIGHT).sort((a, b) => a - b),
      Array.from({length: IN_FLIGHT}, (_, i) => n - IN_FLIGHT + 1 + i));
  // After Wikidata answered: what it lacks, and nothing it gave.
  assert.deepEqual(asked.slice(IN_FLIGHT).sort((a, b) => a - b),
      Array.from({length: IN_FLIGHT}, (_, i) => IN_FLIGHT + 1 + i));
  assert.equal(asked.slice(IN_FLIGHT)[0], IN_FLIGHT + 1,
      'the best known of the rest first');
  assert.equal(got.record.titles[0].imdb, 'tt9000');
  assert.equal(db.docs.get('wikidataPairs/movie_1').imdb, 'tt9000');
  assert.deepEqual(kept(db, `tmdbAsks/${HOUR}`),
      {people: 1, pairs: 2 * IN_FLIGHT},
      'the allowance taken for what Wikidata then gave is given back');
  assert.equal(HEAD_START_MS, 1000);
});

test('with the head start, a Wikidata that answers in time spares TMDB '
    + 'every title it has', async () => {
  const d = deps(personRoutes());
  // Wikidata takes a moment, far less than its head start. TMDB is not
  // asked meanwhile, and the rest of the second is not waited out.
  const started = Date.now();
  const known = Object.fromEntries(Object.entries(IDS).filter(([, v]) => v));
  d.wikidata = async () => {
    await new Promise((resolve) => setTimeout(resolve, 20));
    assert.equal(d.calls.length, 1, 'TMDB has been asked for the list only');
    return known;
  };
  await personAnswer(d, TOKEN, '4401');
  assert.ok(Date.now() - started < HEAD_START_MS / 2);
  assert.deepEqual(d.calls.slice(1).map((c) => c.url.split('/3/')[1]),
      ['movie/990004/external_ids?']);
});

test('what TMDB failed on is still taken from a Wikidata that answers late',
    async () => {
      const d = deps(personRoutes(PERSON,
          {...IDS, 'tv/770002': () => response(500, {})}));
      d.headStartMs = 0;
      let answer;
      const waiting = new Promise((resolve) => {
        answer = resolve;
      });
      // It also has another id for a film TMDB has answered for by then.
      d.wikidata = () => waiting.then(() =>
        ({'tv/770002': 'tt7700002', 'movie/990001': 'tt42'}));
      const asking = personAnswer(d, TOKEN, '4401');
      // TMDB has been asked about all seven before Wikidata says a word.
      while (d.calls.length < 8) {
        await new Promise((resolve) => setImmediate(resolve));
      }
      answer();
      const got = await asking;
      assert.equal(got.partial, false);
      assert.equal(got.record.titles.find((t) => t.tmdbId === 770002).imdb,
          'tt7700002');
      assert.equal(got.record.passes, undefined);
      // What TMDB gave first stands in the list, and each store holds its
      // own source's answer.
      assert.equal(got.record.titles.find((t) => t.tmdbId === 990001).imdb,
          'tt9900001');
      assert.equal(d.db.docs.get('tmdbPairs/movie_990001').imdb, 'tt9900001');
      assert.equal(d.db.docs.get('wikidataPairs/movie_990001').imdb, 'tt42');
    });

test('a list fetched earlier does not replace one fetched later', async () => {
  const db = fakeDb();
  const routes = personRoutes();
  // This request's fetch of the list is slow. Another instance fetches
  // and stores the same person a second later, before this one is done.
  const later = deps(routes, db);
  later.clock.t = START + 1000;
  const slow = deps(routes, db);
  slow.db = Object.create(db);
  let first = true;
  slow.fetch = async (url) => {
    const at = url.slice('https://api.themoviedb.org/3/'.length);
    if (at.startsWith('person/') && first) {
      first = false;
      await personAnswer(later, TOKEN, '4401');
    }
    const hit = Object.keys(routes).find((prefix) => at.startsWith(prefix));
    return typeof routes[hit] === 'function' ? routes[hit](at) : routes[hit];
  };
  const answer = await personAnswer(slow, TOKEN, '4401');
  assert.equal(answer.fetchedAt, START);
  assert.equal(db.docs.get('tmdbPeople/4401').fetchedAt, START + 1000,
      'the later list is the one stored');
});

// --- Whose id is whose, and when TMDB is failing ------------------------------

/** A promise and the function that settles it. */
function held() {
  let open;
  const promise = new Promise((resolve) => {
    open = resolve;
  });
  return {promise, open};
}

/** Lets everything already due run: [turns] rounds of the event queue. */
async function pump(turns = 30) {
  for (let i = 0; i < turns; i++) {
    await new Promise((resolve) => setImmediate(resolve));
  }
}

test('an id TMDB gave while Wikidata was storing its own is never stored '
    + 'as Wikidata\'s, and nothing is written after the answer', async () => {
  // More titles than one batch, so Wikidata's ids are stored in two.
  const n = BATCH + 50;
  const db = fakeDb();
  const [wikidata, tmdb, storing, commit] = [held(), held(), held(), held()];
  // TMDB has an id of its own for every title but the last, for which it
  // has none.
  const ours = (i) => (i === n ? null : `tt${7000000 + i}`);
  const theirs = (i) => `tt${8000000 + i}`;
  // TMDB answers every title when let.
  const ids = Object.fromEntries(Array.from({length: n}, (_, i) =>
    [`movie/${i + 1}`,
      () => tmdb.promise.then(() => response(200, {imdb_id: ours(i + 1)}))]));
  const d = deps(personRoutes(prolific(n), ids), db);
  d.headStartMs = 0;
  // Wikidata has every title too, and answers when let.
  d.wikidata = () => wikidata.promise.then(() => Object.fromEntries(
      Array.from({length: n}, (_, i) => [`movie/${i + 1}`, theirs(i + 1)])));
  // The first batch written is held until let go.
  const batch = db.batch;
  let commits = 0;
  db.batch = () => {
    const b = batch();
    const real = b.commit;
    b.commit = async () => {
      if (commits++ === 0) {
        storing.open();
        await commit.promise;
      }
      return real();
    };
    return b;
  };
  let done = false;
  const asking = personAnswer(d, TOKEN, '4402').then((answer) => {
    done = true;
    return answer;
  });
  // TMDB is being asked about the twenty least known, which are in the
  // second batch, when Wikidata answers and starts storing the first.
  while (d.calls.length < 1 + IN_FLIGHT) await pump(1);
  wikidata.open();
  await storing.promise;
  // Now TMDB answers for those twenty, while the first batch is held.
  tmdb.open();
  await pump();
  assert.equal(done, false,
      'the answer waits for what Wikidata gave to be stored');
  commit.open();
  const answer = await asking;
  assert.equal(answer.partial, false);
  const asked = d.calls.slice(1).map((c) => Number(c.url.split('/')[5]));
  assert.equal(asked.length, IN_FLIGHT);
  assert.ok(asked.every((i) => i > BATCH), 'all of them in the second batch');
  const stored = (name) => [...db.docs].filter(([k]) => k.startsWith(name));
  // Every id stored as Wikidata's is the one Wikidata gave.
  assert.equal(stored('wikidataPairs/').length, n);
  for (const [name, doc] of stored('wikidataPairs/')) {
    assert.equal(doc.imdb, theirs(Number(name.split('_')[1])), name);
    assert.equal(doc.source, 'wikidata');
  }
  // What TMDB gave is stored as TMDB's, with TMDB's six months on it.
  assert.equal(stored('tmdbPairs/').length, IN_FLIGHT);
  for (const [name, doc] of stored('tmdbPairs/')) {
    assert.equal(doc.imdb, ours(Number(name.split('_')[1])), name);
    assert.equal(doc.source, 'tmdb');
    assert.deepEqual(doc.expiresAt, new Date(START +
      (doc.imdb ? PAIR_DAYS : PAIR_NONE_DAYS) * DAY), name);
  }
  assert.equal(db.docs.get(`tmdbPairs/movie_${n}`).imdb, null,
      'TMDB\'s "none" is stored as TMDB said it, for its fourteen days');
  // The list holds what came first for each title: Wikidata's.
  for (const t of answer.record.titles) {
    assert.equal(t.imdb, theirs(t.tmdbId));
  }
  assert.equal(db.docs.get('tmdbPeople/4402').record.oldest, undefined);
});

test('a Wikidata that answers after every title has its id is not waited '
    + 'for, and what it says then is dropped', async () => {
  const db = fakeDb();
  const d = deps(personRoutes(), db);
  d.headStartMs = 0;
  const wikidata = held();
  d.wikidata = () => wikidata.promise.then(() => ({'movie/990001': 'tt42'}));
  const answer = await personAnswer(d, TOKEN, '4401');
  assert.equal(answer.partial, false);
  assert.equal(d.queries.length, 1, 'it was asked, and not waited for');
  wikidata.open();
  await pump();
  assert.deepEqual([...db.docs.keys()]
      .filter((k) => k.startsWith('wikidataPairs/')), [],
  'nothing is written once the answer has gone');
  assert.equal(db.docs.get('tmdbPeople/4401').record.wikidata, undefined);
});

test('Wikidata is asked about a list once, not at every pass over what it '
    + 'lacked', async () => {
  const db = fakeDb();
  // TMDB keeps failing on one title, so the list stays partial.
  const d = deps(personRoutes(PERSON,
      {...IDS, 'tv/770002': () => response(500, {})}), db);
  d.wikidata = {'movie/990001': 'tt9900001'};
  assert.equal((await personAnswer(d, TOKEN, '4401')).partial, true);
  assert.equal(d.queries.length, 1);
  assert.equal(db.docs.get('tmdbPeople/4401').record.wikidata, true);
  for (let pass = 2; pass < PASSES; pass++) {
    d.clock.t += PASS_MINUTES * 60 * 1000;
    assert.equal((await personAnswer(d, TOKEN, '4401')).partial, true);
  }
  assert.equal(d.queries.length, 1, 'what it lacked it is not asked again');
  // The list is fetched afresh within a day, and Wikidata asked then: it
  // gains pairings.
  d.clock.t = START + PARTIAL_HOURS * 60 * 60 * 1000;
  await personAnswer(d, TOKEN, '4401');
  assert.equal(d.queries.length, 2);
  // The app sees nothing of the mark.
  assert.ok(PARTIAL_HOURS <= 24);
});

test('a Wikidata that did not answer is asked again at the next pass',
    async () => {
      for (const silent of [
        response(500, {}),
        // An answer with no list of rows is no answer.
        response(200, {results: 'x'}),
      ]) {
        const db = fakeDb();
        const d = deps(personRoutes(PERSON,
            {...IDS, 'tv/770002': () => response(500, {})}), db);
        d.wikidata = silent;
        await quietly(() => personAnswer(d, TOKEN, '4401'));
        assert.equal(db.docs.get('tmdbPeople/4401').record.wikidata,
            undefined);
        d.wikidata = {'tv/770002': 'tt7700002'};
        d.clock.t += PASS_MINUTES * 60 * 1000;
        const answer = await personAnswer(d, TOKEN, '4401');
        assert.equal(d.queries.length, 2);
        assert.equal(answer.partial, false);
        assert.equal(await wikipairs.wikidataPairs(
            {...d, fetch: async () => silent, now: d.now},
            [{media: 'movie', tmdbId: 1}], d.clock.t + 9000).catch(() => 0),
        null);
      }
      // "Resting after a refusal" is no answer either.
      const db = fakeDb();
      const d = deps(personRoutes(), db);
      db.docs.set('wiki/_sparql', {until: START + 1});
      assert.equal(await wikipairs.wikidataPairs(d,
          [{media: 'movie', tmdbId: 1}], START + 9000), null);
      assert.equal(d.queries.length, 0);
    });

test('TMDB failing on every translation never makes a person whole, '
    + 'however few titles are left', async () => {
  const db = fakeDb();
  // Seven titles, fewer than GIVE_UP, and TMDB answers 500 for each, as
  // it does for any other title.
  const routes = {
    'person/4401': response(200, PERSON),
    'movie/': () => response(500, {}),
    'tv/': () => response(500, {}),
  };
  assert.ok(personOf(PERSON).titles.length <= GIVE_UP);
  const d = deps(routes, db);
  await quietly(async () => {
    for (let ask = 0; ask < 2 * PASSES; ask++) {
      const calls = d.calls.length;
      const answer = await personAnswer(d, TOKEN, '4401');
      assert.equal(answer.partial, true, `ask ${ask}`);
      assert.equal(translated(answer.record), 0);
      // Asked: the list the first time, the seven, and the canary.
      assert.equal(d.calls.length - calls, (ask ? 0 : 1) + 7 + 1);
      assert.equal(d.calls.at(-1).url.split('/3/')[1], `${CANARY}?`);
      // It rests a minute, not the ten of a pass that counted.
      assert.equal(db.docs.get('tmdbPeople/4401').record.again,
          d.clock.t + WAIT_SECONDS * 1000);
      d.clock.t += PASS_MINUTES * 60 * 1000;
    }
  });
  assert.equal(db.docs.get('tmdbPeople/4401').record.passes, undefined);
  // TMDB answering other titles while these seven keep failing is the
  // seven failing: they are given up after PASSES passes.
  const back = deps({
    'person/4401': response(200, PERSON),
    [CANARY]: response(200, {imdb_id: 'tt0137523'}),
    'movie/': () => response(500, {}),
    'tv/': () => response(500, {}),
  }, db);
  back.clock.t = d.clock.t;
  for (let pass = 1; pass <= PASSES; pass++) {
    const answer = await personAnswer(back, TOKEN, '4401');
    assert.equal(answer.partial, pass < PASSES, `pass ${pass}`);
    assert.equal(db.docs.get('tmdbPeople/4401').record.passes, pass);
    back.clock.t += PASS_MINUTES * 60 * 1000;
  }
});

test('a pass in which TMDB answered some title needs no canary', async () => {
  const d = deps(personRoutes(PERSON,
      {...IDS, 'tv/770002': () => response(500, {})}));
  await personAnswer(d, TOKEN, '4401');
  assert.ok(!d.calls.some((c) => c.url.includes(CANARY)));
  assert.equal(d.db.docs.get('tmdbPeople/4401').record.passes, 1);
});
