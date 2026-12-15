/**
 * What TMDB knows about a title, asked once per title for everybody.
 *
 * This file is the one place xervice talks to TMDB. It answers a Cinemeta
 * id (`tt…`, `movie` or `series`) with a [record]: the title's facts and
 * its cast and crew, trimmed to what the functions use, stored in
 * Firestore (`tmdb/{type}_{id}`) and re-fetched when it is old. Its
 * reader is the cast-and-crew routes planned in
 * `xtremio/docs/WISHLIST.md`, which want [creditsOf].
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
    throw new Refusal(502, `TMDB answered ${response.status}`);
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

/** Directors and writers first: they are who a viewer looks for. */
const DEPARTMENTS = ['Directing', 'Writing'];

function byDepartment(a, b) {
  const rank = (c) => {
    const at = DEPARTMENTS.indexOf(c.department);
    return at < 0 ? DEPARTMENTS.length : at;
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
    // A stable sort, so within a department TMDB's own order stands.
    crew: named(crew).sort(byDepartment).slice(0, PEOPLE),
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

/**
 * The record for [type]/[id], from the store while it is fresh and from
 * TMDB when it is not: `null` when TMDB does not know the title. Throws a
 * [Refusal] when TMDB could not be asked and nothing young enough is
 * stored.
 *
 * [deps] is `{db, fetch, now}`: Firestore, `fetch` and `Date.now`, each a
 * parameter so a test can stand in for it.
 */
async function titleFor(deps, key, type, id) {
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
  if (stored && at < stored.fetchedAt + lifetime(stored.record, at)) {
    return stored.record ?? null;
  }
  if ((data?.retryAt ?? 0) > at) {
    if (stored) return stored.record ?? null;
    throw new Refusal(502, 'TMDB held back');
  }
  try {
    const tmdbId = stored?.record?.tmdbId ??
      await tmdbIdOf(deps.fetch, key, type, id);
    const answer = tmdbId == null ? null :
      await fetchTitle(deps.fetch, key, type, tmdbId);
    const record = answer ? recordOf(type, answer) : null;
    await ref.set({record, fetchedAt: at});
    return record;
  } catch (error) {
    await ref.set({
      ...(stored ? {record: stored.record, fetchedAt: stored.fetchedAt} : {}),
      retryAt: at + RETRY_MINUTES * 60 * 1000,
    }).catch(() => {});
    console.warn(`tmdb ${type} ${id}: ${error.message}`);
    if (stored) return stored.record ?? null;
    throw error instanceof Refusal ? error :
      new Refusal(502, `TMDB failed (${error?.name ?? 'error'})`);
  }
}

module.exports = {
  titleFor,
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
};
