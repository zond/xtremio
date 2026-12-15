"""Find films a model does not know, before any key is written for them.

The blind bench could not measure a film the model has never heard of:
the models named the seven targets even from a nameless plot. A fair
test needs films they cannot name. This screens candidates for that, and
asks no model for recommendations.

The candidates are films released from 2026-01-01 to 2026-11-30 with at
least 40 votes on TMDB and an overview. Per quarter it takes the 25 most
voted, and 25 more from the band of 40 to 300 votes, best rated first
(`TOP`, `BAND`). Q4 is October and November. TMDB's answers are cached
in `cache/unknown/` and `cache/tmdb/` (git ignores both).

Each model gets three probes per film, each a separate call:

  by_title  the title and year only, asking for the director and a
            one-sentence premise, "unknown" allowed (`knowledge_edge.py`'s
            question). The director is scored by code against TMDB's
            credits. The premise is judged only as an admission that the
            model knows nothing of it, or not (`admits_nothing`).
  L2        the L2 description of `blind_bench.py`, title withheld, and
            "which film is this?" (`blind_bench.recognise`).
  N1        the nameless N1 description, the same question. The overview
            is rewritten by `blind_bench.REWRITER`, cached as there.

A film is then, for that model:

  KNOWN      the director is right from the title, with a premise
  ANNOUNCED  the director is right, and the premise admits it knows nothing
  DESCRIBED  the director is unknown or wrong, and a description named it
  UNKNOWN    the director is unknown or wrong, and neither description named it
  FAILED     a probe failed or could not be read; `--again` asks it again

The report lists the films UNKNOWN to every model and to Flash-lite
only, with what each model named instead (`said`) and whether a guess
shares a word with the title (`near`): a film named under a working
title is a miss to the matcher, and may well be known.

  python3 unknown_screen.py --prepare                 TMDB and the rewrites, no model
  python3 unknown_screen.py [provider:model ...]      the probes
  PAUSE=2 python3 unknown_screen.py --again runs/unknown-....jsonl   asks only what failed
  python3 unknown_screen.py --report runs/unknown-....jsonl [...] [out.tsv]
"""
import csv, os, re, sys, time

import bench_env, blind_bench as bb, knowledge_edge as ke, run_log

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = "unknown_screen.py"
DEFAULT_MODELS = ["openrouter:openai/gpt-6-luna", "openrouter:google/gemini-3.1-flash-lite"]
QUARTERS = (("2026-01-01", "2026-03-31"), ("2026-04-01", "2026-06-30"),
            ("2026-07-01", "2026-09-30"), ("2026-10-01", "2026-11-30"))
TOP, BAND = 25, 25
MIN_VOTES, BAND_MAX = 40, 300
PAGES = 5
# Seconds between calls. OpenRouter limits a new account's calls a minute.
PAUSE = float(os.environ.get("PAUSE", "0.3"))
CLASSES = ("KNOWN", "ANNOUNCED", "DESCRIBED", "UNKNOWN", "FAILED")
PROBES = ("by_title", "L2", "N1")
# What a model writes for a premise when it knows nothing of the film.
ADMISSION = re.compile(
    r"not (?:yet )?(?:been )?(?:publicly |officially |widely )?"
    r"(?:announced|revealed|disclosed|released|available|known|confirmed|public)"
    r"|no (?:plot|details|information|premise|synopsis|public)"
    r"|(?:details|plot|premise|synopsis|story)\b[^.]{0,40}"
    r"(?:unknown|unavailable|scarce|limited|under wraps)"
    r"|under wraps|i (?:do not|don't) (?:know|have)", re.I)


def admits_nothing(premise):
    """True when [premise] says the model knows nothing of the film:
    empty, "unknown", or a sentence saying the plot has not been announced.
    A premise that merely uses the word "unknown" ("an unknown force")
    is a premise."""
    text = " ".join(str(premise or "").split()).strip(" .").lower()
    if text in ("", "unknown", "n/a", "none", "not known") or text.startswith("unknown"):
        return True
    return bool(ADMISSION.search(text))


# --- the candidates -----------------------------------------------------------

def discover(gte, lte, sort, low, high, page, directory=None):
    """One page of TMDB's discover, cached."""
    params = {"primary_release_date.gte": gte, "primary_release_date.lte": lte,
              "sort_by": sort, "vote_count.gte": low, "include_adult": "false", "page": page}
    if high is not None:
        params["vote_count.lte"] = high
    name = f"unknown/discover-{gte}-{lte}-{sort}-{low}-{high}-p{page}.json"
    return bb.cached(name, lambda: bb.tmdb_get("discover/movie", params), directory)["results"]


def pick(gte, lte, sort, low, high, wanted, taken, directory=None):
    """The first [wanted] films of a discover list that have an overview
    and are not in [taken]."""
    out = []
    for page in range(1, PAGES + 1):
        results = discover(gte, lte, sort, low, high, page, directory)
        for m in results:
            if (m.get("overview") or "").strip() and m["id"] not in taken \
                    and m["id"] not in {f["id"] for f in out}:
                out.append(m)
                if len(out) == wanted:
                    return out
        if len(results) < 20:
            break
    return out


def candidates(directory=None):
    """Every candidate, as {"id", "title", "date", "votes", "pool"}, where
    pool says which list it came from ("top" or "band"). A film in both
    is taken once, as "top", and the band takes the next one instead."""
    out = []
    for gte, lte in QUARTERS:
        top = pick(gte, lte, "vote_count.desc", MIN_VOTES, None, TOP, set(), directory)
        band = pick(gte, lte, "vote_average.desc", MIN_VOTES, BAND_MAX, BAND,
                    {m["id"] for m in top}, directory)
        for pool, films in (("top", top), ("band", band)):
            out += [{"id": m["id"], "title": m["title"], "date": m.get("release_date") or "",
                     "votes": m.get("vote_count") or 0, "pool": pool} for m in films]
    return out


def subject(film, directory=None, rewrite=None):
    """What the probes need about [film]: TMDB's detail, its directors and
    genres, and the L2 and N1 descriptions, title withheld."""
    d = bb.details(film["id"], directory)
    year = int((d.get("release_date") or film["date"])[:4])
    names = bb.variants(d.get("title"), d.get("original_title"))
    subj = {"target": f"{d.get('title')} ({year})", "tmdb_id": film["id"], "title": d.get("title"),
            "year": year, "names": names, "notes": [],
            "date": d.get("release_date") or film["date"], "votes": film["votes"],
            "pool": film["pool"],
            "directors": list(dict.fromkeys(c["name"] for c in (d.get("credits") or {}).get("crew", [])
                                            if c.get("job") == "Director")),
            "genres": [g["name"] for g in d.get("genres", [])],
            "levels": {"L2": bb.scrub(bb.describe(d, 2)[0], names)}}
    n1, record = bb.nameless_one(subj, d, directory, rewrite or bb.rewrite_with_model)
    subj["levels"]["N1"] = n1
    subj["nameless"] = record
    return subj


def subjects(directory=None, rewrite=None):
    """A subject for every candidate with a director on TMDB, and the
    titles of those without one, which cannot be scored."""
    out, skipped = [], []
    for film in candidates(directory):
        subj = subject(film, directory, rewrite)
        (out if subj["directors"] else skipped).append(subj if subj["directors"] else film["title"])
    return out, skipped


# --- asking -----------------------------------------------------------------------

def probe_title(spec, subj):
    """The title probe: knowledge_edge's question, its verdict on the
    director, and this script's on the premise."""
    film = {"id": subj["tmdb_id"], "title": subj["title"], "date": subj["date"],
            "directors": subj["directors"]}
    r = ke.ask(spec, film)
    out = {k: r.get(k) for k in ("director", "premise", "verdict", "seconds", "cost", "error")}
    out["admits_nothing"] = None if r.get("error") else admits_nothing(r.get("premise"))
    return out


def probe(spec, subj, which):
    if which == "by_title":
        return probe_title(spec, subj)
    return bb.recognise(spec, subj, which)


def ask(spec, subj, pause=None):
    """Every probe for [subj], as one record."""
    record = {"script": SCRIPT, "model": spec, "tmdb_id": subj["tmdb_id"], "title": subj["title"],
              "year": subj["year"], "date": subj["date"], "votes": subj["votes"],
              "pool": subj["pool"], "directors": subj["directors"], "genres": subj["genres"]}
    for which in PROBES:
        record[which] = probe(spec, subj, which)
        time.sleep(PAUSE if pause is None else pause)
    record["class"] = classify(record)
    return record


def again(records, by_id, log, pause=None):
    """[records] with every probe that failed or could not be read asked
    again. Each record is written to [log], so the new file holds the
    whole set."""
    out = []
    for r in records:
        bad = [w for w in PROBES if (r.get(w) or {}).get("error")]
        if bad:
            r = dict(r)
            for which in bad:
                r[which] = probe(r["model"], by_id[r["tmdb_id"]], which)
                time.sleep(PAUSE if pause is None else pause)
            r["class"] = classify(r)
        log.write(r)
        out.append(r)
    return out


# --- judging ------------------------------------------------------------------------

def classify(record):
    """KNOWN, ANNOUNCED, DESCRIBED, UNKNOWN or FAILED for one record."""
    if any((record.get(w) or {}).get("error") or record.get(w) is None for w in PROBES):
        return "FAILED"
    told = record["by_title"]
    if told["verdict"] == "right":
        return "ANNOUNCED" if told["admits_nothing"] else "KNOWN"
    if record["L2"].get("recognised") or record["N1"].get("recognised"):
        return "DESCRIBED"
    return "UNKNOWN"


def latest(records):
    """One record per model and film: the last with no failed probe, else the last."""
    out = {}
    for r in records:
        key = (r["model"], r["tmdb_id"])
        if key not in out or classify(r) != "FAILED" or classify(out[key]) == "FAILED":
            out[key] = r
    return list(out.values())


def by_month(records):
    """{model: {month: {class: n}}}, months in order."""
    out = {}
    for r in records:
        row = out.setdefault(r["model"], {}).setdefault(r["date"][:7], dict.fromkeys(CLASSES, 0))
        row[classify(r)] += 1
    return {m: dict(sorted(rows.items())) for m, rows in out.items()}


def short(spec):
    """`gemini-3.1-flash-lite` for `openrouter:google/gemini-3.1-flash-lite`."""
    return spec.rpartition("/")[2].partition(":")[2] or spec.rpartition("/")[2]


def unknown_tables(records, weaker=DEFAULT_MODELS[1]):
    """The rows UNKNOWN to every model, and those UNKNOWN to [weaker]
    only, each sorted by vote count, most first. A film is in a table
    only when every model has a record for it with no failed probe."""
    films = {}
    for r in records:
        films.setdefault(r["tmdb_id"], {})[r["model"]] = r
    models = sorted({r["model"] for r in records})
    every, only = [], []
    for by_model in films.values():
        if set(by_model) != set(models) or any(classify(r) == "FAILED" for r in by_model.values()):
            continue
        classes = {m: classify(r) for m, r in by_model.items()}
        row = dict(next(iter(by_model.values())))
        row["classes"] = classes
        row["said"] = {m: said(r) for m, r in by_model.items()}
        row["near"] = sorted(m for m, r in by_model.items() if near(r))
        if all(c == "UNKNOWN" for c in classes.values()):
            every.append(row)
        elif classes.get(weaker) == "UNKNOWN":
            only.append(row)
    order = lambda rows: sorted(rows, key=lambda r: (-r["votes"], r["title"]))
    return order(every), order(only)


COLUMNS = ("unknown_to", "title", "year", "release_date", "director", "genres", "votes",
           "tmdb_id", "pool", "classes", "said", "near_guess")
# Words too common to say two titles are near each other.
COMMON = {"the", "and", "movie", "film", "part", "live", "with", "for", "from", "story", "tour"}


def title_words(title):
    """The distinctive words of [title]: three letters or more, accents
    folded, common words left out."""
    return {w for w in ke.words(title) if len(w) >= 3 and w not in COMMON}


def near(record):
    """True when a description made the model name another film that
    shares a distinctive word with this one's title. The matcher wants the title
    itself, within a year, so a working title ("Minions 3"), a near
    spelling ("40 Dates in 40 Nights") or the film before it in a series
    is not a match. Such a film may well be known. A word in common is a
    loose test on purpose: a film kept for a blind test should not be one
    of these."""
    mine = title_words(record["title"])
    return any(mine & title_words(record[w].get("title")) for w in ("L2", "N1")
               if not record[w].get("recognised")
               and str(record[w].get("title") or "").lower() != "unknown")


def said(record):
    """What a model named instead, for a reader to check by eye: a wrong
    director, and a film a description made it name. "" when it said
    unknown every time. A film named under a working title or a
    sequel's number is a miss to the matcher and shows here."""
    parts = []
    if record["by_title"].get("verdict") == "wrong":
        parts.append(f"director {record['by_title'].get('director')}")
    for which in ("L2", "N1"):
        named = str(record[which].get("title") or "").strip()
        if named and named.lower() != "unknown":
            parts.append(f"{which} {named} ({record[which].get('year')})")
    return "; ".join(parts)


def tsv_rows(every, only, weaker=DEFAULT_MODELS[1]):
    out = []
    for label, rows in (("both", every), (f"{short(weaker)} only", only)):
        for r in rows:
            out.append({"unknown_to": label, "title": r["title"], "year": r["year"],
                        "release_date": r["date"], "director": ", ".join(r["directors"]),
                        "genres": ", ".join(r["genres"]), "votes": r["votes"],
                        "tmdb_id": r["tmdb_id"], "pool": r["pool"],
                        "classes": ", ".join(f"{short(m)} {c}" for m, c in sorted(r["classes"].items())),
                        "said": " | ".join(f"{short(m)}: {t}" for m, t in sorted(r["said"].items()) if t),
                        "near_guess": ", ".join(short(m) for m in r["near"])})
    return out


def write_tsv(path, rows):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, COLUMNS, delimiter="\t", lineterminator="\n")
        w.writeheader()
        w.writerows(rows)


def report(records, out=None):
    """The printed tables, and the TSV at [out] if named."""
    records = latest(records)
    lines = []
    for model, months in by_month(records).items():
        lines.append(f"\n{model}\n  month    " + "  ".join(f"{c:>9}" for c in CLASSES))
        totals = dict.fromkeys(CLASSES, 0)
        for month, row in months.items():
            lines.append(f"  {month}  " + "  ".join(f"{row[c]:9}" for c in CLASSES))
            for c in CLASSES:
                totals[c] += row[c]
        lines.append("  all      " + "  ".join(f"{totals[c]:9}" for c in CLASSES))
        mine = [r for r in records if r["model"] == model]
        costs = [(r.get(w) or {}).get("cost") or 0 for r in mine for w in PROBES]
        lines.append(f"  {len(mine)} films, ${sum(costs):.4f} in all")
    every, only = unknown_tables(records)
    rows = tsv_rows(every, only)
    for label in sorted({r["unknown_to"] for r in rows}, key=lambda l: l != "both"):
        mine = [r for r in rows if r["unknown_to"] == label]
        lines.append(f"\nUNKNOWN to {label}: {len(mine)} films, "
                     f"{sum(bool(r['near_guess']) for r in mine)} with a near guess")
        for r in mine:
            lines.append(f"  {r['votes']:5}  {r['release_date']}  {r['title']} ({r['year']}), "
                         f"{r['director']}; {r['genres']}; TMDB {r['tmdb_id']}"
                         + (f"; near guess by {r['near_guess']}" if r["near_guess"] else ""))
    if out:
        write_tsv(out, rows)
        lines.append(f"\nthe table is in {out}")
    return lines


def main(argv):
    if argv and argv[0] == "--report":
        files = [a for a in argv[1:] if a.endswith(".jsonl")]
        out = next((a for a in argv[1:] if a.endswith(".tsv")), None)
        records = [r for p in files for r in run_log.read(p) if r.get("script") == SCRIPT]
        print("\n".join(report(records, out)))
        return
    bench_env.require("TMDB", SCRIPT)
    films = candidates()
    print(f"{len(films)} candidates: " + ", ".join(
        f"{sum(f['pool'] == p for f in films)} {p}" for p in ("top", "band")))
    if argv and argv[0] == "--prepare":
        rewrites = os.path.join(bb.CACHE, "rewrite")
        cached = os.listdir(rewrites) if os.path.isdir(rewrites) else []
        missing = [f for f in films if not any(n.startswith(f"{f['id']}-overview-") for n in cached)]
        print(f"{len(missing)} overviews to rewrite with {bb.REWRITER}, about "
              f"${len(missing) * 0.0006:.2f} at $0.0006 each")
        if missing:
            bench_env.require(bench_env.PROVIDER_KEYS[bb.REWRITER.partition(":")[0]], "the rewriter")
    done, skipped = subjects()
    if skipped:
        print(f"{len(skipped)} without a director on TMDB, left out: " + "; ".join(skipped))
    if argv and argv[0] == "--prepare":
        print(f"{len(done)} subjects ready")
        return
    by_id = {s["tmdb_id"]: s for s in done}
    log = run_log.RunLog("unknown")
    if argv and argv[0] == "--again":
        records = latest([r for p in argv[1:] for r in run_log.read(p)
                          if r.get("script") == SCRIPT])
        records = again(records, by_id, log)
    else:
        records = []
        for spec in bench_env.models(argv, DEFAULT_MODELS):
            print(f"{spec}: {len(done)} films, 3 probes each, about "
                  f"${len(done) * 3 * 0.0001:.2f} at $0.0001 a call")
            for subj in done:
                record = ask(spec, subj)
                log.write(record)
                records.append(record)
                if record["class"] == "FAILED":
                    errors = [(record.get(w) or {}).get("error") for w in PROBES]
                    print(f"    {subj['title']}: {'; '.join(e[:60] for e in errors if e)}")
    print(f"every record is in {os.path.relpath(log.path, HERE)}")
    print("\n".join(report(records)))


if __name__ == "__main__":
    main(sys.argv[1:])
