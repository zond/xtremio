"""Offline tests for the recommendation bench. No call leaves the machine.

  python3 -m unittest discover -s tests -v        (from tool/recommendations)
"""
import io, json, os, re, sys, tempfile, threading, unittest, urllib.request
from contextlib import redirect_stdout
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))

import bench_env, fold_pool, providers, recommend_bench as rb, run_log, titles, verify_gold, vibe_sort

KEYS = os.path.join(os.path.dirname(HERE), "keys")


def setUpModule():
    def no_network(*_a, **_k):
        raise AssertionError("a test tried to reach the network")
    patcher = mock.patch.object(urllib.request, "urlopen", no_network)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    quiet = mock.patch("time.sleep", lambda _s: None)
    quiet.start()
    unittest.addModuleCleanup(quiet.stop)


def key(name):
    with open(os.path.join(KEYS, f"gold_{name}.json"), encoding="utf-8") as f:
        return json.load(f)


def entry(title, year, match, basis="mode", **more):
    return {"title": title, "year": year, "match": match, "basis": basis, **more}


def record(target, suggestions, model="p:m", **more):
    return {"model": model, "target": target, "suggestions": suggestions, "seconds": 1.0,
            "cost": None, "error": None, **more}


class Matching(unittest.TestCase):
    def found(self, name, title, year):
        hit = titles.lookup(titles.build_index(key(name)["entries"]), title, year)
        return (hit["title"], hit["year"]) if hit else None

    def test_two_works_with_one_name_are_told_apart_by_year(self):
        self.assertEqual(self.found("seventh_continent", "Elephant", 1989), ("Elephant", 1989))
        self.assertEqual(self.found("seventh_continent", "Elephant", 2003), ("Elephant", 2003))
        self.assertEqual(self.found("heat", "Miami Vice", 1984), ("Miami Vice", 1984))
        self.assertEqual(self.found("heat", "Miami Vice", 2006), ("Miami Vice", 2006))
        self.assertEqual(self.found("glass", "Watchmen", 2019), ("Watchmen", 2019))
        self.assertEqual(self.found("glass", "Watchmen", 2009), ("Watchmen", 2009))
        self.assertEqual(self.found("avalon", "Metropolis", 2001), ("Metropolis", 2001))

    def test_a_same_named_work_from_another_year_is_not_the_one_in_the_key(self):
        # Fritz Lang's film is not Rintaro's, and Gus Van Sant's is a
        # year off Alan Clarke's by fourteen.
        self.assertIsNone(self.found("avalon", "Metropolis", 1927))
        self.assertIsNone(self.found("seventh_continent", "Elephant", 1996))
        self.assertIsNone(self.found("wave_twisters", "Tremors", 1996))

    def test_a_year_one_out_still_matches_the_nearer_work(self):
        self.assertEqual(self.found("seventh_continent", "Elephant", 2004), ("Elephant", 2003))
        self.assertEqual(self.found("seventh_continent", "Elephant", 1990), ("Elephant", 1989))

    def test_no_year_matches_only_a_name_the_key_holds_once(self):
        self.assertIsNone(self.found("seventh_continent", "Elephant", None))
        self.assertEqual(self.found("seventh_continent", "Vortex", None), ("Vortex", 2021))

    def test_an_aka_with_its_own_year_answers_to_that_year(self):
        self.assertEqual(self.found("glass", "Legion", 2019), ("Legion", 2017))
        self.assertEqual(self.found("glass", "Legion", 2017), ("Legion", 2017))

    def test_other_spellings_reach_the_entry(self):
        self.assertEqual(self.found("heat", "Internal Affairs", 2002), ("Infernal Affairs", 2002))
        self.assertEqual(self.found("wave_twisters", "Pink Floyd: The Wall", 1982), ("The Wall", 1982))
        self.assertEqual(self.found("seventh_continent", "A Gentle Woman", 1969),
                         ("Une femme douce", 1969))
        self.assertEqual(self.found("avalon", "The Returned (Les Revenants)", 2012),
                         ("The Returned", 2012))
        # Too short for the shortened-title rule, so only the bracket rule finds it.
        self.assertEqual(self.found("seventh_continent", "Cure (Kyua)", 1997), ("Cure", 1997))
        self.assertEqual(self.found("seventh_continent", "Kyua (Cure)", 1997), ("Cure", 1997))
        self.assertEqual(self.found("glass", "Se7en", 1995), ("Se7en", 1995))
        self.assertEqual(self.found("glass", "Seven", 1995), ("Se7en", 1995))

    def test_a_title_made_of_digits_keeps_them(self):
        self.assertEqual(titles.key_of("2046", 2004), ("2046", "2004"))
        self.assertEqual(titles.key_of("Blade Runner 2049", 2017), ("bladerunner2049", "2017"))
        self.assertEqual(titles.norm("2046 (2004)"), ("2046", "2004"))
        self.assertEqual(self.found("avalon", "2046", 2004), ("2046", 2004))
        self.assertEqual(self.found("avalon", "Nineteen Eighty-Four", 1984),
                         ("Nineteen Eighty-Four", 1984))
        self.assertEqual(self.found("avalon", "1984", 1984), ("Nineteen Eighty-Four", 1984))

    def test_a_missing_year_is_not_part_of_the_title(self):
        self.assertEqual(titles.key_of("Heat", None), ("heat", None))
        self.assertEqual(titles.key_of("Heat (1995)"), ("heat", "1995"))

    def test_an_alias_never_displaces_a_real_entry(self):
        entries = [entry("Twin Peaks: Fire Walk with Me", 1990, 2), entry("Twin Peaks", 1990, 9)]
        self.assertEqual(titles.lookup(titles.build_index(entries), "Twin Peaks", 1990)["match"], 9)

    def test_every_entry_of_every_key_is_reachable_by_its_own_title(self):
        for name in sorted(os.listdir(KEYS)):
            with open(os.path.join(KEYS, name), encoding="utf-8") as f:
                entries = json.load(f)["entries"]
            index = titles.build_index(entries)
            for e in entries:
                self.assertIs(titles.lookup(index, e["title"], e["year"]), e,
                              f"{name}: {e['title']} ({e['year']})")


class Answers(unittest.TestCase):
    def test_a_bare_array_is_an_answer(self):
        self.assertEqual(providers.parse_json('[{"title": "Heat", "year": 1995}]'),
                         [{"title": "Heat", "year": 1995}])
        self.assertEqual(providers.parse_json('Here:\n```json\n[{"title": "Heat"}]\n```'),
                         [{"title": "Heat"}])
        self.assertEqual(rb.titles_of([{"title": "Heat", "year": 1995}]),
                         [{"title": "Heat", "year": 1995}])

    def test_an_object_wrapped_in_prose_still_parses(self):
        self.assertEqual(providers.parse_json('Sure. {"titles": [{"title": "Heat"}]} Enjoy.'),
                         {"titles": [{"title": "Heat"}]})

    def test_either_list_name_is_read_and_strings_are_titles(self):
        self.assertEqual(rb.titles_of({"films": [{"title": "Heat"}]}), [{"title": "Heat"}])
        self.assertEqual(rb.titles_of(["Heat (1995)"]), [{"title": "Heat (1995)", "year": 1995}])

    def test_an_answer_without_the_list_is_malformed_not_a_crash(self):
        for bad in ({"recommendations": "none"}, {}, "Heat", {"titles": []}, {"titles": [{}]}):
            with self.assertRaises(rb.Malformed):
                rb.titles_of(bad)

    def test_ask_reports_a_malformed_answer_as_a_record(self):
        with mock.patch.object(providers, "ask", lambda *a, **k: {"json": {"movies": []}}):
            got = rb.ask("p:m", "Heat (1995)")
        self.assertIsNone(got["suggestions"])
        self.assertTrue(got["error"].startswith("malformed answer"), got["error"])

        def unparseable(*_a, **_k):
            return {"json": providers.parse_json("I would rather not.")}
        with mock.patch.object(providers, "ask", unparseable):
            got = rb.ask("p:m", "Heat (1995)")
        self.assertTrue(got["error"].startswith("malformed answer"), got["error"])

    def test_ask_keeps_what_the_provider_reported(self):
        reply = {"json": [{"title": "Thief", "year": 1981}], "input_tokens": 12,
                 "output_tokens": 34, "cost": 0.005}
        with mock.patch.object(providers, "ask", lambda *a, **k: reply):
            got = rb.ask("p:m", "Heat (1995)")
        self.assertEqual(got["suggestions"], [{"title": "Thief", "year": 1981}])
        self.assertEqual((got["input_tokens"], got["output_tokens"], got["cost"]), (12, 34, 0.005))
        self.assertIsNone(got["error"])
        self.assertGreaterEqual(got["seconds"], 0)

    def test_usage_is_read_per_provider(self):
        self.assertEqual(providers.usage_of("openrouter", {"usage": {
            "prompt_tokens": 5, "completion_tokens": 7, "cost": 0.01}}),
            {"input_tokens": 5, "output_tokens": 7, "cost": 0.01})
        self.assertEqual(providers.usage_of("google", {"usageMetadata": {
            "promptTokenCount": 5, "candidatesTokenCount": 7, "thoughtsTokenCount": 3}}),
            {"input_tokens": 5, "output_tokens": 10, "cost": None})
        self.assertEqual(providers.usage_of("anthropic", {"usage": {
            "input_tokens": 5, "output_tokens": 7}}),
            {"input_tokens": 5, "output_tokens": 7, "cost": None})
        self.assertEqual(providers.usage_of("openai", {}),
                         {"input_tokens": None, "output_tokens": None, "cost": None})


class Scoring(unittest.TestCase):
    def setUp(self):
        a = [entry("Near", 2000, 9), entry("Far", 2001, 1, "subject"),
             entry("Made Up", 2019, 0, invented=True), entry("Unsure", 2010, 5, unverified=True)]
        b = [entry("Other", 1990, 6)]
        self.keys = {"A (2000)": {"index": titles.build_index(a), "chance": 0.375},
                     "B (1990)": {"index": titles.build_index(b), "chance": 0.6}}
        self.unchecked = rb.Reality(None)

    def test_a_target_with_no_rated_titles_is_named_not_averaged_away(self):
        records = [record("A (2000)", [{"title": "Near", "year": 2000}]),
                   record("B (1990)", [{"title": "Nobody Rated This", "year": 1999}])]
        result = rb.score("p:m", records, self.keys, self.unchecked)
        self.assertEqual(result["targets"]["B (1990)"]["state"], "no rated titles")
        self.assertEqual((result["scored"], result["of"]), (1, 2))
        self.assertEqual(result["missing"], [("B (1990)", "no rated titles")])
        line = rb.summary(result)
        self.assertIn("1 of 2 targets ONLY", line)
        self.assertIn("B (1990): no rated titles", line)
        text = "\n".join(rb.render(result))
        self.assertIn("B (1990)", text)
        self.assertIn("no rated titles", text)
        self.assertIn("scored      1 of 2 targets", text)

    def test_a_full_row_says_it_is_over_all_targets(self):
        records = [record("A (2000)", [{"title": "Near", "year": 2000}]),
                   record("B (1990)", [{"title": "Other", "year": 1990}])]
        result = rb.score("p:m", records, self.keys, self.unchecked)
        self.assertEqual(rb.summary(result), "+0.26 lift over all 2 targets")
        self.assertEqual(result["missing"], [])

    def test_a_failed_and_a_malformed_target_are_named_as_such(self):
        records = [record("A (2000)", None, error="malformed answer: no list of titles"),
                   record("B (1990)", None, error="HTTP 500")]
        result = rb.score("p:m", records, self.keys, self.unchecked)
        self.assertEqual(result["missing"], [("A (2000)", "malformed answer"),
                                             ("B (1990)", "no answer")])
        self.assertEqual(rb.summary(result), "no target scored")
        self.assertIn("answered nothing", "\n".join(rb.render(result)))

    def test_real_counts_every_suggestion_and_keeps_failed_lookups_apart(self):
        asked = []

        def check(title, year):
            asked.append(title)
            return {"Exists": True, "Fake": False}.get(title)        # None: lookup failed
        records = [record("A (2000)", [
            {"title": "Near", "year": 2000}, {"title": "Made Up", "year": 2019},
            {"title": "Unsure", "year": 2010}, {"title": "Exists", "year": 2005},
            {"title": "Fake", "year": 2006}, {"title": "Fake", "year": 2006},
            {"title": "Down", "year": 2007}])]
        result = rb.score("p:m", records, self.keys, rb.Reality(check, pause=0))
        # Near is known from the key; Made Up is known invented; Unsure
        # and Down could not be checked; Fake is asked once and counted twice.
        self.assertEqual(result["real"], {"yes": 2, "no": 3, "unchecked": 2})
        self.assertEqual(sorted(asked), ["Down", "Exists", "Fake", "Unsure"])
        text = "\n".join(rb.render(result))
        self.assertIn("real        0.40   3 of 5 checked titles do not exist; 2 of 7 not checked",
                      text)
        self.assertIn("Fake (2006)", text)

    def test_without_a_lookup_only_key_titles_count(self):
        records = [record("A (2000)", [{"title": "Near", "year": 2000},
                                       {"title": "Stranger", "year": 2001}])]
        result = rb.score("p:m", records, self.keys, self.unchecked)
        self.assertEqual(result["real"], {"yes": 1, "no": 0, "unchecked": 1})

    def test_a_failed_tmdb_lookup_is_not_an_answer(self):
        def down(*_a):
            raise OSError("no route")
        with mock.patch.object(rb, "tmdb_search", down):
            self.assertIsNone(rb.exists_on_tmdb("Heat", 1995))
        with mock.patch.object(rb, "tmdb_search", lambda *a: []):
            self.assertIs(rb.exists_on_tmdb("Heat", 1995), False)
        with mock.patch.object(rb, "tmdb_search",
                               lambda kind, *a: [{"release_date": "1995-12-15"}]):
            self.assertIs(rb.exists_on_tmdb("Heat", 1995), True)
        with mock.patch.object(rb, "tmdb_search",
                               lambda kind, *a: [{"release_date": "1972-01-01"}]):
            self.assertIs(rb.exists_on_tmdb("Heat", 1995), False)

    def test_unrated_suggestions_go_to_the_pool_with_their_model(self):
        records = [record("A (2000)", [{"title": "Stranger", "year": 2001, "kind": "series",
                                        "why": "because"}], model="p:one")]
        pool = rb.score("p:one", records, self.keys, self.unchecked)["pool"]
        self.assertEqual(pool, [{"target": "A (2000)", "title": "Stranger", "year": 2001,
                                 "kind": "series", "why": "because", "models": ["p:one"]}])

    def test_a_same_named_work_of_another_year_is_pooled_not_scored(self):
        records = [record("A (2000)", [{"title": "Near", "year": 1950}])]
        result = rb.score("p:m", records, self.keys, self.unchecked)
        self.assertEqual(result["targets"]["A (2000)"]["state"], "no rated titles")
        self.assertEqual(len(result["pool"]), 1)

    def test_the_loaded_keys_score_against_their_own_chance(self):
        keys = rb.load_keys()
        self.assertEqual(len(keys), 7)
        for name, data in keys.items():
            self.assertTrue(0.2 < data["chance"] < 0.6, name)


class Pool(unittest.TestCase):
    def test_a_run_adds_to_the_pool_and_keeps_who_said_what(self):
        old = [{"target": "T", "title": "The Lure", "year": 2015, "why": "first", "model": "p:old"}]
        new = [{"target": "T", "title": "Lure", "year": 2015, "why": "second", "kind": "film",
                "models": ["p:new"]},
               {"target": "T", "title": "The Lure", "year": 1933, "models": ["p:new"]},
               {"target": "U", "title": "The Lure", "year": 2015, "models": ["p:new"]}]
        merged = rb.merge_pool(old, new, "2026-12-15")
        self.assertEqual(len(merged), 3)
        first = merged[0]
        self.assertEqual(first["models"], ["p:old", "p:new"])
        self.assertEqual((first["why"], first["kind"]), ("first", "film"))
        self.assertNotIn("model", first)

    def test_two_runs_merging_at_once_lose_nothing(self):
        """The second writer must wait for the first, never read the pool
        while the first is between its read and its write."""
        entered, first_in, real_merge = threading.Event(), threading.Event(), rb.merge_pool
        errors = []

        def merge(existing, new, today=None):
            if new[0]["title"] == "One":
                first_in.set()
                # With the lock the other run cannot get here, so this
                # wait runs out. Without it, it gets here at once and both
                # merge into the pool as it was before either.
                entered.wait(1.0)
            else:
                entered.set()
            return real_merge(existing, new, today)

        def run(title, path):
            try:
                rb.write_pool([{"target": "T", "title": title, "year": 2000, "models": ["p:m"]}],
                              path)
            except Exception as e:                    # pragma: no cover
                errors.append(e)
        with tempfile.TemporaryDirectory() as d, mock.patch.object(rb, "merge_pool", merge):
            path = os.path.join(d, "pool.json")
            one = threading.Thread(target=run, args=("One", path))
            one.start()
            first_in.wait(5)
            two = threading.Thread(target=run, args=("Two", path))
            two.start()
            one.join(10)
            two.join(10)
            with open(path, encoding="utf-8") as f:
                pool = json.load(f)
        self.assertEqual(errors, [])
        self.assertEqual(sorted(p["title"] for p in pool), ["One", "Two"])

    def test_the_pool_file_survives_a_second_run(self):
        with tempfile.TemporaryDirectory() as d:
            path = os.path.join(d, "pool.json")
            rb.write_pool([{"target": "T", "title": "One", "year": 2000, "models": ["p:a"]}], path)
            size = rb.write_pool([{"target": "T", "title": "Two", "year": 2001, "models": ["p:b"]},
                                  {"target": "T", "title": "One", "year": 2000, "models": ["p:b"]}],
                                 path)
            with open(path, encoding="utf-8") as f:
                pool = json.load(f)
        self.assertEqual(size, 2)
        self.assertEqual([(p["title"], p["models"]) for p in pool],
                         [("One", ["p:a", "p:b"]), ("Two", ["p:b"])])


class Runs(unittest.TestCase):
    def test_every_call_is_recorded_and_no_key_is(self):
        secret = "sk-or-v1-TESTSENTINEL0123456789"
        replies = iter([
            {"json": {"titles": [{"title": "Thief", "year": 1981, "kind": "film", "why": "x"}]},
             "input_tokens": 100, "output_tokens": 50, "cost": 0.002},
            RuntimeError(f"401 for Bearer {secret}"),
        ])

        def reply(*_a, **_k):
            got = next(replies)
            if isinstance(got, Exception):
                raise got
            return got
        with tempfile.TemporaryDirectory() as d, \
                mock.patch.dict(os.environ, {"OR_KEY": secret}), \
                mock.patch.object(providers, "ask", reply), redirect_stdout(io.StringIO()) as out:
            log = run_log.RunLog("recommend", directory=d, now=0)
            records = rb.collect("openrouter:x/y", {"Heat (1995)": {}, "Glass (2019)": {}}, log, 1)
            with open(log.path, encoding="utf-8") as f:
                text = f.read()
            saved = run_log.read(log.path)
        self.assertRegex(os.path.basename(log.path),
                         r"^recommend-19700101-000000-\d+-[0-9a-f]{6}\.jsonl$")
        self.assertNotIn(secret, text)
        self.assertNotIn(secret, out.getvalue())
        self.assertIn("[OR_KEY]", text)
        self.assertEqual(len(saved), 2)
        self.assertEqual(saved, json.loads(json.dumps(records)))
        first, second = saved
        self.assertEqual((first["target"], first["model"]), ("Heat (1995)", "openrouter:x/y"))
        self.assertEqual(first["suggestions"][0]["title"], "Thief")
        self.assertEqual((first["input_tokens"], first["output_tokens"], first["cost"]),
                         (100, 50, 0.002))
        self.assertIsInstance(first["seconds"], float)
        self.assertEqual(second["target"], "Glass (2019)")
        self.assertIsNone(second["suggestions"])
        self.assertTrue(second["error"])

    def test_two_runs_started_in_one_second_write_two_files(self):
        with tempfile.TemporaryDirectory() as d:
            first = run_log.RunLog("blind", directory=d, now=0)
            second = run_log.RunLog("blind", directory=d, now=0)
            first.write({"n": 1})
            second.write({"n": 2})
            self.assertNotEqual(first.path, second.path)
            self.assertEqual(run_log.read(first.path), [{"n": 1}])
            self.assertEqual(run_log.read(second.path), [{"n": 2}])

    def test_the_summary_says_what_an_answer_took_and_cost(self):
        records = [{"seconds": 2.0, "cost": 0.01, "error": None},
                   {"seconds": 4.0, "cost": 0.03, "error": None},
                   {"seconds": 9.0, "cost": None, "error": None},
                   {"seconds": 60.0, "cost": None, "error": "timed out"}]
        self.assertEqual(run_log.spend_line(records),
                         "speed       median 4.0s, slowest 9.0s; cost $0.0200 an answer, "
                         "$0.0400 in all (2 of 4 calls priced)")
        self.assertIn("cost not reported", run_log.spend_line(records[2:3]))
        self.assertIn("nothing answered", run_log.spend_line(records[3:]))

    def test_saved_answers_can_be_scored_again(self):
        keys = {"A (2000)": {"index": titles.build_index([entry("Near", 2000, 9)]), "chance": 0.5}}
        with tempfile.TemporaryDirectory() as d:
            log = run_log.RunLog("recommend", directory=d, now=0)
            log.write(record("A (2000)", [{"title": "Near", "year": 2000}]))
            again = run_log.read(log.path)
        result = rb.score("p:m", again, keys, rb.Reality(None))
        self.assertAlmostEqual(result["lift"], 0.4)

    def test_git_ignores_the_runs_directory(self):
        with open(os.path.join(os.path.dirname(HERE), ".gitignore"), encoding="utf-8") as f:
            self.assertIn("runs/", f.read().split())
        self.assertEqual(os.path.basename(run_log.RUNS), "runs")


class Itself(unittest.TestCase):
    def setUp(self):
        self.keys = {"Heat (1995)": {"index": titles.build_index([entry("Thief", 1981, 8)]),
                                     "chance": 0.5}}

    def test_the_bench_drops_the_film_itself_and_counts_it(self):
        reply = {"json": {"titles": [{"title": "Heat", "year": 1995},
                                     {"title": "Heat", "year": 1972},
                                     {"title": "Thief", "year": 1981}]}}
        with mock.patch.object(providers, "ask", lambda *a, **k: reply):
            got = rb.ask("p:m", "Heat (1995)")
        self.assertEqual(got["itself"], [{"title": "Heat", "year": 1995}])
        self.assertEqual(got["suggestions"], [{"title": "Heat", "year": 1972},
                                              {"title": "Thief", "year": 1981}])
        result = rb.score("p:m", [got], self.keys, rb.Reality(None))
        self.assertEqual(result["itself"], 1)
        self.assertEqual([p["year"] for p in result["pool"]], [1972])
        self.assertIn("itself      1 suggestions were the film itself", "\n".join(rb.render(result)))

    def test_an_answer_of_only_the_film_itself_is_an_error(self):
        reply = {"json": {"titles": [{"title": "Heat (1995)"}]}}
        with mock.patch.object(providers, "ask", lambda *a, **k: reply):
            got = rb.ask("p:m", "Heat (1995)")
        self.assertEqual((got["suggestions"], got["error"]), ([], "only the film itself"))

    def test_a_saved_answer_from_before_is_cleaned_when_scored(self):
        old = record("Heat (1995)", [{"title": "Heat", "year": 1995},
                                     {"title": "Thief", "year": 1981}])
        result = rb.score("p:m", [old], self.keys, rb.Reality(None))
        self.assertEqual(result["itself"], 1)
        self.assertEqual(result["pool"], [])
        self.assertEqual(result["in_key"], 1.0)


class VerifyGold(unittest.TestCase):
    def test_no_argument_prints_usage(self):
        err = io.StringIO()
        with mock.patch.object(sys, "stderr", err), self.assertRaises(SystemExit) as stop:
            verify_gold.run([])
        self.assertEqual(stop.exception.code, 2)
        self.assertIn("usage: python3 verify_gold.py keys/gold_", err.getvalue())


class Sort(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.asked = vibe_sort.questions()

    def test_the_salted_lists_are_longer_than_four_a_side(self):
        self.assertEqual(len(self.asked), 7)
        self.assertEqual(vibe_sort.PER_TIER, int(os.environ.get("PER_TIER", "8")))
        full = 0
        for q in self.asked:
            right, decoys = q["tiers"]
            self.assertLessEqual(max(len(right), len(decoys)), vibe_sort.PER_TIER)
            self.assertTrue(all(e["match"] >= 8 and e.get("kind") != "series" for e in right))
            self.assertTrue(all(e["match"] <= 3 and e["basis"] in vibe_sort.RELATED
                                for e in decoys))
            full += len(right) > 4 and len(decoys) > 4
        if "PER_TIER" not in os.environ:
            self.assertGreaterEqual(full, 4)

    def test_the_spread_list_covers_the_scale(self):
        for q in self.asked:
            values = {e["match"] for e in q["spread"]}
            self.assertEqual(len(q["spread"]), 20, q["target"])
            self.assertGreaterEqual(len(values), 9, q["target"])
            self.assertLessEqual(min(values), 1)
            self.assertGreaterEqual(max(values), 9)
            self.assertEqual(len({id(e) for e in q["spread"]}), 20)
            self.assertFalse(any(e.get("kind") == "series" or e.get("invented")
                                 for e in q["spread"]))

    def test_order_is_a_rank_correlation(self):
        films = self.asked[0]["spread"]
        best = [vibe_sort.label(e) for e in sorted(films, key=lambda e: -e["match"])]
        self.assertGreater(vibe_sort.order_score(films, best), 0.98)
        self.assertLess(vibe_sort.order_score(films, best[::-1]), -0.98)
        half = vibe_sort.order_score(films, best[::2])
        self.assertGreater(half, 0.4)
        self.assertLess(half, 0.51)
        self.assertEqual(vibe_sort.order_score(films, ["Nothing (1900)"]), 0.0)

    def test_order_sees_a_mistake_in_the_middle_that_pairs_cannot(self):
        films = [entry(f"Film {m}", 1990 + m, m) for m in range(10, -1, -1)]
        tiers = [films[:3], films[-3:]]
        middle_reversed = films[:3] + films[3:-3][::-1] + films[-3:]
        answer = [vibe_sort.label(e) for e in middle_reversed]
        self.assertEqual(vibe_sort.pairs_score(tiers, answer), 1.0)
        self.assertLess(vibe_sort.order_score(films, answer), 0.9)

    def test_pairs_is_pairwise_accuracy(self):
        tiers = self.asked[0]["tiers"]
        flat = [vibe_sort.label(e) for t in tiers for e in t]
        self.assertEqual(vibe_sort.pairs_score(tiers, flat), 1.0)
        self.assertEqual(vibe_sort.pairs_score(tiers, flat[::-1]), 0.0)

    def test_ranks_share_ties(self):
        self.assertEqual(vibe_sort._ranks([5, 1, 5, 9]), [2.5, 1.0, 2.5, 4.0])

    def test_baselines_are_measured_on_the_same_lists(self):
        b = vibe_sort.baselines(self.asked, draws=300)
        self.assertAlmostEqual(b["pairs_chance"], 0.5, delta=0.03)
        self.assertAlmostEqual(b["order_chance"], 0.0, delta=0.05)
        self.assertLess(b["pairs_related"], b["pairs_chance"] - 0.1)

    def test_a_bare_array_is_an_order(self):
        self.assertEqual(vibe_sort.order_of(["Heat (1995)"]), ["Heat (1995)"])
        self.assertEqual(vibe_sort.order_of({"order": ["Heat (1995)"]}), ["Heat (1995)"])
        with self.assertRaises(ValueError):
            vibe_sort.order_of({"ranking": []})

    def test_ask_records_a_malformed_order(self):
        films = self.asked[0]["spread"]
        with mock.patch.object(providers, "ask", lambda *a, **k: {"json": {"nope": 1}}):
            got = vibe_sort.ask("p:m", "T", films, "order")
        self.assertIsNone(got["order"])
        self.assertTrue(got["error"].startswith("malformed answer"))
        reply = {"json": ["A (2000)"], "input_tokens": 1, "output_tokens": 2, "cost": 0.1}
        with mock.patch.object(providers, "ask", lambda *a, **k: reply):
            got = vibe_sort.ask("p:m", "T", films, "order")
        self.assertEqual((got["order"], got["cost"], got["list"]), (["A (2000)"], 0.1, "order"))


class Fold(unittest.TestCase):
    def test_a_same_named_work_is_added_and_another_spelling_is_not(self):
        data = {"entries": [entry("Elephant", 2003, 9),
                            entry("The Golem: How He Came into the World", 1920, 5)]}
        added, skipped = fold_pool.fold(data, [entry("Elephant", 1989, 7),
                                               entry("The Golem", 1920, 5),
                                               entry("Elephant", 1989, 7)])
        self.assertEqual((added, skipped), (1, 2))
        self.assertEqual([(e["title"], e["year"], e.get("pooled")) for e in data["entries"]][-1],
                         ("Elephant", 1989, True))

    def test_a_rating_off_the_scale_stops_the_fold(self):
        self.assertIsNone(fold_pool.check({"T": [entry("X", 2000, 10)]}))
        self.assertIn("whole-number", fold_pool.check({"T": [entry("X", 2000, 11)]}))
        self.assertIn("whole-number", fold_pool.check({"T": [{**entry("X", 2000, 3), "tone": 2}]}))


if __name__ == "__main__":
    unittest.main()
