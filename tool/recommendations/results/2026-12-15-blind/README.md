# Blind title and knowledge edge, 2026-12-15

`blind_bench.py` asked the app's question about "this film", after a
TMDB description at three levels, and checked in a separate call
whether the model could name the film. `knowledge_edge.py` asked for the
director of 46 films released from January 2025 to November 2026. Total
cost about $0.6.

- `results.tsv`: rows with `table` = `blind` are one model at one level.
  `told` is the same model's title-told run from the repeated bench.
  `rec_` and `notrec_` split the answers by whether the recognition call
  named the film. Rows with `table` = `knowledge` are one model in one
  release quarter, using the `know_` columns.
- `calls_blind_*.jsonl`: every blind call. `itself` holds the
  suggestions that were the film itself, dropped before scoring.
  `recognition` is the separate call's answer.
- `calls_knowledge.jsonl`: every knowledge call. Seven `gpt-6-luna`
  calls were refused (HTTP 429) and asked again. Both attempts are here.

The keys were rated by Claude Fable 5.2. The samples are small.
