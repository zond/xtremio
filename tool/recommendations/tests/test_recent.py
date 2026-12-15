"""Offline tests for the bench run against another keys directory, and for
the told levels T0, T2L and T3. No call leaves the machine.

  python3 -m unittest discover -s tests -v        (from tool/recommendations)
"""
import io, json, os, sys, tempfile, unittest, urllib.request
from contextlib import redirect_stdout
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, HERE)

import blind_bench as bb, providers, recommend_bench as rb, run_log, titles
from test_blind import detail, stub_world


def setUpModule():
    def no_network(*_a, **_k):
        raise AssertionError("a test tried to reach the network")
    patcher = mock.patch.object(urllib.request, "urlopen", no_network)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    quiet = mock.patch("time.sleep", lambda _s: None)
    quiet.start()
    unittest.addModuleCleanup(quiet.stop)


CARD = "To watch: Loud and quick.\n\nAt its centre: a crew."

# A key in the shape of keys_recent/, with every extra field those carry.
RECENT_KEY = {
    "target": "Wave Twisters (2001)", "title": "Wave Twisters", "year": 2001, "tmdb": 7,
    "card": CARD, "research": ["a page"], "method": "reading",
    "entries": [
        {"title": "Near", "year": 2000, "match": 9, "what": "w", "why": "y", "basis": "mode",
         "source": "judgement", "added": "2026-12", "cited": ["a review"], "from": "filmography"},
        {"title": "Far", "year": 1990, "match": 2, "what": "w", "why": "y", "basis": "subject",
         "source": "judgement", "added": "2026-12", "was": 6, "basis_note": "a note",
         "read": "yes", "aka": ["Far Away", "Far (1991)"], "kind": "series"},
        {"title": "Mid", "year": 1995, "match": 4, "what": "w", "why": "y", "basis": "mode",
         "source": "judgement", "added": "2026-12", "from": ["a", "b"]}]}


def write_key(directory, key=RECENT_KEY, name="gold_wave.json"):
    with open(os.path.join(directory, name), "w", encoding="utf-8") as f:
        json.dump(key, f)


class KeysDirectory(unittest.TestCase):
    def test_the_chosen_directory_is_loaded_with_its_id_and_card(self):
        with tempfile.TemporaryDirectory() as d:
            write_key(d)
            with mock.patch.object(rb, "KEYS_DIR", d):
                keys = rb.load_keys()
        key = keys["Wave Twisters (2001)"]
        self.assertEqual(key["tmdb"], 7)
        self.assertEqual(key["card"], CARD)
        # The chance line is this key's own: each entry once, aliases or not.
        self.assertAlmostEqual(key["chance"], (9 + 2 + 4) / 30)
        # The extra fields do not get in the way of matching.
        self.assertEqual(titles.lookup(key["index"], "Far Away", 1990)["match"], 2)
        self.assertEqual(titles.lookup(key["index"], "Near", 2000)["from"], "filmography")

    def test_the_recent_keys_load(self):
        keys = rb.load_keys(os.path.join(rb.HERE, "keys_recent"))
        self.assertEqual(len(keys), 6)
        for target, key in keys.items():
            self.assertIsInstance(key["tmdb"], int, target)
            self.assertIn("To watch:", key["card"], target)
            self.assertIn("At its centre:", key["card"], target)
            self.assertTrue(0 < key["chance"] < 1, target)

    def test_each_keys_directory_has_its_own_pool(self):
        self.assertEqual(os.path.basename(rb.pool_path("keys")), "pool_unrated.json")
        self.assertEqual(os.path.basename(rb.pool_path("keys_recent")), "pool_unrated_recent.json")
        self.assertEqual(os.path.basename(rb.pool_path("/x/keys_recent/")),
                         "pool_unrated_recent.json")
        self.assertEqual(os.path.basename(rb.pool_path("other")), "pool_unrated_other.json")
        # Without KEYS_DIR the bench writes where it always has.
        self.assertEqual(os.path.basename(rb.POOL), "pool_unrated.json")

    def test_git_ignores_the_recent_pool(self):
        with open(os.path.join(rb.HERE, ".gitignore"), encoding="utf-8") as f:
            ignored = f.read().split()
        self.assertIn("pool_unrated_*.json", ignored)
        self.assertIn("pool_unrated_*.json.lock", ignored)


def stub_tmdb(asked):
    def tmdb(path, params=None):
        asked.append(path)
        return {"movie/7": detail()}[path]
    return tmdb


class ById(unittest.TestCase):
    def test_a_key_with_a_tmdb_id_is_described_from_that_film_without_a_search(self):
        asked = []
        with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", stub_tmdb(asked)):
            subj = bb.subject("Wave Twisters (2001)", d, tmdb_id=7)
        self.assertEqual(asked, ["movie/7"])
        self.assertEqual(subj["tmdb_id"], 7)
        self.assertIn("Director: Syd Garon, Eric Henry", subj["told"])


def told_subject(card=CARD, told=("T2L", "T3")):
    tmdb, web, _ = stub_world()
    with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", tmdb), \
            mock.patch.object(bb, "web_get", web):
        return bb.subject("Wave Twisters (2001)", d, tmdb_id=7, card=card, told=told)


class ToldLevels(unittest.TestCase):
    def test_levels_parse(self):
        self.assertEqual(bb.parse_levels("T0,T2+L,t2l,T3,T2"), ["T0", "T2L", "T2L", "T3", "T2"])
        for level in ("T0", "T2L", "T3"):
            self.assertIn(level, bb.TOLD)

    def test_t0_is_the_apps_question_alone(self):
        subj = told_subject()
        self.assertEqual(bb.question(subj, "T0"), rb.prompt_for("Wave Twisters (2001)"))

    def test_t2l_adds_the_earlier_films_with_the_co_directors_named(self):
        subj = told_subject()
        t2l = bb.question(subj, "T2L")
        app = rb.prompt_for("Wave Twisters (2001)")
        self.assertTrue(t2l.startswith(app + "\n\nWhat is known about it:\n" + subj["told"] + "\n"),
                        t2l)
        self.assertIn("From the co-directors Syd Garon and Eric Henry of: Most Voted (1998), "
                      "Second (1990), Third (1991), Fourth (1992).", t2l)
        self.assertIn("The writer: A first feature.", t2l)
        self.assertNotIn(bb.CARD_HEADING, t2l)
        # The nameless levels still name nobody.
        tmdb, web, _ = stub_world()
        with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", tmdb):
            self.assertIn("From the co-directors of: Most Voted (1998)",
                          "\n".join(bb.lineage(bb.details(7, d), d)))

    def test_t3_is_t2l_and_the_card(self):
        subj = told_subject()
        t3 = bb.question(subj, "T3")
        self.assertEqual(t3, bb.question(subj, "T2L") + f"\n{bb.CARD_HEADING}\n{CARD}")
        self.assertEqual(bb.CARD_HEADING, "What viewers and critics say it is like:")

    def test_t3_without_a_card_stops(self):
        with self.assertRaises(LookupError):
            told_subject(card=None)
        with self.assertRaises(LookupError):
            told_subject(card="  ")
        # T2L alone needs no card.
        self.assertNotIn("T3", told_subject(card=None, told=("T2L",))["told_levels"])

    def test_a_level_that_was_not_built_is_an_error_not_t2(self):
        subj = told_subject(told=())
        with self.assertRaises(LookupError):
            bb.question(subj, "T2L")


def knowledge_reply(director, premise, asked):
    def reply(spec, prompt, system=None, schema=None):
        asked.append(prompt)
        if prompt.startswith("Who directed"):
            return {"json": {"director": director, "premise": premise}, "cost": 0.0001}
        return {"json": {"titles": [{"title": "Near", "year": 2000}]}, "cost": 0.001}
    return reply


class KnowledgeProbe(unittest.TestCase):
    def test_t0_asks_the_answer_and_a_separate_knowledge_probe(self):
        subj = told_subject()
        asked = []
        with mock.patch.object(providers, "ask",
                               knowledge_reply("Syd Garon", "Heroes fight with sound.", asked)):
            record = bb.ask("p:m", subj, "T0", 0)
        self.assertEqual(len(asked), 2)
        self.assertEqual(asked[0], rb.prompt_for("Wave Twisters (2001)"))
        self.assertTrue(asked[1].startswith("Who directed the film Wave Twisters (2001)"), asked[1])
        self.assertNotIn("Name 10", asked[1])
        self.assertIsNone(record["recognition"])
        got = record["knowledge"]
        self.assertEqual((got["verdict"], got["admits_nothing"], got["known"]), ("right", False, True))

    def test_unknown_a_wrong_director_and_an_admission_are_not_known(self):
        subj = told_subject()
        for director, premise in (("unknown", "unknown"), ("Ada Reel", "Heroes fight."),
                                  ("Syd Garon", "Plot details have not been announced.")):
            with mock.patch.object(providers, "ask", knowledge_reply(director, premise, [])):
                got = bb.ask("p:m", subj, "T0", 0)["knowledge"]
            self.assertIs(got["known"], False, (director, premise))

    def test_other_told_levels_ask_once(self):
        subj = told_subject()
        for level in ("T2", "T2L", "T3"):
            asked = []
            with mock.patch.object(providers, "ask", knowledge_reply("x", "y", asked)):
                record = bb.ask("p:m", subj, level, 0)
            self.assertEqual(len(asked), 1, level)
            self.assertNotIn("knowledge", record)

    def test_a_failed_probe_is_neither_known_nor_unknown_and_is_asked_again(self):
        subj = told_subject()

        def refused(spec, prompt, system=None, schema=None):
            if prompt.startswith("Who directed"):
                raise RuntimeError("HTTP 429")
            return {"json": {"titles": [{"title": "Near", "year": 2000}]}}
        with mock.patch.object(providers, "ask", refused):
            record = bb.ask("p:m", subj, "T0", 0)
        self.assertIsNone(record["knowledge"]["known"])
        self.assertTrue(record["knowledge"]["error"])
        asked = []
        with tempfile.TemporaryDirectory() as d, \
                mock.patch.object(providers, "ask", knowledge_reply("Syd Garon", "Fights.", asked)):
            log = run_log.RunLog("blind", directory=d, now=0)
            got = bb.again([record], [subj], log)
        # Only the probe was asked again; the answer was kept.
        self.assertEqual(len(asked), 1)
        self.assertTrue(asked[0].startswith("Who directed"))
        self.assertIs(got[0]["knowledge"]["known"], True)
        self.assertEqual(got[0]["suggestions"], record["suggestions"])

    def test_calls_are_spaced_by_pause(self):
        subj = told_subject()
        slept = []
        with tempfile.TemporaryDirectory() as d, \
                mock.patch.object(providers, "ask", knowledge_reply("x", "y", [])), \
                mock.patch.object(bb, "PAUSE", 2.0), mock.patch("time.sleep", slept.append), \
                redirect_stdout(io.StringIO()):
            log = run_log.RunLog("blind", directory=d, now=0)
            bb.collect("p:m", [subj], log, levels=["T2"], runs=3)
        self.assertEqual(slept, [2.0, 2.0, 2.0])

    def test_the_table_counts_known_answers_at_t0(self):
        key = {"index": titles.build_index([{"title": "Near", "year": 2000, "match": 9,
                                             "basis": "mode"}]), "chance": 0.5}
        records = [{"target": "Wave Twisters (2001)", "level": "T0", "run": run, "model": "p:m",
                    "error": None, "suggestions": [{"title": "Near", "year": 2000}],
                    "recognition": None, "knowledge": {"known": known, "cost": 0.5}}
                   for run, known in ((0, True), (1, False))]
        lines, _ = bb.table({"p:m": records}, {"Wave Twisters (2001)": key}, rb.Reality(None))
        text = "\n".join(lines)
        self.assertIn(" T0  +0.40  +0.40  1/1     k 1/2", text)
        # The probe's cost is part of what an answer cost.
        self.assertIn("0.5000", text)


def knows_reply(knows, asked, director="Syd Garon"):
    """A model that answers T2c with [knows] (left out when it is ...),
    and the knowledge probe with [director]."""
    def reply(spec, prompt, system=None, schema=None):
        asked.append(prompt)
        if prompt.startswith("Who directed"):
            return {"json": {"director": director, "premise": "Heroes fight."}, "cost": 0.0001}
        answer = {"titles": [{"title": "Near", "year": 2000}]}
        if knows is not ...:
            answer = {"knows": knows, **answer}
        return {"json": answer, "cost": 0.001}
    return reply


class FactVariants(unittest.TestCase):
    def test_levels_parse_with_their_small_letter(self):
        self.assertEqual(bb.parse_levels("t2a,T2B,T2c"), ["T2a", "T2b", "T2c"])
        for level in ("T2a", "T2b", "T2c"):
            self.assertIn(level, bb.TOLD)

    def test_t2a_puts_the_fallback_between_the_question_and_the_facts(self):
        subj = told_subject(told=())
        self.assertEqual(bb.FALLBACK, "If you know this film, answer from what you know of it "
                                      "and ignore the notes below. If you do not, use them.")
        self.assertEqual(bb.question(subj, "T2a"),
                         rb.prompt_for("Wave Twisters (2001)") + "\n\n" + bb.FALLBACK
                         + "\n\nWhat is known about it:\n" + subj["told"])
        # T2 itself is unchanged.
        self.assertEqual(bb.question(subj, "T2"), rb.prompt_for("Wave Twisters (2001)")
                         + "\n\nWhat is known about it:\n" + subj["told"])

    def test_t2b_is_t2_without_the_overview(self):
        subj = told_subject(told=())
        t2, t2b = bb.question(subj, "T2"), bb.question(subj, "T2b")
        self.assertNotIn("Overview:", t2b)
        self.assertNotIn("heroes armed", t2b)
        self.assertIn("Overview:", t2)
        overview = next(l for l in t2.splitlines() if l.startswith("Overview:"))
        self.assertEqual(t2b, t2.replace(overview + "\n", ""))
        for line in ("Year: 2001", "Genres: Music, Animation", "Runtime: 46 minutes",
                     "Original language: English", "Country: United States",
                     "Director: Syd Garon, Eric Henry", "Writers: Pen Person",
                     "Cast: Actor 1, Actor 2", "Keywords: hip-hop, turntablism"):
            self.assertIn(line, t2b)

    def test_t2c_is_t2a_then_the_knows_paragraph(self):
        subj = told_subject(told=())
        self.assertEqual(bb.question(subj, "T2c"), bb.question(subj, "T2a") + "\n\n" + bb.KNOWS)
        self.assertIn('"knows" first', bb.KNOWS)

    def test_t2c_keeps_the_answers_knows_and_asks_the_probe_beside_it(self):
        subj = told_subject(told=())
        for knows in (True, False):
            asked = []
            with mock.patch.object(providers, "ask", knows_reply(knows, asked)):
                record = bb.ask("p:m", subj, "T2c", 0)
            self.assertIs(record["knows"], knows)
            self.assertEqual(len(asked), 2)
            self.assertTrue(asked[1].startswith("Who directed"))
            self.assertIs(record["knowledge"]["known"], True)
            self.assertEqual(record["suggestions"], [{"title": "Near", "year": 2000}])
        # An answer without the field says nothing either way.
        with mock.patch.object(providers, "ask", knows_reply(..., [])):
            self.assertIsNone(bb.ask("p:m", subj, "T2c", 0)["knows"])

    def test_the_other_variants_ask_once_and_keep_nothing_more(self):
        subj = told_subject(told=())
        for level in ("T2a", "T2b"):
            asked = []
            with mock.patch.object(providers, "ask", knows_reply(True, asked)):
                record = bb.ask("p:m", subj, level, 0)
            self.assertEqual(len(asked), 1, level)
            self.assertNotIn("knows", record)
            self.assertNotIn("knowledge", record)

    def test_agreement_counts_only_answers_with_both(self):
        records = [{"knows": True, "knowledge": {"known": True}},
                   {"knows": False, "knowledge": {"known": True}},
                   {"knows": False, "knowledge": {"known": False}},
                   {"knows": None, "knowledge": {"known": True}},
                   {"knows": True, "knowledge": {"known": None}},
                   {"knows": "yes", "knowledge": {"known": True}}]
        self.assertEqual(bb.knows_agreement(records), (1, 2, 2, 3))

    def test_the_table_prints_the_agreement_at_t2c(self):
        key = {"index": titles.build_index([{"title": "Near", "year": 2000, "match": 9,
                                             "basis": "mode"}]), "chance": 0.5}
        records = [{"target": "Wave Twisters (2001)", "level": "T2c", "run": run, "model": "p:m",
                    "error": None, "suggestions": [{"title": "Near", "year": 2000}],
                    "recognition": None, "knows": knows, "knowledge": {"known": True}}
                   for run, knows in ((0, True), (1, False))]
        lines, _ = bb.table({"p:m": records}, {"Wave Twisters (2001)": key}, rb.Reality(None))
        text = "\n".join(lines)
        self.assertIn(" T2c +0.40  +0.40  1/1     k 2/2", text)
        self.assertIn("knows: said yes 1, probe known 2, agreed 1 of 2", text)


class KeepFields(unittest.TestCase):
    def test_the_bench_keeps_only_the_fields_it_is_asked_to(self):
        def reply(spec, prompt, system=None, schema=None):
            return {"json": {"knows": True, "other": 1, "titles": [{"title": "Near", "year": 2000}]}}
        with mock.patch.object(providers, "ask", reply):
            kept = rb.ask("p:m", "Heat (1995)", keep=("knows",))
            plain = rb.ask("p:m", "Heat (1995)")
        self.assertIs(kept["knows"], True)
        self.assertNotIn("other", kept)
        self.assertNotIn("knows", plain)


if __name__ == "__main__":
    unittest.main()
