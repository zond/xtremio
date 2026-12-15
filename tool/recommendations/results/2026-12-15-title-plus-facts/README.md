# The title with the facts, 2026-12-15

`blind_bench.py` at `LEVELS=T2`: the app's question about the film by
name, then "What is known about it:" and the L2 description with the
title left in. Five runs on all seven targets for `gpt-6-luna` and
`gemini-3.1-flash-lite`, through OpenRouter, no temperature. Total cost
about $0.05. No call failed.

- `results.tsv`: one row per model and question. The `told` rows are the
  five runs of `2026-12-15-repeated`, scored again on the same day's
  keys, not asked again. `_min`, `_max` and `_sd` are over the per-run
  means. `per_target` is the lift on each target.
- `calls_t2_*.jsonl`: every T2 answer, as `runs/` keeps it.
  `blind_bench.py --rescore` scores them again.

The keys were rated by Claude Fable 5.2. 23 and 20 distinct T2 titles
are unrated and went to the pool.
