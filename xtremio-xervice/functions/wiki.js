/**
 * What Wikidata and the English Wikipedia say about a title, asked once
 * per title for everybody.
 *
 * This file answers a Cinemeta id (`tt…`, `movie` or `series`) with a
 * [record]: the lead of the title's Wikipedia article and a few of its
 * Wikidata statements, stored in Firestore (`wiki/{type}_{id}`) and
 * re-fetched when it is old. Its one reader is `similar.js`, which puts
 * [factsText] beside the title's name in its question to a model.
 *
 * **Why these two.** The recommendation bench measured where the facts
 * can come from (`tool/recommendations/README.md`, "2026-12-15, facts
 * from sources other than TMDB"; `FACTS=W` in `blind_bench.py`). The
 * Wikipedia lead with Wikidata's fields does as well as TMDB's facts on
 * films a model does not know. TMDB's terms forbid using its content with
 * an AI application, and Cinemeta's description is often TMDB's overview
 * word for word. Wikipedia's text is under CC BY-SA 4.0 and Wikidata's
 * statements under CC0.
 *
 * **Four requests a title, three steps.** The Wikidata item whose IMDb id
 * (P345) is the title's; that item's statements and its Wikipedia links;
 * then, side by side, the English names of the items the statements
 * point at and the English article's lead. Requests are [GAP_MS] apart.
 *
 * **With no English lead, another language's.** About six new films in a
 * hundred have an article and none in English
 * (`tool/recommendations/results/2026-12-15-coverage/`). Then the lead is
 * taken from another Wikipedia ([otherArticles] says which), in that
 * language, and the record says which (`lang`). It is asked for after the
 * names, in place of the English one, so the title still takes four
 * requests; five when an English article was there and gave no lead, or
 * when the first other one gave none. Nothing is translated here: the
 * reader is a model, which reads the language, and is told it is another
 * (`summaryLabel`). The record is kept as any other, so an English
 * article written later is found when the record is next fetched
 * ([RECENT_DAYS] for a new title). An article in another language that
 * could not be asked for (its host answered an error, or not at all) is
 * passed over for the next, and does not lose the statements: the record
 * is stored without a lead, marked `leadMissed`, and kept only
 * [LEAD_MISSED_DAYS]. A lead in a script written without spaces is cut
 * shorter ([leadLimit]), since each character costs more. A 429
 * waits as long as it says and asks again, while the caller's [seconds]
 * allow; Wikimedia's usually says 25 seconds, which no caller here allows,
 * so in practice a 429 is a failure.
 *
 * **Wikimedia's limits decide how much this can do** (Wikimedia APIs/Rate
 * limits on mediawiki.org, read 2026-12-15; "new in 2026 and subject to
 * change"). They are counted a minute, across all its sites together. A
 * caller known only by its address gets 10 requests a minute, which is
 * two titles, shared with whatever else leaves from that address. A
 * caller whose User-Agent follows the policy gets 200. See [USER_AGENT].
 *
 * **Nothing here is secret.** No key is sent. A request carries the
 * title's IMDb id or its article's name and who asks ([userAgent]), and
 * nothing of any viewer.
 *
 * **What a failure costs.** A title Wikidata has no item for is an answer
 * (`null`), kept [UNKNOWN_DAYS]. Any other failure holds the title back
 * [RETRY_MINUTES] and serves the stored record meanwhile, if there is
 * one.
 *
 * **A 429 holds every title back, not one.** The limit is on the caller,
 * so when Wikimedia says to wait longer than a caller can, how long is
 * written down once (`wiki/_limit`, as `ratings/_limit` is) and no title
 * asks Wikimedia until then. Without it each new title would spend a
 * request finding the same thing out, and keep the limit spent.
 */

const WIKIDATA = 'https://www.wikidata.org/w/api.php';

/** The API of the Wikipedia written in [lang], a code as its address has it. */
const wikipedia = (lang) => `https://${lang}.wikipedia.org/w/api.php`;

/**
 * The Wikipedias tried, in this order, for a title the English one has no
 * article about, after the one in the title's own language: the largest
 * by articles written by people (meta.wikimedia.org/wiki/List_of_Wikipedias,
 * leaving out the ones filled by a bot), since a large one is the likelier
 * to say more than a line. A Wikipedia not listed comes after these, by
 * its code.
 */
const OTHER_WIKIS = ['fr', 'de', 'es', 'it', 'pt', 'ru', 'ja', 'zh', 'nl',
  'pl', 'uk', 'sv', 'ko', 'ca', 'ar', 'fa', 'tr', 'cs', 'fi', 'no', 'da',
  'hu', 'he', 'id', 'el', 'ro'];

/**
 * How many articles in other languages are asked for when there is no
 * English lead: two when there was no English article to ask for, one
 * when there was and it gave nothing, so a title never costs more than
 * five requests.
 */
const OTHER_TRIES = 2;

/**
 * English names of Wikipedias whose code the runtime's language names do
 * not know (Node 22 throws on each of these), for the few that are large
 * enough to matter. Any other such code keeps the label that quotes the
 * code.
 */
const LANGUAGE_NAMES = {
  'zh-yue': 'Cantonese',
  'zh-min-nan': 'Min Nan Chinese',
  'zh-classical': 'Classical Chinese',
  'be-x-old': 'Belarusian',
  'roa-rup': 'Aromanian',
  'bat-smg': 'Samogitian',
  'fiu-vro': 'Võro',
};

/**
 * What Wikidata calls a title's original language (P364) where that is
 * not the name of the Wikipedia it is written in: Wikidata names the
 * spoken language, a Wikipedia the written one. Lower case.
 */
const ALSO_CALLED = {
  'zh': ['mandarin', 'mandarin chinese', 'standard mandarin',
    'standard chinese', 'taiwanese mandarin', 'cantonese'],
  'no': ['bokmål', 'norwegian bokmål'],
  'tl': ['tagalog'],
  'fa': ['farsi'],
  'pt': ['brazilian portuguese'],
  'hi': ['hindustani'],
};

/**
 * Sitelinks that end in `wiki` and are not a Wikipedia in a language of
 * its own. Simple English is left out too: where it has an article the
 * English one nearly always does, and it says less.
 */
const NOT_A_WIKIPEDIA = ['commons', 'species', 'meta', 'wikidata',
  'mediawiki', 'sources', 'incubator', 'foundation', 'outreach',
  'wikimania', 'wikifunctions', 'abstract', 'simple'];

/**
 * Where Wikimedia can find out what this is: the public repository.
 */
const CONTACT_PAGE = 'https://github.com/zond/xtremio';

/**
 * The environment variable that adds an email address to the contact
 * (`functions/.env`, which Firebase loads into the function's
 * environment). The source names no address: whose it is and whether to
 * publish it is the owner's to set, and without it the repository alone
 * is the contact, which the policy accepts.
 */
const CONTACT_ENV = 'WIKIMEDIA_CONTACT';

/** An email address and nothing else: what [CONTACT_ENV] must hold. */
const MAIL = /^[\w.+-]+@[\w-]+(\.[\w-]+)+$/;

/**
 * What every request to Wikimedia says is asking, with the repository as
 * its contact, in the form the policy gives (Policy:Wikimedia Foundation
 * User-Agent Policy on foundation.wikimedia.org, read 2026-12-15):
 * `<client name>/<version> (<contact information>)`, the contact "an
 * email address, a website, or a wiki user", as in its own example
 * `CoolBot/0.0 (https://example.org/coolbot/; coolbot@example.org)`.
 * A generic User-Agent counts as no identification: 10 requests a minute
 * for the address, and the policy allows refusing it outright.
 *
 * `predeploy.js` refuses to deploy while [userAgentProblem] finds fault
 * with this, so a User-Agent that names nobody cannot reach production
 * by oversight.
 */
const USER_AGENT = `xtremio-xervice/1.0 (${CONTACT_PAGE})`;

/**
 * The User-Agent a request carries: [USER_AGENT], with the address in
 * [CONTACT_ENV] beside the repository when [env] holds one. Anything
 * there that is not a plain email address is left out, so nothing else
 * can ride in the header. Pure.
 *
 * **It goes to Wikimedia's two hosts and nowhere else**: no log line, no
 * error, no stored document, no request to a model or to the catalogue
 * may carry the contact.
 */
function userAgent(env = process.env) {
  const mail = String(env?.[CONTACT_ENV] ?? '').trim();
  if (!MAIL.test(mail)) return USER_AGENT;
  return `xtremio-xervice/1.0 (${CONTACT_PAGE}; ${mail})`;
}

/**
 * What is wrong with [agent] as a User-Agent under Wikimedia's policy
 * (foundation.wikimedia.org/wiki/Policy:User-Agent_policy), or `null`:
 * it must be `name/version (contact)`, the contact holding a web address
 * or an email address. Pure.
 */
function userAgentProblem(agent) {
  const found = /^[\w.-]+\/[\w.-]+ \(([^()]+)\)/.exec(String(agent ?? ''));
  if (!found) return 'not of the form name/version (contact)';
  const contact = found[1];
  if (!/https?:\/\/[\w-]+(\.[\w-]+)+/.test(contact) &&
      !/[\w.+-]+@[\w-]+(\.[\w-]+)+/.test(contact)) {
    return 'its contact is neither a web address nor an email address';
  }
  return null;
}

const TYPES = ['movie', 'series'];
const ID = /^tt\d{1,12}$/;

const DAY = 24 * 60 * 60 * 1000;

/** How long a title from before last year is kept. */
const SETTLED_DAYS = 90;

/**
 * How long a title from this year or the last, or with no date, is kept:
 * a new title's article is still growing.
 */
const RECENT_DAYS = 7;

/** How long "Wikidata has no item for this id" is kept. */
const UNKNOWN_DAYS = 3;

/** How long a title waits after a failed fetch before it is tried again. */
const RETRY_MINUTES = 15;

/** How long one request may take, and how long a title may take in all. */
const CALL_SECONDS = 4;
const SECONDS = 10;

/** The pause before each request after a title's first. */
const GAP_MS = 150;

/** How many times one request is made when it keeps answering 429. */
const TRIES = 3;

/** How long a 429 that names no wait is waited on, in seconds. */
const BUSY_SECONDS = 5;

/** Where "Wikimedia is limiting us until" is written, in `wiki`. */
const LIMIT_DOC = '_limit';

/**
 * How long a 429 that names no wait holds every title back, and the
 * longest any 429 does: a wait it names is believed up to this.
 */
const LIMIT_SECONDS = 60;
const LIMIT_CAP_SECONDS = 60 * 60;

/**
 * What a Wikidata item can be an instance of (P31) that says which kind
 * of title it is. Only kinds that leave no doubt: a television special or
 * a video is in neither list, and decides nothing.
 *
 * Each id was read from Wikidata on 2026-12-15 and is the item of the
 * name beside it; `test/fixtures/wiki-kinds.json` holds those names and
 * the P31 of thirteen real titles, and a test holds this list to both.
 */
const NOT_A_TITLE = [
  'Q21191270', // television series episode
  'Q3464665', // television series season
  'Q1983062', // episode
];
const KINDS = {
  movie: [
    'Q11424', // film
    'Q24862', // short film
    'Q506240', // television film
    'Q202866', // animated film
    'Q20650540', // anime film
    'Q24869', // feature film
    'Q93204', // documentary film
  ],
  series: [
    'Q5398426', // television series
    'Q1259759', // miniseries
    'Q63952888', // anime television series
    'Q117467246', // animated television series
    'Q581714', // animated series
  ],
};

/** The most of an item's name that is kept: longer is no title's. */
const NAME_CHARS = 200;

/** How much of the lead is sent, and how many of the cast, as the bench. */
const LEAD_CHARS = 900;

/**
 * The same for a lead written without spaces between words. Nine hundred
 * English characters are about 150 words, some 200 tokens. Chinese and
 * Japanese say a word in under two characters and cost a token or more
 * each, so 300 of them say as much and cost about what the English lead
 * does where 900 would cost four times that. Thai, Lao, Khmer and Burmese
 * spell a word in about four characters with its marks, two or three to a
 * token: 450.
 */
const DENSE_LEAD_CHARS = 300;
const UNSPACED_LEAD_CHARS = 450;

/**
 * How long a record is kept whose lead could not be asked for, in days:
 * the statements are worth having now, and the lead is asked for again
 * the next time the title is, which a reader that could not reach
 * Wikimedia also waits a day for.
 */
const LEAD_MISSED_DAYS = 1;
const CAST = 6;

/**
 * The statements read as names, by the line each is written as, in the
 * bench's order (`WIKIDATA_ITEMS` in `blind_bench.py`). A series also
 * says who created it (P170), which Wikidata holds for a series where it
 * often holds no director.
 */
const FILM_ITEMS = [
  ['Genres', 'P136'],
  ['Original language', 'P364'],
  ['Country', 'P495'],
  ['Director', 'P57'],
  ['Writers', 'P58'],
  ['Cast', 'P161'],
  ['Main subject', 'P921'],
  ['Based on', 'P144'],
];
const SERIES_ITEMS = [
  ['Genres', 'P136'],
  ['Original language', 'P364'],
  ['Country', 'P495'],
  ['Created by', 'P170'],
  ['Director', 'P57'],
  ['Writers', 'P58'],
  ['Cast', 'P161'],
  ['Main subject', 'P921'],
  ['Based on', 'P144'],
];

/** Wikidata's units for a duration, in minutes. */
const MINUTES_IN = {Q7727: 1, Q11574: 1 / 60, Q25235: 60};

/** A full stop after these does not end a sentence. */
const ABBREVIATIONS =
  ['Mr', 'Mrs', 'Ms', 'Dr', 'Jr', 'Sr', 'St', 'vs', 'No', 'Vol'];

class Refusal extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

// --- The text, as the bench cuts it ---------------------------------------

/** What Python's `str.split()` splits on, so a lead is cut as the bench's. */
const SPACE = '[\\t\\n\\v\\f\\r\\x1c-\\x1f \\x85\\xa0\\u1680\\u2000-\\u200a' +
  '\\u2028\\u2029\\u202f\\u205f\\u3000]';

/** [text] with every run of white space made one space, and none at its ends. */
function oneSpaced(text) {
  return String(text ?? '').split(new RegExp(`${SPACE}+`, 'u'))
      .filter(Boolean).join(' ');
}

/** The length of [text] in characters, not in UTF-16 units. */
const chars = (text) => Array.from(text).length;

/** [text] cut at a word to about [limit] characters (`excerpt`). */
function excerpt(text, limit) {
  const all = Array.from(text);
  if (all.length <= limit) return text;
  const head = all.slice(0, limit).join('');
  const cut = head.includes(' ') ? head.slice(0, head.lastIndexOf(' ')) : head;
  return `${cut.replace(/[,;:-]+$/, '')} ...`;
}

/** Sentence ends that need no space after them, and what may close one. */
const STOPS = '\u3002\uff01\uff1f\uff61\u104b\u17d4';
const CLOSERS = '\u300d\u300f\uff09\u201d\u2019\u3011\u300b';

const DENSE = /[\p{sc=Han}\p{sc=Hiragana}\p{sc=Katakana}]/u;
const UNSPACED = /[\p{sc=Thai}\p{sc=Lao}\p{sc=Khmer}\p{sc=Myanmar}]/u;

/**
 * About how many characters of [text] make a lead: [LEAD_CHARS], and
 * fewer when most of its letters are of a script written without spaces
 * ([DENSE_LEAD_CHARS], [UNSPACED_LEAD_CHARS]). Pure.
 */
function leadLimit(text) {
  const letters = Array.from(text).filter((c) => /\p{L}/u.test(c));
  const share = (script) =>
    letters.filter((c) => script.test(c)).length * 2 > letters.length;
  if (share(DENSE)) return DENSE_LEAD_CHARS;
  return share(UNSPACED) ? UNSPACED_LEAD_CHARS : LEAD_CHARS;
}

/**
 * Whole sentences of [text] up to about [limit] characters; a first
 * sentence longer than that is cut at a word (`sentences_upto`).
 */
function sentencesUpto(text, limit) {
  // A full stop of Chinese, Japanese, Burmese or Khmer ends a sentence
  // with no space after it; any closing quote or bracket goes with it.
  const pieces = text.split(new RegExp(`(?<=[.!?])${SPACE}+|` +
    `(?<=[${STOPS}][${CLOSERS}]*)(?![${STOPS}${CLOSERS}])${SPACE}*`, 'u'))
      .filter(Boolean);
  const ends = new RegExp(
      `(?<![\\p{L}\\p{N}_])(?:${ABBREVIATIONS.join('|')}|[A-Z])\\.$`, 'u');
  const sentences = [];
  for (const piece of pieces) {
    // Thai ends no sentence with a full stop, so one after a Thai letter
    // is an abbreviation's: the era before nearly every year, for one.
    if (sentences.length && (ends.test(sentences[sentences.length - 1]) ||
      /\p{sc=Thai}\.$/u.test(sentences[sentences.length - 1]))) {
      sentences[sentences.length - 1] += ` ${piece}`;
    } else {
      sentences.push(piece);
    }
  }
  let out = '';
  for (const sentence of sentences) {
    if (chars(out) + chars(sentence) + 1 > limit) break;
    out = `${out} ${sentence}`.trim();
  }
  return out || excerpt(text, limit);
}

/**
 * Whether [page], the first in Wikipedia's [answer], is an article about
 * the title that was asked for. Not when the name was a redirect: an item
 * linked to a redirect has no article of its own, and the lead would be
 * its franchise's, its book's or a section of a list. Not a
 * disambiguation page or a list either.
 */
function isOwnArticle(answer, page) {
  if (!page || page.missing || page.invalid) return false;
  const redirects = answer?.query?.redirects;
  if (Array.isArray(redirects) && redirects.length) return false;
  if (page.pageprops && Object.hasOwn(page.pageprops, 'disambiguation')) {
    return false;
  }
  return !/^Lists? of /.test(String(page.title ?? ''));
}

/**
 * The English name of the language Wikipedia [lang] is written in, or
 * `''` when the code names none this runtime knows. Pure.
 */
function languageName(lang) {
  if (Object.hasOwn(LANGUAGE_NAMES, lang)) return LANGUAGE_NAMES[lang];
  try {
    const name = new Intl.DisplayNames(['en'], {type: 'language'})
        .of(String(lang));
    // A runtime with no name gives the code back, or a part of it.
    return typeof name === 'string' &&
      ![lang, ...String(lang).split('-')].includes(name.toLowerCase()) ?
      name : '';
  } catch (_) {
    return '';
  }
}

/**
 * The Wikipedias other than the English one that have an article about
 * [entity], as `[{lang, title}]` in the order to try them: the one in
 * the title's original language first ([original] is that language's
 * English names, as Wikidata's P364 gives them), then [OTHER_WIKIS], then
 * the rest by code. The original language's is first because it is the
 * title's home article, written by the people likeliest to have seen it;
 * after it nothing says which is best without asking each, so size
 * decides. Pure.
 */
function otherArticles(entity, original = []) {
  const wanted = original.map((name) => String(name).toLowerCase());
  const found = [];
  for (const [site, link] of Object.entries(entity?.sitelinks ?? {})) {
    const hit = /^([a-z][a-z_]*)wiki$/.exec(site);
    const title = link?.title;
    if (!hit || typeof title !== 'string' || !title) continue;
    const lang = hit[1].replaceAll('_', '-');
    if (lang === 'en' || NOT_A_WIKIPEDIA.includes(lang)) continue;
    found.push({lang, title});
  }
  const rank = ({lang}) => {
    if (wanted.includes(languageName(lang).toLowerCase()) ||
      (ALSO_CALLED[lang] ?? []).some((name) => wanted.includes(name))) {
      return -1;
    }
    const at = OTHER_WIKIS.indexOf(lang);
    return at < 0 ? OTHER_WIKIS.length : at;
  };
  return found.sort((a, b) => rank(a) - rank(b) ||
    (a.lang < b.lang ? -1 : a.lang > b.lang ? 1 : 0));
}

/**
 * The lead in Wikipedia's answer to an `extracts` query, as one paragraph
 * cut to about [LEAD_CHARS], or `''` (`wikipedia_lead`). Pure.
 */
function leadOf(answer) {
  const pages = answer?.query?.pages;
  const first = Array.isArray(pages) ? pages[0] : null;
  if (!isOwnArticle(answer, first)) return '';
  const text = oneSpaced(typeof first?.extract === 'string' ?
    first.extract : '');
  return text ? sentencesUpto(text, leadLimit(text)) : '';
}

// --- The statements --------------------------------------------------------

/** The values of [entity]'s [prop], in its order, deprecated ones left out. */
function statements(entity, prop) {
  const claims = entity?.claims?.[prop];
  return (Array.isArray(claims) ? claims : [])
      .filter((claim) => claim?.rank !== 'deprecated' &&
        claim?.mainsnak?.snaktype === 'value')
      .map((claim) => claim.mainsnak.datavalue?.value);
}

/** The items [entity]'s [prop] points at, each once; the first [CAST] of a cast. */
function itemIds(entity, prop) {
  const ids = [...new Set(statements(entity, prop)
      .map((value) => (value && typeof value === 'object' ? value.id : null))
      .filter((id) => typeof id === 'string' && id))];
  return prop === 'P161' ? ids.slice(0, CAST) : ids;
}

const itemsFor = (type) => (type === 'series' ? SERIES_ITEMS : FILM_ITEMS);

/** Every item whose name the facts about [entity] need. */
function wantedIds(type, entity) {
  return [...new Set(itemsFor(type)
      .flatMap(([, prop]) => itemIds(entity, prop)))].sort();
}

/** The years in [entity]'s [prop], a point in time. */
function yearsIn(entity, prop) {
  return statements(entity, prop)
      .map((value) => /^[+]?(\d{4})-/.exec(String(value?.time ?? '')))
      .filter(Boolean)
      .map((found) => Number(found[1]));
}

/** A quantity's amount, or `null` when it is not a number. */
function amountOf(value) {
  const amount = Number.parseFloat(value?.amount);
  return Number.isFinite(amount) ? amount : null;
}

/** [n] to the nearest whole number, a half to the even one, as Python's. */
function rounded(n) {
  const floor = Math.floor(n);
  const rest = n - floor;
  if (rest !== 0.5) return Math.round(n);
  return floor % 2 === 0 ? floor : floor + 1;
}

/** The first duration [entity] gives in a unit of time, in whole minutes. */
function minutesOf(entity) {
  for (const value of statements(entity, 'P2047')) {
    const unit = String(value?.unit ?? '').split('/').pop();
    const amount = amountOf(value);
    if (Object.hasOwn(MINUTES_IN, unit) && amount != null) {
      return rounded(amount * MINUTES_IN[unit]);
    }
  }
  return null;
}

/**
 * Which kind of title [entity] says it is (P31): `'episode'` for an
 * episode or a season, `'movie'` or `'series'` when it names kinds of one
 * and none of the other, and `null` when it does not say. Pure.
 */
function kindOf(entity) {
  const kinds = itemIds(entity, 'P31');
  if (kinds.some((id) => NOT_A_TITLE.includes(id))) return 'episode';
  const film = kinds.some((id) => KINDS.movie.includes(id));
  const series = kinds.some((id) => KINDS.series.includes(id));
  if (film === series) return null;
  return film ? 'movie' : 'series';
}

/**
 * The record of [type] title [entity], a Wikidata item: `{qid, kind,
 * name, article, lead, year, fields}`. `kind` is [kindOf], which a reader
 * checks against the kind it asked about. `name` is the item's English
 * name, or its name for every language, `null` when it has neither: what
 * a reader that doubts the kind
 * compares with the name it knows the title by. `fields` is the lines the
 * facts are written as, `[{k, v}]`, in the bench's order (`wikidata_lines`): the year first
 * published, the genres and the running time, then each statement in
 * [FILM_ITEMS]. A series counts its year from its first broadcast (P580)
 * too, says its running time is an episode's, and says how many seasons
 * it has (P2437). [labels] is `{item: English name}`; an item with no
 * English name is left out. Pure.
 */
function recordOf(type, qid, entity, labels, lead, lang = 'en',
    leadMissed = false) {
  const series = type === 'series';
  const named = (prop) => itemIds(entity, prop)
      .map((id) => labels?.[id])
      .filter((label) => typeof label === 'string' && label)
      .join(', ');
  const years = [...yearsIn(entity, 'P577'),
    ...(series ? yearsIn(entity, 'P580') : [])];
  const year = years.length ? Math.min(...years) : null;
  const minutes = minutesOf(entity);
  const seasons = series ?
    statements(entity, 'P2437').map(amountOf).find((n) => n > 0) : null;
  const items = itemsFor(type);
  const fields = [
    ['Year', year == null ? '' : String(year)],
    ['Genres', named('P136')],
    ['Runtime', minutes ?
      `${minutes} minutes${series ? ' an episode' : ''}` : ''],
    ['Seasons', seasons ? String(rounded(seasons)) : ''],
    ...items.filter(([label]) => label !== 'Genres')
        .map(([label, prop]) => [label, named(prop)]),
  ];
  const article = entity?.sitelinks?.enwiki?.title;
  const name = [entity?.labels?.en?.value, entity?.labels?.mul?.value]
      .find((value) => typeof value === 'string' && value.trim());
  return {
    qid,
    kind: kindOf(entity),
    name: name ? name.trim().slice(0, NAME_CHARS) : null,
    article: typeof article === 'string' && article ? article : null,
    lead: typeof lead === 'string' ? lead : '',
    // The Wikipedia the lead is from, when it is not the English one.
    ...(typeof lang === 'string' && lang !== 'en' ? {lang} : {}),
    // An article there was, whose lead could not be asked for: [lifetime].
    ...(leadMissed && !lead ? {leadMissed: true} : {}),
    year,
    fields: fields.filter(([, v]) => v).map(([k, v]) => ({k, v})),
  };
}

/**
 * What the lead is called in the facts: `Summary`, and which Wikipedia it
 * is from when that is not the English one, so the reader knows the text
 * is in another language by design. Pure.
 */
function summaryLabel(lang) {
  if (typeof lang !== 'string' || !lang || lang === 'en') return 'Summary';
  if (!/^[a-z]{2,3}(-[a-z]{1,8}){0,2}$/.test(lang)) return 'Summary';
  const name = languageName(lang);
  return name ? `Summary (in ${name}, from the ${name} Wikipedia)` :
    `Summary (from the "${lang}" Wikipedia, in its language)`;
}

/**
 * The facts in [record] as the bench's `W` source writes them: the lead
 * as `Summary:`, then each field on a line. `''` when the record holds
 * neither. Pure.
 */
function factsText(record) {
  const fields = Array.isArray(record?.fields) ? record.fields : [];
  return [
    ...(record?.lead ? [`${summaryLabel(record.lang)}: ${record.lead}`] : []),
    ...fields.filter((f) => f?.k && f?.v).map((f) => `${f.k}: ${f.v}`),
  ].join('\n');
}

// --- Asking ----------------------------------------------------------------

/** How long a 429 says to wait, in ms; [unsaid] seconds when it does not. */
function waitIn(response, unsaid = LIMIT_SECONDS) {
  const said = Number.parseInt(response.headers?.get?.('retry-after'), 10);
  return (said > 0 ? said : unsaid) * 1000;
}

/** The failure of a 429 not waited out; `limitedFor` is its wait in ms. */
function limited(wait) {
  const refusal = new Refusal(503, 'Wikimedia busy');
  refusal.limitedFor = Math.min(wait, LIMIT_CAP_SECONDS * 1000);
  return refusal;
}

/**
 * One GET of [base] with [params], as JSON. A 429 waits as long as its
 * `Retry-After` says ([BUSY_SECONDS] when it says nothing) and asks
 * again, [TRIES] times in all and never past [deadline].
 *
 * With [post], the same request as a POST: [params] go in the body as a
 * form and not in the URL, for a request too long for one
 * (`wikipairs.js`).
 */
async function get(deps, base, params, deadline, post = false) {
  const form = new URLSearchParams(params).toString();
  const url = post ? base : `${base}?${form}`;
  const sent = post ? {
    method: 'POST',
    body: form,
    type: {'Content-Type': 'application/x-www-form-urlencoded'},
  } : null;
  for (let attempt = 1; ; attempt++) {
    const left = deadline - deps.now();
    if (left <= 0) throw new Refusal(504, 'Wikimedia too slow');
    let response;
    try {
      response = await deps.fetch(url, {
        ...(sent ? {method: sent.method, body: sent.body} : {}),
        headers: {
          'Accept': 'application/json',
          'User-Agent': userAgent(deps.env),
          ...(sent ? sent.type : {}),
        },
        signal: AbortSignal.timeout(Math.min(CALL_SECONDS * 1000, left)),
      });
    } catch (error) {
      // The error's name only, as everywhere else in these functions.
      throw new Refusal(502,
          `Wikimedia unreachable (${error?.name ?? 'error'})`);
    }
    if (response.status === 429 && attempt < TRIES) {
      const wait = waitIn(response, BUSY_SECONDS);
      if (deps.now() + wait >= deadline) {
        throw limited(waitIn(response));
      }
      await (deps.sleep ?? sleep)(wait);
      continue;
    }
    if (response.status === 429) throw limited(waitIn(response));
    if (!response.ok) {
      throw new Refusal(502, `Wikimedia answered ${response.status}`);
    }
    try {
      return await response.json();
    } catch (_) {
      throw new Refusal(502, 'Wikimedia answer not understood');
    }
  }
}

/** The Wikidata item whose IMDb id is [id], or `null`. */
async function qidOf(deps, id, deadline) {
  const answer = await get(deps, WIKIDATA, {
    action: 'query',
    list: 'search',
    srsearch: `haswbstatement:P345=${id}`,
    srnamespace: 0,
    format: 'json',
  }, deadline);
  const title = answer?.query?.search?.[0]?.title;
  return typeof title === 'string' && /^Q\d+$/.test(title) ? title : null;
}

/**
 * Item [qid]'s statements, its links to every Wikipedia and its name: the
 * English one, and the one Wikidata keeps for every language at once
 * (`mul`), which is where a name spelled the same everywhere is kept and
 * then often nowhere else (Heat, read 2026-12-15).
 */
async function entityOf(deps, qid, deadline) {
  const answer = await get(deps, WIKIDATA, {
    action: 'wbgetentities',
    ids: qid,
    props: 'claims|sitelinks|labels',
    languages: 'en|mul',
    format: 'json',
  }, deadline);
  return answer?.entities?.[qid] ?? {};
}

/** `{item: English name}` for [ids], fifty to a request. */
async function labelsOf(deps, ids, deadline) {
  const out = {};
  for (let i = 0; i < ids.length; i += 50) {
    if (i) await (deps.sleep ?? sleep)(GAP_MS);
    const answer = await get(deps, WIKIDATA, {
      action: 'wbgetentities',
      ids: ids.slice(i, i + 50).join('|'),
      props: 'labels',
      languages: 'en',
      format: 'json',
    }, deadline);
    for (const [qid, entity] of Object.entries(answer?.entities ?? {})) {
      const label = entity?.labels?.en?.value;
      if (typeof label === 'string' && label) out[qid] = label;
    }
  }
  return out;
}

/**
 * The lead of the article [title] in the Wikipedia written in [lang], cut
 * as the bench's.
 */
async function leadFor(deps, lang, title, deadline) {
  return leadOf(await get(deps, wikipedia(lang), {
    action: 'query',
    prop: 'extracts|pageprops',
    ppprop: 'disambiguation',
    exintro: 1,
    explaintext: 1,
    redirects: 1,
    titles: title,
    format: 'json',
    formatversion: 2,
  }, deadline));
}

/** The record for [type]/[id] from Wikidata and Wikipedia, or `null`. */
async function fetchRecord(deps, type, id, deadline) {
  const pause = () => (deps.sleep ?? sleep)(GAP_MS);
  const qid = await qidOf(deps, id, deadline);
  if (!qid) return null;
  await pause();
  const entity = await entityOf(deps, qid, deadline);
  const ids = wantedIds(type, entity);
  const article = entity?.sitelinks?.enwiki?.title;
  await pause();
  // The names and the lead come from two hosts, so they are asked for
  // together, the second a gap after the first.
  const english = typeof article === 'string' && article;
  const [labels, lead] = await Promise.all([
    labelsOf(deps, ids, deadline),
    english ? pause().then(() => leadFor(deps, 'en', article, deadline)) : '',
  ]);
  if (lead) return recordOf(type, qid, entity, labels, lead);
  // No English lead: the article in another language, which needs the
  // names first, since they say which language is the title's own.
  const original = itemIds(entity, 'P364').map((id) => labels[id])
      .filter(Boolean);
  const others = otherArticles(entity, original)
      .slice(0, english ? OTHER_TRIES - 1 : OTHER_TRIES);
  let missed = false;
  for (const other of others) {
    await pause();
    let found = '';
    try {
      found = await leadFor(deps, other.lang, other.title, deadline);
    } catch (error) {
      // A limit is the caller's with every Wikimedia host, and is
      // recorded as one. Any other failure is this article's alone, and
      // the statements already in hand are not thrown away with it.
      if (error?.limitedFor) throw error;
      missed = true;
    }
    if (found) return recordOf(type, qid, entity, labels, found, other.lang);
  }
  return recordOf(type, qid, entity, labels, '', 'en', missed);
}

/** How long a record fetched at [now] is kept, in ms. */
function lifetime(record, now) {
  if (!record) return UNKNOWN_DAYS * DAY;
  if (record.leadMissed) return LEAD_MISSED_DAYS * DAY;
  const thisYear = new Date(now).getUTCFullYear();
  const settled = Number.isInteger(record.year) && record.year < thisYear - 1;
  return (settled ? SETTLED_DAYS : RECENT_DAYS) * DAY;
}

/**
 * The record for [type]/[id], from the store while it is fresh and from
 * Wikidata and Wikipedia when it is not: `null` when Wikidata has no item
 * for the title. Throws a [Refusal] when they could not be asked and no
 * record is stored. An old record is served then; an old "no item" is
 * not, since by now there may be one, and a reader counts "no item" and
 * "could not ask" apart. [seconds] is how long the asking may take in all.
 *
 * [deps] is `{db, fetch, now, sleep}`: Firestore, `fetch`, `Date.now` and
 * a delay, each a parameter so a test can stand in for it.
 */
async function titleFor(deps, type, id, {seconds = SECONDS} = {}) {
  if (!TYPES.includes(type) || !ID.test(id)) {
    throw new Refusal(400, 'a Cinemeta movie or series id');
  }
  const {db, now} = deps;
  const ref = db.collection('wiki').doc(`${type}_${id}`);
  const limitRef = db.collection('wiki').doc(LIMIT_DOC);
  const [doc, limit] = await Promise.all([ref.get(), limitRef.get()]);
  const data = doc.exists ? doc.data() : null;
  const at = now();
  const stored = data && typeof data.fetchedAt === 'number' ? data : null;
  // A record kept before records held the item's name is fetched again,
  // as an old one is: a reader needs the name to settle a doubted kind.
  const whole = !stored?.record || 'name' in stored.record;
  if (stored && whole && at < stored.fetchedAt + lifetime(stored.record, at)) {
    return stored.record ?? null;
  }
  const until = limit.exists ? limit.data().until ?? 0 : 0;
  if (until > at || (data?.retryAt ?? 0) > at) {
    if (stored?.record) return stored.record;
    throw new Refusal(until > at ? 503 : 502, 'Wikimedia held back');
  }
  try {
    const record = await fetchRecord(deps, type, id, at + seconds * 1000);
    await ref.set({record, fetchedAt: at});
    return record;
  } catch (error) {
    if (error?.limitedFor) {
      // Every title's, not this one's: the limit is on the caller.
      await limitRef.set({until: now() + error.limitedFor}).catch(() => {});
    }
    await ref.set({
      ...(stored ? {record: stored.record, fetchedAt: stored.fetchedAt} : {}),
      retryAt: at + RETRY_MINUTES * 60 * 1000,
    }).catch(() => {});
    const message = error instanceof Refusal ? error.message :
      `Wikimedia failed (${error?.name ?? 'error'})`;
    console.warn(`wiki ${type} ${id}: ${message}`);
    if (stored?.record) return stored.record;
    throw error instanceof Refusal ? error : new Refusal(502, message);
  }
}

module.exports = {
  titleFor,
  fetchRecord,
  get,
  recordOf,
  factsText,
  otherArticles,
  languageName,
  leadLimit,
  LEAD_MISSED_DAYS,
  DENSE_LEAD_CHARS,
  UNSPACED_LEAD_CHARS,
  OTHER_WIKIS,
  OTHER_TRIES,
  kindOf,
  userAgentProblem,
  leadOf,
  sentencesUpto,
  wantedIds,
  Refusal,
  USER_AGENT,
  CONTACT_ENV,
  userAgent,
  SETTLED_DAYS,
  RECENT_DAYS,
  UNKNOWN_DAYS,
  RETRY_MINUTES,
  SECONDS,
  GAP_MS,
  TRIES,
  LEAD_CHARS,
  LIMIT_DOC,
  LIMIT_SECONDS,
  LIMIT_CAP_SECONDS,
};
