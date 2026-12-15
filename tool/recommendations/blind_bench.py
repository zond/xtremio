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

The film's own title, and its obvious variants, are replaced by "this
film" in every text the model sees (`scrub`). A target with no reviews
or no keywords on TMDB is named in the output, and its L3 is its L2.

Two further things are recorded with every answer:

  recognised  A separate call, which shares nothing with the answer,
              gives the same description and asks which film it is. A
              model that names the target is not answering blind, so
              every table is also split by this.
  itself      Any suggestion that is the target itself is dropped
              before scoring, and counted.

TMDB's answers are cached in `cache/` (git ignores it), so a rerun asks
TMDB nothing. Calls are written to `runs/blind-*.jsonl`, and unrated
suggestions are merged into the pool, as the bench does:

  python3 blind_bench.py [provider:model ...]            RUNS=3 LEVELS=1,2,3
  python3 blind_bench.py --describe                       prints the descriptions
  python3 blind_bench.py --rescore runs/blind-....jsonl   asks nothing
"""
import html, json, os, re, statistics, sys, time, urllib.parse, urllib.request

import bench_env, providers, recommend_bench as rb, run_log, titles

HERE = os.path.dirname(os.path.abspath(__file__))
CACHE = os.path.join(HERE, "cache")
DEFAULT_MODELS = rb.DEFAULT_MODELS
RUNS = int(os.environ.get("RUNS", "3"))
LEVELS = [int(x) for x in os.environ.get("LEVELS", "1,2,3").split(",") if x.strip()]
# The four targets where models separate. The other three are controls.
OBSCURE = ("Avalon", "The American Astronaut", "Wave Twisters", "The Call of Cthulhu")
REVIEWS, REVIEW_CHARS, CAST = 5, 600, 6
SUBJECT = "this film"

# The words around the description. The question after it is the app's.
PREAMBLE = ("This is a film you may not know: it may have been released after "
            "your training. Here is what is known about it.")
RECOGNISE = ("Which film is this? Answer JSON only: "
             '{"title":"","year":0}. If you cannot tell, answer '
             '{"title":"unknown","year":0}.')
RECOGNISE_SYSTEM = "You identify films. JSON only."


def prompt_for(description):
    """The blind question: the preamble, the description, then the app's
    own question about "this film" (which already says not to include
    the film itself)."""
    return f"{PREAMBLE}\n\n{description}\n\n{rb.prompt_for(SUBJECT)}"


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


def describe(d, level):
    """The description of TMDB detail [d] at [level], before scrubbing,
    and the notes on what TMDB lacked."""
    notes = []
    lines = [f"Overview: {d.get('overview') or '(none)'}"]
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


def subject(target, directory=None):
    """Everything the bench needs about [target]: TMDB's detail, the names
    to scrub, and the scrubbed description at each level, with notes."""
    title, year = name_and_year(target)
    movie_id = find(title, year, directory)
    if movie_id is None:
        raise LookupError(f"TMDB has no film {target}")
    d = details(movie_id, directory)
    names = variants(title, d.get("title"), d.get("original_title"))
    levels, notes = {}, []
    for level in (1, 2, 3):
        text, notes = describe(d, level)
        levels[level] = scrub(text, names)
    return {"target": target, "tmdb_id": movie_id, "title": title, "year": year,
            "names": names, "levels": levels, "notes": notes,
            "director": [c["name"] for c in d.get("credits", {}).get("crew", [])
                         if c.get("job") == "Director"]}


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
    """Take the target out of [record]'s suggestions, keeping what was taken."""
    kept, taken = [], []
    for s in record.get("suggestions") or []:
        (taken if is_target(subj, s.get("title"), s.get("year")) else kept).append(s)
    record["itself"] = taken
    if record.get("suggestions") is not None:
        record["suggestions"] = kept
        if not kept:
            record["error"] = "only the film itself"
    return record


def ask(spec, subj, level, run):
    """One blind answer and its recognition check, as one record."""
    record = rb.ask(spec, subj["target"], prompt_for(subj["levels"][level]),
                    script="blind_bench.py")
    record.update(level=level, run=run, notes=subj["notes"])
    drop_itself(record, subj)
    record["recognition"] = recognise(spec, subj, level)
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
                    print(f"    {subj['target']} L{level}: {record['error'][:90]}")
                time.sleep(1)
    return records


# --- scoring ------------------------------------------------------------------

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
    """Per-answer lift, split by whether the separate call named the film.
    Answers {group: {"obscure": (mean, n), "all": (mean, n), "films": k}}."""
    out = {}
    for group, wanted in (("recognised", True), ("not recognised", False)):
        mine = [r for r in records if (r.get("recognition") or {}).get("recognised") is wanted]
        got = [(r["target"], record_lift(r, keys)) for r in mine]
        got = [(t, v) for t, v in got if v is not None]
        obscure = [v for t, v in got if is_obscure(t)]
        out[group] = {"obscure": (statistics.fmean(obscure) if obscure else None, len(obscure)),
                      "all": (statistics.fmean(v for _, v in got) if got else None, len(got)),
                      "films": len({t for t, _ in got}),
                      "obscure_films": len({t for t, _ in got if is_obscure(t)})}
    return out


def table(by_model, keys, reality):
    """The printed rows, one per model and level, and the pool."""
    lines, pool = [], []
    f = lambda v: f"{v:+.2f}" if v is not None else "  -- "
    lines.append(f"{'model':40} lvl  obscure  all7  scored  recognised  itself  in key  "
                 f"$ answer+check")
    for model, records in by_model.items():
        for level in sorted({r["level"] for r in records}):
            mine = [r for r in records if r["level"] == level]
            result = rb.score(model, mine, keys, reality)
            pool += result["pool"]
            ob, al, nob, nal = lifts(result, keys)
            seen = sum(bool((r.get("recognition") or {}).get("recognised")) for r in mine)
            selfs = sum(len(r.get("itself") or []) for r in mine)
            costs = [(r.get("cost") or 0) + ((r.get("recognition") or {}).get("cost") or 0)
                     for r in mine]
            lines.append(f"{model:40} L{level}  {f(ob)}  {f(al)}  {nal}/{len(keys)}     "
                         f"{seen}/{len(mine)}       {selfs:3}    "
                         f"{result['in_key'] if result['in_key'] is not None else 0:.2f}   "
                         f"{statistics.fmean(costs):.4f}")
            if result["missing"]:
                lines.append(f"{'':45}{rb.summary(result)}")
            for group, s in split(mine, keys).items():
                lines.append(f"{'':45}{group:15} obscure {f(s['obscure'][0])} "
                             f"({s['obscure'][1]} answers, {s['obscure_films']} films)  "
                             f"all {f(s['all'][0])} ({s['all'][1]} answers, {s['films']} films)")
    return lines, pool


def main(argv):
    keys = rb.load_keys()
    if not keys:
        sys.exit(f"no answer keys found in {os.path.join(HERE, 'keys')}")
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
    subjects = [subject(t) for t in keys]
    for s in subjects:
        if s["notes"]:
            print(f"  {s['target']}: {'; '.join(s['notes'])}")
    if argv and argv[0] == "--describe":
        for s in subjects:
            for level in (1, 2, 3):
                print(f"\n=== {s['target']} L{level} (TMDB {s['tmdb_id']})\n{s['levels'][level]}")
        print(f"\n=== the question, with the description where it says so\n"
              f"{prompt_for('<description>')}\n\n=== the recognition call\n"
              f"{recognition_prompt('<description>')}")
        return
    print(f"{RUNS} runs at levels {LEVELS}; temperature: "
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
