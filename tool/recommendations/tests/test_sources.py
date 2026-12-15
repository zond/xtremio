"""Offline tests for the told levels' other fact sources (FACTS=C, W, CW).
No call leaves the machine.

  python3 -m unittest discover -s tests -v        (from tool/recommendations)
"""
import email.message, io, os, sys, tempfile, unittest, urllib.error, urllib.request
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, HERE)

import blind_bench as bb, providers, recommend_bench as rb, titles
from test_blind import detail


def setUpModule():
    def no_network(*_a, **_k):
        raise AssertionError("a test tried to reach the network")
    patcher = mock.patch.object(urllib.request, "urlopen", no_network)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    quiet = mock.patch("time.sleep", lambda _s: None)
    quiet.start()
    unittest.addModuleCleanup(quiet.stop)


META = {"name": "Wave Twisters", "description": "A  dentist\nfights with sound.",
        "releaseInfo": "2001", "genres": ["Animation", "Music"], "runtime": "46 min",
        "country": "United States", "director": ["Syd Garon", "Eric Henry"],
        "writer": "Pen Person, Pen Person", "cast": ["Q Bert", "Yogafrog"],
        "awards": "1 win"}


def item(qid):
    return {"mainsnak": {"snaktype": "value", "datavalue": {"value": {"id": qid}}},
            "rank": "normal"}


CLAIMS = {
    "P136": [item("Qanim"), item("Qmusic")],
    "P57": [item("Qgaron")],
    "P58": [item("Qpen")],
    "P161": [item(f"Qcast{i}") for i in range(1, 9)],
    "P364": [item("Qen")],
    "P495": [item("Qus"), {**item("Qold"), "rank": "deprecated"}],
    "P921": [item("Qhiphop")],
    "P144": [item("Qalbum")],
    "P577": [{"mainsnak": {"snaktype": "value", "datavalue": {"value": {"time": t}}},
              "rank": "normal"} for t in ("+2002-05-01T00:00:00Z", "+2001-03-01T00:00:00Z")],
    "P2047": [{"mainsnak": {"snaktype": "value", "datavalue": {"value": {
        "amount": "+46", "unit": "http://www.wikidata.org/entity/Q7727"}}}, "rank": "normal"}]}
LABELS = {"Qanim": "animated film", "Qmusic": "musical film", "Qgaron": "Syd Garon",
          "Qpen": "Pen Person", "Qen": "English", "Qus": "United States", "Qold": "Gone",
          "Qhiphop": "turntablism", "Qalbum": "Wave Twisters (album)",
          **{f"Qcast{i}": f"Member {i}" for i in range(1, 9)}}
LEAD = ("Wave Twisters is a 2001 animated film. " + "It is set to a record. " * 60).strip()


def world(meta=META, qid="Q1", article="Wave Twisters", tmdb_imdb="tt7"):
    """TMDB, Cinemeta, Wikidata and Wikipedia for the made-up film, and what was asked."""
    asked = []

    def tmdb(path, params=None):
        asked.append(path)
        d = {**detail(), "id": 7}
        if tmdb_imdb:
            d["imdb_id"] = tmdb_imdb
        return {"movie/7": d, "movie/7/external_ids": {"imdb_id": "tt7"}}[path]

    def web(url, params):
        if url.startswith(bb.CINEMETA):
            asked.append(url)
            return {"meta": meta} if meta else {}
        if url == bb.WIKIDATA and params.get("list") == "search":
            asked.append(("search", params["srsearch"]))
            return {"query": {"search": [{"title": qid}] if qid else []}}
        if url == bb.WIKIDATA and params.get("props") == "claims|sitelinks":
            asked.append(("claims", params["ids"]))
            links = {"enwiki": {"title": article}} if article else {}
            return {"entities": {qid: {"claims": CLAIMS, "sitelinks": links}}}
        if url == bb.WIKIDATA and params.get("props") == "labels":
            asked.append(("labels", params["ids"]))
            return {"entities": {q: {"labels": {"en": {"value": LABELS[q]}}}
                                 for q in params["ids"].split("|") if q in LABELS}}
        if url == bb.WIKIPEDIA:
            asked.append(("lead", params["titles"], params.get("exintro")))
            return {"query": {"pages": [{"extract": LEAD}]}}
        raise AssertionError(f"unexpected {url}")
    return tmdb, web, asked


def sourced(facts, **kw):
    tmdb, web, asked = world(**kw)
    with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", tmdb), \
            mock.patch.object(bb, "web_get", web):
        subj = bb.subject("Wave Twisters (2001)", d, tmdb_id=7, facts=facts)
        again = bb.subject("Wave Twisters (2001)", d, tmdb_id=7, facts=facts)
    return subj, again, asked


class Switch(unittest.TestCase):
    def test_facts_parse(self):
        self.assertEqual([bb.parse_facts(x) for x in ("tmdb", "c", "Cinemeta", "w", "cw", None)],
                         ["tmdb", "C", "C", "W", "CW", "tmdb"])
        with self.assertRaises(SystemExit):
            bb.parse_facts("imdb")

    def test_a_level_that_would_send_tmdb_text_is_refused(self):
        tmdb, web, _ = world()
        with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", tmdb), \
                mock.patch.object(bb, "web_get", web):
            with self.assertRaisesRegex(LookupError, "FACTS=C sends only T2, T2a, T2c"):
                bb.subject("Wave Twisters (2001)", d, tmdb_id=7, facts="C", told=("T2L",))
        subj, _, _ = sourced("C")
        with self.assertRaises(LookupError):
            bb.question(subj, "T2b")

    def test_the_script_stops_on_a_level_that_would_send_tmdb_text(self):
        for levels in (["T2b"], ["T2a", "T2L"], ["T0"], [2]):
            with mock.patch.object(bb, "FACTS", "W"), mock.patch.object(bb, "LEVELS", levels), \
                    mock.patch.object(bb.bench_env, "require", lambda *a: "x"), \
                    mock.patch.object(bb, "subject", side_effect=AssertionError("built")):
                with self.assertRaises(SystemExit) as stop:
                    bb.main([])
            self.assertIn("FACTS=W", str(stop.exception), levels)

    def test_no_tmdb_text_reaches_a_sourced_question(self):
        for facts in ("C", "W", "CW"):
            subj, _, _ = sourced(facts)
            for level in bb.SOURCED:
                q = bb.question(subj, level)
                self.assertNotIn("heroes armed", q, (facts, level))
                self.assertNotIn("Keywords:", q, (facts, level))
                self.assertNotIn("Actor 1", q, (facts, level))
                self.assertIn("What is known about it:\n" + subj["told"], q)
        # T2a keeps its fallback sentence before the facts.
        subj, _, _ = sourced("C")
        self.assertEqual(bb.question(subj, "T2a"), rb.prompt_for("Wave Twisters (2001)")
                         + "\n\n" + bb.FALLBACK + "\n\nWhat is known about it:\n" + subj["told"])


class Cinemeta(unittest.TestCase):
    def test_c_gives_the_labelled_lines_it_has(self):
        subj, _, _ = sourced("C")
        self.assertEqual(subj["told"], "\n".join([
            "Overview: A dentist fights with sound.", "Year: 2001", "Genres: Animation, Music",
            "Runtime: 46 minutes", "Country: United States", "Director: Syd Garon, Eric Henry",
            "Writers: Pen Person", "Cast: Q Bert, Yogafrog", "Awards: 1 win"]))
        self.assertIn("Language: French", "\n".join(
            f"{k}: {v}" for k, v in bb.cinemeta_lines({"language": "French"})[1]))

    def test_cinemeta_is_asked_once_by_the_imdb_id(self):
        subj, _, asked = sourced("C")
        self.assertEqual([a for a in asked if isinstance(a, str) and "cinemeta" in a],
                         [f"{bb.CINEMETA}/movie/tt7.json"])
        self.assertEqual(subj["sourced"]["imdb"], "tt7")
        self.assertTrue(subj["sourced"]["cinemeta"])
        # Wikidata is not asked for C.
        self.assertFalse([a for a in asked if isinstance(a, tuple)])

    def test_the_imdb_id_comes_from_the_external_ids_when_the_detail_has_none(self):
        _, _, asked = sourced("C", tmdb_imdb=None)
        self.assertIn("movie/7/external_ids", asked)
        self.assertIn(f"{bb.CINEMETA}/movie/tt7.json", asked)

    def test_no_entry_is_said_and_the_question_is_t0s(self):
        subj, _, _ = sourced("C", meta=None)
        self.assertEqual(subj["told"], "")
        self.assertIn("no Cinemeta entry", subj["notes"])
        self.assertEqual(bb.question(subj, "T2a"), rb.prompt_for("Wave Twisters (2001)"))


class Wiki(unittest.TestCase):
    def test_w_gives_the_lead_and_the_items_fields(self):
        subj, _, _ = sourced("W")
        lines = subj["told"].splitlines()
        self.assertTrue(lines[0].startswith("Summary: Wave Twisters is a 2001 animated film."))
        self.assertLessEqual(len(lines[0]) - len("Summary: "), bb.LEAD_CHARS)
        self.assertTrue(lines[0].endswith("record."), lines[0][-30:])
        self.assertEqual(lines[1:], [
            "Year: 2001", "Genres: animated film, musical film", "Runtime: 46 minutes",
            "Original language: English", "Country: United States", "Director: Syd Garon",
            "Writers: Pen Person",
            "Cast: Member 1, Member 2, Member 3, Member 4, Member 5, Member 6",
            "Main subject: turntablism", "Based on: Wave Twisters (album)"])
        self.assertEqual((subj["sourced"]["wikidata"], subj["sourced"]["article"]),
                         ("Q1", "Wave Twisters"))

    def test_the_item_is_found_by_imdb_id_and_everything_is_asked_once(self):
        _, _, asked = sourced("W")
        self.assertEqual([a[0] for a in asked if isinstance(a, tuple)],
                         ["search", "claims", "labels", "lead"])
        self.assertIn(("search", "haswbstatement:P345=tt7"), asked)
        self.assertIn(("lead", "Wave Twisters", 1), asked)
        labels = next(a for a in asked if isinstance(a, tuple) and a[0] == "labels")[1]
        # Only the first six cast members are looked up; the deprecated country is not.
        self.assertNotIn("Qcast7", labels)
        self.assertNotIn("Qold", labels)

    def test_no_item_and_no_article_are_said(self):
        subj, _, _ = sourced("W", qid=None)
        self.assertEqual(subj["told"], "")
        self.assertIn("no Wikidata item with this IMDb id", subj["notes"])
        self.assertIn("no English Wikipedia article", subj["notes"])
        self.assertEqual(bb.question(subj, "T2a"), rb.prompt_for("Wave Twisters (2001)"))
        subj, _, _ = sourced("W", article=None)
        self.assertFalse(subj["told"].startswith("Summary:"))
        self.assertIn("Director: Syd Garon", subj["told"])
        self.assertEqual(subj["notes"], ["no English Wikipedia article"])


class Both(unittest.TestCase):
    def test_cw_is_cinemeta_then_what_it_lacks_then_the_lead(self):
        subj, _, _ = sourced("CW")
        lines = subj["told"].splitlines()
        c, _, _ = sourced("C")
        self.assertEqual(lines[:len(c["told"].splitlines())], c["told"].splitlines())
        rest = lines[len(c["told"].splitlines()):]
        self.assertEqual(rest[:-1], ["Original language: English", "Main subject: turntablism",
                                     "Based on: Wave Twisters (album)"])
        self.assertTrue(rest[-1].startswith("Summary: Wave Twisters is a 2001"))
        labels = [l.split(":", 1)[0] for l in lines]
        self.assertEqual(len(labels), len(set(labels)))

    def test_cinemeta_language_stands_for_the_original_language(self):
        subj, _, _ = sourced("CW", meta={**META, "language": "English"})
        self.assertIn("Language: English", subj["told"])
        self.assertNotIn("Original language:", subj["told"])


class Recording(unittest.TestCase):
    def test_a_record_names_its_facts_and_the_table_keeps_sources_apart(self):
        subj, _, _ = sourced("CW")

        def reply(spec, prompt, system=None, schema=None):
            return {"json": {"titles": [{"title": "Near", "year": 2000}]}, "cost": 0.001}
        with mock.patch.object(providers, "ask", reply):
            record = bb.ask("p:m", subj, "T2a", 0)
        self.assertEqual(record["facts"], "CW")
        key = {"index": titles.build_index([
            {"title": "Near", "year": 2000, "match": 9, "basis": "mode"},
            {"title": "Far", "year": 1990, "match": 1, "basis": "mode"}]), "chance": 0.5}
        old = {**record, "facts": None, "suggestions": [{"title": "Far", "year": 1990}]}
        lines, _ = bb.table({"p:m": [record, old]}, {"Wave Twisters (2001)": key},
                            rb.Reality(None))
        text = "\n".join(lines)
        # The old answer, with no `facts`, is a TMDB row of its own.
        self.assertIn(" T2a/CW +0.40  +0.40", text)
        self.assertIn(" T2a -0.40  -0.40", text)

    def test_again_refuses_another_source(self):
        subj, _, _ = sourced("C")
        failed = {"target": subj["target"], "model": "p:m", "level": "T2a", "run": 0,
                  "facts": "W", "error": "HTTP 429"}
        with self.assertRaises(ValueError):
            bb.again([failed], [subj], None)


class Polite(unittest.TestCase):
    def test_a_429_waits_and_asks_again_and_other_errors_do_not(self):
        calls, slept = [], []

        class Answer(io.BytesIO):
            def __enter__(self):
                return self

            def __exit__(self, *a):
                return False

        def busy(code):
            headers = email.message.Message()
            headers["Retry-After"] = "3"
            return urllib.error.HTTPError("u", code, "x", headers, io.BytesIO(b""))

        def urlopen(req, timeout=None):
            calls.append(req.full_url)
            if len(calls) == 1:
                raise busy(429)
            return Answer(b'{"ok": 1}')
        with mock.patch.object(urllib.request, "urlopen", urlopen), \
                mock.patch("time.sleep", slept.append):
            self.assertEqual(bb.web_get(bb.CINEMETA + "/movie/tt7.json", {}), {"ok": 1})
        self.assertEqual(calls, [bb.CINEMETA + "/movie/tt7.json"] * 2)
        self.assertIn(3.0, slept)

        def broken(req, timeout=None):
            calls.append(1)
            raise busy(500)
        calls.clear()
        with mock.patch.object(urllib.request, "urlopen", broken):
            with self.assertRaises(urllib.error.HTTPError):
                bb.web_get(bb.WIKIDATA, {"a": 1})
        self.assertEqual(len(calls), 1)


if __name__ == "__main__":
    unittest.main()
