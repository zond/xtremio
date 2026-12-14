# Screening, 2026-12-14

Fifteen models, one run each of `recommend_bench.py` and `vibe_sort.py`,
asked through OpenRouter. Total cost $2.03.

- `results.tsv`, `results.json`: the table, scored against the keys as
  they were before the pool was rated. Provisional.
- `calls_*.jsonl`: every call, with the raw answer, seconds, tokens and
  cost.
- `rec_*.log`, `vibe_*.log`: each run's printed output. `*.402.log` are
  runs OpenRouter refused for credit while thirty ran at once; they were
  repeated one at a time.
- `unrated.tsv`: the 205 suggested titles that were in no key.
- `pool_ratings.json`: the `match` given to each row of `unrated.tsv`,
  by row index. Rated by Claude Fable 5.2, which is also one of the
  models screened, so its own score here is flattered.
- `screen_harness.py`, `screen_analyse.py`, `or_spend.py`: what ran it.
- `list_models.log`: OpenRouter's model list on the day, with prices.

Times are through OpenRouter under parallel load and say little about a
direct call.
