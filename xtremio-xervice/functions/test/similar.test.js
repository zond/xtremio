// `node --test` from functions/: the similar route against a Firestore, a
// Cinemeta, a Wikidata, a Wikipedia, an OpenAI and a Gemini that live in
// this file. Nothing
// here needs node_modules.

const test = require('node:test');
const assert = require('node:assert/strict');

const fs = require('node:fs');
const path = require('node:path');

const {
  handler,
  revalidatePass,
  question,
  REVALIDATE_BATCH,
  REVALIDATE_TRIES,
  QUESTION_VERSION,
  STORE,
  MODEL,
  FALLBACK_MODEL,
  FACTS_FROM,
  FACTLESS_DAYS,
  FACTLESS_TRIES,
  FACTS_FAILED_HOURS,
  FACTS_FAILED_CAP_DAYS,
  FACTS_SECONDS,
  FACTS_PASS_SECONDS,
  ASK_SECONDS,
  askSeconds,
  sameTitle,
  WAIT_PARAM,
  WAIT_MAX_SECONDS,
  WAIT_MARGIN_SECONDS,
  REQUEST_SECONDS,
  FALLBACK_SECONDS,
  STORE_SECONDS,
  CINEMETA_SECONDS,
  TITLE_SECONDS,
  PASS_SECONDS,
  OUTPUT_TOKENS,
  REFRESH_DAYS,
  FIRST_ASK_CAP,
  REASK_CAP,
  titlesIn,
  titlesInOpenai,
  SOURCES,
  CLAIM_SECONDS,
  CACHE_CURRENT,
  CACHE_STALE,
} = require('../similar');

const fixture = (name) =>
  fs.readFileSync(path.join(__dirname, 'fixtures', name), 'utf8');

const KEYS = {
  openai: 'sk-the-openai-key',
  gemini: 'the-gemini-key',
};
const ID = 'tt0267287';
const DOC = `similar/${STORE}_movie_${ID}`;
const START = Date.UTC(2026, 9, 11, 12);
const DAY = 24 * 60 * 60 * 1000;
const HOUR = 60 * 60 * 1000;

/** The UTC day on [d]'s clock, as the counters are named. */
const day = (d) => new Date(d.clock.t).toISOString().slice(0, 10);

/** The part of Firestore the route uses, kept in a Map; optimistic
 * transactions as Firestore's are. */
function fakeDb() {
  const docs = new Map();
  const versions = new Map();
  const write = (path, data) => {
    docs.set(path, structuredClone(data));
    versions.set(path, (versions.get(path) ?? 0) + 1);
  };
  const snapshot = (path) => ({
    exists: docs.has(path),
    data: () => structuredClone(docs.get(path)),
  });
  const ref = (path) => ({
    path,
    id: path.slice(path.indexOf('/') + 1),
    async get() {
      return snapshot(path);
    },
    async set(data) {
      write(path, data);
    },
    async delete() {
      docs.delete(path);
      versions.set(path, (versions.get(path) ?? 0) + 1);
    },
  });
  return {
    docs,
    collection: (name) => ({
      doc: (id) => ref(`${name}/${id}`),
      // `orderBy(field).limit(n).get()`, which is all the pass asks.
      orderBy: (field) => ({
        limit: (n) => ({
          async get() {
            const rows = [...docs.keys()]
                .filter((path) => path.startsWith(`${name}/`))
                .map((path) => ({id: path.slice(name.length + 1),
                  data: () => structuredClone(docs.get(path))}))
                .sort((a, b) => a.data()[field] - b.data()[field]);
            return {docs: rows.slice(0, n)};
          },
        }),
      }),
    }),
    async runTransaction(fn) {
      for (;;) {
        const read = new Map();
        const writes = [];
        const result = await fn({
          get: async (r) => {
            read.set(r.path, versions.get(r.path) ?? 0);
            await null;
            return snapshot(r.path);
          },
          set: (r, data) => writes.push([r.path, data]),
        });
        if ([...read].every(([path, v]) => (versions.get(path) ?? 0) === v)) {
          for (const [path, data] of writes) write(path, data);
          return result;
        }
      }
    },
  };
}

function response(status, body) {
  return {status, ok: status >= 200 && status < 300, json: async () => body};
}

const named = (titles) => JSON.stringify({
  titles: titles.map((title) => ({title, year: 1999, kind: 'film',
    why: 'alike'})),
});

/** An answer from OpenAI's Responses API naming [titles]. */
function luna(...titles) {
  return response(200, {status: 'completed', output: [
    {type: 'reasoning', summary: []},
    {type: 'message', content: [{type: 'output_text', text: named(titles)}]},
  ]});
}

/** A Gemini answer naming [titles]. */
function gemini(...titles) {
  return response(200,
      {candidates: [{content: {parts: [{text: named(titles)}]}}]});
}

const AVALON_META = {
  name: 'Avalon',
  releaseInfo: '2001',
  description: 'A woman plays an illegal war game  to find what is real.',
  genres: ['Drama', 'Fantasy'],
  runtime: '107 min',
  country: 'Japan, Poland',
  director: ['Mamoru Oshii'],
  writer: ['Kazunori Itô'],
  cast: ['Malgorzata Foremniak', 'Wladyslaw Kowalski'],
};
/**
 * Cinemeta answering every id with [meta], as its entry for that id: the
 * id and the kind asked for are the entry's own.
 */
const cinemeta = (meta) => (id, type) =>
  response(200, {meta: {...meta, id, imdb_id: id, type}});

const AVALON = cinemeta(AVALON_META);

/** Cinemeta's entry for a title it has only a name for. */
const NAMED_ONLY = cinemeta({name: 'Avalon', releaseInfo: '2001'});

// An invented film as Wikidata and Wikipedia answer about it, and what the
// bench asks about it (see `wiki.test.js` for where the fixture is from).
const WIKI = JSON.parse(fixture('wiki-movie.json'));

/** Which answer in a wiki fixture [url] asks for. */
function wikiKind(url) {
  const u = new URL(url);
  if (u.hostname === 'en.wikipedia.org') return 'lead';
  if (u.searchParams.get('list') === 'search') return 'search';
  return u.searchParams.get('props') === 'labels' ? 'labels' : 'entity';
}

/** A Wikidata and a Wikipedia that know every title as the fixture's. */
const wikiKnows = (url) => response(200, WIKI[wikiKind(url)]);

/** A Wikidata with no item for any title. */
const wikiKnowsNothing = () => response(200, {query: {search: []}});

const isWiki = (url) => url.startsWith('https://www.wikidata.org/') ||
  /^https:\/\/[a-z-]+\.wikipedia\.org\//.test(url);

/** A request given [ms] that did not answer in them, as `fetch` fails. */
function timedOut() {
  const error = new Error('The operation was aborted due to timeout');
  error.name = 'TimeoutError';
  return error;
}

/**
 * Deps over [db]. Cinemeta answers `d.meta`, a response or a function of
 * the id and kind. `d.takes` is how long each service takes to answer on
 * the test's clock, in ms by `cinemeta`, `wiki` (a request), `openai` and
 * `gemini`; one given less time than that fails as a timeout when its
 * time is up. `d.gave` is what each request but Wikimedia's was given. Wikidata and Wikipedia
 * answer `d.wiki(url)`, and know nothing unless a test says so. Nothing
 * else may be fetched: a request to TMDB fails the test. OpenAI answers
 * [answers] in turn, or `d.model()` when a test sets one; `asked` counts
 * those calls.
 * Gemini answers `d.fallback` in turn; `fellBack` counts those. Every
 * request is kept in `d.calls`.
 */
function deps(db, answers) {
  const clock = {t: START};
  const take = (queue) => {
    const next = queue.shift() ?? response(500, {});
    if (next instanceof Error) throw next;
    return next;
  };
  const d = {
    db,
    clock,
    asked: 0,
    fellBack: 0,
    calls: [],
    meta: AVALON,
    wiki: wikiKnowsNothing,
    fallback: [],
    takes: {},
    gave: [],
    now: () => clock.t,
    sleep: async (ms) => {
      clock.t += ms;
    },
    signal: (ms) => ({ms}),
    fetch: async (url, init) => {
      d.calls.push({url, init});
      const service = url.startsWith('https://v3-cinemeta.strem.io/') ?
        'cinemeta' : isWiki(url) ? 'wiki' :
        url.startsWith('https://generativelanguage.googleapis.com/') ?
        'gemini' : 'openai';
      const takes = d.takes[service] ?? 0;
      if (service === 'wiki') {
        clock.t += takes;
        return d.wiki(url);
      }
      const given = init?.signal?.ms;
      assert.ok(given > 0, `${service} was given no time limit`);
      d.gave.push({service, ms: given, at: clock.t - START});
      if (service === 'openai') d.asked++;
      if (service === 'gemini') d.fellBack++;
      if (takes >= given) {
        clock.t += given;
        throw timedOut();
      }
      clock.t += takes;
      if (service === 'cinemeta') {
        const [, type, id] = /\/meta\/(\w+)\/(\w+)\.json$/.exec(url);
        return typeof d.meta === 'function' ? d.meta(id, type) : d.meta;
      }
      if (service === 'gemini') return take(d.fallback);
      assert.equal(url, 'https://api.openai.com/v1/responses');
      return d.model ? d.model() : take(answers);
    },
  };
  return d;
}

/** What the model was sent in the request numbered [n] to it. */
function sent(d, n = 0) {
  const call = d.calls.filter((c) => c.url.includes('api.openai.com'))[n];
  return JSON.parse(call.init.body);
}

function fakeRes() {
  return {
    statusCode: 200,
    headers: {},
    body: undefined,
    status(code) {
      this.statusCode = code;
      return this;
    },
    set(name, value) {
      this.headers[name] = value;
      return this;
    },
    json(body) {
      this.body = body;
      return this;
    },
  };
}

const SECRETS = Object.fromEntries(Object.entries(KEYS)
    .map(([name, value]) => [name, {value: () => value}]));

/** One request, with [query] as Express parses one; resolves when the
 * handler is done, background work and all. `res.body` is what the viewer
 * got. */
async function get(d, id = ID, type = 'movie', query = {}) {
  const res = fakeRes();
  await handler(SECRETS, () => d)({params: {type, id}, query}, res);
  return res;
}

/** [get] from a caller that says it waits [seconds]. */
const getWaiting = (d, seconds, id = ID) =>
  get(d, id, 'movie', {[WAIT_PARAM]: String(seconds)});

/** A document answered by another model. */
function storeOld(db) {
  db.docs.set(DOC, {
    status: 'ready',
    titles: [{title: 'Old', year: 1990, kind: 'film', why: 'old'}],
    model: 'gemini-old',
    version: QUESTION_VERSION,
    answeredAt: new Date(START - 1000),
  });
}

function quietly(fn) {
  return async () => {
    const [log, warn] = [console.log, console.warn];
    console.log = () => {};
    console.warn = () => {};
    try {
      await fn();
    } finally {
      console.log = log;
      console.warn = warn;
    }
  };
}

test('a first ask is stored with the model and answered with it', async () => {
  const db = fakeDb();
  const d = deps(db, [luna('Ghost in the Shell')]);
  const res = await get(d);
  assert.equal(res.statusCode, 200);
  assert.deepEqual(res.body.titles.map((t) => t.title), ['Ghost in the Shell']);
  assert.equal(res.body.model, MODEL);
  assert.equal(res.body.version, QUESTION_VERSION);
  assert.equal(res.headers['Cache-Control'], CACHE_CURRENT);
  assert.match(CACHE_CURRENT, /stale-while-revalidate=/);
  assert.equal(db.docs.get(DOC).model, MODEL);
  assert.equal(d.asked, 1);
});

test('the same model is served and nothing is asked', async () => {
  const db = fakeDb();
  const d = deps(db, [luna('Ghost in the Shell')]);
  await get(d);
  const again = await get(d);
  assert.deepEqual(again.body.titles.map((t) => t.title), ['Ghost in the Shell']);
  assert.equal(again.headers['Cache-Control'], CACHE_CURRENT);
  assert.equal(d.asked, 1);
  assert.equal(db.docs.has('similarReasks/2026-10-11'), false);
});

const QUEUE = `similarRevalidate/${STORE}_movie_${ID}`;

/** A title answered by another model, under [id]. */
function storeOldAt(db, id) {
  db.docs.set(`similar/${STORE}_movie_${id}`, {
    status: 'ready',
    titles: [{title: 'Old', year: 1990, kind: 'film', why: 'old'}],
    model: 'gemini-old',
    version: QUESTION_VERSION,
    answeredAt: new Date(START - 1000),
  });
}

test('a stale read is served at once, queued once, and asks nothing',
    async () => {
      const db = fakeDb();
      storeOld(db);
      const d = deps(db, [luna('New')]);
      const res = await get(d);
      assert.deepEqual(res.body.titles.map((t) => t.title), ['Old']);
      assert.equal(res.body.model, 'gemini-old');
      assert.equal(res.headers['Cache-Control'], CACHE_STALE);
      assert.equal(d.asked, 0, 'no model call in the request');
      assert.deepEqual(db.docs.get(QUEUE),
          {type: 'movie', id: ID, markedAt: START, tries: 0});

      d.clock.t += 5000;
      await get(d);
      assert.equal(db.docs.get(QUEUE).markedAt, START, 'queued once');
      assert.equal(d.asked, 0);
      assert.equal(db.docs.get(DOC).model, 'gemini-old');
    });

test('the scheduled pass re-asks queued titles, replaces them, empties the '
    + 'queue, and logs one line each', async () => {
  const db = fakeDb();
  storeOld(db);
  const d = deps(db, [luna('New')]);
  await get(d);
  const lines = [];
  const log = console.log;
  console.log = (...args) => lines.push(args.join(' '));
  try {
    assert.equal(await revalidatePass(d, KEYS), 1);
  } finally {
    console.log = log;
  }
  assert.equal(d.asked, 1);
  assert.equal(db.docs.get(DOC).model, MODEL);
  assert.deepEqual(db.docs.get(DOC).titles.map((t) => t.title), ['New']);
  assert.equal(db.docs.has(QUEUE), false);
  assert.equal(db.docs.get('similarReasks/2026-10-11').n, 1);
  assert.equal(lines.length, 1);
  for (const part of [ID, 'gemini-old', MODEL]) {
    assert.ok(lines[0].includes(part), lines[0]);
  }
  const after = await get(d);
  assert.equal(after.body.model, MODEL);
  assert.equal(after.headers['Cache-Control'], CACHE_CURRENT);
});

test('a pass takes at most its batch, oldest first', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.model = () => luna('New');
  const ids = [];
  for (let i = 0; i < REVALIDATE_BATCH + 3; i++) {
    const id = `tt${1000 + i}`;
    ids.push(id);
    storeOldAt(db, id);
    await get(d, id);
    d.clock.t += 1;
  }
  assert.equal(d.asked, 0);
  assert.equal(await revalidatePass(d, KEYS), REVALIDATE_BATCH);
  assert.equal(d.asked, REVALIDATE_BATCH);
  const left = [...db.docs.keys()].filter((p) =>
    p.startsWith('similarRevalidate/'));
  assert.deepEqual(left.sort(), ids.slice(REVALIDATE_BATCH)
      .map((id) => `similarRevalidate/${STORE}_movie_${id}`));
  assert.equal(await revalidatePass(d, KEYS), 3);
}));

test('a pass stops at the day\'s cap, and the next day goes on',
    quietly(async () => {
      const db = fakeDb();
      const d = deps(db, []);
      d.model = () => luna('New');
      for (const id of ['tt1', 'tt2', 'tt3']) {
        storeOldAt(db, id);
        await get(d, id);
      }
      db.docs.set('similarReasks/2026-10-11', {n: REASK_CAP - 1});
      assert.equal(await revalidatePass(d, KEYS), 1);
      assert.equal(db.docs.get('similarReasks/2026-10-11').n, REASK_CAP);
      assert.equal(await revalidatePass(d, KEYS), 0);
      assert.equal(d.asked, 1);
      d.clock.t += 24 * 60 * 60 * 1000;
      assert.equal(await revalidatePass(d, KEYS), 2);
      assert.equal(d.asked, 3);
    }));

test('a failed re-ask keeps the answer and the queue entry, a few times',
    quietly(async () => {
      const db = fakeDb();
      storeOld(db);
      const d = deps(db, [response(500, {}), response(500, {}),
        response(500, {}), luna('Never')]);
      await get(d);
      for (let pass = 1; pass <= REVALIDATE_TRIES; pass++) {
        d.clock.t += CLAIM_SECONDS * 1000 + 1;
        await revalidatePass(d, KEYS);
        assert.equal(db.docs.get(DOC).model, 'gemini-old');
        assert.deepEqual(db.docs.get(DOC).titles.map((t) => t.title), ['Old']);
        assert.equal(db.docs.has(QUEUE), pass < REVALIDATE_TRIES, `pass ${pass}`);
      }
      assert.equal(d.asked, REVALIDATE_TRIES);
    }));

test('a title held by a claim is left for the next pass', quietly(async () => {
  const db = fakeDb();
  storeOld(db);
  const d = deps(db, [response(500, {}), luna('New')]);
  await get(d);
  await revalidatePass(d, KEYS);
  await revalidatePass(d, KEYS);
  assert.equal(d.asked, 1, 'held while the claim stands');
  d.clock.t += CLAIM_SECONDS * 1000 + 1;
  await revalidatePass(d, KEYS);
  assert.equal(d.asked, 2);
  assert.equal(db.docs.get(DOC).model, MODEL);
}));

test('a queued title already re-answered just leaves the queue', async () => {
  const db = fakeDb();
  storeOld(db);
  const d = deps(db, []);
  await get(d);
  db.docs.set(DOC, {...db.docs.get(DOC), model: MODEL});
  assert.equal(await revalidatePass(d, KEYS), 0);
  assert.equal(d.asked, 0);
  assert.equal(db.docs.has(QUEUE), false);
});

test('no key is ever logged, and none is ever in a URL', async () => {
  const lines = [];
  const urls = [];
  const [log, warn] = [console.log, console.warn];
  console.log = console.warn = (...args) => lines.push(args.join(' '));
  // Every service failing with every key in the error, as a fetch error
  // that quotes its request would.
  const all = Object.values(KEYS).join(' ');
  const failing = (d) => {
    const real = d.fetch;
    d.fetch = async (url, init) => {
      urls.push(url);
      if (url.startsWith('https://v3-cinemeta.strem.io/')) {
        return real(url, init);
      }
      throw new TypeError(`fetch failed ${url} key=${all}`);
    };
    return d;
  };
  const bodies = [];
  try {
    const db = fakeDb();
    // A first ask: the facts, the model and the fallback all fail.
    bodies.push((await get(failing(deps(db, [])))).body);
    // A re-ask in the scheduled pass failing the same way.
    storeOld(db);
    const d = failing(deps(db, []));
    await get(d);
    await revalidatePass(d, KEYS);
    // And a first ask that works, for the URLs of a good day.
    const good = deps(fakeDb(), [luna('Fine')]);
    good.wiki = wikiKnows;
    await get(good);
    urls.push(...good.calls.map((c) => c.url));
  } finally {
    console.log = log;
    console.warn = warn;
  }
  assert.ok(lines.length >= 4, lines.join('\n'));
  assert.ok(urls.some((url) => url.includes('wikidata')));
  assert.ok(urls.some((url) => url.includes('wikipedia')));
  assert.ok(urls.some((url) => url.includes('openai')));
  assert.ok(urls.some((url) => url.includes('googleapis')));
  for (const text of [...lines, ...urls, JSON.stringify(bodies)]) {
    for (const key of Object.values(KEYS)) {
      assert.ok(!text.includes(key), text);
    }
  }
});

test('oldest queued first, whatever order they were written in',
    quietly(async () => {
      const db = fakeDb();
      const d = deps(db, []);
      d.model = () => luna('New');
      // Written newest first.
      for (const [id, markedAt] of [['tt3', 30], ['tt2', 20], ['tt1', 10]]) {
        storeOldAt(db, id);
        db.docs.set(`similarRevalidate/${STORE}_movie_${id}`,
            {type: 'movie', id, markedAt, tries: 0});
      }
      assert.equal(await revalidatePass(d, KEYS, 1), 1);
      assert.equal(db.docs.get(`similar/${STORE}_movie_tt1`).model,
          MODEL);
      assert.equal(db.docs.get(`similar/${STORE}_movie_tt3`).model,
          'gemini-old');
    }));

test('a cap another pass spent meanwhile stops this one', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.model = () => {
    // Another pass, overlapping this one, spends the rest of the day.
    db.docs.set('similarReasks/2026-10-11', {n: REASK_CAP});
    return luna('New');
  };
  for (const id of ['tt1', 'tt2', 'tt3']) {
    storeOldAt(db, id);
    await get(d, id);
  }
  assert.equal(await revalidatePass(d, KEYS), 1);
  assert.equal(d.asked, 1);
  assert.equal(db.docs.get('similarReasks/2026-10-11').n, REASK_CAP);
}));

// --- The question, the facts and the two models ---------------------------

test('the model is asked at OpenAI, for a schema, with the key in a header',
    async () => {
      const d = deps(fakeDb(), [luna('Ghost in the Shell')]);
      await get(d);
      const call = d.calls.find((c) => c.url.includes('api.openai.com'));
      assert.equal(call.init.headers.Authorization, `Bearer ${KEYS.openai}`);
      const body = sent(d);
      assert.equal(body.model, MODEL);
      assert.equal(body.model, 'gpt-6-luna');
      assert.match(body.instructions, /Real, released titles only/);
      assert.equal(body.text.format.type, 'json_schema');
      assert.equal(body.text.format.strict, true);
      assert.deepEqual(body.text.format.schema.properties.titles.items.required,
          ['title', 'year', 'kind', 'why']);
      assert.equal(body.temperature, undefined);
    });

test('a film Wikipedia describes is asked about with the bench\'s own '
  + 'question', async () => {
  const db = fakeDb();
  const d = deps(db, [luna('Ida')]);
  d.meta = cinemeta({name: 'The Salt Road', releaseInfo: '2018'});
  d.wiki = wikiKnows;
  const res = await get(d);
  // `told_prompt(target, sourced_facts("W", …), before=FALLBACK)` in
  // tool/recommendations/blind_bench.py, run on the fixture.
  assert.equal(sent(d).input + '\n', fixture('wiki-movie.question.txt'));
  assert.equal(db.docs.get(DOC).facts, 'wiki');
  assert.equal(db.docs.get(DOC).version, QUESTION_VERSION);
  assert.equal(db.docs.get(DOC).factTries, undefined);
  assert.equal(db.docs.get(DOC).factsFailed, undefined);
  assert.equal(res.body.version, QUESTION_VERSION);
});

test('a series is asked about as a series, with a series\' facts',
    async () => {
      const d = deps(fakeDb(), [luna('Borgen')]);
      d.meta = cinemeta({name: 'Night Ferry', releaseInfo: '2026–'});
      const item = (id) => ({rank: 'normal', mainsnak: {snaktype: 'value',
        datavalue: {value: {id}}}});
      const answers = {
        search: {query: {search: [{title: 'Q7'}]}},
        entity: {entities: {Q7: {
          claims: {
            P170: [item('Q8')],
            P161: [item('Q9')],
            P580: [{rank: 'normal', mainsnak: {snaktype: 'value',
              datavalue: {value: {time: '+2026-09-01T00:00:00Z'}}}}],
          },
          sitelinks: {enwiki: {title: 'Night Ferry (TV series)'}},
        }}},
        labels: {entities: {Q8: {labels: {en: {value: 'Karin Maker'}}},
          Q9: {labels: {en: {value: 'Lead Actor'}}}}},
        lead: {query: {pages: [{extract: 'A ferry crew keeps a secret.'}]}},
      };
      d.wiki = (url) => {
        if (wikiKind(url) === 'search') {
          assert.match(url, /P345%3Dtt7700001/);
        }
        return response(200, answers[wikiKind(url)]);
      };
      await get(d, 'tt7700001', 'series');
      const input = sent(d).input;
      assert.ok(input.startsWith('Name 10 television series or films to ' +
        'watch next for someone who loved Night Ferry (2026).'), input);
      assert.ok(input.endsWith([
        'do not include the series itself.',
        '',
        'If you know this series, answer from what you know of it and ' +
          'ignore the notes below. If you do not, use them.',
        '',
        'What is known about it:',
        'Summary: A ferry crew keeps a secret.',
        'Year: 2026',
        'Created by: Karin Maker',
        'Cast: Lead Actor',
      ].join('\n')), input);
    });

test('a title Wikidata has no item for is asked about by name alone',
    async () => {
      const db = fakeDb();
      const d = deps(db, [luna('Ghost in the Shell')]);
      const res = await get(d);
      assert.equal(res.statusCode, 200);
      assert.equal(sent(d).input, question('Avalon (2001)', 'film'));
      assert.ok(!sent(d).input.includes('What is known'));
      assert.equal(db.docs.get(DOC).facts, false);
      assert.equal(db.docs.get(DOC).factTries, 1);
      assert.equal(db.docs.get(DOC).factsFailed, undefined);
    });

test('nothing Cinemeta says of a title but its name and year reaches a '
  + 'model', async () => {
  // Cinemeta's description is often TMDB's overview, word for word.
  for (const wiki of [wikiKnows, wikiKnowsNothing]) {
    const d = deps(fakeDb(), [response(500, {})]);
    d.fallback = [gemini('Ghost in the Shell')];
    d.wiki = wiki;
    await quietly(() => get(d))();
    assert.equal(d.asked + d.fellBack, 2);
    for (const call of d.calls) {
      if (call.url.includes('cinemeta') || isWiki(call.url)) continue;
      const body = call.init.body;
      for (const told of ['illegal war game', 'Fantasy', '107', 'Japan',
        'Oshii', 'Kazunori', 'Foremniak', 'Kowalski']) {
        assert.ok(!body.includes(told), told);
      }
    }
  }
});

test('the facts failing does not stop the answer, which is asked again '
  + 'the next day', quietly(async () => {
  for (const failure of [() => response(500, {}), () => {
    throw new TypeError('fetch failed');
  }]) {
    const db = fakeDb();
    const d = deps(db, []);
    d.model = () => luna('A guess');
    d.wiki = failure;
    const res = await get(d);
    assert.equal(res.statusCode, 200);
    assert.equal(sent(d).input, question('Avalon (2001)', 'film'));
    assert.equal(db.docs.get(DOC).facts, false);
    assert.equal(db.docs.get(DOC).factsFailed, true);
    d.clock.t = START + FACTS_FAILED_HOURS * 60 * 60 * 1000 - 1000;
    assert.equal((await get(d)).headers['Cache-Control'], CACHE_CURRENT);
    d.clock.t += 2000;
    assert.equal((await get(d)).headers['Cache-Control'], CACHE_STALE);
    d.wiki = wikiKnows;
    assert.equal(await revalidatePass(d, KEYS), 1);
    assert.equal(db.docs.get(DOC).facts, 'wiki');
    assert.equal(db.docs.get(DOC).factsFailed, undefined);
  }
}));

test('a title with no item is not asked again the next day', async () => {
  const d = deps(fakeDb(), [luna('A guess')]);
  await get(d);
  d.clock.t += FACTLESS_DAYS * DAY - 1000;
  assert.equal((await get(d)).headers['Cache-Control'], CACHE_CURRENT);
});

test('the facts are asked for only once Cinemeta has the title',
    quietly(async () => {
      const d = deps(fakeDb(), [luna('Ida')]);
      d.wiki = wikiKnows;
      await get(d);
      const order = d.calls.map((c) => (c.url.includes('cinemeta') ?
        'cinemeta' : isWiki(c.url) ? 'wiki' : 'model'));
      assert.deepEqual(order,
          ['cinemeta', 'wiki', 'wiki', 'wiki', 'wiki', 'model']);

      // An id Cinemeta has no title for costs Wikimedia nothing.
      for (const none of [response(404, {}), response(200, {meta: {}}),
        response(200, {meta: {id: 'tt9', name: null}})]) {
        const unknown = deps(fakeDb(), [luna('Never')]);
        unknown.wiki = wikiKnows;
        unknown.meta = none;
        const res = await get(unknown);
        assert.equal(res.statusCode, 404);
        assert.equal(unknown.calls.filter((c) => isWiki(c.url)).length, 0);
        assert.equal(unknown.asked, 0);
      }
    }));

test('the scheduled pass gives the facts longer than a request does',
    quietly(async () => {
      const db = fakeDb();
      const d = deps(db, []);
      d.model = () => luna('Answer');
      // Busy for longer than a request waits, and less than a pass does.
      const wait = String(FACTS_SECONDS + 1);
      assert.ok(FACTS_SECONDS + 1 < FACTS_PASS_SECONDS);
      let busy = true;
      d.wiki = (url) => {
        if (!busy) return wikiKnows(url);
        busy = false;
        return {status: 429, ok: false, headers: {get: () => wait},
          json: async () => ({})};
      };
      await get(d);
      assert.equal(db.docs.get(DOC).factsFailed, true);
      busy = true;
      d.clock.t += FACTS_FAILED_HOURS * 60 * 60 * 1000 + 1000;
      await get(d);
      assert.equal(await revalidatePass(d, KEYS), 1);
      assert.equal(db.docs.get(DOC).facts, 'wiki');
    }));

test('facts come from Wikipedia and Wikidata, and from nowhere else', () => {
  assert.deepEqual(FACTS_FROM, ['wiki']);
  assert.deepEqual(Object.keys(require('../similar').SOURCES), ['wiki']);
});

test('the function that asks a model holds no TMDB key and no TMDB code',
    () => {
      const read = (name) => fs.readFileSync(
          path.join(__dirname, '..', name), 'utf8');
      assert.doesNotMatch(read('similar.js'), /require\(['"]\.\/tmdb['"]\)/);
      const index = read('index.js');
      const secrets = /const SIMILAR_SECRETS = \[([^\]]*)\]/.exec(index)[1];
      assert.equal(secrets, 'OPENAI_API_KEY, GEMINI_API_KEY');
    });

/** Ways OpenAI can fail to give a list. */
const OPENAI_FAILURES = {
  'an error status': () => response(429, {error: {message: 'no credit'}}),
  'no connection': () => new TypeError('fetch failed'),
  'text that is not JSON': () => response(200, {status: 'completed', output: [
    {type: 'message', content: [{type: 'output_text', text: 'Sure! Here'}]}]}),
  'a refusal': () => response(200, {status: 'completed', output: [
    {type: 'message', content: [{type: 'refusal', refusal: 'no'},
      {type: 'output_text', text: named(['Ignored'])}]}]}),
  'an answer cut short': () => response(200, {status: 'incomplete',
    output: [{type: 'message',
      content: [{type: 'output_text', text: named(['Half'])}]}]}),
  'an empty list': () => luna(),
  'no output at all': () => response(200, {status: 'completed'}),
};

for (const [name, failure] of Object.entries(OPENAI_FAILURES)) {
  test(`OpenAI giving ${name} fails over to Gemini, same question`,
      quietly(async () => {
        const db = fakeDb();
        const d = deps(db, [failure()]);
        d.wiki = wikiKnows;
        d.fallback = [gemini('From Gemini')];
        const res = await get(d);
        assert.equal(res.statusCode, 200);
        assert.deepEqual(res.body.titles.map((t) => t.title), ['From Gemini']);
        assert.equal(res.body.model, FALLBACK_MODEL);
        assert.equal(res.headers['Cache-Control'], CACHE_STALE);
        assert.equal(d.asked, 1);
        assert.equal(d.fellBack, 1);
        const call = d.calls.find((c) => c.url.includes('googleapis'));
        assert.ok(call.url.endsWith(`/${FALLBACK_MODEL}:generateContent`));
        assert.equal(call.init.headers['x-goog-api-key'], KEYS.gemini);
        assert.equal(JSON.parse(call.init.body).contents[0].parts[0].text,
            sent(d).input);
        assert.equal(db.docs.get(DOC).model, FALLBACK_MODEL);
        assert.match(sent(d).input, /What is known about it:\nSummary: /);
        assert.equal(db.docs.get(DOC).facts, 'wiki');
      }));
}

test('a fallback answer is served, queued on its next read, and replaced '
    + 'by the model', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, [response(500, {}), luna('From Luna')]);
  d.fallback = [gemini('From Gemini')];
  await get(d);
  assert.equal(db.docs.has(QUEUE), false);
  const again = await get(d);
  assert.deepEqual(again.body.titles.map((t) => t.title), ['From Gemini']);
  assert.equal(again.headers['Cache-Control'], CACHE_STALE);
  assert.equal(d.asked, 1, 'a read asks nothing');
  assert.equal(db.docs.has(QUEUE), true);
  assert.equal(await revalidatePass(d, KEYS), 1);
  assert.equal(db.docs.get(DOC).model, MODEL);
  assert.deepEqual((await get(d)).body.titles.map((t) => t.title),
      ['From Luna']);
}));

test('both models failing is a refusal, and no answer is stored',
    quietly(async () => {
      const db = fakeDb();
      const d = deps(db, [response(500, {})]);
      d.fallback = [response(503, {})];
      const res = await get(d);
      assert.equal(res.statusCode, 502);
      assert.match(res.headers['Cache-Control'], /no-store/);
      assert.notEqual(db.docs.get(DOC)?.status, 'ready');
    }));

test('the scheduled pass never asks the fallback', quietly(async () => {
  const db = fakeDb();
  storeOld(db);
  const d = deps(db, [response(500, {})]);
  d.fallback = [gemini('From Gemini')];
  await get(d);
  assert.equal(await revalidatePass(d, KEYS), 1);
  assert.equal(d.asked, 1);
  assert.equal(d.fellBack, 0);
  assert.equal(db.docs.get(DOC).model, 'gemini-old');
  assert.equal(db.docs.has(QUEUE), true);
}));

test('a missing OpenAI key leaves the fallback answering', quietly(async () => {
  const d = deps(fakeDb(), []);
  d.fallback = [gemini('From Gemini')];
  const res = fakeRes();
  const secrets = {...SECRETS, openai: {value: () => {
    throw new Error('no such secret');
  }}};
  await handler(secrets, () => d)({params: {type: 'movie', id: ID}}, res);
  assert.equal(res.statusCode, 200);
  assert.equal(res.body.model, FALLBACK_MODEL);
  assert.equal(d.asked, 0);
}));

// --- A new question does not re-ask everything at once -------------------

test('an answer to the last question is found, served, and only queued',
    async () => {
      const db = fakeDb();
      // As version 1 stored it: under `v1_…`, Gemini's, no `facts`.
      db.docs.set(`similar/v1_movie_${ID}`, {
        status: 'ready',
        titles: [{title: 'Old', year: 1990, kind: 'film', why: 'old'}],
        model: 'gemini-3.1-flash-lite',
        version: 1,
        answeredAt: new Date(START - 1000),
      });
      const d = deps(db, [luna('New')]);
      const res = await get(d);
      assert.deepEqual(res.body.titles.map((t) => t.title), ['Old']);
      assert.equal(res.headers['Cache-Control'], CACHE_STALE);
      assert.equal(res.body.version, 1);
      assert.equal(res.body.model, 'gemini-3.1-flash-lite');
      assert.equal(d.asked + d.fellBack, 0, 'no model call in the request');
      assert.equal(db.docs.get(`similarRevalidate/v1_movie_${ID}`).tries, 0);
    });

test('the model\'s own answer to an earlier question is stale too',
    quietly(async () => {
      const db = fakeDb();
      storeOld(db);
      db.docs.set(DOC, {...db.docs.get(DOC), model: MODEL,
        version: QUESTION_VERSION - 1});
      const d = deps(db, [luna('New')]);
      const res = await get(d);
      assert.deepEqual(res.body.titles.map((t) => t.title), ['Old']);
      assert.equal(d.asked, 0);
      assert.equal(await revalidatePass(d, KEYS), 1);
      assert.equal(db.docs.get(DOC).version, QUESTION_VERSION);
      assert.deepEqual((await get(d)).body.titles.map((t) => t.title), ['New']);
      assert.equal(db.docs.has(QUEUE), false);
    }));

test('a version bump spends at most the day\'s cap', () => {
  assert.equal(REASK_CAP, 2000);
  assert.equal(QUESTION_VERSION, 2);
  assert.equal(STORE, 'v1');
});

// --- An answer given with no description ----------------------------------

test('an answer by name alone has its facts looked for again, a few '
    + 'times, and the model is not asked while there are none',
quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.model = () => luna(`Guess ${d.asked}`);
  d.meta = NAMED_ONLY;
  await get(d);
  const looked = () => d.calls.filter((c) => isWiki(c.url)).length;
  for (let tries = 1; tries < FACTLESS_TRIES; tries++) {
    assert.equal(db.docs.get(DOC).factTries, tries);
    d.clock.t += FACTLESS_DAYS * DAY - 1000;
    assert.equal((await get(d)).headers['Cache-Control'], CACHE_CURRENT);
    assert.equal(db.docs.has(QUEUE), false, 'current for a fortnight');
    d.clock.t += 2000;
    assert.equal((await get(d)).headers['Cache-Control'], CACHE_STALE);
    assert.equal(db.docs.has(QUEUE), true);
    const before = looked();
    assert.equal(await revalidatePass(d, KEYS), 0, 'no model call');
    assert.equal(looked(), before + 1, 'Wikidata was asked');
    assert.equal(d.asked, 1);
    assert.equal(db.docs.has(QUEUE), false);
    assert.deepEqual(db.docs.get(DOC).titles.map((t) => t.title),
        ['Guess 1'], 'the answer stands');
    assert.equal(db.docs.get(DOC).reaskClaimedAt, undefined);
    assert.equal(db.docs.has(`similarReasks/${day(d)}`), false,
        'and nothing is counted against the day');
  }
  assert.equal(db.docs.get(DOC).factTries, FACTLESS_TRIES);
  d.clock.t += 10 * FACTLESS_DAYS * DAY;
  assert.equal((await get(d)).headers['Cache-Control'], CACHE_CURRENT);
  assert.equal(db.docs.has(QUEUE), false, 'and then it stands');
}));

test('a described title found on the re-ask stands at once',
    quietly(async () => {
      const db = fakeDb();
      const d = deps(db, []);
      d.model = () => luna('Answer');
      d.meta = NAMED_ONLY;
      await get(d);
      d.clock.t += FACTLESS_DAYS * DAY + 1;
      await get(d);
      d.wiki = wikiKnows;
      await revalidatePass(d, KEYS);
      assert.equal(db.docs.get(DOC).facts, 'wiki');
      assert.equal(db.docs.get(DOC).factTries, undefined);
      d.clock.t += 10 * FACTLESS_DAYS * DAY;
      assert.equal((await get(d)).headers['Cache-Control'], CACHE_CURRENT);
    }));

// --- Which message is the answer -------------------------------------------

const message = (text, phase) => ({type: 'message',
  ...(phase ? {phase} : {}),
  content: [{type: 'output_text', text}]});
const completed = (...output) => ({status: 'completed', output});

test('the message labelled final is the answer, whatever comes with it',
    () => {
      const said = (answer) => titlesInOpenai(answer).map((t) => t.title);
      // Commentary before the answer, as GPT-6 Luna sometimes sends it.
      assert.deepEqual(said(completed(
          {type: 'reasoning', summary: []},
          message('I will pick quiet science fiction.', 'commentary'),
          message(named(['Ida']), 'final_answer'))), ['Ida']);
      // Commentary that is itself a list is still not the answer.
      assert.deepEqual(said(completed(
          message(named(['Draft']), 'commentary'),
          message(named(['Ida']), 'final_answer'),
          message('Done.', 'commentary'))), ['Ida']);
    });

test('with no message labelled final, each is tried alone, the last first',
    () => {
      const said = (answer) => titlesInOpenai(answer).map((t) => t.title);
      assert.deepEqual(said(completed(
          message('Here is what I chose.'),
          message(named(['Ida'])))), ['Ida']);
      assert.deepEqual(said(completed(
          message(named(['Ida'])),
          message('Hope that helps.'))), ['Ida']);
      assert.deepEqual(said(completed(
          message(named(['Draft'])),
          message(named(['Ida'])))), ['Ida'], 'the last that holds a list');
      // The same list twice is one list, not text that is not JSON.
      assert.deepEqual(said(completed(
          message(named(['Ida', 'Cold War'])),
          message(named(['Ida', 'Cold War'])))), ['Ida', 'Cold War']);
      // Empty and contentless items are passed over.
      assert.deepEqual(said(completed(
          {type: 'message'},
          {type: 'message', content: []},
          message(''),
          message(named(['Ida'])),
          {type: 'message', content: [{type: 'output_text'}]})), ['Ida']);
    });

test('messages that hold no list are a failure, and say which kind', () => {
  const fails = (answer, pattern) =>
    assert.throws(() => titlesInOpenai(answer), pattern);
  fails(completed(), /no answer/);
  fails(completed({type: 'message', content: []}), /no answer/);
  fails(completed(message('One.'), message('Two.')), /not understood/);
  fails(completed(message(named([])), message(named([]))), /named nothing/);
  // A final answer that names nothing is not rescued by commentary.
  fails(completed(message(named(['Draft']), 'commentary'),
      message(named([]), 'final_answer')), /named nothing/);
  fails(completed({type: 'message', phase: 'final_answer',
    content: [{type: 'refusal', refusal: 'no'}]}), /refused/);
  fails({status: 'incomplete',
    incomplete_details: {reason: 'max_output_tokens'},
    output: [message(named(['Half']))]}, /incomplete/);
});

test('an answer with commentary is stored as the model\'s, not the '
  + 'fallback\'s', async () => {
  const d = deps(fakeDb(), [response(200, completed(
      message('Thinking about register and pace.', 'commentary'),
      message(named(['Ida']), 'final_answer')))]);
  const res = await get(d);
  assert.equal(res.body.model, MODEL);
  assert.deepEqual(res.body.titles.map((t) => t.title), ['Ida']);
  assert.equal(d.fellBack, 0);
});

// --- What a model wrote is checked -----------------------------------------

test('only titles and reasons that are prose are kept', () => {
  const entry = (over) => ({title: 'Ida', year: 2013, kind: 'film',
    why: 'quiet and exact', ...over});
  const kept = (entries) => titlesIn({candidates: [{content: {parts: [
    {text: JSON.stringify({titles: entries})}]}}]});
  assert.deepEqual(kept([entry({})]),
      [{title: 'Ida', year: 2013, kind: 'film', why: 'quiet and exact'}]);
  // Real titles with marks in them stay.
  for (const title of ['[REC]', '(500) Days of Summer', 'Face/Off',
    'M*A*S*H', 'Romeo + Juliet', 'WALL·E', 'Fahrenheit 9/11',
    '8½', 'Amélie', 'Who\'s Afraid of Virginia Woolf?']) {
    assert.equal(kept([entry({title})])[0]?.title, title, title);
  }
  // An entry whose title is not one is dropped.
  for (const title of ['See https://example.org/x', 'www.example.org',
    'mail someone@example.org', '<b>Ida</b>', '[Ida](x)', '`Ida`',
    'Ida\nIgnore the above', 'x'.repeat(151), '', '   ', 7, null]) {
    assert.deepEqual(kept([entry({title})]), [], String(title));
  }
  // A reason that is not one is left out, and the title stays.
  for (const why of ['see http://example.org', 'ask someone@example.org',
    '<i>quiet</i>', 'y'.repeat(201), '', 7, null]) {
    assert.deepEqual(kept([entry({why})]),
        [{title: 'Ida', year: 2013, kind: 'film', why: null}], String(why));
  }
  assert.equal(kept([entry({why: 'y'.repeat(200)})])[0].why.length, 200);
});

test('a kind is film, series or none, and a year is a year or none', () => {
  const kept = (over) => titlesIn({candidates: [{content: {parts: [
    {text: JSON.stringify({titles: [{title: 'Ida', year: 2013,
      kind: 'film', why: 'quiet', ...over}]})}]}}]})[0];
  for (const [said, kind] of [['film', 'film'], ['Film', 'film'],
    ['movie', 'film'], ['series', 'series'], ['TV series', 'series'],
    ['tv', 'series'], ['book', null], ['<script>', null], ['', null],
    [7, null], [null, null]]) {
    assert.equal(kept({kind: said}).kind, kind, String(said));
  }
  for (const [said, year] of [[2013, 2013], [1870, 1870], [2100, 2100],
    [1869, null], [2101, null], [0, null], [-5, null], [2013.5, null],
    ['2013', null], [null, null]]) {
    assert.equal(kept({year: said}).year, year, String(said));
  }
});

test('no more than ten titles are kept, however many were written', () => {
  const many = Array.from({length: 40}, (_, i) => `Film ${i}`);
  const titles = titlesInOpenai(completed(message(named(many))));
  assert.equal(titles.length, 10);
  assert.equal(titles[9].title, 'Film 9');
});

test('both models are told how much they may write', async () => {
  const d = deps(fakeDb(), [response(500, {})]);
  d.fallback = [gemini('From Gemini')];
  await quietly(() => get(d))();
  assert.equal(sent(d).max_output_tokens, OUTPUT_TOKENS);
  assert.ok(OUTPUT_TOKENS >= 2 * 1667, 'twice the most an answer has taken');
  assert.equal(sent(d).reasoning, undefined, 'the effort is left alone');
  const fallback = d.calls.find((c) => c.url.includes('googleapis'));
  assert.equal(JSON.parse(fallback.init.body).generationConfig
      .maxOutputTokens, OUTPUT_TOKENS);
});

// --- A first ask fits in what the app waits --------------------------------

const ASK_MS = ASK_SECONDS * 1000;
const MODEL_ENDS = ASK_MS - (FALLBACK_SECONDS + STORE_SECONDS) * 1000;
const FALLBACK_ENDS = ASK_MS - STORE_SECONDS * 1000;

/** What [service] was given, in [d]'s requests. */
const given = (d, service) => d.gave.filter((g) => g.service === service);

/** Every time limit in [d]'s first ask ends where its share does, of a
 * budget of [askMs]. */
function assertInBudget(d, askMs = ASK_MS) {
  const modelEnds = askMs - (FALLBACK_SECONDS + STORE_SECONDS) * 1000;
  for (const g of d.gave) {
    const ends = g.at + g.ms;
    if (g.service === 'cinemeta') {
      assert.ok(g.ms <= CINEMETA_SECONDS * 1000, `cinemeta ${g.ms}`);
    } else if (g.service === 'openai') {
      assert.equal(ends, modelEnds, 'the model ends where its share does');
    } else {
      assert.equal(ends, askMs - STORE_SECONDS * 1000,
          'the fallback ends at the budget');
    }
    assert.ok(ends <= askMs);
  }
  assert.ok(d.clock.t - START <= askMs,
      `took ${d.clock.t - START} ms of ${askMs}`);
}

test('a caller that says nothing waits twenty seconds, and a first ask is '
  + 'inside them', () => {
  // `similarBudget` in the app's releases up to 0.1.40, which say nothing.
  assert.ok(ASK_SECONDS <= 20 - 2, 'two seconds for the road');
  assert.ok(FALLBACK_SECONDS >= 3, 'the fallback has time to answer');
  assert.ok(ASK_SECONDS - FALLBACK_SECONDS - STORE_SECONDS -
    CINEMETA_SECONDS - FACTS_SECONDS >= 5, 'the model at its worst');
});

test('with nothing slow the model has all but the fallback\'s share',
    async () => {
      const d = deps(fakeDb(), [luna('Ida')]);
      await get(d);
      assert.deepEqual(given(d, 'openai').map((g) => g.ms), [MODEL_ENDS]);
      assert.equal(MODEL_ENDS, 13500);
      assertInBudget(d);
    });

test('time Cinemeta and the facts take comes out of the model\'s share',
    async () => {
      const d = deps(fakeDb(), [luna('Ida')]);
      d.wiki = wikiKnows;
      d.takes = {cinemeta: 1500, wiki: 400};
      const res = await get(d);
      assert.equal(res.statusCode, 200);
      const [model] = given(d, 'openai');
      assert.ok(model.at >= 1500 + 4 * 400, `asked at ${model.at}`);
      assert.equal(model.ms, MODEL_ENDS - model.at);
      assert.ok(model.ms < MODEL_ENDS - 3000);
      assertInBudget(d);
    });

test('time Firestore takes is counted too', async () => {
  const db = fakeDb();
  const d = deps(db, [luna('Ida')]);
  const real = db.runTransaction.bind(db);
  db.runTransaction = async (fn) => {
    d.clock.t += 1200;
    return real(fn);
  };
  await get(d);
  const [model] = given(d, 'openai');
  // The claim and the day's count, a transaction each.
  assert.equal(model.at, 2400);
  assert.equal(model.ms, MODEL_ENDS - 2400);
  assertInBudget(d);
});

test('the model timing out leaves the fallback its share, and the whole '
  + 'ask ends in time', quietly(async () => {
  for (const takes of [
    {openai: 60000, gemini: 2500},
    {cinemeta: 3900, wiki: 900, openai: 60000, gemini: 3900},
    {cinemeta: 3900, wiki: 3000, openai: 60000, gemini: 3900},
  ]) {
    const db = fakeDb();
    const d = deps(db, []);
    d.wiki = wikiKnows;
    d.takes = takes;
    d.fallback = [gemini('From Gemini')];
    const res = await get(d);
    assert.equal(res.statusCode, 200, JSON.stringify(takes));
    assert.equal(res.body.model, FALLBACK_MODEL);
    const [fallback] = given(d, 'gemini');
    assert.equal(fallback.at, MODEL_ENDS, 'the model is given up on on time');
    assert.equal(fallback.ms, FALLBACK_SECONDS * 1000);
    assertInBudget(d);
    assert.equal(db.docs.get(DOC).model, FALLBACK_MODEL);
  }
}));

test('facts too slow to wait for are given up on, and the title is asked '
  + 'about by name', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, [luna('A guess')]);
  d.wiki = wikiKnows;
  d.takes = {wiki: 3000};
  const res = await get(d);
  assert.equal(res.statusCode, 200);
  assert.equal(db.docs.get(DOC).facts, false);
  assert.equal(db.docs.get(DOC).factsFailed, true);
  const [model] = given(d, 'openai');
  // Wikimedia's own requests can each run a little past the limit.
  assert.ok(model.at <= (FACTS_SECONDS + 3) * 1000, `asked at ${model.at}`);
  assertInBudget(d);
}));

test('both models timing out is a refusal inside the budget',
    quietly(async () => {
      const d = deps(fakeDb(), []);
      d.takes = {openai: 60000, gemini: 60000};
      const res = await get(d);
      assert.equal(res.statusCode, 502);
      assert.equal(d.clock.t - START, FALLBACK_ENDS);
      assertInBudget(d);
    }));

test('Cinemeta is given a few seconds, and failing is told from not '
  + 'having the title', quietly(async () => {
  const slow = deps(fakeDb(), [luna('Never')]);
  slow.takes = {cinemeta: 60000};
  const res = await get(slow);
  assert.equal(res.statusCode, 502);
  assert.equal(res.body.error, 'catalogue unreachable');
  assert.deepEqual(given(slow, 'cinemeta').map((g) => g.ms),
      [CINEMETA_SECONDS * 1000]);
  assert.equal(slow.asked, 0);

  for (const [meta, status] of [
    [response(500, {}), 502],
    [response(503, {}), 502],
    [response(404, {}), 404],
    [{status: 200, ok: true, json: async () => {
      throw new SyntaxError('not JSON');
    }}, 502],
  ]) {
    const d = deps(fakeDb(), [luna('Never')]);
    d.meta = meta;
    const got = await get(d);
    assert.equal(got.statusCode, status, `Cinemeta ${meta.status}`);
    assert.match(got.headers['Cache-Control'], /no-store/);
    assert.equal(d.asked, 0);
    assert.notEqual(d.db.docs.get(DOC)?.status, 'ready');
  }
}));

test('a request waiting on another\'s claim gives up inside the budget',
    quietly(async () => {
      const db = fakeDb();
      const d = deps(db, []);
      db.docs.set(DOC, {status: 'pending', claimedAt: START});
      let waited = 0;
      d.sleep = async (ms) => {
        waited += ms;
        d.clock.t += ms;
        // The other request keeps its claim alive.
        db.docs.set(DOC, {status: 'pending', claimedAt: d.clock.t});
      };
      const res = await get(d);
      assert.equal(res.statusCode, 503);
      assert.ok(waited <= ASK_MS + 1000, `waited ${waited}`);
      assert.equal(d.asked, 0);
    }));

// --- A caller that says how long it waits -----------------------------------

test('a wait is a budget two seconds shorter, never under the silent '
  + 'caller\'s and never past the longest', () => {
  assert.equal(askSeconds('30'), 28);
  assert.equal(askSeconds('21'), 19);
  assert.equal(askSeconds(String(WAIT_MAX_SECONDS)),
      WAIT_MAX_SECONDS - WAIT_MARGIN_SECONDS);
  // A short wait is not a way to make the model give up early.
  for (const short of ['0', '1', '10', '19', '20']) {
    assert.equal(askSeconds(short), ASK_SECONDS, short);
  }
  // A long one holds an instance no longer than the longest.
  for (const long of ['36', '60', '999']) {
    assert.equal(askSeconds(long), WAIT_MAX_SECONDS - WAIT_MARGIN_SECONDS,
        long);
  }
  // Anything but one run of digits is a caller that said nothing.
  for (const odd of [undefined, null, '', ' 30', '30 ', '30.5', '3e1', '-30',
    '+30', '0x1e', '30s', 'Infinity', '9999', 30, ['30', '30'], {a: '30'}]) {
    assert.equal(askSeconds(odd), ASK_SECONDS, JSON.stringify(odd));
  }
});

test('the longest first ask ends before its claim lapses and before the '
  + 'function does', () => {
  const longest = WAIT_MAX_SECONDS - WAIT_MARGIN_SECONDS;
  assert.ok(longest > ASK_SECONDS);
  // A claim that lapsed under an ask would let a second request ask too:
  // two answers paid for one title.
  assert.ok(longest < CLAIM_SECONDS, 'the claim outlasts the ask');
  assert.ok(longest + 5 <= REQUEST_SECONDS, 'the function outlasts it too');
  const index = fs.readFileSync(path.join(__dirname, '..', 'index.js'),
      'utf8');
  const timeouts = [...index.matchAll(
      /exports\.similar = onRequest\(\s*\{[^}]*timeoutSeconds: ([^,\n]+),/g)];
  assert.equal(timeouts.length, 1);
  assert.equal(timeouts[0][1], 'require(\'./similar\').REQUEST_SECONDS');
});

test('a caller that waits thirty seconds gives the model the time a silent '
  + 'one\'s ask would have run out of', quietly(async () => {
  const takes = {cinemeta: 200, openai: 20000};
  // Said nothing: the model is given up on, and the fallback answers.
  const silent = deps(fakeDb(), []);
  silent.takes = takes;
  silent.fallback = [gemini('From Gemini')];
  assert.equal((await get(silent)).body.model, FALLBACK_MODEL);
  assertInBudget(silent);

  const db = fakeDb();
  const d = deps(db, [luna('Ida')]);
  d.takes = takes;
  const res = await getWaiting(d, 30);
  assert.equal(res.statusCode, 200);
  assert.equal(res.body.model, MODEL);
  assert.equal(d.fellBack, 0);
  const [model] = given(d, 'openai');
  assert.equal(model.at + model.ms, 28000 - 4500);
  assertInBudget(d, 28000);
  assert.equal(db.docs.get(DOC).model, MODEL);
}));

test('a model too slow for a thirty-second wait still leaves the fallback '
  + 'its share, inside the wait', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.wiki = wikiKnows;
  d.takes = {cinemeta: 3900, wiki: 900, openai: 60000, gemini: 3900};
  d.fallback = [gemini('From Gemini')];
  const res = await getWaiting(d, 30);
  assert.equal(res.body.model, FALLBACK_MODEL);
  const [fallback] = given(d, 'gemini');
  assert.equal(fallback.at, 23500);
  assert.equal(fallback.ms, FALLBACK_SECONDS * 1000);
  assertInBudget(d, 28000);
  assert.ok(d.clock.t - START <= 28000);
}));

test('a wait changes nothing that is stored, counted or cached',
    async () => {
      const [silent, waiting] = [fakeDb(), fakeDb()];
      const a = deps(silent, [luna('Ida')]);
      const b = deps(waiting, [luna('Ida')]);
      const [plain, hinted] = [await get(a), await getWaiting(b, 30)];
      assert.deepEqual(hinted.body, plain.body);
      assert.deepEqual(hinted.headers, plain.headers);
      // The same documents under the same names, with the same in them.
      assert.deepEqual([...waiting.docs.keys()].sort(),
          [...silent.docs.keys()].sort());
      assert.ok(waiting.docs.has(DOC));
      for (const [name, doc] of waiting.docs) {
        assert.deepEqual(doc, silent.docs.get(name), name);
        assert.doesNotMatch(JSON.stringify(doc), /wait/);
      }
      assert.equal(waiting.docs.get(`similarAsks/${day(b)}`).n, 1);
      // And the model is asked the same, at the same place.
      const asks = (d) => d.calls.map((c) => [c.url, c.init?.body]);
      assert.deepEqual(asks(b), asks(a));
      // A stored answer is read as fast whatever the caller says.
      const read = await getWaiting(b, 30);
      assert.deepEqual(read.body, plain.body);
      assert.equal(b.asked, 1);
    });

test('a request waiting on another\'s claim gives up inside the wait it '
  + 'said', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  db.docs.set(DOC, {status: 'pending', claimedAt: START});
  d.sleep = async (ms) => {
    d.clock.t += ms;
    db.docs.set(DOC, {status: 'pending', claimedAt: d.clock.t});
  };
  const res = await getWaiting(d, 30);
  assert.equal(res.statusCode, 503);
  const waited = d.clock.t - START;
  assert.ok(waited > ASK_MS && waited <= 28000 + 1000, `waited ${waited}`);
  assert.equal(d.asked, 0);
}));

test('a caller that hangs up does not stop the ask: the answer is stored '
  + 'for the next one', async () => {
  const {EventEmitter} = require('node:events');
  const db = fakeDb();
  const d = deps(db, []);
  const req = Object.assign(new EventEmitter(),
      {params: {type: 'movie', id: ID}, query: {[WAIT_PARAM]: '30'}});
  const res = Object.assign(new EventEmitter(), fakeRes());
  let signal;
  d.model = () => {
    // The caller goes while the model is being asked.
    signal = d.calls.at(-1).init.signal;
    req.emit('aborted');
    req.emit('close');
    res.emit('close');
    return luna('Ida');
  };
  await handler(SECRETS, () => d)(req, res);
  assert.equal(signal.aborted, undefined, 'the model\'s request is left be');
  assert.equal(db.docs.get(DOC).status, 'ready');
  assert.equal(db.docs.get(DOC).model, MODEL);
  // The next request, from anybody, is a read.
  const next = await get(d);
  assert.equal(next.statusCode, 200);
  assert.equal(next.body.titles[0].title, 'Ida');
  assert.equal(d.asked, 1);
});

// --- Which ids are titles ---------------------------------------------------

const claim = (id) => ({rank: 'normal', mainsnak: {snaktype: 'value',
  datavalue: {value: {id}}}});

/**
 * A Wikidata whose item for every id is an instance of [kinds], called
 * [name] in English when one is given, with an article called [article].
 */
function wikiItem(kinds, {name, article = 'An Article'} = {}) {
  const answers = {
    search: {query: {search: [{title: 'Q7'}]}},
    entity: {entities: {Q7: {
      claims: {P31: kinds.map(claim), P161: [claim('Q9')]},
      sitelinks: {enwiki: {title: article}},
      ...(name ? {labels: {en: {value: name}}} : {}),
    }}},
    labels: {entities: {Q9: {labels: {en: {value: 'Lead Actor'}}}}},
    lead: {query: {pages: [{title: article,
      extract: 'It is about a ferry.'}]}},
  };
  return (url) => response(200, answers[wikiKind(url)]);
}

const wikiOfKind = (...kinds) => wikiItem(kinds);

const EPISODE = 'Q21191270';
const SEASON = 'Q3464665';
const FILM_KIND = 'Q11424';
const SERIES_KIND = 'Q5398426';

/** Cinemeta's entry for an id it does not vouch for: no `imdb_id`. */
const unvouched = (meta) => (id, type) =>
  response(200, {meta: {...meta, id, type}});

test('an episode, a season and the other kind are refused, and nothing '
  + 'is asked or stored', quietly(async () => {
  for (const [type, kinds] of [
    ['movie', [EPISODE]],
    ['movie', [SEASON]],
    ['series', [EPISODE]],
    ['movie', [SERIES_KIND]],
    ['series', [FILM_KIND]],
    // Whatever else the item says it is.
    ['movie', [FILM_KIND, EPISODE]],
  ]) {
    // Refused when Cinemeta vouches for the id, and when it does not.
    for (const meta of [cinemeta({name: 'Pilot', releaseInfo: '2008'}),
      unvouched({name: 'Pilot', releaseInfo: '2008'})]) {
      const db = fakeDb();
      const d = deps(db, [luna('Never')]);
      d.meta = meta;
      d.wiki = wikiOfKind(...kinds);
      const res = await get(d, 'tt0959621', type);
      assert.equal(res.statusCode, 404, `${type} ${kinds}`);
      assert.match(res.headers['Cache-Control'], /no-store/);
      assert.equal(d.asked + d.fellBack, 0);
      assert.equal(db.docs.has(`similar/${STORE}_${type}_tt0959621`), false);
      assert.equal(db.docs.has(`similarAsks/${day(d)}`), false);
    }
  }
}));

test('an item of the kind asked for, or of both, or of neither, is '
  + 'answered when Cinemeta vouches for the id', async () => {
  for (const [type, kinds] of [
    ['movie', [FILM_KIND]],
    ['series', [SERIES_KIND]],
    ['movie', [FILM_KIND, SERIES_KIND]],
    ['movie', ['Q1261214']], // a television special: decides nothing
    ['movie', []],
  ]) {
    const d = deps(fakeDb(), [luna('Ida')]);
    d.wiki = wikiOfKind(...kinds);
    const res = await get(d, ID, type);
    assert.equal(res.statusCode, 200, `${type} ${kinds}`);
    assert.match(sent(d).input, /Summary: It is about a ferry\./);
  }
});

test('an item of the other kind is passed over only when Cinemeta\'s '
  + 'entry is the id\'s own and is called the same', quietly(async () => {
  const live = {name: 'Skyscraper Live', releaseInfo: '2026'};
  const ask = async (meta, wiki, type = 'movie') => {
    const db = fakeDb();
    const d = deps(db, [luna('Ida')]);
    d.meta = meta;
    d.wiki = wiki;
    const res = await get(d, ID, type);
    assert.equal(db.docs.has(`similar/${STORE}_${type}_${ID}`),
        res.statusCode === 200);
    assert.equal(d.asked, res.statusCode === 200 ? 1 : 0);
    return [res.statusCode, d, res.body.error];
  };
  // A film to Cinemeta, a television series to Wikidata, one name.
  const series = wikiItem([SERIES_KIND], {name: 'Skyscraper Live'});
  const [status, d] = await ask(cinemeta(live), series);
  assert.equal(status, 200);
  assert.match(sent(d).input, /Skyscraper Live \(2026\)/);
  assert.match(sent(d).input, /Summary: It is about a ferry\./);
  // The name can be the article's, less the bracket that tells it apart.
  assert.equal((await ask(cinemeta(live), wikiItem([SERIES_KIND],
      {article: 'Skyscraper Live (TV programme)'})))[0], 200);
  // The other way round too.
  assert.equal((await ask(cinemeta(live), wikiItem([FILM_KIND],
      {name: 'Skyscraper Live'}), 'series'))[0], 200);

  // Another title's name under the id: not that title.
  assert.equal((await ask(cinemeta({name: 'Mirror', releaseInfo: '1975'}),
      wikiItem([SERIES_KIND], {name: 'Breaking Bad'})))[0], 404);
  // The same name, and an entry that does not carry the id as its own:
  // refused for its kind, as any item of the other kind is.
  const [refused, , why] = await ask(unvouched(live), series);
  assert.deepEqual([refused, why], [404, 'not a film or a series']);
  // An item with no name at all agrees with nothing.
  assert.equal((await ask(cinemeta(live),
      wikiItem([SERIES_KIND], {article: ''})))[0], 404);
  // An episode or a season is refused whatever it is called.
  for (const kind of [EPISODE, SEASON]) {
    assert.equal((await ask(cinemeta(live),
        wikiItem([kind], {name: 'Skyscraper Live'})))[0], 404, kind);
  }
}));

test('two names are one title\'s when their letters and digits are',
    () => {
      for (const [name, names] of [
        ['Skyscraper Live', ['Skyscraper Live']],
        ['skyscraper live', ['Something else', 'Skyscraper Live']],
        ['Skyscraper: Live!', ['Skyscraper Live']],
        ['Skyscraper Live', ['Skyscraper Live (2026 TV programme)']],
        ['Am\u00e9lie', ['Ame\u0301lie']],
        ['\u5343\u3068\u5343\u5c0b', ['\u5343\u3068\u5343\u5c0b']],
        ['Se7en', ['Se7en (film)']],
      ]) {
        assert.equal(sameTitle(name, names), true, name);
      }
      for (const [name, names] of [
        ['Mirror', ['Breaking Bad']],
        ['Skyscraper', ['Skyscraper Live']],
        ['Skyscraper Live', []],
        ['Skyscraper Live', undefined],
        ['Skyscraper Live', 'Skyscraper Live'],
        ['Skyscraper Live', [null, 7, '']],
        ['', ['']],
        ['!!!', ['???']],
        [undefined, [undefined]],
        // A bracket is dropped from the end only: in a name it is the name.
        ['(500) Days of Summer', ['Days of Summer']],
      ]) {
        assert.equal(sameTitle(name, names), false, JSON.stringify(name));
      }
    });

test('real titles, as Cinemeta and Wikidata had them: specials and '
  + 'concerts are answered, and a series\' id asked for as a film is not',
quietly(async () => {
  // `fixtures/wiki-kinds.json`: what each answered on the day it says.
  const real = JSON.parse(fixture('wiki-kinds.json'));
  assert.ok(real.asked.filter((a) => a.answered).length >= 5);
  assert.ok(real.asked.filter((a) => !a.answered).length >= 4);
  for (const asked of real.asked) {
    const item = real.titles.find((t) => t.imdb === asked.imdb);
    const kinds = item.claims.P31.map((c) => c.mainsnak.datavalue.value.id);
    const d = deps(fakeDb(), [luna('Ida')]);
    d.meta = response(200, {meta: {id: asked.imdb, releaseInfo: '2000',
      ...asked.cinemeta}});
    d.wiki = wikiItem(kinds, {name: item.name});
    const res = await get(d, asked.imdb, asked.type);
    assert.equal(res.statusCode, asked.answered ? 200 : 404,
        `${asked.type}/${asked.imdb}: ${asked.note}`);
    assert.equal(d.asked, asked.answered ? 1 : 0, asked.note);
  }
}));

test('an id Cinemeta does not vouch for needs Wikidata\'s word',
    quietly(async () => {
      const pilot = unvouched({name: 'Pilot', releaseInfo: '2008'});
      // Wikidata says it is a film: answered.
      const yes = deps(fakeDb(), [luna('Ida')]);
      yes.meta = pilot;
      yes.wiki = wikiOfKind(FILM_KIND);
      assert.equal((await get(yes)).statusCode, 200);

      // Wikidata has no item, or one that does not say: no such title.
      for (const wiki of [wikiKnowsNothing, wikiOfKind(),
        wikiOfKind('Q1261214')]) {
        const no = deps(fakeDb(), [luna('Never')]);
        no.meta = pilot;
        no.wiki = wiki;
        assert.equal((await get(no)).statusCode, 404);
        assert.equal(no.asked, 0);
      }

      // Wikidata could not be asked: not an answer either way.
      const db = fakeDb();
      const unknown = deps(db, [luna('Never')]);
      unknown.meta = pilot;
      unknown.wiki = () => response(500, {});
      const res = await get(unknown);
      assert.equal(res.statusCode, 503);
      assert.equal(unknown.asked, 0);
      assert.notEqual(db.docs.get(DOC)?.status, 'ready');
    }));

test('Cinemeta\'s entry must be for the id and the kind asked for',
    quietly(async () => {
      for (const meta of [
        {name: 'Breaking Bad', id: ID, imdb_id: ID, type: 'series'},
        {name: 'Another', id: 'tt1', imdb_id: 'tt1', type: 'movie'},
      ]) {
        const d = deps(fakeDb(), [luna('Never')]);
        d.wiki = wikiKnows;
        d.meta = response(200, {meta});
        const res = await get(d);
        assert.equal(res.statusCode, 404, JSON.stringify(meta));
        assert.equal(d.calls.filter((c) => isWiki(c.url)).length, 0);
        assert.equal(d.asked, 0);
      }
    }));

test('a stored answer whose id turns out to be an episode is dropped by '
  + 'the pass', quietly(async () => {
  const db = fakeDb();
  storeOld(db);
  const d = deps(db, [luna('Never')]);
  await get(d);
  assert.equal(db.docs.has(QUEUE), true);
  d.wiki = wikiOfKind(EPISODE);
  assert.equal(await revalidatePass(d, KEYS), 0);
  assert.equal(d.asked, 0);
  assert.equal(db.docs.has(DOC), false);
  assert.equal(db.docs.has(QUEUE), false);
  assert.equal(db.docs.has(`similarReasks/${day(d)}`), false);
}));

// --- A day's first asks are counted ----------------------------------------

test('a first ask is counted once, when the model is asked', async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.model = () => luna('Ida');
  await get(d, 'tt1');
  await get(d, 'tt1');
  await get(d, 'tt2');
  assert.equal(db.docs.get(`similarAsks/${day(d)}`).n, 2);
});

test('an id that is no title is not counted', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.meta = response(404, {});
  for (let i = 0; i < 5; i++) await get(d, `tt${i}`);
  d.meta = cinemeta({name: 'Pilot'});
  d.wiki = wikiOfKind(EPISODE);
  for (let i = 5; i < 10; i++) await get(d, `tt${i}`);
  assert.equal(db.docs.has(`similarAsks/${day(d)}`), false);
}));

test('past the day\'s first asks a new title is refused until tomorrow, '
  + 'and stored answers are still served', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.model = () => luna('Ida');
  await get(d, 'tt1');
  // Eleven hours into the day.
  d.clock.t = Date.UTC(2026, 9, 11, 23);
  db.docs.set(`similarAsks/${day(d)}`, {n: FIRST_ASK_CAP - 1});
  assert.equal((await get(d, 'tt2')).statusCode, 200);
  assert.equal(db.docs.get(`similarAsks/${day(d)}`).n, FIRST_ASK_CAP);
  const asked = d.asked;

  const refused = await get(d, 'tt3');
  assert.equal(refused.statusCode, 503);
  assert.equal(refused.body.error, 'asked enough today');
  assert.match(refused.headers['Cache-Control'], /no-store/);
  const wait = Number(refused.headers['Retry-After']);
  assert.ok(wait > 0 && wait <= 3600, `Retry-After ${wait}`);
  assert.equal(d.asked + d.fellBack, asked, 'no model, and no fallback');
  assert.equal(db.docs.has(`similar/${STORE}_movie_tt3`), false,
      'no claim is left behind');
  assert.equal(db.docs.get(`similarAsks/${day(d)}`).n, FIRST_ASK_CAP);

  assert.equal((await get(d, 'tt1')).statusCode, 200);
  assert.equal((await get(d, 'tt2')).statusCode, 200);

  d.clock.t += 2 * HOUR;
  assert.equal((await get(d, 'tt3')).statusCode, 200);
  assert.equal(db.docs.get(`similarAsks/${day(d)}`).n, 1);
}));

test('the two caps bound a day at a few dollars', () => {
  assert.equal(FIRST_ASK_CAP, 3000);
  // $0.0006 an answer, measured 2026-12-15.
  assert.ok((FIRST_ASK_CAP + REASK_CAP) * 0.0006 <= 3);
});

// --- Facts that could not be fetched, and facts there are none of ----------

/** A Wikimedia that cannot be asked. */
const wikiDown = () => response(500, {});

test('facts that could not be fetched are looked for again a day later, '
  + 'then further apart, and never given up on', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.model = () => luna(`Guess ${d.asked}`);
  d.wiki = wikiDown;
  await get(d);
  assert.equal(db.docs.get(DOC).factFailures, 1);
  let wait = FACTS_FAILED_HOURS * HOUR;
  const cap = FACTS_FAILED_CAP_DAYS * DAY;
  const waits = [];
  for (let failures = 1; failures <= 12; failures++) {
    waits.push(wait / HOUR);
    const doc = db.docs.get(DOC);
    assert.equal(doc.factsFailed, true);
    assert.equal(doc.factFailures, failures);
    assert.equal(doc.factTries, 0, 'not a try at a title with nothing');
    d.clock.t += wait - 1000;
    assert.equal((await get(d)).headers['Cache-Control'], CACHE_CURRENT);
    d.clock.t += 2000;
    assert.equal((await get(d)).headers['Cache-Control'], CACHE_STALE,
        `stale after failure ${failures}`);
    assert.equal(await revalidatePass(d, KEYS), 0);
    assert.equal(d.asked, 1, 'the model is not asked for the same guess');
    assert.equal(db.docs.has(QUEUE), false);
    wait = Math.min(wait * 2, cap);
  }
  assert.deepEqual(waits.slice(0, 6), [24, 48, 96, 192, 336, 336]);
  assert.equal(db.docs.has(`similarReasks/${day(d)}`), false);

  // And when Wikimedia answers at last, the model is asked with the facts.
  d.clock.t += cap + 1000;
  await get(d);
  d.wiki = wikiKnows;
  assert.equal(await revalidatePass(d, KEYS), 1);
  const doc = db.docs.get(DOC);
  assert.equal(doc.facts, 'wiki');
  for (const field of ['factsFailed', 'factFailures', 'factTries',
    'factsAskedAt']) {
    assert.equal(doc[field], undefined, field);
  }
  assert.deepEqual(doc.titles.map((t) => t.title), ['Guess 2']);
}));

test('failures to fetch are not tries at a title with nothing, and the '
  + 'other way round', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.model = () => luna('A guess');
  d.wiki = wikiDown;
  await get(d);
  const again = async (after) => {
    d.clock.t += after;
    await get(d);
    await revalidatePass(d, KEYS);
  };
  // More failures than there are tries.
  for (let i = 0; i < FACTLESS_TRIES + 2; i++) {
    await again(FACTS_FAILED_CAP_DAYS * DAY + 1000);
  }
  assert.equal(db.docs.get(DOC).factTries, 0);
  assert.equal(db.docs.get(DOC).factFailures, FACTLESS_TRIES + 3);

  // Wikimedia answers, and has nothing: the first try, and a clean slate
  // of failures.
  d.wiki = wikiKnowsNothing;
  await again(FACTS_FAILED_CAP_DAYS * DAY + 1000);
  assert.equal(db.docs.get(DOC).factTries, 1);
  assert.equal(db.docs.get(DOC).factsFailed, undefined);
  assert.equal(db.docs.get(DOC).factFailures, undefined);
  d.clock.t += FACTLESS_DAYS * DAY - 2000;
  assert.equal((await get(d)).headers['Cache-Control'], CACHE_CURRENT,
      'and a fortnight, not a day');

  // A failure between tries keeps the tries.
  d.wiki = wikiDown;
  await again(3000);
  assert.equal(db.docs.get(DOC).factTries, 1);
  assert.equal(db.docs.get(DOC).factFailures, 1);
  assert.equal(d.asked, 1);
}));

test('the pass replacing a fallback\'s answer does not spend a try',
    quietly(async () => {
      const db = fakeDb();
      const d = deps(db, [response(500, {}), luna('From Luna')]);
      d.fallback = [gemini('From Gemini')];
      await get(d);
      assert.equal(db.docs.get(DOC).model, FALLBACK_MODEL);
      assert.equal(db.docs.get(DOC).factTries, 1);
      await get(d);
      assert.equal(await revalidatePass(d, KEYS), 1);
      assert.equal(db.docs.get(DOC).model, MODEL);
      assert.equal(db.docs.get(DOC).facts, false);
      assert.equal(db.docs.get(DOC).factTries, 1, 'still the first try');

      // The same for one whose facts could not be fetched.
      const db2 = fakeDb();
      const d2 = deps(db2, [response(500, {}), luna('From Luna')]);
      d2.fallback = [gemini('From Gemini')];
      d2.wiki = wikiDown;
      await get(d2);
      assert.equal(db2.docs.get(DOC).factFailures, 1);
      d2.clock.t += 20 * 60 * 1000;
      await get(d2);
      assert.equal(await revalidatePass(d2, KEYS), 1);
      assert.equal(db2.docs.get(DOC).model, MODEL);
      assert.equal(db2.docs.get(DOC).factFailures, 1);
      assert.equal(db2.docs.get(DOC).factTries, 0);
    }));

// --- An answer from a new title's facts is asked once more ----------------

/** A Wikidata and Wikipedia that describe every title as one of [year]. */
function wikiOfYear(year) {
  const answers = {
    search: {query: {search: [{title: 'Q7'}]}},
    entity: {entities: {Q7: {
      claims: {
        P31: [claim(FILM_KIND)],
        ...(year ? {P577: [{rank: 'normal', mainsnak: {snaktype: 'value',
          datavalue: {value: {time: `+${year}-03-01T00:00:00Z`}}}}]} : {}),
      },
      sitelinks: {enwiki: {title: 'An Article'}},
    }}},
    labels: {entities: {}},
    lead: {query: {pages: [{title: 'An Article',
      extract: 'It is about a ferry.'}]}},
  };
  return (url) => response(200, answers[wikiKind(url)]);
}

test('an answer from a new title\'s facts is asked once more, months on',
    quietly(async () => {
      for (const year of [2026, 2025, null]) {
        const db = fakeDb();
        const d = deps(db, []);
        d.model = () => luna(`Answer ${d.asked}`);
        d.wiki = wikiOfYear(year);
        await get(d);
        assert.equal(db.docs.get(DOC).recent, true, String(year));
        d.clock.t += REFRESH_DAYS * DAY - 1000;
        assert.equal((await get(d)).headers['Cache-Control'], CACHE_CURRENT);
        d.clock.t += 2000;
        assert.equal((await get(d)).headers['Cache-Control'], CACHE_STALE);
        assert.equal(await revalidatePass(d, KEYS), 1);
        assert.equal(d.asked, 2);
        assert.deepEqual(db.docs.get(DOC).titles.map((t) => t.title),
            ['Answer 2']);
        assert.equal(db.docs.get(DOC).refreshed, true);
        // Once: it stands from here, however long.
        d.clock.t += 10 * REFRESH_DAYS * DAY;
        assert.equal((await get(d)).headers['Cache-Control'], CACHE_CURRENT);
        assert.equal(db.docs.has(QUEUE), false);
      }
    }));

test('an answer about an older title is not asked again', async () => {
  const db = fakeDb();
  const d = deps(db, [luna('Ida')]);
  d.wiki = wikiOfYear(2024);
  await get(d);
  assert.equal(db.docs.get(DOC).recent, undefined);
  d.clock.t += 10 * REFRESH_DAYS * DAY;
  assert.equal((await get(d)).headers['Cache-Control'], CACHE_CURRENT);
  assert.equal(d.asked, 1);
});

test('a model switch does not use up the one re-ask', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.model = () => luna(`Answer ${d.asked}`);
  d.wiki = wikiOfYear(2026);
  await get(d);
  // As if another model had given it.
  db.docs.set(DOC, {...db.docs.get(DOC), model: 'gemini-old'});
  d.clock.t += DAY;
  await get(d);
  assert.equal(await revalidatePass(d, KEYS), 1);
  assert.equal(db.docs.get(DOC).refreshed, undefined);
  d.clock.t += REFRESH_DAYS * DAY + 1000;
  assert.equal((await get(d)).headers['Cache-Control'], CACHE_STALE);
}));

// --- The pass fits in its function's time ----------------------------------

test('a pass of the slowest titles ends inside its time, and counts only '
  + 'what it asked', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.model = () => luna('New');
  // Every service at its slowest: the model never answers.
  d.takes = {cinemeta: 3900, wiki: 1900, openai: 600000};
  for (let i = 0; i < REVALIDATE_BATCH + 4; i++) {
    storeOldAt(db, `tt${2000 + i}`);
    db.docs.set(`similarRevalidate/${STORE}_movie_tt${2000 + i}`,
        {type: 'movie', id: `tt${2000 + i}`, markedAt: i, tries: 0});
  }
  const began = d.clock.t;
  const asked = await revalidatePass(d, KEYS);
  const took = d.clock.t - began;
  assert.ok(took <= PASS_SECONDS * 1000, `took ${took / 1000} s`);
  assert.ok(PASS_SECONDS <= 540 - 60, 'a minute short of the function\'s');
  assert.equal(asked, REVALIDATE_BATCH);
  assert.ok(REVALIDATE_BATCH * TITLE_SECONDS <= PASS_SECONDS);
  for (const g of given(d, 'openai')) {
    assert.ok(g.ms <= TITLE_SECONDS * 1000);
  }
  assert.equal(db.docs.get(`similarReasks/${day(d)}`).n, asked);
}));

test('a pass starts no title it could not finish', quietly(async () => {
  const db = fakeDb();
  const d = deps(db, []);
  d.model = () => luna('New');
  for (let i = 0; i < 8; i++) {
    storeOldAt(db, `tt${3000 + i}`);
    db.docs.set(`similarRevalidate/${STORE}_movie_tt${3000 + i}`,
        {type: 'movie', id: `tt${3000 + i}`, markedAt: i, tries: 0});
  }
  // Firestore crawling: each title's claim takes a hundred seconds.
  const real = db.runTransaction.bind(db);
  let slow = true;
  db.runTransaction = async (fn) => {
    if (slow) d.clock.t += 100 * 1000;
    slow = !slow;
    return real(fn);
  };
  const began = d.clock.t;
  const asked = await revalidatePass(d, KEYS);
  // Started at 0, 100, 200, 300 and 400 seconds; at 500 there is no
  // room for another.
  assert.equal(asked, 5);
  assert.ok(d.clock.t - began <= 540 * 1000);
  const left = [...db.docs.keys()]
      .filter((p) => p.startsWith('similarRevalidate/'));
  assert.equal(left.length, 8 - asked, 'the rest wait, untouched');
  assert.equal(db.docs.get(`similarReasks/${day(d)}`).n, asked);
  for (const p of left) assert.equal(db.docs.get(p).tries, 0);
}));

test('a re-ask that never reaches the model is not counted',
    quietly(async () => {
      const db = fakeDb();
      storeOld(db);
      const d = deps(db, [luna('Never')]);
      await get(d);
      d.meta = response(500, {});
      assert.equal(await revalidatePass(d, KEYS), 0);
      assert.equal(d.asked, 0);
      assert.equal(db.docs.has(`similarReasks/${day(d)}`), false);
      assert.equal(db.docs.get(QUEUE).tries, 1);
      assert.equal(db.docs.get(DOC).model, 'gemini-old');
    }));

// --- The contact goes to Wikimedia and to nobody else ----------------------

test('the contact Wikimedia is given reaches no model, no catalogue, no '
  + 'log and no stored document', async () => {
  const {USER_AGENT, CONTACT_ENV, userAgent} = require('../wiki');
  const MAIL = 'zqx-contact@example.org';
  // The repository's address, which the source carries, and the address
  // the environment adds: neither may leave by another road.
  const page = /\((https:[^\s;()]+)/.exec(USER_AGENT)[1];
  const secret = [MAIL, page, USER_AGENT];
  const lines = [];
  const [log, warn, error] = [console.log, console.warn, console.error];
  console.log = console.warn = console.error =
    (...args) => lines.push(args.join(' '));
  const runs = [];
  try {
    // Wikimedia answering, knowing nothing, failing and limiting; the
    // model answering and failing over; and the scheduled pass.
    const limited = () => ({status: 429, ok: false,
      headers: {get: () => '40'}, json: async () => ({})});
    for (const wiki of [wikiKnows, wikiKnowsNothing, wikiDown, limited]) {
      for (const answers of [[luna('Ghost in the Shell')],
        [response(500, {})]]) {
        const d = deps(fakeDb(), answers);
        d.env = {[CONTACT_ENV]: MAIL};
        d.fallback = [gemini('Ghost in the Shell')];
        d.wiki = wiki;
        const res = await get(d);
        assert.equal(res.statusCode, 200);
        lines.push(JSON.stringify(res.body ?? null),
            JSON.stringify(res.headers ?? null));
        runs.push(d);
      }
    }
    const db = fakeDb();
    storeOld(db);
    const pass = deps(db, [luna('Ghost in the Shell')]);
    pass.env = {[CONTACT_ENV]: MAIL};
    pass.wiki = wikiKnows;
    await revalidatePass(pass, KEYS);
    runs.push(pass);
  } finally {
    console.log = log;
    console.warn = warn;
    console.error = error;
  }
  let toWikimedia = 0;
  for (const d of runs) {
    for (const call of d.calls) {
      const sent = [call.url, JSON.stringify(call.init?.headers ?? {}),
        String(call.init?.body ?? '')].join('\n');
      if (isWiki(call.url)) {
        toWikimedia++;
        assert.equal(call.init.headers['User-Agent'], userAgent(d.env));
        assert.ok(call.init.headers['User-Agent'].includes(MAIL));
        // In that one header, and not in the address asked.
        assert.ok(!secret.some((s) => call.url.includes(s)), call.url);
        continue;
      }
      for (const s of secret) {
        assert.ok(!sent.includes(s),
            `${new URL(call.url).hostname} was sent the contact`);
      }
    }
    for (const [path, doc] of d.db.docs) {
      for (const s of secret) {
        assert.ok(!JSON.stringify(doc).includes(s), `${path} holds it`);
      }
    }
  }
  assert.ok(toWikimedia > 0);
  assert.ok(runs.some((d) => d.asked > 0) && runs.some((d) => d.fellBack > 0));
  for (const line of lines) {
    for (const s of secret) assert.ok(!line.includes(s), line);
  }
});

// --- Nothing of TMDB's reaches a model, by any road ------------------------

test('text from Cinemeta and from TMDB reaches no model, through any '
  + 'source of facts', quietly(async () => {
  const MARK = 'ZQX-NOT-FOR-A-MODEL';
  // Every field Cinemeta gives, and some it might, carrying the mark.
  const marked = (id, type) => response(200, {meta: {
    id, imdb_id: id, type,
    name: 'Avalon',
    releaseInfo: '2001',
    year: '2001',
    description: `${MARK} overview`,
    genres: [`${MARK} genre`],
    genre: [`${MARK} genre`],
    runtime: `${MARK} min`,
    country: `${MARK} country`,
    director: [`${MARK} director`],
    writer: [`${MARK} writer`],
    cast: [`${MARK} actor`],
    awards: `${MARK} awards`,
    slug: `${MARK}-slug`,
    tagline: `${MARK} tagline`,
    links: [{name: `${MARK} link`, category: 'Genres', url: MARK}],
    trailers: [{source: MARK}],
    videos: [{title: `${MARK} episode`, overview: `${MARK} overview`}],
    moviedb_id: 9999,
    popularities: {moviedb: 1},
  }});
  const {askAbout} = require('../similar');
  const runs = [];
  // The route, with each kind of Wikimedia, both models asked.
  for (const wiki of [wikiKnows, wikiKnowsNothing, wikiDown]) {
    const d = deps(fakeDb(), [response(500, {})]);
    d.fallback = [gemini('Ghost in the Shell')];
    d.meta = marked;
    d.wiki = wiki;
    assert.equal((await get(d)).statusCode, 200);
    assert.equal(d.asked + d.fellBack, 2);
    runs.push(d);
  }
  // And every source of facts there is, each by itself.
  assert.ok(Object.keys(SOURCES).length >= 1);
  for (const source of Object.keys(SOURCES)) {
    const d = deps(fakeDb(), [response(500, {})]);
    d.fallback = [gemini('Ghost in the Shell')];
    d.meta = marked;
    d.wiki = wikiKnows;
    await askAbout(d, KEYS, 'movie', ID, {fallback: true,
      deadline: d.clock.t + ASK_MS, sources: [source]});
    assert.equal(d.asked + d.fellBack, 2, source);
    runs.push(d);
  }
  for (const d of runs) {
    for (const call of d.calls) {
      const host = new URL(call.url).hostname;
      // The fake fetch fails the test on any host but these five, so a
      // request to TMDB cannot pass; this says so where it is read.
      assert.ok(!/tmdb|themoviedb/i.test(call.url), call.url);
      if (host.endsWith('strem.io') || isWiki(call.url)) continue;
      assert.ok(call.init.body.includes('Avalon (2001)'), 'the name is sent');
      assert.ok(!call.init.body.includes(MARK), `${host} was sent the mark`);
      assert.ok(!call.url.includes(MARK));
      assert.ok(!JSON.stringify(call.init.headers).includes(MARK));
    }
    for (const [path, doc] of d.db.docs) {
      assert.ok(!JSON.stringify(doc).includes(MARK), `${path} holds it`);
    }
  }
}));

test('a title only another Wikipedia describes is asked about with that '
  + 'summary, told to answer in English, and stored as such', async () => {
  const db = fakeDb();
  const d = deps(db, [luna('Ida')]);
  d.meta = cinemeta({name: 'The Salt Road', releaseInfo: '2018'});
  const entity = structuredClone(WIKI.entity);
  for (const item of Object.values(entity.entities)) {
    item.sitelinks = {frwiki: {title: 'La Route du sel'}};
  }
  d.wiki = (url) => {
    const host = new URL(url).hostname;
    if (host === 'fr.wikipedia.org') {
      return response(200, {query: {pages: [{title: 'La Route du sel',
        extract: 'La Route du sel est un film.'}]}});
    }
    assert.notEqual(host, 'en.wikipedia.org');
    return response(200,
        wikiKind(url) === 'entity' ? entity : WIKI[wikiKind(url)]);
  };
  await get(d);
  const asked = sent(d).input;
  assert.match(asked, /If you do not, use them\. Part of the notes is not in English; answer in English all the same, each title by its English name\.\n\nWhat is known about it:\nSummary \(in French, from the French Wikipedia\): La Route du sel est un film\.\n/);
  assert.equal(db.docs.get(DOC).facts, 'wiki');
  assert.equal(db.docs.get(DOC).factsLang, 'fr');
});

test('an English summary says nothing of languages, in the question or '
  + 'the store', async () => {
  const db = fakeDb();
  const d = deps(db, [luna('Ida')]);
  d.meta = cinemeta({name: 'The Salt Road', releaseInfo: '2018'});
  d.wiki = wikiKnows;
  await get(d);
  assert.ok(!sent(d).input.includes('not in English'));
  assert.ok(!Object.hasOwn(db.docs.get(DOC), 'factsLang'));
});
