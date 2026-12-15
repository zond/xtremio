# Facts from sources other than TMDB, 2026-12-15

`blind_bench.py` at `LEVELS=T2a` with `FACTS=C`, `FACTS=W` and
`FACTS=CW`, on both key sets (`keys/` and `KEYS_DIR=keys_recent`). Three
runs each for `gpt-6-luna` and `gemini-3.1-flash-lite`, through
OpenRouter, no temperature, `PAUSE=2`. That makes 234 calls, and none
failed. The records' own costs add to $0.165, and OpenRouter's usage for
the key rose by $0.163.

- `results.tsv` has one row per model, group of films and fact source.
  The T0 and TMDB rows are saved answers, scored again on the same keys
  and not asked again. T0 comes from `2026-12-15-repeated` and
  `2026-12-15-recent`. TMDB is the T2a of `2026-12-15-fact-variants`.
  `rating` is the mean `match` (0-10) of the titles named, over films.
  `lift` is measured over each key's chance line. `_min` and `_max` are
  over the runs that scored every film of the group. `in_key` is the
  share of each answer the keys rate. `per_film` is the lift on each
  film.
- `calls_fact_sources.jsonl` holds every new answer, as `runs/` keeps
  it. Each record names its `facts`. `blind_bench.py --rescore` scores
  it again once the pools are rated. Use `KEYS_DIR=keys_recent` for the
  recent films.

The new answers named 177 titles the keys do not rate, 107 of them
distinct. They are in the two pools and count for nothing until rated.
`pool_unrated.json` went from 269 to 281 entries, and
`pool_unrated_recent.json` from 41 to 95.
