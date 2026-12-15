/**
 * "More like this", asked once per title for everybody.
 *
 * `GET /similar/{type}/{id}` -- a Cinemeta id (`tt…`) and `movie` or
 * `series` -- answers `{"titles": [{title, year, kind, why}, …]}`: what a
 * model suggests watching after that title. The first answer for a title is
 * the answer, for every install: it is stored in Firestore under the title,
 * and every later request is a read.
 *
 * **Why here and not in the app.** A key each viewer pasted into Settings
 * would mean nobody but the owner ever has one, and an answer paid for on
 * one device is paid for again on the next. Here the keys are the owner's,
 * held in Secret Manager, and a title costs one call however many devices
 * open it.
 *
 * **Why it is safe to leave open.** The request names a title by id and
 * nothing else. The question is built here, from Cinemeta's name for
 * that id and what Wikipedia and Wikidata say of it, so nobody can put
 * their own text through the key. Each title is asked about once, and
 * what a day can spend is counted: at most [FIRST_ASK_CAP] first asks
 * and [REASK_CAP] re-asks, about $3 at what [MODEL] costs an answer
 * ($0.0006), plus the fallback's few calls. A day past its cap answers
 * 503 for titles nobody has asked about yet, and still serves every
 * stored answer. The owner's budget cap at the provider is the backstop
 * past that.
 *
 * **Which ids are titles.** Cinemeta answers an episode's id, and a
 * series' id asked for as a film, with an entry that looks like a title.
 * So Cinemeta's entry must say the kind that was asked for, and one of
 * two must agree that the id is that title's: the entry's own `imdb_id`,
 * or the Wikidata item with that IMDb id being a film or a series as
 * asked. An item that is an episode or a season is refused whatever
 * Cinemeta says.
 *
 * An item of the other kind is refused too, with one exception. Cinemeta
 * lists a live special or a concert as a film where Wikidata calls it a
 * television series, and that is the same title under two words. So the
 * item's kind is passed over when Cinemeta's entry carries the id as its
 * own `imdb_id` and is called what the item is called ([sameTitle]). Both
 * are needed. Read on 2026-12-15, Cinemeta answered a series' id asked for
 * as a film with the series' own name and no `imdb_id` (Game of Thrones),
 * and another with the id as `imdb_id` under a film's name (Breaking Bad's
 * as "Mirror", 1975): neither is that film.
 *
 * **The question carries the title's facts.** A model told only the name
 * of a film it has never met answers about another film, the one the
 * name's words suggest (`tool/recommendations/README.md`, 2026-12-15:
 * the titles named average 0.5 out of 10, against about 6 with the facts
 * beside the name). So the question is the name and year, then what is
 * known about the title: a summary, its genres, runtime, country,
 * director, writers and cast. The model is told to use them only when it
 * does not know the title, which the bench found never worse than giving
 * them plainly. The facts are the lead of the title's English Wikipedia
 * article and its Wikidata statements (`wiki.js`, and [FACTS_FROM] for
 * why those). A title with an article only in another language is given
 * that one's lead, in that language, with [IN_ENGLISH]; the stored answer
 * says which (`factsLang`), so how often that happens can be counted. A
 * title they have nothing for is asked about by name alone.
 *
 * **Two models.** [MODEL] is asked at OpenAI. When that fails -- an error,
 * a refusal, an answer that is not the shape asked for, or its share of
 * the time gone with no answer -- a first ask goes to [FALLBACK_MODEL]
 * at Google with the same question, so a viewer still gets a row. That
 * answer is stored as the fallback's, which makes it another model's
 * answer, and so it is re-asked by itself (below).
 *
 * **One budget of time for a first ask.** Everything a first ask does is
 * inside it, counted from the request arriving: the claim in Firestore,
 * Cinemeta, the facts, [MODEL], the fallback and the write. The last
 * [FALLBACK_SECONDS] are the fallback's, so [MODEL] has what is left
 * before them once Cinemeta and the facts have answered: slow facts
 * shorten the model's wait, never the viewer's.
 *
 * **The caller says how long it waits.** `?wait=30` is a caller that
 * gives up after thirty seconds (`similarBudget` in the app), and its
 * budget is that less [WAIT_MARGIN_SECONDS] for the road ([askSeconds]).
 * A caller that says nothing has [ASK_SECONDS]: the app's releases up to
 * 0.1.40 wait twenty seconds and say nothing. Measured on the day this
 * was deployed, [MODEL] ran out of the twelve seconds that left it in 4
 * of 18 first asks, and its answers that did land took up to 11.7. A
 * wait only ever lengthens the budget, and no further than
 * [WAIT_MAX_SECONDS]: a short one would be a way to make [MODEL] give up
 * and the fallback answer, which is two answers paid for where one was
 * asked. Nothing else about the request changes with it. It is not part
 * of what is stored or of the name it is stored under.
 *
 * **A caller that hangs up does not stop the ask.** The handler does not
 * listen for the connection closing, so the answer is still written and
 * the next request for the title reads it. That relies on the platform
 * leaving the instance its CPU until the handler has answered.
 *
 * **There is no "ask again".** A re-ask anybody could send would re-bill
 * any title without end, and would replace the answer for everybody
 * because one viewer disliked it.
 *
 * **A stored answer that is not the current one is re-asked, slowly, by
 * itself.** Every stored answer names the model that gave it and the
 * [QUESTION_VERSION] it answered. One from another model or to an earlier
 * question is still an answer: a read serves it at once -- the viewer
 * never waits on a switch -- and puts the title on a queue (a
 * `similarRevalidate` document per title), and that is all the request
 * does. The re-asking is [revalidatePass]'s, run by a scheduled function
 * every [REVALIDATE_MINUTES] minutes: it takes up to [REVALIDATE_BATCH]
 * queued titles, claims each exactly as a first ask does, asks [MODEL]
 * (and only it: a pass that cannot reach it keeps what is stored) and
 * replaces the document when the answer lands. Not after the response,
 * because on Cloud Functions 2nd gen work left running once a response is
 * flushed runs with its CPU throttled and can be stopped at any moment --
 * no place for a model call. A re-ask that fails leaves the stored answer
 * where it was and the title on the queue for the next pass,
 * [REVALIDATE_TRIES] times. At most [REASK_CAP] re-asks a day are spent
 * this way (a counter document per day in `similarReasks`), so a switch
 * costs a trickle through the titles people open rather than every title
 * at once; past the cap, the queue waits for the next day. Switching the
 * model or the question is therefore: change [MODEL] or the wording and
 * [QUESTION_VERSION], deploy, done.
 *
 * **A title answered with no description is looked up again later.** A
 * title new to the catalogues can have a name and little else, and its
 * answer is then a guess from the name. Two things can be behind that,
 * and they are counted apart. Wikidata had nothing for the title: the
 * answer goes stale after [FACTLESS_DAYS], [FACTLESS_TRIES] times, and
 * then stands. Or Wikimedia could not be reached, which says nothing
 * about the title: the answer goes stale after [FACTS_FAILED_HOURS],
 * then twice that, up to [FACTS_FAILED_CAP_DAYS] days apart, for as long
 * as it has no description. A stale one takes the same queue, and there
 * the facts are looked for first: the model is asked again only when
 * there are facts to give it, since asking it the same question by name
 * would buy the same guess.
 *
 * **An answer built from a new title's facts is asked once more.** After
 * [REFRESH_DAYS] days the article has grown, an English one may have been
 * written where there was only another language's, and the model may
 * have met the film. Only titles from this year or the last when answered, so a
 * few thousand answers a year at most, a few dollars.
 *
 * The question's wording is measured in `tool/recommendations/`. An answer
 * of another shape, which an old answer could not be served as, would need
 * a new [STORE]: that is the one change that drops what is stored.
 */

/**
 * Bump when the question changes. Answers to an earlier question are
 * served and re-asked through the queue, as another model's are.
 *
 * 2 (2026-12): the title's facts beside its name, and GPT-6 Luna.
 * No answer to version 2 was stored before the facts came from Wikipedia
 * and Wikidata, so that change took no number of its own.
 */
const QUESTION_VERSION = 2;

/**
 * The prefix of every stored answer's document id. It was the question
 * version once, and stays `v1` so that the answers stored then are still
 * found. Change it only for an answer of another shape.
 */
const STORE = 'v1';

const MODEL = 'gpt-6-luna';
const OPENAI = 'https://api.openai.com/v1/responses';

/** Asked when [MODEL] cannot be: the model this function used before. */
const FALLBACK_MODEL = 'gemini-3.1-flash-lite';
const GEMINI =
  'https://generativelanguage.googleapis.com/v1beta/models/' +
  `${FALLBACK_MODEL}:generateContent`;

/**
 * How long a first ask may take in all, from the request arriving to its
 * answer written, for a caller that does not say how long it waits. The
 * app's releases up to 0.1.40 are that caller: they give up after twenty
 * seconds, and the rest is the road there and back.
 */
const ASK_SECONDS = 18;

/**
 * The query parameter a caller says its wait in, in whole seconds, the
 * longest wait taken at its word, and what of a wait is the road's
 * ([askSeconds]).
 */
const WAIT_PARAM = 'wait';
const WAIT_MAX_SECONDS = 35;
const WAIT_MARGIN_SECONDS = 2;

/**
 * How long the function may run, which `index.js` sets. Longer than any
 * first ask, the wait on another's claim included.
 */
const REQUEST_SECONDS = 60;

/**
 * The end of a first ask's budget kept for [FALLBACK_MODEL], which answers
 * in two or three seconds, and after it for writing the answer down.
 * [MODEL] is given up on when only these are left, so its wait is the
 * budget less both, less what Cinemeta and the facts took. Of
 * [ASK_SECONDS] that is 13.5 seconds when they took none and about 12 as
 * a rule. Of a thirty-second wait's budget it is 23.5 and about 22. Its
 * median answer is 7.5.
 */
const FALLBACK_SECONDS = 4;
const STORE_SECONDS = 0.5;

/** A model is not asked with less than this left to answer in. */
const MODEL_MIN_SECONDS = 1;

/** How long Cinemeta may take to name the title. */
const CINEMETA_SECONDS = 4;

/**
 * The scheduled pass: how long one title may take in all, and how long
 * the pass may run. [REVALIDATE_BATCH] titles of [TITLE_SECONDS] are 448
 * seconds, and a pass starts no title it could not finish inside
 * [PASS_SECONDS], which leaves a minute of the function's nine
 * (`index.js`) for Firestore and for being wrong.
 */
const TITLE_SECONDS = 32;
const PASS_SECONDS = 480;

/**
 * The most a model may write, reasoning included. [MODEL]'s answers took
 * 571 to 1667 tokens when measured (2026-12-15, 39 answers, median 877),
 * most of it reasoning. An answer cut off here is a failed one.
 */
const OUTPUT_TOKENS = 4000;

/**
 * Where the facts in the question come from, in the order tried: the
 * names of entries in [SOURCES].
 *
 * `wiki` is the lead of the title's English Wikipedia article, or of
 * another language's when there is no English one, with its Wikidata
 * statements (`wiki.js`). The bench measured it against TMDB's
 * facts and found no loss (`tool/recommendations/README.md`, 2026-12-15).
 *
 * **Two sources that must not be put here.** TMDB's API terms (1.C, last
 * updated 2023-10-20, read 2026-12-15) forbid using TMDB content "in
 * connection with, including for training, a machine learning (ML) or
 * artificial intelligence (AI) based Application". Cinemeta's description
 * of a title is often TMDB's overview word for word, so it is the same
 * content by another road.
 */
const FACTS_FROM = ['wiki'];

/**
 * How long the facts may take in a request, and in the scheduled pass,
 * which nobody is waiting on. Past that the title is asked about by name.
 */
const FACTS_SECONDS = 4;
const FACTS_PASS_SECONDS = 8;

/**
 * How long an answer stands when the source had nothing for the title,
 * and how many times that is found before the answer stands for good.
 */
const FACTLESS_DAYS = 14;
const FACTLESS_TRIES = 3;

/**
 * How long an answer stands when the facts could not be fetched: the
 * source was down, slow or limiting, which says nothing about the title.
 * Doubled for each failure in a row, up to [FACTS_FAILED_CAP_DAYS] days,
 * and never given up on.
 */
const FACTS_FAILED_HOURS = 24;
const FACTS_FAILED_CAP_DAYS = 14;

/**
 * How long after an answer built from a new title's facts it is asked
 * once more.
 */
const REFRESH_DAYS = 90;

/**
 * The most first asks in one UTC day (a counter document per day in
 * `similarAsks`): about $1.80 of [MODEL]. Counted when the model is about
 * to be asked, so an id that is no title costs nothing here.
 */
const FIRST_ASK_CAP = 3000;

const wiki = require('./wiki');

const CINEMETA = 'https://v3-cinemeta.strem.io/meta';
const COUNT = 10;

/**
 * The most background re-asks in one UTC day. Two thousand answers from
 * [MODEL] are about $1.20; the most-opened titles are the ones read first,
 * so they are the ones re-asked first.
 */
const REASK_CAP = 2000;

/**
 * How often the queue is worked ([revalidatePass], `exports.similarRevalidate`
 * in `index.js`), and how many titles a pass takes. 144 passes of 14 is
 * 2016 a day, so the batch alone almost keeps [REASK_CAP]; the counter is
 * what holds it exactly.
 */
const REVALIDATE_MINUTES = 10;
const REVALIDATE_BATCH = 14;

/** How many passes a title that keeps failing stays queued for. */
const REVALIDATE_TRIES = 3;

/** How long a claim on a title keeps a second request from asking too. */
const CLAIM_SECONDS = 60;

const TYPES = {movie: 'film', series: 'series'};
const ID = /^tt\d{1,12}$/;

/**
 * How long a first ask may take for a caller whose `wait` parameter is
 * [wait]: that many seconds less [WAIT_MARGIN_SECONDS], never under
 * [ASK_SECONDS] and never for a wait past [WAIT_MAX_SECONDS]. Anything
 * but one run of digits is a caller that said nothing. Pure.
 */
function askSeconds(wait) {
  if (typeof wait !== 'string' || !/^\d{1,3}$/.test(wait)) return ASK_SECONDS;
  const said = Math.min(Number(wait), WAIT_MAX_SECONDS);
  return Math.max(ASK_SECONDS, said - WAIT_MARGIN_SECONDS);
}

const SYSTEM =
  'You recommend films and television. Real, released titles only. ' +
  'JSON only.';

const ANSWER_SHAPE =
  'Answer JSON only: {"titles":[{"title":"","year":0,' +
  '"kind":"film|series","why":"under 12 words"}]}.';

/** The sentence before the facts, as the bench's level T2a has it. */
const IF_UNKNOWN = {
  film: 'If you know this film, answer from what you know of it and ignore ' +
    'the notes below. If you do not, use them.',
  series: 'If you know this series, answer from what you know of it and ' +
    'ignore the notes below. If you do not, use them.',
};

/**
 * What follows [IF_UNKNOWN] when the notes' summary is not in English
 * (`wiki.js` takes another Wikipedia's when the English one has no
 * article). Without it the answer drifts into the summary's language:
 * asked about two films with Spanish summaries, the model gave three and
 * seven of ten titles by their Spanish names, and none with this
 * (2026-12-15).
 */
const IN_ENGLISH = 'Part of the notes is not in English; answer in English ' +
  'all the same, each title by its English name.';

/**
 * The question about [subject], a film or a series ([about]). The first
 * paragraph is unchanged from what `tool/recommendations/` measured; with
 * [facts], they follow it as the bench's T2a does (`told_prompt` in
 * `blind_bench.py`), word for word for a film.
 */
function question(subject, about, facts, lang = null) {
  const notes = facts ?
    `\n\n${IF_UNKNOWN[about] ?? IF_UNKNOWN.film}` +
      (lang ? ` ${IN_ENGLISH}` : '') +
      `\n\nWhat is known about it:\n${facts}` :
    '';
  if (about === 'series') {
    return `Name ${COUNT} television series or films to watch next for ` +
      `someone who loved ${subject}. ` +
      'Prefer series that *feel* like it -- the same register, pace and ' +
      'texture -- over series that merely share its premise; a film that ' +
      'genuinely fits belongs in the answer too. ' +
      `${ANSWER_SHAPE} ` +
      'Real, released titles only; do not include the series itself.' +
      notes;
  }
  return `Name ${COUNT} films or television series to watch next for ` +
    `someone who loved ${subject}. ` +
    'Prefer films that *feel* like it -- the same register, pace and ' +
    'texture -- over films that merely share its premise. ' +
    `${ANSWER_SHAPE} ` +
    'Real, released titles only; do not include the film itself.' +
    notes;
}

/** The answer's shape as JSON Schema, which OpenAI holds the model to. */
const ANSWER_SCHEMA = {
  type: 'object',
  properties: {
    titles: {
      type: 'array',
      items: {
        type: 'object',
        properties: {
          title: {type: 'string'},
          year: {type: 'integer'},
          kind: {type: 'string', enum: ['film', 'series']},
          why: {type: 'string'},
        },
        required: ['title', 'year', 'kind', 'why'],
        additionalProperties: false,
      },
    },
  },
  required: ['titles'],
  additionalProperties: false,
};

/**
 * The request to OpenAI's Responses API. Structured output
 * (`text.format`, a strict JSON schema) as its guide gives it
 * (https://developers.openai.com/api/docs/guides/structured-outputs, read
 * 2026-12-15). No sampling parameters, as for Gemini. `store: false`:
 * nothing here needs OpenAI to keep the exchange.
 */
function openaiBody(text) {
  return {
    model: MODEL,
    instructions: SYSTEM,
    input: text,
    store: false,
    // Reasoning counts toward it, and the effort is left as it is.
    max_output_tokens: OUTPUT_TOKENS,
    text: {
      format: {
        type: 'json_schema',
        name: 'similar_titles',
        strict: true,
        schema: ANSWER_SCHEMA,
      },
    },
  };
}

/** The request to Gemini, for the fallback. */
function body(text) {
  return {
    system_instruction: {parts: [{text: SYSTEM}]},
    contents: [{parts: [{text}]}],
    // No sampling parameters: Gemini ignores them since 3.6 Flash, so the
    // model's own defaults apply.
    generationConfig: {
      maxOutputTokens: OUTPUT_TOKENS,
      responseMimeType: 'application/json',
      responseSchema: {
        type: 'OBJECT',
        properties: {
          titles: {
            type: 'ARRAY',
            items: {
              type: 'OBJECT',
              properties: {
                title: {type: 'STRING'},
                year: {type: 'INTEGER'},
                kind: {type: 'STRING'},
                why: {type: 'STRING'},
              },
              required: ['title', 'year', 'kind', 'why'],
            },
          },
        },
        required: ['titles'],
      },
    },
  };
}

class Refusal extends Error {
  constructor(status, message) {
    super(message);
    this.status = status;
  }
}

/** A signal that aborts a request after [seconds]. */
function within(deps, seconds) {
  const ms = Math.max(1, Math.round(seconds * 1000));
  return deps.signal ? deps.signal(ms) : AbortSignal.timeout(ms);
}

/**
 * Cinemeta's entry for [id] as a [type], or a [Refusal]: 404 when
 * Cinemeta has no such title or has it as another kind, 502 when it could
 * not be asked in [seconds].
 */
async function metaOf(deps, type, id, seconds) {
  if (seconds <= 0) throw new Refusal(502, 'catalogue too slow');
  let meta;
  try {
    const response = await deps.fetch(`${CINEMETA}/${type}/${id}.json`,
        {signal: within(deps, seconds)});
    if (response.status === 404) throw new Refusal(404, 'no such title');
    if (!response.ok) throw new Refusal(502, 'catalogue unreachable');
    meta = (await response.json()).meta;
  } catch (error) {
    if (error instanceof Refusal) throw error;
    throw new Refusal(502, 'catalogue unreachable');
  }
  if (!meta || typeof meta.name !== 'string' || !meta.name.trim()) {
    throw new Refusal(404, 'no such title');
  }
  if (meta.type != null && meta.type !== type) {
    throw new Refusal(404, 'no such title');
  }
  if (meta.imdb_id != null && meta.imdb_id !== id) {
    throw new Refusal(404, 'no such title');
  }
  return meta;
}

/** `Avalon (2001)`: the name Cinemeta has for the title, and its year. */
function subjectIn(meta) {
  const year = /\d{4}/.exec(String(meta.releaseInfo ?? meta.year ?? ''));
  return year ? `${meta.name.trim()} (${year[0]})` : meta.name.trim();
}

/**
 * The sources a question's facts can come from, by the name [FACTS_FROM]
 * and a stored answer know each by. Each answers `{text, kind, names,
 * year}` about [type]/[id]: the facts as text, `''` when it has none;
 * which kind of title the source says the id is (`'movie'`, `'series'`,
 * `'episode'`) when it says, and what it calls that title; and the
 * title's year when it knows. It throws when it
 * could not be asked. [seconds] is how long it may take.
 *
 * This is the one place another source goes: a web search for the titles
 * neither Wikipedia nor Wikidata describes would be an entry here and a
 * name in [FACTS_FROM] after `wiki`.
 */
const SOURCES = {
  wiki: async (deps, type, id, seconds) => {
    const record = await wiki.titleFor(deps, type, id, {seconds});
    return {
      text: wiki.factsText(record),
      kind: record?.kind ?? null,
      // What the item is called, for [sameTitle].
      names: [record?.name, record?.article]
          .filter((name) => typeof name === 'string' && name),
      year: record?.year ?? null,
      // Which Wikipedia the lead is from, when not the English one.
      lang: record?.lead && record?.lang ? record.lang : null,
    };
  },
};

/**
 * The facts for the question about [type]/[id]: `{text, from, kind,
 * year}`, from the first of [sources] that describes the title. `from` is
 * that source's name. With none, `{text: '', from: false}`: the title is
 * asked about by name alone, and `failed` says a source could not be
 * asked, or that there was no time to ask one. `kind` is the first any
 * source gave, and `names` what that source calls the title. A source
 * that fails is passed over; it logs its own failure.
 */
async function factsFor(deps, type, id, seconds, sources = FACTS_FROM) {
  let failed = false;
  let kind = null;
  let names = [];
  const until = deps.now() + seconds * 1000;
  for (const source of sources) {
    if (!Object.hasOwn(SOURCES, source)) continue;
    const left = (until - deps.now()) / 1000;
    if (left <= 0) {
      failed = true;
      break;
    }
    try {
      const found = await SOURCES[source](deps, type, id, left);
      if (kind == null && found.kind) {
        kind = found.kind;
        names = found.names ?? [];
      }
      if (found.text) {
        return {
          text: found.text, from: source, kind, names,
          year: found.year ?? null,
          ...(found.lang ? {lang: found.lang} : {}),
        };
      }
    } catch (_) {
      failed = true;
    }
  }
  return {text: '', from: false, kind, names,
    ...(failed ? {failed: true} : {})};
}

/**
 * [name] as two sources' spellings of one title are compared: without a
 * closing bracket, which a Wikipedia article's name ends in to tell it
 * from its namesakes, and then its letters and digits alone, in lower
 * case.
 */
function plainName(name) {
  if (typeof name !== 'string') return '';
  return name.replace(/\s*\([^()]*\)\s*$/, '').normalize('NFKD')
      .toLowerCase().replace(/[^\p{L}\p{N}]/gu, '');
}

/** Whether [name] is, letter for letter, one of [names]. Pure. */
function sameTitle(name, names) {
  const plain = plainName(name);
  return plain !== '' && (Array.isArray(names) ? names : [])
      .some((other) => plainName(other) === plain);
}

/** The longest title and reason kept: longer is not what was asked for. */
const TITLE_CHARS = 150;
const WHY_CHARS = 200;

/**
 * What no title or reason has, and text put there to be shown or followed
 * would: a web or email address, markup, a control character.
 */
const NOT_PROSE = new RegExp([
  ':\\/\\/', '\\bwww\\.', '[\\w.+-]+@[\\w-]+\\.[\\w-]+',
  '[<>`]', '\\]\\(', '[\\u0000-\\u001f\\u007f]',
].join('|'), 'i');

/** [text] trimmed when it is prose of at most [limit] characters. */
function prose(text, limit) {
  if (typeof text !== 'string') return null;
  const trimmed = text.trim();
  if (!trimmed || trimmed.length > limit || NOT_PROSE.test(trimmed)) {
    return null;
  }
  return trimmed;
}

/** `film`, `series`, or `null` for anything else a model called a kind. */
function kindIn(kind) {
  const said = typeof kind === 'string' ? kind.trim().toLowerCase() : '';
  if (said === 'film' || said === 'movie') return 'film';
  if (said === 'series' || said === 'tv series' || said === 'tv') {
    return 'series';
  }
  return null;
}

/**
 * Only the fields the app reads, and only well-formed ones: at most
 * [COUNT] entries, each with a title that is prose (an entry without one
 * is dropped), a plausible year or none, a kind the app knows or none,
 * and a reason that is prose or none.
 */
function titlesFrom(text) {
  if (typeof text !== 'string' || !text) throw new Refusal(502, 'no answer');
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch (_) {
    throw new Refusal(502, 'answer not understood');
  }
  const titles = Array.isArray(parsed?.titles) ? parsed.titles : [];
  return titles
      .filter((t) => t && prose(t.title, TITLE_CHARS))
      .slice(0, COUNT)
      .map((t) => ({
        title: prose(t.title, TITLE_CHARS),
        year: Number.isInteger(t.year) && t.year >= 1870 && t.year <= 2100 ?
          t.year : null,
        kind: kindIn(t.kind),
        why: prose(t.why, WHY_CHARS),
      }));
}

/** The titles in a Gemini answer. */
function titlesIn(answer) {
  return titlesFrom(answer?.candidates?.[0]?.content?.parts?.[0]?.text);
}

/**
 * The titles in an answer from OpenAI's Responses API.
 *
 * `output` holds reasoning items and one or more messages. A message can
 * be labelled with a `phase`: `final_answer`, or `commentary` for what
 * the model says on the way (the API reference's `ResponseOutputMessage`,
 * read 2026-12-15; the field is optional). So the answer is the message
 * labelled final when one is, and otherwise each message is tried by
 * itself, the last first, until one holds a list. Two messages are never
 * read as one text: joined, they are not JSON.
 *
 * A refusal, an incomplete answer (the output cap, [OUTPUT_TOKENS], ends
 * one that way) and an empty list are failures: the fallback is asked.
 */
function titlesInOpenai(answer) {
  if (answer?.status && answer.status !== 'completed') {
    throw new Refusal(502, `model answer ${String(answer.status).slice(0, 20)}`);
  }
  const messages = (Array.isArray(answer?.output) ? answer.output : [])
      .filter((item) => item?.type === 'message');
  const finals = messages.filter((item) => item.phase === 'final_answer');
  let failure = new Refusal(502, 'no answer');
  for (const message of (finals.length ? finals : messages).reverse()) {
    const parts = Array.isArray(message.content) ? message.content : [];
    if (parts.some((part) => part?.type === 'refusal')) {
      failure = new Refusal(502, 'model refused');
      continue;
    }
    try {
      const titles = titlesFrom(parts
          .filter((part) => part?.type === 'output_text')
          .map((part) => part.text ?? '')
          .join(''));
      if (titles.length) return titles;
      failure = new Refusal(502, 'model named nothing');
    } catch (error) {
      failure = error;
    }
  }
  throw failure;
}

/**
 * POSTs [payload] to a model at [url], giving it [seconds]; the decoded
 * answer or a [Refusal].
 */
async function post(deps, url, headers, payload, seconds) {
  if (!(seconds >= MODEL_MIN_SECONDS)) {
    throw new Refusal(502, 'no time left for the model');
  }
  let response;
  try {
    response = await deps.fetch(url, {
      method: 'POST',
      headers: {'Content-Type': 'application/json', ...headers},
      body: JSON.stringify(payload),
      signal: within(deps, seconds),
    });
  } catch (error) {
    // The error's name only: its message or cause can carry the request.
    throw new Refusal(502, `model unreachable (${error?.name ?? 'error'})`);
  }
  if (!response.ok) {
    // The status and nothing else: a body can quote the request back.
    throw new Refusal(502, `model answered ${response.status}`);
  }
  try {
    return await response.json();
  } catch (_) {
    throw new Refusal(502, 'answer not understood');
  }
}

async function askOpenai(deps, key, text, seconds) {
  if (!key) throw new Refusal(502, 'no key for the model');
  return titlesInOpenai(await post(deps, OPENAI,
      {Authorization: `Bearer ${key}`}, openaiBody(text), seconds));
}

async function askGemini(deps, key, text, seconds) {
  if (!key) throw new Refusal(502, 'no key for the fallback');
  return titlesIn(await post(deps, GEMINI, {'x-goog-api-key': key},
      body(text), seconds));
}

/**
 * The answer about [type]/[id], all of it before [deadline] (ms):
 * Cinemeta's name for the title, then the facts -- only once Cinemeta has
 * the title, so an id that is none costs Wikimedia nothing -- then the
 * question to [MODEL], and to [FALLBACK_MODEL] when that fails and
 * [fallback] allows it. [keys] is `{openai, gemini}`. [factsSeconds] is
 * the most the facts may take. [sources] is where they may come from,
 * [FACTS_FROM] unless a bench says other.
 *
 * [spend], when given, is awaited once just before a model is first
 * asked: where a caller counts the ask, and refuses it by throwing.
 *
 * With [onlyWithFacts], a title there are no facts for is not asked
 * about: the answer is `{unchanged: true}`, with `factsFailed` as below.
 *
 * Answers `{titles, model, facts}`: who answered, and where the question's
 * description of the title came from (`false` for none, and then
 * `factsFailed` when that was a failure to fetch). `recent` marks a title
 * from this year or the last that was described.
 *
 * Refuses (404, `notATitle`) an id a source says is an episode or a
 * season, one it says is the other kind unless Cinemeta's entry is the
 * id's own and is called the same, and an id nothing confirms as the
 * title's: see "Which ids are titles" in the header.
 */
async function askAbout(deps, keys, type, id, {deadline, fallback,
  factsSeconds = FACTS_SECONDS, sources = FACTS_FROM, spend,
  onlyWithFacts = false}) {
  const left = () => (deadline - deps.now()) / 1000;
  const forModels = (fallback ? FALLBACK_SECONDS : 0) + STORE_SECONDS;
  const meta = await metaOf(deps, type, id,
      Math.min(CINEMETA_SECONDS, left()));
  const facts = await factsFor(deps, type, id,
      Math.min(factsSeconds, left() - forModels - MODEL_MIN_SECONDS), sources);
  const vouched = meta.imdb_id === id;
  const otherKind = Boolean(facts.kind) && facts.kind !== type;
  if (facts.kind === 'episode' ||
      (otherKind && !(vouched && sameTitle(meta.name, facts.names)))) {
    throw notATitle(404, 'not a film or a series');
  }
  if (!vouched && facts.kind !== type) {
    // Nothing says the id is this title's. A source that could not be
    // asked may yet say so: that is a failure and not an answer.
    if (facts.failed) throw new Refusal(503, 'title not confirmed yet');
    throw notATitle(404, 'no such title');
  }
  const about = {
    facts: facts.from,
    ...(facts.from && facts.lang ? {factsLang: facts.lang} : {}),
    ...(facts.failed ? {factsFailed: true} : {}),
    ...(facts.from && isRecent(facts.year, deps.now()) ? {recent: true} : {}),
  };
  if (onlyWithFacts && !facts.text) return {unchanged: true, ...about};
  const text = question(subjectIn(meta), TYPES[type], facts.text,
      facts.lang ?? null);
  if (spend) await spend();
  try {
    const titles = await askOpenai(deps, keys.openai, text,
        left() - forModels);
    return {titles, model: MODEL, ...about};
  } catch (error) {
    if (!fallback || !keys.gemini) throw error;
    console.warn(`similar ${type} ${id}: ${MODEL} failed (${error.message}), ` +
      `asking ${FALLBACK_MODEL}`);
    const titles = await askGemini(deps, keys.gemini, text,
        left() - STORE_SECONDS);
    return {titles, model: FALLBACK_MODEL, ...about};
  }
}

/** A [Refusal] that says the id is not a film's or a series'. */
function notATitle(status, message) {
  const refusal = new Refusal(status, message);
  refusal.notATitle = true;
  return refusal;
}

/**
 * Whether a title of [year] is from this year or the last; one with no
 * year is.
 */
function isRecent(year, now) {
  return !Number.isInteger(year) ||
    year >= new Date(now).getUTCFullYear() - 1;
}

/**
 * What a document says of an answer given with no description. [prior] is
 * `{tries, failures}` from the document it replaces. `factTries` counts
 * the times the source had nothing for the title, and `factFailures` the
 * times in a row it could not be asked: two counts, because the first
 * ends in giving up and the second never does. [counts] is whether this
 * ask was made to look for the facts again; one made for another reason
 * (a new model, a new question) carries the counts over and adds nothing.
 */
function factState(answer, prior = {}, counts = true) {
  if (answer.facts) return {};
  const step = counts ? 1 : 0;
  if (answer.factsFailed) {
    return {
      factTries: prior.tries ?? 0,
      factsFailed: true,
      factFailures: Math.max(1, (prior.failures ?? 0) + step),
    };
  }
  return {factTries: Math.max(1, (prior.tries ?? 0) + step)};
}

/**
 * The document an answer is written as. [prior] and [counts] are
 * [factState]'s; `prior.refreshed` says the title has had its one re-ask
 * after [REFRESH_DAYS].
 */
function answered(answer, now, prior = {}, counts = true) {
  return {
    status: 'ready',
    titles: answer.titles,
    model: answer.model,
    version: QUESTION_VERSION,
    // A name in [SOURCES], or false: the title was asked about by name.
    facts: answer.facts,
    // The Wikipedia its lead was from, when not the English one.
    ...(answer.facts && answer.factsLang ?
      {factsLang: answer.factsLang} : {}),
    ...factState(answer, prior, counts),
    ...(answer.facts && answer.recent ? {recent: true} : {}),
    ...(answer.facts && prior.refreshed ? {refreshed: true} : {}),
    answeredAt: new Date(now),
  };
}

const HOUR = 60 * 60 * 1000;

/** How long an answer stands after [failures] failed fetches in a row. */
function failedWait(failures) {
  const doubled = FACTS_FAILED_HOURS * 2 ** Math.min(failures - 1, 20);
  return Math.min(doubled, FACTS_FAILED_CAP_DAYS * 24) * HOUR;
}

/** Whether a stored answer is [MODEL]'s to today's question. */
function isOurs(data) {
  return data.model === MODEL && data.version === QUESTION_VERSION;
}

/** Whether [data], described and ours, is due its one re-ask. */
function refreshDue(data, now) {
  return Boolean(data.facts) && data.recent === true && !data.refreshed &&
    now - millisOf(data.answeredAt) >= REFRESH_DAYS * 24 * HOUR;
}

/**
 * Whether a stored answer is the one [MODEL] gives to today's question.
 * One that is not is still served, and re-asked through the queue. An
 * answer given with no description counts as current for
 * [FACTLESS_DAYS], then not, [FACTLESS_TRIES] times; when its facts could
 * not be fetched, for [failedWait], without end. One built from a new
 * title's facts is current until [REFRESH_DAYS], once.
 */
function isCurrent(data, now) {
  if (!isOurs(data)) return false;
  if (data.facts !== false) return !refreshDue(data, now);
  const since = now - millisOf(data.factsAskedAt ?? data.answeredAt);
  if (data.factsFailed) return since < failedWait(data.factFailures ?? 1);
  if ((data.factTries ?? 1) >= FACTLESS_TRIES) return true;
  return since < FACTLESS_DAYS * 24 * HOUR;
}

/**
 * Counts one against [cap] in the counter document [ref], in a
 * transaction; `false`, and nothing counted, when the cap is spent.
 */
async function spendOne(db, ref, cap) {
  return db.runTransaction(async (tx) => {
    const doc = await tx.get(ref);
    const n = doc.exists ? doc.data().n ?? 0 : 0;
    if (n >= cap) return false;
    tx.set(ref, {n: n + 1});
    return true;
  });
}

/** The UTC day of [now], as the counters are named. */
const dayOf = (now) => new Date(now).toISOString().slice(0, 10);

/**
 * A stored instant in milliseconds: a Firestore Timestamp, a Date, a
 * number, or 0.
 */
function millisOf(value) {
  if (typeof value === 'number') return value;
  if (value instanceof Date) return value.getTime();
  return value?.toMillis?.() ?? 0;
}

const sleep = (ms) => new Promise((resolve) => setTimeout(resolve, ms));

/**
 * The stored answer for [type]/[id], asking the model first when there is
 * none. A title being asked about by another request right now is waited
 * for rather than asked again: two devices opening a new title at once pay
 * for one call.
 *
 * A first ask has [seconds] from here ([askSeconds]), the wait on
 * another's claim included, and is refused (503, `retryAfter`) once the
 * day's [FIRST_ASK_CAP] is spent.
 *
 * Answers `{titles, model, version, stale}`: the list, who gave it and to
 * which question. `stale` is an answer that is not
 * [MODEL]'s to today's question ([isCurrent]), which this read has put on
 * the re-ask queue unless it was already there.
 *
 * [keys] is `{openai, gemini}`. [deps] is `{db, fetch, now, sleep}`:
 * Firestore, `fetch`, `Date.now` and a delay, each a parameter so a test
 * can stand in for it.
 */
async function answerFor(deps, keys, type, id, {seconds = ASK_SECONDS} = {}) {
  const {db, now} = deps;
  const ref = db.collection('similar').doc(docId(type, id));
  // Everything below is inside this, the claim included.
  const deadline = now() + seconds * 1000;
  for (;;) {
    const claimed = await db.runTransaction(async (tx) => {
      const at = now();
      const queued = db.collection('similarRevalidate').doc(docId(type, id));
      // Every read before any write, as Firestore's transactions require.
      const doc = await tx.get(ref);
      const data = doc.exists ? doc.data() : null;
      if (data?.status === 'ready') {
        const answer = {titles: data.titles, model: data.model ?? null,
          version: data.version ?? 1};
        if (isCurrent(data, at)) return {...answer, stale: false};
        // Not the current answer: served, and queued for the scheduled
        // pass once -- a read of a title already queued writes nothing.
        const mark = await tx.get(queued);
        if (!mark.exists) tx.set(queued, {type, id, markedAt: at, tries: 0});
        return {...answer, stale: true};
      }
      if (data?.status === 'pending' &&
          at - millisOf(data.claimedAt) < CLAIM_SECONDS * 1000) {
        return {wait: true};
      }
      tx.set(ref, {status: 'pending', claimedAt: at});
      return {claimed: true};
    });
    if (claimed.titles) return claimed;
    if (claimed.claimed) break;
    if (now() > deadline) throw new Refusal(503, 'still being asked');
    await (deps.sleep ?? sleep)(1000);
  }
  try {
    const answer = await askAbout(deps, keys, type, id, {
      fallback: true,
      deadline,
      spend: async () => {
        const counter = db.collection('similarAsks').doc(dayOf(now()));
        if (await spendOne(db, counter, deps.firstAskCap ?? FIRST_ASK_CAP)) {
          return;
        }
        const refusal = new Refusal(503, 'asked enough today');
        // Until the next UTC day, when the count starts again.
        refusal.retryAfter = Math.ceil((86400000 - now() % 86400000) / 1000);
        throw refusal;
      },
    });
    await ref.set(answered(answer, now()));
    // The fallback's answer is stored and served, and the next read of it
    // queues the title for [MODEL].
    return {titles: answer.titles, model: answer.model,
      version: QUESTION_VERSION, stale: answer.model !== MODEL};
  } catch (error) {
    // Let the next request try: a claim left behind would hold the title
    // for a minute for nothing.
    await ref.delete().catch(() => {});
    throw error;
  }
}

/** The document a title's answer is kept in, and its queue entry's id. */
function docId(type, id) {
  return `${STORE}_${type}_${id}`;
}

/**
 * One pass over the re-ask queue: up to [REVALIDATE_BATCH] queued titles,
 * oldest first, never past today's [REASK_CAP], and none started that
 * could not finish inside [PASS_SECONDS] of the pass starting. Each is
 * claimed in a transaction -- a title whose answer is current by then, or
 * gone, just leaves the queue -- then asked within [TITLE_SECONDS], its
 * document replaced, and its queue entry removed. Only [MODEL] is asked:
 * the fallback's answer is what many of these titles already have.
 *
 * A re-ask is counted against the cap when the model is about to be
 * asked, and not before: a title Cinemeta no longer has, and one queued
 * for want of facts that still has none, cost nothing and count nothing.
 * The second has its count of looks or failures brought up to date, and
 * waits its next turn ([isCurrent]).
 *
 * A failure keeps the stored answer and the entry, until it has failed
 * [REVALIDATE_TRIES] times. An id a source now says is no film or series
 * loses its stored answer. One log line per re-ask, naming the title and
 * both models. Answers how many were re-asked. Never throws for one title.
 *
 * [keys] is `{openai, gemini}`.
 */
async function revalidatePass(deps, keys, batch = REVALIDATE_BATCH) {
  const {db, now} = deps;
  const passEnds = now() + PASS_SECONDS * 1000;
  const cap = deps.reaskCap ?? REASK_CAP;
  const queue = db.collection('similarRevalidate');
  const capRef = db.collection('similarReasks').doc(dayOf(now()));
  const capDoc = await capRef.get();
  const left = cap - (capDoc.exists ? capDoc.data().n ?? 0 : 0);
  if (left <= 0) return 0;
  const listed = await queue.orderBy('markedAt').limit(Math.min(batch, left))
      .get();
  const capSpent = new Error('cap spent');
  let asked = 0;
  for (const entry of listed.docs) {
    if (now() + TITLE_SECONDS * 1000 > passEnds) break;
    const {type, id, tries = 0} = entry.data();
    const markRef = queue.doc(entry.id);
    if (!Object.hasOwn(TYPES, type) || !ID.test(id)) {
      await markRef.delete();
      continue;
    }
    const ref = db.collection('similar').doc(docId(type, id));
    const claim = await db.runTransaction(async (tx) => {
      const at = now();
      const [doc, spent] = [await tx.get(ref), await tx.get(capRef)];
      const data = doc.exists ? doc.data() : null;
      if (data?.status !== 'ready' || isCurrent(data, at)) {
        return {done: true};
      }
      if (at - millisOf(data.reaskClaimedAt) < CLAIM_SECONDS * 1000) {
        return {held: true};
      }
      if ((spent.exists ? spent.data().n ?? 0 : 0) >= cap) {
        return {spent: true};
      }
      tx.set(ref, {...data, reaskClaimedAt: at});
      const ours = isOurs(data);
      return {
        data,
        // Stale for want of facts, and for nothing else.
        forFacts: ours && data.facts === false,
        prior: {
          tries: data.facts === false ? data.factTries ?? 1 : 0,
          failures: data.facts === false ? data.factFailures ?? 0 : 0,
          refreshed: data.refreshed === true ||
            (ours && refreshDue(data, at)),
        },
      };
    });
    if (claim.spent) break;
    if (claim.held) continue;
    if (claim.done) {
      await markRef.delete();
      continue;
    }
    const was = claim.data;
    try {
      const answer = await askAbout(deps, keys, type, id, {
        fallback: false,
        deadline: now() + TITLE_SECONDS * 1000,
        factsSeconds: FACTS_PASS_SECONDS,
        onlyWithFacts: claim.forFacts,
        spend: async () => {
          if (!(await spendOne(db, capRef, cap))) throw capSpent;
          asked++;
          console.log(`similar ${type} ${id}: re-asking, ` +
            `${was.model ?? 'no model'} v${was.version ?? '?'} -> ` +
            `${MODEL} v${QUESTION_VERSION}`);
        },
      });
      if (answer.unchanged) {
        // Still nothing to describe it by: the answer stands as it is,
        // with this look counted.
        const {reaskClaimedAt, factTries, factsFailed, factFailures,
          ...kept} = was;
        await ref.set({...kept, ...factState(answer, claim.prior),
          factsAskedAt: new Date(now())});
      } else {
        await ref.set(answered(answer, now(), claim.prior, claim.forFacts));
      }
      await markRef.delete();
    } catch (error) {
      if (error === capSpent) break;
      console.warn(`similar ${type} ${id}: re-ask failed: ${error.message}`);
      if (error?.notATitle) {
        await ref.delete();
        await markRef.delete();
      } else if (tries + 1 >= REVALIDATE_TRIES) {
        await markRef.delete();
      } else {
        await markRef.set({...entry.data(), tries: tries + 1});
      }
    }
  }
  return asked;
}

/**
 * What the edge may keep, and for how long.
 *
 * A current answer changes only when the model or the question does, so
 * the edge keeps it a day and then, for a week more, serves it at once
 * while it fetches the next copy behind the viewer's back
 * (`stale-while-revalidate`): a title is never slow at the edge, and a
 * model switch reaches it within a day of the document being replaced. A
 * day rather than the week this used to be, because that day is how long
 * a replaced answer waits behind the old one.
 *
 * An answer that is not the current one is about to be replaced, so the
 * edge holds it ten
 * minutes -- long enough to carry a busy title, short enough that the new
 * answer is picked up soon after it lands -- and revalidates in the
 * background for a day after that.
 */
const CACHE_CURRENT =
  'public, max-age=86400, s-maxage=86400, stale-while-revalidate=604800';
const CACHE_STALE =
  'public, max-age=600, s-maxage=600, stale-while-revalidate=86400';

/**
 * The keys' values, read when a request needs them. A secret that is not
 * there reads as none: the other model still answers.
 */
function valuesOf(keys) {
  const read = (secret) => {
    try {
      return String(secret?.value?.() ?? '').trim();
    } catch (_) {
      return '';
    }
  };
  return {
    openai: read(keys?.openai),
    gemini: read(keys?.gemini),
  };
}

/**
 * The route's handler, apart from Express so a test can call it with a
 * request and response of its own. [keys] is `{openai, gemini}`,
 * each a secret with a `value()`.
 */
function handler(keys, deps) {
  return async (req, res) => {
    const {type, id} = req.params;
    if (!Object.hasOwn(TYPES, type) || !ID.test(id)) {
      res.status(400).json({error: 'a Cinemeta movie or series id'});
      return;
    }
    const d = deps();
    let result;
    try {
      result = await answerFor(d, valuesOf(keys), type, id,
          {seconds: askSeconds(req.query?.[WAIT_PARAM])});
    } catch (error) {
      const status = error instanceof Refusal ? error.status : 500;
      // Never kept at the edge: a failure is not the answer.
      res.set('Cache-Control', 'no-store, max-age=0');
      if (error?.retryAfter) res.set('Retry-After', String(error.retryAfter));
      console.warn(`similar ${type} ${id}: ${error.message}`);
      res.status(status).json({error: error.message});
      return;
    }
    res.set('Cache-Control', result.stale ? CACHE_STALE : CACHE_CURRENT);
    // Nothing runs after this: a stale answer was queued, not re-asked
    // (see the header).
    res.json({titles: result.titles, version: result.version,
      model: result.model});
  };
}

/** The real dependencies, made when the first request needs them. */
function liveDeps() {
  const {getFirestore} = require('firebase-admin/firestore');
  return {db: getFirestore(), fetch, now: Date.now, sleep};
}

/**
 * Mounts the route on [app]. [keys] is `{openai, gemini}`, the
 * two API key secrets.
 */
function mountSimilar(app, keys, deps = liveDeps) {
  app.get('/similar/:type/:id', handler(keys, deps));
}

module.exports = {
  mountSimilar,
  handler,
  answerFor,
  revalidatePass,
  liveDeps,
  valuesOf,
  titlesIn,
  titlesInOpenai,
  isCurrent,
  question,
  factsFor,
  SOURCES,
  askAbout,
  openaiBody,
  body,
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
  CLAIM_SECONDS,
  REVALIDATE_MINUTES,
  REVALIDATE_BATCH,
  REVALIDATE_TRIES,
  CACHE_CURRENT,
  CACHE_STALE,
};
