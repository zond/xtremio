"""Offline tests for the blind bench and the knowledge edge. No call leaves the machine.

  python3 -m unittest discover -s tests -v        (from tool/recommendations)
"""
import io, json, os, sys, tempfile, unittest, urllib.request
from contextlib import redirect_stdout
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

import blind_bench as bb, knowledge_edge as ke, providers, recommend_bench as rb, run_log, titles


def setUpModule():
    def no_network(*_a, **_k):
        raise AssertionError("a test tried to reach the network")
    patcher = mock.patch.object(urllib.request, "urlopen", no_network)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    quiet = mock.patch("time.sleep", lambda _s: None)
    quiet.start()
    unittest.addModuleCleanup(quiet.stop)


def detail(reviews=(), keywords=("hip-hop", "turntablism")):
    """A TMDB answer for a made-up film, in the shape blind_bench reads."""
    return {
        "id": 7, "title": "Wave Twisters", "original_title": "Wave Twisters",
        "overview": "Wave Twisters follows heroes armed with the Wave Twister.",
        "release_date": "2001-03-01", "runtime": 46, "original_language": "en",
        "spoken_languages": [{"iso_639_1": "en", "english_name": "English"}],
        "genres": [{"name": "Music"}, {"name": "Animation"}],
        "production_countries": [{"name": "United States"}],
        "credits": {"cast": [{"name": f"Actor {i}", "order": i} for i in range(8, 0, -1)],
                    "crew": [{"name": "Syd Garon", "job": "Director", "department": "Directing"},
                             {"name": "Eric Henry", "job": "Director", "department": "Directing"},
                             {"name": "Pen Person", "job": "Screenplay", "department": "Writing"}]},
        "keywords": {"keywords": [{"name": k} for k in keywords]},
        "reviews": {"results": [{"content": c} for c in reviews]}}


class Scrubbing(unittest.TestCase):
    def test_the_title_and_its_variants_become_this_film(self):
        names = bb.variants("The Call of Cthulhu", "Call of Cthulhu: The Movie")
        text = ("The Call of Cthulhu is silent. I loved THE CALL OF CTHULHU, and call of "
                "cthulhu's score. Call of Cthulhu: The Movie is long. Cthulhu sleeps.")
        got = bb.scrub(text, names)
        self.assertNotIn("Call of", got)
        self.assertNotIn("CALL OF", got)
        self.assertNotIn("call of", got)
        self.assertTrue(got.startswith("This film is silent."), got)
        self.assertIn("I loved this film, and this film's score.", got)
        # The monster is not the title.
        self.assertIn("Cthulhu sleeps.", got)

    def test_a_one_word_title_is_matched_as_a_name_only(self):
        got = bb.scrub("Heat is long. The heat of LA. I saw HEAT twice. Heatwave.",
                       bb.variants("Heat"))
        self.assertEqual(got, "This film is long. The heat of LA. I saw this film twice. Heatwave.")

    def test_an_article_and_a_singular_go_with_the_name(self):
        got = bb.scrub("Armed with the Wave Twister, a relic.", bb.variants("Wave Twisters"))
        self.assertEqual(got, "Armed with this film, a relic.")

    def test_curly_apostrophes_are_apostrophes(self):
        got = bb.scrub("Ocean’s Eleven and Ocean's Eleven.", bb.variants("Ocean's Eleven"))
        self.assertEqual(got, "This film and this film.")

    def test_no_level_names_the_film(self):
        long_review = "Wave Twisters is " + "great " * 200
        stub = {"search/movie": {"results": [
                    {"id": 7, "release_date": "2001-03-01", "vote_count": 9},
                    {"id": 8, "release_date": "1950-01-01", "vote_count": 99}]},
                "movie/7": detail(reviews=[long_review, "Short. Wave Twisters."])}
        with tempfile.TemporaryDirectory() as d, \
                mock.patch.object(bb, "tmdb_get", lambda path, params=None: stub[path]):
            subj = bb.subject("Wave Twisters (2001)", d)
        self.assertEqual(subj["tmdb_id"], 7)
        for level, text in subj["levels"].items():
            self.assertNotIn("Twister", text, level)
            self.assertNotIn("twister", text, level)


class Description(unittest.TestCase):
    def test_each_level_adds_to_the_one_before(self):
        d = detail(reviews=["one " * 50, "two " * 400, "three " * 10, "four", "five", "six"])
        one, _ = bb.describe(d, 1)
        two, _ = bb.describe(d, 2)
        three, notes = bb.describe(d, 3)
        self.assertEqual(one, f"Overview: {d['overview']}")
        self.assertTrue(two.startswith(one) and three.startswith(two))
        for line in ("Year: 2001", "Genres: Music, Animation", "Runtime: 46 minutes",
                     "Original language: English", "Country: United States",
                     "Director: Syd Garon, Eric Henry", "Writers: Pen Person",
                     "Cast: Actor 1, Actor 2, Actor 3, Actor 4, Actor 5, Actor 6",
                     "Keywords: hip-hop, turntablism"):
            self.assertIn(line, two)
        self.assertNotIn("Actor 7", two)
        self.assertNotIn("What reviewers wrote", two)
        excerpts = [l for l in three.splitlines() if l.startswith('- "')]
        # Five, the longest first, each cut near 600 characters.
        self.assertEqual(len(excerpts), 5)
        self.assertTrue(excerpts[0].startswith('- "two two'))
        self.assertTrue(excerpts[1].startswith('- "one one'))
        self.assertLessEqual(len(excerpts[0]), bb.REVIEW_CHARS + 10)
        self.assertTrue(excerpts[0].endswith(' ..."'))
        self.assertNotIn("six", three)
        self.assertEqual(notes, [])

    def test_without_reviews_level_three_is_level_two_and_says_so(self):
        d = detail(reviews=[], keywords=[])
        two, _ = bb.describe(d, 2)
        three, notes = bb.describe(d, 3)
        self.assertEqual(two, three)
        self.assertIn("no reviews on TMDB, so L3 is L2", notes)
        self.assertIn("no keywords on TMDB", notes)
        self.assertNotIn("Keywords:", two)

    def test_review_markup_is_removed(self):
        self.assertEqual(bb.clean("<p>A <b>bold</b> **film** &amp; more</p>"),
                         "A bold film & more")

    def test_tmdb_is_asked_once_and_then_read_from_the_cache(self):
        asked = []

        def fetch(path, params=None):
            asked.append(path)
            return {"search/movie": {"results": [{"id": 7, "release_date": "2001-03-01"}]},
                    "movie/7": detail()}[path]
        with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", fetch):
            first = bb.subject("Wave Twisters (2001)", d)
            second = bb.subject("Wave Twisters (2001)", d)
        self.assertEqual(asked, ["search/movie", "movie/7"])
        self.assertEqual(first["levels"], second["levels"])

    def test_the_question_is_the_apps_about_this_film(self):
        text = bb.prompt_for("DESCRIPTION")
        self.assertIn("This is a film you may not know", text)
        self.assertIn("DESCRIPTION", text)
        self.assertTrue(text.endswith(rb.prompt_for("this film")))
        self.assertIn("feel", text)
        self.assertIn("do not include the film itself", text)


SUBJ = {"target": "Wave Twisters (2001)", "title": "Wave Twisters", "year": 2001,
        "names": ["Wave Twisters", "Wave Twister"], "notes": [],
        "levels": {1: "L1 text", 2: "L2 text", 3: "L3 text"}}


class Asking(unittest.TestCase):
    def test_the_target_itself_is_dropped_and_counted(self):
        record = {"suggestions": [{"title": "Wave Twisters", "year": 2001},
                                  {"title": "Wave Twisters", "year": 1980},
                                  {"title": "Fantastic Planet", "year": 1973}], "error": None}
        bb.drop_itself(record, SUBJ)
        self.assertEqual([s["title"] for s in record["itself"]], ["Wave Twisters"])
        self.assertEqual([(s["title"], s["year"]) for s in record["suggestions"]],
                         [("Wave Twisters", 1980), ("Fantastic Planet", 1973)])
        only = bb.drop_itself({"suggestions": [{"title": "Wave Twisters", "year": 2002}],
                               "error": None}, SUBJ)
        self.assertEqual((only["suggestions"], only["error"]), ([], "only the film itself"))

    def test_recognition_is_a_separate_call_with_the_same_description(self):
        prompts = []

        def reply(spec, prompt, system=None, schema=None):
            prompts.append(prompt)
            if "Which film is this?" in prompt:
                return {"json": {"title": "Wave Twisters", "year": 2001}, "cost": 0.001}
            return {"json": {"titles": [{"title": "Wave Twisters", "year": 2001},
                                        {"title": "Fantastic Planet", "year": 1973}]},
                    "cost": 0.002}
        with mock.patch.object(providers, "ask", reply):
            record = bb.ask("p:m", SUBJ, 2, 0)
        self.assertEqual(len(prompts), 2)
        self.assertTrue(all("L2 text" in p for p in prompts))
        self.assertNotIn("Which film", prompts[0])
        self.assertNotIn("Name 10", prompts[1])
        self.assertTrue(record["recognition"]["recognised"])
        self.assertEqual((record["level"], record["run"], record["script"]),
                         (2, 0, "blind_bench.py"))
        self.assertEqual(len(record["itself"]), 1)
        self.assertEqual(record["suggestions"], [{"title": "Fantastic Planet", "year": 1973}])

    def test_unknown_and_a_wrong_film_are_not_recognised(self):
        for answer in ({"title": "unknown", "year": 0}, {"title": "Akira", "year": 1988},
                       {"title": "Wave Twisters", "year": 1950}):
            with mock.patch.object(providers, "ask", lambda *a, **k: {"json": answer}):
                self.assertFalse(bb.recognise("p:m", SUBJ, 1)["recognised"], answer)
        with mock.patch.object(providers, "ask", lambda *a, **k: {"json": "no idea"}):
            got = bb.recognise("p:m", SUBJ, 1)
        self.assertFalse(got["recognised"])
        self.assertTrue(got["error"].startswith("malformed"))

    def test_the_split_counts_answers_and_films(self):
        key = {"index": titles.build_index([{"title": "Near", "year": 2000, "match": 9,
                                             "basis": "mode"}]), "chance": 0.5}
        keys = {"Avalon (2001)": key, "Heat (1995)": key}
        records = [{"target": "Avalon (2001)", "suggestions": [{"title": "Near", "year": 2000}],
                    "recognition": {"recognised": True}},
                   {"target": "Heat (1995)", "suggestions": [{"title": "Near", "year": 2000}],
                    "recognition": {"recognised": False}},
                   {"target": "Heat (1995)", "suggestions": [{"title": "Other", "year": 1}],
                    "recognition": {"recognised": False}}]
        got = bb.split(records, keys)
        self.assertEqual(got["recognised"]["obscure"], (0.4, 1))
        self.assertEqual(got["not recognised"]["obscure"], (None, 0))
        self.assertEqual(got["not recognised"]["all"][1], 1)
        self.assertEqual(got["not recognised"]["films"], 1)

    def test_a_blind_run_is_recorded_and_scored_like_the_bench(self):
        def reply(spec, prompt, system=None, schema=None):
            if "Which film is this?" in prompt:
                return {"json": {"title": "unknown", "year": 0}}
            return {"json": {"titles": [{"title": "Near", "year": 2000}]}, "cost": 0.01}
        key = {"index": titles.build_index([{"title": "Near", "year": 2000, "match": 9,
                                             "basis": "mode"}]), "chance": 0.5}
        with tempfile.TemporaryDirectory() as d, mock.patch.object(providers, "ask", reply), \
                redirect_stdout(io.StringIO()):
            log = run_log.RunLog("blind", directory=d, now=0)
            records = bb.collect("p:m", [SUBJ], log, levels=[1, 3], runs=2)
            saved = run_log.read(log.path)
        self.assertEqual(len(saved), 4)
        self.assertEqual([r["level"] for r in saved], [1, 1, 3, 3])
        lines, pool = bb.table({"p:m": records}, {"Wave Twisters (2001)": key}, rb.Reality(None))
        text = "\n".join(lines)
        self.assertIn("L1  +0.40  +0.40  1/1", text)
        self.assertIn("0/2", text)                  # none recognised
        self.assertEqual(pool, [])


class Knowledge(unittest.TestCase):
    def test_a_director_is_right_when_every_word_of_a_name_is_there(self):
        self.assertEqual(ke.verdict("Bong Joon-ho", ["Bong Joon Ho"]), "right")
        self.assertEqual(ke.verdict("Phil Lord and Chris Miller",
                                    ["Phil Lord", "Christopher Miller"]), "right")
        self.assertEqual(ke.verdict("Alejandro González Iñárritu",
                                    ["Alejandro Gonzalez Inarritu"]), "right")
        self.assertEqual(ke.verdict("Paul W. S. Anderson", ["Zach Cregger"]), "wrong")
        self.assertEqual(ke.verdict("Lord", ["Phil Lord"]), "wrong")
        self.assertEqual(ke.verdict("unknown", ["Phil Lord"]), "unknown")
        self.assertEqual(ke.verdict("", ["Phil Lord"]), "unknown")

    def test_quarters_and_the_edge(self):
        self.assertEqual(ke.quarter("2025-01-22"), "2025 Q1")
        self.assertEqual(ke.quarter("2026-11-03"), "2026 Q4")
        records = [{"date": "2025-01-01", "verdict": "right"},
                   {"date": "2025-02-01", "verdict": "right"},
                   {"date": "2025-04-01", "verdict": "right"},
                   {"date": "2025-05-01", "verdict": "unknown"},
                   {"date": "2025-07-01", "verdict": "wrong"},
                   {"date": "2025-08-01", "verdict": None}]
        table = ke.by_quarter(records)
        self.assertEqual(list(table), ["2025 Q1", "2025 Q2", "2025 Q3"])
        self.assertEqual(table["2025 Q3"], {"right": 0, "wrong": 1, "unknown": 0,
                                            "failed": 1, "of": 2})
        self.assertEqual(ke.edge(table), "2025 Q3")

    def test_a_failed_call_is_not_the_edge_and_a_retry_replaces_it(self):
        failed = {"model": "p:m", "tmdb_id": 1, "date": "2026-10-01", "verdict": None,
                  "error": "HTTP 429"}
        right = {"model": "p:m", "tmdb_id": 2, "date": "2026-07-01", "verdict": "right",
                 "error": None}
        table = ke.by_quarter([right, failed])
        self.assertIsNone(ke.edge(table))
        again = {**failed, "verdict": "unknown", "error": None}
        self.assertEqual(ke.latest([failed, right, again]), [again, right])
        self.assertEqual(ke.latest([again, failed]), [again])
        self.assertEqual(ke.edge(ke.by_quarter(ke.latest([right, failed, again]))), "2026 Q4")

    def test_every_month_is_asked_and_the_list_is_cached(self):
        asked = []

        def fetch(path, params=None):
            asked.append(path)
            if path == "discover/movie":
                return {"results": [{"id": len(asked), "title": "F",
                                     "release_date": params["primary_release_date.gte"]}] * 3}
            return {"crew": [{"name": "D", "job": "Director"}]}
        with tempfile.TemporaryDirectory() as d, \
                mock.patch.object(ke.blind_bench, "tmdb_get", fetch):
            first = ke.films(per_month=2, directory=d)
            calls = len(asked)
            second = ke.films(per_month=2, directory=d)
        self.assertEqual(len(list(ke.months())), 23)
        self.assertEqual(len(first), 46)
        self.assertEqual(first, second)
        self.assertEqual(len(asked), calls)
        self.assertEqual(ke.month_end(2028, 2), 29)
        self.assertEqual(ke.month_end(2026, 2), 28)

    def test_the_question_gives_only_the_title_and_year(self):
        text = ke.prompt_for({"title": "Sinners", "date": "2025-04-16"})
        self.assertIn("Sinners (2025)", text)
        self.assertIn("unknown", text)
        self.assertNotIn("Coogler", text)


class Ignored(unittest.TestCase):
    def test_git_ignores_the_cache(self):
        with open(os.path.join(os.path.dirname(HERE), ".gitignore"), encoding="utf-8") as f:
            self.assertIn("cache/", f.read().split())
        self.assertEqual(os.path.basename(bb.CACHE), "cache")


if __name__ == "__main__":
    unittest.main()
