"""How many recent films Wikipedia and Wikidata can describe at all.

`FACTS=W` in `blind_bench.py` sends the English Wikipedia lead and the
Wikidata fields of the item with the film's IMDb id. This counts, for
the 200 films of 2026 that `unknown_screen.py` screened, how often that
source has something to send. It asks no model.

For each film, the IMDb id comes from its cached TMDB record (an id,
nothing TMDB wrote). Then Wikidata is searched for the item with that id
(P345), the item is read with all its sitelinks, the English article's
lead is read, and the item's fields are labelled as W labels them. The
Wikimedia calls go through `blind_bench.web_get`: a second apart, and a
429 waits and asks again. Everything is cached in `cache/wiki/`.

A row says whether the film has an item, an English article, the lead's
length (whole, and as W sends it), whether W's text has a lead of at
least FULL_LEAD characters with a genre and a director (`w_full`), and
the other-language Wikipedias with an article.

  python3 coverage.py [unknown_films.tsv] [out.tsv]
"""
import csv, os, statistics, sys

import bench_env, blind_bench as bb, unknown_screen as us

HERE = os.path.dirname(os.path.abspath(__file__))
FULL_LEAD = 300
# Sitelinks that end in "wiki" but are not a language's Wikipedia.
NOT_WIKIPEDIAS = {"commonswiki", "specieswiki", "metawiki", "wikidatawiki", "mediawikiwiki",
                  "sourceswiki", "outreachwiki", "wikimaniawiki", "incubatorwiki"}
COLUMNS = ("tmdb_id", "title", "date", "quarter", "votes", "pool", "unknown_to", "imdb",
           "wikidata", "article", "lead_chars", "lead_sent_chars", "has_genre",
           "has_director", "w_full", "other_wikis")


def wikidata_full(qid, directory=None):
    """Item [qid]'s statements and every sitelink."""
    answer = bb.cached(f"wiki/wikidata-full-{qid}.json", lambda: bb.web_get(bb.WIKIDATA, {
        "action": "wbgetentities", "ids": qid, "props": "claims|sitelinks",
        "format": "json"}), directory)
    return ((answer or {}).get("entities") or {}).get(qid) or {}


def wikipedias(entity):
    """The language codes of the Wikipedias with an article on [entity],
    sorted: `dewiki` is "de", `zh_yuewiki` is "zh_yue"."""
    out = []
    for site in (entity.get("sitelinks") or {}):
        if site.endswith("wiki") and site not in NOT_WIKIPEDIAS:
            out.append(site[:-len("wiki")])
    return sorted(out)


def quarter(date):
    """`Q1` to `Q4` for a 2026 release date, by unknown_screen's quarters."""
    for i, (gte, lte) in enumerate(us.QUARTERS, 1):
        if gte <= date <= lte:
            return f"Q{i}"
    return "?"


def film_row(film, unknown_to="", directory=None):
    """What W has for candidate [film] (as `unknown_screen.candidates` gives it)."""
    d = bb.details(film["id"], directory)
    imdb = bb.imdb_of(d, directory)
    row = {"tmdb_id": film["id"], "title": film["title"], "date": film["date"],
           "quarter": quarter(film["date"]), "votes": film["votes"], "pool": film["pool"],
           "unknown_to": unknown_to, "imdb": imdb or "", "wikidata": "", "article": "",
           "lead_chars": 0, "lead_sent_chars": 0, "has_genre": False, "has_director": False,
           "w_full": False, "other_wikis": ""}
    qid = bb.wikidata_qid(imdb, directory) if imdb else None
    if not qid:
        return row
    entity = wikidata_full(qid, directory)
    row["wikidata"] = qid
    fields = dict(bb.wikidata_lines(entity, directory)) if entity else {}
    row["has_genre"], row["has_director"] = "Genres" in fields, "Director" in fields
    article = ((entity.get("sitelinks") or {}).get("enwiki") or {}).get("title")
    row["other_wikis"] = ",".join(w for w in wikipedias(entity) if w != "en")
    if article:
        row["article"] = article
        whole = bb.wikipedia_lead_whole(article, directory)
        row["lead_chars"] = len(whole)
        row["lead_sent_chars"] = len(bb.sentences_upto(whole, bb.LEAD_CHARS)) if whole else 0
    row["w_full"] = row["lead_sent_chars"] >= FULL_LEAD and row["has_genre"] and row["has_director"]
    return row


def quartiles(values):
    """(lower quartile, median, upper quartile) of [values], or Nones."""
    values = sorted(values)
    if not values:
        return (None, None, None)
    if len(values) == 1:
        return (values[0],) * 3
    q = statistics.quantiles(values, n=4, method="inclusive")
    return (q[0], q[1], q[2])


def summary(rows):
    """The shares for a group of rows, as a dict."""
    n = len(rows)
    share = lambda k: sum(1 for r in rows if k(r)) / n if n else None
    leads = [r["lead_chars"] for r in rows if r["article"]]
    others = [r for r in rows if not r["article"] and r["other_wikis"]]
    langs = {}
    for r in others:
        for w in r["other_wikis"].split(","):
            langs[w] = langs.get(w, 0) + 1
    return {"films": n, "wikidata": share(lambda r: r["wikidata"]),
            "article": share(lambda r: r["article"]), "lead_quartiles": quartiles(leads),
            "w_full": share(lambda r: r["w_full"]),
            "other_only": share(lambda r: not r["article"] and r["other_wikis"]),
            "other_only_languages": dict(sorted(langs.items(), key=lambda kv: (-kv[1], kv[0]))),
            "nothing": share(lambda r: not r["wikidata"])}


def groups(rows):
    """[(name, rows)]: all, by vote band, by quarter, and by what the screen found."""
    out = [("all", rows), ("most voted 100", [r for r in rows if r["pool"] == "top"]),
           ("small 100", [r for r in rows if r["pool"] == "band"])]
    out += [(q, [r for r in rows if r["quarter"] == q]) for q in ("Q1", "Q2", "Q3", "Q4")]
    out += [("unknown to both", [r for r in rows if r["unknown_to"] == "both"]),
            ("unknown to flash-lite only", [r for r in rows if r["unknown_to"] == "flash-lite only"])]
    return out


def unknown_of(path):
    """{tmdb id: "both" or "flash-lite only"} from unknown_screen's table."""
    out = {}
    if path and os.path.exists(path):
        with open(path, encoding="utf-8") as f:
            for r in csv.DictReader(f, delimiter="\t"):
                out[int(r["tmdb_id"])] = "both" if r["unknown_to"] == "both" else "flash-lite only"
    return out


def report(rows):
    lines = []
    pct = lambda v: "  -- " if v is None else f"{100 * v:4.0f}%"
    lines.append(f"{'group':28} films  item  article  W full  other only  nothing  "
                 f"lead q1/median/q3")
    for name, mine in groups(rows):
        s = summary(mine)
        q = "/".join("--" if v is None else f"{v:.0f}" for v in s["lead_quartiles"])
        lines.append(f"{name:28} {s['films']:5}  {pct(s['wikidata'])} {pct(s['article'])}    "
                     f"{pct(s['w_full'])}   {pct(s['other_only'])}     {pct(s['nothing'])}  {q}")
        if s["other_only_languages"]:
            lines.append(f"{'':30}other-language only: " + ", ".join(
                f"{k} {v}" for k, v in s["other_only_languages"].items()))
    bare = [r for r in rows if not r["wikidata"]]
    lines.append(f"\nno Wikidata item with the IMDb id ({len(bare)}):")
    lines += [f"  {r['votes']:5} {r['pool']:4} {r['date']} {r['title']} ({r['imdb'] or 'no IMDb id'})"
              f"{' unknown to ' + r['unknown_to'] if r['unknown_to'] else ''}" for r in bare]
    return lines


def write_tsv(path, rows):
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="") as f:
        w = csv.DictWriter(f, COLUMNS, delimiter="\t", lineterminator="\n")
        w.writeheader()
        w.writerows(rows)


def main(argv):
    bench_env.require("TMDB", "coverage.py")
    unknown_tsv = next((a for a in argv if a.endswith(".tsv") and os.path.exists(a)
                        and "unknown" in os.path.basename(a)), None)
    out = next((a for a in argv if a.endswith(".tsv") and a != unknown_tsv), None)
    unknown = unknown_of(unknown_tsv)
    rows = []
    films = us.candidates()
    for i, film in enumerate(films, 1):
        rows.append(film_row(film, unknown.get(film["id"], "")))
        if i % 20 == 0:
            print(f"  {i}/{len(films)}", flush=True)
    print("\n".join(report(rows)))
    if out:
        write_tsv(out, rows)
        print(f"\nthe table is in {out}")


if __name__ == "__main__":
    main(sys.argv[1:])
