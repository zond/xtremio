"""Collect the screening round's numbers into results.tsv and unrated.tsv.

Reads rec_*.log, vibe_*.log, calls_rec_*.jsonl, calls_vibe_*.jsonl and
pool_rec_*.json in this directory. Writes results.tsv, unrated.tsv and the
merged pool for the bench dir. Never prints keys.
"""
import glob, json, os, re, statistics, sys, time, unicodedata, urllib.parse, urllib.request

OUT = os.path.dirname(os.path.abspath(__file__))
BENCH = "/home/zond/projects/strem/xtremio/tool/recommendations"
sys.path.insert(0, BENCH)
import bench_env

TMDB = bench_env.secret("TMDB")
OBSCURE = ("Avalon", "The American Astronaut", "Wave Twisters", "The Call of Cthulhu")
models = [l.strip() for l in open(os.path.join(OUT, "models.txt")) if l.strip()]


def tag(m):
    return m.replace("/", "_").replace(".", "_")


def calls(path):
    return [json.loads(l) for l in open(path)] if os.path.exists(path) else []


def parse_rec(path):
    text = open(path).read() if os.path.exists(path) else ""
    per = {}
    for t, got, ch in re.findall(r"^  (.+?\(\d{4}\))\s+([\d.]+) vs ([\d.]+) chance", text, re.M):
        per[t.strip()] = (float(got), float(ch))
    inkey = re.search(r"in the key\s+([\d.]+)", text)
    unreal = re.search(r"(\d+) of (\d+) are not films", text)
    return per, (float(inkey.group(1)) if inkey else None), (
        (int(unreal.group(1)), int(unreal.group(2))) if unreal else None), text


def parse_vibe(path):
    text = open(path).read() if os.path.exists(path) else ""
    m = re.search(r"^\s+([\d.]+)\s+openrouter:", text, re.M)
    base = re.search(r"relatedness alone would score ([\d.]+); chance is ([\d.]+)", text)
    return (float(m.group(1)) if m else None), (base.groups() if base else None), text


def n_titles(text):
    try:
        a = json.loads(text[text.find("{"):text.rfind("}") + 1])
        return len(a.get("titles") if "titles" in a else a.get("films", []))
    except Exception:
        return 0


rows = []
for m in models:
    t = tag(m)
    per, inkey, unreal, rtext = parse_rec(os.path.join(OUT, f"rec_{t}.log"))
    vibe, base, vtext = parse_vibe(os.path.join(OUT, f"vibe_{t}.log"))
    rc = calls(os.path.join(OUT, f"calls_rec_{t}.jsonl"))
    vc = calls(os.path.join(OUT, f"calls_vibe_{t}.jsonl"))
    ok = [c for c in rc if not c.get("error")]
    lifts = {k: g - c for k, (g, c) in per.items()}
    obscure = [v for k, v in lifts.items() if k.split(" (")[0] in OBSCURE]
    suggested = sum(n_titles(c.get("text", "")) for c in ok)
    times = [c["elapsed"] for c in rc if not c.get("error")]
    vtimes = [c["elapsed"] for c in vc if not c.get("error")]
    costs = [c["usage"]["cost"] for c in rc + vc if (c.get("usage") or {}).get("cost") is not None]
    rcost = [c["usage"]["cost"] for c in rc if (c.get("usage") or {}).get("cost") is not None]
    reason = [((c.get("usage") or {}).get("completion_tokens_details") or {}).get("reasoning_tokens") or 0
              for c in rc if c.get("usage")]
    outtok = [(c.get("usage") or {}).get("completion_tokens") or 0 for c in rc if c.get("usage")]
    fails = [f"rec:{c['prompt'][5:40]}..: {c['error']}" for c in rc if c.get("error")] + \
            [f"vibe: {c['error']}" for c in vc if c.get("error")]
    routed = sorted({c.get("routed") for c in rc + vc if c.get("routed")})
    real = None
    if unreal and suggested:
        real = 1 - unreal[0] / suggested
    rows.append({
        "model": m,
        "lift_all": statistics.fmean(lifts.values()) if lifts else None,
        "lift_obscure": statistics.fmean(obscure) if obscure else None,
        "targets_answered": len(per),
        "obscure_answered": len(obscure),
        "per_target": {k.split(" (")[0]: round(v, 2) for k, v in lifts.items()},
        "vibe": vibe,
        "in_key": inkey,
        "suggested": suggested,
        "unrated": unreal[1] if unreal else None,
        "not_on_tmdb": unreal[0] if unreal else None,
        "real": real,
        "rec_median_s": statistics.median(times) if times else None,
        "rec_slowest_s": max(times) if times else None,
        "vibe_slowest_s": max(vtimes) if vtimes else None,
        "cost_per_rec_answer": statistics.fmean(rcost) if rcost else None,
        "cost_total": sum(costs),
        "reasoning_tokens_mean": statistics.fmean(reason) if reason else None,
        "output_tokens_mean": statistics.fmean(outtok) if outtok else None,
        "failures": fails,
        "routed": routed,
        "vibe_baselines": base,
    })

json.dump(rows, open(os.path.join(OUT, "results.json"), "w"), indent=1)
cols = ["model", "lift_obscure", "lift_all", "vibe", "in_key", "real", "suggested", "unrated",
        "not_on_tmdb", "rec_median_s", "rec_slowest_s", "vibe_slowest_s", "cost_per_rec_answer",
        "cost_total", "reasoning_tokens_mean", "output_tokens_mean", "targets_answered",
        "per_target", "failures", "routed"]


def fmt(v):
    if v is None:
        return ""
    if isinstance(v, float):
        return f"{v:.4f}" if v < 0.1 and v > -0.1 and v != 0 else f"{v:.2f}"
    if isinstance(v, (list, dict)):
        return json.dumps(v).replace("\t", " ")
    return str(v)


rows.sort(key=lambda r: -(r["lift_obscure"] if r["lift_obscure"] is not None else -9))
with open(os.path.join(OUT, "results.tsv"), "w") as f:
    f.write("\t".join(cols) + "\n")
    for r in rows:
        f.write("\t".join(fmt(r[c]) for c in cols) + "\n")
print("grand total cost from usage: %.4f" % sum(r["cost_total"] for r in rows))
for r in rows:
    print(f"{r['model']:34} obs {fmt(r['lift_obscure']):>6} all {fmt(r['lift_all']):>6} "
          f"vibe {fmt(r['vibe']):>5} key {fmt(r['in_key']):>5} real {fmt(r['real']):>5} "
          f"med {fmt(r['rec_median_s']):>6} max {fmt(r['rec_slowest_s']):>6} "
          f"$/ans {fmt(r['cost_per_rec_answer']):>7} $tot {r['cost_total']:.4f} "
          f"rsn {fmt(r['reasoning_tokens_mean'])} out {fmt(r['output_tokens_mean'])} "
          f"n={r['targets_answered']} fails={len(r['failures'])}")
    for x in r["failures"]:
        print("     FAIL", x)
    print("     per target", r["per_target"], "routed", r["routed"])

# ---- unrated pool ----
sys.argv = ["x"]


def norm(text):
    text = unicodedata.normalize("NFKD", str(text))
    text = "".join(c for c in text if not unicodedata.combining(c))
    title = re.sub(r"^(the|a|an)\b", "", text.strip().lower())
    return re.sub(r"[^a-z0-9]", "", title)


def tmdb_find(title, year):
    """('film'|'series', tmdb title, year) for a match within a year, else None."""
    for kind, titled, dated, label in (("movie", "title", "release_date", "film"),
                                       ("tv", "name", "first_air_date", "series")):
        q = {"query": title, "year": year} if year else {"query": title}
        url = f"https://api.themoviedb.org/3/search/{kind}?" + urllib.parse.urlencode(q)
        req = urllib.request.Request(url, headers={"Authorization": f"Bearer {TMDB}"})
        try:
            with urllib.request.urlopen(req, timeout=20) as r:
                results = json.load(r).get("results", [])
        except Exception as e:
            return ("lookup failed", bench_env.describe(e, 40), "")
        for m in results[:5]:
            got = (m.get(dated) or "")[:4]
            if not year or (got.isdigit() and abs(int(got) - int(year)) <= 1):
                return (label, m.get(titled), got)
        time.sleep(0.1)
    return None


pool = []
for m in models:
    p = os.path.join(OUT, f"pool_rec_{tag(m)}.json")
    if os.path.exists(p):
        pool += json.load(open(p))
old = json.load(open(os.path.join(OUT, "pool_unrated.before.json")))
for o in old:
    o.setdefault("from", "2026-09 pool")
merged, order = {}, []
for item in pool + old:
    try:
        y = int(item.get("year") or 0)
    except (TypeError, ValueError):
        y = 0
    k = (item["target"], norm(item.get("title", "")))
    hit = next((kk for kk in merged if kk[0] == k[0] and kk[1] == k[1]
                and (not y or not merged[kk]["year"] or abs(merged[kk]["year"] - y) <= 1)), None)
    if hit is None:
        merged[(k[0], k[1], y)] = {"target": item["target"], "title": item.get("title"), "year": y,
                                   "kind": item.get("kind", ""), "models": [], "whys": [],
                                   "from": item.get("from", "2026-12-14 screen")}
        hit = (k[0], k[1], y)
    e = merged[hit]
    mm = item.get("model", "").replace("openrouter:", "")
    if mm not in e["models"]:
        e["models"].append(mm)
    if item.get("why"):
        e["whys"].append(item["why"])

# kinds from the raw answers (the bench's pool drops `kind`)
kinds = {}
for f in glob.glob(os.path.join(OUT, "calls_rec_*.jsonl")):
    for c in calls(f):
        try:
            a = json.loads(c["text"][c["text"].find("{"):c["text"].rfind("}") + 1])
        except Exception:
            continue
        for x in a.get("titles", a.get("films", [])):
            kinds.setdefault(norm(x.get("title", "")), x.get("kind", ""))

with open(os.path.join(OUT, "unrated.tsv"), "w") as f:
    f.write("target\ttitle\tyear\tkind\tmodels\tn_models\ttmdb\ttmdb_match\tfrom\twhy\n")
    for e in sorted(merged.values(), key=lambda e: (e["target"], -len(e["models"]), e["title"] or "")):
        kind = e["kind"] or kinds.get(norm(e["title"] or ""), "")
        found = tmdb_find(e["title"], e["year"] or None) if TMDB else None
        conf = "yes" if found and found[0] in ("film", "series") else ("?" if found else "no")
        tm = f"{found[0]}: {found[1]} ({found[2]})" if found else ""
        if not kind and found and found[0] in ("film", "series"):
            kind = found[0] + " (tmdb)"
        f.write("\t".join(str(x).replace("\t", " ") for x in (
            e["target"], e["title"], e["year"] or "", kind, ",".join(e["models"]), len(e["models"]),
            conf, tm, e["from"], (e["whys"][0] if e["whys"] else ""))) + "\n")
        time.sleep(0.05)

out_pool = []
for item in pool + old:
    out_pool.append(item)
json.dump(out_pool, open(os.path.join(OUT, "pool_merged.json"), "w"), indent=1)
print(f"unrated: {len(pool)} new suggestions, {len(old)} old; {len(merged)} distinct")
per_target = {}
for e in merged.values():
    per_target[e["target"]] = per_target.get(e["target"], 0) + 1
print("distinct per target", per_target)
per_model = {}
for item in pool:
    per_model[item["model"]] = per_model.get(item["model"], 0) + 1
print("pooled per model", per_model)
pt = {}
for item in pool:
    pt.setdefault(item["model"], {}).setdefault(item["target"].split(" (")[0], 0)
    pt[item["model"]][item["target"].split(" (")[0]] += 1
print(json.dumps(pt, indent=0))
