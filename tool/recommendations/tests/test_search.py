"""Offline tests for the web-search fact source (FACTS=S), the searching
request, and the coverage count (coverage.py). No call leaves the machine.

  python3 -m unittest discover -s tests -v        (from tool/recommendations)
"""
import json, os, sys, tempfile, unittest, urllib.request
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, HERE)

import blind_bench as bb, coverage, providers, recommend_bench as rb
from test_blind import detail
from test_sources import CLAIMS, LABELS


def setUpModule():
    def no_network(*_a, **_k):
        raise AssertionError("a test tried to reach the network")
    patcher = mock.patch.object(urllib.request, "urlopen", no_network)
    patcher.start()
    unittest.addModuleCleanup(patcher.stop)
    quiet = mock.patch("time.sleep", lambda _s: None)
    quiet.start()
    unittest.addModuleCleanup(quiet.stop)


BRIEF = {"found": True, "title": "Wave Twisters", "year": 2001,
         "kind": "animated feature", "premise": "A dentist fights. With sound.",
         "tone": "Reviewers call it  playful and loud.", "genres": ["animation", "music"],
         "director": ["Syd Garon", "Eric Henry"], "writers": [], "cast": ["Q Bert"],
         "country": ["United States"], "language": ["English"], "runtime_minutes": 46,
         "sources": ["https://example.org/a"]}


def tmdb(path, params=None):
    return {"movie/7": {**detail(), "imdb_id": "tt7"}}[path]


def searcher(brief=BRIEF):
    asked = []

    def search(spec, prompt, system=None):
        asked.append((spec, prompt, system))
        return {"json": brief, "text": json.dumps(brief), "input_tokens": 100,
                "output_tokens": 10, "searches": 2, "urls": ["https://example.org/a"],
                "cost": 0.02, "cost_source": "worked out"}
    return search, asked


def searched(brief=BRIEF):
    search, asked = searcher(brief)
    with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", tmdb), \
            mock.patch.object(bb, "web_get", side_effect=AssertionError("wiki asked")):
        subj = bb.subject("Wave Twisters (2001)", d, tmdb_id=7, facts="S", search=search)
        again = bb.subject("Wave Twisters (2001)", d, tmdb_id=7, facts="S", search=search)
    return subj, again, asked


class Search(unittest.TestCase):
    def test_s_is_a_fact_source(self):
        self.assertEqual([bb.parse_facts(x) for x in ("s", "Search")], ["S", "S"])

    def test_the_brief_becomes_labelled_lines_without_its_urls(self):
        subj, _, _ = searched()
        self.assertEqual(subj["told"], "\n".join([
            "Kind: animated feature", "Premise: A dentist fights. With sound.",
            "Tone: Reviewers call it playful and loud.", "Year: 2001",
            "Genres: animation, music", "Runtime: 46 minutes", "Original language: English",
            "Country: United States", "Director: Syd Garon, Eric Henry", "Cast: Q Bert"]))
        self.assertNotIn("example.org", bb.question(subj, "T2a"))
        self.assertEqual(bb.question(subj, "T2a"), rb.prompt_for("Wave Twisters (2001)")
                         + "\n\n" + bb.FALLBACK + "\n\nWhat is known about it:\n" + subj["told"])

    def test_the_searcher_is_told_the_title_year_and_imdb_id_and_nothing_of_tmdbs(self):
        subj, again, asked = searched()
        # Asked once: the second build reads the cache.
        self.assertEqual(len(asked), 1)
        self.assertEqual(again["told"], subj["told"])
        spec, prompt, system = asked[0]
        self.assertEqual(spec, bb.SEARCHER)
        self.assertIn('"Wave Twisters" (2001), IMDb id tt7', prompt)
        self.assertIn("Do not recommend", prompt)
        for tmdb_text in ("heroes armed", "Actor 1", "hip-hop", "Syd Garon"):
            self.assertNotIn(tmdb_text, prompt)
        self.assertEqual(subj["sourced"]["brief"]["cost"], 0.02)
        self.assertEqual(subj["sourced"]["brief"]["searches"], 2)

    def test_a_film_not_found_leaves_the_question_t0s(self):
        subj, _, _ = searched({"found": False})
        self.assertEqual(subj["told"], "")
        self.assertIn("the search found nothing, so the question is T0's", subj["notes"])
        self.assertEqual(bb.question(subj, "T2a"), rb.prompt_for("Wave Twisters (2001)"))

    def test_odd_fields_are_left_out(self):
        text = bb.brief_lines({**BRIEF, "runtime_minutes": True, "year": 0, "kind": None,
                               "writers": ["", " "]})
        for label in ("Runtime:", "Year:", "Kind:", "Writers:"):
            self.assertNotIn(label, text)
        self.assertEqual(bb.brief_lines("not a brief"), "")

    def test_briefs_for_writes_one_brief_per_film(self):
        search, asked = searcher()
        with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", tmdb):
            out = os.path.join(d, "briefs.json")
            lines = bb.briefs_for(out, [7], d, search)
            with open(out, encoding="utf-8") as f:
                written = json.load(f)
        self.assertEqual(list(written), ["tt7"])
        self.assertEqual(written["tt7"]["brief"], BRIEF)
        self.assertEqual(written["tt7"]["tmdb_id"], 7)
        self.assertIn("2 searches", lines[0])
        self.assertNotIn("heroes armed", asked[0][1])


class Request(unittest.TestCase):
    def test_openai_searches_with_the_responses_tool(self):
        with mock.patch.dict(os.environ, {"O_KEY": "sk-test-key"}):
            url, payload, headers = providers.search_request("openai:gpt-6-luna", "Q", "S", 3)
        self.assertEqual(url, "https://api.openai.com/v1/responses")
        self.assertEqual(payload["tools"], [{"type": "web_search"}])
        self.assertEqual((payload["tool_choice"], payload["max_tool_calls"]), ("required", 3))
        self.assertEqual(payload["include"], ["web_search_call.action.sources"])
        self.assertEqual((payload["input"], payload["instructions"]), ("Q", "S"))
        self.assertNotIn("sk-test-key", url)
        self.assertEqual(headers, {"Authorization": "Bearer sk-test-key"})

    def test_openrouter_searches_with_the_web_plugin(self):
        with mock.patch.dict(os.environ, {"OR_KEY": "or-test-key"}):
            url, payload, _ = providers.search_request("openrouter:openai/gpt-6-luna", "Q")
        self.assertEqual(payload["plugins"][0]["id"], "web")
        self.assertEqual(payload["messages"], [{"role": "user", "content": "Q"}])
        self.assertNotIn("engine", payload["plugins"][0])
        with mock.patch.dict(os.environ, {"OR_KEY": "k", "SEARCH_ENGINE": "exa"}):
            _, payload, _ = providers.search_request("openrouter:openai/gpt-6-luna", "Q")
        self.assertEqual(payload["plugins"][0]["engine"], "exa")
        with self.assertRaises(ValueError):
            providers.search_request("google:gemini", "Q")

    def test_another_engine_is_another_brief(self):
        search, asked = searcher()
        with tempfile.TemporaryDirectory() as d:
            bb.search_brief("T", 2001, "tt7", d, search)
            with mock.patch.dict(os.environ, {"SEARCH_ENGINE": "exa"}):
                got = bb.search_brief("T", 2001, "tt7", d, search)
            bb.search_brief("T", 2001, "tt7", d, search)
        self.assertEqual(len(asked), 2)
        self.assertEqual(got["engine"], "exa")

    def test_openai_cost_is_worked_out_from_the_usage_and_the_fee(self):
        answer = {"output": [
            {"type": "web_search_call", "action": {"sources": [{"url": "https://a"}, {"url": "https://b"}]}},
            {"type": "web_search_call", "action": {"sources": [{"url": "https://a"}]}},
            {"type": "message", "content": [{"type": "output_text", "text": "{}", "annotations": [
                {"type": "url_citation", "url": "https://c"}]}]}],
            "usage": {"input_tokens": 1000, "output_tokens": 100,
                      "input_tokens_details": {"cached_tokens": 200}}}
        got = providers.search_usage("openai:gpt-6-luna", answer)
        self.assertEqual(got["searches"], 2)
        self.assertEqual(got["urls"], ["https://a", "https://b", "https://c"])
        self.assertAlmostEqual(got["cost"], (800 * 0.10 + 200 * 0.01 + 100 * 0.50) / 1e6 + 0.02)
        self.assertIsNone(providers.search_usage("openai:unpriced", answer)["cost"])

    def test_openrouter_cost_is_as_reported(self):
        answer = {"choices": [{"message": {"content": "{}", "annotations": [
            {"type": "url_citation", "url_citation": {"url": "https://x"}}]}}],
            "usage": {"prompt_tokens": 5, "completion_tokens": 6, "cost": 0.011}}
        got = providers.search_usage("openrouter:openai/gpt-6-luna", answer)
        self.assertEqual((got["cost"], got["urls"], got["input_tokens"]), (0.011, ["https://x"], 5))


class Coverage(unittest.TestCase):
    def world(self, sitelinks, lead="L" * 400, qid="Q1"):
        asked = []

        def web(url, params):
            if params.get("list") == "search":
                asked.append("search")
                return {"query": {"search": [{"title": qid}] if qid else []}}
            if params.get("props") == "claims|sitelinks":
                asked.append(("item", params.get("sitefilter")))
                return {"entities": {qid: {"claims": CLAIMS, "sitelinks": sitelinks}}}
            if params.get("props") == "labels":
                return {"entities": {q: {"labels": {"en": {"value": LABELS[q]}}}
                                     for q in params["ids"].split("|") if q in LABELS}}
            if url == bb.WIKIPEDIA:
                asked.append("lead")
                return {"query": {"pages": [{"extract": lead}]}}
            raise AssertionError(url)
        return web, asked

    def row(self, sitelinks, **kw):
        web, asked = self.world(sitelinks, **kw)
        film = {"id": 7, "title": "Wave Twisters", "date": "2026-05-02", "votes": 50, "pool": "band"}
        with tempfile.TemporaryDirectory() as d, mock.patch.object(bb, "tmdb_get", tmdb), \
                mock.patch.object(bb, "web_get", web):
            return coverage.film_row(film, "both", d), asked

    def test_an_english_article_with_a_long_lead_is_full(self):
        row, asked = self.row({"enwiki": {"title": "WT"}, "dewiki": {"title": "WT"},
                               "commonswiki": {"title": "x"}, "enwikiquote": {"title": "y"}})
        self.assertEqual((row["wikidata"], row["article"], row["quarter"]), ("Q1", "WT", "Q2"))
        self.assertEqual(row["lead_chars"], 400)
        self.assertTrue(row["w_full"])
        self.assertEqual(row["other_wikis"], "de")
        # Every sitelink is read, not only English's.
        self.assertIn(("item", None), asked)

    def test_a_short_lead_or_no_article_is_not_full(self):
        row, _ = self.row({"enwiki": {"title": "WT"}}, lead="Short.")
        self.assertFalse(row["w_full"])
        row, asked = self.row({"frwiki": {"title": "WT"}, "zh_yuewiki": {"title": "WT"}})
        self.assertEqual((row["article"], row["other_wikis"], row["w_full"]), ("", "fr,zh_yue", False))
        self.assertNotIn("lead", asked)
        row, _ = self.row({}, qid=None)
        self.assertEqual((row["wikidata"], row["has_director"]), ("", False))

    def test_summary_counts_shares_quartiles_and_other_languages(self):
        rows = [{"wikidata": "Q", "article": "A", "lead_chars": n, "w_full": n >= 300,
                 "other_wikis": ""} for n in (100, 200, 300, 400, 500)]
        rows += [{"wikidata": "Q", "article": "", "lead_chars": 0, "w_full": False,
                  "other_wikis": "ko,ja"},
                 {"wikidata": "", "article": "", "lead_chars": 0, "w_full": False,
                  "other_wikis": ""}]
        s = coverage.summary(rows)
        self.assertEqual(s["films"], 7)
        self.assertAlmostEqual(s["wikidata"], 6 / 7)
        self.assertAlmostEqual(s["article"], 5 / 7)
        self.assertEqual(s["lead_quartiles"], (200, 300, 400))
        self.assertAlmostEqual(s["w_full"], 3 / 7)
        self.assertAlmostEqual(s["other_only"], 1 / 7)
        self.assertEqual(s["other_only_languages"], {"ja": 1, "ko": 1})
        self.assertAlmostEqual(s["nothing"], 1 / 7)


if __name__ == "__main__":
    unittest.main()
