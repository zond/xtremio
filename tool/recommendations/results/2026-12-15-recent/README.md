# Films the models do not know, 2026-12-15

`KEYS_DIR=keys_recent blind_bench.py` at `LEVELS=T0,T2,T2L,T3`: the app's
question about six films from 2026, by name, with nothing after it (T0),
then with the TMDB facts (T2), the principals' earlier films (T2L) and
the key's card (T3). Three runs each for `gpt-6-luna` and
`gemini-3.1-flash-lite`, one run of `gpt-6.3-astra` at T0 and T2L, all
through OpenRouter with no temperature. Total cost $0.35. No call failed.

- `results.tsv`: one row per model, level and group of films ("all six",
  "unknown to both", "unknown to flash-lite only"). `run_min` and
  `run_max` are over the per-run means. `in_key` is the share of the
  answer the keys rate. `known_at_t0` counts the answers whose knowledge
  probe named the director with a premise. `per_film` is the lift on
  each film.
- `calls_recent_*.jsonl`: every answer, as `runs/` keeps it, with the T0
  knowledge probe under `knowledge`. `KEYS_DIR=keys_recent blind_bench.py
  --rescore` scores them again once the pool is rated.

The keys were built by Claude Fable 5.2 from reading, and had never met a
model's suggestions. The 256 titles they did not hold were rated on
2026-12-15 by the same rater and folded into `keys_recent/`, and
`results.tsv` is the saved answers scored against the keys after that.
Its lift is measured from each key's chance line as it stands now, which
the folding lowered.
