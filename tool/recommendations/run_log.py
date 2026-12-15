"""One line per model call, kept under `runs/`.

A run's answers are worth more than the table printed from them. The
keys change when the pool is rated and folded in, and a saved answer can
be scored again against the new key without paying for it twice
(`recommend_bench.py --rescore`). Timing and cost are in the same line,
so a table can say what an answer took and what it cost.

Each line is one JSON object: which script, which model, which target,
what came back, how long it took, and the token counts and cost where
the provider gives them. A failed call is a line too, with `error`.
Nothing here comes from a request, and error text has passed through
`bench_env.describe`, so no key is written. Git ignores `runs/`.
"""
import json, os, secrets, statistics, time

HERE = os.path.dirname(os.path.abspath(__file__))
RUNS = os.path.join(HERE, "runs")


class RunLog:
    """Appends records to `runs/<script>-<UTC time>-<pid>-<random>.jsonl`.

    The file is created by the first record, so a run that asks nothing
    leaves nothing behind. The process id and six random hex digits keep
    two runs started in the same second apart: without them, two benches
    run side by side wrote into one file.
    """

    def __init__(self, script, directory=RUNS, now=None):
        stamp = time.strftime("%Y%m%d-%H%M%S", time.gmtime(now))
        unique = f"{os.getpid()}-{secrets.token_hex(3)}"
        self.path = os.path.join(directory, f"{script}-{stamp}-{unique}.jsonl")

    def write(self, record):
        os.makedirs(os.path.dirname(self.path), exist_ok=True)
        with open(self.path, "a", encoding="utf-8") as f:
            f.write(json.dumps(record, ensure_ascii=False) + "\n")


def read(path):
    """The records in [path], in order. A blank line is skipped."""
    with open(path, encoding="utf-8") as f:
        return [json.loads(line) for line in f if line.strip()]


def spend(records):
    """What [records] took and cost, for a summary line.

    Seconds are over the calls that answered. Cost is over the calls
    that reported one, with how many did, so a mean over three of twenty
    is not read as a mean over twenty.
    """
    seconds = [r["seconds"] for r in records
               if r.get("seconds") is not None and not r.get("error")]
    costs = [r["cost"] for r in records if r.get("cost") is not None]
    return {"median_s": statistics.median(seconds) if seconds else None,
            "slowest_s": max(seconds) if seconds else None,
            "cost_per_answer": statistics.fmean(costs) if costs else None,
            "cost_total": sum(costs) if costs else None,
            "costed": len(costs), "answered": len(seconds)}


def spend_line(records):
    """[spend] as one printable line."""
    s = spend(records)
    if not s["answered"]:
        return "speed       --     nothing answered"
    line = f"speed       median {s['median_s']:.1f}s, slowest {s['slowest_s']:.1f}s"
    if s["costed"]:
        line += (f"; cost ${s['cost_per_answer']:.4f} an answer, ${s['cost_total']:.4f} in all"
                 + ("" if s["costed"] == len(records) else f" ({s['costed']} of {len(records)} calls priced)"))
    else:
        line += "; cost not reported by this provider"
    return line
