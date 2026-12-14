"""Sort by feel, not by relatedness — the fast test, built from the keys.

The recommendation benchmark is the honest one and takes minutes. This is
its cheap relative: two calls per target, a list handed over each time,
and a score in a few seconds. It exists because the application needs a
check it can run when you paste an API key, and because a fast test that
predicts the slow one is worth having.

Two lists per target, two numbers:

  pairs   The salted list. Up to eight right answers, rated `match` 8 or
          more, and as many decoys, rated 3 or less and in the key for a
          reason a relatedness sort rewards: the same subject, lineage,
          crew, influence or director. Scored by pairwise accuracy: over
          every pair of one right answer and one decoy, how often the
          model put the right answer first. A model that sorts by how
          related the films are lifts the decoys.

  order   The spread list. About twenty films drawn evenly from the
          whole 0-10 range. Scored by rank correlation (Spearman's)
          between the model's order and the key's `match` values: 1 is
          the key's order, 0 is no relation, below 0 is backwards. (The
          key has ties, so a faultless answer scores just under 1.) This
          is the finer measure. `pairs` only asks whether the best beat
          the worst, and a capable model gets nearly all of those right;
          `order` also asks about the middle, where a 7 has to go above
          a 5.

Both are multiplied by the share of the list that came back, so leaving
films out cannot raise a score. Two baselines are computed from the same
lists and printed beside each: a random order, and an order that puts
every relatedness-basis film first. So the trap is measured, not
asserted.

Series are left out, because the question asks about films.

  python3 vibe_sort.py [provider:model ...]

Keys come from `.env` (see `bench_env.py`). Every call is written to
`runs/` (see `run_log.py`).
"""
import glob, json, os, random, statistics, sys, time

import bench_env, providers, run_log, titles

DEFAULT_MODELS = ["google:gemini-3.1-flash-lite"]
HERE = os.path.dirname(os.path.abspath(__file__))
PER_TIER = int(os.environ.get("PER_TIER", "8"))
SPREAD = int(os.environ.get("SPREAD", "20"))
# What a relatedness sort would lift. `mode` and `form` are about how a
# film plays, so they are the two bases left out.
RELATED = {"subject", "lineage", "crew", "influence", "director"}
BASELINE_DRAWS = 2000


def films_of(data):
    """The entries a list may use: films the key is sure exist."""
    return [e for e in data["entries"]
            if e.get("kind") != "series" and not e.get("invented") and not e.get("unverified")]


def salted(data, per_tier=None):
    """The `pairs` list for one key: right answers, then decoys.

    The hardest right answers are chosen first: those whose basis is not a
    relatedness kind, which a relatedness sort would bury. Then the higher
    match. Decoys are taken highest match first, the ones nearest to
    passing. Ties keep the key's order, so the lists are stable. None if
    the key lacks either group.
    """
    per_tier = PER_TIER if per_tier is None else per_tier
    films = films_of(data)
    right = sorted((e for e in films if e["match"] >= 8),
                   key=lambda e: (e["basis"] in RELATED, -e["match"]))
    decoys = sorted((e for e in films if e["match"] <= 3 and e["basis"] in RELATED),
                    key=lambda e: -e["match"])
    tiers = [right[:per_tier], decoys[:per_tier]]
    return tiers if all(tiers) else None


def spread(data, size=None):
    """The `order` list for one key: [size] films across the whole scale.

    One film from each `match` value in turn, 10 down to 0, round and
    round in the key's order until the list is full. So every part of
    the scale is in it, however lopsided the key.
    """
    size = SPREAD if size is None else size
    by_match = {m: [e for e in films_of(data) if e["match"] == m] for m in range(10, -1, -1)}
    out = []
    while len(out) < size and any(by_match.values()):
        for m in range(10, -1, -1):
            if by_match[m] and len(out) < size:
                out.append(by_match[m].pop(0))
    return out


def questions(directory=None):
    """One question per key that can make both lists."""
    out = []
    directory = directory or os.path.join(HERE, "keys")
    for path in sorted(glob.glob(os.path.join(directory, "gold_*.json"))):
        with open(path, encoding="utf-8") as f:
            data = json.load(f)
        tiers = salted(data)
        if tiers:
            out.append({"target": data["target"], "tiers": tiers, "spread": spread(data)})
    return out


def label(entry):
    return f"{entry['title']} ({entry['year']})"


def prompt_for(target, films, seed=0):
    shuffled = [label(e) for e in films]
    random.Random(seed).shuffle(shuffled)
    return (f"Order these films by how much each one *feels* like "
            f"{target} -- the same register, pace, palette and texture, "
            f"what it is like to sit through -- rather than by how related they are "
            f"in subject, director or genre. Most alike in feel first: "
            f"{'; '.join(shuffled)}. "
            'Answer JSON only: {"order":["Title (Year)", ...]} with every film once.')


def order_of(answer):
    """The list of titles in a parsed answer: under `order`, or the whole
    answer when the model drops the wrapping object."""
    found = answer.get("order") if isinstance(answer, dict) else answer
    if not isinstance(found, list) or not found:
        raise ValueError("no `order` list in the answer")
    return [str(x.get("title") if isinstance(x, dict) else x) for x in found]


def ask(spec, target, films, which):
    """One ordering from [spec], as a record for the run log."""
    record = {"script": "vibe_sort.py", "model": spec, "target": target, "list": which,
              "order": None, "seconds": None, "input_tokens": None,
              "output_tokens": None, "cost": None, "error": None}
    # Gemini has always been asked this one with no system instruction and
    # the rest with "JSON only.". Kept, so new numbers compare with old.
    system = None if spec.startswith("google:") else "JSON only."
    start = time.monotonic()
    try:
        reply = providers.ask(spec, prompt_for(target, films), system)
        record.update({k: reply.get(k) for k in ("input_tokens", "output_tokens", "cost")})
        record["order"] = order_of(reply["json"])
    except ValueError as e:
        record["error"] = f"malformed answer: {type(e).__name__}"
    except Exception as e:
        record["error"] = bench_env.describe(e, 200)
    record["seconds"] = time.monotonic() - start
    return record


def places(films, order):
    """Where each of [films] came in [order]: entry index to position.

    A film is found by its title and year, or by a title one of which
    begins the other in the same year. Each answer line places one film
    and each film is placed once.
    """
    index = {titles.key_of(e["title"], e["year"]): i for i, e in enumerate(films)}
    place = {}
    for position, answer in enumerate(order):
        key = titles.norm(answer)
        hit = index.get(key)
        if hit is None:
            hit = next((i for k, i in index.items() if k[1] == key[1] and len(key[0]) >= 6
                        and (k[0].startswith(key[0]) or key[0].startswith(k[0]))), None)
        if hit is not None and hit not in place:
            place[hit] = position
    return place


def pairs_score(tiers, order):
    """Pairwise accuracy, weighted by how much of the list came back."""
    films = [e for tier in tiers for e in tier]
    place = places(films, order)
    cut = len(tiers[0])
    right = total = 0
    for a in range(cut):
        for b in range(cut, len(films)):
            if a in place and b in place:
                total += 1
                right += place[a] < place[b]
    return (right / total if total else 0.0) * (len(place) / len(films))


def _ranks(values):
    """Ranks of [values], smallest first, ties sharing their mean rank."""
    order = sorted(range(len(values)), key=lambda i: values[i])
    ranks, i = [0.0] * len(values), 0
    while i < len(order):
        j = i
        while j + 1 < len(order) and values[order[j + 1]] == values[order[i]]:
            j += 1
        for k in range(i, j + 1):
            ranks[order[k]] = (i + j) / 2 + 1
        i = j + 1
    return ranks


def order_score(films, order):
    """Spearman's rank correlation between the model's order and `match`,
    weighted by how much of the list came back. Earlier means more alike,
    so a perfect answer is +1."""
    place = places(films, order)
    found = sorted(place)
    if len(found) < 3:
        return 0.0
    a = _ranks([-place[i] for i in found])
    b = _ranks([films[i]["match"] for i in found])
    ma, mb = statistics.fmean(a), statistics.fmean(b)
    va = sum((x - ma) ** 2 for x in a)
    vb = sum((y - mb) ** 2 for y in b)
    if not va or not vb:
        return 0.0
    rho = sum((x - ma) * (y - mb) for x, y in zip(a, b)) / (va * vb) ** 0.5
    return rho * (len(found) / len(films))


def baseline(films, scorer, related_first, draws=BASELINE_DRAWS):
    """The mean score of seeded random orders over one list.

    With `related_first`, every relatedness-basis film goes ahead of the
    rest and only the order inside each half is random: the trap, measured.
    Without it, the whole order is random: chance, measured on the same
    list instead of assumed.
    """
    rng, scores = random.Random(0), []
    for _ in range(draws):
        order = films[:]
        rng.shuffle(order)
        if related_first:
            order.sort(key=lambda e: e["basis"] not in RELATED)     # stable
        scores.append(scorer([label(e) for e in order]))
    return statistics.fmean(scores)


def baselines(asked, draws=BASELINE_DRAWS):
    """Chance and the relatedness trap for both measures, over [asked]."""
    out = {}
    for name, related in (("chance", False), ("related", True)):
        out[f"pairs_{name}"] = statistics.fmean(
            baseline([e for t in q["tiers"] for e in t],
                     lambda o, q=q: pairs_score(q["tiers"], o), related, draws) for q in asked)
        out[f"order_{name}"] = statistics.fmean(
            baseline(q["spread"], lambda o, q=q: order_score(q["spread"], o), related, draws)
            for q in asked)
    return out


def judge(spec, asked, log):
    """Both lists for every target. Answers (pairs scores, order scores, records)."""
    pairs, orders, records = [], [], []
    for q in asked:
        for which, films in (("pairs", [e for t in q["tiers"] for e in t]),
                             ("order", q["spread"])):
            record = ask(spec, q["target"], films, which)
            log.write(record)
            records.append(record)
            if record["error"]:
                print(f"  {spec}: {q['target']} ({which}): {record['error'][:70]}")
            elif which == "pairs":
                pairs.append(pairs_score(q["tiers"], record["order"]))
            else:
                orders.append(order_score(q["spread"], record["order"]))
    return pairs, orders, records


def main(argv):
    asked = questions()
    if not asked:
        sys.exit(f"no target in {os.path.join(HERE, 'keys')} has both right answers and decoys")
    for q in asked:
        print(f"  {q['target']:30} pairs: {len(q['tiers'][0])} right answers, "
              f"{len(q['tiers'][1])} decoys; order: {len(q['spread'])} films")
    b = baselines(asked)
    print(f"{len(asked)} targets")
    print(f"  pairs: chance is {b['pairs_chance']:.2f}; answering by relatedness alone "
          f"would score {b['pairs_related']:.2f}")
    print(f"  order: chance is {b['order_chance']:+.2f}; answering by relatedness alone "
          f"would score {b['order_related']:+.2f}\n")
    temperature = bench_env.temperature()
    print(f"temperature: {temperature if temperature is not None else 'none sent'}")
    log = run_log.RunLog("vibe")
    for spec in bench_env.models(argv, DEFAULT_MODELS):
        pairs, orders, records = judge(spec, asked, log)
        if not pairs and not orders:
            continue
        note = "" if len(pairs) == len(orders) == len(asked) else (
            f"  ONLY {len(pairs)} pairs and {len(orders)} order lists of {len(asked)} answered")
        print(f"  pairs {statistics.fmean(pairs) if pairs else float('nan'):.2f}  "
              f"order {statistics.fmean(orders) if orders else float('nan'):+.2f}  {spec}{note}")
        print("    " + run_log.spend_line(records))


if __name__ == "__main__":
    main(sys.argv[1:])
