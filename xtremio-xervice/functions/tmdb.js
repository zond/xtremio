/**
 * What TMDB knows about a title, asked once per title for everybody.
 *
 * This file is the one place xervice talks to TMDB. It answers a Cinemeta
 * id (`tt…`, `movie` or `series`) with a [record]: the title's facts and
 * its cast and crew, trimmed to what the functions use, stored in
 * Firestore (`tmdb/{type}_{id}`) and re-fetched when it is old. It
 * answers a TMDB person id with the person and their titles
 * ([personAnswer]), each title carrying the IMDb id the app opens it by.
 * Its reader is `credits.js`, which shapes both for the app.
 *
 * **TMDB's terms decide three things here** (the API Terms of Use, last
 * updated 2023-10-20, read 2026-12-15):
 *
 * - Nothing obtained from TMDB is kept longer than six months
 *   ([MAX_AGE_DAYS]). A record older than that is not served, whatever
 *   else failed.
 * - An application that shows TMDB's data says so, with TMDB's logo and
 *   the notice the terms give. That is the app's to do when it shows
 *   cast and crew.
 * - TMDB content may not be used "in connection with, including for
 *   training, a machine learning (ML) or artificial intelligence (AI)
 *   based Application". So nothing in a record goes into a question to
 *   a model: `similar.js` takes its facts from `wiki.js`, and does not
 *   load this file.
 *
 * **The key** is the owner's, held in Secret Manager (`TMDB_API_KEY`). A
 * v4 read access token goes in the `Authorization` header. A v3 key can
 * only go in the query, which TMDB's documentation gives as its one way
 * in, so with a v3 key the URL is as secret as the key. Either way the
 * URL and a fetch error's text are never logged or put in an error.
 *
 * **What a failure costs.** A title TMDB does not know is an answer
 * (`null`), kept [UNKNOWN_DAYS]. Any other failure holds the title back
 * [RETRY_MINUTES] and serves the stored record meanwhile, if there is one
 * young enough.
 *
 * **What a caller can cost.** TMDB asks no money, so the cost is
 * requests, time and writes. Each UTC day has a count of the titles, the
 * people and the id translations fetched for the first time
 * (`tmdbAsks/{day}`, [CAPS]). Past a cap nothing new is fetched that day
 * and what is stored is still served.
 *
 * **Adult entries are left out**: a title or a person TMDB flags `adult`
 * is answered as one it does not know, and such a title is dropped from a
 * person's list.
 */

const API = 'https://api.themoviedb.org/3';

/** Our type words and TMDB's. */
const TYPES = {movie: 'movie', series: 'tv'};
const ID = /^tt\d{1,12}$/;

const DAY = 24 * 60 * 60 * 1000;

/** TMDB's terms: nothing cached longer than six months. */
const MAX_AGE_DAYS = 180;

/** How long a title released more than a year ago is kept. */
const SETTLED_DAYS = 90;

/**
 * How long a title from the last year, or with no date yet, is kept: its
 * cast, keywords and overview are still being filled in.
 */
const RECENT_DAYS = 7;

/** How long "TMDB does not know this id" is kept. */
const UNKNOWN_DAYS = 3;

/** How long a title waits after a failed fetch before it is tried again. */
const RETRY_MINUTES = 15;

/** How long one request to TMDB may take. */
const SECONDS = 5;

/** The most cast and the most crew kept for a title. */
const PEOPLE = 150;

/** A TMDB person id: plain digits, no leading zero. */
const PERSON_ID = /^[1-9]\d{0,9}$/;

/**
 * How long a person with no date of death is kept: their list of titles
 * still grows.
 */
const LIVING_DAYS = 7;

/** How long a person with a date of death is kept. */
const LATE_DAYS = 60;

/**
 * How long a person's fetched list is worked from while its titles are
 * still being translated ([personAnswer]), before TMDB is asked for the
 * list again.
 */
const PARTIAL_HOURS = 24;

/**
 * How long a title's IMDb id is kept (`tmdbPairs`): TMDB's limit, less a
 * day. The id never changes, and two people in one film share the entry.
 */
const PAIR_DAYS = MAX_AGE_DAYS - 1;

/**
 * How long "this title has no IMDb id" is kept. Short, because a title
 * without one is often not released yet.
 */
const PAIR_NONE_DAYS = 14;

/**
 * The most titles kept for one person: the best known first (by TMDB's
 * vote count), so the cut falls on walk-on parts. Measured 2026-12-15:
 * Samuel L. Jackson has 348 titles, Christopher Lee 392, Eric Roberts 763.
 */
const TITLES = 500;

/**
 * How many id translations are in flight at once. Measured 2026-12-15
 * against TMDB with nothing cached at its edge: 20 in flight translated
 * 392 titles in 12.3 s with no refusal, and 40 in flight drew 19 refusals
 * (429) in 763.
 */
const IN_FLIGHT = 20;

/**
 * How long one request for a person spends translating. What is not
 * translated by then is left for the next request, which starts where
 * this one stopped: about 250 titles fit, so most people are whole on the
 * first ask and the largest on the second or third.
 */
const TRANSLATE_SECONDS = 8;

/**
 * The most first fetches in one UTC day, by kind. A person can cost
 * [TITLES] translations, so those have their own count.
 */
const CAPS = {titles: 5000, people: 2000, pairs: 150000};

/**
 * How many requests may work on one person's translations before the
 * titles still without an id are given up on, until the list is next
 * fetched. Three cover [TITLES] at the measured speed.
 */
const PASSES = 6;

/** Firestore's limit on one batch of writes is 500. */
const BATCH = 400;

class Refusal extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

/**
 * How [key] is sent: a v4 read access token (a JWT) as a bearer header, a
 * v3 key as the `api_key` query parameter.
 */
function credentials(key) {
  const value = String(key ?? '').trim();
  if (!value) throw new Refusal(500, 'TMDB key missing');
  if (/^[\w-]+\.[\w-]+\.[\w-]+$/.test(value)) {
    return {headers: {Authorization: `Bearer ${value}`}, query: ''};
  }
  return {headers: {}, query: `api_key=${encodeURIComponent(value)}`};
}

/** One GET of [path] with [params]; the JSON, or `null` for a 404. */
async function get(fetchImpl, key, path, params = {}) {
  const {headers, query} = credentials(key);
  const search = new URLSearchParams(params).toString();
  const url = `${API}/${path}?${[search, query].filter(Boolean).join('&')}`;
  let response;
  try {
    response = await fetchImpl(url, {
      headers: {Accept: 'application/json', ...headers},
      signal: AbortSignal.timeout(SECONDS * 1000),
    });
  } catch (error) {
    // The error's name only: its message or cause can carry the URL.
    throw new Refusal(502, `TMDB unreachable (${error?.name ?? 'error'})`);
  }
  if (response.status === 404) return null;
  if (!response.ok) {
    // The status and nothing else: a body can quote the request back.
    const refusal = new Refusal(502, `TMDB answered ${response.status}`);
    refusal.status429 = response.status === 429;
    throw refusal;
  }
  try {
    return await response.json();
  } catch (_) {
    throw new Refusal(502, 'TMDB answer not understood');
  }
}

/** TMDB's id for the IMDb id [id] of [type], or `null` when it has none. */
async function tmdbIdOf(fetchImpl, key, type, id) {
  const found = await get(fetchImpl, key, `find/${id}`,
      {external_source: 'imdb_id'});
  const results = found?.[type === 'movie' ? 'movie_results' : 'tv_results'];
  const first = Array.isArray(results) ? results[0] : null;
  return Number.isInteger(first?.id) ? first.id : null;
}

/**
 * TMDB's whole answer about [tmdbId]: the details with credits, keywords
 * and external ids appended. A series asks for `aggregate_credits`, the
 * roll-up over every episode, so it lists the regulars and not one
 * episode's guests.
 */
async function fetchTitle(fetchImpl, key, type, tmdbId) {
  const append = type === 'movie' ?
    'credits,keywords,external_ids' :
    'aggregate_credits,keywords,external_ids';
  return get(fetchImpl, key, `${TYPES[type]}/${tmdbId}`,
      {append_to_response: append});
}

const text = (value) => (typeof value === 'string' ? value.trim() : '');
const list = (value) => (Array.isArray(value) ? value : []);
const unique = (values) => [...new Set(values.filter(Boolean))];

/** A person as both the facts and the credits want them. */
function person(p, extra) {
  return {
    id: Number.isInteger(p?.id) ? p.id : null,
    name: text(p?.name),
    photo: text(p?.profile_path) || null,
    ...extra,
  };
}

/** A film's cast and crew, from TMDB's `credits`. */
function movieCredits(credits) {
  const cast = list(credits?.cast)
      .map((c, i) => person(c, {
        character: text(c.character) || null,
        order: Number.isInteger(c.order) ? c.order : 99 + i,
      }));
  const crew = list(credits?.crew).map((c) => person(c, {
    job: text(c.job) || null,
    department: text(c.department) || null,
  }));
  return {cast, crew};
}

/**
 * A series' cast and crew, from TMDB's `aggregate_credits`: each person
 * once, with the role or job they have in the most episodes, and how many
 * episodes they are in.
 */
function seriesCredits(credits) {
  const most = (rows) => [...list(rows)]
      .sort((a, b) => (b.episode_count ?? 0) - (a.episode_count ?? 0))[0];
  const cast = list(credits?.cast).map((c, i) => person(c, {
    character: text(most(c.roles)?.character) || null,
    order: Number.isInteger(c.order) ? c.order : 99 + i,
    episodes: Number.isInteger(c.total_episode_count) ?
      c.total_episode_count : null,
  }));
  const crew = list(credits?.crew).map((c) => person(c, {
    job: text(most(c.jobs)?.job) || null,
    department: text(c.department) || null,
    episodes: Number.isInteger(c.total_episode_count) ?
      c.total_episode_count : null,
  }));
  return {cast, crew};
}

/**
 * The jobs a viewer looks for, in the order they are kept: a large film
 * has a thousand crew and [PEOPLE] are kept, so the cut must not fall on
 * the director of photography in favour of a driver.
 */
const JOBS = [
  'Director', 'Co-Director', 'Series Director',
  'Creator', 'Screenplay', 'Writer', 'Story', 'Teleplay', 'Novel', 'Book',
  'Characters', 'Comic Book', 'Author', 'Original Story',
  'Producer', 'Executive Producer',
  'Director of Photography', 'Original Music Composer', 'Editor',
  'Production Design', 'Costume Design', 'Casting',
];

/** Then the other directing and writing credits, then everybody else. */
const DEPARTMENTS = ['Directing', 'Writing'];

function byJob(a, b) {
  const rank = (c) => {
    const job = JOBS.indexOf(c.job);
    if (job >= 0) return job;
    const at = DEPARTMENTS.indexOf(c.department);
    return JOBS.length + (at < 0 ? DEPARTMENTS.length : at);
  };
  return rank(a) - rank(b) || (b.episodes ?? 0) - (a.episodes ?? 0);
}

/**
 * The record kept for a title, from TMDB's answer [d]: only what
 * [creditsOf] reads, and the title's own facts. Pure.
 */
function recordOf(type, d) {
  const series = type === 'series';
  const {cast, crew} = series ?
    seriesCredits(d.aggregate_credits) :
    movieCredits(d.credits);
  const named = (people) => people.filter((p) => p.name);
  const spoken = Object.fromEntries(list(d.spoken_languages)
      .map((s) => [s.iso_639_1, text(s.english_name)]));
  // A film's keywords are under `keywords`, a series' under `results`.
  const keywords = list(series ? d.keywords?.results : d.keywords?.keywords)
      .map((k) => text(k?.name));
  const runtime = series ? list(d.episode_run_time)[0] : d.runtime;
  return {
    tmdbId: d.id,
    kind: series ? 'series' : 'film',
    title: text(series ? d.name : d.title),
    overview: text(d.overview),
    date: text(series ? d.first_air_date : d.release_date),
    genres: unique(list(d.genres).map((g) => text(g?.name))),
    runtime: Number.isInteger(runtime) && runtime > 0 ? runtime : null,
    language: spoken[d.original_language] || text(d.original_language),
    countries: unique(list(d.production_countries).map((c) => text(c?.name))),
    creators: unique(list(d.created_by).map((c) => text(c?.name))),
    keywords: unique(keywords),
    cast: named(cast).sort((a, b) => a.order - b.order).slice(0, PEOPLE),
    // A stable sort, so among equals TMDB's own order stands.
    crew: named(crew).sort(byJob).slice(0, PEOPLE),
  };
}

/**
 * The title's cast and crew for the app: TMDB's person id, the name, the
 * character or the job, and the photo's path under TMDB's image base. A
 * series' people also say how many episodes they are in. Pure.
 */
function creditsOf(record) {
  const shaped = (p, role) => ({
    id: p.id,
    name: p.name,
    ...role,
    photo: p.photo,
    ...(p.episodes == null ? {} : {episodes: p.episodes}),
  });
  return {
    cast: list(record?.cast).map((p) => shaped(p, {character: p.character})),
    crew: list(record?.crew)
        .map((p) => shaped(p, {job: p.job, department: p.department})),
  };
}

/** How long a record fetched for a title dated [date] is kept, in ms. */
function lifetime(record, now) {
  if (!record) return UNKNOWN_DAYS * DAY;
  const released = Date.parse(record.date);
  const settled = Number.isFinite(released) && now - released > 365 * DAY;
  return (settled ? SETTLED_DAYS : RECENT_DAYS) * DAY;
}

/** The UTC day of [now], as the counters are named. */
const dayOf = (now) => new Date(now).toISOString().slice(0, 10);

/**
 * Takes up to [n] of the day's [kind] ([CAPS]) and answers how many it
 * got: fewer than asked when the day's count is nearly spent, none when
 * it is spent.
 */
async function spend(deps, kind, n = 1) {
  const {db, now} = deps;
  const cap = deps.caps?.[kind] ?? CAPS[kind];
  const ref = db.collection('tmdbAsks').doc(dayOf(now()));
  return db.runTransaction(async (tx) => {
    const doc = await tx.get(ref);
    const data = doc.exists ? doc.data() : {};
    const used = Number.isInteger(data[kind]) ? data[kind] : 0;
    const got = Math.max(0, Math.min(n, cap - used));
    if (got > 0) tx.set(ref, {...data, [kind]: used + got});
    return got;
  });
}

/**
 * The record for [type]/[id] and whether it is current:
 * `{record, fresh, fetchedAt}`, from the store while it is fresh and from
 * TMDB when it is not. `record` is `null` when TMDB does not know the
 * title, or flags it adult. `fresh` is false when TMDB could not be asked
 * and an older stored record is served in its place. Throws a [Refusal]
 * when TMDB could not be asked and nothing young enough is stored.
 *
 * [deps] is `{db, fetch, now}`: Firestore, `fetch` and `Date.now`, each a
 * parameter so a test can stand in for it.
 */
async function titleAnswer(deps, key, type, id) {
  if (!Object.hasOwn(TYPES, type) || !ID.test(id)) {
    throw new Refusal(400, 'a Cinemeta movie or series id');
  }
  const {db, now} = deps;
  const ref = db.collection('tmdb').doc(`${type}_${id}`);
  const doc = await ref.get();
  const data = doc.exists ? doc.data() : null;
  const at = now();
  const stored = data && typeof data.fetchedAt === 'number' &&
      at - data.fetchedAt < MAX_AGE_DAYS * DAY ? data : null;
  const served = (fresh) => ({
    record: stored.record ?? null,
    fresh,
    fetchedAt: stored.fetchedAt,
  });
  if (stored && at < stored.fetchedAt + lifetime(stored.record, at)) {
    return served(true);
  }
  if ((data?.retryAt ?? 0) > at) {
    if (stored) return served(false);
    throw new Refusal(502, 'TMDB held back');
  }
  if (await spend(deps, 'titles') < 1) {
    if (stored) return served(false);
    throw new Refusal(503, 'no more titles today');
  }
  try {
    const tmdbId = stored?.record?.tmdbId ??
      await tmdbIdOf(deps.fetch, key, type, id);
    const answer = tmdbId == null ? null :
      await fetchTitle(deps.fetch, key, type, tmdbId);
    const record = answer && answer.adult !== true ?
      recordOf(type, answer) : null;
    await ref.set({record, fetchedAt: at});
    return {record, fresh: true, fetchedAt: at};
  } catch (error) {
    await ref.set({
      ...(stored ? {record: stored.record, fetchedAt: stored.fetchedAt} : {}),
      retryAt: at + RETRY_MINUTES * 60 * 1000,
    }).catch(() => {});
    console.warn(`tmdb ${type} ${id}: ${error.message}`);
    if (stored) return served(false);
    throw error instanceof Refusal ? error :
      new Refusal(502, `TMDB failed (${error?.name ?? 'error'})`);
  }
}

/** The record alone: see [titleAnswer]. */
async function titleFor(deps, key, type, id) {
  return (await titleAnswer(deps, key, type, id)).record;
}

// --- A person and their titles ---------------------------------------------

/**
 * TMDB's genre ids for what people appear in as themselves: documentary
 * (99), news (10763), reality (10764) and talk (10767).
 */
const FACTUAL_GENRES = [99, 10763, 10764, 10767];

const day = (value) => (/^\d{4}-\d{2}-\d{2}$/.test(text(value)) ?
  text(value) : null);

/**
 * The record kept for a person, from TMDB's answer [d] with
 * `combined_credits` and `external_ids` appended. Pure.
 *
 * `titles` has each title once, whatever the person did in it: `cast` is
 * their parts there and `crew` their jobs, as TMDB words them, and
 * `factual` says the title is a documentary, news, reality or talk. Adult
 * titles are left out. The best known [TITLES] are kept, by TMDB's vote
 * count and then its popularity. No title has its IMDb id yet: that is
 * [personAnswer]'s to add.
 */
function personOf(d) {
  const titles = new Map();
  const at = (c) => {
    const media = c?.media_type === 'tv' ? 'tv' :
      c?.media_type === 'movie' ? 'movie' : null;
    if (!media || !Number.isInteger(c.id) || c.adult === true) return null;
    const k = `${media}_${c.id}`;
    if (!titles.has(k)) {
      const series = media === 'tv';
      titles.set(k, {
        media,
        tmdbId: c.id,
        name: text(series ? c.name : c.title),
        date: day(series ? c.first_air_date : c.release_date),
        poster: text(c.poster_path) || null,
        votes: Number.isFinite(c.vote_count) ? c.vote_count : 0,
        popularity: Number.isFinite(c.popularity) ? c.popularity : 0,
        factual: list(c.genre_ids).some((g) => FACTUAL_GENRES.includes(g)),
        cast: [],
        crew: [],
      });
    }
    return titles.get(k);
  };
  const episodes = (c) => (Number.isInteger(c.episode_count) ?
    {episodes: c.episode_count} : {});
  for (const c of list(d.combined_credits?.cast)) {
    at(c)?.cast.push({character: text(c.character) || null, ...episodes(c)});
  }
  for (const c of list(d.combined_credits?.crew)) {
    at(c)?.crew.push({
      department: text(c.department) || null,
      job: text(c.job) || null,
      ...episodes(c),
    });
  }
  const imdb = text(d.external_ids?.imdb_id ?? d.imdb_id);
  return {
    id: d.id,
    name: text(d.name),
    known: text(d.known_for_department) || null,
    photo: text(d.profile_path) || null,
    born: day(d.birthday),
    died: day(d.deathday),
    birthplace: text(d.place_of_birth) || null,
    biography: text(d.biography),
    imdb: /^nm\d{1,12}$/.test(imdb) ? imdb : null,
    titles: [...titles.values()]
        .filter((t) => t.name)
        .sort((a, b) => b.votes - a.votes || b.popularity - a.popularity)
        .slice(0, TITLES),
  };
}

/** How long a whole person record fetched at any time is kept, in ms. */
function personLifetime(record) {
  if (!record) return UNKNOWN_DAYS * DAY;
  return (record.died ? LATE_DAYS : LIVING_DAYS) * DAY;
}

/**
 * Whether [record] is done with: every title translated, or [PASSES]
 * spent trying. A title TMDB keeps failing on must not leave its person
 * unfinished for good, asked about again on every open.
 */
const whole = (record) => !record || (record.passes ?? 0) >= PASSES ||
  record.titles.every((t) => t.imdb !== undefined);

/** [items] in runs of [size]. */
function chunks(items, size) {
  const out = [];
  for (let i = 0; i < items.length; i += size) {
    out.push(items.slice(i, i + size));
  }
  return out;
}

/**
 * Gives each title of [record] that has none its IMDb id (`imdb`: the id,
 * or `null` when the title has none), working until [deadline].
 *
 * A title's id is read from `tmdbPairs` when another person's list
 * already paid for it, and asked of TMDB otherwise, [IN_FLIGHT] at a
 * time. A title whose request failed, or that there was no time or no
 * allowance for, is left without `imdb`. One refusal for asking too fast
 * (429) stops the asking: the rest waits for the next request.
 */
async function translate(deps, key, record, deadline) {
  const {db, now} = deps;
  const pairs = db.collection('tmdbPairs');
  const refOf = (t) => pairs.doc(`${t.media}_${t.tmdbId}`);
  const todo = record.titles.filter((t) => t.imdb === undefined);
  if (!todo.length) return;
  const at = now();
  const unknown = [];
  const docs = await db.getAll(...todo.map(refOf));
  todo.forEach((t, i) => {
    const data = docs[i]?.exists ? docs[i].data() : null;
    const age = at - (typeof data?.at === 'number' ? data.at : -Infinity);
    const imdb = typeof data?.imdb === 'string' && ID.test(data.imdb) ?
      data.imdb : null;
    if (data && age < (imdb ? PAIR_DAYS : PAIR_NONE_DAYS) * DAY) {
      t.imdb = imdb;
    } else {
      unknown.push(t);
    }
  });
  if (!unknown.length) return;
  const allowed = unknown.slice(0, await spend(deps, 'pairs', unknown.length));
  const found = [];
  let next = 0;
  let stopped = false;
  const worker = async () => {
    while (!stopped && next < allowed.length && now() < deadline) {
      const t = allowed[next++];
      try {
        const ids = await get(deps.fetch, key,
            `${t.media}/${t.tmdbId}/external_ids`);
        const imdb = text(ids?.imdb_id);
        t.imdb = ID.test(imdb) ? imdb : null;
        found.push(t);
      } catch (error) {
        if (error.status429) stopped = true;
      }
    }
  };
  await Promise.all(Array.from({length: IN_FLIGHT}, worker));
  for (const run of chunks(found, BATCH)) {
    const batch = db.batch();
    for (const t of run) batch.set(refOf(t), {imdb: t.imdb, at});
    await batch.commit().catch(() => {});
  }
}

/**
 * The person [id] and whether the answer is current and whole:
 * `{record, fresh, partial, fetchedAt}`. `record` is `null` when TMDB
 * does not know the person, or flags them adult.
 *
 * A first ask fetches the person with every credit in one request, then
 * translates each title's TMDB id to its IMDb id, one request a title
 * (TMDB has no way to ask for several). `partial` says titles are still
 * untranslated when [TRANSLATE_SECONDS] ran out: the record carries those
 * it has, and the next ask goes on from there without fetching the list
 * again. `fresh` is false when TMDB could not be asked and an older
 * stored record is served.
 *
 * [deps] is `{db, fetch, now}`, as [titleAnswer]'s.
 */
async function personAnswer(deps, key, id) {
  if (!PERSON_ID.test(String(id))) {
    throw new Refusal(400, 'a TMDB person id');
  }
  const {db, now} = deps;
  const ref = db.collection('tmdbPeople').doc(String(id));
  const doc = await ref.get();
  const data = doc.exists ? doc.data() : null;
  const at = now();
  const stored = data && typeof data.fetchedAt === 'number' &&
      at - data.fetchedAt < MAX_AGE_DAYS * DAY ? data : null;
  const served = (fresh) => ({
    record: stored.record ?? null,
    fresh,
    partial: !whole(stored.record),
    fetchedAt: stored.fetchedAt,
  });
  const current = stored && (whole(stored.record) ?
    at < stored.fetchedAt + personLifetime(stored.record) :
    at < stored.fetchedAt + PARTIAL_HOURS * 60 * 60 * 1000);
  if (current && whole(stored.record)) return served(true);
  if ((data?.retryAt ?? 0) > at) {
    if (stored) return served(false);
    throw new Refusal(502, 'TMDB held back');
  }
  const deadline = at + (deps.translateSeconds ?? TRANSLATE_SECONDS) * 1000;
  try {
    let record;
    let fetchedAt;
    if (current) {
      // A list fetched lately with titles still to translate: go on.
      [record, fetchedAt] = [stored.record, stored.fetchedAt];
    } else {
      if (await spend(deps, 'people') < 1) {
        if (stored) return served(false);
        throw new Refusal(503, 'no more people today');
      }
      const answer = await get(deps.fetch, key, `person/${id}`,
          {append_to_response: 'combined_credits,external_ids'});
      record = answer && answer.adult !== true && text(answer.name) ?
        personOf(answer) : null;
      fetchedAt = at;
    }
    if (record) {
      await translate(deps, key, record, deadline);
      record.passes = (record.passes ?? 0) + 1;
    }
    await ref.set({record, fetchedAt});
    return {record, fresh: true, partial: !whole(record), fetchedAt};
  } catch (error) {
    await ref.set({
      ...(stored ? {record: stored.record, fetchedAt: stored.fetchedAt} : {}),
      retryAt: at + RETRY_MINUTES * 60 * 1000,
    }).catch(() => {});
    console.warn(`tmdb person ${id}: ${error.message}`);
    if (stored) return served(false);
    throw error instanceof Refusal ? error :
      new Refusal(502, `TMDB failed (${error?.name ?? 'error'})`);
  }
}

module.exports = {
  titleFor,
  titleAnswer,
  personAnswer,
  personOf,
  tmdbIdOf,
  fetchTitle,
  recordOf,
  creditsOf,
  credentials,
  Refusal,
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
};
