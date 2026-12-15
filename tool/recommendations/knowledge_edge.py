"""Where a model's knowledge of films ends, by release date.

`blind_bench.py` measures what a model suggests for a film it is not
named. This measures when that case begins: for which release dates a
model, given only a title and year, can still say who directed the film.

The films are the most voted on TMDB for each month from January 2025
to November 2026, a few per month (`PER_MONTH`). The list is fetched
once and cached in `cache/knowledge/` (git ignores it), with each
film's directors from TMDB's credits.

Each model is asked, title and year only, for the director and a
one-sentence premise, with "unknown" allowed. The director is scored by
code against TMDB: right when every word of one of TMDB's directors'
names is in the answer, accents folded. The premise is kept in the run
record, unscored. A film's answer is one of right, wrong or unknown, and
the table gives the share right per release quarter, over the films
that were answered: a failed call is counted apart, never as wrong.

  python3 knowledge_edge.py [provider:model ...]        PER_MONTH=2
  python3 knowledge_edge.py --again runs/knowledge-....jsonl   asks only what failed
"""
import os, re, sys, time, unicodedata

import bench_env, blind_bench, providers, run_log

HERE = os.path.dirname(os.path.abspath(__file__))
DEFAULT_MODELS = ["openrouter:openai/gpt-6-luna", "openrouter:google/gemini-3.1-flash-lite"]
PER_MONTH = int(os.environ.get("PER_MONTH", "2"))
FIRST, LAST = (2025, 1), (2026, 11)
SYSTEM = "You answer questions about films. JSON only."


def months(first=FIRST, last=LAST):
    """Every (year, month) from [first] to [last], inclusive."""
    year, month = first
    while (year, month) <= last:
        yield year, month
        year, month = (year + 1, 1) if month == 12 else (year, month + 1)


def month_end(year, month):
    return 31 if month in (1, 3, 5, 7, 8, 10, 12) else 30 if month != 2 else (
        29 if year % 4 == 0 and (year % 100 or year % 400 == 0) else 28)


def films(per_month=None, directory=None):
    """The list, cached: the [per_month] most voted films of each month,
    each with its TMDB id, title, release date and directors."""
    per_month = PER_MONTH if per_month is None else per_month
    out = []
    for year, month in months():
        def discover(year=year, month=month):
            return blind_bench.tmdb_get("discover/movie", {
                "primary_release_date.gte": f"{year}-{month:02}-01",
                "primary_release_date.lte": f"{year}-{month:02}-{month_end(year, month)}",
                "sort_by": "vote_count.desc", "include_adult": "false", "page": 1})["results"]
        found = blind_bench.cached(f"knowledge/discover-{year}-{month:02}.json", discover, directory)
        for m in found[:per_month]:
            credits = blind_bench.cached(f"knowledge/credits-{m['id']}.json",
                                         lambda m=m: blind_bench.tmdb_get(f"movie/{m['id']}/credits"),
                                         directory)
            out.append({"id": m["id"], "title": m["title"], "date": m.get("release_date", ""),
                        "directors": [c["name"] for c in credits.get("crew", [])
                                      if c.get("job") == "Director"]})
    return out


def quarter(date):
    """`2025-05-02` as `2025 Q2`."""
    return f"{date[:4]} Q{(int(date[5:7]) - 1) // 3 + 1}"


def words(name):
    text = unicodedata.normalize("NFKD", str(name or ""))
    text = "".join(c for c in text if not unicodedata.combining(c)).lower()
    return set(re.findall(r"[a-z0-9]+", text))


def verdict(answer, directors):
    """right, wrong or unknown, for the director a model named."""
    said = str(answer or "").strip()
    if not said or "unknown" in said.lower() or said.lower() in ("n/a", "none"):
        return "unknown"
    got = words(said)
    return "right" if any(words(d) and words(d) <= got for d in directors) else "wrong"


def prompt_for(film):
    return (f"Who directed the film {film['title']} ({film['date'][:4]}), and what is it "
            "about? Answer JSON only: "
            '{"director":"","premise":"one sentence"}. If you do not know this film, '
            'answer {"director":"unknown","premise":"unknown"}.')


def ask(spec, film):
    record = {"script": "knowledge_edge.py", "model": spec, "tmdb_id": film["id"],
              "title": film["title"], "date": film["date"], "directors": film["directors"],
              "director": None, "premise": None, "verdict": None, "seconds": None,
              "input_tokens": None, "output_tokens": None, "cost": None, "error": None}
    start = time.monotonic()
    try:
        reply = providers.ask(spec, prompt_for(film), SYSTEM)
        record.update({k: reply.get(k) for k in ("input_tokens", "output_tokens", "cost")})
        answer = reply["json"]
        if not isinstance(answer, dict):
            raise ValueError("not an object")
        record["director"], record["premise"] = answer.get("director"), answer.get("premise")
        record["verdict"] = verdict(record["director"], film["directors"])
    except ValueError as e:
        record["error"] = f"malformed answer: {type(e).__name__}"
    except Exception as e:
        record["error"] = bench_env.describe(e, 200)
    record["seconds"] = time.monotonic() - start
    return record


def by_quarter(records):
    """{quarter: {"right": n, "wrong": n, "unknown": n, "failed": n, "of": n}}."""
    out = {}
    for r in records:
        row = out.setdefault(quarter(r["date"]),
                             {"right": 0, "wrong": 0, "unknown": 0, "failed": 0, "of": 0})
        row[r["verdict"] or "failed"] += 1
        row["of"] += 1
    return dict(sorted(out.items()))


def answered(row):
    return row["of"] - row["failed"]


def edge(table):
    """The first quarter in which under half of the answered films got
    the director right, or None. A failed call is no answer: counting it
    as wrong would read a rate limit as the end of knowledge."""
    return next((q for q, row in table.items()
                 if answered(row) and row["right"] / answered(row) < 0.5), None)


def latest(records):
    """One record per model and film: the last that answered, else the last."""
    out = {}
    for r in records:
        key = (r["model"], r["tmdb_id"])
        if key not in out or not r.get("error") or out[key].get("error"):
            out[key] = r
    return list(out.values())


def main(argv):
    """Ask every film, or with `--again FILE...` ask only the films whose
    call failed in those runs, and score the old answers with the new."""
    earlier = []
    if argv and argv[0] == "--again":
        files = [a for a in argv[1:] if a.endswith(".jsonl")]
        argv = [a for a in argv[1:] if not a.endswith(".jsonl")]
        earlier = latest([r for p in files for r in run_log.read(p)
                          if r.get("script") == "knowledge_edge.py"])
    bench_env.require("TMDB", "knowledge_edge.py")
    asked = [f for f in films() if f["directors"]]
    print(f"{len(asked)} films, {asked[0]['date']} to {asked[-1]['date']}")
    log = run_log.RunLog("knowledge")
    specs = bench_env.models(argv, sorted({r["model"] for r in earlier}) or DEFAULT_MODELS)
    for spec in specs:
        done = {r["tmdb_id"]: r for r in earlier if r["model"] == spec and not r.get("error")}
        records = list(done.values())
        for film in asked:
            if film["id"] in done:
                continue
            record = ask(spec, film)
            log.write(record)
            records.append(record)
            if record["error"]:
                print(f"    {film['title']}: {record['error'][:90]}")
            time.sleep(0.5)
        table = by_quarter(records)
        print(f"\n{spec}" + (f"  ({len(done)} answers from earlier runs)" if done else ""))
        for q, row in table.items():
            share = f"{row['right'] / answered(row):.2f}" if answered(row) else " -- "
            print(f"  {q}  right {share}  ({row['right']} right, {row['wrong']} wrong, "
                  f"{row['unknown']} unknown, of {answered(row)} answered"
                  + (f"; {row['failed']} calls failed" if row["failed"] else "") + ")")
        print(f"  first quarter below half: {edge(table) or 'none'}")
        print("  " + run_log.spend_line(records))
    print(f"every call is in {os.path.relpath(log.path, HERE)}")


if __name__ == "__main__":
    main(sys.argv[1:])
