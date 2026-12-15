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
 * requests, time and writes. Each UTC hour has a count of the titles, the
 * people and the id translations fetched for the first time
 * (`tmdbAsks/{hour}`, [CAPS]), and each caller has a smaller count of its
 * own (`rate/{hour}-tmdb-{caller}`, [CLIENT_CAPS]). Past a count nothing
 * new is fetched that hour and what is stored is still served. The counts
 * are by the hour so that one caller who spends them does not close the
 * routes for the day. One instance has at most [IN_FLIGHT] requests open
 * to TMDB, whoever asked ([GATE]).
 *
 * **Adult entries are left out**: a title or a person TMDB flags `adult`
 * is answered as one it does not know, such a title is dropped from a
 * person's list, and such a person from a title's cast and crew.
 *
 * **What is stored is deleted.** Every document written here carries
 * `expiresAt`, [DELETE_MARGIN_DAYS] short of six months after its oldest
 * part was fetched at the latest, and Firestore's TTL policy on that
 * field removes it (set 2026-12-15; the README has the commands). One
 * found too old when read is deleted then.
 */

const wikipairs = require('./wikipairs');

const API = 'https://api.themoviedb.org/3';

/** Our type words and TMDB's. */
const TYPES = {movie: 'movie', series: 'tv'};
const ID = /^tt\d{1,12}$/;

/**
 * An id as a request may name one. IMDb pads its ids to seven digits, so
 * a shorter one is nobody's, and is refused before anything is counted,
 * fetched or stored.
 */
const REQUEST_ID = /^tt\d{7,10}$/;

const HOUR = 60 * 60 * 1000;
const DAY = 24 * HOUR;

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

/**
 * How long the document saying so stays stored: past [UNKNOWN_DAYS] it is
 * what is served if TMDB cannot be asked.
 */
const UNKNOWN_KEPT_DAYS = 30;

/**
 * How long TMDB's own id for a title is used again before it is looked up
 * afresh. A record is aged from when its id was found ([titleUntil]), and
 * past eighty days an id would end a settled title's record early.
 */
const REFIND_DAYS = 80;

/**
 * How long before TMDB's six months end a stored document is deleted.
 * Firestore's TTL policy removes a document "typically within 24 hours"
 * after its `expiresAt` (its documentation, read 2026-12-15), not at it.
 * Three days is that day with two to spare, so a document is gone from
 * the store inside the six months and not only unserved.
 */
const DELETE_MARGIN_DAYS = 3;

/** When Firestore is to delete what may be kept until [until]. */
const deleteAt = (until) => new Date(until - DELETE_MARGIN_DAYS * DAY);

/** How long a title waits after a failed fetch before it is tried again. */
const RETRY_MINUTES = 15;

/** How long one request to TMDB may take. */
const SECONDS = 5;

/** The most cast and the most crew kept for a title. */
const PEOPLE = 150;

/**
 * A TMDB person id: plain digits, no leading zero, at most eight. TMDB's
 * ids are counted up from one and stood near six million in 2026.
 */
const PERSON_ID = /^[1-9]\d{0,7}$/;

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
 * How long a title's IMDb id is kept (`tmdbPairs`): TMDB's limit, less
 * [DELETE_MARGIN_DAYS]. The id never changes, and two people in one film
 * share the entry.
 */
const PAIR_DAYS = MAX_AGE_DAYS - DELETE_MARGIN_DAYS;

/**
 * How long before its end a stored id stops being put into a person's
 * list. The list is aged by its oldest part ([untilOf]), so an id with a
 * day left would end the list in a day. Eight days is a living person's
 * week and a day: a list holding such an id lives out its week before it
 * is deleted.
 */
const PAIR_MARGIN_DAYS = 8;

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
 * How long Wikidata is waited for before TMDB is asked as well
 * ([translate]). Measured 2026-12-15: its one query took 0.5 to 0.9 s for
 * 136 to 500 titles, and 3.7 s once.
 */
const HEAD_START_MS = 1000;

/**
 * How long one request for a person spends translating. What is not
 * translated by then is left for the next request, which starts where
 * this one stopped: about 250 titles fit, so most people are whole on the
 * first ask and the largest on the second or third.
 */
const TRANSLATE_SECONDS = 8;

/**
 * The most first fetches in one UTC hour, by kind. A person can cost
 * [TITLES] translations, so those have their own count. By the hour and
 * not the day, so that spending a count closes the routes to new titles
 * for the rest of an hour at most.
 *
 * **Above an honest busy hour.** A hundred viewers who each open ten
 * titles and three people nobody has opened before make 1,000 titles,
 * 300 people and, at some hundred translations a person after Wikidata,
 * 30,000 translations. The counts are that with room to spare.
 *
 * **Still a bound.** A title is two requests to TMDB and a translation
 * one, so a spent hour is about 45,000 requests: 12 a second on average,
 * where one instance was measured at 32 a second with no refusal
 * ([IN_FLIGHT]) and TMDB's own limit is some 50 a second for an address.
 * In Firestore it is at most 42,600 documents written, which at $0.09
 * to $0.18 for 100,000 writes is under eight cents an hour, and under
 * two dollars a day for somebody who spends every hour's count.
 */
const CAPS = {titles: 2000, people: 600, pairs: 40000};

/**
 * The most first fetches one caller may cause in an hour, by kind: room
 * for an evening of opening titles and people, and a small part of
 * [CAPS], so that it takes many callers to spend those.
 */
const CLIENT_CAPS = {titles: 120, people: 50, pairs: 4000};

/**
 * How many whole passes over a person's untranslated titles are made
 * before the titles still without an id are given up on, until the list
 * is next fetched. A pass counts only when every title left was asked
 * about, no more than [GIVE_UP] failed, and TMDB answered some other
 * request of the same kind meanwhile ([personAnswer]).
 */
const PASSES = 6;

/**
 * The request that says whether TMDB is answering at all, when every
 * translation of a pass failed: the same kind of request, for the film
 * TMDB's own documentation uses as its example (Fight Club, 550). If it
 * fails too, TMDB is failing and not the person's titles.
 */
const CANARY = 'movie/550/external_ids';

/**
 * How long after a counted pass the next one waits. With [PASSES] this is
 * the hour TMDB must keep failing on a title before it is given up.
 */
const PASS_MINUTES = 10;

/**
 * The most titles that may fail in a pass that counts. More than this is
 * TMDB failing, not the titles, and gives nothing up.
 */
const GIVE_UP = 10;

/**
 * How long a person's translating rests after a pass that could not ask:
 * TMDB refused for asking too fast, was failing, or the hour's count was
 * spent.
 */
const WAIT_SECONDS = 60;

/**
 * The most bytes of a stored document, as JSON. Firestore refuses a
 * megabyte; a person's list is cut from its least known end to fit this.
 */
const DOC_BYTES = 700 * 1000;

/** The most parts and the most jobs kept for one title of a person. */
const PARTS = 6;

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

/**
 * A door [size] may be through at once; the rest wait their turn, first
 * come first through.
 */
function gate(size) {
  let open = 0;
  const waiting = [];
  return {
    async take() {
      if (open < size) {
        open++;
        return;
      }
      await new Promise((resolve) => waiting.push(resolve));
    },
    give() {
      const next = waiting.shift();
      if (next) next();
      else open--;
    },
  };
}

/**
 * Every request this instance makes to TMDB goes through this, so
 * requests answered at once cannot together open more than [IN_FLIGHT].
 */
const GATE = gate(IN_FLIGHT);

/** [deps] from what a caller passed: the deps, or `fetch` alone. */
const depsOf = (deps) => (typeof deps === 'function' ? {fetch: deps} : deps);

/**
 * One GET of [path] with [params]; the JSON, or `null` for a 404.
 *
 * With [until], a request whose turn at the [GATE] comes at or after that
 * time is not made: it throws a refusal marked `late`.
 */
async function get(deps, key, path, params = {}, until = Infinity) {
  const {fetch: fetchImpl, now = Date.now, gate: door = GATE} = depsOf(deps);
  const {headers, query} = credentials(key);
  const search = new URLSearchParams(params).toString();
  const url = `${API}/${path}?${[search, query].filter(Boolean).join('&')}`;
  let response;
  await door.take();
  try {
    if (now() >= until) {
      const late = new Refusal(503, 'no time left');
      late.late = true;
      throw late;
    }
    response = await fetchImpl(url, {
      headers: {Accept: 'application/json', ...headers},
      signal: AbortSignal.timeout(SECONDS * 1000),
    });
  } catch (error) {
    if (error instanceof Refusal) throw error;
    // The error's name only: its message or cause can carry the URL.
    throw new Refusal(502, `TMDB unreachable (${error?.name ?? 'error'})`);
  } finally {
    door.give();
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
async function tmdbIdOf(deps, key, type, id) {
  const found = await get(deps, key, `find/${id}`,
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
async function fetchTitle(deps, key, type, tmdbId) {
  const append = type === 'movie' ?
    'credits,keywords,external_ids' :
    'aggregate_credits,keywords,external_ids';
  return get(deps, key, `${TYPES[type]}/${tmdbId}`,
      {append_to_response: append});
}

/**
 * [value] as text, trimmed, and no longer than [limit] characters. TMDB's
 * text is anybody's who edits TMDB, so none of it is kept or sent
 * unbounded.
 */
const text = (value, limit = 200) =>
  (typeof value === 'string' ? value.trim().slice(0, limit).trim() : '');
const list = (value) => (Array.isArray(value) ? value : []);
const unique = (values) => [...new Set(values.filter(Boolean))];

/** What each kind of text may run to, in characters. */
const NAME = 120;
const ROLE = 160;
const JOB = 80;
const WORD = 60;

/** A picture's path under TMDB's image base, or `null` for anything else. */
const picture = (value) => (typeof value === 'string' &&
    /^\/[\w.-]{1,80}$/.test(value) ? value : null);

/** A person as both the facts and the credits want them. */
function person(p, extra) {
  return {
    id: Number.isInteger(p?.id) ? p.id : null,
    name: text(p?.name, NAME),
    photo: picture(p?.profile_path),
    ...extra,
  };
}

/** Those of [people] TMDB does not flag adult. */
const shown = (people) => list(people).filter((p) => p?.adult !== true);

/** A film's cast and crew, from TMDB's `credits`. */
function movieCredits(credits) {
  const cast = shown(credits?.cast)
      .map((c, i) => person(c, {
        character: text(c.character, ROLE) || null,
        order: Number.isInteger(c.order) ? c.order : 99 + i,
      }));
  const crew = shown(credits?.crew).map((c) => person(c, {
    job: text(c.job, JOB) || null,
    department: text(c.department, WORD) || null,
  }));
  return {cast, crew};
}

/**
 * A series' cast and crew, from TMDB's `aggregate_credits`: each person
 * once, with the role or job they have in the most episodes, and how many
 * episodes they are in.
 */
function seriesCredits(credits, createdBy) {
  const most = (rows) => [...list(rows)]
      .sort((a, b) => (b.episode_count ?? 0) - (a.episode_count ?? 0))[0];
  const cast = shown(credits?.cast).map((c, i) => person(c, {
    character: text(most(c.roles)?.character, ROLE) || null,
    order: Number.isInteger(c.order) ? c.order : 99 + i,
    episodes: Number.isInteger(c.total_episode_count) ?
      c.total_episode_count : null,
  }));
  const crew = shown(credits?.crew).map((c) => person(c, {
    job: text(most(c.jobs)?.job, JOB) || null,
    department: text(c.department, WORD) || null,
    episodes: Number.isInteger(c.total_episode_count) ?
      c.total_episode_count : null,
  }));
  return {cast, crew: [...creators(createdBy), ...crew]};
}

/**
 * Who created a series, as crew: TMDB's `created_by`, each a "Creator"
 * in a department of that name, which is how it files the same credit
 * on the person's own list.
 *
 * `aggregate_credits` does not have them. It is a roll-up of episodes,
 * and nobody creates an episode: asked 2026-12-15, five well-known
 * series each named their creators in `created_by` and listed the same
 * people in the roll-up only as writers, directors and producers. So a
 * series' list had no creator, and the people the app heads a series
 * with were never there.
 */
function creators(createdBy) {
  return shown(createdBy).map((c) => person(c, {
    job: 'Creator',
    department: 'Creator',
    episodes: null,
  }));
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

/** The most genres, countries, creators and keywords kept for a title. */
const FEW = 30;

/**
 * The record kept for a title, from TMDB's answer [d]: only what
 * [creditsOf] reads, and the title's own facts. Pure.
 */
function recordOf(type, d) {
  const series = type === 'series';
  const {cast, crew} = series ?
    seriesCredits(d.aggregate_credits, d.created_by) :
    movieCredits(d.credits);
  const named = (people) => people.filter((p) => p.name);
  const spoken = Object.fromEntries(list(d.spoken_languages)
      .map((s) => [s?.iso_639_1, text(s?.english_name, WORD)]));
  // A film's keywords are under `keywords`, a series' under `results`.
  const keywords = list(series ? d.keywords?.results : d.keywords?.keywords)
      .map((k) => text(k?.name, WORD));
  const runtime = series ? list(d.episode_run_time)[0] : d.runtime;
  const some = (values) => unique(values).slice(0, FEW);
  return {
    tmdbId: d.id,
    kind: series ? 'series' : 'film',
    title: text(series ? d.name : d.title),
    overview: text(d.overview, 1000),
    date: text(series ? d.first_air_date : d.release_date, 10),
    genres: some(list(d.genres).map((g) => text(g?.name, WORD))),
    runtime: Number.isInteger(runtime) && runtime > 0 ? runtime : null,
    language: (Object.hasOwn(spoken, d.original_language) &&
      spoken[d.original_language]) || text(d.original_language, WORD),
    countries: some(list(d.production_countries)
        .map((c) => text(c?.name, WORD))),
    creators: some(list(d.created_by).map((c) => text(c?.name, NAME))),
    keywords: some(keywords),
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

/** The UTC hour of [at], as the counters are named: `2026-12-15T12`. */
const hourOf = (at) => new Date(at).toISOString().slice(0, 13);

const count = (value) => (Number.isInteger(value) && value > 0 ? value : 0);

/**
 * Takes up to [n] of the hour's [kind] and answers `{got, why}`: how many
 * it got, and when that is fewer than asked, why. `cap` is the hour's
 * count for everybody ([CAPS]), `client` the caller's own
 * ([CLIENT_CAPS], when [deps] names a `client`), and `busy` a counter
 * that could not be written.
 *
 * A negative [n] gives back what was taken and not used.
 *
 * It never throws. A counter that fails is "not this time", and must not
 * look like TMDB failing: that would hold the title or person back.
 */
async function spend(deps, kind, n = 1) {
  const {db, now, client} = deps;
  const at = now();
  const cap = deps.caps?.[kind] ?? CAPS[kind];
  const own = client ? deps.clientCaps?.[kind] ?? CLIENT_CAPS[kind] : Infinity;
  const hour = Math.floor(at / HOUR);
  const all = db.collection('tmdbAsks').doc(hourOf(at));
  const mine = client ?
    db.collection('rate').doc(`${hour}-tmdb-${client}`) : null;
  // The field Firestore's TTL policy deletes by, as `rate`'s other users.
  const expiresAt = new Date((hour + 2) * HOUR);
  try {
    return await db.runTransaction(async (tx) => {
      const read = async (ref) => {
        const doc = ref ? await tx.get(ref) : null;
        return doc?.exists ? doc.data() : {};
      };
      const [everybody, caller] = [await read(all), await read(mine)];
      const used = count(everybody[kind]);
      const spent = count(caller[kind]);
      const room = Math.min(cap - used, own - spent);
      const got = n < 0 ? Math.max(n, -used) : Math.max(0, Math.min(n, room));
      if (got !== 0) {
        tx.set(all, {...everybody, [kind]: used + got, expiresAt});
        if (mine) {
          tx.set(mine,
              {...caller, [kind]: Math.max(0, spent + got), expiresAt});
        }
      }
      const why = got >= n ? null : own - spent < cap - used ? 'client' : 'cap';
      return {got, why};
    });
  } catch (error) {
    console.warn(`tmdb count ${kind}: not written (${error?.name ?? 'error'})`);
    return {got: 0, why: 'busy'};
  }
}

/** The refusal for a first fetch of [what] that [why] did not allow. */
function notNow(what, why) {
  if (why === 'client') {
    return new Refusal(429, `too many new ${what} from here this hour`);
  }
  if (why === 'busy') return new Refusal(503, 'busy, ask again');
  return new Refusal(503, `no more ${what} this hour`);
}

/**
 * Asks sharing one answer: while [work] for [name] is under way in this
 * instance, another ask for the same thing waits for it and makes no
 * request of its own. Per store, so tests do not meet.
 */
const FLIGHTS = new WeakMap();
function shared(db, name, work) {
  if (!FLIGHTS.has(db)) FLIGHTS.set(db, new Map());
  const flights = FLIGHTS.get(db);
  if (!flights.has(name)) {
    flights.set(name, work().finally(() => flights.delete(name)));
  }
  // Each asker gets a copy: one must not see another's changes to it.
  return flights.get(name).then((answer) => structuredClone(answer));
}

/**
 * Holds what [ref] names back for [RETRY_MINUTES] after a fetch begun at
 * [at] failed, and touches nothing else there: a record another request
 * stored meanwhile stays, and stays unheld.
 */
async function holdBack(deps, ref, at) {
  await deps.db.runTransaction(async (tx) => {
    const doc = await tx.get(ref);
    const data = doc.exists ? doc.data() : {};
    if (typeof data.fetchedAt === 'number' && data.fetchedAt >= at) return;
    tx.set(ref, {
      ...data,
      retryAt: at + RETRY_MINUTES * 60 * 1000,
      // A hold with nothing behind it is deleted in a day.
      expiresAt: data.expiresAt ?? new Date(at + DAY),
    });
  }).catch(() => {});
}

/** The JSON size of [value] in bytes. */
const bytes = (value) => Buffer.byteLength(JSON.stringify(value));

/**
 * The record for [type]/[id] and whether it is current:
 * `{record, fresh, fetchedAt, until}`, from the store while it is fresh
 * and from TMDB when it is not. `record` is `null` when TMDB does not
 * know the title, or flags it adult. `fresh` is false when TMDB could not
 * be asked and an older stored record is served in its place. `until` is
 * when TMDB's six months end for it: nobody may keep the answer past
 * that. Throws a [Refusal] when TMDB could not be asked and nothing young
 * enough is stored.
 *
 * [deps] is `{db, fetch, now}`: Firestore, `fetch` and `Date.now`, each a
 * parameter so a test can stand in for it. `client`, when given, names
 * the caller for [CLIENT_CAPS].
 */
async function titleAnswer(deps, key, type, id) {
  if (!Object.hasOwn(TYPES, type) || !REQUEST_ID.test(id)) {
    throw new Refusal(400, 'a Cinemeta movie or series id');
  }
  return shared(deps.db, `title/${type}/${id}`,
      () => titleWork(deps, key, type, id));
}

/**
 * Which shape of record a stored series is: 2 since its creators are
 * among its crew ([creators]). A film's record has not changed.
 *
 * **A series stored in an older shape is fetched again the next time it
 * is asked for**, like one past its [lifetime], and served as it is if
 * TMDB cannot be asked. Without this a settled series would list no
 * creator for up to [SETTLED_DAYS] more days.
 */
const SERIES_SHAPE = 2;

/** Whether the stored [data] is in the shape records are made in now. */
const inShape = (data) => data.record?.kind !== 'series' ||
  (data.shape ?? 1) >= SERIES_SHAPE;

/** When TMDB's own id in the stored [data] was found. */
const foundOf = (data) => (typeof data.foundAt === 'number' ?
  Math.min(data.foundAt, data.fetchedAt) : data.fetchedAt);

/** When TMDB's six months end for the stored [data]: from its oldest part. */
const titleUntil = (data) => foundOf(data) + MAX_AGE_DAYS * DAY;

async function titleWork(deps, key, type, id) {
  const {db, now} = deps;
  const ref = db.collection('tmdb').doc(`${type}_${id}`);
  const doc = await ref.get();
  const data = doc.exists ? doc.data() : null;
  const at = now();
  const kept = data && typeof data.fetchedAt === 'number';
  const stored = kept && at < titleUntil(data) ? data : null;
  // Past six months it may not be kept, so it goes now and not when the
  // TTL policy next looks.
  if (kept && !stored) await ref.delete().catch(() => {});
  const served = (fresh) => ({
    record: stored.record ?? null,
    fresh,
    fetchedAt: stored.fetchedAt,
    until: titleUntil(stored),
  });
  if (stored && inShape(stored) &&
      at < stored.fetchedAt + lifetime(stored.record, at)) {
    return served(true);
  }
  if ((data?.retryAt ?? 0) > at) {
    if (stored) return served(false);
    throw new Refusal(502, 'TMDB held back');
  }
  const {got, why} = await spend(deps, 'titles');
  if (got < 1) {
    if (stored) return served(false);
    throw notNow('titles', why);
  }
  try {
    // TMDB's own id from the last fetch saves a request while it is
    // young. The record is then as old as that id.
    const known = stored?.record?.tmdbId != null &&
      at - foundOf(stored) < REFIND_DAYS * DAY;
    const tmdbId = known ? stored.record.tmdbId :
      await tmdbIdOf(deps, key, type, id);
    const answer = tmdbId == null ? null :
      await fetchTitle(deps, key, type, tmdbId);
    const record = answer && answer.adult !== true ?
      recordOf(type, answer) : null;
    const kept = {record, fetchedAt: at,
      foundAt: known ? foundOf(stored) : at, shape: SERIES_SHAPE};
    const until = titleUntil(kept);
    await ref.set({
      ...kept,
      expiresAt: record ? deleteAt(until) :
        new Date(at + UNKNOWN_KEPT_DAYS * DAY),
    });
    return {record, fresh: true, fetchedAt: at, until};
  } catch (error) {
    await holdBack(deps, ref, at);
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
 * their parts there and `crew` their jobs, as TMDB words them and at most
 * [PARTS] of each, and `factual` says the title is a documentary, news,
 * reality or talk. Adult titles are left out. The best known [TITLES] are
 * kept, by TMDB's vote count and then its popularity. No title has its
 * IMDb id yet: that is [personAnswer]'s to add.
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
        poster: picture(c.poster_path),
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
    const parts = at(c)?.cast;
    if (parts && parts.length < PARTS) {
      parts.push({character: text(c.character, ROLE) || null, ...episodes(c)});
    }
  }
  for (const c of list(d.combined_credits?.crew)) {
    const jobs = at(c)?.crew;
    if (jobs && jobs.length < PARTS) {
      jobs.push({
        department: text(c.department, WORD) || null,
        job: text(c.job, JOB) || null,
        ...episodes(c),
      });
    }
  }
  const imdb = text(d.external_ids?.imdb_id ?? d.imdb_id);
  return {
    id: d.id,
    name: text(d.name, NAME),
    known: text(d.known_for_department, WORD) || null,
    photo: picture(d.profile_path),
    born: day(d.birthday),
    died: day(d.deathday),
    birthplace: text(d.place_of_birth, NAME) || null,
    biography: text(d.biography, 4000),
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
 * whole passes spent trying. A title TMDB keeps failing on must not leave
 * its person unfinished for good, asked about again on every open.
 */
const whole = (record) => !record || (record.passes ?? 0) >= PASSES ||
  record.titles.every((t) => t.imdb !== undefined);

/**
 * When TMDB's six months end for a person's record fetched at
 * [fetchedAt]: counted from its oldest part, which is the list itself or
 * an IMDb id another person's list paid for earlier (`oldest`).
 */
const untilOf = (record, fetchedAt) =>
  Math.min(fetchedAt, record?.oldest ?? fetchedAt) + MAX_AGE_DAYS * DAY;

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
 * or `null` when the title has none), working until [deadline], and
 * answers how it went: `{cut, stopped, short, failed}`.
 *
 * An id comes from the first of these that has it:
 *
 * 1. `tmdbPairs`, when another person's list already paid TMDB for it.
 *    `record.oldest` is then no later than that entry's fetch.
 * 2. `wikidataPairs`, when it was read from Wikidata before.
 * 3. Wikidata, asked about every title left in one request
 *    (`wikipairs.js`). What it gives is stored in `wikidataPairs`: it is
 *    Wikidata's and not TMDB's, kept [wikipairs.DAYS], and a list is no
 *    older for holding it. Once it has answered for a list it is not
 *    asked about that list again (`record.wikidata`): what it lacked
 *    then it lacks a minute later, when the list is gone on with. The
 *    list is fetched afresh within [PARTIAL_HOURS], and Wikidata asked
 *    again then.
 * 4. TMDB, one request a title, [IN_FLIGHT] at a time.
 *
 * **Whose id is whose.** Both may answer for one title while the other is
 * still out. What Wikidata gave is written to `wikidataPairs` from its
 * own answer, and what TMDB gave to `tmdbPairs` from its own, never from
 * the title, which holds whichever came first. So nothing of TMDB's is
 * ever stored as Wikidata's and kept its year.
 *
 * **Nothing is written after the answer.** Wikidata's ids are stored
 * before this returns. A Wikidata that has not answered when every title
 * has its id is not waited for, and what it says later is dropped.
 *
 * Wikidata gets [HEAD_START_MS] alone. If it has not answered by then
 * TMDB is asked meanwhile, about the least known titles first, which are
 * the ones Wikidata is least likely to have; once Wikidata has answered,
 * about the best known of what is left. So a slow Wikidata costs the
 * viewer that head start and no more.
 *
 * A title whose request failed, or that there was no time or no
 * allowance for, is left without `imdb`.
 *
 * - `cut`: time ran out with titles not asked about.
 * - `stopped`: TMDB refused for asking too fast (429), which stops the
 *   asking: the rest waits for a later request.
 * - `short`: the hour's allowance ran out with titles not asked about.
 * - `failed`: how many requests to TMDB failed otherwise.
 * - `answered`: how many TMDB answered, with an id or with none.
 *
 * The allowance is taken for every title TMDB might be asked about, and
 * what was not asked is given back.
 */
async function translate(deps, key, record, deadline) {
  const {db, now} = deps;
  const out = {cut: false, stopped: false, short: false, failed: 0,
    answered: 0};
  const nameOf = (t) => `${t.media}_${t.tmdbId}`;
  const ours = db.collection('tmdbPairs');
  const theirs = db.collection('wikidataPairs');
  const todo = record.titles.filter((t) => t.imdb === undefined);
  if (!todo.length) return out;
  const at = now();
  const stored = async (collection, titles, take) => {
    if (!titles.length) return titles;
    const docs = await db.getAll(...titles.map((t) =>
      collection.doc(nameOf(t))));
    return titles.filter((t, i) =>
      !take(t, docs[i]?.exists ? docs[i].data() : null));
  };
  const unstored = await stored(ours, todo, (t, data) => {
    const fetched = typeof data?.at === 'number' ? data.at : -Infinity;
    const imdb = typeof data?.imdb === 'string' && ID.test(data.imdb) ?
      data.imdb : null;
    const days = imdb ? PAIR_DAYS - PAIR_MARGIN_DAYS : PAIR_NONE_DAYS;
    if (!data || at - fetched >= days * DAY) return false;
    t.imdb = imdb;
    record.oldest = Math.min(record.oldest ?? fetched, fetched);
    return true;
  });
  const unknown = await stored(theirs, unstored, (t, data) => {
    const fresh = typeof data?.at === 'number' &&
      at - data.at < wikipairs.DAYS * DAY &&
      typeof data.imdb === 'string' && ID.test(data.imdb);
    if (fresh) t.imdb = data.imdb;
    return fresh;
  });
  if (!unknown.length) return out;

  // Wikidata, about all of them at once, unless it has answered for this
  // list before.
  const asked = record.wikidata === true;
  let answered = asked;
  let closed = false;
  const wikidata = asked ? Promise.resolve() :
    wikipairs.wikidataPairs(deps, unknown, deadline).then(async (pairs) => {
      answered = true;
      // No answer, or one that came after this stopped waiting for it.
      if (!pairs || closed) return;
      record.wikidata = true;
      const given = unknown.filter((t) => pairs.has(nameOf(t)));
      for (const t of given) {
        // What TMDB gave meanwhile stands.
        if (t.imdb === undefined) t.imdb = pairs.get(nameOf(t));
      }
      for (const run of chunks(given, BATCH)) {
        const batch = db.batch();
        for (const t of run) {
          batch.set(theirs.doc(nameOf(t)), {
            // Wikidata's own answer, whatever the title holds by now.
            imdb: pairs.get(nameOf(t)),
            at,
            source: 'wikidata',
            expiresAt: new Date(at + wikipairs.DAYS * DAY),
          });
        }
        await batch.commit().catch(() => {});
      }
    });
  await headStart(deps, wikidata);

  // TMDB, about what Wikidata has not given.
  const queue = unknown.filter((t) => t.imdb === undefined);
  let allowance = queue.length ?
    (await spend(deps, 'pairs', queue.length)).got : 0;
  const taken = allowance;
  const found = [];
  const next = () => {
    while (queue.length) {
      const t = answered ? queue.shift() : queue.pop();
      if (t.imdb === undefined) return t;
    }
    return null;
  };
  const worker = async () => {
    while (!out.stopped && !out.cut) {
      const t = next();
      if (!t) return;
      if (now() >= deadline) {
        out.cut = true;
        return;
      }
      if (allowance < 1) {
        out.short = true;
        return;
      }
      allowance--;
      try {
        const ids = await get(deps, key,
            `${t.media}/${t.tmdbId}/external_ids`, {}, deadline);
        const said = text(ids?.imdb_id);
        const imdb = ID.test(said) ? said : null;
        found.push([t, imdb]);
        out.answered++;
        // What Wikidata gave meanwhile stands.
        if (t.imdb === undefined) t.imdb = imdb;
      } catch (error) {
        if (error.late) {
          // Its turn came too late: it was not asked about.
          allowance++;
          out.cut = true;
        } else if (error.status429) {
          out.stopped = true;
        } else {
          out.failed++;
        }
      }
    }
  };
  await Promise.all(Array.from({length: IN_FLIGHT}, worker));
  // Wikidata may still give what TMDB failed on or was not asked, and
  // one that has answered is still storing what it gave. One that has
  // not, with nothing left to give, is let go.
  if (answered || unknown.some((t) => t.imdb === undefined)) {
    await wikidata;
  } else {
    closed = true;
  }
  if (allowance > 0 && taken > 0) await spend(deps, 'pairs', -allowance);
  for (const run of chunks(found, BATCH)) {
    const batch = db.batch();
    for (const [t, imdb] of run) {
      batch.set(ours.doc(nameOf(t)), {
        // TMDB's own answer, whatever the title holds.
        imdb,
        at,
        source: 'tmdb',
        expiresAt: new Date(at + (imdb ? PAIR_DAYS : PAIR_NONE_DAYS) * DAY),
      });
    }
    await batch.commit().catch(() => {});
  }
  return out;
}

/**
 * Waits for [work] or for [HEAD_START_MS], whichever is first. The wait
 * is of the real clock: it is how long a viewer is kept.
 */
async function headStart(deps, work) {
  const ms = deps.headStartMs ?? HEAD_START_MS;
  let timer;
  await Promise.race([
    work,
    new Promise((resolve) => {
      timer = setTimeout(resolve, ms);
    }),
  ]);
  clearTimeout(timer);
}

/**
 * [record] cut from its least known titles until it is at most
 * [DOC_BYTES] as JSON. The texts are bounded, so this cuts nothing TMDB
 * has today; it is here so that no answer of TMDB's can make a document
 * Firestore refuses, which would be fetched again on every ask.
 */
function fitted(record, limit = DOC_BYTES) {
  if (!record) return record;
  while (record.titles.length && bytes(record) > limit) {
    record.titles.length = Math.floor(record.titles.length * 0.9);
  }
  return record;
}

/**
 * Stores [record], fetched at [fetchedAt], unless a later list is there
 * already. Ids another request translated meanwhile from the same list
 * are taken over, so two requests at once do not undo each other.
 */
async function keep(deps, ref, record, fetchedAt) {
  await deps.db.runTransaction(async (tx) => {
    const doc = await tx.get(ref);
    const there = doc.exists ? doc.data() : null;
    const theirs = typeof there?.fetchedAt === 'number' ? there.fetchedAt : -1;
    if (theirs > fetchedAt) return;
    if (record && there?.record && theirs === fetchedAt) {
      const done = new Map(list(there.record.titles)
          .filter((t) => t.imdb !== undefined)
          .map((t) => [`${t.media}_${t.tmdbId}`, t.imdb]));
      let took = false;
      for (const t of record.titles) {
        const k = `${t.media}_${t.tmdbId}`;
        if (t.imdb === undefined && done.has(k)) {
          t.imdb = done.get(k);
          took = true;
        }
      }
      // Which entry the other request read is not known: its oldest.
      if (took && there.record.oldest != null) {
        record.oldest = Math.min(record.oldest ?? fetchedAt,
            there.record.oldest);
      }
      const passes = Math.max(record.passes ?? 0, there.record.passes ?? 0);
      if (passes) record.passes = passes;
    }
    const expiresAt = record ? deleteAt(untilOf(record, fetchedAt)) :
      new Date(fetchedAt + UNKNOWN_KEPT_DAYS * DAY);
    tx.set(ref, {record, fetchedAt, expiresAt});
  });
}

/**
 * Whether TMDB answers a translation at all just now ([CANARY]): asked
 * when every one of a pass failed.
 */
async function answering(deps, key) {
  try {
    await get(deps, key, CANARY);
    return true;
  } catch (_) {
    return false;
  }
}

/**
 * The person [id] and whether the answer is current and whole:
 * `{record, fresh, partial, fetchedAt, until}`. `record` is `null` when
 * TMDB does not know the person, or flags them adult. `until` is when
 * TMDB's six months end for the answer ([untilOf]).
 *
 * A first ask fetches the person with every credit in one request, then
 * translates each title's TMDB id to its IMDb id, one request a title
 * (TMDB has no way to ask for several). `partial` says titles are still
 * untranslated: the record carries those it has, and a later ask goes on
 * from there without fetching the list again. `fresh` is false when TMDB
 * could not be asked and an older stored record is served.
 *
 * **When a person is whole with titles missing.** Only after [PASSES]
 * passes that each asked about every title left and saw at most
 * [GIVE_UP] fail, [PASS_MINUTES] apart, while TMDB answered another
 * translation: one of the pass's own, or [CANARY] when all of them
 * failed. A title TMDB says it does not know is answered, not failed. A
 * pass that ran out of time goes on at the next ask. One that TMDB
 * refused for asking too fast, that met more failures than that, that
 * the hour's count did not cover, or in which TMDB answered nothing,
 * counts for nothing and rests [WAIT_SECONDS]. So TMDB failing, or a
 * spent count, leaves a person `partial` and is never kept as whole,
 * however few titles are left.
 *
 * [deps] is `{db, fetch, now}`, as [titleAnswer]'s.
 */
async function personAnswer(deps, key, id) {
  if (!PERSON_ID.test(String(id))) {
    throw new Refusal(400, 'a TMDB person id');
  }
  return shared(deps.db, `person/${id}`, () => personWork(deps, key, id));
}

async function personWork(deps, key, id) {
  const {db, now} = deps;
  const ref = db.collection('tmdbPeople').doc(String(id));
  const doc = await ref.get();
  const data = doc.exists ? doc.data() : null;
  const at = now();
  const kept = data && typeof data.fetchedAt === 'number';
  const stored = kept && at < untilOf(data.record, data.fetchedAt) ?
    data : null;
  if (kept && !stored) await ref.delete().catch(() => {});
  const served = (fresh) => ({
    record: stored.record ?? null,
    fresh,
    partial: !whole(stored.record),
    fetchedAt: stored.fetchedAt,
    until: untilOf(stored.record, stored.fetchedAt),
  });
  const current = stored && (whole(stored.record) ?
    at < stored.fetchedAt + personLifetime(stored.record) :
    at < stored.fetchedAt + PARTIAL_HOURS * HOUR);
  if (current && whole(stored.record)) return served(true);
  // A list still being translated, resting after a pass: as it stands.
  if (current && (stored.record.again ?? 0) > at) return served(true);
  if ((data?.retryAt ?? 0) > at) {
    if (stored) return served(false);
    throw new Refusal(502, 'TMDB held back');
  }
  const deadline = at + (deps.translateSeconds ?? TRANSLATE_SECONDS) * 1000;
  if (!current) {
    // Outside the `try`: a count that says no is not TMDB failing, and
    // must not hold the person back.
    const {got, why} = await spend(deps, 'people');
    if (got < 1) {
      if (stored) return served(false);
      throw notNow('people', why);
    }
  }
  try {
    let record;
    let fetchedAt;
    if (current) {
      // A list fetched lately with titles still to translate: go on.
      [record, fetchedAt] = [stored.record, stored.fetchedAt];
    } else {
      const answer = await get(deps, key, `person/${id}`,
          {append_to_response: 'combined_credits,external_ids'});
      record = answer && answer.adult !== true && text(answer.name) ?
        fitted(personOf(answer)) : null;
      fetchedAt = at;
    }
    if (record) {
      const went = await translate(deps, key, record, deadline);
      delete record.again;
      if (record.titles.some((t) => t.imdb === undefined) && !went.cut) {
        const failing = went.stopped || went.short ||
          went.failed > GIVE_UP ||
          (went.answered < 1 && !(await answering(deps, key)));
        if (failing) {
          record.again = now() + WAIT_SECONDS * 1000;
        } else {
          record.passes = (record.passes ?? 0) + 1;
          record.again = now() + PASS_MINUTES * 60 * 1000;
        }
      }
    }
    await keep(deps, ref, record, fetchedAt);
    return {record, fresh: true, partial: !whole(record), fetchedAt,
      until: untilOf(record, fetchedAt)};
  } catch (error) {
    await holdBack(deps, ref, at);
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
  gate,
  fitted,
  spend,
  Refusal,
  MAX_AGE_DAYS,
  SETTLED_DAYS,
  SERIES_SHAPE,
  RECENT_DAYS,
  UNKNOWN_DAYS,
  RETRY_MINUTES,
  REFIND_DAYS,
  PEOPLE,
  LIVING_DAYS,
  LATE_DAYS,
  PARTIAL_HOURS,
  PAIR_DAYS,
  PAIR_MARGIN_DAYS,
  PAIR_NONE_DAYS,
  DELETE_MARGIN_DAYS,
  CANARY,
  TITLES,
  IN_FLIGHT,
  TRANSLATE_SECONDS,
  HEAD_START_MS,
  PASSES,
  PASS_MINUTES,
  GIVE_UP,
  WAIT_SECONDS,
  DOC_BYTES,
  PARTS,
  BATCH,
  CAPS,
  CLIENT_CAPS,
};
