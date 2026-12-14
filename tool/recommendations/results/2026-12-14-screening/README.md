# Screening, 2026-12-14

Fifteen models, one run each, asked through OpenRouter. Total cost $2.03.

- `results.tsv`: the table, scored against the keys as they were before
  the suggested titles were rated. Provisional.
- `calls_rec_*.jsonl`: every recommendation call with the raw answer,
  seconds, tokens and cost. Enough to score the round again against
  better keys without paying for it.

Times are through OpenRouter under parallel load and say little about a
direct call. The keys were rated by Claude Fable 5.2, which is also one
of the models screened, so its own score is flattered.
