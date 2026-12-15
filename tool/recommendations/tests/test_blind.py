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


# --- the nameless levels -------------------------------------------------------

ARTICLE = """Wave Twisters is a 2001 film by Syd Garon.

== Plot ==
The PLOTSECRET happens here.

== Production ==
Syd Garon made it in Oakland for Thud Rumble. It took three years. Mr. Garon drew every frame.

=== Casting ===
CASTSECRET was cast.

=== Music ===
The SCORE is by DJ Q-Bert.

== Reception ==
Critics called Wave Twisters a dazzling goof. """ + "Praise again. " * 200 + """

== References ==
REFERENCE"""


def nameless_detail():
    d = detail(keywords=("hip-hop", "turntablism", "garonesque", "qbert universe", "wave twisters"))
    d["release_date"] = "2001-03-01"
    d["credits"]["cast"][0]["character"] = "Julio Azul / The Dentist"
    for c, pid in zip(d["credits"]["crew"], (11, 12, 13)):
        c["id"] = pid
    d["credits"]["crew"][2]["job"] = "Novel"              # a source author, not a principal
    d["credits"]["crew"].append({"name": "Other Writer", "job": "Screenplay",
                                 "department": "Writing", "id": 14})
    d["overview"] = "Julio Azul and Syd Garon's crew fight in Oakland."
    return d


GARON = {"crew": [
    {"id": 7, "title": "Wave Twisters", "job": "Director", "release_date": "2001-03-01", "vote_count": 99},
    {"id": 21, "title": "Later", "job": "Director", "release_date": "2005-01-01", "vote_count": 500},
    {"id": 25, "title": "Fourth", "job": "Director", "release_date": "1992-01-01", "vote_count": 50},
    {"id": 22, "title": "Most Voted", "job": "Director", "release_date": "1998-01-01", "vote_count": 300},
    {"id": 23, "title": "Second", "job": "Director", "release_date": "1990-01-01", "vote_count": 200},
    {"id": 24, "title": "Third", "job": "Director", "release_date": "1991-01-01", "vote_count": 100},
    {"id": 26, "title": "Fifth", "job": "Director", "release_date": "1993-01-01", "vote_count": 10},
    {"id": 27, "title": "Edited Only", "job": "Editor", "release_date": "1989-01-01", "vote_count": 999},
    {"id": 22, "title": "Most Voted", "job": "Director", "release_date": "1998-01-01", "vote_count": 300},
    {"id": 28, "title": "Undated", "job": "Director", "release_date": "", "vote_count": 999}]}


def stub_world(article=ARTICLE, qid="Q1"):
    """TMDB, Wikidata and Wikipedia for the made-up film, and what was asked."""
    asked = []

    def tmdb(path, params=None):
        asked.append(path)
        return {"search/movie": {"results": [{"id": 7, "release_date": "2001-03-01"}]},
                "movie/7": nameless_detail(),
                "movie/7/external_ids": {"wikidata_id": qid},
                "person/11/movie_credits": GARON,
                "person/12/movie_credits": GARON,
                "person/14/movie_credits": {"crew": [
                    {"id": 31, "title": "Lyrics", "job": "Songs", "department": "Writing",
                     "release_date": "1995-01-01", "vote_count": 9}]}}[path]

    def web(url, params):
        asked.append(params["action"])
        if "wikidata" in url:
            return {"entities": {qid: {"sitelinks": {"enwiki": {"title": "Wave Twisters"}}
                                       if article is not None else {}}}}
        return {"query": {"pages": [{"extract": article}]}}
    return tmdb, web, asked


def fake_rewriter(calls):
    """A rewriter that does what the real one is told: names out, nothing else."""
    def rewrite(prompt):
        calls.append(prompt)
        text = prompt.split("<<<\n", 1)[1].split("\n>>>", 1)[0]
        for name, role in (("Julio Azul", "the dentist"), ("Syd Garon's", "a director's"),
                           ("Mr. Garon", "the director"), ("Syd Garon", "a director"),
                           ("Oakland", "a city"), ("Thud Rumble", "a company"),
                           ("DJ Q-Bert", "a DJ")):
            text = text.replace(name, role)
        drop = ["qbert universe"] if "keywords" in prompt else []
        return {"text": text, "drop_keywords": drop, "cost": 0.0001, "model": "fake"}
    return rewrite


class Nameless(unittest.TestCase):
    def build(self, article=ARTICLE, calls=None):
        tmdb, web, asked = stub_world(article)
        calls = [] if calls is None else calls
        with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", tmdb), \
                mock.patch.object(bb, "web_get", web):
            subj = bb.subject("Wave Twisters (2001)", d, nameless=True,
                              rewrite=fake_rewriter(calls))
            again = bb.subject("Wave Twisters (2001)", d, nameless=True,
                               rewrite=fake_rewriter(calls))
        return subj, again, calls, asked

    def test_n1_has_no_names_and_keeps_the_facts(self):
        subj, _, calls, _ = self.build()
        n1 = subj["levels"]["N1"]
        self.assertTrue(n1.startswith("Overview: the dentist and a director's crew fight in a city."),
                        n1)
        for gone in ("Director:", "Writers:", "Cast:", "Syd", "Garon", "Julio", "Oakland",
                     "Actor 1", "Twister", "twister"):
            self.assertNotIn(gone, n1)
        for line in ("Year: 2001", "Genres: Music, Animation", "Runtime: 46 minutes",
                     "Original language: English", "Country: United States",
                     "Keywords: hip-hop, turntablism"):
            self.assertIn(line, n1)
        # Dropped: the one the rewriter named, the one with the title in
        # it, and the one made from a credited person's surname.
        self.assertEqual(subj["nameless"]["keywords_dropped"],
                         ["garonesque", "qbert universe", "wave twisters"])
        first = calls[0]
        self.assertIn("Change nothing else", first)
        self.assertIn("Syd Garon", first)              # credited names are given as examples
        self.assertIn("Julio Azul", first)             # and so are characters
        self.assertIn("garonesque", first)             # the keywords are asked about
        self.assertNotIn("Wave Twisters", first.split("<<<")[1].split(">>>")[0])

    def test_n2_adds_earlier_films_and_never_a_name(self):
        subj, _, _, _ = self.build()
        n1, n2 = subj["levels"]["N1"], subj["levels"]["N2"]
        self.assertTrue(n2.startswith(n1 + "\n"))
        added = n2[len(n1) + 1:].splitlines()
        # Two co-directors with the same films are one line. Most voted
        # first, four at most, released before the target, directing only,
        # never the target itself, each once. The source author (Novel)
        # is not a principal. A screenwriter with no earlier screenplay
        # has a first feature.
        self.assertEqual(added, [
            "From the co-directors of: Most Voted (1998), Second (1990), Third (1991), "
            "Fourth (1992).",
            "The writer: A first feature."])
        self.assertNotIn("Garon", n2)
        self.assertNotIn("Other Writer", n2)

    def test_a_single_director_and_a_debut(self):
        d = {"id": 7, "release_date": "2001-03-01", "credits": {"crew": [
            {"id": 11, "job": "Director", "department": "Directing", "name": "A"},
            {"id": 11, "job": "Screenplay", "department": "Writing", "name": "A"}]}}
        with mock.patch.object(bb, "person_credits", lambda pid, directory=None: GARON):
            self.assertEqual(bb.lineage(d), ["From the director of: Most Voted (1998), "
                                             "Second (1990), Third (1991), Fourth (1992)."])
        with mock.patch.object(bb, "person_credits", lambda pid, directory=None: {"crew": []}):
            self.assertEqual(bb.lineage(d), ["The director: A first feature."])

    def test_n3_adds_the_notices_and_never_the_plot(self):
        subj, _, calls, _ = self.build()
        n1, n3 = subj["levels"]["N1"], subj["levels"]["N3"]
        self.assertTrue(n3.startswith(n1 + "\nWhat has been written about it:\n"))
        notices = n3[len(n1):]
        for gone in ("PLOTSECRET", "CASTSECRET", "REFERENCE", "Garon", "Oakland", "Thud", "Q-Bert", "Twisters",
                     "a 2001 film by"):
            self.assertNotIn(gone, notices)
        self.assertIn("- Production: a director made it in a city for a company. It took three "
                      "years. the director drew every frame. The SCORE is by a DJ.", notices)
        self.assertIn("- Reception: Critics called this film a dazzling goof.", notices)
        self.assertLessEqual(len(notices), bb.NOTICE_CHARS + 120)
        self.assertGreater(len(notices), bb.NOTICE_CHARS - 300)
        self.assertEqual(subj["nameless"]["notices"]["sections"], ["Production", "Reception"])
        self.assertEqual(len(calls), 2)                # one per text; the second build is cached
        self.assertNotIn("drop_keywords", calls[1])

    def test_n4_is_n2_and_n3_together(self):
        subj, again, _, _ = self.build()
        levels = subj["levels"]
        block = levels["N3"][len(levels["N1"]):]
        self.assertEqual(levels["N4"], levels["N2"] + block)
        self.assertEqual(again["levels"], levels)

    def test_without_an_article_n3_is_n1_and_says_so(self):
        subj, _, calls, _ = self.build(article=None)
        self.assertEqual(subj["levels"]["N3"], subj["levels"]["N1"])
        self.assertEqual(subj["levels"]["N4"], subj["levels"]["N2"])
        self.assertIn("no English Wikipedia article, so N3 is N1", subj["notes"])
        self.assertEqual(len(calls), 1)

    def test_without_those_sections_n3_is_n1_and_says_so(self):
        subj, _, _, _ = self.build(article="Lead.\n\n== Plot ==\nX.\n\n== Cast ==\nY.")
        self.assertEqual(subj["levels"]["N3"], subj["levels"]["N1"])
        self.assertTrue(any("no style, themes, production or reception" in n
                            for n in subj["notes"]), subj["notes"])

    def test_everything_is_fetched_once(self):
        _, _, _, asked = self.build()
        self.assertEqual(sorted(asked), sorted(
            ["search/movie", "movie/7", "movie/7/external_ids", "wbgetentities", "query",
             "person/11/movie_credits", "person/12/movie_credits", "person/14/movie_credits"]))

    def test_the_wikipedia_request_says_what_asks_and_nothing_else(self):
        seen = []

        class Answer(io.BytesIO):
            def __enter__(self):
                return self

            def __exit__(self, *a):
                return False

        def urlopen(req, timeout=None):
            seen.append(req)
            return Answer(b"{}")
        with mock.patch.object(urllib.request, "urlopen", urlopen):
            bb.web_get("https://en.wikipedia.org/w/api.php", {"action": "query"})
        self.assertEqual(seen[0].get_header("User-agent"), bb.USER_AGENT)
        self.assertNotIn("@", bb.USER_AGENT)
        self.assertNotIn("Authorization", seen[0].headers)

    def test_a_leftover_name_and_initials_are_found(self):
        d = {"credits": {"cast": [], "crew": [{"name": "H.P. Lovecraft"}, {"name": "Syd Garon"}]}}
        self.assertEqual(bb.left_names("the best HPL film, says Garon", d), ["Garon", "HPL"])
        self.assertEqual(bb.left_names("the best film", d), [])
        self.assertIn("HPL", bb.credit_names(d))

    def test_the_names_given_to_the_rewriter_are_in_one_order(self):
        # The list is part of the prompt, and the prompt's hash is the
        # cache key: an order that changed between runs would ask again
        # and show each run a different rewrite.
        same_length = ["Hal Bee", "Ann Cox", "Bob Dee", "Cal Fox", "Dan Gee", "Eve Hay",
                       "Fay Ivy", "Gus Jay"]
        d = {"credits": {"cast": [], "crew": [{"name": n} for n in reversed(same_length)]
                         + [{"name": "Somebody Longer"}]}}
        self.assertEqual(bb.credit_names(d), ["Somebody Longer"] + sorted(same_length))

    def test_a_cut_does_not_end_at_an_abbreviation(self):
        text = "It starred Mr. Price as himself in a long clause. More."
        self.assertEqual(bb.sentences_upto(text, 30), "It starred Mr. Price as ...")
        self.assertEqual(bb.sentences_upto(text, 50), "It starred Mr. Price as himself in a long clause.")

    def test_the_notices_share_the_budget(self):
        parts = [("Short", "Tiny."), ("Long", "Sentence here. " * 200)]
        got = dict(bb.notices(parts, 600))
        self.assertEqual(got["Short"], "Tiny.")
        self.assertGreater(len(got["Long"]), 450)        # the short part's share went to it
        self.assertLessEqual(sum(len(h) + len(b) + 4 for h, b in got.items()), 600)

    def test_a_doubled_article_is_tidied(self):
        self.assertEqual(bb.tidy("won at the a festival and the an award"),
                         "won at a festival and an award")

    def test_levels_parse(self):
        self.assertEqual(bb.parse_levels("1, L2,n1,N4"), [1, 2, "N1", "N4"])
        with self.assertRaises(SystemExit):
            bb.parse_levels("N5")
        self.assertEqual([bb.label(x) for x in (1, "N2")], ["L1", "N2"])


class ThreeWays(unittest.TestCase):
    def test_every_score_comes_three_ways_with_its_counts(self):
        key = {"index": titles.build_index([{"title": "Near", "year": 2000, "match": 9,
                                             "basis": "mode"},
                                            {"title": "Mid", "year": 2000, "match": 5,
                                             "basis": "mode"}]), "chance": 0.5}
        keys = {"Wave Twisters (2001)": key}
        records = [{"target": "Wave Twisters (2001)", "level": "N1", "model": "p:m",
                    "suggestions": [{"title": t, "year": 2000}], "error": None,
                    "recognition": {"recognised": seen}}
                   for t, seen in (("Near", True), ("Mid", False), ("Mid", False))]
        got = bb.split(records, keys)
        self.assertEqual(list(got), ["all answers", "recognised", "not recognised"])
        self.assertAlmostEqual(got["all answers"]["obscure"][0], (0.4 + 0 + 0) / 3)
        self.assertEqual(got["all answers"]["obscure"][1], 3)
        self.assertEqual(got["recognised"]["obscure"], (0.4, 1))
        self.assertEqual(got["not recognised"]["obscure"], (0.0, 2))
        lines, _ = bb.table({"p:m": records}, keys, rb.Reality(None))
        text = "\n".join(lines)
        self.assertIn("p:m" + " " * 37 + " N1 ", text)
        self.assertIn("all answers     obscure +0.13 (3 answers, 1 films)", text)
        self.assertIn("not recognised  obscure +0.00 (2 answers, 1 films)", text)

    def test_a_failed_recognition_call_is_in_neither_split(self):
        key = {"index": titles.build_index([{"title": "Near", "year": 2000, "match": 9,
                                             "basis": "mode"}]), "chance": 0.5}
        records = [{"target": "Wave Twisters (2001)", "suggestions": [{"title": "Near", "year": 2000}],
                    "recognition": {"recognised": False, "error": "HTTP 429"}}]
        got = bb.split(records, {"Wave Twisters (2001)": key})
        self.assertEqual(got["all answers"]["all"][1], 1)
        self.assertEqual(got["not recognised"]["all"], (None, 0))
        self.assertEqual(got["recognised"]["all"], (None, 0))


class Again(unittest.TestCase):
    def test_only_failed_calls_are_asked_again(self):
        asked = []

        def reply(spec, prompt, system=None, schema=None):
            asked.append("recognise" if "Which film is this?" in prompt else "answer")
            if "Which film is this?" in prompt:
                return {"json": {"title": "unknown", "year": 0}}
            return {"json": {"titles": [{"title": "Near", "year": 2000}]}}
        base = {"script": "blind_bench.py", "model": "p:m", "target": SUBJ["target"], "level": 1,
                "run": 0, "suggestions": [{"title": "Kept", "year": 1990}], "error": None,
                "recognition": {"recognised": True, "error": None}}
        records = [base,
                   {**base, "run": 1, "suggestions": None, "error": "HTTP 429: slow down",
                    "recognition": {"recognised": False, "error": "HTTP 429"}},
                   {**base, "run": 2, "recognition": {"recognised": False, "error": "HTTP 429"}},
                   {**base, "run": 3, "suggestions": None, "error": "malformed answer: x"}]
        with tempfile.TemporaryDirectory() as d, mock.patch.object(providers, "ask", reply):
            log = run_log.RunLog("blind", directory=d, now=0)
            got = bb.again(records, [SUBJ], log)
            saved = run_log.read(log.path)
        self.assertEqual(asked, ["answer", "recognise", "recognise"])
        self.assertEqual(saved, json.loads(json.dumps(got)))
        self.assertEqual([r["run"] for r in got], [0, 1, 2, 3])
        self.assertEqual(got[0], base)
        self.assertEqual(got[1]["suggestions"], [{"title": "Near", "year": 2000}])
        self.assertIsNone(got[1]["recognition"]["error"])
        self.assertEqual(got[2]["suggestions"], [{"title": "Kept", "year": 1990}])
        self.assertIsNone(got[2]["recognition"]["error"])
        self.assertEqual(got[3]["error"], "malformed answer: x")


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
