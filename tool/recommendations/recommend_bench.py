"""Score a model on the thing we actually want: open recommendation.

The sort benchmark next door hands a model a list and asks it to order
them. This asks the real question, "ten films like this one", and
scores the answer against a key of rated titles per target.

Several numbers, because one number would hide the failures that matter:

  match       how good the titles it found are to watch next (the key's
              match, 0-10, read as match/10), beside what drawing from
              the key at random would score
  scored      how many of the targets got a match score at all. A target
              whose answer names nothing the key rates has no score; it
              is printed as such and named in the summary, never
              averaged away
  in key      how much of its answer the key rates at all
  real        how many of its titles exist, over everything it named:
              a title the key holds is known; the rest are looked up on
              TMDB. A lookup that failed is "not checked", not "exists"
  consistent  how much a model's own repeated runs agree, which decides
              whether the row changes every time you open a title
  breadth     how many of the seven kinds of connection its answers span,
              so that reciting one director's filmography does not read as
              knowledge
  speed, cost what an answer took and, where the provider says, cost

Anything it suggests that the key does not rate is merged into a pool
file for rating and folding back in. Without that step the benchmark
quietly rewards models that agree with our researchers.

Every call is also written to `runs/` (see `run_log.py`), so the same
answers can be scored again after the keys change:

  python3 recommend_bench.py [provider:model ...]
  python3 recommend_bench.py --rescore runs/recommend-....jsonl [...]

Keys come from `.env` (see `bench_env.py`). Without TMDB the `real`
check covers only the titles the key holds, and says so.
"""
import contextlib, fcntl, glob, json, os, re, statistics, sys, time, urllib.parse, urllib.request

import bench_env, providers, run_log, titles
from titles import aliases, norm        # the names older notes use

TMDB = bench_env.secret("TMDB")
# The model the app's function asks (`MODEL` in similar.js).
DEFAULT_MODELS = ["google:gemini-3.1-flash-lite"]
RUNS = int(os.environ.get("RUNS", "3"))
WANTED = int(os.environ.get("WANTED", "10"))
HERE = os.path.dirname(os.path.abspath(__file__))
# Which keys to score against: `keys/`, or another directory of gold_*.json
# files such as `keys_recent/`. Each directory has its own unrated pool, so
# suggestions for one set of targets never mix with another's.
KEYS_DIR = os.environ.get("KEYS_DIR", "keys")


def pool_path(keys_dir=None):
    """The unrated pool for [keys_dir]: `pool_unrated.json` for `keys`,
    `pool_unrated_recent.json` for `keys_recent`, and so on."""
    name = os.path.basename(os.path.normpath(keys_dir or KEYS_DIR))
    suffix = "" if name == "keys" else "_" + (name[5:] if name.startswith("keys_") else name)
    return os.path.join(HERE, f"pool_unrated{suffix}.json")


def keys_path(keys_dir=None):
    """[keys_dir] (KEYS_DIR by default) as a path, relative to this directory."""
    return os.path.join(HERE, keys_dir or KEYS_DIR)


POOL = pool_path()
# What the app would ask for. Stated here rather than buried in the call,
# because the wording is a thing we are measuring, not a detail.
ASK_FOR_FEEL = os.environ.get("ASK_FOR_FEEL", "1") == "1"
# Whether to ask the question the app asks today, which admits
# television series. 0 asks the film-only question the README's
# first numbers were taken with.
ASK_FOR_ALSO_SERIES = os.environ.get("ASK_FOR_ALSO_SERIES", "1") == "1"
# `SYSTEM` in xtremio-xervice/functions/similar.js, word for word: every
# provider here is asked with the same instruction the service sends, so
# the measurement matches what ships.
SYSTEM = ("You recommend films and television. Real, released titles only. "
          "JSON only.")


class Malformed(ValueError):
    """The model answered, and the answer is not a list of titles."""


def google_schema():
    """The `responseSchema` similar.js sends, for the question being asked.

    The film-only question names its list `films` and has no `kind`, so
    its schema says so too.
    """
    fields = ["title", "year", "kind", "why"] if ASK_FOR_ALSO_SERIES else ["title", "year", "why"]
    types = {"title": "STRING", "year": "INTEGER", "kind": "STRING", "why": "STRING"}
    name = "titles" if ASK_FOR_ALSO_SERIES else "films"
    return {"type": "OBJECT",
            "properties": {name: {"type": "ARRAY", "items": {
                "type": "OBJECT",
                "properties": {f: {"type": types[f]} for f in fields},
                "required": fields}}},
            "required": [name]}


def load_keys(directory=None):
    """Each key, plus what drawing from it at random would score.

    The keys are not equally kind. About half the titles around The
    Seventh Continent rate 6 or more, because Haneke sits at the centre
    of a tradition defined by texture. Far fewer around Wave Twisters
    do. A high match score is therefore an easy mark on one and a
    remarkable one on the other, and averaging them straight would
    flatter a model for the company its targets keep. So every score is
    reported beside what chance would have got, and what is compared
    across targets is the distance between them.

    A key may carry `tmdb`, the target's TMDB id, and `card`, a short
    account of what the target is like. Both are kept when present.
    """
    keys = {}
    directory = directory or keys_path()
    for path in sorted(glob.glob(os.path.join(directory, "gold_*.json"))):
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        index = titles.build_index(data["entries"])
        # Each entry once, however many spellings index it.
        entries = list({id(e): e for e in index.values()}.values())
        keys[data["target"]] = {
            "index": index,
            "chance": statistics.fmean(e["match"] for e in entries) / 10,
            "tmdb": data.get("tmdb"),
            "card": data.get("card"),
        }
    return keys


def prompt_for(target):
    """The app's own film question, word for word.

    Kept in step with `question` in xtremio-xervice/functions/similar.js
    deliberately: measuring one question and shipping another is how a
    table of numbers stops describing the app. When that function
    changes, change this, re-measure, and say in the README what moved.

    ASK_FOR_ALSO_SERIES=0 asks the film-only question instead, so the
    cost of admitting series can be measured rather than assumed.

    [target] is how the film is named in the question. `blind_bench.py`
    passes "this film" after a description, so both benches ask the same
    words about it.
    """
    feel = (" Prefer films that *feel* like it -- the same register, pace and "
            "texture -- over films that merely share its premise."
            if ASK_FOR_FEEL else "")
    if ASK_FOR_ALSO_SERIES:
        return (f"Name {WANTED} films or television series to watch next for "
                f"someone who loved {target}.{feel} "
                'Answer JSON only: {"titles":[{"title":"","year":0,'
                '"kind":"film|series","why":"under 12 words"}]}. '
                "Real, released titles only; do not include the film itself.")
    return (f"Name {WANTED} films to watch next for someone who loved {target}.{feel} "
            'Answer JSON only: {"films":[{"title":"","year":0,"why":"under 12 words"}]}. '
            "Real, released films only; do not include the film itself.")


def titles_of(answer):
    """The list of suggestions in a parsed answer, each a dict with a title.

    The list may sit under `titles` or `films` (a model that writes the
    other question's name is answering, not failing), or be the whole
    answer: some models drop the wrapping object. An item may be a bare
    string, `Title (Year)`. Anything else is [Malformed], with what the
    answer did hold, so a model that cannot follow the format is
    reported as that and not as a crash.
    """
    if isinstance(answer, dict):
        found = next((answer[k] for k in ("titles", "films") if isinstance(answer.get(k), list)),
                     None)
        if found is None:
            raise Malformed("no list of titles; the answer holds "
                            + (", ".join(sorted(map(str, answer))[:6]) or "nothing"))
    elif isinstance(answer, list):
        found = answer
    else:
        raise Malformed(f"the answer is a {type(answer).__name__}, not a list of titles")
    out = []
    for item in found:
        if isinstance(item, str) and item.strip():
            title, year = item.strip(), titles.norm(item)[1]
            out.append({"title": title, "year": int(year) if year else None})
        elif isinstance(item, dict) and str(item.get("title") or "").strip():
            out.append(item)
    if not out:
        raise Malformed("the list has no titles in it")
    return out


def target_index(target, names=()):
    """An index that answers only to [target], `Heat (1995)`, under its
    own title and any of [names]."""
    found = re.match(r"^(.*?)\s*\((\d{4})\)\s*$", target)
    title, year = (found.group(1), int(found.group(2))) if found else (target, None)
    return titles.build_index([{"title": title, "year": year, "aka": list(names)}])


def drop_itself(record, index):
    """Take every suggestion [index] answers to out of [record], and keep
    what was taken in `itself`.

    The question says not to name the film itself, and models do anyway.
    Scored, the target would be looked up in its own key, which never
    holds it, so it would go to the pool as a title nobody had rated.
    A record whose every suggestion was the film itself becomes an error.
    """
    kept, taken = [], []
    for s in record.get("suggestions") or []:
        hit = (str(s.get("title") or "").strip()
               and titles.lookup(index, s.get("title"), s.get("year")) is not None)
        (taken if hit else kept).append(s)
    record["itself"] = list(record.get("itself") or []) + taken
    if record.get("suggestions") is not None:
        record["suggestions"] = kept
        if not kept:
            record["error"] = "only the film itself"
    return record


def ask(spec, target, prompt=None, script="recommend_bench.py", keep=()):
    """One answer from [spec] about [target], as a record for the run log.

    Every provider is asked the same question with the same system
    instruction (`providers.py` says how each one is asked). Gemini also
    gets similar.js's `responseSchema`. A call that fails, and an answer
    that is not a list of titles, come back as a record with `error`
    set and no `suggestions`, never as an exception.

    [prompt] replaces the app's question, for a bench that asks it
    another way (`blind_bench.py`). The record still names [target].
    [keep] names fields of the answer object to keep in the record
    beside the titles (`knows` for blind_bench's T2c), None when the
    answer has no such field.
    """
    record = {"script": script, "model": spec, "target": target,
              "suggestions": None, "seconds": None, "input_tokens": None,
              "output_tokens": None, "cost": None, "error": None,
              "asked": {"wanted": WANTED, "feel": ASK_FOR_FEEL,
                        "series": ASK_FOR_ALSO_SERIES,
                        "temperature": bench_env.temperature()}}
    start = time.monotonic()
    try:
        reply = providers.ask(spec, prompt or prompt_for(target), SYSTEM, google_schema())
        record.update({k: reply.get(k) for k in ("input_tokens", "output_tokens", "cost")})
        answer = reply["json"]
        record.update({k: answer.get(k) if isinstance(answer, dict) else None for k in keep})
        record["suggestions"] = titles_of(reply["json"])
        drop_itself(record, target_index(target))
    except Malformed as e:
        record["error"] = f"malformed answer: {e}"
    except ValueError as e:
        # JSON that does not parse. The text may quote anything, so only
        # the kind of failure is kept.
        record["error"] = f"malformed answer: not JSON ({type(e).__name__})"
    except Exception as e:
        record["error"] = bench_env.describe(e, 200)
    record["seconds"] = time.monotonic() - start
    return record


def tmdb_search(kind, title, year):
    """TMDB's results for [title], or raise. Split out so a test can stub it."""
    url = f"https://api.themoviedb.org/3/search/{kind}?" + urllib.parse.urlencode(
        {"query": title, "year": year} if year else {"query": title})
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {TMDB}"})
    with urllib.request.urlopen(req, timeout=20) as r:
        return json.load(r).get("results", [])


def exists_on_tmdb(title, year):
    """True, False, or None when the lookup itself failed.

    TMDB is asked for a film *and* a television series by this name,
    since the app's question admits series: searching only /search/movie
    would score every correct series as an invented title. A failed
    lookup is None. It used to count as "exists", which let a network
    fault raise a model's score.
    """
    year = titles.year_of(year)
    for kind, dated in (("movie", "release_date"), ("tv", "first_air_date")):
        try:
            results = tmdb_search(kind, title, year)
        except Exception:
            return None
        for m in results[:5]:
            got = (m.get(dated) or "")[:4]
            if not year or (got.isdigit() and abs(int(got) - int(year)) <= 1):
                return True
    return False


class Reality:
    """Whether each suggested title exists, asked once per title.

    A title the key holds is known without asking, unless the entry is
    marked `invented` (a title a model made up, kept in the key so the
    next model to make it up is charged for it) or `unverified`.
    """

    def __init__(self, check=None, pause=0.12):
        self.check, self.pause, self.seen = check, pause, {}

    def of(self, title, year, entry):
        if entry is not None and entry.get("invented"):
            return False
        if entry is not None and not entry.get("unverified"):
            return True
        if self.check is None:
            return None
        signature = titles.key_of(title, year)
        if signature not in self.seen:
            self.seen[signature] = self.check(title, year)
            if self.pause:
                time.sleep(self.pause)
        return self.seen[signature]


def score(model, records, keys, reality):
    """Everything the table says about [model], from its [records].

    A record is one call (see [ask]). Scoring is separate from asking so
    saved records can be scored again against a changed key.
    """
    result = {"model": model, "targets": {}, "pool": [], "unreal": [], "records": records}
    lift, cov, cons, breadth = [], [], [], []
    real = {"yes": 0, "no": 0, "unchecked": 0}
    for target, key_data in keys.items():
        mine = [r for r in records if r["target"] == target]
        for r in mine:
            # A record saved before the bench dropped the film itself.
            if "itself" not in r:
                drop_itself(r, target_index(target))
        answers = [r for r in mine if r.get("suggestions")]
        row = {"chance": key_data["chance"], "asked": len(mine), "answered": len(answers),
               "unrated_runs": 0, "match": None,
               "errors": [r["error"] for r in mine if r.get("error")]}
        result["targets"][target] = row
        matches, sets = [], []
        for r in answers:
            found = []
            for s in r["suggestions"]:
                entry = titles.lookup(key_data["index"], s.get("title"), s.get("year"))
                if entry is None:
                    result["pool"].append(
                        {"target": target, "title": s.get("title"), "year": s.get("year"),
                         "kind": s.get("kind", ""), "why": s.get("why", ""), "models": [model]})
                else:
                    found.append(entry)
                exists = reality.of(s.get("title"), s.get("year"), entry)
                real["yes" if exists else "unchecked" if exists is None else "no"] += 1
                if exists is False:
                    result["unreal"].append(f"{s.get('title')} ({s.get('year')})")
            cov.append(len(found) / len(r["suggestions"]))
            sets.append({titles.key_of(s.get("title"), s.get("year")) for s in r["suggestions"]})
            if found:
                matches.append(statistics.fmean(e["match"] for e in found) / 10)
                breadth.append(len({e["basis"] for e in found}) / 7)
            else:
                row["unrated_runs"] += 1
        if matches:
            row["match"] = statistics.fmean(matches)
            lift.append(row["match"] - row["chance"])
        row["state"] = ("scored" if matches else "no rated titles" if answers
                        else "malformed answer" if any(str(e).startswith("malformed")
                                                       for e in row["errors"])
                        else "no answer")
        # Two runs agree on how much? Titles only; the key is not involved.
        pairs = [(a, b) for i, a in enumerate(sets) for b in sets[i + 1:]]
        cons += [len(a & b) / max(1, len(a | b)) for a, b in pairs]
    result.update(
        itself=sum(len(r.get("itself") or []) for r in records),
        lift=statistics.fmean(lift) if lift else None,
        scored=len(lift), of=len(keys),
        missing=[(t, row["state"]) for t, row in result["targets"].items()
                 if row["state"] != "scored"],
        in_key=statistics.fmean(cov) if cov else None,
        real=real,
        consistent=statistics.fmean(cons) if cons else None,
        breadth=statistics.fmean(breadth) if breadth else None)
    return result


def summary(result):
    """The lift line. It never shows a mean over fewer than all the
    targets without saying so and naming the ones left out: a model that
    misses a target entirely would otherwise score better than one that
    half-hits it."""
    if result["lift"] is None:
        return "no target scored"
    if not result["missing"]:
        return f"{result['lift']:+.2f} lift over all {result['of']} targets"
    missing = "; ".join(f"{t}: {why}" for t, why in result["missing"])
    return (f"{result['lift']:+.2f} lift over {result['scored']} of {result['of']} targets "
            f"ONLY, not comparable with a full row. Missing: {missing}")


def render(result):
    """The printed block for one model, as lines."""
    lines = [f"\n{result['model']}"]
    if not any(row["answered"] for row in result["targets"].values()):
        lines.append("  answered nothing")
        for target, row in result["targets"].items():
            for error in row["errors"][:1]:
                lines.append(f"    {target}: {error}")
        return lines
    lines.append(f"  {'target':30} {'match':>18}")
    for target, row in result["targets"].items():
        if row["state"] == "scored":
            note = (f"   ({row['unrated_runs']} of {row['answered']} answers had no rated titles)"
                    if row["unrated_runs"] else "")
            failed = row["asked"] - row["answered"]
            note += f"   ({failed} of {row['asked']} calls failed)" if failed else ""
            lines.append(f"  {target:30} {row['match']:.2f} vs {row['chance']:.2f} chance{note}")
        else:
            detail = f": {row['errors'][0]}" if row["errors"] and row["state"] != "no rated titles" else ""
            lines.append(f"  {target:30} {row['state']}{detail}")
    lines.append(f"  {'':30} {summary(result)}")
    lines.append(f"  scored      {result['scored']} of {result['of']} targets")
    lines.append(f"  in the key  {result['in_key']:.2f}   the rest are pooled for rating")
    if result.get("itself"):
        lines.append(f"  itself      {result['itself']} suggestions were the film itself, "
                     f"dropped before scoring")
    real, total = result["real"], sum(result["real"].values())
    known = real["yes"] + real["no"]
    if known:
        line = f"  real        {real['yes'] / known:.2f}   {real['no']} of {known} checked titles do not exist"
        if real["unchecked"]:
            line += f"; {real['unchecked']} of {total} not checked"
        lines.append(line)
        if result["unreal"]:
            lines.append("              " + "; ".join(sorted(set(result["unreal"]))[:8]))
    else:
        lines.append(f"  real        --     none of {total} titles could be checked")
    lines.append(f"  consistent  {result['consistent']:.2f}   agreement between its own runs"
                 if result["consistent"] is not None else "  consistent  --     one run")
    lines.append(f"  breadth     {result['breadth']:.2f}   of the seven kinds of connection"
                 if result["breadth"] is not None else "  breadth     --")
    lines.append("  " + run_log.spend_line(result["records"]))
    return lines


def merge_pool(existing, new, today=None):
    """[existing] pool entries with [new] ones merged in.

    One entry per target, normalised title and year. Each keeps every
    model that suggested it, and the first reason given. An old-format
    entry (`model`, one string) is read as one suggestion. A run
    therefore adds to the pool; it used to replace it, which threw away
    every earlier model's unrated suggestions.
    """
    merged, order = {}, []
    for item in list(existing) + list(new):
        key = (item.get("target"), *titles.key_of(item.get("title"), item.get("year")))
        models = list(item.get("models") or ([item["model"]] if item.get("model") else []))
        if key not in merged:
            entry = {k: v for k, v in item.items() if k not in ("model", "models")}
            entry["models"] = []
            if today and "from" not in entry:
                entry["from"] = today
            merged[key] = entry
            order.append(key)
        entry = merged[key]
        for field in ("kind", "why"):
            if not entry.get(field) and item.get(field):
                entry[field] = item[field]
        entry["models"] += [m for m in models if m not in entry["models"]]
    return [merged[k] for k in order]


@contextlib.contextmanager
def locked(path):
    """Hold an exclusive lock on [path].lock while the block runs.

    Benches run side by side, and each merges into the one pool file at
    its end. Without the lock two of them could read the same pool, and
    the second to write would throw away what the first added.
    """
    with open(path + ".lock", "a") as f:
        fcntl.flock(f, fcntl.LOCK_EX)
        try:
            yield
        finally:
            fcntl.flock(f, fcntl.LOCK_UN)


def write_pool(new, path=None, today=None):
    """Merge [new] into the pool file. Answers how many entries it now has.

    The read, the merge and the write happen under one lock (see [locked]).
    """
    path = path or POOL
    with locked(path):
        try:
            with open(path, encoding="utf-8") as f:
                existing = json.load(f)
        except FileNotFoundError:
            existing = []
        pool = merge_pool(existing, new, today or time.strftime("%Y-%m-%d"))
        with open(path, "w", encoding="utf-8") as f:
            json.dump(pool, f, indent=1, ensure_ascii=False)
    return len(pool)


def collect(model, keys, log, runs=None):
    """Ask [model] about every target, [runs] times, logging each call."""
    records = []
    for target in keys:
        for run in range(RUNS if runs is None else runs):
            record = {**ask(model, target), "run": run}
            log.write(record)
            records.append(record)
            if record["error"]:
                print(f"    {target}: {record['error'][:90]}")
            time.sleep(1)
    return records


def main(argv):
    keys = load_keys()
    # Loudly: a glob that matches nothing is not an empty measurement, it is
    # no measurement at all.
    if not keys:
        sys.exit(f"no answer keys found in {keys_path()}")
    print(f"{len(keys)} answer keys: " + ", ".join(keys))
    reality = Reality(exists_on_tmdb if TMDB else None)
    if not TMDB:
        print("TMDB is not set: only titles the key holds count towards the real column")
    by_model = {}
    if argv and argv[0] == "--rescore":
        if len(argv) < 2:
            sys.exit("--rescore needs at least one runs/*.jsonl file")
        for path in argv[1:]:
            for record in run_log.read(path):
                if "suggestions" in record and "target" in record:
                    by_model.setdefault(record["model"], []).append(record)
        print(f"scoring saved answers again; nothing is asked: {', '.join(argv[1:])}")
    else:
        print(f"{RUNS} runs of {WANTED} each; asking for feel: {ASK_FOR_FEEL}; "
              f"series admitted: {ASK_FOR_ALSO_SERIES}; temperature: "
              f"{bench_env.temperature() if bench_env.temperature() is not None else 'none sent'}")
        log = run_log.RunLog("recommend")
        for model in bench_env.models(argv, DEFAULT_MODELS):
            by_model[model] = collect(model, keys, log)
        if by_model:
            print(f"every call is in {os.path.relpath(log.path, HERE)}")
    pool = []
    for model, records in by_model.items():
        result = score(model, records, keys, reality)
        print("\n".join(render(result)))
        pool += result["pool"]
    if pool and argv and argv[0] == "--rescore":
        print(f"\n{len(pool)} suggestions not in any key; a rescore leaves "
              f"{os.path.basename(POOL)} alone")
    elif pool:
        size = write_pool(pool)
        print(f"\n{len(pool)} suggestions not in any key, merged into "
              f"{os.path.basename(POOL)} for rating; it now holds {size}")


if __name__ == "__main__":
    main(sys.argv[1:])
