"""Sort by feel, not by relatedness — the fast test, built from the keys.

The recommendation benchmark is the honest one and takes minutes. This is
its cheap relative: one call per target, a list handed over, and a score in
a couple of seconds. It exists because the application needs a check it can
run when you paste an API key, and because a fast test that predicts the
slow one is worth having.

What makes it hard is the salting. Each list holds two groups of films
from the key. The right answers are rated `match` 8 or more: strong
matches in feel and substance. The decoys are rated `match` 3 or less,
and each is in the key for a reason a relatedness sort rewards: its
`basis` is the same subject, lineage, crew, influence or director. A
model that sorts by how related the films are will lift the decoys. Only
attention to what a film is like to sit through scores well.

Series are left out, because the question asks about films.

Scored by pairwise accuracy: over every pair of one right answer and one
decoy, how often the model put the right answer first. Two baselines are
computed from the same lists and printed beside it: a random order, and an
order that puts every relatedness-basis film first. So the trap is
measured rather than asserted.

  G_KEY=... python3 vibe_sort.py [model ...]
"""
import glob, json, os, random, re, statistics, sys, time, urllib.error, urllib.request

KEYS = {"google": os.environ.get("G_KEY"), "anthropic": os.environ.get("A_KEY"),
        "mistral": os.environ.get("M_KEY"), "openrouter": os.environ.get("OR_KEY")}
HERE = os.path.dirname(os.path.abspath(__file__))
PER_TIER = int(os.environ.get("PER_TIER", "4"))
# What a relatedness sort would lift. `mode` and `form` are about how a
# film plays, so they are the two bases left out.
RELATED = {"subject", "lineage", "crew", "influence", "director"}

def split_title(text):
    years = re.findall(r"(1[89]\d\d|20\d\d)", str(text))
    year = years[-1] if years else None
    title = re.sub(r"\(?\b(1[89]\d\d|20\d\d)\b\)?", "", str(text)) if year else str(text)
    return re.sub(r"[^a-z0-9]", "", title.lower()), year

def questions():
    """One list per target: up to PER_TIER right answers, then as many decoys.

    The hardest right answers are chosen first: those whose basis is not a
    relatedness kind, which a relatedness sort would bury. Then the higher
    match. Decoys are taken highest match first, the ones nearest to
    passing. Ties keep the key's order, so the lists are stable.
    """
    out = []
    for path in sorted(glob.glob(os.path.join(HERE, "keys", "gold_*.json"))):
        data = json.load(open(path))
        films = [e for e in data["entries"] if e.get("kind") != "series"]
        right = sorted((e for e in films if e["match"] >= 8),
                       key=lambda e: (e["basis"] in RELATED, -e["match"]))
        decoys = sorted((e for e in films if e["match"] <= 3 and e["basis"] in RELATED),
                        key=lambda e: -e["match"])
        tiers = [right[:PER_TIER], decoys[:PER_TIER]]
        if all(tiers):
            out.append({"target": data["target"], "tiers": tiers})
    return out

def ask(spec, question, seed):
    films = [f"{e['title']} ({e['year']})" for tier in question["tiers"] for e in tier]
    shuffled = films[:]
    random.Random(seed).shuffle(shuffled)
    prompt = (f"Order these films by how much each one *feels* like "
              f"{question['target']} -- the same register, pace, palette and texture, "
              f"what it is like to sit through -- rather than by how related they are "
              f"in subject, director or genre. Most alike in feel first: "
              f"{'; '.join(shuffled)}. "
              'Answer JSON only: {"order":["Title (Year)", ...]} with every film once.')
    provider, _, model = spec.partition(":")
    start = time.monotonic()
    def post(url, payload, headers):
        req = urllib.request.Request(url, json.dumps(payload).encode(),
                                     {"Content-Type": "application/json", **headers})
        with urllib.request.urlopen(req, timeout=180) as r:
            return json.load(r)
    if provider == "google":
        d = post(f"https://generativelanguage.googleapis.com/v1beta/models/"
                 f"{model}:generateContent?key={KEYS['google']}",
                 {"contents": [{"parts": [{"text": prompt}]}],
                  "generationConfig": {"temperature": 0.3,
                                       "responseMimeType": "application/json"}}, {})
        text = "".join(p.get("text", "") for p in d["candidates"][0]["content"]["parts"])
    elif provider == "anthropic":
        payload = {"model": model, "max_tokens": 2048, "system": "JSON only.",
                   "messages": [{"role": "user", "content": prompt}]}
        if "-5" not in model:
            payload["temperature"] = 0.3
        d = post("https://api.anthropic.com/v1/messages", payload,
                 {"x-api-key": KEYS["anthropic"], "anthropic-version": "2023-06-01"})
        text = "".join(b.get("text", "") for b in d["content"] if b["type"] == "text")
    else:
        host = ("https://api.mistral.ai/v1/chat/completions" if provider == "mistral"
                else "https://openrouter.ai/api/v1/chat/completions")
        d = post(host, {"model": model, "temperature": 0.3,
                        "response_format": {"type": "json_object"},
                        "messages": [{"role": "system", "content": "JSON only."},
                                     {"role": "user", "content": prompt}]},
                 {"Authorization": f"Bearer {KEYS[provider]}"})
        text = d["choices"][0]["message"]["content"]
    order = json.loads(text[text.find("{"):text.rfind("}") + 1])["order"]
    return order, time.monotonic() - start

def score(question, order):
    """Pairwise accuracy, weighted by how much of the list came back."""
    want, place = {}, {}
    for rank, tier in enumerate(question["tiers"]):     # 0 = the right answers
        for e in tier:
            want[split_title(f"{e['title']} ({e['year']})")] = rank
    for i, answer in enumerate(order):
        key = split_title(answer)
        hit = key if key in want else next(
            (k for k in want if k[1] == key[1] and len(key[0]) >= 6
             and (k[0].startswith(key[0]) or key[0].startswith(k[0]))), None)
        if hit and hit not in place:
            place[hit] = i
    right = total = 0
    for a, ra in want.items():
        for b, rb in want.items():
            if ra < rb and a in place and b in place:
                total += 1
                right += place[a] < place[b]
    return (right / total if total else 0.0) * (len(place) / len(want))

BASELINE_DRAWS = 2000

def baseline(question, related_first):
    """The mean score of seeded random orders over this question's list.

    With `related_first`, every relatedness-basis film goes ahead of the
    rest and only the order inside each half is random: the trap, measured.
    Without it, the whole order is random: chance, measured on the same
    list rather than assumed.
    """
    films = [e for tier in question["tiers"] for e in tier]
    rng, scores = random.Random(0), []
    for _ in range(BASELINE_DRAWS):
        order = films[:]
        rng.shuffle(order)
        if related_first:
            order.sort(key=lambda e: e["basis"] not in RELATED)     # stable
        scores.append(score(question, [f"{e['title']} ({e['year']})" for e in order]))
    return statistics.fmean(scores)

QUESTIONS = questions()
if not QUESTIONS:
    sys.exit(f"no target in {os.path.join(HERE, 'keys')} has both right answers and decoys")
for q in QUESTIONS:
    print(f"  {q['target']:30} {len(q['tiers'][0])} right answers, {len(q['tiers'][1])} decoys")
chance = statistics.fmean(baseline(q, False) for q in QUESTIONS)
trap = statistics.fmean(baseline(q, True) for q in QUESTIONS)
print(f"{len(QUESTIONS)} targets; answering by relatedness alone would score {trap:.2f}; "
      f"chance is {chance:.2f}\n")
for spec in (sys.argv[1:] or ["google:gemini-3.1-flash-lite"]):
    scores, slowest = [], 0.0
    for q in QUESTIONS:
        try:
            order, elapsed = ask(spec, q, 0)
        except Exception as e:
            print(f"  {spec}: {q['target']}: {str(e)[:60]}")
            continue
        scores.append(score(q, order))
        slowest = max(slowest, elapsed)
    if scores:
        print(f"  {statistics.fmean(scores):.2f}  {spec:44} slowest {slowest:5.1f}s")
