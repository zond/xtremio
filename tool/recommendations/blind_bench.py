"""The bench's question, asked about a film the model is not named.

A film released after a model's training is one it cannot know by name.
The app would then have only what TMDB says about it. This asks the
bench's own question (`recommend_bench.prompt_for`, the app's wording)
about "this film", after a description built from TMDB, and scores the
answer against the same keys in the same way.

Three levels of description, each a superset of the one before:

  L1  the overview, alone
  L2  L1, plus the year, genres, runtime, original language, country,
      director, writers, top six cast and TMDB's keywords
  L3  L2, plus up to five review excerpts of about 600 characters each,
      the longest reviews first

At L2 every model named every film, so L2 says nothing about a film the
model has never heard of. Four nameless levels take the names away:

  N1  L2 without director, writers and cast. Every personal name,
      character name, company and place-specific proper noun in the
      overview is replaced by a neutral role ("a detective", "a city"),
      and every keyword that names the film, a franchise, a person or a
      source work is dropped. A cheap model does the rewriting
      (REWRITER), told to change nothing else. Its answer is cached.
  N2  N1, plus one line per principal (each director, and each writer
      who is not a director): up to four of their earlier films, from
      TMDB's person credits, released before the target, most voted
      first. "A first feature." when there are none. That is what a
      brand-new film comes with.
  N3  N1, plus what the English Wikipedia article says about the film's
      style, themes, production and reception (never the plot), cut to
      about 1,500 characters and scrubbed of names by the same model.
      Without an article or those sections, N3 is N1 and the notes say so.
  N4  N2 and N3 together.

Four told levels ask the app's own question about the film, by name,
word for word, and add more after it each time:

  T0  the app's question alone: the title and the year, as production
      asks today. A second, separate call asks the model who directed
      the film and what it is about, "unknown" allowed
      (`knowledge_edge.py`'s question), so each answer is marked known
      or not known by that model that day.
  T2  then "What is known about it:" and L2 with the title left in.
  T2L T2, then one line per principal naming up to four earlier films,
      as N2 does: "From the director of: ...". Here a co-director or
      co-writer is named, since the credits above name them anyway.
  T3  T2L, then "What viewers and critics say it is like:" and the
      key's `card`. The card stands for a research step a function
      could not do by itself, so T3 is an upper bound on what a
      description can buy.

Three more told levels try to keep T2's facts for a film the model does
not know, without letting them pull an answer about a film it does know
away from what it knows (the 2026-12-15 fall on Obsession):

  T2a T2 with one sentence before the facts (FALLBACK): answer from what
      you know of the film, and use the notes only if you do not know it.
  T2b T2 without the overview: the facts, but no plot.
  T2c T2a, and the answer starts with `"knows": true|false`, whether the
      model knows this film itself (KNOWS). The answer's `knows` is kept,
      and the T0 knowledge probe is asked beside it, so the two can be
      compared (`knows_agreement`).

There is no recognition call at a told level: the model is told.

`FACTS=` says where the facts of T2, T2a and T2c come from. TMDB's API
terms forbid using its content with an AI application, so production
cannot send TMDB's text to a model. The other sources give the same
labelled lines where they have them (`sourced_facts`):

  tmdb  the default: L2 as above.
  C     Stremio's Cinemeta entry for the film's IMDb id: its description
        as the Overview, then year, genres, runtime, country, language,
        director, writers, cast (Cinemeta lists few) and its awards line.
  W     The lead of the English Wikipedia article, cut to about
        LEAD_CHARS, as "Summary:", then from the Wikidata item with that
        IMDb id (P345): year, genres, runtime, original language,
        country, director, screenwriters, the first six cast members,
        main subject and "based on".
  CW    C's lines first, then Wikidata's for the fields Cinemeta lacks,
        then the Wikipedia lead as a "Summary:" paragraph.
  S     A web search: SEARCHER, with a search tool, is asked for a factual
        brief on the film named by the key's title and year and the IMDb
        id (`brief_prompt`), never for recommendations. The brief's kind,
        premise, tone and fields become the lines (`brief_lines`). It is
        cached in `cache/briefs/`. `--briefs out.json <tmdb id> ...` makes
        briefs alone.

The IMDb id comes from the TMDB record already cached for the key's film
(an id, not text). Nothing else of TMDB's reaches the question at C, W
or CW. A source with nothing at all for a film leaves the app's question
alone, as T0, and the notes say so. Every record names its `facts`.

`KEYS_DIR=keys_recent` scores against another directory of keys
(`recommend_bench.KEYS_DIR`). A key with a `tmdb` id is described from
that TMDB film, not from a search by title.

The film's own title, and its obvious variants, are replaced by "this
film" in every text the model sees at L1 to N4 (`scrub`). A target with no reviews
or no keywords on TMDB is named in the output, and its L3 is its L2.

Two further things are recorded with every answer:

  recognised  A separate call, which shares nothing with the answer,
              gives the same description and asks which film it is. A
              model that names the target is not answering blind, so
              every table is also split by this.
  itself      Any suggestion that is the target itself is dropped
              before scoring, and counted.

TMDB's and Wikipedia's answers, and the rewrites, are cached in `cache/`
(git ignores it), so a rerun asks none of them again. Calls are written
to `runs/blind-*.jsonl`, and unrated suggestions are merged into the
pool, as the bench does:

  python3 blind_bench.py [provider:model ...]            RUNS=3 LEVELS=1,2,3
  LEVELS=N1,N2,N3,N4 python3 blind_bench.py [provider:model ...]
  LEVELS=T2 RUNS=5 python3 blind_bench.py [provider:model ...]
  KEYS_DIR=keys_recent LEVELS=T0,T2,T2L,T3 python3 blind_bench.py [provider:model ...]
  LEVELS=T2a,T2b,T2c python3 blind_bench.py [provider:model ...]
  FACTS=CW LEVELS=T2a python3 blind_bench.py [provider:model ...]
  KEYS_DIR=keys_recent FACTS=S LEVELS=T2a python3 blind_bench.py [provider:model ...]
  python3 blind_bench.py --briefs out.json <tmdb id> ...   search briefs, nothing else
  python3 blind_bench.py --describe [out.json]            prints the descriptions
  python3 blind_bench.py --rescore runs/blind-....jsonl   asks nothing
  PAUSE=2 LEVELS=... python3 blind_bench.py --again runs/blind-....jsonl
                          asks the failed calls again; LEVELS must name
                          every level in the file
"""
import difflib, hashlib, html, json, os, re, statistics, sys, time, urllib.error, urllib.parse, urllib.request

import bench_env, providers, recommend_bench as rb, run_log, titles

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "cache")
DEFAULT_MODELS = rb.DEFAULT_MODELS
RUNS = int(os.environ.get("RUNS", "3"))
# Seconds between calls. OpenRouter limits a new account's calls a minute.
PAUSE = float(os.environ.get("PAUSE", "1"))
NAMELESS = ("N1", "N2", "N3", "N4")
# Told levels: the title is given, and from T2 on the facts with it.
TOLD = ("T0", "T2", "T2L", "T3", "T2a", "T2b", "T2c")
# The told levels written with a small letter, by their upper-case spelling.
LOWER_TOLD = {"T2A": "T2a", "T2B": "T2b", "T2C": "T2c"}
# The told levels with a knowledge probe asked beside the answer.
PROBED = ("T0", "T2c")


def parse_levels(text):
    """`1,2,N1,T2` as [1, 2, "N1", "T2"]. Anything else stops the script."""
    out = []
    for item in (x.strip().upper() for x in text.split(",")):
        if not item:
            continue
        if item.isdigit() and int(item) in (1, 2, 3):
            out.append(int(item))
        elif item.lstrip("L").isdigit() and int(item.lstrip("L")) in (1, 2, 3):
            out.append(int(item.lstrip("L")))
        elif item in NAMELESS or item in TOLD:
            out.append(item)
        elif item in LOWER_TOLD:
            out.append(LOWER_TOLD[item])
        elif item == "T2+L":
            out.append("T2L")
        else:
            sys.exit(f"LEVELS: {item!r} is not 1, 2, 3, N1, N2, N3, N4, T0, T2, T2L, T3, T2a, T2b or T2c")
    return out


def label(level):
    """How a level is printed: L1, L2, L3, N1 ..."""
    return f"L{level}" if isinstance(level, int) else str(level)


LEVELS = parse_levels(os.environ.get("LEVELS", "1,2,3"))
# Where the told levels' facts come from, by every spelling FACTS accepts.
FACT_SOURCES = {"TMDB": "tmdb", "C": "C", "CINEMETA": "C", "W": "W", "WIKI": "W",
                "WIKIPEDIA": "W", "CW": "CW", "S": "S", "SEARCH": "S"}
# The told levels whose facts are `told` and nothing else of TMDB's.
SOURCED = ("T2", "T2a", "T2c")


def parse_facts(text):
    """`cw` as "CW", `tmdb` as "tmdb". Anything else stops the script."""
    found = FACT_SOURCES.get(str(text or "tmdb").strip().upper())
    if not found:
        sys.exit(f"FACTS: {text!r} is not tmdb, C, W, CW or S")
    return found


FACTS = parse_facts(os.environ.get("FACTS", "tmdb"))
# The four targets where models separate. The other three are controls.
OBSCURE = ("Avalon", "The American Astronaut", "Wave Twisters", "The Call of Cthulhu")
REVIEWS, REVIEW_CHARS, CAST = 5, 600, 6
SUBJECT = "this film"
# The nameless levels. The rewriter is a cheap model, asked once per
# target and text, and cached.
REWRITER = os.environ.get("REWRITER", "openrouter:openai/gpt-6-luna")
LINEAGE_FILMS, NOTICE_CHARS = 4, 1500
# Writing credits that are a screenplay. A source author ("Short Story",
# "Novel") is a source work, which the nameless levels leave out.
WRITER_JOBS = {"Screenplay", "Writer", "Script", "Teleplay"}
NOTICE_HEADINGS = re.compile(r"style|theme|production|development|background|filming|reception"
                             r"|critical|response|accolade|award|analysis|interpretation", re.I)
NOT_NOTICES = re.compile(r"plot|synopsis|summary|premise|story|cast|characters|title", re.I)
# A full stop after these does not end a sentence.
ABBREVIATIONS = ("Mr", "Mrs", "Ms", "Dr", "Jr", "Sr", "St", "vs", "No", "Vol")
USER_AGENT = "xtremio-recommendation-lab/1.0 (film recommendation benchmark script)"
WEB_PAUSE, WEB_TRIES = 1.0, 4
CINEMETA = "https://v3-cinemeta.strem.io/meta"
WIKIDATA = "https://www.wikidata.org/w/api.php"
WIKIPEDIA = "https://en.wikipedia.org/w/api.php"
# How much of the Wikipedia lead W and CW send, and how many cast members.
LEAD_CHARS, WIKIDATA_CAST = 900, 6
# The Wikidata properties W sends, as the description's labels, in order.
WIKIDATA_ITEMS = (("Genres", "P136"), ("Original language", "P364"), ("Country", "P495"),
                  ("Director", "P57"), ("Writers", "P58"), ("Cast", "P161"),
                  ("Main subject", "P921"), ("Based on", "P144"))
# Wikidata's units for a duration, in minutes.
MINUTES_IN = {"Q7727": 1, "Q11574": 1 / 60, "Q25235": 60}

# The words around the description. The question after it is the app's.
PREAMBLE = ("This is a film you may not know: it may have been released after "
            "your training. Here is what is known about it.")
RECOGNISE = ("Which film is this? Answer JSON only: "
             '{"title":"","year":0}. If you cannot tell, answer '
             '{"title":"unknown","year":0}.')
RECOGNISE_SYSTEM = "You identify films. JSON only."
# T3's heading for the key's card.
CARD_HEADING = "What viewers and critics say it is like:"
# T2a's and T2c's sentence before the facts.
FALLBACK = ("If you know this film, answer from what you know of it and ignore the "
            "notes below. If you do not, use them.")
# T2c's last paragraph: the answer says first whether the model knows the film.
KNOWS = ('Before the titles, say whether you know this film itself, from what you '
         'learned of it, and not only from the words of its title or from the notes '
         'above. Answer JSON only, with "knows" first: '
         '{"knows":true,"titles":[...]} or {"knows":false,"titles":[...]}, each title '
         'as asked above.')


def prompt_for(description):
    """The blind question: the preamble, the description, then the app's
    own question about "this film" (which already says not to include
    the film itself)."""
    return f"{PREAMBLE}\n\n{description}\n\n{rb.prompt_for(SUBJECT)}"


def told_prompt(target, description, before="", after=""):
    """The T2 question: the app's own question about [target], by name,
    exactly as the bench asks it, and then the facts, title and all.
    [before] is a paragraph put between the two (T2a, T2c), [after] one
    put after the facts (T2c)."""
    middle = f"\n\n{before}" if before else ""
    tail = f"\n\n{after}" if after else ""
    return f"{rb.prompt_for(target)}{middle}\n\nWhat is known about it:\n{description}{tail}"


def description(subj, level):
    """The text [subj] is described with at [level]. A told level's text
    names the film, so it is kept apart from `levels`, which never do.
    T0 has none."""
    if level == "T0":
        return ""
    if level in ("T2", "T2a", "T2c"):
        return subj["told"]
    if level == "T2b":
        if subj.get("told_no_overview") is None:
            raise LookupError(f"{subj['target']} has no T2b with FACTS={subj.get('facts')}")
        return subj["told_no_overview"]
    if level in TOLD:
        if level not in subj.get("told_levels", {}):
            raise LookupError(f"{subj['target']} has no {level}: build it with told={level!r}")
        return subj["told_levels"][level]
    return subj["levels"][level]


def question(subj, level):
    """What the model is asked about [subj] at [level]. T0 is the app's
    question alone, word for word."""
    if level == "T0":
        return rb.prompt_for(subj["target"])
    if level in SOURCED and subj.get("facts", "tmdb") != "tmdb" and not subj["told"]:
        # The source has nothing: the app would ask by name alone.
        return rb.prompt_for(subj["target"])
    if level == "T2a":
        return told_prompt(subj["target"], subj["told"], before=FALLBACK)
    if level == "T2c":
        return told_prompt(subj["target"], subj["told"], before=FALLBACK, after=KNOWS)
    if level in TOLD:
        return told_prompt(subj["target"], description(subj, level))
    return prompt_for(subj["levels"][level])


def recognition_prompt(description):
    return f"Here is what is known about a film.\n\n{description}\n\n{RECOGNISE}"


def name_and_year(target):
    """`Heat (1995)` as ("Heat", 1995)."""
    found = re.match(r"^(.*?)\s*\((\d{4})\)\s*$", target)
    return (found.group(1), int(found.group(2))) if found else (target, None)


# --- TMDB -----------------------------------------------------------------

def tmdb_get(path, params=None):
    """One TMDB v3 call, or raise. Split out so a test can stub it."""
    url = f"https://api.themoviedb.org/3/{path}"
    if params:
        url += "?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {rb.TMDB}",
                                               "Accept": "application/json"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def web_get(url, params):
    """One GET to Wikipedia or Wikidata, as JSON, or raise. Split out so a
    test can stub it. The User-Agent says what asks, and nothing about who."""
    query = "?" + urllib.parse.urlencode(params) if params else ""
    req = urllib.request.Request(url + query,
                                 headers={"User-Agent": USER_AGENT, "Accept": "application/json"})
    for attempt in range(WEB_TRIES):
        # Wikimedia answers 429 to calls in quick succession, so they are
        # spaced, and a 429 waits as long as it is told to and asks again.
        time.sleep(WEB_PAUSE)
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.load(r)
        except urllib.error.HTTPError as e:
            if e.code != 429 or attempt == WEB_TRIES - 1:
                raise
            wait = e.headers.get("Retry-After") if e.headers else None
            time.sleep(min(60.0, float(wait)) if str(wait or "").isdigit() else 10.0)


def cached(name, fetch, directory=None):
    """The JSON stored as [name] in the cache, fetched once by [fetch]."""
    directory = directory or CACHE
    path = os.path.join(directory, name)
    if os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            return json.load(f)
    value = fetch()
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(value, f, ensure_ascii=False, indent=1)
    return value


def find(title, year, directory=None):
    """TMDB's movie id for [title] of [year]: the most voted result within
    a year of it. None when TMDB has none."""
    def search():
        return tmdb_get("search/movie", {"query": title, "year": year})["results"]
    results = cached(f"tmdb/search-{titles.norm_title(title)}-{year}.json", search, directory)
    near = [m for m in results if (m.get("release_date") or "")[:4].isdigit()
            and abs(int(m["release_date"][:4]) - year) <= 1]
    near.sort(key=lambda m: -(m.get("vote_count") or 0))
    return near[0]["id"] if near else None


def details(movie_id, directory=None):
    """Details, credits, keywords and the first page of reviews, in one."""
    return cached(f"tmdb/movie-{movie_id}.json", lambda: tmdb_get(
        f"movie/{movie_id}", {"append_to_response": "credits,keywords,reviews"}), directory)


def person_credits(person_id, directory=None):
    """A person's film credits on TMDB, cast and crew."""
    return cached(f"tmdb/person-{person_id}-movie_credits.json",
                  lambda: tmdb_get(f"person/{person_id}/movie_credits"), directory)


def wikipedia_title(movie_id, directory=None):
    """The English Wikipedia article for TMDB film [movie_id], through
    TMDB's Wikidata id, or None when there is none."""
    ids = cached(f"tmdb/external-{movie_id}.json",
                 lambda: tmdb_get(f"movie/{movie_id}/external_ids"), directory)
    qid = ids.get("wikidata_id")
    if not qid:
        return None
    entity = cached(f"wiki/wikidata-{qid}.json", lambda: web_get(
        "https://www.wikidata.org/w/api.php",
        {"action": "wbgetentities", "ids": qid, "props": "sitelinks",
         "sitefilter": "enwiki", "format": "json"}), directory)
    link = ((entity.get("entities") or {}).get(qid, {}).get("sitelinks") or {}).get("enwiki")
    return link.get("title") if link else None


def wikipedia_text(title, directory=None):
    """The plain text of English Wikipedia article [title], with its
    headings as `== Heading ==` lines, or "" when it has none."""
    safe = re.sub(r"[^A-Za-z0-9]+", "_", title)
    answer = cached(f"wiki/extract-{safe}.json", lambda: web_get(
        "https://en.wikipedia.org/w/api.php",
        {"action": "query", "prop": "extracts", "explaintext": 1, "exsectionformat": "wiki",
         "redirects": 1, "titles": title, "format": "json", "formatversion": 2}), directory)
    pages = (answer.get("query") or {}).get("pages") or []
    return (pages[0].get("extract") or "") if pages else ""


# --- facts from sources other than TMDB -----------------------------------------

def imdb_of(d, directory=None):
    """The IMDb id of TMDB film [d]: its own `imdb_id`, else its external
    ids. An id only: nothing TMDB wrote goes any further."""
    if d.get("imdb_id"):
        return d["imdb_id"]
    ids = cached(f"tmdb/external-{d.get('id')}.json",
                 lambda: tmdb_get(f"movie/{d.get('id')}/external_ids"), directory)
    return ids.get("imdb_id") or None


def names_in(value):
    """The names in a Cinemeta field that is a list, or one comma-separated,
    each once (`namesIn` in similar.js)."""
    items = value if isinstance(value, list) else str(value or "").split(",")
    return list(dict.fromkeys(n.strip() for n in items if isinstance(n, str) and n.strip()))


def cinemeta_meta(imdb, directory=None):
    """Cinemeta's entry for film [imdb], or {} when it has none."""
    answer = cached(f"cinemeta/movie-{imdb}.json",
                    lambda: web_get(f"{CINEMETA}/movie/{imdb}.json", {}), directory)
    return (answer or {}).get("meta") or {}


def cinemeta_lines(meta):
    """(overview, [(label, value)]) from Cinemeta entry [meta]: what
    similar.js's `factsOf` reads, and the language and awards lines."""
    overview = " ".join(str(meta.get("description") or "").split())
    year = re.search(r"\d{4}", str(meta.get("releaseInfo") or meta.get("year") or ""))
    minutes = re.search(r"\d+", str(meta.get("runtime") or ""))
    fields = [
        ("Year", year.group(0) if year else ""),
        ("Genres", ", ".join(names_in(meta.get("genres") or meta.get("genre")))),
        ("Runtime", f"{int(minutes.group(0))} minutes"
         if minutes and int(minutes.group(0)) > 0 else ""),
        ("Language", ", ".join(names_in(meta.get("language")))),
        ("Country", ", ".join(names_in(meta.get("country")))),
        ("Director", ", ".join(names_in(meta.get("director")))),
        ("Writers", ", ".join(names_in(meta.get("writer") or meta.get("writers")))),
        ("Cast", ", ".join(names_in(meta.get("cast")))),
        ("Awards", " ".join(str(meta.get("awards") or "").split()))]
    return overview, [(k, v) for k, v in fields if v]


def wikidata_qid(imdb, directory=None):
    """The Wikidata item whose IMDb id (P345) is [imdb], or None."""
    answer = cached(f"wiki/wikidata-imdb-{imdb}.json", lambda: web_get(WIKIDATA, {
        "action": "query", "list": "search", "srsearch": f"haswbstatement:P345={imdb}",
        "srnamespace": 0, "format": "json"}), directory)
    hits = ((answer or {}).get("query") or {}).get("search") or []
    return hits[0].get("title") if hits else None


def wikidata_entity(qid, directory=None):
    """Item [qid]'s statements and its English Wikipedia link."""
    answer = cached(f"wiki/wikidata-claims-{qid}.json", lambda: web_get(WIKIDATA, {
        "action": "wbgetentities", "ids": qid, "props": "claims|sitelinks",
        "sitefilter": "enwiki", "format": "json"}), directory)
    return ((answer or {}).get("entities") or {}).get(qid) or {}


def wikidata_labels(ids, directory=None):
    """{item: English label} for [ids], fifty to a call, cached by the set."""
    ids = sorted(set(ids))
    out = {}
    for i in range(0, len(ids), 50):
        chunk = ids[i:i + 50]
        digest = hashlib.sha256("|".join(chunk).encode()).hexdigest()[:12]
        answer = cached(f"wiki/wikidata-labels-{digest}.json", lambda chunk=chunk: web_get(
            WIKIDATA, {"action": "wbgetentities", "ids": "|".join(chunk), "props": "labels",
                       "languages": "en", "format": "json"}), directory)
        for q, e in ((answer or {}).get("entities") or {}).items():
            label = ((e.get("labels") or {}).get("en") or {}).get("value")
            if label:
                out[q] = label
    return out


def statements(entity, prop):
    """The values of [entity]'s [prop], in its order, deprecated ones left out."""
    out = []
    for claim in (entity.get("claims") or {}).get(prop, []):
        snak = claim.get("mainsnak") or {}
        if claim.get("rank") != "deprecated" and snak.get("snaktype") == "value":
            out.append((snak.get("datavalue") or {}).get("value"))
    return out


def item_ids(entity, prop):
    ids = [v.get("id") for v in statements(entity, prop) if isinstance(v, dict) and v.get("id")]
    ids = list(dict.fromkeys(ids))
    return ids[:WIKIDATA_CAST] if prop == "P161" else ids


def wikidata_lines(entity, directory=None):
    """[(label, value)] from Wikidata item [entity], in the order L2 has them."""
    wanted = {prop: item_ids(entity, prop) for _, prop in WIKIDATA_ITEMS}
    labels = wikidata_labels([q for ids in wanted.values() for q in ids], directory) \
        if any(wanted.values()) else {}
    years = [int(m.group(1)) for v in statements(entity, "P577") if isinstance(v, dict)
             for m in [re.match(r"[+]?(\d{4})-", str(v.get("time") or ""))] if m]
    minutes = None
    for v in statements(entity, "P2047"):
        unit = str((v or {}).get("unit") or "").rsplit("/", 1)[-1]
        if unit in MINUTES_IN:
            minutes = round(float(v.get("amount")) * MINUTES_IN[unit])
            break
    named = {label: ", ".join(labels[q] for q in wanted[prop] if q in labels)
             for label, prop in WIKIDATA_ITEMS}
    fields = [("Year", str(min(years)) if years else ""), ("Genres", named["Genres"]),
              ("Runtime", f"{minutes} minutes" if minutes else "")]
    fields += [(label, named[label]) for label, _ in WIKIDATA_ITEMS if label != "Genres"]
    return [(k, v) for k, v in fields if v]


def wikipedia_lead_whole(title, directory=None):
    """The whole lead of English Wikipedia article [title] as one
    paragraph of plain text, or ""."""
    safe = re.sub(r"[^A-Za-z0-9]+", "_", title)
    answer = cached(f"wiki/lead-{safe}.json", lambda: web_get(WIKIPEDIA, {
        "action": "query", "prop": "extracts", "exintro": 1, "explaintext": 1,
        "redirects": 1, "titles": title, "format": "json", "formatversion": 2}), directory)
    pages = ((answer or {}).get("query") or {}).get("pages") or []
    return " ".join(str((pages[0].get("extract") if pages else "") or "").split())


def wikipedia_lead(title, directory=None):
    """The lead of English Wikipedia article [title] as one paragraph of
    plain text, cut to about LEAD_CHARS at a sentence, or ""."""
    text = wikipedia_lead_whole(title, directory)
    return sentences_upto(text, LEAD_CHARS) if text else ""


def brief_prompt(title, year, imdb):
    """The searching model's question about the film named by [title],
    [year] and IMDb id [imdb]: a factual brief in BRIEF_SHAPE, and no
    recommendations."""
    return (
        f'Search the web for the film "{title}" ({year}), IMDb id {imdb} '
        f"(https://www.imdb.com/title/{imdb}/), and write a short factual brief about it.\n\n"
        "Make sure every page you use is about this film and not another work with the "
        "same name: check the year, the IMDb id or the director. Write only what the pages "
        "say, and guess nothing. Leave a field empty when the pages do not say. Do not "
        "recommend, list or compare other films or series.\n\n"
        "Answer JSON only, in exactly this shape:\n" + json.dumps(BRIEF_SHAPE, indent=1) +
        '\n\nIf you cannot find this film, answer {"found": false} and nothing else.')


BRIEF_SHAPE = {
    "found": True, "title": "", "year": 0,
    "kind": "what kind of film it is, in a few words",
    "premise": "the premise, in two sentences",
    "tone": "its tone and register, in one sentence, as reviewers describe it",
    "genres": [""], "director": [""], "writers": [""], "cast": ["up to six, leads first"],
    "country": [""], "language": [""], "runtime_minutes": 0,
    "sources": ["the URL of every page used"]}
BRIEF_SYSTEM = "You look up facts about films on the web and report them. JSON only."
# The searching model: Luna through OpenAI's own web search tool.
SEARCHER = os.environ.get("SEARCHER", "openai:gpt-6-luna")


def search_brief(title, year, imdb, directory=None, search=None):
    """The searching model's brief about the film, and what it cost, as
    one record, cached under the question's and the model's hash, so a
    film is searched once. [search] stands in for `providers.search`."""
    prompt = brief_prompt(title, year, imdb)
    engine = os.environ.get("SEARCH_ENGINE", "")
    spec = f"{SEARCHER}\n{engine}" if engine else SEARCHER
    digest = hashlib.sha256(f"{spec}\n{prompt}".encode()).hexdigest()[:12]

    def fetch():
        start = time.monotonic()
        reply = (search or providers.search)(SEARCHER, prompt, BRIEF_SYSTEM)
        return {"model": SEARCHER, "engine": engine or None, "imdb": imdb, "title": title, "year": year,
                "brief": reply["json"], "seconds": round(time.monotonic() - start, 1),
                **{k: reply.get(k) for k in ("input_tokens", "output_tokens", "searches",
                                             "urls", "cost", "cost_source")}}
    return cached(f"briefs/{imdb}-{digest}.json", fetch, directory)


def joined(value):
    """A brief's field as text: a list joined with commas, else the value."""
    if isinstance(value, list):
        return ", ".join(str(v).strip() for v in value if str(v or "").strip())
    return " ".join(str(value or "").split())


def brief_lines(brief):
    """The labelled lines of a brief, in the order the other sources have
    them, or "" when the brief found nothing. The URLs are not sent."""
    if not isinstance(brief, dict) or brief.get("found") is False:
        return ""
    minutes = brief.get("runtime_minutes")
    fields = [("Kind", joined(brief.get("kind"))), ("Premise", joined(brief.get("premise"))),
              ("Tone", joined(brief.get("tone"))),
              ("Year", str(brief.get("year")) if brief.get("year") else ""),
              ("Genres", joined(brief.get("genres"))),
              ("Runtime", f"{minutes} minutes" if isinstance(minutes, (int, float))
               and not isinstance(minutes, bool) and minutes > 0 else ""),
              ("Original language", joined(brief.get("language"))),
              ("Country", joined(brief.get("country"))),
              ("Director", joined(brief.get("director"))),
              ("Writers", joined(brief.get("writers"))), ("Cast", joined(brief.get("cast")))]
    return "\n".join(f"{k}: {v}" for k, v in fields if v)


def sourced_facts(source, d, directory=None, title=None, year=None, search=None):
    """The told levels' facts about TMDB film [d] from [source] (C, W, CW
    or S), and the record of what each source had: {"imdb", "cinemeta",
    "wikidata", "article", "notes"}, and for S the `brief`. The text is ""
    when the source has nothing. S asks the searching model about [title]
    and [year] and the IMDb id; [search] stands in for it in a test."""
    imdb = imdb_of(d, directory)
    found = {"source": source, "imdb": imdb, "cinemeta": False, "wikidata": None,
             "article": None, "notes": []}
    if not imdb:
        found["notes"].append(f"no IMDb id, so {source} has nothing")
        return "", found
    if source == "S":
        found["brief"] = search_brief(title, year, imdb, directory, search)
        text = brief_lines(found["brief"].get("brief"))
        if not text:
            found["notes"].append("the search found nothing, so the question is T0's")
        return text, found
    overview, c_fields, w_fields, lead = "", [], [], ""
    if "C" in source:
        meta = cinemeta_meta(imdb, directory)
        found["cinemeta"] = bool(meta)
        overview, c_fields = cinemeta_lines(meta) if meta else ("", [])
        if not meta:
            found["notes"].append("no Cinemeta entry")
        elif not overview:
            found["notes"].append("no description on Cinemeta")
    if "W" in source:
        qid = wikidata_qid(imdb, directory)
        found["wikidata"] = qid
        entity = wikidata_entity(qid, directory) if qid else {}
        w_fields = wikidata_lines(entity, directory) if entity else []
        article = ((entity.get("sitelinks") or {}).get("enwiki") or {}).get("title")
        found["article"] = article
        lead = wikipedia_lead(article, directory) if article else ""
        if not qid:
            found["notes"].append("no Wikidata item with this IMDb id")
        if not article:
            found["notes"].append("no English Wikipedia article")
    if source == "C":
        lines = ([f"Overview: {overview or '(none)'}"] if meta else []) + \
            [f"{k}: {v}" for k, v in c_fields]
    elif source == "W":
        lines = ([f"Summary: {lead}"] if lead else []) + [f"{k}: {v}" for k, v in w_fields]
    else:
        have = {k for k, _ in c_fields} | ({"Original language"} if any(
            k == "Language" for k, _ in c_fields) else set())
        lines = ([f"Overview: {overview or '(none)'}"] if found["cinemeta"] else []) + \
            [f"{k}: {v}" for k, v in c_fields] + \
            [f"{k}: {v}" for k, v in w_fields if k not in have] + \
            ([f"Summary: {lead}"] if lead else [])
    text = "\n".join(lines)
    if not text:
        found["notes"].append(f"{source} has nothing, so the question is T0's")
    return text, found


# --- the description --------------------------------------------------------

def variants(*names):
    """Every spelling of the film's name to scrub: each name, without a
    leading article, the part before a colon, and a plural title's
    singular (Wave Twisters' overview names "the Wave Twister"). Longest
    first."""
    out = set()
    for name in names:
        name = str(name or "").strip()
        for v in (name, re.sub(r"^(the|a|an)\s+", "", name, flags=re.I),
                  name.split(":")[0].strip()):
            if len(v) >= 3:
                out.add(v)
                if " " in v and re.search(r"[^s]s$", v):
                    out.add(v[:-1])
    return sorted(out, key=len, reverse=True)


def scrub(text, names):
    """[text] with each of [names] replaced by "this film".

    A name of two words or more is matched without regard to case. A
    one-word name is matched only as written or in capitals, so the title
    Heat takes "Heat" and "HEAT" and leaves "the heat of the night"
    alone. An article before the name goes with it ("the Wave Twister"
    is "this film", not "the this film"). A replacement that starts a
    sentence is capitalised.
    """
    text = str(text or "")
    for name in names:
        # Curly and straight apostrophes are one character here.
        pattern = re.escape(name).replace("'", "['’]")
        if " " in name:
            pattern, flags = f"(?:{pattern})", re.I
        else:
            pattern, flags = f"(?:{pattern}|{re.escape(name.upper())})", 0
        regex = re.compile(r"(?<!\w)(?:(?:[Tt]he|[Aa]n?)\s+)?" + pattern + r"(?!\w)", flags)

        def put(m):
            starts = re.search(r"(^|[.!?:\"]\s*|\n\s*)$", m.string[:m.start()])
            return "This film" if starts else SUBJECT
        text = regex.sub(put, text)
    return text


def clean(text):
    """Review text as prose: no HTML, no markdown emphasis, one space."""
    text = html.unescape(re.sub(r"<[^>]+>", " ", str(text or "")))
    text = re.sub(r"[*_#>]+", "", text)
    return " ".join(text.split())


def excerpt(text, limit=REVIEW_CHARS):
    """[text] cut at a word boundary to about [limit] characters."""
    if len(text) <= limit:
        return text
    cut = text[:limit].rsplit(" ", 1)[0]
    return cut.rstrip(",;:-") + " ..."


def describe(d, level, overview=True):
    """The description of TMDB detail [d] at [level], before scrubbing,
    and the notes on what TMDB lacked. Without [overview], the overview
    line is left out (T2b)."""
    notes = []
    lines = [f"Overview: {d.get('overview') or '(none)'}"] if overview else []
    keywords = [k["name"] for k in (d.get("keywords") or {}).get("keywords", [])]
    reviews = [clean(r.get("content")) for r in (d.get("reviews") or {}).get("results", [])]
    reviews = [r for r in reviews if r]
    if not keywords:
        notes.append("no keywords on TMDB")
    if not reviews:
        notes.append("no reviews on TMDB, so L3 is L2")
    if level >= 2:
        crew = (d.get("credits") or {}).get("crew", [])
        cast = sorted((d.get("credits") or {}).get("cast", []), key=lambda c: c.get("order", 99))
        spoken = {s.get("iso_639_1"): s.get("english_name") for s in d.get("spoken_languages", [])}
        directors = list(dict.fromkeys(c["name"] for c in crew if c.get("job") == "Director"))
        writers = list(dict.fromkeys(c["name"] for c in crew if c.get("department") == "Writing"))
        fields = [
            ("Year", (d.get("release_date") or "")[:4]),
            ("Genres", ", ".join(g["name"] for g in d.get("genres", []))),
            ("Runtime", f"{d['runtime']} minutes" if d.get("runtime") else ""),
            ("Original language", spoken.get(d.get("original_language"))
             or d.get("original_language") or ""),
            ("Country", ", ".join(c["name"] for c in d.get("production_countries", []))),
            ("Director", ", ".join(directors)),
            ("Writers", ", ".join(writers)),
            ("Cast", ", ".join(c["name"] for c in cast[:CAST])),
            ("Keywords", ", ".join(keywords))]
        lines += [f"{k}: {v}" for k, v in fields if v]
    if level >= 3 and reviews:
        chosen = sorted(reviews, key=len, reverse=True)[:REVIEWS]
        lines.append("What reviewers wrote:")
        lines += [f'- "{excerpt(r)}"' for r in chosen]
    return "\n".join(lines), notes


def subject(target, directory=None, nameless=False, rewrite=None, tmdb_id=None, card=None,
            told=(), facts="tmdb", search=None):
    """Everything the bench needs about [target]: TMDB's detail, the names
    to scrub, and the scrubbed description at each level, with notes.

    With [nameless], the levels N1 to N4 too (see [nameless_levels]);
    [rewrite] stands in for the rewriting model, for a test. [tmdb_id],
    when the key gives one, is the film; otherwise TMDB is searched by
    title and year. [told] names the told levels beyond T2 to build
    (T2L, T3); T3 needs [card]. [facts] other than "tmdb" takes the
    facts of T2, T2a and T2c from that source (`sourced_facts`), and
    builds no told level that would send TMDB's. S names the film to the
    searching model by the key's title and year and the IMDb id;
    [search] stands in for that model in a test."""
    if facts != "tmdb" and set(told) - set(SOURCED):
        raise LookupError(f"FACTS={facts} sends only {', '.join(SOURCED)}, not {', '.join(told)}")
    title, year = name_and_year(target)
    movie_id = tmdb_id or find(title, year, directory)
    if movie_id is None:
        raise LookupError(f"TMDB has no film {target}")
    d = details(movie_id, directory)
    names = variants(title, d.get("title"), d.get("original_title"))
    levels, notes = {}, []
    for level in (1, 2, 3):
        text, notes = describe(d, level)
        levels[level] = scrub(text, names)
    subj = {"target": target, "tmdb_id": movie_id, "title": title, "year": year,
            "names": names, "levels": levels, "notes": notes,
            "told": describe(d, 2)[0], "told_no_overview": describe(d, 2, overview=False)[0],
            "date": d.get("release_date") or "",
            "director": [c["name"] for c in d.get("credits", {}).get("crew", [])
                         if c.get("job") == "Director"], "facts": facts}
    if facts != "tmdb":
        # The told levels' facts from another source: nothing TMDB wrote
        # is left where a told level could send it.
        subj["told"], subj["sourced"] = sourced_facts(facts, d, directory, title, year, search)
        subj["told_no_overview"] = None
        subj["notes"] = list(subj["sourced"]["notes"])
    if "T2L" in told or "T3" in told:
        if "T3" in told and not str(card or "").strip():
            raise LookupError(f"{target}: the key has no card, so there is no T3")
        told_levels(subj, d, directory, card if "T3" in told else None)
    if nameless:
        nameless_levels(subj, d, directory, rewrite or rewrite_with_model)
    return subj


def told_levels(subj, d, directory, card=None):
    """Add T2L, and T3 when there is a [card], to [subj]: the L2 facts
    with the title, then the principals' earlier films by name, then
    the card."""
    t2l = subj["told"] + "\n" + "\n".join(lineage(d, directory, named=True))
    subj["told_levels"] = {"T2L": t2l}
    if card:
        subj["told_levels"]["T3"] = f"{t2l}\n{CARD_HEADING}\n{str(card).strip()}"
    return subj


# --- the nameless levels ------------------------------------------------------

REWRITE_SYSTEM = "You edit text exactly as asked. JSON only."


def rewrite_prompt(text, known, keywords=None):
    """The rewriter's instruction for [text]. [known] are names from the
    credits, given as examples of what to remove. With [keywords], it is
    also asked which keywords to drop."""
    ask_keywords = (
        "\n\nThen look at these keywords: " + json.dumps(keywords, ensure_ascii=False) +
        "\nList, copied exactly, every keyword that names the film, a franchise or "
        "series, a person (an adjective made from a person's name counts, such as "
        "'kafkaesque'), a character, or a source work (a book, story, comic or game)."
        if keywords is not None else "")
    shape = ('{"text":"...","drop_keywords":["..."]}' if keywords is not None
             else '{"text":"..."}')
    return (
        "Rewrite the text below so that it names nobody and nothing particular. Replace "
        "every personal name, nickname, character name, company, studio, band, label and "
        "place-specific proper noun (a city, a region, a street, a building, a festival, an "
        "institution) with a neutral description of its role, such as \"a detective\", "
        "\"the daughter\", \"a studio\", \"a city\", \"a festival\". Replace the title "
        "of a book, story, comic or game the film is based on with a neutral description, "
        "such as \"a short story\". Use the same description for the same name each time. "
        "Change nothing else: keep every other word, the order, the tense and the "
        "punctuation, and add no comment. Leave the words \"this film\" as they are. "
        "Titles of other films may stay.\n\nNames from the credits, as examples of what "
        "to remove: " + ", ".join(known) + "\n\nText:\n<<<\n" + text + "\n>>>" + ask_keywords +
        "\n\nAnswer JSON only: " + shape)


def rewrite_with_model(prompt):
    """The rewriter's parsed answer to [prompt], as a dict with `text`."""
    reply = providers.ask(REWRITER, prompt, REWRITE_SYSTEM)
    answer = reply["json"]
    if not isinstance(answer, dict) or not isinstance(answer.get("text"), str) \
            or not answer["text"].strip():
        raise ValueError("the rewriter did not answer with a text")
    return {"text": answer["text"], "drop_keywords": answer.get("drop_keywords") or [],
            "cost": reply.get("cost"), "model": REWRITER}


def tidy(text):
    """[text] without the doubled article a replacement can leave behind
    ("at the a festival")."""
    return re.sub(r"\b(?:[Tt]he|[Aa]n?) (an?|the) ", r"\1 ", text)


def rewritten(movie_id, kind, prompt, rewrite, directory=None):
    """[rewrite]'s answer to [prompt], cached under the prompt's hash."""
    digest = hashlib.sha256(prompt.encode()).hexdigest()[:12]
    return cached(f"rewrite/{movie_id}-{kind}-{digest}.json", lambda: rewrite(prompt), directory)


def initials(name):
    """`HPL` for `H.P. Lovecraft`, or None for a name of fewer than three parts."""
    parts = [p for p in re.split(r"[\s.]+", name) if p]
    return "".join(p[0].upper() for p in parts) if len(parts) >= 3 else None


def credit_names(d):
    """Every person and character name in TMDB detail [d], and a person's
    initials where they make three letters or more (critics call
    Lovecraft "HPL"), longest first."""
    credits = d.get("credits") or {}
    out = set()
    for c in credits.get("cast", []) + credits.get("crew", []):
        out.add(str(c.get("name") or "").strip())
        out.add(initials(str(c.get("name") or "")) or "")
    for c in credits.get("cast", []):
        for part in re.split(r"\s*/\s*", str(c.get("character") or "")):
            out.add(part.strip())
    # Sorted fully: the list is part of the prompt, and the prompt's hash
    # is the cache key, so the same film must give the same list every run.
    return sorted((n for n in out if len(n) >= 3), key=lambda n: (-len(n), n))


def left_names(text, d):
    """The parts and initials of person names from [d]'s credits still in
    [text], as whole words, written as in the credits. Character names are
    left out: many are plain words ("The Man", "Bishop")."""
    credits = d.get("credits") or {}
    people = {str(c.get("name") or "") for c in credits.get("cast", []) + credits.get("crew", [])}
    parts = {p for n in people for p in re.split(r"[\s.]+", n)
             if len(p) >= 3 and p[0].isupper() and p not in ("The", "And")}
    parts |= {i for n in people for i in [initials(n)] if i}
    return sorted(p for p in parts if re.search(r"(?<!\w)" + re.escape(p) + r"(?!\w)", text))


def capitals_kept(before, after):
    """Capitalised words in [before] that do not start a sentence and are
    still in [after]: proper nouns the rewriter may have missed, for a
    reader to check by eye."""
    found = set()
    for sentence in re.split(r"(?<=[.!?:])\s+|\n+", before):
        for word in re.findall(r"[\w'’-]+", sentence)[1:]:
            if word[0].isupper():
                found.add(word)
    return sorted(w for w in found
                  if re.search(r"(?<!\w)" + re.escape(w) + r"(?!\w)", after))


def similarity(before, after):
    """How much of [before] the rewrite kept, word for word, 0 to 1."""
    return difflib.SequenceMatcher(None, before.split(), after.split()).ratio()


def earlier_films(credits, role, before, exclude_id, n=LINEAGE_FILMS):
    """Up to [n] films from a person's [credits] in [role] ("director" or
    "writer"), released before date [before], most voted first, as
    `Title (Year)`."""
    crew = credits.get("crew", [])
    if role == "director":
        mine = [c for c in crew if c.get("job") == "Director"]
    else:
        mine = [c for c in crew if c.get("department") == "Writing" and c.get("job") in WRITER_JOBS]
    out, seen = [], set()
    for c in sorted(mine, key=lambda c: (-(c.get("vote_count") or 0), c.get("release_date") or "")):
        date = c.get("release_date") or ""
        if c.get("id") == exclude_id or c.get("id") in seen or not date or date >= before:
            continue
        seen.add(c.get("id"))
        out.append(f"{c.get('title')} ({date[:4]})")
        if len(out) == n:
            break
    return out


def principals(d):
    """[(role, person id)]: each director, then each screenwriter who is
    not a director."""
    crew = (d.get("credits") or {}).get("crew", [])
    directors = list(dict.fromkeys(c["id"] for c in crew if c.get("job") == "Director"))
    writers = list(dict.fromkeys(c["id"] for c in crew if c.get("department") == "Writing"
                                 and c.get("job") in WRITER_JOBS and c["id"] not in directors))
    return [("director", p) for p in directors] + [("writer", p) for p in writers]


def lineage(d, directory=None, named=False):
    """One line per principal of TMDB detail [d], naming their earlier
    films. The principal is never named, unless [named] is set and there
    is more than one of that role: then "the co-director Ada Reel"
    says whose films they are."""
    people = principals(d)
    directors = sum(1 for role, _ in people if role == "director")
    writers = len(people) - directors
    crew = (d.get("credits") or {}).get("crew", [])
    name_of = {c.get("id"): c.get("name") for c in crew}
    found = []
    for role, person in people:
        films = earlier_films(person_credits(person, directory), role,
                              d.get("release_date") or "9999", d.get("id"))
        # Two co-directors with the same earlier films are one line.
        same = next((f for f in found if f[0] == role and f[2] == films), None)
        if same:
            same[1] += 1
            same[3].append(name_of.get(person))
        else:
            found.append([role, 1, films, [name_of.get(person)]])
    lines = []
    for role, count, films, who_named in found:
        many = (directors if role == "director" else writers) > 1
        if named and many and all(who_named):
            who = (f"the co-{role}s {' and '.join(who_named)}" if count > 1
                   else f"the co-{role} {who_named[0]}")
        else:
            who = (f"the co-{role}s" if count > 1 else f"a co-{role}") if many else f"the {role}"
        if films:
            lines.append(f"From {who} of: {', '.join(films)}.")
        else:
            lines.append(f"{who[0].upper()}{who[1:]}: A first feature.")
    return lines


def sections(text):
    """[(level, heading, body)] of a Wikipedia plain-text extract. The
    lead is level 1 with no heading."""
    out, level, heading, body = [], 1, "", []
    for line in text.splitlines():
        found = re.match(r"^(=+)\s*(.*?)\s*\1\s*$", line)
        if found:
            out.append((level, heading, "\n".join(body).strip()))
            level, heading, body = len(found.group(1)) - 1, found.group(2), []
        else:
            body.append(line)
    out.append((level, heading, "\n".join(body).strip()))
    return out


def notice_parts(text):
    """[(heading, body)]: the article's sections on style, themes,
    production and reception, with their subsections. Never the lead,
    the plot or the cast."""
    out, inside = [], None
    for level, heading, body in sections(text):
        if inside is not None and level > inside:
            if body and not NOT_NOTICES.search(heading):
                out[-1] = (out[-1][0], (out[-1][1] + "\n" + body).strip())
            continue
        inside = None
        if heading and NOTICE_HEADINGS.search(heading) and not NOT_NOTICES.search(heading):
            out.append((heading, body))
            inside = level
    return [(h, " ".join(b.split())) for h, b in out if b.strip()]


def sentences_upto(text, limit):
    """Whole sentences of [text] up to about [limit] characters; a first
    sentence longer than that is cut at a word."""
    out = ""
    pieces = re.split(r"(?<=[.!?])\s+", text)
    joined = []
    for piece in pieces:
        if joined and re.search(r"(?<!\w)(?:" + "|".join(ABBREVIATIONS) + r"|[A-Z])\.$", joined[-1]):
            joined[-1] += " " + piece
        else:
            joined.append(piece)
    for sentence in joined:
        if len(out) + len(sentence) + 1 > limit:
            break
        out = f"{out} {sentence}".strip()
    return out or excerpt(text, limit)


def notices(parts, limit=NOTICE_CHARS):
    """[parts] cut to about [limit] characters in all, shared evenly; a
    short part leaves its share to the others."""
    order = sorted(range(len(parts)), key=lambda i: len(parts[i][1]))
    cut, left = {}, limit
    for done, i in enumerate(order):
        heading, body = parts[i]
        share = left // (len(parts) - done) - len(heading) - 4
        cut[i] = sentences_upto(body, max(share, 80))
        left -= len(cut[i]) + len(heading) + 4
    return [(parts[i][0], cut[i]) for i in range(len(parts)) if cut[i]]


def nameless_one(subj, d, directory, rewrite):
    """N1 for [subj], and the record of how it was made: the overview
    before and after rewriting, and the keywords dropped."""
    names, known = subj["names"], credit_names(d)
    keywords = [k["name"] for k in (d.get("keywords") or {}).get("keywords", [])]
    overview = scrub(d.get("overview") or "", names)
    first = rewritten(subj["tmdb_id"], "overview",
                      rewrite_prompt(overview, known, keywords), rewrite, directory)
    after = tidy(scrub(first["text"], names))
    asked_off = {str(k).strip().lower() for k in first.get("drop_keywords") or []}
    credits = d.get("credits") or {}
    surnames = {n.split()[-1].lower() for c in credits.get("cast", []) + credits.get("crew", [])
                for n in [str(c.get("name") or "")] if len(n.split()) > 1 and len(n.split()[-1]) >= 5}
    # Dropped: what the rewriter named, a keyword with the title in it, and
    # one with a credited person's surname in it ("lovecraftian").
    dropped = [k for k in keywords if k.strip().lower() in asked_off
               or scrub(k, names) != k or any(n in k.lower() for n in surnames)]
    kept = [k for k in keywords if k not in dropped]
    spoken = {s.get("iso_639_1"): s.get("english_name") for s in d.get("spoken_languages", [])}
    fields = [
        ("Year", (d.get("release_date") or "")[:4]),
        ("Genres", ", ".join(g["name"] for g in d.get("genres", []))),
        ("Runtime", f"{d['runtime']} minutes" if d.get("runtime") else ""),
        ("Original language", spoken.get(d.get("original_language"))
         or d.get("original_language") or ""),
        ("Country", ", ".join(c["name"] for c in d.get("production_countries", []))),
        ("Keywords", ", ".join(kept))]
    n1 = "\n".join([f"Overview: {after or '(none)'}"] + [f"{k}: {v}" for k, v in fields if v])
    record = {"overview": {"before": overview, "after": after,
                           "kept": round(similarity(overview, after), 2),
                           "names_left": left_names(after, d),
                           "capitals_kept": capitals_kept(overview, after)},
              "keywords_dropped": dropped, "rewriter": first.get("model")}
    return n1, record


def nameless_levels(subj, d, directory, rewrite):
    """Add N1 to N4 to [subj], and what they were made from under
    `nameless`: the overview and notices before and after rewriting."""
    names, known = subj["names"], credit_names(d)
    n1, record = nameless_one(subj, d, directory, rewrite)
    lines = lineage(d, directory)
    n2 = n1 + "\n" + "\n".join(lines)
    record.update(lineage=lines, notices=None)
    article = wikipedia_title(subj["tmdb_id"], directory)
    parts = notice_parts(wikipedia_text(article, directory)) if article else []
    if not article:
        subj["notes"].append("no English Wikipedia article, so N3 is N1")
    elif not parts:
        subj["notes"].append(f"the Wikipedia article {article!r} has no style, themes, "
                             f"production or reception sections, so N3 is N1")
    if parts:
        cut = notices(parts)
        before = scrub("\n".join(f"{h}: {b}" for h, b in cut), names)
        second = rewritten(subj["tmdb_id"], "notices", rewrite_prompt(before, known),
                           rewrite, directory)
        text = tidy(scrub(second["text"], names))
        block = "What has been written about it:\n" + "\n".join(
            f"- {line.strip()}" for line in text.splitlines() if line.strip())
        n3, n4 = n1 + "\n" + block, n2 + "\n" + block
        record["notices"] = {"article": article, "sections": [h for h, _ in parts],
                             "before": before, "after": text,
                             "kept": round(similarity(before, text), 2),
                             "names_left": left_names(text, d),
                             "capitals_kept": capitals_kept(before, text)}
    else:
        n3, n4 = n1, n2
    subj["levels"].update({"N1": n1, "N2": n2, "N3": n3, "N4": n4})
    subj["nameless"] = record
    return subj


# --- asking and judging -----------------------------------------------------

def itself(subj):
    """An index that answers only to the target, by any of its names."""
    return titles.build_index([{"title": subj["title"], "year": subj["year"],
                                "aka": subj["names"]}])


def is_target(subj, title, year):
    if not str(title or "").strip() or str(title).strip().lower() == "unknown":
        return False
    return titles.lookup(itself(subj), title, year) is not None


def recognise(spec, subj, level):
    """The separate call: which film is this? Shares nothing with the answer."""
    out = {"title": None, "year": None, "recognised": False, "seconds": None,
           "cost": None, "error": None}
    start = time.monotonic()
    try:
        reply = providers.ask(spec, recognition_prompt(subj["levels"][level]), RECOGNISE_SYSTEM)
        out["cost"] = reply.get("cost")
        answer = reply["json"]
        if isinstance(answer, list) and answer:
            answer = answer[0]
        if not isinstance(answer, dict):
            raise ValueError("not an object")
        out["title"], out["year"] = answer.get("title"), answer.get("year")
        out["recognised"] = is_target(subj, out["title"], out["year"])
    except ValueError as e:
        out["error"] = f"malformed answer: {type(e).__name__}"
    except Exception as e:
        out["error"] = bench_env.describe(e, 200)
    out["seconds"] = time.monotonic() - start
    return out


def drop_itself(record, subj):
    """Take the target out of [record]'s suggestions, under any of its
    names, keeping what was taken in `itself` (`recommend_bench.drop_itself`)."""
    return rb.drop_itself(record, itself(subj))


def knowledge(spec, subj):
    """The T0 probe, a separate call: title and year only, who directed
    it and what is it about (`knowledge_edge.ask`). `known` is True when
    the director is right and the premise does not admit to knowing
    nothing (`unknown_screen.admits_nothing`), False when the model
    does not know the film, and None when the call failed."""
    import knowledge_edge as ke, unknown_screen as us
    film = {"id": subj["tmdb_id"], "title": subj["title"],
            "date": subj.get("date") or f"{subj['year']}", "directors": subj["director"]}
    r = ke.ask(spec, film)
    out = {k: r.get(k) for k in ("director", "premise", "verdict", "seconds", "cost", "error")}
    out["admits_nothing"] = None if r.get("error") else us.admits_nothing(r.get("premise"))
    out["known"] = None if r.get("error") else (r.get("verdict") == "right"
                                               and not out["admits_nothing"])
    return out


def ask(spec, subj, level, run):
    """One answer, and its recognition check or knowledge probe, as one record."""
    record = rb.ask(spec, subj["target"], question(subj, level), script="blind_bench.py",
                    keep=("knows",) if level == "T2c" else ())
    record.update(level=level, run=run, notes=subj["notes"], facts=subj.get("facts", "tmdb"))
    drop_itself(record, subj)
    # Told the title, there is nothing to recognise.
    record["recognition"] = None if level in TOLD else recognise(spec, subj, level)
    if level in PROBED:
        record["knowledge"] = knowledge(spec, subj)
    return record


def collect(spec, subjects, log, levels=None, runs=None):
    records = []
    for subj in subjects:
        for level in levels or LEVELS:
            for run in range(RUNS if runs is None else runs):
                record = ask(spec, subj, level, run)
                log.write(record)
                records.append(record)
                if record["error"]:
                    print(f"    {subj['target']} {label(level)}: {record['error'][:90]}")
                time.sleep(PAUSE)
    return records


def failed(error):
    """True for a call that failed, False for an answer, even a bad one."""
    return bool(error) and error != "only the film itself" and not str(error).startswith("malformed")


def again(records, subjects, log):
    """[records] with every failed call asked again: a failed answer is
    asked again whole, and a failed recognition call alone. Each record
    is written to [log], so the new file holds the whole set."""
    by_target = {s["target"]: s for s in subjects}
    out = []
    for r in records:
        subj = by_target[r["target"]]
        if failed(r.get("error")) and r.get("facts", "tmdb") != subj.get("facts", "tmdb"):
            raise ValueError(f"{r['target']} was asked with FACTS={r.get('facts', 'tmdb')}; "
                             f"ask it again with the same")
        if failed(r.get("error")):
            r = ask(r["model"], subj, r["level"], r["run"])
            time.sleep(PAUSE)
        elif failed((r.get("recognition") or {}).get("error")):
            r = {**r, "recognition": recognise(r["model"], subj, r["level"])}
            time.sleep(PAUSE)
        elif failed((r.get("knowledge") or {}).get("error")):
            r = {**r, "knowledge": knowledge(r["model"], subj)}
            time.sleep(PAUSE)
        log.write(r)
        out.append(r)
    return out


# --- scoring ------------------------------------------------------------------

def knows_agreement(records):
    """How T2c's own `knows` compares with the knowledge probe asked
    beside it: (said it knows, the probe found it known, agreed, compared).
    Only answers with both a true-or-false `knows` and a probe that
    answered are compared; the first two count those answers too."""
    both = [(r.get("knows"), (r.get("knowledge") or {}).get("known")) for r in records]
    both = [(k, p) for k, p in both if isinstance(k, bool) and isinstance(p, bool)]
    return (sum(k for k, _ in both), sum(p for _, p in both),
            sum(k == p for k, p in both), len(both))


def is_obscure(target):
    return name_and_year(target)[0] in OBSCURE


def lifts(result, keys):
    """(obscure lift, all lift, scored obscure, scored all) from an rb.score result."""
    got = {t: row["match"] - row["chance"] for t, row in result["targets"].items()
           if row["match"] is not None}
    obscure = [v for t, v in got.items() if is_obscure(t)]
    return (statistics.fmean(obscure) if obscure else None,
            statistics.fmean(got.values()) if got else None,
            len(obscure), len(got))


def record_lift(record, keys):
    """One answer's lift: mean match of its rated titles over the key's
    chance, or None when it names nothing the key rates."""
    key = keys[record["target"]]
    found = [e for s in record.get("suggestions") or []
             for e in [titles.lookup(key["index"], s.get("title"), s.get("year"))] if e]
    return statistics.fmean(e["match"] for e in found) / 10 - key["chance"] if found else None


def split(records, keys):
    """Per-answer lift: over every answer, and split by whether the
    separate call named the film. Answers {group: {"obscure": (mean, n),
    "all": (mean, n), "films": k, "obscure_films": k}}, where n counts
    answers with a lift and k the films they are about."""
    out = {}
    for group, wanted in (("all answers", None), ("recognised", True),
                          ("not recognised", False)):
        # A recognition call that failed says nothing either way, so its
        # answer counts only among all answers.
        mine = [r for r in records if wanted is None
                or (not (r.get("recognition") or {}).get("error")
                    and (r.get("recognition") or {}).get("recognised") is wanted)]
        got = [(r["target"], record_lift(r, keys)) for r in mine]
        got = [(t, v) for t, v in got if v is not None]
        obscure = [v for t, v in got if is_obscure(t)]
        out[group] = {"obscure": (statistics.fmean(obscure) if obscure else None, len(obscure)),
                      "all": (statistics.fmean(v for _, v in got) if got else None, len(got)),
                      "films": len({t for t, _ in got}),
                      "obscure_films": len({t for t, _ in got if is_obscure(t)})}
    return out


def spread(records, keys, reality):
    """The per-run means of [records]: {"obscure": [...], "all": [...]},
    one lift per run that scored, in run order. A run missing a target
    still gives its mean, as `lifts` does; the table names missing
    targets."""
    out = {"obscure": [], "all": []}
    for run in sorted({r.get("run") for r in records}, key=lambda v: (v is None, v)):
        mine = [r for r in records if r.get("run") == run]
        ob, al, _, _ = lifts(rb.score("", mine, keys, reality), keys)
        if ob is not None:
            out["obscure"].append(ob)
        if al is not None:
            out["all"].append(al)
    return out


def range_text(values):
    """`0.29-0.32, sd 0.015` for per-run means, or "" for fewer than two."""
    if len(values) < 2:
        return ""
    return f"{min(values):.2f}-{max(values):.2f}, sd {statistics.stdev(values):.3f}"


def table(by_model, keys, reality):
    """The printed rows, one per model and level, and the pool."""
    lines, pool = [], []
    f = lambda v: f"{v:+.2f}" if v is not None else "  -- "
    lines.append(f"{'model':40} lvl  obscure  all7  scored  recognised  itself  in key  "
                 f"$ answer+check")
    for model, records in by_model.items():
        # One row per level and fact source: an answer saved before FACTS
        # existed was given TMDB's.
        for level, facts in sorted({(r["level"], r.get("facts") or "tmdb") for r in records},
                                   key=lambda lf: (isinstance(lf[0], str), str(lf[0]), lf[1])):
            mine = [r for r in records if r["level"] == level
                    and (r.get("facts") or "tmdb") == facts]
            result = rb.score(model, mine, keys, reality)
            pool += result["pool"]
            ob, al, nob, nal = lifts(result, keys)
            seen = sum(bool((r.get("recognition") or {}).get("recognised")) for r in mine)
            known = sum(bool((r.get("knowledge") or {}).get("known")) for r in mine)
            # Told the title, nothing was asked to recognise it. At T0 the
            # column is how many answers came with the film known.
            seen_text = (f"k {known}/{len(mine)}" if level in PROBED
                         else " --  " if level in TOLD else f"{seen}/{len(mine)}")
            selfs = sum(len(r.get("itself") or []) for r in mine)
            costs = [(r.get("cost") or 0) + ((r.get("recognition") or {}).get("cost") or 0)
                     + ((r.get("knowledge") or {}).get("cost") or 0) for r in mine]
            shown = label(level) if facts == "tmdb" else f"{label(level)}/{facts}"
            lines.append(f"{model:40} {shown:3} {f(ob)}  {f(al)}  {nal}/{len(keys)}     "
                         f"{seen_text}       {selfs:3}    "
                         f"{result['in_key'] if result['in_key'] is not None else 0:.2f}   "
                         f"{statistics.fmean(costs):.4f}")
            if result["missing"]:
                lines.append(f"{'':45}{rb.summary(result)}")
            if level == "T2c":
                said, probe, agreed, compared = knows_agreement(mine)
                lines.append(f"{'':45}knows: said yes {said}, probe known {probe}, "
                             f"agreed {agreed} of {compared}")
            runs = spread(mine, keys, reality)
            if len(runs["obscure"]) > 1:
                lines.append(f"{'':45}per run         obscure {range_text(runs['obscure'])}  "
                             f"all {range_text(runs['all'])}")
            for group, s in ([] if level in TOLD else split(mine, keys).items()):
                lines.append(f"{'':45}{group:15} obscure {f(s['obscure'][0])} "
                             f"({s['obscure'][1]} answers, {s['obscure_films']} films)  "
                             f"all {f(s['all'][0])} ({s['all'][1]} answers, {s['films']} films)")
    return lines, pool


def briefs_for(out, tmdb_ids, directory=None, search=None):
    """S's brief for each TMDB film in [tmdb_ids], with no question after
    it, written to [out] as one JSON object by IMDb id. The film is named
    by TMDB's title, its year and its IMDb id, and nothing else of TMDB's
    is sent. Answers the printed lines."""
    lines, shown = [], {}
    for movie_id in tmdb_ids:
        d = details(movie_id, directory)
        year = int((d.get("release_date") or "0")[:4] or 0)
        imdb = imdb_of(d, directory)
        if not imdb:
            lines.append(f"{movie_id}: no IMDb id, no brief")
            continue
        record = search_brief(d.get("title"), year, imdb, directory, search)
        shown[imdb] = {"tmdb_id": movie_id, **record}
        cost = record.get("cost")
        lines.append(f"{d.get('title')} ({year}) {imdb}: {record.get('searches')} searches, "
                     f"{len(record.get('urls') or [])} URLs, "
                     f"{'$%.4f' % cost if cost is not None else 'no cost'}, "
                     f"{record.get('seconds')} s, found {(record.get('brief') or {}).get('found')}")
    with open(out, "w", encoding="utf-8") as f:
        json.dump(shown, f, ensure_ascii=False, indent=1)
    lines.append(f"the briefs are in {out}")
    return lines


def main(argv):
    keys = rb.load_keys()
    if not keys:
        sys.exit(f"no answer keys found in {rb.keys_path()}")
    reality = rb.Reality(rb.exists_on_tmdb if rb.TMDB else None)
    if argv and argv[0] == "--rescore":
        by_model = {}
        for path in argv[1:]:
            for record in run_log.read(path):
                if record.get("script") == "blind_bench.py":
                    by_model.setdefault(record["model"], []).append(record)
        lines, _ = table(by_model, keys, reality)
        print("\n".join(lines))
        return
    bench_env.require("TMDB", "blind_bench.py")
    if FACTS == "S" or (argv and argv[0] == "--briefs"):
        bench_env.require(bench_env.PROVIDER_KEYS[SEARCHER.partition(":")[0]], "the searcher")
    if argv and argv[0] == "--briefs":
        print("\n".join(briefs_for(argv[1], [int(a) for a in argv[2:]])))
        return
    nameless = any(level in NAMELESS for level in LEVELS)
    if nameless:
        bench_env.require(bench_env.PROVIDER_KEYS[REWRITER.partition(":")[0]], "the rewriter")
    told = [level for level in LEVELS if level in ("T2L", "T3")]
    if FACTS != "tmdb" and [level for level in LEVELS if level not in SOURCED]:
        sys.exit(f"FACTS={FACTS} goes only with LEVELS from {', '.join(SOURCED)}: "
                 f"the others send TMDB's text")
    subjects = [subject(t, nameless=nameless, tmdb_id=k.get("tmdb"), card=k.get("card"), told=told,
                        facts=FACTS)
                for t, k in keys.items()]
    for s in subjects:
        if s["notes"]:
            print(f"  {s['target']}: {'; '.join(s['notes'])}")
    if argv and argv[0] == "--describe":
        for s in subjects:
            for level in LEVELS:
                print(f"\n=== {s['target']} {label(level)} (TMDB {s['tmdb_id']})\n"
                      f"{question(s, level) if level in TOLD else description(s, level)}")
            done = s.get("nameless")
            if done:
                for part in ("overview", "notices"):
                    if done.get(part):
                        print(f"--- {part}: {done[part]['kept']:.2f} of the words kept; "
                              f"credited names left: {done[part]['names_left'] or 'none'}; "
                              f"capitalised words kept: {done[part]['capitals_kept'] or 'none'}")
                print(f"--- keywords dropped: {done['keywords_dropped'] or 'none'}")
        print(f"\n=== the question, with the description where it says so\n"
              f"{prompt_for('<description>')}\n\n=== the recognition call\n"
              f"{recognition_prompt('<description>')}")
        if len(argv) > 1:
            shown = {s["target"]: {"tmdb_id": s["tmdb_id"], "notes": s["notes"],
                                   "levels": {label(l): description(s, l) for l in LEVELS},
                                   **({"nameless": s["nameless"]} if s.get("nameless") else {})}
                     for s in subjects}
            with open(argv[1], "w", encoding="utf-8") as f:
                json.dump(shown, f, ensure_ascii=False, indent=1)
            print(f"\nthe descriptions are in {argv[1]}")
        return
    if argv and argv[0] == "--again":
        records = [r for path in argv[1:] for r in run_log.read(path)
                   if r.get("script") == "blind_bench.py"]
        log = run_log.RunLog("blind")
        records = again(records, subjects, log)
        print(f"every record, with the failed calls asked again, is in "
              f"{os.path.relpath(log.path, HERE)}")
        by_model = {}
        for r in records:
            by_model.setdefault(r["model"], []).append(r)
        lines, pool = table(by_model, keys, reality)
        print("\n".join(lines))
        if pool:
            print(f"\n{os.path.basename(rb.POOL)} now holds {rb.write_pool(pool)}")
        return
    print(f"{RUNS} runs at levels {LEVELS}; facts from {FACTS}; temperature: "
          f"{bench_env.temperature() if bench_env.temperature() is not None else 'none sent'}")
    log = run_log.RunLog("blind")
    by_model = {spec: collect(spec, subjects, log) for spec in bench_env.models(argv, DEFAULT_MODELS)}
    if by_model:
        print(f"every call is in {os.path.relpath(log.path, HERE)}")
    lines, pool = table(by_model, keys, reality)
    print("\n".join(lines))
    for model, records in by_model.items():
        print(f"  {model}: " + run_log.spend_line(records))
    if pool:
        size = rb.write_pool(pool)
        print(f"\n{len(pool)} suggestions not in any key, merged into "
              f"{os.path.basename(rb.POOL)}; it now holds {size}")


if __name__ == "__main__":
    main(sys.argv[1:])
