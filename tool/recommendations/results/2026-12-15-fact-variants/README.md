# Three ways of sending the facts, 2026-12-15

`blind_bench.py` at `LEVELS=T2a,T2b,T2c`, on both key sets (`keys/` and
`KEYS_DIR=keys_recent`). Three runs each for `gpt-6-luna` and
`gemini-3.1-flash-lite`, through OpenRouter, no temperature, `PAUSE=2`.
Total cost $0.18. No call failed.

- `results.tsv`: one row per model, group of films and level. The T0
  and T2 rows are the saved answers of `2026-12-15-repeated`,
  `2026-12-15-title-plus-facts` and `2026-12-15-recent`, scored again
  on the same keys, not asked again. `rating` is the mean `match` (0-10)
  of the titles named, over films. `lift` is over each key's chance
  line. `_min` and `_max` are over the runs that scored every film of
  the group. `in_key` is the share of each answer the keys rate.
  `per_film` is the lift on each film.
- `calls_fact_variants.jsonl`: every new answer, as `runs/` keeps it.
  At T2c it holds the answer's own `knows` and the knowledge probe asked
  beside it. `blind_bench.py --rescore` scores it again once the pools
  are rated (use `KEYS_DIR=keys_recent` for the recent films).

The answers named 93 titles the keys do not rate. They are in the two
pools and count for nothing until rated.
