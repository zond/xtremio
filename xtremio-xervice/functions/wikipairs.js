/**
 * Which IMDb id goes with which TMDB id, from Wikidata.
 *
 * A person's titles come from TMDB under TMDB's ids, and the app opens a
 * title by its IMDb id (`tmdb.js`, `translate`). TMDB answers that one
 * title a request. Wikidata holds both ids as statements on a film's or a
 * series' item -- P4947 (TMDB movie ID), P4983 (TMDB TV series ID) and
 * P345 (IMDb ID) -- and its query service answers for several hundred
 * titles in one request. So Wikidata is asked first, and TMDB only for
 * what Wikidata lacks.
 *
 * Measured 2026-12-15 on four people: one query took 0.6 s for 136
 * titles and 2.4 s for 500, and answered for 60%, 60%, 71% and 93% of
 * them. Where both answered, in 150 sampled titles, they agreed on all.
 *
 * **Whose data it is.** Wikidata's statements are CC0, so a pairing read
 * here is not TMDB's and TMDB's six months do not bind it. It is stored
 * apart (`wikidataPairs`, never `tmdbPairs`) and kept a year, so that a
 * correction made on Wikidata arrives.
 *
 * **What is trusted.** An IMDb id is taken only when it is a title's
 * (`tt…`) and Wikidata gives exactly one for the TMDB id. Two different
 * ones are a mistake on one side or a merged item, and the title is left
 * for TMDB to answer.
 *
 * **When it fails** nothing is lost: every title is asked of TMDB as
 * before. A refusal for asking too fast is written down once
 * (`wiki/_sparql`) and the query service left alone until it says.
 *
 * **Sent as a POST.** A list of 500 ids makes a query of some seven
 * thousand characters, more than is safe to put in a URL. The query
 * service takes the same query as a form in the body of a POST
 * (its user manual, "SPARQL endpoint", read 2026-12-15). It does not keep
 * a POST's answer at its edge as it does a GET's, which is no loss here:
 * what it answers is stored (`wikidataPairs`).
 *
 * Nothing of TMDB's passes through here to anything that asks a model:
 * this file is loaded by `tmdb.js` alone, and only ids go out.
 */

const {get} = require('./wiki');

/** Wikidata's query service. */
const SPARQL = 'https://query.wikidata.org/sparql';

/** The property that holds TMDB's id, by TMDB's kind of title. */
const PROPERTY = {movie: 'P4947', tv: 'P4983'};

/** The property that holds the IMDb id. */
const IMDB = 'P345';

/** How long the one query may take before TMDB is asked instead. */
const SECONDS = 4;

/** The most ids in one query: a person's whole list (`tmdb.js`, TITLES). */
const IDS = 500;

/** How long a pairing read from Wikidata is used before it is read again. */
const DAYS = 365;

/** Where a refusal for asking too fast is written down. */
const LIMIT_DOC = '_sparql';

const TITLE = /^tt\d{1,12}$/;

/**
 * The query for [titles], each `{media, tmdbId}`, or `''` when none has a
 * usable id. Pure.
 *
 * A kind with no ids is left out of the query, not given an empty list:
 * measured 2026-12-15, the query service did not answer a query with an
 * empty `VALUES` in four seconds, and answers the same one without it in
 * a few hundred milliseconds.
 */
function queryFor(titles) {
  const values = (media) => titles
      .filter((t) => t.media === media && Number.isSafeInteger(t.tmdbId) &&
        t.tmdbId > 0)
      .map((t) => `"${t.tmdbId}"`).join(' ');
  const parts = [['movie', 'm'], ['tv', 't']]
      .filter(([media]) => values(media))
      .map(([media, name]) => `{ VALUES ?${name} { ${values(media)} } ` +
        `?x wdt:${PROPERTY[media]} ?${name} }`);
  if (!parts.length) return '';
  return `SELECT * WHERE { ${parts.join(' UNION ')} ?x wdt:${IMDB} ?i }`;
}

/**
 * The pairings in the query service's [answer]: a map from
 * `movie_{id}` or `tv_{id}` to the one IMDb title id Wikidata gives for
 * it. A TMDB id with two different title ids is left out. Pure.
 */
function pairsIn(answer) {
  const seen = new Map();
  const rows = answer?.results?.bindings;
  for (const row of Array.isArray(rows) ? rows : []) {
    const [media, id] = row?.m ? ['movie', row.m.value] : ['tv', row?.t?.value];
    const imdb = row?.i?.value;
    if (typeof id !== 'string' || !/^[1-9]\d{0,11}$/.test(id)) continue;
    if (typeof imdb !== 'string' || !TITLE.test(imdb)) continue;
    const k = `${media}_${id}`;
    if (!seen.has(k)) seen.set(k, new Set());
    seen.get(k).add(imdb);
  }
  return new Map([...seen].filter(([, ids]) => ids.size === 1)
      .map(([k, ids]) => [k, [...ids][0]]));
}

/**
 * The IMDb ids Wikidata has for [titles], as [pairsIn] gives them, asked
 * in one request that ends by [deadline]. `null` when it did not answer:
 * the query service is resting after a refusal, refuses, fails or is too
 * slow. The caller then asks TMDB, as it would have. A map, empty or not,
 * is its answer: a title not in it is one Wikidata lacks.
 *
 * [deps] is `{db, fetch, now}`.
 */
async function wikidataPairs(deps, titles, deadline) {
  const query = queryFor(titles.slice(0, IDS));
  if (!query) return new Map();
  const {db, now} = deps;
  const limitRef = db.collection('wiki').doc(LIMIT_DOC);
  try {
    const limit = await limitRef.get();
    if (limit.exists && (limit.data().until ?? 0) > now()) return null;
    const answer = await get(deps, SPARQL,
        {query, format: 'json'},
        Math.min(deadline, now() + SECONDS * 1000), true);
    // An answer without the list of rows is not one.
    if (!Array.isArray(answer?.results?.bindings)) return null;
    return pairsIn(answer);
  } catch (error) {
    if (error?.limitedFor) {
      await limitRef.set({until: now() + error.limitedFor}).catch(() => {});
    }
    console.warn(`wikidata pairs: ${error?.status ? error.message :
      `failed (${error?.name ?? 'error'})`}`);
    return null;
  }
}

module.exports = {
  wikidataPairs,
  queryFor,
  pairsIn,
  SPARQL,
  PROPERTY,
  IMDB,
  SECONDS,
  IDS,
  DAYS,
  LIMIT_DOC,
};
