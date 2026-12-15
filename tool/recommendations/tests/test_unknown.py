"""Offline tests for the told-with-facts level (T2) of the blind bench and
for the unknown-film screen. No call leaves the machine.

  python3 -m unittest discover -s tests -v        (from tool/recommendations)
"""
import io, os, statistics, sys, tempfile, unittest, urllib.request
from contextlib import redirect_stdout
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, HERE)

import blind_bench as bb, providers, recommend_bench as rb, run_log, titles, unknown_screen as us
from test_blind import detail, fake_rewriter


def setUpModule():
    def no_network(*_a, **_k):
        raise AssertionError("a test tried to reach the network")
    patcher = mock.patch.object(urllib.request, "urlopen", no_network)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    quiet = mock.patch("time.sleep", lambda _s: None)
    quiet.start()
    unittest.addModuleCleanup(quiet.stop)


def subject_with_told():
    stub = {"search/movie": {"results": [{"id": 7, "release_date": "2001-03-01"}]},
            "movie/7": detail()}
    with tempfile.TemporaryDirectory() as d, \
            mock.patch.object(bb, "tmdb_get", lambda path, params=None: stub[path]):
        return bb.subject("Wave Twisters (2001)", d)


class Told(unittest.TestCase):
    def test_t2_is_the_apps_question_then_the_facts_with_the_title(self):
        subj = subject_with_told()
        text = bb.question(subj, "T2")
        app = rb.prompt_for("Wave Twisters (2001)")
        self.assertTrue(text.startswith(app + "\n\nWhat is known about it:\nOverview: "), text)
        facts = text[len(app):]
        # The title is not scrubbed here, and the credits are there.
        self.assertIn("Wave Twisters follows heroes armed with the Wave Twister.", facts)
        self.assertIn("Director: Syd Garon, Eric Henry", facts)
        self.assertNotIn("you may not know", text)
        # The blind levels still never name the film.
        for level, described in subj["levels"].items():
            self.assertNotIn("Twister", described, level)
        self.assertEqual(bb.parse_levels("T2,n1"), ["T2", "N1"])

    def test_t2_asks_once_and_has_no_recognition_call(self):
        subj = subject_with_told()
        prompts = []

        def reply(spec, prompt, system=None, schema=None):
            prompts.append(prompt)
            return {"json": {"titles": [{"title": "Fantastic Planet", "year": 1973}]}}
        with mock.patch.object(providers, "ask", reply):
            record = bb.ask("p:m", subj, "T2", 0)
        self.assertEqual(len(prompts), 1)
        self.assertIn("What is known about it:", prompts[0])
        self.assertIsNone(record["recognition"])
        self.assertEqual(record["level"], "T2")

    def test_the_table_gives_the_run_to_run_spread(self):
        key = {"index": titles.build_index([{"title": "Near", "year": 2000, "match": 9, "basis": "mode"},
                                            {"title": "Mid", "year": 2000, "match": 5, "basis": "mode"}]),
               "chance": 0.5}
        keys = {"Wave Twisters (2001)": key, "Heat (1995)": key}
        records = [{"target": t, "level": "T2", "run": run, "model": "p:m", "error": None,
                    "suggestions": [{"title": name, "year": 2000}], "recognition": None}
                   for run, name in ((0, "Near"), (1, "Mid"), (2, "Near"))
                   for t in keys]
        got = bb.spread(records, keys, rb.Reality(None))
        self.assertEqual([round(v, 2) for v in got["obscure"]], [0.4, 0.0, 0.4])
        self.assertEqual([round(v, 2) for v in got["all"]], [0.4, 0.0, 0.4])
        sd = statistics.stdev([0.4, 0.0, 0.4])
        self.assertEqual(bb.range_text(got["obscure"]), f"0.00-0.40, sd {sd:.3f}")
        self.assertEqual(bb.range_text([0.3]), "")
        lines, _ = bb.table({"p:m": records}, keys, rb.Reality(None))
        # Told the title, there is no recognition column and no split by it.
        self.assertIn("p:m" + " " * 37 + " T2  +0.27  +0.27  2/2      --        ", "\n".join(lines))
        self.assertNotIn("not recognised", "\n".join(lines))
        self.assertNotIn("all answers", "\n".join(lines))
        self.assertIn(f"per run         obscure 0.00-0.40, sd {sd:.3f}  all 0.00-0.40, sd {sd:.3f}",
                      "\n".join(lines))


# --- the unknown-film screen ------------------------------------------------------

def film_detail(movie_id, title, directors=("Ada Reel",)):
    d = detail()
    d.update(id=movie_id, title=title, original_title=title, release_date="2026-05-02",
             overview=f"{title} follows Julio Azul through a town.")
    d["credits"]["crew"] = [{"name": n, "job": "Director", "department": "Directing", "id": i}
                            for i, n in enumerate(directors)]
    d["genres"] = [{"name": "Drama"}]
    return d


class Candidates(unittest.TestCase):
    def test_top_and_band_per_quarter_with_an_overview_each_once(self):
        asked = []

        def fetch(path, params=None):
            asked.append(dict(params))
            gte = params["primary_release_date.gte"]
            base = int(gte[5:7]) * 1000
            if params["sort_by"] == "vote_count.desc":
                self.assertNotIn("vote_count.lte", params)
                results = [{"id": base + i, "title": f"Top {i}", "release_date": gte,
                            "vote_count": 1000 - i, "overview": "" if i == 1 else "x"}
                           for i in range(20)]
                results = results if params["page"] == 1 else [
                    {**r, "id": r["id"] + 100} for r in results]
            else:
                self.assertEqual(params["vote_count.lte"], us.BAND_MAX)
                # The first band film is also a top film; it is taken once.
                results = [{"id": base + (0 if i == 0 else 500 + i), "title": f"Band {i}",
                            "release_date": gte, "vote_count": 50, "overview": "y"}
                           for i in range(20)]
                results = results if params["page"] == 1 else [
                    {**r, "id": r["id"] + 100} for r in results]
            self.assertEqual(params["vote_count.gte"], us.MIN_VOTES)
            return {"results": results}
        with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", fetch):
            films = us.candidates(d)
            calls = len(asked)
            again = us.candidates(d)
        self.assertEqual(again, films)
        self.assertEqual(len(asked), calls)                       # cached
        self.assertEqual(len(films), 4 * (us.TOP + us.BAND))
        self.assertEqual(len({f["id"] for f in films}), len(films))
        top = [f for f in films if f["pool"] == "top"]
        self.assertNotIn("Top 1", [f["title"] for f in top])      # no overview
        self.assertEqual({q[0][5:7] for q in us.QUARTERS}, {"01", "04", "07", "10"})
        self.assertEqual(us.QUARTERS[-1][1], "2026-11-30")
        self.assertTrue(all(f["date"] >= "2026-01-01" for f in films))


class Premise(unittest.TestCase):
    def test_an_admission_is_told_from_a_premise(self):
        for nothing in ("unknown", "", None, "Unknown.", "Plot details have not been announced.",
                        "The plot has not yet been revealed", "No plot details are available.",
                        "Details about the story remain under wraps.",
                        "I don't know this film."):
            self.assertTrue(us.admits_nothing(nothing), nothing)
        for premise in ("A woman confronts an unknown force in the Arctic.",
                        "A detective hunts a killer in a city.",
                        "Two brothers rob banks to pay off the ranch."):
            self.assertFalse(us.admits_nothing(premise), premise)


def probes(director="Ada Reel", premise="A woman crosses a town.", l2=False, n1=False,
           error=None):
    return {"by_title": {"director": director, "premise": premise,
                         "verdict": "right" if director == "Ada Reel" else
                         "unknown" if director == "unknown" else "wrong",
                         "admits_nothing": us.admits_nothing(premise), "error": error},
            "L2": {"recognised": l2, "error": None},
            "N1": {"recognised": n1, "error": None}}


class Classes(unittest.TestCase):
    def test_each_class(self):
        self.assertEqual(us.classify(probes()), "KNOWN")
        self.assertEqual(us.classify(probes(premise="Plot details have not been announced")),
                         "ANNOUNCED")
        self.assertEqual(us.classify(probes(director="unknown", l2=True)), "DESCRIBED")
        self.assertEqual(us.classify(probes(director="Bob Wrong", n1=True)), "DESCRIBED")
        self.assertEqual(us.classify(probes(director="unknown")), "UNKNOWN")
        self.assertEqual(us.classify(probes(director="Bob Wrong")), "UNKNOWN")
        self.assertEqual(us.classify(probes(error="HTTP 429")), "FAILED")
        broken = probes(director="unknown")
        broken["N1"]["error"] = "malformed answer: ValueError"
        self.assertEqual(us.classify(broken), "FAILED")


class Screening(unittest.TestCase):
    def subject(self, d, calls):
        stub = {"movie/1": film_detail(1, "Quiet Harbour")}
        with mock.patch.object(bb, "tmdb_get", lambda path, params=None: stub[path]):
            return us.subject({"id": 1, "title": "Quiet Harbour", "date": "2026-05-02",
                               "votes": 77, "pool": "band"}, d, fake_rewriter(calls))

    def test_three_separate_probes_each_with_only_what_it_should_carry(self):
        prompts = []

        def reply(spec, prompt, system=None, schema=None):
            prompts.append(prompt)
            if "Who directed" in prompt:
                return {"json": {"director": "unknown", "premise": "unknown"}, "cost": 0.0001}
            if "Director: Ada Reel" in prompt:
                return {"json": {"title": "Quiet Harbour", "year": 2026}, "cost": 0.0002}
            return {"json": {"title": "unknown", "year": 0}, "cost": 0.0002}
        calls = []
        with tempfile.TemporaryDirectory() as d:
            subj = self.subject(d, calls)
            with mock.patch.object(providers, "ask", reply):
                record = us.ask("p:m", subj)
        self.assertEqual(len(prompts), 3)
        title, l2, n1 = prompts
        self.assertIn("Quiet Harbour (2026)", title)
        self.assertNotIn("Overview", title)
        self.assertNotIn("Quiet Harbour", l2)
        self.assertIn("Director: Ada Reel", l2)
        self.assertIn("Which film is this?", l2)
        self.assertNotIn("Quiet Harbour", n1)
        self.assertNotIn("Ada Reel", n1)
        self.assertNotIn("Julio Azul", n1)              # the rewriter took the name out
        self.assertIn("Julio Azul", l2)
        self.assertTrue(record["L2"]["recognised"])
        self.assertFalse(record["N1"]["recognised"])
        self.assertEqual(record["class"], "DESCRIBED")
        self.assertEqual((record["votes"], record["pool"], record["genres"]), (77, "band", ["Drama"]))
        self.assertEqual(len(calls), 1)

    def test_again_asks_only_the_failed_probes(self):
        asked = []

        def reply(spec, prompt, system=None, schema=None):
            asked.append("title" if "Who directed" in prompt else "describe")
            if "Who directed" in prompt:
                return {"json": {"director": "Ada Reel", "premise": "A woman crosses a town."}}
            return {"json": {"title": "unknown", "year": 0}}
        calls = []
        with tempfile.TemporaryDirectory() as d:
            subj = self.subject(d, calls)
            base = {"script": us.SCRIPT, "model": "p:m", "tmdb_id": 1, **probes(director="unknown")}
            failed = {**base, "by_title": {"error": "HTTP 429"}}
            log = run_log.RunLog("unknown", directory=d, now=0)
            with mock.patch.object(providers, "ask", reply):
                got = us.again([base, failed], {1: subj}, log)
            saved = run_log.read(log.path)
        self.assertEqual(asked, ["title"])
        self.assertEqual(got[0], base)
        self.assertEqual(got[1]["class"], "KNOWN")
        self.assertEqual(len(saved), 2)

    def test_the_tables_name_films_unknown_to_both_and_to_the_weaker_only(self):
        luna, lite = us.DEFAULT_MODELS
        def rec(model, movie_id, votes, **kw):
            return {"script": us.SCRIPT, "model": model, "tmdb_id": movie_id, "title": f"F{movie_id}",
                    "year": 2026, "date": "2026-05-02", "votes": votes, "pool": "top",
                    "directors": ["Ada Reel"], "genres": ["Drama"], **probes(**kw)}
        records = [rec(luna, 1, 50, director="unknown"), rec(lite, 1, 50, director="unknown"),
                   rec(luna, 2, 90, director="unknown"), rec(lite, 2, 90, director="unknown"),
                   rec(luna, 3, 70), rec(lite, 3, 70, director="unknown"),
                   rec(luna, 4, 60, director="unknown"), rec(lite, 4, 60),
                   rec(luna, 5, 99, director="unknown"), rec(lite, 5, 99, error="HTTP 429"),
                   rec(luna, 6, 80, director="unknown", l2=True), rec(lite, 6, 80, director="x"),
                   # Not judged: a probe failed for the stronger model, or it has no record.
                   rec(luna, 7, 95, error="HTTP 429"), rec(lite, 7, 95, director="unknown"),
                   rec(lite, 8, 85, director="unknown")]
        every, only = us.unknown_tables(records)
        self.assertEqual([r["tmdb_id"] for r in every], [2, 1])           # most voted first
        self.assertEqual([r["tmdb_id"] for r in only], [6, 3])
        rows = us.tsv_rows(every, only)
        self.assertEqual([r["unknown_to"] for r in rows],
                         ["both", "both", "gemini-3.1-flash-lite only", "gemini-3.1-flash-lite only"])
        self.assertEqual(rows[2]["classes"], "gemini-3.1-flash-lite UNKNOWN, gpt-6-luna DESCRIBED")
        self.assertEqual(rows[2]["said"], "gemini-3.1-flash-lite: director x")
        self.assertEqual(rows[0]["said"], "")
        self.assertEqual([r["near_guess"] for r in rows], ["", "", "", ""])
        named = {**probes(director="Bob Wrong")}
        named["L2"].update(title="Working Title", year=2026)
        named["N1"].update(title="unknown", year=0)
        self.assertEqual(us.said(named), "director Bob Wrong; L2 Working Title (2026)")
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "out", "unknown_films.tsv")
            with redirect_stdout(io.StringIO()):
                lines = us.report(records, path)
            with open(path, encoding="utf-8") as f:
                text = f.read().splitlines()
        self.assertEqual(text[0].split("\t"), list(us.COLUMNS))
        self.assertEqual(len(text), 5)
        text = "\n".join(lines)
        self.assertIn("  2026-05  " + "  ".join(f"{n:9}" for n in (1, 0, 1, 4, 1)), text)
        self.assertIn("  2026-05  " + "  ".join(f"{n:9}" for n in (1, 0, 0, 6, 1)), text)

    def test_a_guess_sharing_a_word_with_the_title_is_flagged(self):
        def guessed(title, l2, n1="unknown"):
            r = {"title": title, **probes(director="unknown")}
            r["L2"]["title"], r["N1"]["title"] = l2, n1
            return r
        self.assertTrue(us.near(guessed("Minions & Monsters", "Minions 3")))
        self.assertTrue(us.near(guessed("40 Dates and 40 Nights", "unknown", "40 Dates in 40 Nights")))
        self.assertTrue(us.near(guessed("Wicker", "The Wicker Husband")))
        self.assertFalse(us.near(guessed("Shelter", "Mutiny", "unknown")))
        # Common words and short ones do not count.
        self.assertFalse(us.near(guessed("The Movie of Us", "The Movie Story")))
        self.assertFalse(us.near(guessed("Unknown Waters", "unknown", "unknown")))
        # Naming the film itself is recognising it, not a near guess.
        right = guessed("Minions & Monsters", "Minions & Monsters")
        right["L2"]["recognised"] = True
        self.assertFalse(us.near(right))

    def test_a_retry_replaces_a_failed_record(self):
        luna = us.DEFAULT_MODELS[0]
        bad = {"model": luna, "tmdb_id": 1, **probes(error="HTTP 429")}
        good = {"model": luna, "tmdb_id": 1, **probes()}
        self.assertEqual(us.latest([bad, good]), [good])
        self.assertEqual(us.latest([good, bad]), [good])


if __name__ == "__main__":
    unittest.main()
