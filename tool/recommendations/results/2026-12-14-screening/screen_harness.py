"""Run a bench script unchanged, recording every model call.

  python3 screen_harness.py <recommend_bench.py|vibe_sort.py> <tag> <spec ...>

Wraps providers.complete to record, per call: spec, elapsed seconds,
OpenRouter usage (tokens, cost), finish reason, routed provider, and the
raw text. Writes calls_<tag>.jsonl and, for recommend_bench, the pool the
script built as pool_<tag>.json, all in this directory. Never prints keys.

SCREEN_TARGETS (comma-separated substrings of key file names) limits the
keys the script sees, for smoke tests.
"""
import glob, json, os, runpy, sys, time, urllib.error, urllib.request

BENCH = "/home/zond/projects/strem/xtremio/tool/recommendations"
OUT = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, BENCH)
import bench_env  # loads .env

# The owner's .env carries the OpenRouter key on the O_KEY line. Use it for
# openrouter in this process only; nothing is written anywhere.
if not os.environ.get("OR_KEY") and os.environ.get("O_KEY", "").startswith("sk-or-"):
    os.environ["OR_KEY"] = os.environ.pop("O_KEY")
    bench_env.SECRETS = (*bench_env.SECRETS, "OR_KEY")

import providers

script, tag, specs = sys.argv[1], sys.argv[2], sys.argv[3:]
LOG = open(os.path.join(OUT, f"calls_{tag}.jsonl"), "a")

only = [s for s in os.environ.get("SCREEN_TARGETS", "").split(",") if s]
if only:
    _glob = glob.glob
    glob.glob = lambda pat, *a, **k: [p for p in _glob(pat, *a, **k)
                                      if "gold_" not in p or any(o in p for o in only)]


def complete(spec, prompt, system=None, google_schema=None, timeout=180):
    url, payload, headers = providers.request(spec, prompt, system, google_schema)
    req = urllib.request.Request(url, json.dumps(payload).encode(),
                                 {"Content-Type": "application/json", **headers})
    rec = {"script": os.path.basename(script), "spec": spec, "prompt": prompt[:200],
           "t0": time.time()}
    start = time.monotonic()
    try:
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                answer = json.load(r)
        except Exception as e:
            rec["error"] = bench_env.describe(e, 300)
            raise RuntimeError(rec["error"]) from None
        rec["elapsed"] = time.monotonic() - start
        rec["usage"] = answer.get("usage")
        rec["routed"] = answer.get("provider")
        rec["model_reported"] = answer.get("model")
        if "error" in answer:
            rec["error"] = bench_env.redact(json.dumps(answer["error"]))[:300]
            raise RuntimeError("in-body error: " + rec["error"])
        ch = (answer.get("choices") or [{}])[0]
        rec["finish"] = ch.get("finish_reason") or ch.get("native_finish_reason")
        text = providers.text_of(spec.partition(":")[0], answer)
        rec["text"] = text
        if not (text or "").strip():
            rec["error"] = "empty content (finish=%s)" % rec["finish"]
            raise RuntimeError(rec["error"])
        try:
            return json.loads(text[text.find("{"):text.rfind("}") + 1])
        except Exception as e:
            rec["error"] = "unparseable: " + type(e).__name__
            raise
    finally:
        rec.setdefault("elapsed", time.monotonic() - start)
        LOG.write(json.dumps(rec) + "\n")
        LOG.flush()


providers.complete = complete
sys.argv = [os.path.join(BENCH, script), *specs]
os.chdir(BENCH)
g = runpy.run_path(os.path.join(BENCH, script), run_name="__main__")
if "pool" in g and isinstance(g["pool"], list) and script.startswith("recommend"):
    json.dump(g["pool"], open(os.path.join(OUT, f"pool_{tag}.json"), "w"), indent=1)
