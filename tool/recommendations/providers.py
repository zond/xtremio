"""One request shape per provider, and the text of its answer.

`recommend_bench.py` and `vibe_sort.py` ask through here, so a provider
is added or changed in one place. A spec is `provider:model`, such as
`google:gemini-3.1-flash-lite` or `openrouter:z-ai/glm-5.3-flash`.

No sampling parameter is sent unless TEMPERATURE is set, because the
app's function sends none (see `bench_env.temperature`). Every key goes
in a header. None goes in a URL.
"""
import json, urllib.request

import bench_env

# Anthropic, checked 2026-12-14 against
# https://platform.claude.com/docs/en/api/overview and
# https://platform.claude.com/docs/en/api/versioning. A Developer API key
# goes in `Authorization: Bearer` (`x-api-key` is the legacy fallback).
# The version stays at 2023-06-01 on purpose: 2026-10-21 removes
# `temperature` and answers 400 to any request that sends it, which
# would make TEMPERATURE experiments impossible.
ANTHROPIC_VERSION = "2023-06-01"


def request(spec, prompt, system=None, google_schema=None):
    """The URL, JSON body and headers [spec] would be asked with.

    [system] is the system instruction, sent where the provider has one.
    [google_schema] is Gemini's `responseSchema`; other providers get
    their plain JSON mode instead.
    """
    provider, _, model = spec.partition(":")
    key = bench_env.key(provider)
    temperature = bench_env.temperature()
    if provider == "google":
        # Checked 2026-12-14: https://aistudio.google.com/docs/api-key sends
        # the key as `x-goog-api-key`, and so does similar.js. The body is
        # similar.js's own, field for field. The generateContent reference
        # (https://aistudio.google.com/api-reference/generate-content/generate-content)
        # says `temperature` is "silently ignored on Gemini 3.6 Flash and
        # newer models".
        config = {"responseMimeType": "application/json"}
        if google_schema:
            config["responseSchema"] = google_schema
        if temperature is not None:
            config["temperature"] = temperature
        payload = {"contents": [{"parts": [{"text": prompt}]}], "generationConfig": config}
        if system:
            payload = {"system_instruction": {"parts": [{"text": system}]}, **payload}
        return (f"https://generativelanguage.googleapis.com/v1beta/models/"
                f"{model}:generateContent", payload, {"x-goog-api-key": key})
    if provider == "anthropic":
        payload = {"model": model, "max_tokens": 2048,
                   "messages": [{"role": "user", "content": prompt}]}
        if system:
            payload["system"] = system
        if temperature is not None:
            payload["temperature"] = temperature
        return ("https://api.anthropic.com/v1/messages", payload,
                {"Authorization": f"Bearer {key}", "anthropic-version": ANTHROPIC_VERSION})
    if provider == "openai":
        # The Responses API, as documented on 2026-12-14 at
        # https://developers.openai.com/api/docs/guides/text and
        # https://developers.openai.com/api/docs/guides/structured-outputs.
        # JSON mode is `text.format = {"type": "json_object"}`, the same
        # plain JSON mode the chat-completions providers below get. That
        # guide says the request fails unless the word "JSON" appears in the
        # context; both scripts' questions say "JSON only".
        payload = {"model": model, "input": prompt,
                   "text": {"format": {"type": "json_object"}}}
        if system:
            payload["instructions"] = system
        if temperature is not None:
            payload["temperature"] = temperature
        return ("https://api.openai.com/v1/responses", payload,
                {"Authorization": f"Bearer {key}"})
    if provider in ("mistral", "openrouter"):
        payload = {"model": model, "response_format": {"type": "json_object"},
                   "messages": ([{"role": "system", "content": system}] if system else [])
                   + [{"role": "user", "content": prompt}]}
        if temperature is not None:
            payload["temperature"] = temperature
        url = ("https://api.mistral.ai/v1/chat/completions" if provider == "mistral"
               else "https://openrouter.ai/api/v1/chat/completions")
        return url, payload, {"Authorization": f"Bearer {key}"}
    raise ValueError(f"unknown provider in {spec!r}")


def text_of(provider, answer):
    """The model's text in a provider's decoded JSON answer."""
    if provider == "google":
        return "".join(p.get("text", "") for p in answer["candidates"][0]["content"]["parts"])
    if provider == "anthropic":
        return "".join(b.get("text", "") for b in answer["content"] if b["type"] == "text")
    if provider == "openai":
        # `output` can hold reasoning and other items before the message,
        # and `output_text` exists only in the SDKs, so the text parts are
        # collected by type (the text guide's own warning).
        parts = [c for item in answer.get("output", []) if item.get("type") == "message"
                 for c in item.get("content", [])]
        if any(c.get("type") == "refusal" for c in parts):
            raise ValueError("the model refused")
        return "".join(c.get("text", "") for c in parts if c.get("type") == "output_text")
    return answer["choices"][0]["message"]["content"]


def parse_json(text):
    """The JSON value in a model's reply: an object or an array.

    The whole reply is tried first. Failing that, the value is cut out
    from its first opening bracket to the last matching closing one,
    which survives a model that wraps its JSON in prose or a code fence.
    A bare array is an answer too: some models drop the wrapping object.
    """
    text = str(text or "")
    try:
        return json.loads(text)
    except ValueError:
        pass
    starts = [i for i in (text.find("{"), text.find("[")) if i >= 0]
    if not starts:
        raise ValueError("no JSON in the answer")
    start = min(starts)
    end = text.rfind("}" if text[start] == "{" else "]")
    return json.loads(text[start:end + 1])


def usage_of(provider, answer):
    """Token counts and cost from a provider's decoded answer, where it
    gives them: `input_tokens`, `output_tokens`, `cost` (US dollars).

    Only OpenRouter reports a cost. The rest are None, not zero.
    """
    def number(value):
        return value if isinstance(value, (int, float)) and not isinstance(value, bool) else None
    if provider == "google":
        u = answer.get("usageMetadata") or {}
        out = [number(u.get(k)) for k in ("candidatesTokenCount", "thoughtsTokenCount")]
        return {"input_tokens": number(u.get("promptTokenCount")),
                "output_tokens": sum(o for o in out if o) if any(o is not None for o in out) else None,
                "cost": None}
    u = answer.get("usage") or {}
    if provider in ("anthropic", "openai"):
        return {"input_tokens": number(u.get("input_tokens")),
                "output_tokens": number(u.get("output_tokens")), "cost": None}
    return {"input_tokens": number(u.get("prompt_tokens")),
            "output_tokens": number(u.get("completion_tokens")),
            "cost": number(u.get("cost"))}


def ask(spec, prompt, system=None, google_schema=None, timeout=180):
    """Ask [spec] and answer what came back, as a dict.

    `json` is the parsed JSON value, `text` the model's own text, and
    `input_tokens`, `output_tokens` and `cost` are as [usage_of] gives
    them. Nothing in it comes from the request, so no key can be in it.
    """
    url, payload, headers = request(spec, prompt, system, google_schema)
    req = urllib.request.Request(url, json.dumps(payload).encode(),
                                 {"Content-Type": "application/json", **headers})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        answer = json.load(r)
    provider = spec.partition(":")[0]
    text = text_of(provider, answer)
    return {"json": parse_json(text), "text": text, **usage_of(provider, answer)}


def complete(spec, prompt, system=None, google_schema=None, timeout=180):
    """Ask [spec] and answer the JSON value in its reply (see [parse_json])."""
    return ask(spec, prompt, system, google_schema, timeout)["json"]
