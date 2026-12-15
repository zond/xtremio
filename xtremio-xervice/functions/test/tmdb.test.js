// `node --test` from functions/: `tmdb.js` against a Firestore and a TMDB
// that live in this file. Nothing here needs node_modules.
//
// `fixtures/tmdb-movie.json` is an invented film in TMDB's shape.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const {
  titleFor,
  recordOf,
  creditsOf,
  credentials,
  MAX_AGE_DAYS,
  SETTLED_DAYS,
  RECENT_DAYS,
  UNKNOWN_DAYS,
  RETRY_MINUTES,
} = require('../tmdb');

const fixture = (name) =>
  fs.readFileSync(path.join(__dirname, 'fixtures', name), 'utf8');
const MOVIE = JSON.parse(fixture('tmdb-movie.json'));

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

function fakeDb() {
  const docs = new Map();
  return {
    docs,
    collection: (name) => ({
      doc: (id) => ({
        async get() {
          const p = `${name}/${id}`;
          return {exists: docs.has(p), data: () => structuredClone(docs.get(p))};
        },
        async set(data) {
          docs.set(`${name}/${id}`, structuredClone(data));
        },
      }),
    }),
  };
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
      const answer = hit ? routes[hit] : response(404, {});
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
  assert.deepEqual(film.crew.map((c) => c.department),
      ['Directing', 'Directing', 'Writing', 'Writing', 'Writing', 'Sound']);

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
