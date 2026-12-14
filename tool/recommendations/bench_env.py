"""Keys, switches and safe error text for the bench scripts.

Every script here imports this module first. Importing it reads
`tool/recommendations/.env`, if the file exists, into the process
environment. A variable already set in the environment wins over the
file, so a one-off `G_KEY=... python3 vibe_sort.py` still works.

The file is plain `KEY=VALUE` lines. A line starting with `#` is a
comment, and so is ` #...` after an unquoted value. A value may be
wrapped in single or double quotes, which are removed. Nothing is
expanded: `$HOME` stays `$HOME`. An empty value counts as unset, so a
copy of `.env.example` sets nothing. Standard library only.

Nothing here prints, logs or writes a key. Keys go in request headers,
never in a URL, so no URL can carry one into an error message. Errors
are shown through [describe], which also blanks out any key it finds.
"""
import json, os, re, socket, sys, urllib.error

HERE = os.path.dirname(os.path.abspath(__file__))
ENV_FILE = os.path.join(HERE, ".env")

# Which variable holds which provider's key.
PROVIDER_KEYS = {"google": "G_KEY", "anthropic": "A_KEY", "openai": "O_KEY",
                 "mistral": "M_KEY", "openrouter": "OR_KEY"}
# Every variable whose value is a secret.
SECRETS = (*PROVIDER_KEYS.values(), "TMDB")

_LINE = re.compile(r"^(?:export\s+)?([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*)$")


def parse(text):
    """The `KEY=VALUE` pairs in [text], in order, and the bad line numbers.

    A bad line is reported by number only: its text could be a key.
    """
    pairs, bad = [], []
    for number, line in enumerate(text.splitlines(), 1):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        found = _LINE.match(line)
        if not found:
            bad.append(number)
            continue
        name, value = found.group(1), found.group(2).strip()
        if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
            value = value[1:-1]
        else:
            value = re.split(r"\s+#", value, maxsplit=1)[0].strip()
        pairs.append((name, value))
    return pairs, bad


def load(path=ENV_FILE, environ=os.environ):
    """Copy [path]'s values into [environ] where [environ] has none.

    Answers the names it set. A missing file is not an error.
    """
    try:
        with open(path, encoding="utf-8") as f:
            text = f.read()
    except FileNotFoundError:
        return []
    pairs, bad = parse(text)
    for number in bad:
        print(f"{os.path.basename(path)}: line {number} is not KEY=VALUE, ignored",
              file=sys.stderr)
    set_here = []
    for name, value in pairs:
        if value and not environ.get(name):
            environ[name] = value
            set_here.append(name)
    return set_here


def secret(name):
    """The value of secret variable [name], or None when it is unset.

    A key with whitespace or a control character in it would end up in a
    header, and Python's error for a bad header quotes the value. So such
    a key stops the script here, by name only.
    """
    value = os.environ.get(name) or None
    if value and (not value.isprintable() or re.search(r"\s", value)):
        sys.exit(f"{name} has whitespace or a control character in it; "
                 f"fix it in {ENV_FILE} or the environment")
    return value


def key(provider):
    """The key for [provider], or None. An unknown provider has none."""
    name = PROVIDER_KEYS.get(provider)
    return secret(name) if name else None


def require(name, script):
    """The value of [name], or a one-line exit that says where to set it."""
    value = secret(name)
    if not value:
        sys.exit(f"{script} needs {name}: set it in {ENV_FILE} "
                 f"(see .env.example) or in the environment")
    return value


def redact(text):
    """[text] with the value of every secret variable blanked out."""
    text = str(text)
    for name in SECRETS:
        value = os.environ.get(name)
        if value and len(value) >= 4:
            text = text.replace(value, f"[{name}]")
    return text


def describe(err, limit=90):
    """One line about [err] that is safe to print.

    An HTTP error gives its status and the provider's own message, if
    the body has one. Anything else gives its type and its text. Every
    piece passes through [redact] first.
    """
    if isinstance(err, urllib.error.HTTPError):
        message = ""
        try:
            body = json.loads(err.read().decode("utf-8", "replace"))
            found = body.get("error", body) if isinstance(body, dict) else body
            message = found.get("message", "") if isinstance(found, dict) else str(found)
        except Exception:
            pass
        text = f"HTTP {err.code}" + (f": {message}" if message else "")
    elif isinstance(err, (TimeoutError, socket.timeout)):
        text = "timed out"
    elif isinstance(err, urllib.error.URLError):
        text = f"network: {err.reason}"
    else:
        text = f"{type(err).__name__}: {err}"
    return redact(" ".join(text.split()))[:limit]


def temperature():
    """The sampling temperature to send, or None to send none.

    None by default, because that is what the app's function sends
    (`xtremio-xervice/functions/similar.js`). TEMPERATURE=0.7 sets one
    for an experiment.
    """
    value = os.environ.get("TEMPERATURE", "").strip()
    if not value:
        return None
    try:
        return float(value)
    except ValueError:
        sys.exit(f"TEMPERATURE must be a number, not {value!r}")


def models(argv, default):
    """The `provider:model` specs to run, without those that have no key.

    The command line wins, then MODELS (comma-separated), then [default].
    A spec whose provider has no key is skipped with a one-line notice.
    """
    specs = argv or [s.strip() for s in os.environ.get("MODELS", "").split(",") if s.strip()]
    specs = specs or list(default)
    runnable = []
    for spec in specs:
        provider, _, model = spec.partition(":")
        if provider not in PROVIDER_KEYS or not model:
            sys.exit(f"{spec!r} is not provider:model; providers are "
                     + ", ".join(PROVIDER_KEYS))
        if key(provider):
            runnable.append(spec)
        else:
            print(f"skipping {spec}: no {PROVIDER_KEYS[provider]} "
                  f"(set it in {ENV_FILE})")
    return runnable


load()
