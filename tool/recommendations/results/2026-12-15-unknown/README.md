# Films the models do not know, 2026-12-15

`unknown_screen.py` on 200 films released from January to November
2026: per quarter the 25 most voted on TMDB, and 25 with 40 to 300 votes,
best rated first. Three probes per film for `gpt-6-luna` and
`gemini-3.1-flash-lite`, through OpenRouter. No model was asked for
recommendations. Total cost about $0.26, the 200 rewrites included.

- `unknown_films.tsv`: the films UNKNOWN to both models, then those
  UNKNOWN to Flash-lite only, each most voted first. `classes` gives
  both models' classes. `said` gives what a model named instead: a wrong
  director, and the film a description made it name. `near_guess` names
  the models whose guess shares a distinctive word with the title. Such
  a film may be known under a working title, and should not be used.
- `calls_unknown_*.jsonl`: one record per film and model, with all three
  probes. OpenRouter refused 28 of Luna's films at least once (HTTP 429,
  the new-account rate limit). They were asked again with `--again`, and
  the Luna file holds the final set only. `unknown_screen.py --report`
  rebuilds the table from these two files.

UNKNOWN means the model failed three questions on one day. It does not
prove it has never seen the film. See the main README for what the
classes can and cannot be trusted for.
