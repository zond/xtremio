/**
 * A title's whole cast and crew, and a person's titles by what they did
 * in each, from TMDB (`tmdb.js`), asked once for everybody.
 *
 * `GET /credits/{type}/{id}` -- a Cinemeta id (`tt…`) and `movie` or
 * `series` -- answers
 *
 *     {"cast": [{"id": 17419, "name": "Bryan Cranston",
 *                "character": "Walter White", "photo": "/7Jah….jpg",
 *                "episodes": 62}],
 *      "crew": [{"id": 66633, "name": "Vince Gilligan", "section": "creating",
 *                "job": "Creator", "photo": "/z3E….jpg"}],
 *      "imageBase": "https://image.tmdb.org/t/p/",
 *      "fetchedAt": "2026-12-15T12:00:00.000Z"}
 *
 * `GET /person/{id}` -- TMDB's id for a person, as `/credits` gives it --
 * answers the person and their titles in [SECTIONS]:
 *
 *     {"id": 55934, "name": "Taika Waititi", "knownFor": "directing",
 *      "photo": "/tQe….jpg", "born": "1975-08-16", "died": null,
 *      "birthplace": "Wellington, New Zealand", "biography": "…",
 *      "imdb": "nm0169806",
 *      "sections": [{"key": "directing", "label": "Director", "titles": [
 *        {"id": "tt2584384", "type": "movie", "name": "Jojo Rabbit",
 *         "year": 2019, "poster": "/7GsM….jpg", "role": "Director"}]}],
 *      "partial": false,
 *      "imageBase": "https://image.tmdb.org/t/p/",
 *      "fetchedAt": "2026-12-15T12:00:00.000Z"}
 *
 * **Pictures.** `photo` and `poster` are paths under `imageBase`, after a
 * size TMDB names: `imageBase + "w185" + photo`. The app fetches them
 * from TMDB; no picture passes through here.
 *
 * **Sections.** A viewer asks what somebody directed, wrote or played,
 * not which of TMDB's twelve departments a credit is filed under, so
 * every credit is put in one of seven sections here ([sectionOf]) and
 * the app needs to know none of TMDB's words. `job` and `role` keep
 * TMDB's wording for display.
 *
 * **`partial`.** A person's titles come from TMDB under its own ids, and
 * the app opens a title by its IMDb id, so each title is translated, one
 * request a title (`tmdb.js`, [personAnswer]). A first ask about
 * somebody with several hundred titles runs out of time, answers with
 * those it has (the best known first) and says `partial: true`. The same
 * request a few seconds later goes on from there. A title with no IMDb
 * id is left out: the app could not open it.
 *
 * **Why it is safe to leave open.** A request names a type from a fixed
 * list and an id of a fixed form, and the TMDB URL is built here from
 * those and nothing else. What the server fetches for the first time is
 * counted by the hour, for everybody and for each caller ([clientOf];
 * `tmdb.js`, [CAPS] and [CLIENT_CAPS]).
 *
 * **Nobody keeps an answer past TMDB's six months.** `Cache-Control`
 * never names more seconds than the answer has left ([cacheFor]).
 *
 * **Nothing here reaches a model.** TMDB's terms forbid it. `similar.js`
 * and `wiki.js` load neither this file nor `tmdb.js`, the function that
 * asks a model holds no TMDB key, and tests hold all three.
 */

const crypto = require('node:crypto');
const {titleAnswer, personAnswer, creditsOf, Refusal} = require('./tmdb');

/** Where TMDB serves pictures: a size, then the path. */
const IMAGE_BASE = 'https://image.tmdb.org/t/p/';

/**
 * The sections, in the order a person's are listed after their own
 * craft, with the heading each takes on a person's page. `self` is
 * always last: talk shows and appearances as oneself.
 */
const SECTIONS = {
  acting: 'Actor',
  directing: 'Director',
  writing: 'Writer',
  creating: 'Creator',
  producing: 'Producer',
  other: 'Other crew',
  self: 'As themselves',
};

/** TMDB's department a person is known for, as a section. */
const KNOWN = {
  Acting: 'acting',
  Directing: 'directing',
  Writing: 'writing',
  Creator: 'creating',
  Production: 'producing',
};

/**
 * Jobs TMDB files under Writing that are not writing the title: the
 * words of its songs, its storyboards, and the writers' room's staff.
 * A film's lyricist was listed as one of its writers, and on the
 * lyricist's own page every musical was under "Writer".
 *
 * Everything else in the department stays `writing`, the source it was
 * taken from included ("Novel", "Characters", "Comic Book"): its author
 * is a writer of it, on the title and on their own page. Which writers
 * head a title's list is the app's to say, by `job`, since a section is
 * all this answer has to say it with.
 */
const NOT_WRITING = new RegExp('^(Lyricist|Storyboard( Artist)?|' +
  'Story Artist|Story Coordinator|Story Manager|Script Coordinator|' +
  'Writers\' (Assistant|Production)|Creative Producer)$', 'i');

/**
 * The section a crew credit belongs in. TMDB files an assistant director
 * and a script supervisor under Directing, a casting director under
 * Production and a lyricist under Writing, so the job decides for those
 * three departments.
 */
function sectionOf(department, job) {
  const j = String(job ?? '');
  switch (department) {
    case 'Directing':
      return /^(Co-)?Director$|^Series Director$/.test(j) ?
        'directing' : 'other';
    case 'Writing':
      return NOT_WRITING.test(j) ? 'other' : 'writing';
    case 'Creator':
      return 'creating';
    case 'Production':
      return /Producer/.test(j) ? 'producing' : 'other';
    default:
      return 'other';
  }
}

/**
 * A part played as oneself: "Self", "Himself - Host", "Self (archive
 * footage)", and "Fred Jones / Self". Not "Self Destruct", a character.
 */
const SELF = /^(self|himself|herself|themselves|themself)(\s*[-–—(,:]|$)/i;

/** What somebody is in a documentary or a talk show when not "Self". */
const FRONT = /^(narrator|presenter|host|interviewee|guest)\b/i;

/**
 * Whether a cast credit in [title] is an appearance and not a part:
 *
 * - the character says so ([SELF]), in any of the parts TMDB joins with
 *   a slash;
 * - there is no character but a note, as in "(archive footage)";
 * - the title is a documentary, news, reality or talk, and the character
 *   is missing or is "Narrator", "Presenter" or "Host". A narrator in a
 *   story film is a part.
 */
function asSelf(title, character) {
  const named = String(character ?? '').replace(/\([^)]*\)/g, ' ').trim();
  if (character && !named) return true;
  const parts = named.split('/').map((part) => part.trim());
  if (parts.some((part) => SELF.test(part))) return true;
  if (title.factual !== true) return false;
  return !named || FRONT.test(named);
}

/** A credit that is not work: nobody looks for what a person was thanked in. */
const THANKS = /^(special )?thanks$/i;

const unique = (values) => [...new Set(values.filter(Boolean))];

/** The most roles or jobs named on one tile. */
const ROLES = 3;

/**
 * The most crew listed under `other` for a title. Directors, writers,
 * creators and producers are all listed; a large film has a hundred
 * more, and the first forty reach from the director of photography past
 * the heads of department.
 */
const OTHER_CREW = 40;

/**
 * The title's cast and crew as the app lists them. Pure.
 *
 * The cast is in billing order. The crew has each person once per
 * section, their jobs there joined ("Screenplay, Story"), sections in
 * [SECTIONS]' order, at most [OTHER_CREW] under `other`, and nobody for
 * being thanked.
 */
function creditsWire(record) {
  const {cast, crew} = creditsOf(record);
  const order = Object.keys(SECTIONS);
  const merged = new Map();
  for (const c of crew) {
    if (THANKS.test(c.job ?? '')) continue;
    const section = sectionOf(c.department, c.job);
    const k = `${section}/${c.id ?? c.name}`;
    const have = merged.get(k);
    if (have) {
      have.jobs.push(c.job);
      continue;
    }
    merged.set(k, {
      id: c.id,
      name: c.name,
      section,
      jobs: [c.job],
      photo: c.photo,
      ...(c.episodes == null ? {} : {episodes: c.episodes}),
    });
  }
  let others = 0;
  return {
    cast,
    crew: [...merged.values()]
        // The record lists the jobs a viewer looks for first, so the cut
        // falls on the long tail of a large crew.
        .filter((c) => c.section !== 'other' || ++others <= OTHER_CREW)
        // A stable sort: within a section the record's order stands.
        .sort((a, b) => order.indexOf(a.section) - order.indexOf(b.section))
        .map(({jobs, ...c}) => ({
          id: c.id,
          name: c.name,
          section: c.section,
          job: unique(jobs).slice(0, ROLES).join(', ') || null,
          photo: c.photo,
          ...(c.episodes == null ? {} : {episodes: c.episodes}),
        })),
  };
}

/**
 * Words that end in a full stop without ending a sentence. A stop after
 * one of these, after a single letter ("U.S. President", "John F.
 * Kennedy") or after a word with a stop inside it is passed over.
 */
const ABBREVIATIONS = new Set([
  'mr', 'mrs', 'ms', 'dr', 'prof', 'sr', 'jr', 'st', 'mt', 'ft', 'vs',
  'vol', 'inc', 'ltd', 'co', 'corp', 'bros', 'gen', 'col', 'lt', 'sgt', 'capt',
  'cmdr', 'rev', 'hon', 'gov', 'sen', 'rep', 'pres', 'etc', 'ca', 'approx',
  'jan', 'feb', 'mar', 'apr', 'jun', 'jul', 'aug', 'sep', 'sept', 'oct',
  'nov', 'dec',
]);

/**
 * Where the last sentence that fits in the first [limit] characters of
 * [s] ends: the index just past its stop (and a closing quote after it),
 * or -1.
 *
 * A sentence ends at `.`, `!` or `?` followed by a space and then a
 * capital, a digit or an opening quote. A full stop that only closes an
 * abbreviation is not one ([ABBREVIATIONS]).
 */
function sentenceEnd(s, limit) {
  const ends = /([.!?])(["”’')\]]*) (?=[\p{Lu}\p{N}"“‘(\[])/gu;
  let last = -1;
  for (const m of s.matchAll(ends)) {
    const end = m.index + m[1].length + m[2].length;
    if (end > limit) break;
    if (m[1] === '.') {
      const word = /(\S*)$/.exec(s.slice(0, m.index))[1]
          .replace(/^[("“‘\[]+/, '');
      if (word.length <= 1 || word.includes('.') ||
          ABBREVIATIONS.has(word.toLowerCase())) {
        continue;
      }
    }
    last = end;
  }
  return last;
}

/** The first [limit] characters of [value], cut at a sentence's end. */
function excerpt(value, limit) {
  const s = String(value ?? '').replace(/\s+/g, ' ').trim();
  if (s.length <= limit) return s;
  const stop = sentenceEnd(s, limit);
  if (stop > limit / 2) return s.slice(0, stop);
  const cut = s.slice(0, limit);
  return `${cut.slice(0, cut.lastIndexOf(' '))} …`;
}

/** The most characters of a biography sent. */
const BIOGRAPHY = 600;

const sum = (rows) => {
  const counts = rows.map((r) => r.episodes).filter(Number.isInteger);
  return counts.length ? counts.reduce((a, b) => a + b, 0) : null;
};

/**
 * A person as the app shows them. Pure.
 *
 * Each section lists a title once, newest first and the undated last,
 * with the parts or the jobs the person had in it. The section they are
 * known for comes first, `self` last, and an empty section is left out.
 * Only titles with an IMDb id are listed.
 */
function personWire(record) {
  const sections = Object.fromEntries(
      Object.keys(SECTIONS).map((key) => [key, []]));
  for (const t of record.titles) {
    if (typeof t.imdb !== 'string') continue;
    const tile = (rows, role) => ({
      id: t.imdb,
      type: t.media === 'tv' ? 'series' : 'movie',
      name: t.name,
      year: t.date ? Number(t.date.slice(0, 4)) : null,
      poster: t.poster,
      role: unique(rows.map(role)).slice(0, ROLES).join(', ') || null,
      ...(sum(rows) == null ? {} : {episodes: sum(rows)}),
      date: t.date,
      popularity: t.popularity,
    });
    const parts = t.cast.filter((c) => !asSelf(t, c.character));
    const selves = t.cast.filter((c) => asSelf(t, c.character));
    if (parts.length) sections.acting.push(tile(parts, (c) => c.character));
    if (selves.length) sections.self.push(tile(selves, (c) => c.character));
    const jobs = {};
    for (const c of t.crew) {
      if (THANKS.test(c.job ?? '')) continue;
      (jobs[sectionOf(c.department, c.job)] ??= []).push(c);
    }
    for (const [key, rows] of Object.entries(jobs)) {
      sections[key].push(tile(rows, (c) => c.job));
    }
  }
  const newest = (a, b) =>
    (b.date ?? '').localeCompare(a.date ?? '') ||
    b.popularity - a.popularity;
  const known = Object.hasOwn(KNOWN, record.known ?? '') ?
    KNOWN[record.known] : 'other';
  // `self` is last in [SECTIONS] and is nobody's craft, so it stays last.
  const order = [known, ...Object.keys(SECTIONS).filter((k) => k !== known)];
  return {
    id: record.id,
    name: record.name,
    knownFor: known,
    photo: record.photo,
    born: record.born,
    died: record.died,
    birthplace: record.birthplace,
    biography: excerpt(record.biography, BIOGRAPHY) || null,
    imdb: record.imdb,
    sections: order.filter((key) => sections[key].length).map((key) => ({
      key,
      label: SECTIONS[key],
      titles: sections[key].sort(newest)
          .map(({date, popularity, ...shown}) => shown),
    })),
  };
}

/** What the edge may do with an answer: see [handlers]. */
const CACHE = {
  // A current answer may sit at the edge for a day.
  fresh: 'public, max-age=86400, s-maxage=86400',
  // One served because TMDB could not be asked is kept ten minutes.
  old: 'public, max-age=600, s-maxage=600',
  // "TMDB does not know it" is stored for days here; an hour at the edge
  // keeps a wrong id from being asked about on every open.
  unknown: 'public, max-age=3600, s-maxage=3600',
  // A partial answer and a failure are never kept: the next ask differs.
  never: 'no-store',
};

/** How long each kind of answer may sit at the edge, in seconds. */
const SECONDS = {fresh: 86400, old: 600};

/**
 * `Cache-Control` for an answer of [kind] at [now]: [CACHE]'s, and never
 * more seconds than are left until `answer.until`, when TMDB's six months
 * end for it. With under a minute left nothing may keep it.
 */
function cacheFor(kind, answer, now) {
  const left = Math.floor((answer.until - now) / 1000);
  if (!(left < SECONDS[kind])) return CACHE[kind];
  return left < 60 ? CACHE.never : `public, max-age=${left}, s-maxage=${left}`;
}

/**
 * Who asked, as the name of their count in `rate`: a keyed digest of the
 * address and the hour, so no address is stored.
 *
 * **Keyed**, because the addresses are few enough to try them all: a
 * plain digest of an IPv4 address is undone by hashing every address.
 * The key is derived from [secret], the TMDB key this function already
 * holds, so the digest needs no secret of its own and is the same on
 * every instance. With the hour in it, one caller's names in two hours
 * have nothing in common.
 *
 * The address is the first of `X-Forwarded-For`, which Hosting puts the
 * caller's own address first in (`account.js`, `addressOf`). A caller can
 * write that header itself, and gets a count of its own by doing so: this
 * limit stops a careless caller and an ordinary script, and the hour's
 * count for everybody is what stops the rest. Which position of the
 * header can be trusted is not known yet: [noteForwarded] is how it is
 * found out.
 */
function clientOf(req, secret, at) {
  const forwarded = req.headers?.['x-forwarded-for'];
  const first = typeof forwarded === 'string' ?
    forwarded.split(',')[0].trim() : '';
  const hour = Math.floor(at / (60 * 60 * 1000));
  return crypto.createHmac('sha256', `xervice credits caller\n${secret}`)
      .update(`${hour}\n${first || req.ip || 'unknown'}`)
      .digest('hex').slice(0, 24);
}

/** The most entries of `X-Forwarded-For` told apart in the log. */
const FORWARDED_MOST = 6;

/** What [noteForwarded] has logged since this instance started. */
const FORWARDED_SEEN = new Set();

/**
 * Logs how many addresses `X-Forwarded-For` holds, once for each number
 * an instance sees on each way in: through Hosting (which adds
 * `X-Forwarded-Host`) or at the function's own address.
 *
 * It is here to settle which position of the header is the caller's own
 * and cannot be written by the caller. An honest request and one sent
 * with a made-up entry differ by one in this number, and where the extra
 * one sits follows from that. **A number and nothing else**: no address,
 * and nothing else of the header, is logged. At most
 * 2 x ([FORWARDED_MOST] + 2) lines an instance.
 */
function noteForwarded(req, seen = FORWARDED_SEEN) {
  const forwarded = req.headers?.['x-forwarded-for'];
  const entries = typeof forwarded === 'string' && forwarded.trim() ?
    forwarded.split(',').length : 0;
  const way = req.headers?.['x-forwarded-host'] ? 'hosting' : 'direct';
  const told = entries > FORWARDED_MOST ? `over ${FORWARDED_MOST}` : entries;
  const name = `${way}/${told}`;
  if (seen.has(name)) return;
  seen.add(name);
  console.log(`credits: x-forwarded-for holds ${told} entries (${way})`);
}

/** Sends [error] as the route's answer. */
function refuse(res, what, error) {
  const status = error instanceof Refusal ? error.status : 502;
  if (!(error instanceof Refusal)) {
    // Firestore itself failed. The error's name only.
    console.warn(`${what}: store failed (${error?.name})`);
  }
  res.set('Cache-Control', CACHE.never);
  res.status(status).json({
    error: error instanceof Refusal ? error.message : 'could not answer',
  });
}

/**
 * The two routes' handlers, apart from Express so a test can call them
 * with a request and response of its own.
 */
function handlers(key, deps) {
  const stamp = (at) => new Date(at).toISOString();
  const asked = (req) => {
    noteForwarded(req);
    const d = deps();
    return {...d, client: clientOf(req, key.value(), d.now())};
  };
  return {
    async credits(req, res) {
      const {type, id} = req.params;
      const d = asked(req);
      let answer;
      try {
        answer = await titleAnswer(d, key.value(), type, id);
      } catch (error) {
        return refuse(res, `credits ${type} ${id}`.slice(0, 60), error);
      }
      if (!answer.record) {
        res.set('Cache-Control', CACHE.unknown);
        return res.status(404).json({error: 'no such title'});
      }
      res.set('Cache-Control',
          cacheFor(answer.fresh ? 'fresh' : 'old', answer, d.now()));
      res.json({
        ...creditsWire(answer.record),
        imageBase: IMAGE_BASE,
        fetchedAt: stamp(answer.fetchedAt),
      });
    },
    async person(req, res) {
      const {id} = req.params;
      const d = asked(req);
      let answer;
      try {
        answer = await personAnswer(d, key.value(), id);
      } catch (error) {
        return refuse(res, `person ${id}`.slice(0, 40), error);
      }
      if (!answer.record) {
        res.set('Cache-Control', CACHE.unknown);
        return res.status(404).json({error: 'no such person'});
      }
      res.set('Cache-Control', answer.partial ? CACHE.never :
        cacheFor(answer.fresh ? 'fresh' : 'old', answer, d.now()));
      res.json({
        ...personWire(answer.record),
        partial: answer.partial,
        imageBase: IMAGE_BASE,
        fetchedAt: stamp(answer.fetchedAt),
      });
    },
  };
}

/** The real dependencies, made when the first request needs them. */
function liveDeps() {
  const {getFirestore} = require('firebase-admin/firestore');
  return {db: getFirestore(), fetch, now: Date.now};
}

/** Mounts the routes on [app]; [key] is the TMDB key secret. */
function mountCredits(app, key, deps = liveDeps) {
  const h = handlers(key, deps);
  app.get('/credits/:type/:id', h.credits);
  app.get('/person/:id', h.person);
}

module.exports = {
  mountCredits,
  handlers,
  creditsWire,
  personWire,
  sectionOf,
  asSelf,
  excerpt,
  cacheFor,
  clientOf,
  noteForwarded,
  FORWARDED_MOST,
  SECTIONS,
  OTHER_CREW,
  IMAGE_BASE,
  CACHE,
};
