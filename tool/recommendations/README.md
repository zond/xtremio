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
(`bench_env.describe`). Without `TMDB`, `recommend_bench.py` skips the
`real` check and `verify_gold.py` checks only the fields.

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

`keys/gold_*.json` holds 676 titles around seven target titles. Each title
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

Two markers say where an entry came from. `"pooled": true` means a model
suggested it: see **Pooling** below. `"added": "2026-12"` means it was
added by hand when the keys moved to `match`. Its `source` is the title's
IMDb page, checked against Cinemeta. Entries with neither marker come from
the original research.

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
scores the answer against the key. It reports five things, because one
number hides the failures that matter:

* `match`: how good the titles it found are, as their mean `match` / 10.
* in key: how much of the answer the key rates at all.
* real: how many are titles that exist at all.
* consistent: how much a model's own repeated runs agree.
* breadth: how many of the seven kinds of connection its answers span.

The match score is printed beside what drawing at random from that key
would get, and lift is the difference. The keys are not equally kind.
Drawing at random scores 0.52 around *The Seventh Continent* and 0.42
around *Wave Twisters*.

**`vibe_sort.py`** is the fast one, about a second per target. It hands
over a list of films and asks which *feel* most like the target. The list
holds up to four right answers, films rated `match` 8 or more. It holds
up to four decoys, films rated 3 or less whose `basis` is a relatedness
kind: subject, lineage, crew, influence or director. Series are left out,
because the question asks about films. The script computes both baselines
from the lists it builds. On the keys as of 2026-12, **answering by
relatedness scores 0.21 where chance is 0.50**. Knowing what is related
does not help. Only attending to what a film is like does.

**`model_bench.py`** -- the older sort, kept because it ranks every model a
Google key can reach and reports why the rest failed (gone, not in tier,
too slow, other API).

`verify_gold.py` checks that every title in a key exists with that year
on TMDB, and that every entry has a whole-number `match` from 0 to 10.
`fold_pool.py` merges rated suggestions back into the keys. Each one must
carry `match`, or nothing is written.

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

## What the app does with this

Nothing directly: the app holds no key and no model setting. The model is
chosen here and named in `xtremio-xervice/functions/similar.js`, and these
numbers are what that choice rests on.

## What was measured, 2026-09-22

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

## What admitting series cost, 2026-09-22 (later the same day)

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
* **`norm()` indexes every spelling of a title** -- the title, `aka`, the
  part before a colon, and the part before a trailing `or (...)` -- so a
  model naming a film a key already rates is never scored as naming
  something unrated (unfolded accents, an unindexed `aka`, or an exact-match
  subtitle check caused this in about 9% of entries).
* **`fold_pool.py` dedupes on every spelling too**, so a rated suggestion
  under a variant name is never appended beside the entry it duplicates and
  counted twice.
* **The chance line counts each entry once**, however many spellings
  index it. Before 2026-12 an entry with an `aka` and a subtitle counted
  three times.

## Still open

* **Nothing has been measured on `match` yet.** Every table above was
  taken on the old scales. The model choice rests on them until a new run
  replaces them.
* **The bench now asks as the app does.** Since 2026-12-14 it sends no
  sampling parameters, and Gemini gets the function's `responseSchema`.
  The tables above were taken at temperature 0.7. The vibe sort was
  taken at 0.3. The Claude models named `-5` got none. The next run is
  the first at the function's settings.
* The **series question** has never been measured. Every target is a film,
  and rating a key for a series target is the work that would fix it.
* 8 suggestions are left in the unrated pool (`pool_unrated.json`, which
  is not committed) after the second fold; a new run adds to it.
* The table above is **one run per column**. A claim that one question or
  one model beats another needs the repeats and the paired sign test that
  `model_bench.py` does, not this.
