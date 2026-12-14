"""List the models each provider offers, with prices where the list has them.

  python3 list_models.py
  python3 list_models.py --provider openrouter --max-output-price 1

One table: provider, model id, input and output price in USD per million
tokens, context size in tokens, and release date. A provider is listed
when its key is set. OpenRouter needs no key and is always listed.

Only OpenRouter's list carries prices. Google, Anthropic and OpenAI list
none, so their price columns stay empty; their pricing pages have them.
Each list endpoint and its fields were checked on 2026-12-14 against the
page named in its function.
"""
import argparse, datetime, json, sys, urllib.parse, urllib.request

import bench_env, providers


def get(url, headers=None, timeout=40):
    req = urllib.request.Request(url, headers=headers or {})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return json.load(r)


def day(seconds):
    """A Unix time in seconds as a date, or "" for none."""
    if not seconds:
        return ""
    return datetime.datetime.fromtimestamp(int(seconds), datetime.timezone.utc).strftime("%Y-%m-%d")


def google(key):
    """https://aistudio.google.com/api-reference/models/list-models:
    `models[]` and `nextPageToken`, at most 1000 a page. Each model has
    `name` (`models/...`), `inputTokenLimit` and
    `supportedGenerationMethods`; no price and no date. Only models that
    answer `generateContent` are listed, since the bench asks nothing else.
    """
    rows, token = [], None
    while True:
        query = {"pageSize": 1000, **({"pageToken": token} if token else {})}
        page = get("https://generativelanguage.googleapis.com/v1beta/models?"
                   + urllib.parse.urlencode(query), {"x-goog-api-key": key})
        for m in page.get("models", []):
            if "generateContent" in m.get("supportedGenerationMethods", []):
                rows.append(("google", m["name"].split("/", 1)[-1], None, None,
                             m.get("inputTokenLimit"), "", False))
        token = page.get("nextPageToken")
        if not token:
            return rows


def anthropic(key):
    """https://platform.claude.com/docs/en/api/models/list: `data[]` with
    `id`, `created_at` (RFC 3339, the release) and `max_input_tokens`;
    pages through `has_more` and `last_id` as `after_id`, up to 1000 a
    page. No price."""
    rows, after = [], None
    while True:
        query = {"limit": 1000, **({"after_id": after} if after else {})}
        page = get("https://api.anthropic.com/v1/models?" + urllib.parse.urlencode(query),
                   {"Authorization": f"Bearer {key}",
                    "anthropic-version": providers.ANTHROPIC_VERSION})
        for m in page.get("data", []):
            rows.append(("anthropic", m["id"], None, None, m.get("max_input_tokens"),
                         (m.get("created_at") or "")[:10], False))
        after = page.get("last_id")
        if not page.get("has_more") or not after:
            return rows


def openai(key):
    """https://developers.openai.com/api/reference/resources/models/methods/list:
    `data[]` with `id`, `created` (Unix seconds) and `owned_by`; one
    page, no price, no context size. Every model is listed, embedding and
    speech models included, since the list does not say which answer
    text."""
    page = get("https://api.openai.com/v1/models", {"Authorization": f"Bearer {key}"})
    return [("openai", m["id"], None, None, None, day(m.get("created")), False)
            for m in page.get("data", [])]


def per_million(per_token):
    """OpenRouter's price per token, a decimal string, per million tokens.
    A negative price means the cost varies by route, so it is unknown."""
    try:
        value = float(per_token) * 1_000_000
    except (TypeError, ValueError):
        return None
    return value if value >= 0 else None


def openrouter(_key):
    """https://openrouter.ai/docs/api/api-reference/models/get-models:
    `data[]` with `id`, `created` (Unix seconds), `context_length` and
    `pricing.prompt` / `pricing.completion` in USD per token, as strings.
    Text-output models only by default. No key is sent: the list needs
    none. `pricing.overrides` holds other prices by weekday and hour,
    marked with * here."""
    rows, url = [], "https://openrouter.ai/api/v1/models"
    while url:
        page = get(url)
        for m in page.get("data", []):
            pricing = m.get("pricing") or {}
            rows.append(("openrouter", m["id"], per_million(pricing.get("prompt")),
                         per_million(pricing.get("completion")), m.get("context_length"),
                         day(m.get("created")), bool(pricing.get("overrides"))))
        following = (page.get("links") or {}).get("next")
        url = urllib.parse.urljoin(url, following) if following else None
        if url and urllib.parse.urlparse(url).hostname != "openrouter.ai":
            url = None
    return rows


LISTS = {"google": google, "anthropic": anthropic, "openai": openai, "openrouter": openrouter}


def price(value):
    return "" if value is None else f"{value:.2f}"


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--provider", action="append", default=[],
                        help="only these providers, comma-separated or repeated: "
                             + ", ".join(LISTS))
    parser.add_argument("--max-output-price", type=float, metavar="USD",
                        help="only models whose output costs at most this per million "
                             "tokens; models with no listed price are left out")
    args = parser.parse_args(argv)
    wanted = [p.strip() for arg in args.provider for p in arg.split(",") if p.strip()]
    for name in wanted:
        if name not in LISTS:
            parser.error(f"unknown provider {name!r}; providers are " + ", ".join(LISTS))
    rows = []
    for name, fetch in LISTS.items():
        if wanted and name not in wanted:
            continue
        key = bench_env.key(name)
        if name != "openrouter" and not key:
            print(f"skipping {name}: no {bench_env.PROVIDER_KEYS[name]} "
                  f"(set it in {bench_env.ENV_FILE})", file=sys.stderr)
            continue
        try:
            rows += fetch(key)
        except Exception as e:
            print(f"{name}: could not list the models: {bench_env.describe(e)}", file=sys.stderr)
    if args.max_output_price is not None:
        unpriced = sum(r[3] is None for r in rows)
        rows = [r for r in rows if r[3] is not None and r[3] <= args.max_output_price]
        if unpriced:
            print(f"{unpriced} models with no listed output price left out", file=sys.stderr)
    # Per provider, newest first; undated models last, by name.
    rows.sort(key=lambda r: r[1])
    rows.sort(key=lambda r: r[5], reverse=True)
    rows.sort(key=lambda r: r[0])
    width = max([len(r[1]) for r in rows] + [5])
    print(f"{'provider':11} {'model':{width}} {'in $/M':>8} {'out $/M':>8} {'context':>9}  released")
    for provider, model, cost_in, cost_out, context, released, varies in rows:
        mark = "*" if varies else " "
        print(f"{provider:11} {model:{width}} {price(cost_in):>8} {price(cost_out):>8}{mark}"
              f"{context or '':>9}  {released}")
    if any(r[6] for r in rows):
        print("\n* the price changes by weekday and hour; the base price is shown")


if __name__ == "__main__":
    main(sys.argv[1:])
