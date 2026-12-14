"""How a title a model names is matched to an entry in an answer key.

One place, because three scripts need the same answer: the bench, when
it scores a suggestion; the fold, when it decides whether a rated
suggestion is already in the key; and the sort, when it reads an order
back. Two of them disagreeing would count one film twice.

A key entry is one work under one spelling, and a model naming that work
is not obliged to pick the same one. The ways it legitimately differs:

  * the `aka` the entry records: one string or a list of them. An `aka`
    that ends in its own year, `Legion (2019)`, answers to that year
    instead of the entry's, which is how a series named by a later
    season's year is caught;
  * the part before a colon: `Tetsuo` for `Tetsuo: The Iron Man`;
  * a trailing alternative: `Birdman or (The Unexpected Virtue of
    Ignorance)`;
  * an accent, which is folded;
  * a bracketed second name the model adds itself: `The Returned (Les
    Revenants)`;
  * a year one out, since a festival year and a release year differ.

The year is what keeps two works with one name apart. `Elephant` (1989)
and `Elephant` (2003) are both in a key, and so are `Miami Vice` the
1984 series and the 2006 film. A suggestion is never matched across
more than a year, so neither can be scored as the other.
"""
import re, unicodedata

_YEAR = r"(1[89]\d\d|20\d\d)"


def norm_title(title):
    """A title reduced to what two spellings of it share.

    Accents are folded, not deleted, so `Caché` matches `Cache`. The
    title keeps its digits: `2046` and `Blade Runner 2049` stay what
    they are.
    """
    text = unicodedata.normalize("NFKD", str(title))
    text = "".join(c for c in text if not unicodedata.combining(c))
    text = re.sub(r"^(the|a|an)\b", "", text.strip().lower())
    return re.sub(r"[^a-z0-9]", "", text)


def year_of(year):
    """The first four-digit year in [year], as text, or None."""
    found = re.search(_YEAR, str(year)) if year is not None else None
    return found.group(1) if found else None


def key_of(title, year=None):
    """The index key for [title] and [year]: (normalised title, year).

    A title that carries its year in brackets, `Heat (1995)`, gives the
    year up to the key. A stated [year] wins over it.
    """
    text = str(title or "").strip()
    found = re.search(r"\s*\(" + _YEAR + r"\)\s*$", text)
    if found and text[:found.start()].strip():
        text, bracketed = text[:found.start()], found.group(1)
    else:
        bracketed = None
    return norm_title(text), year_of(year) or bracketed


def norm(text):
    """The key for one string, `Title (Year)` or `Title Year`.

    Only a year at the end is the year. One inside the title is part of
    the title, and a title that is nothing but a year is a title.
    """
    text = str(text).strip()
    found = re.search(r"\s+\(?" + _YEAR + r"\)?\s*$", text)
    if found:
        return norm_title(text[:found.start()]), found.group(1)
    return norm_title(text), None


def aliases(entry):
    """Every name [entry] should answer to.

    The cost of a miss is not neutral: the suggestion is dropped from
    scoring and sent to the pool to be rated a second time, so the model
    is neither credited nor charged for an answer already in the key.
    """
    aka = entry.get("aka") or []
    names = [entry["title"], *([aka] if isinstance(aka, str) else aka)]
    for name in list(names):
        head = str(name).split(":")[0].strip()
        if head and head != name:
            names.append(head)
    for name in list(names):
        head = re.sub(r"\s+or\s+\(.*\)\s*$", "", str(name)).strip()
        if head and head != name:
            names.append(head)
    return names


def keys_of(entry):
    """Every index key [entry] answers to, its own title's first."""
    out = []
    for name in aliases(entry):
        title, own_year = key_of(name)
        key = (title, own_year or year_of(entry.get("year")))
        if title and key not in out:
            out.append(key)
    return out


def build_index(entries):
    """Index key to entry. Every entry's own title goes in before any
    alias, so an alias can never displace a real entry it collides with."""
    index = {}
    for e in entries:
        index.setdefault(key_of(e["title"], e.get("year")), e)
    for e in entries:
        for key in keys_of(e):
            index.setdefault(key, e)
    return index


def _spellings(title):
    """[title] and what it could also mean: with a bracketed part taken
    out, and the bracketed part alone."""
    text = str(title or "").strip()
    out = [text]
    found = re.search(r"^(.*?)\s*\(([^()]+)\)\s*$", text)
    if found and not re.fullmatch(_YEAR, found.group(2).strip()):
        out += [found.group(1), found.group(2)]
    return [s for s in out if s.strip()]


def lookup(index, title, year=None):
    """The entry in [index] that [title] of [year] names, or None.

    Tried in order: the exact key; the same title a year either side;
    a title one of which begins the other, within a year, for the films
    the world shortens (`Jeanne Dielman`). Without a year, a title
    matches only when the key holds one work by that name.
    """
    wanted = []
    for spelling in _spellings(title):
        t, y = key_of(spelling, year)
        if t and (t, y) not in wanted:
            wanted.append((t, y))
    for t, y in wanted:
        if y and (t, y) in index:
            return index[(t, y)]
    for t, y in wanted:
        if not y:
            same = {id(e): e for (it, _iy), e in index.items() if it == t}
            if len(same) == 1:
                return next(iter(same.values()))
            continue
        near = [e for (it, iy), e in index.items()
                if it == t and iy and abs(int(iy) - int(y)) == 1]
        if near:
            return near[0]
    for t, y in wanted:
        if y and len(t) >= 8:
            for (it, iy), e in index.items():
                if (iy and abs(int(iy) - int(y)) <= 1
                        and (it.startswith(t) or t.startswith(it)) and len(it) >= 8):
                    return e
    return None
