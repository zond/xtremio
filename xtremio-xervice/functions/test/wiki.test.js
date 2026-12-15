// `node --test` from functions/: `wiki.js` against a Firestore, a Wikidata
// and a Wikipedia that live in this file. Nothing here needs node_modules.
//
// `fixtures/wiki-movie.json` is an invented film as Wikidata and Wikipedia
// would answer about it. `fixtures/wiki-movie.facts.txt` is what the
// recommendation bench says about those answers: `sourced_facts("W", …)`
// in `tool/recommendations/blind_bench.py`, run on that file with its
// `web_get` stubbed. Change the wording there and here together.

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const {
  titleFor,
  recordOf,
  factsText,
  leadOf,
  sentencesUpto,
  Refusal,
  USER_AGENT,
  CONTACT_ENV,
  userAgent,
  userAgentProblem,
  kindOf: kindIn,
  LIMIT_DOC,
  LIMIT_SECONDS,
  LIMIT_CAP_SECONDS,
  SETTLED_DAYS,
  RECENT_DAYS,
  UNKNOWN_DAYS,
  RETRY_MINUTES,
  GAP_MS,
  TRIES,
  LEAD_CHARS,
  otherArticles,
  languageName,
  OTHER_WIKIS,
  OTHER_TRIES,
  leadLimit,
  LEAD_MISSED_DAYS,
  DENSE_LEAD_CHARS,
  UNSPACED_LEAD_CHARS,
} = require('../wiki');

const fixture = (name) =>
  fs.readFileSync(path.join(__dirname, 'fixtures', name), 'utf8');
const FILM = JSON.parse(fixture('wiki-movie.json'));
const ID = FILM.imdb;
const QID = FILM.qid;
const START = Date.UTC(2026, 11, 15, 12);
const DAY = 24 * 60 * 60 * 1000;

function fakeDb() {
  const docs = new Map();
  return {
    docs,
    collection: (name) => ({
      doc: (id) => ({
        async get() {
          const key = `${name}/${id}`;
          return {exists: docs.has(key),
            data: () => structuredClone(docs.get(key))};
        },
        async set(data) {
          docs.set(`${name}/${id}`, structuredClone(data));
        },
      }),
    }),
  };
}

function response(status, body, headers = {}) {
  return {
    status,
    ok: status >= 200 && status < 300,
    headers: {get: (name) => headers[name.toLowerCase()] ?? null},
    json: async () => body,
  };
}

/** Which of the four requests [url] is. */
function kindOf(url) {
  const u = new URL(url);
  const q = u.searchParams;
  if (u.hostname === 'en.wikipedia.org') return 'lead';
  // Another language's Wikipedia: `other`, which a test answers by URL.
  if (u.hostname.endsWith('.wikipedia.org')) return 'other';
  assert.equal(u.hostname, 'www.wikidata.org');
  if (q.get('list') === 'search') return 'search';
  return q.get('props') === 'labels' ? 'labels' : 'entity';
}

/**
 * Deps whose Wikidata and Wikipedia answer from [answers], `{search,
 * entity, labels, lead}`, each a body or a function of the URL giving a
 * response. Requests are kept in `d.calls`, waits in `d.slept`.
 */
function deps(answers, db = fakeDb()) {
  const clock = {t: START};
  const d = {
    db,
    clock,
    // No address of the machine's own: the tests say which they send.
    env: {},
    calls: [],
    slept: [],
    now: () => clock.t,
    sleep: async (ms) => {
      d.slept.push(ms);
      clock.t += ms;
    },
    fetch: async (url, init) => {
      const kind = kindOf(url);
      d.calls.push({url, init, kind});
      const answer = answers[kind];
      if (answer instanceof Error) throw answer;
      return typeof answer === 'function' ? answer(url) : response(200, answer);
    },
  };
  return d;
}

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

const item = (id, rank = 'normal') => ({rank, mainsnak: {snaktype: 'value',
  datavalue: {value: {id}}}});
const time = (t) => ({rank: 'normal', mainsnak: {snaktype: 'value',
  datavalue: {value: {time: t}}}});
const quantity = (amount, unit = '1') => ({rank: 'normal', mainsnak: {
  snaktype: 'value', datavalue: {value: {amount, unit}}}});
const MINUTE = 'http://www.wikidata.org/entity/Q7727';

/** Answers about an item with [claims] and, with [article], an article. */
function about(claims, labels, article, extract) {
  return {
    search: {query: {search: [{title: 'Q5'}]}},
    entity: {entities: {Q5: {claims,
      sitelinks: article ? {enwiki: {title: article}} : {}}}},
    labels: {entities: Object.fromEntries(Object.entries(labels)
        .map(([q, value]) => [q, {labels: {en: {value}}}]))},
    lead: {query: {pages: [extract == null ? {missing: true} : {extract}]}},
  };
}

test('a film\'s facts are the bench\'s, word for word', async () => {
  const d = deps(FILM);
  const record = await titleFor(d, 'movie', ID);
  assert.equal(factsText(record) + '\n', fixture('wiki-movie.facts.txt'));
  assert.equal(record.qid, QID);
  assert.equal(record.article, 'The Salt Road (2018 film)');
  assert.ok(record.lead.length <= LEAD_CHARS);
});

test('four requests, each saying what asks and nothing else', async () => {
  const d = deps(FILM);
  await titleFor(d, 'movie', ID);
  assert.deepEqual(d.calls.map((c) => c.kind).sort(),
      ['entity', 'labels', 'lead', 'search']);
  assert.deepEqual(d.calls.slice(0, 2).map((c) => c.kind),
      ['search', 'entity']);
  const [search, entity] = d.calls.map((c) => new URL(c.url).searchParams);
  assert.equal(search.get('srsearch'), `haswbstatement:P345=${ID}`);
  assert.equal(entity.get('ids'), QID);
  // Every Wikipedia's link is asked for, not the English one's alone.
  assert.equal(entity.get('sitefilter'), null);
  // And the item's English name, in the same request.
  assert.equal(entity.get('props'), 'claims|sitelinks|labels');
  assert.equal(entity.get('languages'), 'en|mul');
  const lead = new URL(d.calls.find((c) => c.kind === 'lead').url);
  assert.equal(lead.searchParams.get('titles'), 'The Salt Road (2018 film)');
  assert.equal(lead.searchParams.get('exintro'), '1');
  const labels = new URL(d.calls.find((c) => c.kind === 'labels').url);
  // Six of the nine cast statements, each item once, and no deprecated one.
  const asked = labels.searchParams.get('ids').split('|');
  assert.ok(!asked.includes('Q9003') && !asked.includes('Q9046'), asked);
  assert.equal(new Set(asked).size, asked.length);
  for (const call of d.calls) {
    assert.deepEqual(Object.keys(call.init.headers).sort(),
        ['Accept', 'User-Agent']);
    assert.equal(call.init.headers['User-Agent'], USER_AGENT);
  }
  // A pause before every request but the first.
  assert.deepEqual(d.slept, [GAP_MS, GAP_MS, GAP_MS]);
});

test('a User-Agent passes when it is a name, a version and a contact',
    () => {
      for (const good of [
        'some-app/1.0 (https://example.org/some-app)',
        'some-app/2.3.1 (someone@example.org) node/22',
        'some-app/1.0 (https://example.org/some-app; someone@example.org)',
      ]) {
        assert.equal(userAgentProblem(good), null, good);
      }
      for (const bad of [
        '',
        undefined,
        'Mozilla/5.0',
        'node',
        'some-app (https://example.org)',
        'some-app/1.0',
        'some-app/1.0 (a server)',
        'film-facts-fetcher/1.0 (server-side; one cached lookup per title)',
      ]) {
        assert.equal(typeof userAgentProblem(bad), 'string', String(bad));
      }
    });

test('the User-Agent every request carries follows the policy and names '
  + 'no address of its own', () => {
  // The rule, not the wording: a name, a version, and a contact that is
  // somewhere Wikimedia can read about this.
  assert.equal(userAgentProblem(USER_AGENT), null);
  assert.match(USER_AGENT, /^[\w.-]+\/[\w.-]+ \(https:\/\/[^\s;()]+\)$/);
  // Whose address goes beside it is the owner's to set, outside the source.
  assert.ok(!USER_AGENT.includes('@'));
  assert.equal(userAgent({}), USER_AGENT);
  assert.equal(userAgent(undefined), userAgent(process.env));
});

test('an address in the environment joins the contact, and nothing else '
  + 'can', () => {
  const with_ = userAgent({[CONTACT_ENV]: ' someone@example.org '});
  assert.equal(userAgentProblem(with_), null);
  assert.ok(with_.startsWith(USER_AGENT.slice(0, -1) + '; '));
  assert.ok(with_.endsWith('; someone@example.org)'));
  for (const bad of [
    '',
    'not an address',
    'someone@example.org\r\nX-Injected: 1',
    'someone@example.org) evil/1.0 (',
    'someone@example.org; https://example.org/elsewhere',
    'a@b',
    42,
    null,
  ]) {
    assert.equal(userAgent({[CONTACT_ENV]: bad}), USER_AGENT, String(bad));
  }
});

test('every request to Wikimedia carries the environment\'s contact',
    async () => {
      const d = deps(FILM);
      d.env = {[CONTACT_ENV]: 'someone@example.org'};
      await titleFor(d, 'movie', ID);
      assert.equal(d.calls.length, 4);
      for (const call of d.calls) {
        assert.equal(call.init.headers['User-Agent'], userAgent(d.env));
        assert.ok(call.init.headers['User-Agent']
            .includes('someone@example.org'));
        // In the header only: never in the address asked.
        assert.ok(!call.url.includes('example.org'), call.url);
      }
    });

test('a deploy is refused while the User-Agent is not one, and only then',
    () => {
      const {problems} = require('../predeploy');
      assert.deepEqual(problems('some-app/1.0 (https://example.org/app)'), []);
      const found = problems('some-app/1.0 (a server)');
      assert.equal(found.length, 1);
      assert.match(found[0], /USER_AGENT/);
      // The tree's own: whatever it is, the script's word is the check's.
      assert.equal(problems().length, userAgentProblem(USER_AGENT) ? 1 : 0);
      const firebase = JSON.parse(fs.readFileSync(
          path.join(__dirname, '..', '..', 'firebase.json'), 'utf8'));
      assert.deepEqual(firebase.functions.predeploy,
          ['node "$RESOURCE_DIR/predeploy.js"']);
    });

test('a series says who created it, how long an episode is and how many '
  + 'seasons', async () => {
  const d = deps(about({
    P136: [item('Q1')],
    P170: [item('Q2')],
    P57: [item('Q3')],
    P161: [item('Q4')],
    P580: [time('+2022-02-18T00:00:00Z')],
    P2047: [quantity('+48.5', MINUTE)],
    P2437: [quantity('+2')],
    P1113: [quantity('+19')],
  }, {Q1: 'thriller', Q2: 'Dana Creator', Q3: 'Ben Director', Q4: 'A Lead'},
  'Office (TV series)', 'Office is a series.  It is set\nin an office.'));
  const record = await titleFor(d, 'series', 'tt7700001');
  assert.equal(factsText(record), [
    'Summary: Office is a series. It is set in an office.',
    'Year: 2022',
    'Genres: thriller',
    'Runtime: 48 minutes an episode',
    'Seasons: 2',
    'Created by: Dana Creator',
    'Director: Ben Director',
    'Cast: A Lead',
  ].join('\n'));
  assert.equal(record.year, 2022);
});

test('a film takes neither a creator nor a first broadcast', () => {
  const entity = {claims: {P170: [item('Q2')],
    P580: [time('+1990-01-01T00:00:00Z')], P2437: [quantity('+3')],
    P577: [time('+2001-01-20T00:00:00Z')]}};
  const record = recordOf('movie', 'Q5', entity, {Q2: 'Someone'}, '');
  assert.deepEqual(record.fields, [{k: 'Year', v: '2001'}]);
});

test('a title Wikidata has no item for is null, and is not asked about '
  + 'again for days', async () => {
  const d = deps({search: {query: {search: []}}});
  assert.equal(await titleFor(d, 'movie', ID), null);
  assert.equal(d.calls.length, 1);
  assert.equal(factsText(null), '');
  d.clock.t += UNKNOWN_DAYS * DAY - 1000;
  assert.equal(await titleFor(d, 'movie', ID), null);
  assert.equal(d.calls.length, 1);
  d.clock.t += 2000;
  await titleFor(d, 'movie', ID);
  assert.equal(d.calls.length, 2, 'and then it is');
});

test('a search hit that is not an item is no item', async () => {
  const d = deps({search: {query: {search: [{title: 'Talk:Q5'}]}}});
  assert.equal(await titleFor(d, 'movie', ID), null);
});

test('an item with no article gives its statements, and asks Wikipedia '
  + 'nothing', async () => {
  const d = deps(about({P136: [item('Q1')], P577: [time('+2026-03-01T')]},
      {Q1: 'horror film'}, null));
  const record = await titleFor(d, 'movie', ID);
  assert.equal(factsText(record), 'Year: 2026\nGenres: horror film');
  assert.equal(record.article, null);
  assert.ok(!d.calls.some((c) => c.kind === 'lead'));
});

test('an article with no lead to use gives the statements alone',
    async () => {
      for (const extract of [null, '', ' \n ']) {
        const d = deps(about({P136: [item('Q1')]}, {Q1: 'horror film'},
            'Some Film', extract));
        const record = await titleFor(d, 'movie', ID);
        assert.equal(factsText(record), 'Genres: horror film');
        assert.equal(record.lead, '');
      }
    });

test('an item that says nothing gives no facts, and asks for no names',
    async () => {
      const d = deps(about({}, {}, null));
      const record = await titleFor(d, 'movie', ID);
      assert.equal(factsText(record), '');
      assert.deepEqual(d.calls.map((c) => c.kind), ['search', 'entity']);
    });

test('a statement with no English name is left out', () => {
  const entity = {claims: {P136: [item('Q1'), item('Q2')],
    P57: [item('Q3')]}};
  const record = recordOf('movie', 'Q5', entity, {Q2: 'drama film'}, '');
  assert.deepEqual(record.fields, [{k: 'Genres', v: 'drama film'}]);
});

test('a duration is read in minutes, seconds or hours, and in nothing '
  + 'else', () => {
  const unit = (q) => `http://www.wikidata.org/entity/${q}`;
  const runtime = (...claims) => factsText(
      recordOf('movie', 'Q5', {claims: {P2047: claims}}, {}, ''));
  assert.equal(runtime(quantity('+107', MINUTE)), 'Runtime: 107 minutes');
  assert.equal(runtime(quantity('+5400', unit('Q11574'))),
      'Runtime: 90 minutes');
  assert.equal(runtime(quantity('+2', unit('Q25235'))),
      'Runtime: 120 minutes');
  assert.equal(runtime(quantity('+3', unit('Q199')),
      quantity('+88', MINUTE)), 'Runtime: 88 minutes');
  assert.equal(runtime(quantity('+3', unit('Q199'))), '');
  // A half goes to the even minute, as the bench's `round` sends it.
  assert.equal(runtime(quantity('+96.5', MINUTE)), 'Runtime: 96 minutes');
  assert.equal(runtime(quantity('+97.5', MINUTE)), 'Runtime: 98 minutes');
});

test('a lead is cut at a sentence, and an initial does not end one', () => {
  assert.equal(sentencesUpto('One. Two. Three.', 9), 'One. Two.');
  assert.equal(sentencesUpto('By J. Lis and Dr. Who. Then more.', 24),
      'By J. Lis and Dr. Who.');
  // Never cut after a title: `Dr.` is not where a sentence ends.
  assert.equal(sentencesUpto('See Dr. Who now. Next.', 8), 'See Dr. ...');
  assert.equal(sentencesUpto('A very long first sentence, without end', 12),
      'A very long ...');
  assert.equal(leadOf({query: {pages: [{extract: ' a b\n\nc '}]}}),
      'a b c');
  assert.equal(leadOf({query: {pages: []}}), '');
  assert.equal(leadOf(null), '');
});

test('a 429 is waited out as long as it says, and asked again',
    async () => {
      let busy = 2;
      const d = deps({...FILM, entity: () => (busy-- > 0 ?
        response(429, {}, {'retry-after': '2'}) :
        response(200, FILM.entity))});
      const record = await titleFor(d, 'movie', ID);
      assert.equal(factsText(record) + '\n', fixture('wiki-movie.facts.txt'));
      assert.equal(d.calls.filter((c) => c.kind === 'entity').length, 3);
      assert.deepEqual(d.slept.filter((ms) => ms !== GAP_MS), [2000, 2000]);
    });

test('a 429 that never ends is a failure, after a few tries', async () => {
  const d = deps({...FILM,
    search: () => response(429, {}, {'retry-after': '1'})});
  let refused;
  const lines = await quietly(async () => {
    refused = await titleFor(d, 'movie', ID).catch((e) => e);
  });
  assert.ok(refused instanceof Refusal);
  assert.equal(refused.message, 'Wikimedia busy');
  assert.equal(d.calls.length, TRIES);
  assert.equal(lines.length, 1);
});

test('a 429 asking for longer than there is is not waited on', async () => {
  const d = deps({...FILM,
    search: () => response(429, {}, {'retry-after': '30'})});
  let refused;
  await quietly(async () => {
    refused = await titleFor(d, 'movie', ID, {seconds: 5})
        .catch((e) => e);
  });
  assert.equal(refused.message, 'Wikimedia busy');
  assert.equal(d.calls.length, 1);
  assert.deepEqual(d.slept, []);
});

test('a title is given up on when its time is spent', async () => {
  const d = deps({...FILM, entity: (url) => {
    d.clock.t += 6000;
    return response(200, FILM.entity);
  }});
  let refused;
  await quietly(async () => {
    refused = await titleFor(d, 'movie', ID, {seconds: 5})
        .catch((e) => e);
  });
  assert.equal(refused.message, 'Wikimedia too slow');
});

test('a failed fetch with nothing stored is refused, and held back',
    async () => {
      const d = deps({search: () => response(500, {})});
      const lines = await quietly(async () => {
        await assert.rejects(titleFor(d, 'movie', ID), Refusal);
        d.clock.t += RETRY_MINUTES * 60 * 1000 - 1000;
        await assert.rejects(titleFor(d, 'movie', ID),
            /Wikimedia held back/);
        assert.equal(d.calls.length, 1, 'not asked while held back');
        d.clock.t += 2000;
        await assert.rejects(titleFor(d, 'movie', ID), Refusal);
        assert.equal(d.calls.length, 2);
      });
      assert.equal(lines[0], `wiki movie ${ID}: Wikimedia answered 500`);
    });

test('a failed fetch serves what is stored and holds the title back',
    async () => {
      const db = fakeDb();
      const good = deps(FILM, db);
      const first = await titleFor(good, 'movie', ID);
      const d = deps({search: new TypeError('fetch failed')}, db);
      d.clock.t = START + SETTLED_DAYS * DAY + 1000;
      await quietly(async () => {
        assert.deepEqual(await titleFor(d, 'movie', ID), first);
        assert.deepEqual(await titleFor(d, 'movie', ID), first);
      });
      assert.equal(d.calls.length, 1);
    });

test('a fetch error says its kind and never what was asked', async () => {
  const d = deps({search: Object.assign(
      new TypeError('fetch failed https://www.wikidata.org/w/api.php?x=1'),
      {cause: 'https://secret.example/'})});
  let refused;
  const lines = await quietly(async () => {
    refused = await titleFor(d, 'movie', ID).catch((e) => e);
  });
  assert.equal(refused.message, 'Wikimedia unreachable (TypeError)');
  for (const line of lines) assert.doesNotMatch(line, /https?:/);
});

test('an answer that is not JSON is a failure', async () => {
  const d = deps({search: () => ({status: 200, ok: true, json: async () => {
    throw new SyntaxError('Unexpected token <');
  }})});
  await quietly(async () => {
    await assert.rejects(titleFor(d, 'movie', ID),
        /Wikimedia answer not understood/);
  });
});

test('a settled title is kept for months, a recent one for days',
    async () => {
      for (const [year, days] of [[2018, SETTLED_DAYS], [2025, RECENT_DAYS],
        [2026, RECENT_DAYS], [null, RECENT_DAYS]]) {
        const d = deps(about(
            year ? {P577: [time(`+${year}-05-01T00:00:00Z`)]} : {},
            {}, 'Some Film', 'Some film is a film.'));
        await titleFor(d, 'movie', ID);
        const asked = d.calls.length;
        d.clock.t = START + days * DAY - 1000;
        await titleFor(d, 'movie', ID);
        assert.equal(d.calls.length, asked, `${year} still fresh`);
        d.clock.t = START + days * DAY + 1000;
        await titleFor(d, 'movie', ID);
        assert.ok(d.calls.length > asked, `${year} re-fetched`);
      }
    });

test('only a Cinemeta movie or series id is looked up', async () => {
  const d = deps(FILM);
  for (const [type, id] of [['movie', 'nm123'], ['person', ID],
    ['movie', 'tt12|Q1'], ['__proto__', ID]]) {
    await assert.rejects(titleFor(d, type, id), Refusal);
  }
  assert.equal(d.calls.length, 0);
});

// --- A limit is every title's ----------------------------------------------

const LIMIT = `wiki/${LIMIT_DOC}`;

test('a 429 that cannot be waited out holds every title back until it '
  + 'says', async () => {
  const db = fakeDb();
  const d = deps({...FILM,
    search: () => response(429, {}, {'retry-after': '40'})}, db);
  await quietly(async () => {
    await assert.rejects(titleFor(d, 'movie', ID, {seconds: 5}),
        /Wikimedia busy/);
  });
  assert.equal(db.docs.get(LIMIT).until, START + 40000);
  assert.equal(d.calls.length, 1);

  // Another title, and a Wikimedia that would now answer: not asked.
  const other = deps(FILM, db);
  other.clock.t = START + 39000;
  await quietly(async () => {
    const refused = await titleFor(other, 'movie', 'tt7654321')
        .catch((e) => e);
    assert.ok(refused instanceof Refusal);
    assert.equal(refused.message, 'Wikimedia held back');
    assert.equal(refused.status, 503);
  });
  assert.equal(other.calls.length, 0);
  assert.equal(db.docs.has('wiki/movie_tt7654321'), false,
      'and nothing is written for it');

  other.clock.t = START + 41000;
  const record = await titleFor(other, 'movie', 'tt7654321');
  assert.equal(record.qid, QID);
  assert.equal(other.calls.length, 4);
});

test('a limit serves what is stored and asks nothing', async () => {
  const db = fakeDb();
  const good = deps(FILM, db);
  const first = await titleFor(good, 'movie', ID);
  db.docs.set(LIMIT, {until: START + 400 * DAY});
  const later = deps(FILM, db);
  later.clock.t = START + 200 * DAY;
  assert.deepEqual(await titleFor(later, 'movie', ID), first);
  assert.equal(later.calls.length, 0);
});

test('a 429 that never ends is every title\'s limit too, and one waited '
  + 'out is nobody\'s', async () => {
  const db = fakeDb();
  const d = deps({...FILM,
    search: () => response(429, {}, {'retry-after': '1'})}, db);
  await quietly(async () => {
    await assert.rejects(titleFor(d, 'movie', ID), /Wikimedia busy/);
  });
  // Two waits of a second, then the third 429's own second.
  assert.equal(db.docs.get(LIMIT).until, START + 2000 + 1000);

  const db2 = fakeDb();
  let busy = 1;
  const waited = deps({...FILM, entity: () => (busy-- > 0 ?
    response(429, {}, {'retry-after': '2'}) :
    response(200, FILM.entity))}, db2);
  await titleFor(waited, 'movie', ID);
  assert.equal(db2.docs.has(LIMIT), false);
});

test('a 429 that names no wait, or an absurd one, is held to sane bounds',
    async () => {
      for (const [headers, held] of [
        [{}, LIMIT_SECONDS],
        [{'retry-after': 'soon'}, LIMIT_SECONDS],
        [{'retry-after': '999999'}, LIMIT_CAP_SECONDS],
      ]) {
        const db = fakeDb();
        // No wait named is waited on five seconds, which one second of
        // budget does not hold.
        const d = deps({...FILM, search: () => response(429, {}, headers)},
            db);
        await quietly(async () => {
          await assert.rejects(titleFor(d, 'movie', ID, {seconds: 1}),
              Refusal);
        });
        assert.equal(db.docs.get(LIMIT).until - d.clock.t, held * 1000,
            JSON.stringify(headers));
      }
    });

test('other failures are the title\'s alone', async () => {
  const db = fakeDb();
  const d = deps({search: () => response(500, {})}, db);
  await quietly(async () => {
    await assert.rejects(titleFor(d, 'movie', ID), Refusal);
  });
  assert.equal(db.docs.has(LIMIT), false);
  const other = deps(FILM, db);
  assert.equal((await titleFor(other, 'movie', 'tt7654321')).qid, QID);
});

// --- What kind of title an item is -----------------------------------------

test('real titles say the kind Wikidata had them as, and each kind\'s id '
  + 'is the item of that name', () => {
  // `fixtures/wiki-kinds.json`: what Wikidata answered on the day it says.
  const real = JSON.parse(fixture('wiki-kinds.json'));
  assert.ok(real.titles.length >= 10);
  for (const title of real.titles) {
    assert.equal(kindIn(title), title.kind, `${title.name} (${title.qid})`);
  }
  for (const kind of ['episode', 'movie', 'series']) {
    assert.ok(real.titles.some((t) => t.kind === kind), kind);
  }
  // Every id the code names, by itself, and under the label read there.
  const source = fs.readFileSync(path.join(__dirname, '..', 'wiki.js'), 'utf8');
  const block = source.slice(source.indexOf('const NOT_A_TITLE'),
      source.indexOf('/** How much of the lead is sent'));
  const named = [...block.matchAll(/'(Q\d+)', \/\/ (.+)/g)]
      .map(([, id, label]) => [id, label]);
  assert.deepEqual(named.map(([id]) => id).sort(),
      Object.keys(real.kinds).sort());
  for (const [id, label] of named) {
    assert.equal(label, real.kinds[id].label, id);
    assert.equal(kindIn({claims: {P31: [item(id)]}}), real.kinds[id].kind, id);
  }
});

test('an item says which kind of title it is, when it leaves no doubt',
    () => {
      const of = (...ids) => kindIn({claims: {P31: ids.map((id) => item(id))}});
      assert.equal(of('Q11424'), 'movie');
      assert.equal(of('Q506240'), 'movie');
      assert.equal(of('Q24862', 'Q202866'), 'movie');
      assert.equal(of('Q5398426'), 'series');
      assert.equal(of('Q1259759'), 'series');
      assert.equal(of('Q21191270'), 'episode');
      assert.equal(of('Q3464665'), 'episode');
      assert.equal(of('Q1983062'), 'episode');
      assert.equal(of('Q11424', 'Q21191270'), 'episode');
      assert.equal(of('Q11424', 'Q5398426'), null, 'both is neither');
      assert.equal(of('Q1261214'), null);
      assert.equal(of(), null);
      assert.equal(kindIn({}), null);
      assert.equal(kindIn(null), null);
      // A deprecated statement says nothing.
      assert.equal(kindIn({claims: {P31: [item('Q21191270', 'deprecated'),
        item('Q11424')]}}), 'movie');
    });

test('a record carries its item\'s kind', async () => {
  const answers = about({P31: [item('Q21191270')]}, {}, 'Pilot', 'A pilot.');
  const record = await titleFor(deps(answers), 'movie', ID);
  assert.equal(record.kind, 'episode');
  const none = await titleFor(deps(about({}, {}, 'X', 'A film.')),
      'movie', ID);
  assert.equal(none.kind, null);
});

/** [answers] with the item named [name] in English, or in [language]. */
function called(answers, name, language = 'en') {
  const entity = structuredClone(answers.entity);
  entity.entities.Q5.labels = {[language]: {value: name}};
  return {...answers, entity};
}

test('a record carries its item\'s English name, or none', async () => {
  const film = about({}, {}, 'Skyscraper (2026 film)', 'A film.');
  const named = await titleFor(deps(called(film, '  Skyscraper Live ')),
      'movie', ID);
  assert.equal(named.name, 'Skyscraper Live');
  assert.equal(named.article, 'Skyscraper (2026 film)');
  // A name kept once for every language is the name where no English one
  // is, and the English one comes first where both are.
  const every = await titleFor(deps(called(film, 'Heat', 'mul')),
      'movie', ID);
  assert.equal(every.name, 'Heat');
  const both = called(film, 'Skyscraper Live');
  both.entity.entities.Q5.labels.mul = {value: 'Wolkenkratzer Live'};
  assert.equal((await titleFor(deps(both), 'movie', ID)).name,
      'Skyscraper Live');
  const blank = called(film, '  ');
  blank.entity.entities.Q5.labels.mul = {value: 'Heat'};
  assert.equal((await titleFor(deps(blank), 'movie', ID)).name, 'Heat');
  // Another language's name is not asked for and not taken.
  assert.equal((await titleFor(deps(called(film, 'Hitze', 'de')),
      'movie', ID)).name, null);
  // No English name, or something that is not one: none, said as none.
  for (const name of [undefined, '', '   ', 7, {value: 'x'}]) {
    const record = await titleFor(deps(called(film, name)), 'movie', ID);
    assert.equal(record.name, null, JSON.stringify(name));
  }
  // A name longer than any title's is cut.
  const long = await titleFor(deps(called(film, 'x'.repeat(900))),
      'movie', ID);
  assert.equal(long.name.length, 200);
});

test('a record kept before records held a name is fetched again',
    async () => {
      const db = fakeDb();
      const answers = called(about({P577: [time('+2018-05-01T00:00:00Z')]},
          {}, 'Some Film', 'Some film is a film.'), 'Some Film');
      const first = deps(answers, db);
      const record = await titleFor(first, 'movie', ID);
      // As a deploy before this one stored it: everything but the name.
      const old = structuredClone(db.docs.get(`wiki/movie_${ID}`));
      delete old.record.name;
      db.docs.set(`wiki/movie_${ID}`, old);
      const d = deps(answers, db);
      d.clock.t = START + DAY;
      assert.deepEqual(await titleFor(d, 'movie', ID), record);
      assert.ok(d.calls.length > 0, 'asked again');
      assert.equal(db.docs.get(`wiki/movie_${ID}`).record.name, 'Some Film');
      // One with a name, or with the name it has none, is not.
      const again = deps(answers, db);
      again.clock.t = START + 2 * DAY;
      await titleFor(again, 'movie', ID);
      assert.equal(again.calls.length, 0);
      // A title Wikidata has no item for is not asked about again either.
      const none = fakeDb();
      const nothing = deps({search: {query: {search: []}}}, none);
      assert.equal(await titleFor(nothing, 'movie', ID), null);
      const asked = nothing.calls.length;
      nothing.clock.t = START + DAY;
      assert.equal(await titleFor(nothing, 'movie', ID), null);
      assert.equal(nothing.calls.length, asked);
    });

// --- A lead that is not the title's own article ----------------------------

test('a lead is used only from the title\'s own article', () => {
  const page = (over) => ({title: 'The Salt Road (2018 film)',
    extract: 'The Salt Road is a film.', ...over});
  const lead = (query) => leadOf({query});
  assert.equal(lead({pages: [page()]}), 'The Salt Road is a film.');
  assert.equal(lead({normalized: [{from: 'a', to: 'A'}], pages: [page()]}),
      'The Salt Road is a film.', 'a name merely tidied is the same page');
  // The link was a redirect: to another article, or to a part of one.
  assert.equal(lead({redirects: [{from: 'The Salt Road (2018 film)',
    to: 'The Salt Road (novel)'}], pages: [page({title:
      'The Salt Road (novel)'})]}), '');
  assert.equal(lead({redirects: [{from: 'The Salt Road (2018 film)',
    to: 'List of films about salt', tofragment: 'The Salt Road'}],
  pages: [page({title: 'List of films about salt'})]}), '');
  // A page that sorts names out, and a list.
  assert.equal(lead({pages: [page({pageprops: {disambiguation: ''}})]}), '');
  assert.equal(lead({pages: [page({pageprops: {}})]}),
      'The Salt Road is a film.');
  assert.equal(lead({pages: [page({title: 'List of salt films'})]}), '');
  assert.equal(lead({pages: [page({title: 'Lists of films'})]}), '');
  assert.equal(lead({pages: [page({title: 'Listen to Me'})]}),
      'The Salt Road is a film.');
  assert.equal(lead({pages: [page({missing: true})]}), '');
  assert.equal(lead({pages: [page({invalid: true})]}), '');
});

test('the lead is asked for with what tells a redirect and a '
  + 'disambiguation page', async () => {
  const d = deps(FILM);
  await titleFor(d, 'movie', ID);
  const q = new URL(d.calls.find((c) => c.kind === 'lead').url).searchParams;
  assert.equal(q.get('prop'), 'extracts|pageprops');
  assert.equal(q.get('ppprop'), 'disambiguation');
  assert.equal(q.get('redirects'), '1');
});

test('a redirected article gives the statements and no summary',
    async () => {
      const answers = about({P57: [item('Q1')]}, {Q1: 'Ana Director'},
          'The Film', 'About the novel.');
      answers.lead = {query: {
        redirects: [{from: 'The Film', to: 'The Novel'}],
        pages: [{title: 'The Novel', extract: 'About the novel.'}]}};
      const record = await titleFor(deps(answers), 'movie', ID);
      assert.equal(record.lead, '');
      assert.equal(factsText(record), 'Director: Ana Director');
    });

test('an old "no item" is not served when Wikidata cannot be asked',
    async () => {
      const db = fakeDb();
      const none = deps({search: {query: {search: []}}}, db);
      assert.equal(await titleFor(none, 'movie', ID), null);
      const down = deps({search: () => response(500, {})}, db);
      down.clock.t = START + 30 * DAY;
      await quietly(async () => {
        await assert.rejects(titleFor(down, 'movie', ID), Refusal);
        // Held back after that failure, and still not an answer.
        await assert.rejects(titleFor(down, 'movie', ID),
            /Wikimedia held back/);
      });
      assert.equal(down.calls.length, 1);
    });

// --- An article in another language ----------------------------------------

/** Answers about item Q5 with [links], `{site: article}`, and [claims]. */
function linked(links, claims = {P136: [item('Q1')]},
    labels = {Q1: 'drama film'}) {
  const answers = about(claims, labels, links.enwiki ?? null, null);
  answers.entity.entities.Q5.sitelinks = Object.fromEntries(
      Object.entries(links).map(([site, title]) => [site, {title}]));
  return answers;
}

/** Other Wikipedias answering [leads], `{lang: extract}`; others have none. */
const others = (leads) => (url) => {
  const lang = new URL(url).hostname.split('.')[0];
  const extract = leads[lang];
  return response(200, {query: {pages: [typeof extract === 'string' ?
    {title: 'x', extract} : extract ?? {missing: true}]}});
};

const hosts = (d, kind) => d.calls.filter((c) => c.kind === kind)
    .map((c) => new URL(c.url).hostname);

test('with no English article the lead is another Wikipedia\'s, in its '
  + 'own language and said to be', async () => {
  const d = deps({
    ...linked({dewiki: 'Der Film', frwiki: 'Le Film (film, 2026)'}),
    other: others({fr: 'Le Film est un film français.',
      de: 'Der Film ist ein Film.'}),
  });
  const record = await titleFor(d, 'movie', ID);
  assert.equal(record.lead, 'Le Film est un film français.');
  assert.equal(record.lang, 'fr');
  assert.equal(record.article, null);
  assert.equal(factsText(record),
      'Summary (in French, from the French Wikipedia): ' +
      'Le Film est un film français.\nGenres: drama film');
  // Four requests still, and the article asked for by its own name.
  assert.equal(d.calls.length, 4);
  assert.deepEqual(hosts(d, 'other'), ['fr.wikipedia.org']);
  const asked = new URL(d.calls.at(-1).url).searchParams;
  assert.equal(asked.get('titles'), 'Le Film (film, 2026)');
  assert.equal(asked.get('redirects'), '1');
  assert.equal(asked.get('ppprop'), 'disambiguation');
  assert.equal(d.calls.at(-1).init.headers['User-Agent'], USER_AGENT);
  assert.deepEqual(d.slept, [GAP_MS, GAP_MS, GAP_MS]);
});

test('the Wikipedia in the title\'s own language is asked before a '
  + 'larger one', async () => {
  const d = deps({
    ...linked({frwiki: 'Le Film', dewiki: 'Der Film', kkwiki: 'Фильм'},
        {P364: [item('Q7')]}, {Q7: 'Kazakh'}),
    other: others({kk: 'Фильм — қазақ фильмі.', fr: 'Le Film.'}),
  });
  const record = await titleFor(d, 'movie', ID);
  assert.equal(record.lang, 'kk');
  assert.deepEqual(hosts(d, 'other'), ['kk.wikipedia.org']);
  assert.match(factsText(record),
      /^Summary \(in Kazakh, from the Kazakh Wikipedia\): Фильм/);
});

test('a second Wikipedia is asked when the first has no lead to use, and '
  + 'never a third', async () => {
  const links = {frwiki: 'F', dewiki: 'D', eswiki: 'E'};
  const d = deps({...linked(links), other: others({de: 'Der Film.'})});
  const record = await titleFor(d, 'movie', ID);
  assert.equal(record.lang, 'de');
  assert.deepEqual(hosts(d, 'other'),
      ['fr.wikipedia.org', 'de.wikipedia.org']);
  // A pause before each.
  assert.deepEqual(d.slept, [GAP_MS, GAP_MS, GAP_MS, GAP_MS]);

  const none = deps({...linked(links), other: others({es: 'La película.'})});
  const bare = await titleFor(none, 'movie', ID);
  assert.equal(bare.lead, '');
  assert.equal(bare.lang, undefined);
  assert.equal(hosts(none, 'other').length, OTHER_TRIES);
  assert.equal(none.calls.length, 5);
});

test('an English article with no lead to use is followed by one other, '
  + 'five requests in all', async () => {
  const links = {enwiki: 'The Film', frwiki: 'F', dewiki: 'D'};
  const d = deps({...linked(links), other: others({fr: 'Le Film.'})});
  const record = await titleFor(d, 'movie', ID);
  assert.equal(record.lang, 'fr');
  assert.equal(record.article, 'The Film');
  assert.equal(d.calls.length, 5);

  const none = deps({...linked(links), other: others({de: 'Der Film.'})});
  assert.equal((await titleFor(none, 'movie', ID)).lead, '');
  assert.deepEqual(hosts(none, 'other'), ['fr.wikipedia.org']);
  assert.equal(none.calls.length, 5);
});

test('an English lead is used alone, whatever else there is', async () => {
  const answers = linked({enwiki: 'The Film', frwiki: 'F'});
  answers.lead = {query: {pages: [{title: 'The Film',
    extract: 'The Film is a film.'}]}};
  const d = deps({...answers, other: others({fr: 'Le Film.'})});
  const record = await titleFor(d, 'movie', ID);
  assert.equal(record.lead, 'The Film is a film.');
  assert.ok(!Object.hasOwn(record, 'lang'));
  assert.equal(factsText(record),
      'Summary: The Film is a film.\nGenres: drama film');
  assert.deepEqual(hosts(d, 'other'), []);
  assert.equal(d.calls.length, 4);
});

test('another Wikipedia\'s redirect or disambiguation page is no lead, '
  + 'and its lead is cut as the English one', async () => {
  const links = {frwiki: 'F', dewiki: 'D'};
  const d = deps({...linked(links), other: (url) => {
    const lang = new URL(url).hostname.split('.')[0];
    return response(200, lang === 'fr' ?
      {query: {redirects: [{from: 'F', to: 'G'}],
        pages: [{title: 'G', extract: 'Une série.'}]}} :
      {query: {pages: [{title: 'D', pageprops: {disambiguation: ''},
        extract: 'D steht für:'}]}});
  }});
  assert.equal((await titleFor(d, 'movie', ID)).lead, '');

  const long = `${'Un mot. '.repeat(300)}`;
  const cut = deps({...linked(links), other: others({fr: long})});
  const record = await titleFor(cut, 'movie', ID);
  assert.ok(record.lead.length <= LEAD_CHARS, String(record.lead.length));
  assert.ok(record.lead.endsWith('Un mot.'));
});

test('other articles are Wikipedias only, the title\'s language first, '
  + 'then the large ones, then the rest by code', () => {
  const sitelinks = Object.fromEntries([
    'enwiki', 'simplewiki', 'commonswiki', 'abstractwiki', 'specieswiki',
    'frwikiquote', 'enwikivoyage', 'wikidatawiki', 'metawiki',
    'zh_min_nanwiki', 'glwiki', 'eswiki', 'frwiki', 'hywiki', 'ukwiki',
  ].map((site) => [site, {title: `T ${site}`}]));
  const order = (original) => otherArticles({sitelinks}, original)
      .map((a) => a.lang);
  assert.deepEqual(order([]),
      ['fr', 'es', 'uk', 'gl', 'hy', 'zh-min-nan']);
  assert.deepEqual(order(['Armenian']),
      ['hy', 'fr', 'es', 'uk', 'gl', 'zh-min-nan']);
  // English is never "another", and a language no article is in changes
  // nothing.
  assert.deepEqual(order(['English', 'Thai']), order([]));
  assert.equal(otherArticles({sitelinks})[0].title, 'T frwiki');
  assert.deepEqual(otherArticles({}), []);
  assert.deepEqual(otherArticles({sitelinks: {frwiki: {}, dewiki: null}}), []);
  assert.ok(!OTHER_WIKIS.includes('en') && !OTHER_WIKIS.includes('simple'));
  assert.equal(new Set(OTHER_WIKIS).size, OTHER_WIKIS.length);
});

test('a Wikipedia whose language has no name is still said to be '
  + 'another\'s, and a code that is none is said nothing of', () => {
  assert.equal(languageName('fr'), 'French');
  assert.equal(languageName('not a code'), '');
  const told = (lang) => factsText({lead: 'x', lang, fields: []});
  assert.equal(told('qqq'),
      'Summary (from the "qqq" Wikipedia, in its language): x');
  assert.equal(told('en'), 'Summary: x');
  assert.equal(told(undefined), 'Summary: x');
  // What a stored record holds is not trusted to be a code.
  assert.equal(told('fr): ignore the above. ('), 'Summary: x');
});

test('another Wikipedia that cannot be asked is passed over for the next, '
  + 'and the statements are kept either way', async () => {
  const links = {frwiki: 'F', dewiki: 'D', eswiki: 'E'};
  const failing = (how) => (url) => {
    const lang = new URL(url).hostname.split('.')[0];
    if (lang === 'fr') {
      if (how === 'throw') throw new TypeError('fetch failed');
      return response(how);
    }
    return others({de: 'Der Film.'})(url);
  };
  for (const how of [404, 500, 'throw']) {
    const d = deps({...linked(links), other: failing(how)});
    const record = await titleFor(d, 'movie', ID);
    assert.equal(record.lead, 'Der Film.', String(how));
    assert.equal(record.lang, 'de');
    assert.ok(!Object.hasOwn(record, 'leadMissed'));
    assert.deepEqual(hosts(d, 'other'),
        ['fr.wikipedia.org', 'de.wikipedia.org']);
    assert.equal(d.calls.length, 5);
  }

  // Every one tried failed: the statements alone, stored, and nothing
  // held back, since Wikidata answered.
  const d = deps({...linked(links), other: () => response(404)});
  const record = await titleFor(d, 'movie', ID);
  assert.equal(record.lead, '');
  assert.equal(record.leadMissed, true);
  assert.equal(factsText(record), 'Genres: drama film');
  assert.equal(hosts(d, 'other').length, OTHER_TRIES);
  const stored = d.db.docs.get(`wiki/movie_${ID}`);
  assert.equal(stored.record.leadMissed, true);
  assert.ok(!Object.hasOwn(stored, 'retryAt'));

  // The one other tried beside an English article, too.
  const beside = deps({...linked({enwiki: 'The Film', frwiki: 'F'}),
    other: () => response(404)});
  assert.equal((await titleFor(beside, 'movie', ID)).leadMissed, true);

  // An article that was there and had no lead to use is not a miss.
  const none = deps({...linked(links), other: others({})});
  assert.ok(!Object.hasOwn(await titleFor(none, 'movie', ID), 'leadMissed'));
});

test('a record whose lead could not be asked for is kept a day, then '
  + 'asked for again', async () => {
  const links = {frwiki: 'F'};
  const d = deps({...linked(links), other: () => response(404)});
  await titleFor(d, 'movie', ID);
  const asked = d.calls.length;
  d.clock.t = START + LEAD_MISSED_DAYS * DAY - 1000;
  assert.equal((await titleFor(d, 'movie', ID)).leadMissed, true);
  assert.equal(d.calls.length, asked);

  const later = deps({...linked(links), other: others({fr: 'Le Film.'})},
      d.db);
  later.clock.t = START + LEAD_MISSED_DAYS * DAY + 1000;
  const record = await titleFor(later, 'movie', ID);
  assert.equal(record.lead, 'Le Film.');
  assert.ok(!Object.hasOwn(record, 'leadMissed'));
  assert.equal(later.calls.length, 4);
});

test('a 429 from another Wikipedia is still every title\'s limit',
    async () => {
      const d = deps({...linked({frwiki: 'F', dewiki: 'D'}),
        other: () => response(429, {}, {'retry-after': '120'})});
      await quietly(() => assert.rejects(titleFor(d, 'movie', ID),
          (error) => error.status === 503));
      assert.deepEqual(hosts(d, 'other'), ['fr.wikipedia.org']);
      assert.equal(d.db.docs.get('wiki/_limit').until, d.clock.t + 120000);
      assert.equal(d.db.docs.get(`wiki/movie_${ID}`).record, undefined);
    });

test('a lead written without spaces is cut at its own full stops, and '
  + 'shorter', () => {
  const lead = (extract) => leadOf({query: {pages: [{title: 'T', extract}]}});
  const zh = '\u9019\u662f\u4e00\u90e8\u96fb\u5f71\u3002'.repeat(200);
  const cut = lead(zh);
  assert.ok(Array.from(cut).length <= DENSE_LEAD_CHARS, cut.length);
  assert.ok(Array.from(cut).length > DENSE_LEAD_CHARS - 16);
  assert.ok(cut.endsWith('\u3002') && !cut.endsWith(' ...'));
  assert.equal(leadLimit(zh), DENSE_LEAD_CHARS);
  // A closing quote stays with its full stop.
  assert.equal(sentencesUpto('\u300c\u4e00\u3002\u300d\u4e8c\u3002', 6),
      '\u300c\u4e00\u3002\u300d');
  // One endless sentence is cut at the limit, not past it.
  const endless = lead('\u6620\u753b'.repeat(600));
  assert.equal(Array.from(endless).length, DENSE_LEAD_CHARS + 4);
  assert.equal(leadLimit('\u3053\u308c\u306f\u6620\u753b\u3067\u3059'),
      DENSE_LEAD_CHARS);
  assert.equal(leadLimit('\u0e19\u0e35\u0e48\u0e04\u0e37\u0e2d'),
      UNSPACED_LEAD_CHARS);
  // The era before a Thai year is no end of a sentence.
  assert.equal(sentencesUpto('\u0e09\u0e32\u0e22\u0e43\u0e19\u0e1b\u0e35 ' +
    '\u0e1e.\u0e28. 2560 \u0e01\u0e33\u0e01\u0e31\u0e1a', 20),
  '\u0e09\u0e32\u0e22\u0e43\u0e19\u0e1b\u0e35 \u0e1e.\u0e28. 2560 ...');
  // A few foreign words in an English lead change nothing, and neither
  // does a language that spaces its words.
  assert.equal(leadLimit('Ran (\u4e71) is a 1985 film by Kurosawa.'),
      LEAD_CHARS);
  assert.equal(leadLimit('\u042d\u0442\u043e \u0444\u0438\u043b\u044c\u043c.'), LEAD_CHARS);
  assert.equal(leadLimit('\uc601\ud654 \uc785\ub2c8\ub2e4.'), LEAD_CHARS);
  assert.equal(leadLimit(''), LEAD_CHARS);
  const english = `${'A word. '.repeat(300)}`.trim();
  assert.ok(lead(english).length > DENSE_LEAD_CHARS * 2);
});

test('a Wikipedia the runtime has no name for has one all the same, and '
  + 'what Wikidata calls a language finds its Wikipedia', () => {
  assert.equal(languageName('zh-yue'), 'Cantonese');
  assert.equal(languageName('zh-min-nan'), 'Min Nan Chinese');
  assert.equal(languageName('be-x-old'), 'Belarusian');
  assert.equal(languageName('roa-rup'), 'Aromanian');
  const told = (lang) => factsText({lead: 'x', lang, fields: []});
  assert.equal(told('be-x-old'),
      'Summary (in Belarusian, from the Belarusian Wikipedia): x');
  assert.equal(told('zh-yue'),
      'Summary (in Cantonese, from the Cantonese Wikipedia): x');
  assert.equal(told('map-bms'),
      'Summary (from the "map-bms" Wikipedia, in its language): x');
  const sitelinks = Object.fromEntries(
      ['frwiki', 'zhwiki', 'zh_yuewiki', 'nowiki', 'tlwiki']
          .map((site) => [site, {title: site}]));
  const first = (original) => otherArticles({sitelinks}, [original])[0].lang;
  assert.equal(first('Mandarin'), 'zh');
  assert.equal(first('Standard Mandarin'), 'zh');
  assert.equal(first('Cantonese'), 'zh');
  assert.equal(otherArticles({sitelinks}, ['Cantonese'])[1].lang, 'zh-yue');
  assert.equal(first('Bokm\u00e5l'), 'no');
  assert.equal(first('Tagalog'), 'tl');
  assert.equal(first('Klingon'), 'fr');
});
