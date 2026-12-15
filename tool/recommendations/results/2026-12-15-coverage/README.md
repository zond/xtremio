# Wikipedia coverage and a web-search fact source, 2026-12-15

Two questions. How many recent films have a Wikidata item and an English
Wikipedia article for `FACTS=W` to send? And can a web search write the
facts for a film that has neither?

- `coverage.tsv` has one row per film, for the 200 films of 2026 that
  `unknown_screen.py` screened. `coverage.py` wrote it. No model was asked.
  `pool` is `top` (the 25 most voted of a quarter) or `band` (40 to 300
  votes). `unknown_to` comes from `../2026-12-15-unknown/unknown_films.tsv`.
  `lead_chars` is the whole English lead, and `lead_sent_chars` is what W
  sends (cut at about 900). `w_full` means W sends a lead of 300
  characters or more, a genre and a director. `other_wikis` lists the other
  language Wikipedias with an article.
- `results.tsv` scores T2a on the six films of `keys_recent/`, with four
  fact sources: T0 (no facts), TMDB, W and S. The S rows are new. The rest
  are saved answers scored again, from `2026-12-15-recent`,
  `2026-12-15-fact-variants` and `2026-12-15-fact-sources`. The columns
  are those of `../2026-12-15-fact-sources/results.tsv`.
- `calls_search_briefs.jsonl` holds the 36 new answers at `FACTS=S`:
  `gpt-6-luna` and `gemini-3.1-flash-lite` through OpenRouter, three runs,
  `PAUSE=2`. No call failed. `blind_bench.py --rescore` scores it again
  (use `KEYS_DIR=keys_recent`).
- `briefs.json` holds 18 search briefs. Each has the model's JSON, the
  number of searches, every URL it read, the tokens, the cost and the
  seconds. `set` says which films they are. Six are the `keys_recent`
  films and ten have no English article. Those 16 were made by
  `openai:gpt-6-luna` with OpenAI's web search tool. Two are probes of
  *The Last House* through OpenRouter's web plugin, with the `exa` and
  `native` engines.

Spend: the 16 OpenAI briefs cost $0.357, worked out from the usage at
OpenAI's listed prices plus $0.01 a search. The two OpenRouter probes
cost $0.042 as reported. The 36 answers cost $0.026. That is $0.42 in all.

The answers named 35 titles the recent keys do not rate. They are in
`pool_unrated_recent.json` and count for nothing until rated.
