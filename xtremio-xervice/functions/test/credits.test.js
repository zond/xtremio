// `node --test` from functions/: `credits.js` -- the two routes, and the
// shapes they answer with -- against a Firestore and a TMDB that live in
// this file. Nothing here needs node_modules.
//
// The fixtures are an invented film and an invented person in TMDB's
// shape (see `tmdb.test.js` for why they are invented).

const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const {
  handlers,
  creditsWire,
  personWire,
  sectionOf,
  asSelf,
  excerpt,
  SECTIONS,
  OTHER_CREW,
  IMAGE_BASE,
  CACHE,
  cacheFor,
  clientOf,
  noteForwarded,
  FORWARDED_MOST,
} = require('../credits');
const {recordOf, personOf, LIVING_DAYS, SETTLED_DAYS} = require('../tmdb');

const read = (name) =>
  fs.readFileSync(path.join(__dirname, '..', name), 'utf8');
const fixture = (name) => JSON.parse(
    fs.readFileSync(path.join(__dirname, 'fixtures', name), 'utf8'));
const MOVIE = fixture('tmdb-movie.json');
const PERSON = fixture('tmdb-person.json');

const TOKEN = 'eyJhbGciOiJIUzI1NiJ9.eyJhdWQiOiJ0aGUtdG9rZW4ifQ.c2VjcmV0LXNpZw';
const DAY = 24 * 60 * 60 * 1000;
const START = Date.UTC(2026, 11, 15, 12);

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

/** The fixture person as stored once every title is translated. */
function translatedPerson(person = PERSON, ids = IDS) {
  const record = personOf(person);
  for (const t of record.titles) {
    const k = `${t.media}/${t.tmdbId}`;
    if (Object.hasOwn(ids, k)) t.imdb = ids[k];
  }
  return record;
}

// --- Sections ---------------------------------------------------------------

test('a crew credit goes in one of the sections, by department and job',
    () => {
      const cases = [
        ['Directing', 'Director', 'directing'],
        ['Directing', 'Co-Director', 'directing'],
        ['Directing', 'Series Director', 'directing'],
        ['Directing', 'First Assistant Director', 'other'],
        ['Directing', 'Script Supervisor', 'other'],
        ['Directing', 'Second Unit Director', 'other'],
        ['Writing', 'Screenplay', 'writing'],
        ['Writing', 'Novel', 'writing'],
        ['Writing', 'Characters', 'writing'],
        ['Writing', 'Teleplay', 'writing'],
        ['Writing', 'Head Writer', 'writing'],
        ['Writing', 'Story Editor', 'writing'],
        // Filed under Writing, and not writing the title.
        ['Writing', 'Lyricist', 'other'],
        ['Writing', 'lyricist', 'other'],
        ['Writing', 'Storyboard', 'other'],
        ['Writing', 'Storyboard Artist', 'other'],
        ['Writing', 'Story Artist', 'other'],
        ['Writing', 'Writers\' Assistant', 'other'],
        ['Writing', 'Script Coordinator', 'other'],
        // A job that only starts like one of those is still writing.
        ['Writing', 'Story', 'writing'],
        ['Writing', 'Storyboard Writer', 'writing'],
        ['Sound', 'Songs', 'other'],
        ['Sound', 'Theme Song Performance', 'other'],
        ['Creator', 'Creator', 'creating'],
        ['Production', 'Producer', 'producing'],
        ['Production', 'Executive Producer', 'producing'],
        ['Production', 'Co-Producer', 'producing'],
        ['Production', 'Casting', 'other'],
        ['Camera', 'Director of Photography', 'other'],
        ['Sound', 'Original Music Composer', 'other'],
        ['Crew', 'Stunts', 'other'],
        [null, null, 'other'],
        ['__proto__', 'Director', 'other'],
      ];
      for (const [department, job, section] of cases) {
        assert.equal(sectionOf(department, job), section,
            `${department} / ${job}`);
        assert.ok(Object.hasOwn(SECTIONS, section));
      }
      assert.deepEqual(Object.keys(SECTIONS), ['acting', 'directing',
        'writing', 'creating', 'producing', 'other', 'self']);
    });

test('an appearance as oneself is told from a part', () => {
  const story = {factual: false};
  const factual = {factual: true};
  const cases = [
    [story, 'Self', true],
    [story, 'Himself - Host', true],
    [story, 'Herself', true],
    [story, 'Themselves', true],
    [story, 'Self (archive footage)', true],
    [story, 'Fred Jones / Self', true],
    [story, 'self, uncredited', true],
    [story, '(archive footage)', true],
    [story, 'Self Destruct / Ranger #1', false],
    [story, 'Selfish Man', false],
    [story, 'Dr. Self', false],
    [story, 'Jor-El (archive footage)', false],
    [story, 'Narrator', false],
    [story, null, false],
    [story, '', false],
    [factual, null, true],
    [factual, 'Narrator', true],
    [factual, 'Presenter', true],
    [factual, 'Host (voice)', true],
    [factual, 'Walter White', false],
    [{}, null, false],
  ];
  for (const [title, character, self] of cases) {
    assert.equal(asSelf(title, character), self, JSON.stringify(character));
  }
});

// --- A title's cast and crew -----------------------------------------------

test('a title\'s crew is one entry a person and section, sections in order',
    () => {
      const wire = creditsWire(recordOf('movie', MOVIE));
      assert.deepEqual(wire.cast[0], {id: 12, name: 'First Billed',
        character: 'Marta', photo: '/first.jpg'});
      assert.deepEqual(wire.crew, [
        {id: 22, name: 'Ola Director', section: 'directing',
          job: 'Director', photo: '/ola.jpg'},
        {id: 22, name: 'Ola Director', section: 'writing',
          job: 'Screenplay', photo: '/ola.jpg'},
        {id: 23, name: 'Piotr Writer', section: 'writing',
          job: 'Screenplay, Story', photo: null},
        {id: 21, name: 'Ada Composer', section: 'other',
          job: 'Original Music Composer', photo: null},
        {id: 24, name: 'Second Unit', section: 'other',
          job: 'Second Unit Director', photo: null},
      ]);
      assert.deepEqual(creditsWire(null), {cast: [], crew: []});
    });

test('a series\' people say how many episodes they are in', () => {
  const wire = creditsWire({
    cast: [{id: 41, name: 'Lead', character: 'The Captain', photo: null,
      order: 0, episodes: 8}],
    crew: [
      {id: 31, name: 'Karin', job: 'Executive Producer',
        department: 'Production', photo: null, episodes: 8},
      {id: 31, name: 'Karin', job: 'Creator', department: 'Creator',
        photo: null},
    ],
  });
  assert.equal(wire.cast[0].episodes, 8);
  assert.deepEqual(wire.crew, [
    {id: 31, name: 'Karin', section: 'creating', job: 'Creator', photo: null},
    {id: 31, name: 'Karin', section: 'producing', job: 'Executive Producer',
      photo: null, episodes: 8},
  ]);
});

test('thanks are not crew, a person\'s jobs stop at three, and the long '
    + 'tail of other crew is cut', () => {
  const crew = [
    {id: 1, name: 'Thanked', job: 'Thanks', department: 'Crew', photo: null},
    {id: 2, name: 'Also', job: 'Special Thanks', department: 'Crew',
      photo: null},
    ...['Screenplay', 'Screenplay', 'Story', 'Novel', 'Characters'].map((job) => (
      {id: 3, name: 'Busy', job, department: 'Writing', photo: null})),
    ...Array.from({length: OTHER_CREW + 5}, (_, i) => ({
      id: 100 + i, name: `Grip ${i}`, job: 'Grip', department: 'Camera',
      photo: null})),
    {id: 4, name: 'Late Producer', job: 'Producer', department: 'Production',
      photo: null},
    // Somebody with no id is told apart by name.
    {id: null, name: 'Nameless One', job: 'Editor', department: 'Editing',
      photo: null},
    {id: null, name: 'Nameless Two', job: 'Editor', department: 'Editing',
      photo: null},
  ];
  const wire = creditsWire({cast: [], crew});
  assert.ok(!wire.crew.some((c) => /thank/i.test(c.name + c.job)));
  assert.equal(wire.crew[0].job, 'Screenplay, Story, Novel');
  const other = wire.crew.filter((c) => c.section === 'other');
  assert.deepEqual(creditsWire({cast: [], crew: crew.slice(-2)}).crew
      .map((c) => c.name), ['Nameless One', 'Nameless Two']);
  assert.equal(other.length, OTHER_CREW);
  assert.equal(other[OTHER_CREW - 1].name, `Grip ${OTHER_CREW - 1}`);
  assert.equal(OTHER_CREW, 40);
  // The cut is on `other` alone: the producer listed after it is kept.
  assert.deepEqual(wire.crew.filter((c) => c.section === 'producing')
      .map((c) => c.name), ['Late Producer']);
});

// --- A person ---------------------------------------------------------------

test('a person\'s titles are listed by what they did, their craft first',
    () => {
      const wire = personWire(translatedPerson());
      assert.deepEqual({...wire, sections: undefined}, {
        id: 4401,
        name: 'Ola Director',
        knownFor: 'directing',
        photo: '/ola.jpg',
        born: '1970-02-03',
        died: null,
        birthplace: 'Visby, Sweden',
        biography: PERSON.biography,
        imdb: 'nm9900022',
        sections: undefined,
      });
      assert.deepEqual(wire.sections, [
        {key: 'directing', label: 'Director', titles: [
          {id: 'tt9900001', type: 'movie', name: 'The Salt Road', year: 2019,
            poster: '/salt.jpg', role: 'Director'},
        ]},
        {key: 'acting', label: 'Actor', titles: [
          {id: 'tt7700001', type: 'series', name: 'Night Ferry', year: 2026,
            poster: '/ferry.jpg', role: 'Harbour Master, Radio Voice (voice)',
            episodes: 3},
          {id: 'tt9900001', type: 'movie', name: 'The Salt Road', year: 2019,
            poster: '/salt.jpg', role: 'The Ferryman'},
        ]},
        {key: 'writing', label: 'Writer', titles: [
          {id: 'tt9900001', type: 'movie', name: 'The Salt Road', year: 2019,
            poster: '/salt.jpg', role: 'Screenplay, Story'},
        ]},
        {key: 'creating', label: 'Creator', titles: [
          {id: 'tt7700001', type: 'series', name: 'Night Ferry', year: 2026,
            poster: '/ferry.jpg', role: 'Creator'},
        ]},
        {key: 'producing', label: 'Producer', titles: [
          {id: 'tt7700001', type: 'series', name: 'Night Ferry', year: 2026,
            poster: '/ferry.jpg', role: 'Executive Producer', episodes: 8},
          {id: 'tt9900005', type: 'movie', name: 'Winter Light', year: 2010,
            poster: '/winter.jpg', role: 'Executive Producer'},
        ]},
        {key: 'other', label: 'Other crew', titles: [
          // "Thanks" on Winter Light is not listed; "Casting" is.
          {id: 'tt9900005', type: 'movie', name: 'Winter Light', year: 2010,
            poster: '/winter.jpg', role: 'Casting'},
          {id: 'tt9900006', type: 'movie', name: 'First Short', year: 1999,
            poster: null, role: 'First Assistant Director'},
        ]},
        {key: 'self', label: 'As themselves', titles: [
          {id: 'tt9900002', type: 'movie', name: 'Making the Salt Road',
            year: 2020, poster: '/making.jpg', role: null},
          {id: 'tt7700002', type: 'series', name: 'Late Talk', year: 2015,
            poster: null, role: 'Self - Guest', episodes: 3},
        ]},
      ]);
    });

test('the section a person is known for leads, whichever it is', () => {
  const keys = (known) => personWire(translatedPerson(
      {...PERSON, known_for_department: known})).sections.map((s) => s.key);
  assert.deepEqual(keys('Acting'), ['acting', 'directing', 'writing',
    'creating', 'producing', 'other', 'self']);
  assert.deepEqual(keys('Production'), ['producing', 'acting', 'directing',
    'writing', 'creating', 'other', 'self']);
  assert.deepEqual(keys('Writing')[0], 'writing');
  assert.deepEqual(keys('Creator')[0], 'creating');
  // A camera operator's page opens on their crew work.
  assert.deepEqual(keys('Camera'), ['other', 'acting', 'directing',
    'writing', 'creating', 'producing', 'self']);
  assert.equal(personWire(translatedPerson(
      {...PERSON, known_for_department: 'Camera'})).knownFor, 'other');
  assert.deepEqual(keys(undefined)[0], 'other');
  assert.deepEqual(keys('constructor')[0], 'other');
});

test('a title with no IMDb id, or not yet translated, is not listed, and '
    + 'a section left empty is not sent', () => {
  const record = translatedPerson(PERSON, {'movie/990004': null,
    'movie/990006': 'tt9900006'});
  // Every other title is still untranslated: no `imdb` at all.
  const wire = personWire(record);
  assert.deepEqual(wire.sections, [{key: 'other', label: 'Other crew',
    titles: [{id: 'tt9900006', type: 'movie', name: 'First Short',
      year: 1999, poster: null, role: 'First Assistant Director'}]}]);
});

test('within a section the newest is first and the undated last', () => {
  // Votes order the stored list; they do not order a section.
  const film = (id, date, popularity) => ({
    adult: false, id, title: `Film ${id}`, media_type: 'movie',
    release_date: date, vote_count: 10 - id, popularity, character: 'A'});
  const person = {...PERSON, combined_credits: {crew: [], cast: [
    film(1, '2001-05-05', 1), film(2, '', 9), film(3, '2027-01-01', 1),
    film(4, '2001-05-05', 5), film(5, '1999-12-31', 1)]}};
  const ids = Object.fromEntries(
      [1, 2, 3, 4, 5].map((n) => [`movie/${n}`, `tt${n}`]));
  const wire = personWire(translatedPerson(person, ids));
  assert.deepEqual(wire.sections.map((s) => s.key), ['acting']);
  assert.deepEqual(wire.sections[0].titles.map((t) => [t.id, t.year]), [
    ['tt3', 2027], ['tt4', 2001], ['tt1', 2001], ['tt5', 1999], ['tt2', null]]);
});

test('a tile names a part once, and three at most', () => {
  const row = (character, episodes) => ({adult: false, id: 1, name: 'Sketches',
    media_type: 'tv', first_air_date: '2011-01-01', vote_count: 1,
    character, episode_count: episodes});
  const person = {...PERSON, combined_credits: {crew: [], cast: [
    row('Baker', 2), row('Baker', 1), row('Sailor', 1), row('Judge', 1),
    row('Fourth Part', 1), row('Self - Host', 4)]}};
  const wire = personWire(translatedPerson(person, {'tv/1': 'tt1'}));
  assert.deepEqual(wire.sections, [
    {key: 'acting', label: 'Actor', titles: [{id: 'tt1', type: 'series',
      name: 'Sketches', year: 2011, poster: null,
      role: 'Baker, Sailor, Judge', episodes: 6}]},
    {key: 'self', label: 'As themselves', titles: [{id: 'tt1',
      type: 'series', name: 'Sketches', year: 2011, poster: null,
      role: 'Self - Host', episodes: 4}]},
  ]);
});

test('a biography is not cut at a stop that only ends an abbreviation', () => {
  const tail = ` ${'More words follow here. '.repeat(40)}`;
  const first = 'He was born in a small town and grew up there with his family.';
  // [first], then a clause whose only stop is not a sentence's end, cut
  // just past that stop: the text ends with [first].
  const cutAfter = (clause, rest) => excerpt(
      `${first} ${clause} ${rest}${tail}`, first.length + clause.length + 3);
  // "U.S. President": a stop after a single letter, and after a word with
  // a stop inside it.
  assert.equal(cutAfter('Honoured by U.S.', 'President Ford'), first);
  assert.equal(cutAfter('Met John F.', 'Kennedy once'), first);
  // A title and a company's name.
  assert.equal(cutAfter('Taught by Dr.', 'Brown'), first);
  assert.equal(cutAfter('Signed to Warner Bros.', 'Pictures'), first);
  // A stop before a small letter ends nothing either.
  assert.equal(cutAfter('The band, est.', 'in 1990'), first);
  // The same place with a word that does end a sentence is a cut there.
  assert.equal(cutAfter('He moved west.', 'Then came work'),
      `${first} He moved west.`);
  // A question, an exclamation and a closing quote do end one.
  assert.equal(excerpt(`Who was he? Nobody knew.${tail}`, 16),
      'Who was he?');
  assert.equal(excerpt(`Then it ended! Nobody knew.${tail}`, 20),
      'Then it ended!');
  assert.equal(excerpt(`It was "a triumph." Critics agreed.${tail}`, 24),
      'It was "a triumph."');
  // A real sentence that ends exactly at the limit is kept whole.
  const exact = 'One sentence here. Another one here.';
  assert.equal(excerpt(`${exact} And a third one follows it.`, exact.length),
      exact);
  // With no sentence end in the second half, the cut is at a word.
  const none = `Born in Texas. ${'and then and then '.repeat(20)}`;
  assert.ok(excerpt(none, 200).endsWith(' …'));
});

test('a long biography is cut at a sentence, a short one left alone', () => {
  assert.equal(excerpt('One. Two.', 600), 'One. Two.');
  assert.equal(excerpt('  Spaced\n\nout.  ', 600), 'Spaced out.');
  const long = `${'A sentence here. '.repeat(50)}`;
  const cut = excerpt(long, 600);
  assert.ok(cut.length <= 600);
  assert.ok(cut.endsWith('here.'));
  const unbroken = excerpt(`${'word '.repeat(200)}`, 600);
  assert.ok(unbroken.length <= 602 && unbroken.endsWith(' …'));
  assert.equal(excerpt(null, 600), '');
  const wire = personWire(translatedPerson({...PERSON, biography: long}));
  assert.equal(wire.biography, cut);
  assert.equal(personWire(translatedPerson({...PERSON, biography: ''}))
      .biography, null);
});

// --- The routes -------------------------------------------------------------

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
  return {
    docs,
    collection: (name) => ({doc: (id) => doc(name, id)}),
    getAll: async (...refs) => Promise.all(refs.map((ref) => ref.get())),
    batch: () => {
      const writes = [];
      return {
        set: (ref, data) => writes.push([ref, data]),
        commit: async () => {
          for (const [ref, data] of writes) await ref.set(data);
        },
      };
    },
    runTransaction: async (fn) => fn({
      get: (ref) => ref.get(),
      set: (ref, data) => docs.set(ref.path, structuredClone(data)),
    }),
  };
}

const response = (status, body) =>
  ({status, ok: status >= 200 && status < 300, json: async () => body});

/** A TMDB that knows the fixture film and the fixture person. */
function world(overrides = {}) {
  const w = {db: fakeDb(), t: START, calls: [], down: false, ...overrides};
  w.deps = () => ({
    db: w.db,
    now: () => w.t,
    ...(w.translateSeconds == null ? {} :
      {translateSeconds: w.translateSeconds}),
    ...(w.caps ? {caps: w.caps} : {}),
    ...(w.clientCaps ? {clientCaps: w.clientCaps} : {}),
    fetch: async (url, init) => {
      // Wikidata's query service knows none of these titles.
      if (url.startsWith('https://query.wikidata.org/')) {
        return response(200, {results: {bindings: []}});
      }
      w.calls.push({url, init});
      if (w.down) return response(503, {status_message: TOKEN});
      const at = url.slice('https://api.themoviedb.org/3/'.length);
      if (at.startsWith('find/tt9900001')) {
        return response(200, {movie_results: [{id: 990001}], tv_results: []});
      }
      if (at.startsWith('find/')) {
        return response(200, {movie_results: [], tv_results: []});
      }
      if (at.startsWith('person/4401?')) return response(200, PERSON);
      const m = /^(movie|tv)\/(\d+)\/external_ids/.exec(at);
      if (m && Object.hasOwn(IDS, `${m[1]}/${m[2]}`)) {
        return response(200, {imdb_id: IDS[`${m[1]}/${m[2]}`]});
      }
      if (at.startsWith('movie/990001?')) return response(200, MOVIE);
      return response(404, {});
    },
  });
  const h = handlers({value: () => TOKEN}, w.deps);
  w.ask = async (kind, params) => {
    const out = {status: 200, headers: {}, body: undefined};
    const res = {
      set(k, v) {
        out.headers[k] = v;
        return res;
      },
      status(s) {
        out.status = s;
        return res;
      },
      json(b) {
        out.body = b;
        return res;
      },
    };
    await h[kind]({params, headers: w.headers ?? {}, ip: '10.0.0.1'}, res);
    return out;
  };
  return w;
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

test('GET /credits answers the cast and crew, kept a day at the edge',
    async () => {
      const w = world();
      const out = await w.ask('credits', {type: 'movie', id: 'tt9900001'});
      assert.equal(out.status, 200);
      assert.equal(out.headers['Cache-Control'],
          'public, max-age=86400, s-maxage=86400');
      assert.deepEqual(Object.keys(out.body),
          ['cast', 'crew', 'imageBase', 'fetchedAt']);
      assert.deepEqual(out.body.cast.map((c) => c.name).slice(0, 2),
          ['First Billed', 'Second Billed']);
      assert.equal(out.body.crew[0].section, 'directing');
      assert.equal(out.body.imageBase, 'https://image.tmdb.org/t/p/');
      assert.equal(out.body.imageBase, IMAGE_BASE);
      assert.equal(out.body.fetchedAt, '2026-12-15T12:00:00.000Z');
      assert.equal(w.calls.length, 2);
      await w.ask('credits', {type: 'movie', id: 'tt9900001'});
      assert.equal(w.calls.length, 2, 'the second ask is from the store');
    });

test('GET /credits for a title TMDB does not know is a 404, kept an hour',
    async () => {
      const w = world();
      const out = await w.ask('credits', {type: 'series', id: 'tt0012345'});
      assert.equal(out.status, 404);
      assert.deepEqual(out.body, {error: 'no such title'});
      assert.equal(out.headers['Cache-Control'],
          'public, max-age=3600, s-maxage=3600');
    });

test('GET /credits serves the stored answer for ten minutes when TMDB '
    + 'cannot be asked', async () => {
  const w = world();
  await w.ask('credits', {type: 'movie', id: 'tt9900001'});
  w.t += (SETTLED_DAYS + 1) * DAY;
  w.down = true;
  await quietly(async () => {
    const out = await w.ask('credits', {type: 'movie', id: 'tt9900001'});
    assert.equal(out.status, 200);
    assert.equal(out.headers['Cache-Control'],
        'public, max-age=600, s-maxage=600');
    assert.equal(out.body.fetchedAt, '2026-12-15T12:00:00.000Z');
    assert.equal(out.body.cast[0].name, 'First Billed');
  });
});

test('a refusal is never kept at the edge, and says nothing of the key',
    async () => {
      const w = world({down: true});
      const lines = await quietly(async () => {
        const out = await w.ask('credits', {type: 'movie', id: 'tt9900001'});
        assert.equal(out.status, 502);
        assert.equal(out.headers['Cache-Control'], 'no-store');
        assert.deepEqual(out.body, {error: 'TMDB answered 503'});
        const person = await w.ask('person', {id: '4401'});
        assert.equal(person.status, 502);
        assert.equal(person.headers['Cache-Control'], 'no-store');
        assert.deepEqual(person.body, {error: 'TMDB answered 503'});
      });
      for (const line of lines) assert.ok(!line.includes(TOKEN), line);
      for (const call of w.calls) assert.ok(!call.url.includes(TOKEN));

      for (const [kind, params, error] of [
        ['credits', {type: 'person', id: 'tt1'}, 'a Cinemeta movie or series id'],
        ['credits', {type: 'movie', id: 'tt1/../2'},
          'a Cinemeta movie or series id'],
        ['person', {id: 'nm0000001'}, 'a TMDB person id'],
        ['person', {id: '../credits'}, 'a TMDB person id'],
      ]) {
        const out = await world().ask(kind, params);
        assert.equal(out.status, 400);
        assert.deepEqual(out.body, {error});
        assert.equal(out.headers['Cache-Control'], 'no-store');
      }
    });

test('a store that fails is a 502 that names neither the store nor the id',
    async () => {
      const w = world();
      w.db.collection = () => {
        throw new TypeError(`deadline exceeded for ${TOKEN}`);
      };
      const lines = await quietly(async () => {
        for (const [kind, params] of [
          ['credits', {type: 'movie', id: 'tt9900001'}],
          ['person', {id: '4401'}]]) {
          const out = await w.ask(kind, params);
          assert.equal(out.status, 502);
          assert.deepEqual(out.body, {error: 'could not answer'});
          assert.equal(out.headers['Cache-Control'], 'no-store');
        }
      });
      assert.deepEqual(lines, [
        'credits movie tt9900001: store failed (TypeError)',
        'person 4401: store failed (TypeError)',
      ]);
    });

test('past the hour\'s count a new title or person is a 503', async () => {
  const w = world({caps: {titles: 0, people: 0}});
  const title = await w.ask('credits', {type: 'movie', id: 'tt9900001'});
  assert.equal(title.status, 503);
  assert.deepEqual(title.body, {error: 'no more titles this hour'});
  const person = await w.ask('person', {id: '4401'});
  assert.equal(person.status, 503);
  assert.deepEqual(person.body, {error: 'no more people this hour'});
  assert.equal(person.headers['Cache-Control'], 'no-store');
  assert.equal(w.calls.length, 0);
});

test('GET /person answers the person and their sections', async () => {
  const w = world();
  const out = await w.ask('person', {id: '4401'});
  assert.equal(out.status, 200);
  assert.equal(out.headers['Cache-Control'],
      'public, max-age=86400, s-maxage=86400');
  assert.deepEqual(Object.keys(out.body), ['id', 'name', 'knownFor', 'photo',
    'born', 'died', 'birthplace', 'biography', 'imdb', 'sections', 'partial',
    'imageBase', 'fetchedAt']);
  assert.equal(out.body.partial, false);
  assert.equal(out.body.imageBase, IMAGE_BASE);
  assert.equal(out.body.fetchedAt, '2026-12-15T12:00:00.000Z');
  assert.deepEqual(out.body.sections.map((s) => [s.key, s.titles.length]), [
    ['directing', 1], ['acting', 2], ['writing', 1], ['creating', 1],
    ['producing', 2], ['other', 2], ['self', 2]]);
  assert.equal(w.calls.length, 8);
});

test('a partial answer about a person is never kept at the edge, and the '
    + 'same request finishes it', async () => {
  const w = world({translateSeconds: 0});
  const first = await w.ask('person', {id: '4401'});
  assert.equal(first.status, 200);
  assert.equal(first.body.partial, true);
  assert.equal(first.headers['Cache-Control'], 'no-store');
  assert.deepEqual(first.body.sections, []);
  assert.equal(first.body.name, 'Ola Director');
  w.translateSeconds = 8;
  const second = await w.ask('person', {id: '4401'});
  assert.equal(second.body.partial, false);
  assert.equal(second.headers['Cache-Control'], CACHE.fresh);
  assert.equal(second.body.sections.length, 7);
});

test('GET /person: unknown is a 404 for an hour; a stored one serves ten '
    + 'minutes when TMDB cannot be asked', async () => {
  const w = world();
  const none = await w.ask('person', {id: '5'});
  assert.equal(none.status, 404);
  assert.deepEqual(none.body, {error: 'no such person'});
  assert.equal(none.headers['Cache-Control'],
      'public, max-age=3600, s-maxage=3600');

  await w.ask('person', {id: '4401'});
  w.t += (LIVING_DAYS + 1) * DAY;
  w.down = true;
  await quietly(async () => {
    const out = await w.ask('person', {id: '4401'});
    assert.equal(out.status, 200);
    assert.equal(out.headers['Cache-Control'],
        'public, max-age=600, s-maxage=600');
    assert.equal(out.body.partial, false);
    assert.equal(out.body.sections.length, 7);
  });
});

// --- What a caller can cost, and how long an answer may be kept -------------

test('each caller has a count of its own, smaller than everybody\'s',
    async () => {
      const w = world({clientCaps: {titles: 1, people: 1}});
      w.headers = {'x-forwarded-for': '203.0.113.7, 10.0.0.1'};
      const first = await w.ask('credits', {type: 'movie', id: 'tt9900001'});
      assert.equal(first.status, 200);
      // A second new title from the same address is refused, and not as
      // TMDB failing: nothing is asked and nothing is held back.
      const calls = w.calls.length;
      const second = await w.ask('credits', {type: 'movie', id: 'tt0000002'});
      assert.equal(second.status, 429);
      assert.deepEqual(second.body,
          {error: 'too many new titles from here this hour'});
      assert.equal(second.headers['Cache-Control'], 'no-store');
      assert.equal(w.calls.length, calls);
      assert.equal(w.db.docs.has('tmdb/movie_tt0000002'), false);
      // What is stored is still theirs to read.
      assert.equal((await w.ask('credits',
          {type: 'movie', id: 'tt9900001'})).status, 200);
      // Somebody else is not refused for it.
      w.headers = {'x-forwarded-for': '198.51.100.9'};
      assert.equal((await w.ask('credits',
          {type: 'movie', id: 'tt0000002'})).status, 404);
      // The next hour the first caller may ask again.
      w.headers = {'x-forwarded-for': '203.0.113.7'};
      w.t += 60 * 60 * 1000;
      assert.equal((await w.ask('credits',
          {type: 'movie', id: 'tt0000003'})).status, 404);
    });

test('a caller is counted under a digest of its address, deleted by '
    + 'Firestore two hours on', async () => {
  const w = world();
  w.headers = {'x-forwarded-for': '203.0.113.7, 10.0.0.1'};
  await w.ask('person', {id: '4401'});
  const name = [...w.db.docs.keys()].find((k) => k.startsWith('rate/'));
  const hour = Math.floor(START / 3600000);
  assert.match(name, new RegExp(`^rate/${hour}-tmdb-[0-9a-f]{24}$`));
  const from = (address) => ({headers: {'x-forwarded-for': address}});
  assert.equal(name.split('-tmdb-')[1],
      clientOf(from('203.0.113.7'), TOKEN, START));
  assert.notEqual(clientOf(from('203.0.113.8'), TOKEN, START),
      clientOf(from('203.0.113.7'), TOKEN, START));
  assert.equal(clientOf({ip: '10.0.0.1'}, TOKEN, START),
      clientOf({headers: {}, ip: '10.0.0.1'}, TOKEN, START));
  // Keyed: nobody without the function's secret can try every address
  // and find whose count a document is.
  const plain = require('node:crypto').createHash('sha256')
      .update('203.0.113.7').digest('hex').slice(0, 24);
  assert.notEqual(clientOf(from('203.0.113.7'), TOKEN, START), plain);
  assert.notEqual(clientOf(from('203.0.113.7'), `${TOKEN}x`, START),
      clientOf(from('203.0.113.7'), TOKEN, START));
  // And one caller's names in two hours have nothing in common.
  assert.equal(clientOf(from('203.0.113.7'), TOKEN, START + 3599999),
      clientOf(from('203.0.113.7'), TOKEN, START));
  assert.notEqual(clientOf(from('203.0.113.7'), TOKEN, START + 3600000),
      clientOf(from('203.0.113.7'), TOKEN, START));
  assert.ok(!JSON.stringify([...w.db.docs]).includes(TOKEN));
  for (const [k, v] of w.db.docs) {
    assert.ok(!JSON.stringify([k, v]).includes('203.0.113'), k);
  }
  assert.deepEqual(w.db.docs.get(name),
      {people: 1, pairs: 7, expiresAt: new Date((hour + 2) * 3600000)});
});

test('how many addresses X-Forwarded-For holds is logged once for each '
    + 'number and way in, and nothing else of the header', async () => {
  const seen = new Set();
  const via = (forwarded, host) => noteForwarded({headers: {
    ...(forwarded == null ? {} : {'x-forwarded-for': forwarded}),
    ...(host ? {'x-forwarded-host': host} : {}),
  }}, seen);
  const lines = await quietly(async () => {
    via('203.0.113.7');
    via('198.51.100.9');
    via('192.0.2.66, 203.0.113.7');
    via('203.0.113.7', 'xtremio-xervice.web.app');
    via('203.0.113.7, 10.0.0.1', 'xtremio-xervice.web.app');
    via('203.0.113.7, 10.0.0.1', 'xtremio-xervice.web.app');
    via(undefined);
    via('');
    via(Array(FORWARDED_MOST).fill('192.0.2.1').join(', '));
    via(Array(FORWARDED_MOST + 1).fill('192.0.2.1').join(', '));
    via(Array(FORWARDED_MOST + 30).fill('192.0.2.1').join(', '));
    noteForwarded({}, seen);
  });
  assert.deepEqual(lines, [
    'credits: x-forwarded-for holds 1 entries (direct)',
    'credits: x-forwarded-for holds 2 entries (direct)',
    'credits: x-forwarded-for holds 1 entries (hosting)',
    'credits: x-forwarded-for holds 2 entries (hosting)',
    'credits: x-forwarded-for holds 0 entries (direct)',
    `credits: x-forwarded-for holds ${FORWARDED_MOST} entries (direct)`,
    `credits: x-forwarded-for holds over ${FORWARDED_MOST} entries (direct)`,
  ]);
  assert.ok(!/\d+\.\d+\.\d+|web\.app/.test(lines.join()),
      'no address and no host is logged');
  // A request to either route is noted, once.
  const w = world();
  w.headers = {'x-forwarded-for': '203.0.113.7, 192.0.2.1, 192.0.2.2, '
    + '192.0.2.3, 10.0.0.1', 'x-forwarded-host': 'xtremio-xervice.web.app'};
  const noted = await quietly(async () => {
    await w.ask('credits', {type: 'movie', id: 'tt9900001'});
    await w.ask('person', {id: '4401'});
  });
  assert.deepEqual(noted,
      ['credits: x-forwarded-for holds 5 entries (hosting)']);
});

test('no answer may be kept past six months from when TMDB gave it',
    async () => {
      const until = START + 1000 * 86400 * 30;
      assert.equal(cacheFor('fresh', {until}, START), CACHE.fresh);
      assert.equal(cacheFor('old', {until}, START), CACHE.old);
      // With less left than the usual stay, the stay is what is left.
      assert.equal(cacheFor('fresh', {until: START + 3600 * 1000}, START),
          'public, max-age=3600, s-maxage=3600');
      assert.equal(cacheFor('old', {until: START + 90 * 1000 + 999}, START),
          'public, max-age=90, s-maxage=90');
      assert.equal(cacheFor('fresh', {until: START + 59 * 1000}, START),
          CACHE.never);
      assert.equal(cacheFor('old', {until: START - 1}, START), CACHE.never);

      // Through the route: a stored answer an hour from its end, served
      // because TMDB is down, is kept that hour and no longer.
      const w = world();
      await w.ask('credits', {type: 'movie', id: 'tt9900001'});
      await w.ask('person', {id: '4401'});
      w.down = true;
      w.t = START + 180 * 86400 * 1000 - 300 * 1000;
      const lines = [];
      const warn = console.warn;
      console.warn = (line) => lines.push(line);
      try {
        const title = await w.ask('credits', {type: 'movie', id: 'tt9900001'});
        assert.equal(title.status, 200);
        assert.equal(title.headers['Cache-Control'],
            'public, max-age=300, s-maxage=300');
        const person = await w.ask('person', {id: '4401'});
        assert.equal(person.status, 200);
        assert.equal(person.headers['Cache-Control'],
            'public, max-age=300, s-maxage=300');
      } finally {
        console.warn = warn;
      }
      assert.equal(lines.length, 2);
    });

// --- Where it is mounted, and what may read the key --------------------------

test('the two routes are mounted where the app asks', () => {
  const routes = [];
  require('../credits').mountCredits(
      {get: (route) => routes.push(route)}, {value: () => TOKEN}, () => ({}));
  assert.deepEqual(routes, ['/credits/:type/:id', '/person/:id']);
  const hosting = JSON.parse(read('../firebase.json')).hosting.rewrites;
  for (const source of ['/credits/**', '/person/**']) {
    assert.deepEqual(hosting.find((r) => r.source === source),
        {source, function: 'credits'});
  }
});

test('the TMDB key is bound to the credits function and to no other', () => {
  const index = read('index.js');
  assert.match(index,
      /exports\.credits = onRequest\(\s*\{\s*secrets: \[TMDB_API_KEY\],/);
  // Two instances, each with twenty requests to TMDB open at most: the
  // forty in flight TMDB was measured to take.
  const options = /exports\.credits = onRequest\(\s*(\{[^}]*\})/.exec(index)[1];
  assert.match(options, /maxInstances: 2,/);
  assert.match(options, /concurrency: 40,/);
  // Room for forty first asks at once about prolific people.
  assert.match(options, /memory: '512MiB',/);
  assert.match(options, /timeoutSeconds: 30,/);
  const code = index.replace(/\/\*[\s\S]*?\*\//g, '').replace(/\/\/.*/g, '');
  assert.equal(code.match(/TMDB_API_KEY/g).length, 4,
      'defined (twice on its line), mounted and bound: nowhere else');
  assert.match(index, /mountCredits\(creditsApp, TMDB_API_KEY\)/);
  assert.match(index, /const SIMILAR_SECRETS = \[OPENAI_API_KEY, GEMINI_API_KEY\]/);
});

test('nothing that asks a model loads the TMDB code, by any road', () => {
  // Every file reachable from `similar.js` by `require('./…')`.
  const seen = new Set();
  const walk = (name) => {
    if (seen.has(name)) return;
    seen.add(name);
    const source = read(name);
    for (const m of source.matchAll(/require\(['"]\.\/([\w-]+)['"]\)/g)) {
      walk(`${m[1]}.js`);
    }
  };
  walk('similar.js');
  assert.ok(seen.has('wiki.js'), 'the walk follows requires');
  for (const name of seen) {
    assert.ok(!['tmdb.js', 'credits.js'].includes(name), name);
    assert.doesNotMatch(read(name), /themoviedb|TMDB_API_KEY/, name);
  }
});
