# Repeated bench, 2026-12-15

Six models asked the app's question through OpenRouter, five runs each
on all seven targets (two for `openai/gpt-6.3-astra`, the ceiling). No
temperature was sent. Each model also ran `vibe_sort.py` once. Total
cost about $1.9.

- `results.tsv`: one row per model. Lift is over each key's chance
  line. `_min`, `_max` and `_sd` are over the per-run means. The
  `vibe_` columns are the sort. `unrated_suggestions` counts the
  distinct titles the keys did not rate.
- `calls_rec_*.jsonl`: every recommendation call, as `runs/` keeps it:
  the suggestions as the model gave them, seconds, tokens and cost.
  `recommend_bench.py --rescore` scores them again.
- `calls_vibe_*.jsonl`: every sort call, with the order the model gave.

Times are through OpenRouter, with up to four calls in flight. The keys
were rated by Claude Fable 5.2.
