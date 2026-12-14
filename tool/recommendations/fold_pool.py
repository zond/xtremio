"""Fold rated suggestions into the answer keys.

The keys started as research. Anything a model suggested that the research
had not listed went to a pool, was rated by the same rubric, and comes back
here. Without this step the benchmark scores agreement with our
researchers rather than knowledge of films.

Two things this changes, and both are intended:

  * a suggestion nobody had listed stops counting as a miss, so a model
    that knows something we did not is no longer punished for it;
  * the keys gain entries rated 0 or 1 -- films that were suggested and do
    not belong -- which the research would never have produced, since
    nobody lists what does not fit. A model that suggests one now scores
    low for it rather than nothing at all.

Each rated entry carries `match`, a whole number 0-10, on the same scale
as the keys. An entry without one, or still carrying the old `grade` or
`tone`, stops the fold before anything is written.

The second has a cost worth stating: the keys drift towards what models
suggest, and the chance baseline moves with them. That is the standard
price of pooling, and it is why the baseline is recomputed from the key
after folding rather than remembered from before.

Whether a rated title is already in a key is decided by `titles.lookup`,
the same matching the bench scores with. So a rating that arrives under
another spelling of a film the key holds (`The Golem` for `The Golem: How
He Came into the World`, `Cache` for `Cach\u00e9`) is skipped, not added
and counted twice, and a different work with the same name and another
year (`Elephant`, 1989 and 2003) is added beside it.

  python3 fold_pool.py            reads pool_rated.json: {target: [entry, ...]}
"""
import json, os, sys

import titles

HERE = os.path.dirname(os.path.abspath(__file__))
KEYS = os.path.join(HERE, "keys")


def check(rated):
    """The first problem in [rated], or None."""
    for target, entries in rated.items():
        for entry in entries:
            match = entry.get("match")
            if (not isinstance(match, int) or isinstance(match, bool)
                    or not 0 <= match <= 10 or "grade" in entry or "tone" in entry):
                return (f"{target}: {entry.get('title')!r} needs a whole-number `match` "
                        f"0-10 and no `grade` or `tone`")
    return None


def fold(data, entries):
    """Add each of [entries] the key [data] does not hold. Answers
    (added, skipped). An added entry is marked `pooled`: it came from a
    model, not from the research."""
    added = skipped = 0
    for entry in entries:
        index = titles.build_index(data["entries"])
        if titles.lookup(index, entry["title"], entry.get("year")) is not None:
            skipped += 1
            continue
        entry["pooled"] = True
        data["entries"].append(entry)
        added += 1
    return added, skipped


def main():
    with open(os.path.join(HERE, "pool_rated.json"), encoding="utf-8") as f:
        rated = json.load(f)
    files = {}
    for name in os.listdir(KEYS):
        if name.startswith("gold_") and name.endswith(".json"):
            with open(os.path.join(KEYS, name), encoding="utf-8") as f:
                files[json.load(f)["target"]] = os.path.join(KEYS, name)
    if not files:
        sys.exit(f"no answer keys found in {KEYS}")
    problem = check(rated)
    if problem:
        sys.exit(problem)
    added = skipped = 0
    for target, entries in rated.items():
        path = files.get(target)
        if not path:
            print(f"  no key for {target}")
            continue
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        a, s = fold(data, entries)
        added, skipped = added + a, skipped + s
        with open(path, "w", encoding="utf-8") as f:
            json.dump(data, f, indent=1, ensure_ascii=False)
        print(f"  {target}: {len(data['entries'])} entries")
    print(f"\n{added} folded in, {skipped} already present")


if __name__ == "__main__":
    main()
