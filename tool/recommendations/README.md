# Which model should recommend films

The app shows a "More like this" row on a title, filled by a language
model. The app does not ask the model itself: the xtremio-xervice Firebase
function (`xtremio-xervice/functions/similar.js`) holds the owner's Gemini key,
asks once per title, and keeps that answer for everybody. This is how we
decide which model it asks, and with what question.

Nothing here runs in CI or in the app build. It reaches the internet, it
costs money at some providers, and it is run by hand when the question
comes up again, because the model catalogues move: a model can go *404, no
longer available to new users*, a parameter can become deprecated overnight,
and models appear and disappear from the paid tier without warning.

## Keys

The scripts read their keys from `tool/recommendations/.env`. Copy
`.env.example` to `.env` and fill in the keys you have. Git ignores
`.env`. A variable set in the shell wins over the file.

| variable | key | used for |
|---|---|---|
| `G_KEY` | Google AI Studio | `google:` models and `model_bench.py` |
| `A_KEY` | Anthropic | `anthropic:` models |
| `O_KEY` | OpenAI | `openai:` models |
| `M_KEY` | Mistral | `mistral:` models |
| `OR_KEY` | OpenRouter | `openrouter:` models |
| `TMDB` | TMDB read access token | the `real` check and `verify_gold.py` |

The scripts never print a key. Each key goes in a request header, never
in a URL. Error messages are cleaned of keys before they are shown
(`bench_env.describe`). Without `TMDB`, `recommend_bench.py` counts only
the titles a key holds towards `real`, and `verify_gold.py` checks only
the fields.

## Choosing the models

`python3 list_models.py` prints what each provider offers, for every
provider whose key is set. OpenRouter's list needs no key and is always
shown. Only OpenRouter's list carries prices. The others leave the price
columns empty.

```bash
python3 list_models.py --provider openrouter --max-output-price 1
```

`MODELS` names the models to run, as comma-separated `provider:model`
pairs. The providers are `google`, `anthropic`, `openai`, `mistral` and
`openrouter`. Models named on the command line win over `MODELS`.
Without either, the scripts run `google:gemini-3.1-flash-lite`, the
model the app's function asks. A model whose key is missing is skipped
with a one-line notice.

```bash
MODELS=google:gemini-3.1-flash-lite,openai:gpt-6.3-astra python3 vibe_sort.py
```

The bench sends no temperature, because the function sends none.
`TEMPERATURE=0.7` sends one, for an experiment. Gemini ignores it on
3.6 Flash and newer models.

## The answer keys

`keys/gold_*.json` holds 868 titles around seven target titles. Each title
is rated on one scale, **`match`**, a whole number from 0 to 10. It says
how good the title is to watch next for someone who loved the target.
What the title is like to sit through weighs most: pace, palette, humour,
loudness, how much it explains. Shared substance comes second.

* **10** is the nearest thing to watching the target again.
* **8-9** is a strong match in feel and in substance.
* **6-7** is a good recommendation with one clear difference.
* **4-5** is defensible. It shares something real, but it is a different
  experience.
* **2-3** is related on paper only.
* **0-1** is not a reasonable recommendation.

Feel and substance come apart constantly, and the scale is built for that.
*Ring* shares Avalon's composer and rates 3. Mann's own *Ali* rates 2 for
*Heat*. The series *Serial Experiments Lain* shares nobody with Avalon. It
rates 9 for how it plays and what it asks. A scale that rated the connection alone
would recommend the first two warmly and bury the third.

Until 2026-12 the keys used two scales instead. `grade` (0-3) rated the
connection and `tone` (0-2) rated the feel. They were dropped for two
reasons. The connection scale rewarded trivia: a film the target samples
was "essential" however little it felt like the target. And the app never
used the connection at all, since it asks for titles that feel alike.
Git history keeps the old ratings.

Four of the seven targets are obscure on purpose: *Avalon*, *The American
Astronaut*, *Wave Twisters* and *The Call of Cthulhu*. The other three are
controls. Every model scores well on the controls. The obscure four are
where models separate, and where one of them is no better than chance.

Each entry carries `what`, which says what the title is for a reader who
has not seen it. `why` gives the connection. `basis` names its kind:
director, crew, influence, mode, subject, form or lineage. `source` is a
URL for the factual claims. A series carries `"kind": "series"`.

`aka` holds other names the title answers to, as one string or a list. An
`aka` that ends in its own year, such as `Legion (2019)`, answers to that
year. That is how a series named by a later season's year is matched.
`"invented": true` marks a title a model made up. It stays in the key at
0 so the next model to make it up is charged for it, and it counts
against `real`. `"unverified": true` marks a title that neither Cinemeta
nor TMDB confirmed. No entry carries it today.

Two markers say where an entry came from. `"pooled": true` means a model
suggested it: see **Pooling** below. `"added": "2026-12"` means it was
added in December 2026. Without `pooled`, it was added by hand when the
keys moved to `match`. With `pooled`, it is one of the 192 suggestions
from the 2026-12-14 screening round. Either way its `source` is the
title's IMDb page, checked against Cinemeta, or its TMDB page where
Cinemeta did not find it. Entries with neither marker come from the
original research.

Two works can share a name, and the year keeps them apart. *Elephant*
(1989) and *Elephant* (2003) are both in the key for *The Seventh
Continent*. *Miami Vice* the 1984 series and the 2006 film are both in
the key for *Heat*. A suggestion matches an entry only within a year of
it. `titles.py` holds that matching, and the bench, the sort and the fold
all use it.

## The tests

**`recommend_bench.py` asks what the app asks**, and it is on the reader
to keep it that way: the prompt and the system instruction are the ones
in `xtremio-xervice/functions/similar.js`, word for word. Change the
function, change the script, re-measure, and say here what moved --
measuring one question while shipping another is how a table of numbers
quietly stops describing the app.

`ASK_FOR_ALSO_SERIES=0` asks the old film-only question instead, so the
cost of admitting series can be measured rather than argued about. The
app's *series* question is still unmeasured, and cannot be measured
against these keys: every one of the seven **targets** is a film. Some
answers in the keys are series. Pooling and the hand additions put them
there, and they are rated like anything else. It is the target that is
never a series.

**`recommend_bench.py`** is the honest one. It asks for ten titles and
scores the answer against the key. It reports several things, because
one number hides the failures that matter:

* `match`: how good the titles it found are, as their mean `match` / 10.
* scored: how many of the targets got a match score at all.
* in key: how much of the answer the key rates at all.
* real: how many of its titles exist, over everything it named.
* consistent: how much a model's own repeated runs agree.
* breadth: how many of the seven kinds of connection its answers span.
* speed and cost: the median and the slowest answer in seconds, and the
  cost of an answer where the provider reports one. Only OpenRouter does.

The match score is printed beside what drawing at random from that key
would get, and lift is the difference. The keys are not equally kind.
Drawing at random scores 0.50 around *The Seventh Continent* and 0.35
around *Wave Twisters*.

A target can go unscored. The model may fail to answer, or answer with
something that is not a list of titles, or name nothing the key rates.
Each case is printed under its own name: `no answer`, `malformed answer`,
`no rated titles`. An unrated title is unknown, not wrong, so it is never
scored as zero. But the summary line never shows a mean over fewer than
all the targets without saying so and naming the ones left out. Before
2026-12-15 such a target was dropped silently. A model that missed a
target entirely then scored better than one that half-hit it.

`real` covers every suggestion. A title the key holds is known to exist,
unless the entry is marked `invented`. The rest are looked up on TMDB. A
lookup that fails is counted as not checked. It used to count as existing.

Every call is written to `runs/`, one JSON line each: the target, the
model, the suggestions as the model gave them, the seconds, and the token
counts and cost where the provider gives them. Git ignores `runs/`. The
keys change when the pool is rated, and saved answers can be scored again
without asking anything:

```bash
python3 recommend_bench.py --rescore runs/recommend-20261215-101500.jsonl
```

**`vibe_sort.py`** is the fast one, two calls per target. Each call hands
over a list of films and asks which *feel* most like the target. Series
are left out, because the question asks about films.

The first list gives `pairs`. It holds up to eight right answers, films
rated `match` 8 or more. It holds up to eight decoys, films rated 3 or
less whose `basis` is a relatedness kind: subject, lineage, crew,
influence or director. The score is how often a right answer was placed
above a decoy. On the keys as of 2026-12-15, **answering by relatedness
scores 0.27 where chance is 0.50**. Knowing what is related does not
help. Only attending to what a film is like does.

The second list gives `order`. It holds twenty films drawn evenly from
the whole 0-10 range. The score is the rank correlation between the
model's order and the key's `match` values. 1 is the key's order, 0 is no
relation, and chance and relatedness both score 0.00. The key has ties,
so a faultless answer scores just under 1.

`order` exists because `pairs` stopped separating models. With four a
side, the model the app asks scored 0.97 and seven others scored 0.97 or
more. `pairs` only asks whether the best beat the worst. `order` also
asks about the middle, where a 7 has to go above a 5. `PER_TIER` and
`SPREAD` set the list sizes. Neither measure has been run on a model at
the new sizes yet.

**`model_bench.py`** -- the older sort, kept because it ranks every model a
Google key can reach and reports why the rest failed (gone, not in tier,
too slow, other API).

`verify_gold.py` checks that every title in a key exists with that year
on TMDB, and that every entry has a whole-number `match` from 0 to 10.
`fold_pool.py` merges rated suggestions back into the keys. Each one must
carry `match`, or nothing is written.

`tests/` holds offline tests for the matching, the scoring, the pool and
both lists. They reach no network and need no key:

```bash
python3 -m unittest discover -s tests
```

## Pooling, and why it is not optional

A model suggests ten films; some are not in the key. Scoring those as
misses would punish a model for knowing something the researchers did not,
so they are collected, rated by the same rubric, and folded back in.

This is not a nicety. Before folding, `ministral-8b` scored +0.01 relevance
lift on the old scale. After its own suggestions were rated and counted,
it scored **-0.22**, below chance. Its misses had simply been invisible. The same effect flatters any
model that has not been pooled yet, which is why a ranking must pool every
model *first* and only then compare.

It has a cost, stated plainly: the keys drift toward what models suggest,
since research never lists the wrong answers. Hence `"pooled": true` on
every such entry, so the research-only subset can always be recovered.

A run merges its unrated suggestions into `pool_unrated.json`. Each entry
is one title for one target, with every model that suggested it. Before
2026-12-15 each run replaced the file, so only the last run's suggestions
were ever rated.

The ratings are one person's, or one model's, and that is a bias of its
own. See the 2026-12-14 section for the case that matters now.

## What the app does with this

Nothing directly: the app holds no key and no model setting. The model is
chosen here and named in `xtremio-xervice/functions/similar.js`, and these
numbers are what that choice rests on.

## What was measured

### 2026-12-14, screening, one run each, provisional

Fifteen models, seven targets, one run each, all through OpenRouter. This
is the first measurement on `match`, and the first at the function's own
settings: no temperature, and the function's system instruction. It was
taken to choose which models deserve a full run. It does not rank them.

The left half is the round as it was scored on the day. The right half
is the same answers scored again on 2026-12-15, after the 192 suggestions
the round turned up were rated and folded into the keys. Lift is over
each key's own chance line. "Obscure" is the mean over the four obscure
targets. "Sort" is the old `pairs` list, four a side.

| model | obscure | all 7 | sort | in key | real | median | $ an answer | scored | | obscure | all 7 | in key | scored | real |
|---|---|---|---|---|---|---|---|---|---|---|---|---|---|---|
| `openai/gpt-6.3-astra` | +0.34 | +0.30 | 0.99 | 0.80 | 1.00 | 11.6 s | 0.0224 | 7 | | +0.33 | +0.29 | 1.00 | 7 | 1.00 |
| `anthropic/claude-fable-5.2` | +0.34 | +0.31 | 1.00 | 0.97 | 1.00 | 12.6 s | 0.0435 | 7 | | +0.35 | +0.33 | 1.00 | 7 | 1.00 |
| `google/gemini-4-carbon` | +0.33 | +0.29 | 0.99 | 0.84 | 1.00 | 37.4 s | 0.0508 | 7 | | +0.32 | +0.27 | 1.00 | 7 | 1.00 |
| `z-ai/glm-5.4` | +0.33 | +0.28 | 0.98 | 0.81 | 0.99 | 9.3 s | 0.0098 | 7 | | +0.30 | +0.26 | 1.00 | 7 | 1.00 |
| `deepseek/deepseek-v4-pro-0813` | +0.32 | +0.26 | 0.93 | 0.76 | 1.00 | 39.4 s | 0.0099 | 7 | | +0.29 | +0.24 | 1.00 | 7 | 1.00 |
| `qwen/qwen4-max` | +0.30 | +0.29 | 0.97 | 0.84 | 1.00 | 24.3 s | 0.0074 | 7 | | +0.29 | +0.27 | 1.00 | 7 | 1.00 |
| `google/gemini-3.8-flash` | +0.29 | +0.28 | 1.00 | 0.87 | 0.99 | 17.8 s | 0.0082 | 7 | | +0.29 | +0.28 | 1.00 | 7 | 1.00 |
| `openai/gpt-6-luna` | +0.29 | +0.28 | 0.94 | 0.89 | 1.00 | 7.4 s | 0.0006 | 7 | | +0.28 | +0.27 | 1.00 | 7 | 1.00 |
| `anthropic/claude-haiku-5.5` | +0.24 | +0.23 | 0.87 | 0.69 | 1.00 | 8.2 s | 0.0008 | 6 | | +0.05 | +0.10 | 1.00 | 7 | 1.00 |
| `google/gemini-3.5-flash-lite` | +0.22 | +0.24 | 0.87 | 0.84 | 0.95 | 2.0 s | 0.0013 | 6 | | +0.21 | +0.22 | 0.98 | 7 | 0.99 |
| `z-ai/glm-5.3-flash` | +0.21 | +0.17 | 0.97 | 0.67 | 0.98 | 9.9 s | 0.0004 | 7 | | +0.18 | +0.14 | 0.97 | 7 | 0.98 |
| `mistralai/mistral-large-4-0` | +0.15 | +0.16 | 0.94 | 0.57 | 1.00 | 55.4 s | 0.0116 | 7 | | +0.01 | +0.07 | 1.00 | 7 | 1.00 |
| `openai/gpt-oss-120b` | +0.14 | +0.12 | 0.83 | 0.52 | 1.00 | 6.5 s | 0.0005 | 6 | | +0.00 | +0.01 | 1.00 | 6 | 1.00 |
| `google/gemini-3.1-flash-lite` | +0.13 | +0.16 | 0.97 | 0.94 | 0.99 | 2.4 s | 0.0009 | 7 | | +0.14 | +0.16 | 0.99 | 7 | 0.99 |
| `google/gemma-4-31b-it` | +0.00 | +0.07 | 0.91 | 0.56 | 0.96 | 3.8 s | 0.0001 | 6 | | -0.09 | -0.02 | 0.96 | 7 | 0.96 |

`google/gemini-3.1-flash-lite` is the model the app asks today.

Read with care:

* **It is one run.** One run cannot tell +0.29 from +0.33. The top eight
  are one group until repeats say otherwise.
* **The left half was scored before the pool was rated.** A suggestion
  nobody had rated counted for nothing, good or bad. The models with the
  least of their answer in the key moved most when it was rated: Haiku
  from +0.24 to +0.05 on the obscure four, Mistral from +0.15 to +0.01,
  `gpt-oss-120b` from +0.14 to +0.00. The top eight each moved 0.03 or
  less.
* **The left half hid whole targets.** Four models have a 6 under
  "scored". In two of those rows the model named nothing the key rated
  for one target, and the bench dropped the target from the mean without
  a word. That is fixed, and the right half scores them.
* **Haiku and Gemma mistook *Wave Twisters* for a disaster film.** Haiku
  answered with *Ice Twisters*, *Sharknado* and *Dante's Peak*. Gemma
  answered with *Twister*, *Armageddon* and *The Core*. On the day those
  titles were unrated, so the target vanished from both rows. They are
  rated 0 or 1 now. Haiku scores 0.00 on that target and Gemma 0.02,
  against 0.35 for chance.
* **Two answers were not a list.** `gemini-3.5-flash-lite` answered one
  target with a bare array, which the bench could not read then and can
  now. `gpt-oss-120b` answered one target with broken JSON. That one is
  the remaining 6.
* **The times are through OpenRouter, under parallel load.** Many
  requests ran at once on a small credit balance. Some were refused for
  that and run again. A direct key may answer faster. Time the finalists
  directly before reading the median column as what the app would see.
* **The keys were re-rated by one of the models screened.** In December
  2026 the keys were re-rated by Claude Fable 5.2, and the same model
  rated the 192 pooled suggestions. Claude Fable 5.2 is also a row in
  this table. Its lift and its in-key share are flattered by that: it is
  being marked by itself. Its row is not a fair comparison with the
  others, and neither half of the table changes that. Read it as an upper
  bound.
* **The sort column had stopped separating models.** Eight of fifteen
  scored 0.97 or more. The lists are longer now and a second measure was
  added. See `vibe_sort.py` above.

After the fold, three suggestions are left unrated. The rater did not
know two of them: *The Head of Medusa* (2023) and *Jeux de l'esprit*
(1974). TMDB has neither. The third, *Un Chien Andalou* (1929) for *The
Call of Cthulhu*, came out of the bare-array answer when it was read
again.

### 2026-09-22

Every number from here down was measured on the old `grade` and `tone`
scales, with the old vibe-sort lists. None of it has been re-measured on
`match` yet. It is kept as history until it is. The relevance column read
`grade` and the tone column read `tone`. Neither maps onto `match`, so do
not compare these numbers with a new run.

Six models, seven targets, on identical keys after pooling every one of
them. Lift is over that key's own chance line.

| model | relevance | tone | vibe sort | in key | real | slowest |
|---|---|---|---|---|---|---|
| `z-ai/glm-5.3-flash` | +0.27 | +0.33 | 0.74 | 0.75 | 0.97 | 153 s |
| `claude-sonnet-5` | +0.22 | +0.29 | 0.71 | 0.77 | 0.97 | 16 s |
| `gemini-3.5-flash-lite` | +0.20 | +0.23 | 0.64 | 0.74 | 0.83 | 2.4 s |
| `gemini-3.1-flash-lite` | +0.19 | +0.21 | 0.68 | 0.91 | 0.92 | 2.4 s |
| `claude-haiku-4.5` | +0.26 | +0.20 | 0.60 | 0.39 | 0.92 | 4.9 s |
| `ministral-8b` | -0.22 | -0.32 | 0.50 | 0.49 | 0.72 | 7.1 s |

Read with care:

* **The best recommender is unusable.** GLM leads both tests and takes two
  and a half minutes. A row nobody waits for is not a row.
* **A high score can rest on thin evidence.** Haiku's relevance lift is
  second best, and only 39% of its suggestions are in the keys at all --
  it is scored on two fifths of its answers. Its runs agree with each other
  a third of the time.
* **Mistral does not recommend films.** Below chance on both axes, 20
  invented titles in 71, and 73% of its suggestions begin with the word
  "The" -- including four consecutive "The Secret of..." titles for a
  wordless hip-hop cartoon. That is a decoding artefact wearing the shape
  of an answer.
* **Asking for feel is worth doing.** The same model asked for films that
  *feel* alike rather than films that are related scores 0.85 against 0.73
  on tone, and invents fewer films while it is at it.

On this evidence the model asked is `gemini-3.1-flash-lite`: within
0.06 of the best judgement available at any speed, the best coverage of
any model tested, the most self-consistent, and under three seconds.

### What admitting series cost, 2026-09-22 (later the same day)

The app now asks for films *and* series. `ASK_FOR_ALSO_SERIES` makes that a
switch, so the two questions can be put to the same model with the same
key, for comparison:

| `gemini-3.1-flash-lite` | series admitted | film-only |
|---|---|---|
| relevance lift | +0.18 | +0.16 |
| tone lift | +0.18 | +0.13 |
| in key | 0.95 | 0.94 |
| real | 0.90 | 1.00 |
| consistent | 0.59 | 0.50 |
| breadth | 0.53 | 0.56 |
| slowest | 2.9 s | 3.2 s |

A second round of pooling (12 more rated, one of them a 0) took the
series-admitted column to **+0.18 relevance, +0.14 tone, coverage 0.96,
real 1.00**, with 8 suggestions left unrated. The lift did not move; the
coverage did, which is the only thing a second round was ever going to
settle.

Taken *after* the 33 suggestions both columns turned up were rated and
folded in, and after the matching below was fixed. Coverage went from
0.87 to 0.95 between the provisional run and this one, so both columns
now rest on almost all of what the model said rather than seven eighths
of it.

**The two are indistinguishable**, and that is the finding. One run each is
nowhere near enough to call +0.17 better than +0.15 -- a single run is not
reliable evidence, which is why the table above uses repeats and a paired
sign test, and this one is only a check that nothing collapsed. Nothing
collapsed.

Three cautions, none of them about series:

* **13 suggestions are still unrated** and left out of the scoring, which
  flatters a model that wanders, and it never reaches zero: a new run turns
  up new titles. It is the *size* of the unrated remainder that decides how
  much a number can be trusted.
* **The film-only column is below this README's own row for the same
  model on the same question** (+0.15 against +0.19). Either run-to-run
  noise, or `gemini-3.1-flash-lite` has moved behind a stable name. The
  second is the reason the model is named in one place
  (`xtremio-xervice/functions/similar.js`) and every failure is classified
  rather than fatal.
* **`The Call of Cthulhu` is below chance on tone** (0.36 against 0.41),
  consistently. The model hears "Lovecraft" and misses "silent, 47 minutes,
  1920s pastiche". The obscure targets are where this model fails, and
  admitting series does not change that either way.

Five invariants these scripts hold now, each guarding a failure that would
otherwise pass as a real result:

* `recommend_bench.py` and `vibe_sort.py` glob `gold_*.json` from `keys/`;
  zero keys found is an error, not `0 answer keys` followed by "answered
  nothing" per model, which reads like a real result.
* `exists_on_tmdb` searches `/search/tv` as well as `/search/movie`, since
  the question now allows series and a movie-only search would score every
  correct series as an invented title.
* **`titles.py` indexes every spelling of a title** -- the title, each
  `aka`, the part before a colon, and the part before a trailing
  `or (...)` -- so a model naming a film a key already rates is never
  scored as naming something unrated (unfolded accents, an unindexed
  `aka`, or an exact-match subtitle check caused this in about 9% of
  entries).
* **A title keeps its digits.** Until 2026-12-15 every year-shaped number
  was stripped from a title, so *2046* was indexed under an empty name
  and *Blade Runner 2049* as *Blade Runner*. Only a year at the end is
  the year now.
* **An entry's own title is indexed before any alias**, across the whole
  key, so the part before another entry's colon can never take its place.
* **`fold_pool.py` dedupes on every spelling too**, so a rated suggestion
  under a variant name is never appended beside the entry it duplicates and
  counted twice.
* **The chance line counts each entry once**, however many spellings
  index it. Before 2026-12 an entry with an `aka` and a subtitle counted
  three times.
* **A target with no score is named**, and a mean over fewer than all
  the targets says so.
* **A failed TMDB lookup is "not checked"**, not "exists".
* **A run adds to the pool**; it does not replace it.
* **An answer that is not a list of titles is a `malformed answer`** for
  that target, not a crash, and a bare array is read as the list.

## Still open

* **Only the screening round has been measured on `match`**, and it is
  one run each. The 2026-09 tables were taken on the old scales. The
  model choice still rests on them until a repeated run replaces them.
* **The bench asks as the app does.** Since 2026-12-14 it sends no
  sampling parameters, and Gemini gets the function's `responseSchema`.
  The 2026-09 tables were taken at temperature 0.7. The vibe sort was
  taken at 0.3. The Claude models named `-5` got none.
* **The longer sort lists and the `order` measure have not been run on
  any model.** Only their baselines are measured.
* **One rater rated everything.** A second rater on a sample would say
  how much of a row is the rater's taste. The rater is also one of the
  models screened.
* The **series question** has never been measured. Every target is a film,
  and rating a key for a series target is the work that would fix it.
* 3 suggestions are left in the unrated pool (`pool_unrated.json`, which
  is not committed) after the 2026-12-15 fold; a new run adds to it.
* The series table above is **one run per column**. A claim that one question or
  one model beats another needs the repeats and the paired sign test that
  `model_bench.py` does, not this.
