"""Check an answer key against TMDB: does every film exist, with that year?

  python3 verify_gold.py keys/gold_avalon.json [keys/gold_heat.json ...]

TMDB comes from `.env` (see `bench_env.py`). Without it only the fields
are checked, and the script says the TMDB check was skipped.
"""
import json, os, sys, time, urllib.parse, urllib.request

import bench_env

TOKEN = bench_env.secret("TMDB")

def tmdb(path, **params):
    url = f"https://api.themoviedb.org/3/{path}?" + urllib.parse.urlencode(params)
    req = urllib.request.Request(url, headers={"Authorization": f"Bearer {TOKEN}"})
    with urllib.request.urlopen(req, timeout=25) as r:
        return json.load(r)

def check(title, year):
    """Exact-ish title match within a year either side, searching both the
    stated year and none: TMDB dates some films by festival, some by
    release. Films and series both, since the keys hold series and the
    app's question admits them; a check that knew only /search/movie
    would report every one of them missing.
    """
    seen = []
    for kind, titled, dated in (("movie", "title", "release_date"),
                                ("tv", "name", "first_air_date")):
        for params in ({"query": title, "year": year}, {"query": title}):
            try:
                results = tmdb(f"search/{kind}", **params).get("results", [])
            except Exception as e:
                return None, f"search failed: {bench_env.describe(e, 40)}"
            for m in results[:8]:
                got = (m.get(dated) or "")[:4]
                seen.append(f"{m.get(titled)} ({got or '?'})")
                if abs(int(got) - year) <= 1 if got.isdigit() else False:
                    return m, None
    return None, "no match; TMDB offers " + (", ".join(seen[:4]) or "nothing")

def main(path):
    data = json.load(open(path))
    entries = data["entries"]
    print(f"{data['target']}: {len(entries)} entries\n")
    if not TOKEN:
        print("TMDB is not set: checking fields only, not whether the titles exist\n")
    missing = fields = 0
    for e in entries:
        for required in ("title", "year", "match", "why", "basis", "what"):
            if required not in e or not str(e.get(required)).strip():
                print(f"  FIELD  {e.get('title','?')}: no {required}")
                fields += 1
        if not isinstance(e.get("match"), int) or not 0 <= e["match"] <= 10:
            print(f"  FIELD  {e.get('title','?')}: match is not a whole number 0-10")
            fields += 1
        if not TOKEN:
            continue
        hit, problem = check(e["title"], int(e["year"]))
        if problem:
            missing += 1
            print(f"  CHECK  {e['title']} ({e['year']}) - {problem}")
        time.sleep(0.15)
    matches = {}
    for e in entries:
        matches[e.get("match")] = matches.get(e.get("match"), 0) + 1
    histogram = dict(sorted(matches.items(), reverse=True,
                            key=lambda kv: kv[0] if isinstance(kv[0], int) else -1))
    verified = (f"{len(entries) - missing}/{len(entries)} verified on TMDB"
                if TOKEN else "TMDB check skipped")
    print(f"\n{verified}; {fields} field problems; match {histogram}")

USAGE = "usage: python3 verify_gold.py keys/gold_<name>.json [more keys ...]"


def run(argv):
    """Check each key named in [argv]. With none, print how to call it and exit 2."""
    if not argv:
        print(USAGE, file=sys.stderr)
        sys.exit(2)
    for path in argv:
        main(path)


if __name__ == "__main__":
    run(sys.argv[1:])
