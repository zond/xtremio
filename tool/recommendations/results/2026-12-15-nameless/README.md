# Nameless blind descriptions, 2026-12-15

`blind_bench.py` at the levels N1 to N4 (see the main README), three runs
for `gpt-6-luna` and `gemini-3.1-flash-lite`, one run of N2 and N4 for
`gpt-6.3-astra`. Total cost about $0.53, the rewrites included.

- `results.tsv`: one row per model and level. Rows with `source` =
  `2026-12-15-blind` are the saved told, L1 and L2 numbers, copied, not
  run again. `ans_`, `rec_` and `notrec_` are per-answer lifts over all
  answers, over those whose recognition call named the film, and over
  those whose call did not, with their answer and film counts.
  `unrated_new_to_pool` counts titles no earlier run had pooled.
- `calls_blind_*.jsonl`: every answer and its recognition call. OpenRouter
  refused 31 Luna answers and 36 Luna recognition calls (HTTP 429, the
  new-account rate limit). They were asked again with `--again`, and the
  Luna file holds the final set only.
- `descriptions.json`: the N1 to N4 text each model was shown, and each
  rewrite's text before and after, the share of words it kept, and the
  keywords dropped.

The keys were rated by Claude Fable 5.2. The rewriter was `gpt-6-luna`,
which is also one of the readers.
