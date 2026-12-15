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

`keys/gold_*.json` holds 869 titles around seven target titles. Each title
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
URL for the factual claims, or the word `judgement` where no page was
cited and the entry rests on the rater's judgement. A series carries
`"kind": "series"`.

`aka` holds other names the title answers to, as one string or a list. An
`aka` that ends in its own year, such as `Legion (2019)`, answers to that
year. That is how a series named by a later season's year is matched.
`"invented": true` marks a title a model made up. It stays in the key at
0 so the next model to make it up is charged for it, and it counts
against `real`. `"unverified": true` marks a title that neither Cinemeta
nor TMDB confirmed. No entry carries it today.

Two markers say where an entry came from. `"pooled": true` means a model
suggested it: see **Pooling** below. `"added": "2026-12"` means it was
added in December 2026. As of 2026-12-15 the keys hold these groups:

| markers | entries | where it came from | `source` |
|---|---|---|---|
| neither | 413 | the original research | a URL for 229, `judgement` for 184 |
| `added` only | 108 | added by hand when the keys moved to `match` | the IMDb page |
| `pooled` and `added` | 193 | the 192 suggestions of the 2026-12-14 screening, and *Un Chien Andalou*, rated on 2026-12-15 | the IMDb page for 187, the TMDB page for 6 |
| `pooled` only | 155 | the pooling rounds of 2026-09 | `judgement` for 109, a URL for 46 |

An IMDb page was checked against Cinemeta. A TMDB page is there because
Cinemeta did not find the title.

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

A suggestion that is the target itself is dropped before scoring and
counted under `itself`. The question says not to name it, and models
sometimes do. Before 2026-12-15 it was scored as a title the key does
not hold and went to the pool. No told run of the repeated bench named
its own target, so no number in the tables below moves.

Every call is written to `runs/`, one JSON line each: the target, the
model, the suggestions as the model gave them, the seconds, and the token
counts and cost where the provider gives them. The file is named for the
script, the UTC time, the process id and six random hex digits, so two
runs started in the same second write two files. Git ignores `runs/`. The
keys change when the pool is rated, and saved answers can be scored again
without asking anything. A saved answer that named the target is cleaned
when it is scored:

```bash
python3 recommend_bench.py --rescore runs/recommend-20261215-101500-4242-a1b2c3.jsonl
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
`SPREAD` set the list sizes. Both were first run on models on
2026-12-15.

**`blind_bench.py`** asks the bench's question about a film the model is
not named. A film released after a model's training cannot be known by
name, so the question gets a description from TMDB instead, at three
levels. L1 is the overview. L2 adds the year, genres, runtime, original
language, country, director, writers, six leading cast and TMDB's
keywords. L3 adds up to five review excerpts of about 600 characters,
longest reviews first. The film's own title and its obvious variants are
replaced by "this film" in every text. The question is then the app's
own, about "this film":

```
This is a film you may not know: it may have been released after your
training. Here is what is known about it.

<the description>

Name 10 films or television series to watch next for someone who loved
this film. Prefer films that *feel* like it -- the same register, pace
and texture -- over films that merely share its premise. Answer JSON
only: {"titles":[...]}. Real, released titles only; do not include the
film itself.
```

A second call, which shares nothing with the first, gives the same
description and asks which film it is. The run record says whether the
model named it. Every score is given three ways: over all answers, over
those whose recognition call did not name the film, and over those whose
call did, each with its count of answers and films. A suggestion that is
the film itself is dropped before scoring and counted.

L2 names the director and the cast, and with them every model named
every film. `LEVELS=N1,N2,N3,N4` asks four nameless levels instead:

* **N1** is L2 without the director, the writers and the cast. A cheap
  model (`REWRITER`, by default `openrouter:openai/gpt-6-luna`) rewrites
  the overview. It replaces every personal name, character name, company
  and place-specific proper noun with a neutral role ("a detective", "a
  city"), and is told to change nothing else. It also names the keywords
  that name the film, a franchise, a person or a source work, and those
  are dropped. So is a keyword with the title in it or a credited
  person's surname in it (*lovecraftian*).
* **N2** is N1 and one line per principal: each director, and each
  screenwriter who is not a director. The line names up to four of that
  person's earlier films, from TMDB's person credits, released before the
  target and most voted first: "From the director of: ...". A principal
  with none gets "A first feature." A source author (TMDB's "Novel",
  "Short Story") is not a principal.
* **N3** is N1 and what the English Wikipedia article says about the
  film's style, themes, background, production, reception and awards. The
  plot, the cast and the title's meaning are left out. The sections are
  cut to about 1,500 characters in all and scrubbed by the same model.
  The article is found through TMDB's Wikidata id, and asked for through
  the MediaWiki API with a User-Agent that names the script and nobody.
  Without an article or those sections, N3 is N1 and the output says so.
* **N4** is N2 and N3 together.

The rewriter is asked once per target and text. Its answer is cached
under the hash of the question, so every run shows the same words. The
credited names in the question are sorted, or each run would ask again.
`--describe` prints what share of the words each rewrite kept, any
credited name or initials left in it, and the capitalised words it kept,
for checking by eye.

TMDB's and Wikipedia's answers and the rewrites are cached in `cache/`,
which git ignores, so a rerun asks none of them again. `python3
blind_bench.py --describe [out.json]` prints every description at
`LEVELS` without asking a model, and writes them to `out.json` if named.
A nameless level needs the rewriter's key even then, the first time.
`--again runs/blind-....jsonl` asks only the calls that failed (an HTTP
429, say) again: a failed answer whole, a failed recognition call alone.
It writes the whole set to a new file. A failed recognition call counts
among all answers and in neither split.

`LEVELS=T2` asks the other way round: the app's question about the
film by name, word for word, followed by "What is known about it:" and
the L2 description with the title left in. It has no recognition call,
since the model is told. It measures whether sending the facts with the
title would help the app. With more than one run, the table also gives
the lowest and highest per-run mean and their standard deviation.

Three more told levels go with it. `T0` is the app's question alone,
with a separate call that asks who directed the film and what it is
about, so each answer is marked known or not known. `T2L` adds up to
four earlier films of each director and writer, as N2 does. `T3` adds
the key's `card` under "What viewers and critics say it is like:".
Three more told levels send the facts in other ways. `T2a` puts one
sentence between the question and the facts: "If you know this film,
answer from what you know of it and ignore the notes below. If you do
not, use them." `T2b` is T2 without the overview. `T2c` is T2a, and
asks the answer to start with `"knows": true|false`, whether the model
knows the film itself. The answer's `knows` is kept, and the T0
knowledge probe is asked beside it.

`FACTS=` says where T2, T2a and T2c get their facts. TMDB's API terms
forbid using its content with an AI application, so these are the
sources production could use instead. Each gives the same labelled
lines where it has them:

* `tmdb`, the default, is L2.
* `C` is Stremio's Cinemeta entry for the film's IMDb id: its
  description as the Overview, then the year, genres, runtime, country,
  language, director, writers, cast (Cinemeta lists three) and awards.
* `W` is the lead of the English Wikipedia article, cut to about 900
  characters, as "Summary:". Then come these fields of the Wikidata item
  with that IMDb id (P345): year, genres, runtime, original language,
  country, director, screenwriters, the first six cast members, main
  subject and "based on".
* `CW` is C's lines, then Wikidata's for the fields Cinemeta lacks, then
  the Wikipedia lead.
* `S` is a web search. One call asks `SEARCHER` (by default
  `openai:gpt-6-luna`, with OpenAI's web search tool) to find the film by
  its title, year and IMDb id. It answers a fixed JSON brief: the kind of
  film, the premise, its tone as reviewers describe it, genres, director,
  writers, cast, country, language, runtime and the URLs used. It is told
  not to recommend anything. The brief becomes `Kind:`, `Premise:` and
  `Tone:` lines and W's fields. The URLs are not sent on. Each brief is
  cached in `cache/briefs/` under the question's hash. A
  `openrouter:` searcher uses OpenRouter's `web` plugin, and
  `SEARCH_ENGINE=exa` (or another engine) picks its engine. OpenAI
  reports no cost, so it is worked out from the usage at the listed
  prices plus $0.01 a search (`providers.TOKEN_PRICES`).
  `python3 blind_bench.py --briefs out.json <tmdb id> ...` makes briefs
  and asks nothing else.

The IMDb id comes from the TMDB record cached for the key's film. That
is an id, and nothing TMDB wrote reaches the question. A source with
nothing for a film leaves the question as T0's, and the notes say so.
Any other level with `FACTS` set stops the script, because it would
send TMDB's text. Every record names its `facts`, and the table gives
each source its own row (`T2a/CW`). The Wikimedia calls are spaced a
second apart, and a 429 waits as told and asks again.

`KEYS_DIR=keys_recent` runs against another directory of keys. A key
with a `tmdb` id is described from that film, without a search, and the
unrated titles go to that directory's own pool,
`pool_unrated_recent.json`. `PAUSE=2` spaces the calls for OpenRouter's
limit.

**`knowledge_edge.py`** asks where a model's knowledge of films ends. It
takes the most voted films on TMDB for each month from January 2025 to
November 2026, two a month. Each model gets the title and year only, and
is asked for the director and a one-sentence premise, with "unknown"
allowed. The director is scored against TMDB's credits by code. A call
that fails is counted apart, never as wrong, and `--again` asks only the
calls that failed.

**`unknown_screen.py`** looks for films a model does not know, so that a
blind test can use them. It asks for no recommendations. The candidates
are films released from January to November 2026 with at least 40
votes on TMDB and an overview. Per quarter it takes the 25 most voted,
and 25 from the band of 40 to 300 votes, best rated first. Each model
gets three separate probes per film. The first gives the title and year
and asks for the director and a one-sentence premise, as
`knowledge_edge.py` does. The second gives the L2 description without
the title and asks which film it is. The third does the same with the
nameless N1 description. Each film is then one of:

* KNOWN: the director is right from the title, with a premise.
* ANNOUNCED: the director is right, and the premise says nothing is
  known ("plot details have not been announced").
* DESCRIBED: the director is unknown or wrong, and a description named
  the film.
* UNKNOWN: the director is unknown or wrong, and neither description
  named the film.
* FAILED: a probe failed or could not be read. `--again` asks it again.

`--prepare` fetches TMDB and rewrites the overviews and asks no model
but the rewriter. `--report runs/unknown-....jsonl [out.tsv]` prints the
counts by release month and the films unknown to every model and to
`gemini-3.1-flash-lite` only, and writes those to `out.tsv`.

**`coverage.py`** counts what W has for the 200 films the screen
took, and asks no model. For each it finds the Wikidata item by IMDb id,
reads all its sitelinks and the English lead, and writes one row:
item, article, lead length, whether W would send a lead of 300
characters with a genre and a director, and the other-language
Wikipedias. `python3 coverage.py results/2026-12-15-unknown/unknown_films.tsv
out.tsv` also splits the films unknown to the models.

**`model_bench.py`** -- the older sort, kept because it ranks every model a
Google key can reach and reports why the rest failed (gone, not in tier,
too slow, other API).

`verify_gold.py` checks that every title in a key exists with that year
on TMDB, and that every entry has a whole-number `match` from 0 to 10. It
takes one key or several. With none it prints how to call it.
`fold_pool.py` merges rated suggestions back into the keys. Each one must
carry `match`, or nothing is written.

`tests/` holds offline tests for the matching, the scoring, the pool and
its lock, the run files, both lists, the blind descriptions and their
scrubbing, the nameless levels, the told levels, the fact sources, the search briefs, the coverage count, the keys
directory, the knowledge edge and the unknown-film screen. They reach no network and need no key:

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
were ever rated. The merge holds a lock on `pool_unrated.json.lock` from
its read to its write, so runs side by side cannot lose each other's
suggestions.

The ratings are one person's, or one model's, and that is a bias of its
own. See the 2026-12-14 section for the case that matters now.

## What the app does with this

Nothing directly: the app holds no key and no model setting. The model is
chosen here and named in `xtremio-xervice/functions/similar.js`, and these
numbers are what that choice rests on.

## What was measured

### 2026-12-15, how often Wikipedia has the facts, and a web search when it does not

The round below found that W, the Wikipedia lead and the Wikidata
fields, gives a film the model does not know the whole gain of TMDB's
facts. All 13 films it was tried on have an article. This round asks
two things. How many recent films have one? And for those without,
can a web search write the facts instead, and at what price?

The raw data is in `results/2026-12-15-coverage/`. The round cost
$0.42.

**How many recent films W can describe.** `coverage.py` looked up the
200 films of 2026 that `unknown_screen.py` screened. It asked no model.
For each film it took the IMDb id from the cached TMDB record, found
the Wikidata item with that id, read all its sitelinks, and read the
English lead. "W full" means W would send a lead of at least 300
characters, a genre and a director. The lead lengths are over the films
with an article, in characters, before W cuts them at about 900.

| films | n | Wikidata item | English article | lead q1 / median / q3 | W full | other languages only |
|---|---|---|---|---|---|---|
| all | 200 | 94% | 83% | 527 / 708 / 1,298 | 68% | 6% |
| the 100 most voted | 100 | 100% | 97% | 599 / 807 / 1,406 | 93% | 3% |
| the 100 small (40-300 votes) | 100 | 87% | 69% | 423 / 587 / 952 | 42% | 8% |
| Q1 | 50 | 92% | 82% | 564 / 683 / 996 | 62% | 4% |
| Q2 | 50 | 94% | 82% | 500 / 855 / 1,443 | 68% | 6% |
| Q3 | 50 | 94% | 86% | 444 / 625 / 1,288 | 68% | 6% |
| Q4 (Oct-Nov) | 50 | 94% | 82% | 564 / 727 / 1,323 | 72% | 6% |
| unknown to both models | 43 | 86% | 70% | 422 / 576 / 844 | 51% | 12% |
| unknown to Flash-lite only | 65 | 94% | 83% | 547 / 702 / 1,041 | 63% | 3% |

The 12 films with an article only in other languages have them in
French (3), Catalan, German, Spanish, Russian and Ukrainian (2 each),
and Persian, Galician, Armenian, Italian, Kazakh, Dutch and Swedish (1
each). A film can have several.

13 films have no Wikidata item with their IMDb id, so W has nothing at
all. All are small films: *BTS The Comeback Live: Arirang*, *Milky
Subway: The Galactic Limited Express*, *Familia a la deriva*, *The Truth
and Tragedy of Moriah Wilson*, *Apple Music Live: Lady Gaga Mayhem
Requiem*, *A Gorilla Story: Told by David Attenborough*, *Jamie Vardy*,
*Until the End of the World*, *Crazy Magical Mexico*, *Zip Wire*,
*Schumacher '94*, *Surviving Hurricane Otis* and *Wolves Up Close with
Bertie Gregory*. Ten more have an item and no article in any language.
W sends only Wikidata's fields for those. They are *Stray Kids: The
dominATE Experience*, *¿Quieres ser mi novia?*, *Un hombre por semana*,
*A Neighborhood Family*, *S4: The Bob Lazar Story*, *Finding Harry*,
*Infiltrate*, *Rammstein: Live in Mexico City*, *12 Days of Snoopy* and
*Holiday Ever After*. Most of the 23 are concert films, documentaries
and streaming comedies.

What this supports:

* **The release date does not matter.** Each quarter has an item for
  92 to 94% of its films and an article for 82 to 86%. October and
  November are no thinner than January.
* **Popularity does.** Every one of the 100 most voted films has an item,
  and 97 an article. Of the small 100, 87 have an item and 69 an
  article. Only 42 of the small films get a full W.
* **The films no model knows are thinner.** 30% of the 43 unknown to both
  models have no English article, and 14% have no item. These are the
  films the facts are for.
* **An article is usually enough, and Wikidata is the weak half.** 78%
  of all films have a lead of 300 characters or more, but only 68% are
  full. Of the 166 films with an article, 31 are not full. Most of those
  lack a director or a genre on Wikidata, though the lead often names
  them.
* **Other languages add little.** Only 6% of films have an article in
  another language and none in English. A lead in French or Kazakh would
  need translating or sending as it is.

**The search step, `FACTS=S`.** One call asks a model with a web search
tool to find the film by its title, its year and its IMDb id. It is told
to check that each page is about this film, to write only what the pages
say, and not to recommend or compare other films. It answers a fixed JSON
shape: what kind of film it is, the premise in two sentences, its tone
and register in one sentence "as reviewers describe it", the genres,
director, writers, up to six cast, country, language, runtime, and the
URLs it used. The brief becomes labelled lines (`Kind:`, `Premise:`,
`Tone:`, then the same fields as W). The URLs are not sent on. The
ordinary model then gets T2a's question with those lines as the facts,
without search. The brief is cached in `cache/briefs/`, so a film is
searched once.

What the documentation says, read on 2026-12-15:

* **OpenAI.** The Responses API takes `tools: [{"type": "web_search"}]`.
  `tool_choice: "required"` makes the model search, `max_tool_calls` caps
  it (4 here), and `include: ["web_search_call.action.sources"]` lists
  every URL read. The guide's examples use larger models and do not
  mention Luna. `gpt-6-luna` accepted the tool. The pricing page charges "$10.00 / 1k calls
  + Search content tokens billed at model rates". Luna is $0.10 per
  million input tokens and $0.50 per million output. OpenAI reports no
  cost, so the lab works it out from the usage.
* **OpenRouter.** The `web` plugin (or a `:online` model suffix) adds
  search to any model. For an OpenAI model the default engine is the
  provider's own, at the provider's price. The `exa` engine is $0.007 a
  request with up to 10 results. `parallel` and `perplexity` are $0.001
  to $0.005. OpenRouter's `usage.cost` includes the search: the native
  probe reported $0.0337 where OpenAI's own was worked out at $0.0334.

The briefs used `openai:gpt-6-luna` directly (`SEARCHER`). 16 briefs
cost $0.0223 each on average, from $0.011 to $0.033. Nearly all of it
is the search fee: each brief made 1 to 3 searches, 2 at the median.
The tokens came to about $0.002 a brief, around 21,600 input and 900
output. A brief took 11 seconds at the median and 19 at the most.
OpenRouter's `exa` engine wrote a comparable brief of *The Last House*
for $0.0077 in 8 seconds. Its premise was TMDB's overview almost word
for word.

T2a with S's facts, three runs each, against the saved answers. Lift
over chance, then the lowest and highest per-run lift, then the share of
the answer the keys rate.

| `gpt-6-luna` | T0 | TMDB | W | S |
|---|---|---|---|---|
| recent, known (3) | +0.27 (0.26-0.29), 1.00 | +0.25 (0.25-0.26), 0.97 | +0.28 (0.25-0.30), 0.96 | +0.26 (0.25-0.26), 0.96 |
| recent, not known (3) | -0.28, 1.00 | +0.27 (0.25-0.29), 0.93 | +0.28 (0.27-0.29), 0.94 | +0.26 (0.24-0.28), 0.93 |
| *Obsession* | +0.20 (0.18-0.23), 1.00 | +0.13 (0.11-0.15), 0.97 | +0.20 (0.15-0.23), 1.00 | +0.17 (0.16-0.19), 0.97 |

| `gemini-3.1-flash-lite` | T0 | TMDB | W | S |
|---|---|---|---|---|
| recent, all six not known | -0.26 (-0.27 to -0.25), 1.00 | +0.21 (0.20-0.22), 0.94 | +0.21 (0.21-0.22), 0.87 | +0.18 (0.16-0.20), 0.86 |
| unknown to both (3) | -0.28 (-0.30 to -0.28), 1.00 | +0.27 (0.26-0.29), 0.92 | +0.28 (0.26-0.30), 0.88 | +0.24 (0.23-0.27), 0.82 |
| *Obsession* | -0.32 (-0.33 to -0.29), 1.00 | +0.07 (0.02-0.16), 0.93 | +0.14 (0.07-0.17), 0.80 | +0.05 (-0.02 to 0.17), 0.90 |

As mean ratings, out of 10: Luna on the films it does not know scores
5.9 with S, 6.1 with W and 0.5 told the title alone. Flash-lite on the
films neither knows scores 5.8 with S and 6.1 with W.

By film, Luna's S against W: *The Devil's Mouth* +0.38 against +0.40,
*The Last House* +0.14 against +0.21, *You Can See Everything* +0.25
against +0.23, *Disclosure Day* +0.34 against +0.32, *Send Help* +0.26
against +0.31.

The *Last House* brief shows where S loses. Its premise says
"inexplicable forces trap a family of four inside their home". That is
the distributor's synopsis, which TMDB's overview also follows. The
Wikipedia lead says the whole world is struck by a disaster, which is the
point. With S, Luna named *10 Cloverfield Lane* (7) and *The Mist* (6)
in every run, but also *The Lodge* (2) in every run. *Obsession* went the
same way: S's premise is the "hopeless romantic" and his "crush", so
*The One I Love* (5) and *Spring* (4) came back beside *May* (8) and
*Fresh* (8). The tone line ("pitch-black, satirical horror") did not pull
it back to where W does.

**Ten films with no English article.** Briefs only, nothing scored:
*Your Heart Will Be Broken* (Russian), *Mexicali*, *De Gaulle: Liberté*
(French), *Mexico 86* (Spanish), *40 Dates and 40 Nights*, *Apocalypse
Z: New World* (Spanish), *Therapy Done Right* (Argentine), *In Waves*
(French-Belgian animation), and two with no Wikidata item at all,
*Familia a la deriva* and *Surviving Hurricane Otis* (Mexican). Each was
read by eye, and its credits checked against the cached TMDB record
(read here, never sent):

* **Every brief is about the right film.** None of the 16 found a film of
  the same name. *Obsession*, a common title, came back as Curry Barker's
  film.
* **The facts check out.** The director matches TMDB on all 16. One is
  transliterated differently (*Michael* for *Mikhail* Vaynberg). The
  runtime is within two minutes on all 16. 14 of the 16 cast lists are
  in TMDB's credits whole or but for one name. The other two name the
  English voice cast of *In Waves* (Stephanie Hsu, Will Sharpe) and two
  actors of *Therapy Done Right*, and a web search confirmed both. The
  four single names missing from TMDB were not checked.
* **Small slips.** *Mexico 86* gives the country as the United States
  only; it is also Mexican. *The Last House* and *Therapy Done Right* say
  only "feature film" for the kind. *Obsession* leaves the language empty.
  *You Can See Everything* lists Amanda Seyfried and Christopher Abbott
  in the cast, as Wikidata and TMDB both do.
* **Every brief cites its pages.** 3 to 7 URLs each: IMDb, Rotten
  Tomatoes, the distributor or streamer, festival pages and reviews
  (Time Out, the Guardian, Screen Daily, FilmAffinity, Okko). The tone
  line reads as a fair summary of reviews, and where only one review
  exists it says "a reviewer".
* **No refusals, and no "not found".** Every call answered in the shape
  asked. None recommended a film.

Three in full, as the T2a model receives them:

```
Your Heart Will Be Broken (2026), tt38190257, Russian article only
Kind: Russian teen drama and romance film
Premise: A new student makes a deal with her school's top bully: he will pose as her boyfriend and protect her if she follows his every command. As their fake relationship turns real, outside forces threaten to separate them.
Tone: A reviewer describes it as a teen-targeted romantic melodrama whose awkward moments can work as guilty pleasure.
Year: 2026
Genres: Drama, Romance, Teen
Runtime: 134 minutes
Original language: Russian
Country: Russia
Director: Michael Vaynberg
Writers: Anna Dzheyn, Mariya Elisovetskaya, Marianna Kadrzhanova, Evgeniya Nazipova, Michael Vaynberg, Ulyana Zvereva
Cast: Veronika Zhuravleva, Daniel Vegas, Alya Mayer, Maksim Saprykin, Evgeniya Loza, Pavel Kuzmin
(sources: imdb.com x2, rottentomatoes.com, okko.tv review)

Surviving Hurricane Otis (2026), tt37961714, no Wikidata item
Kind: Mexican drama and disaster feature film
Premise: At sea off Acapulco, Wirpul and his half-brother Candi fight to survive when an unexpected storm becomes Category 5 Hurricane Otis. Their bond and courage become their hope amid the disaster.
Tone: A critic describes it as a disaster film that turns the hurricane into a harsh argument about who dies for whose property.
Year: 2026
Genres: Drama, Disaster, Survival
Runtime: 96 minutes
Original language: Spanish
Country: Mexico
Director: Jorge Michel Grau
Writers: Jose Leonor Alejandro, Jorge Michel Grau, Venancio Villalobos
Cast: Benny Emmanuel, Kristyan Ferrer, Mónica Del Carmen, Mónica Jiménez, Andrew Leland Rogers, Gonzalo Vega Jr.
(sources: imdb.com, netflix.com, rottentomatoes.com)

In Waves (2026), tt27672817, French and Dutch articles only
Kind: animated feature film
Premise: Shy teenager AJ meets Kristen, an avid surfer, and falls in love with her. As they share a passion for surfing, they face adversity together.
Tone: Reviewers describe it as an emotionally tender, idealistic story, with handsome animation and a delicate treatment of grief.
Year: 2026
Genres: Drama, Animation, Romance
Runtime: 90 minutes
Original language: French, English
Country: Belgium, France, Vietnam
Director: Phuong Mai Nguyen
Writers: Fanny Burdino, Samuel Doux, AJ Dungo
Cast: Stephanie Hsu, Will Sharpe, Lyna Khoudri, Rio Vega, Paul Kircher
(sources: imdb.com x2, rottentomatoes.com, netflix.com, theguardian.com, screendaily.com)
```

What this supports:

* **S works, and is a little below W.** In every group S is 0.02 to
  0.04 below W, except Flash-lite on *Obsession* (0.09 below). The run
  ranges overlap for Luna, and for Flash-lite on the three films neither
  knows. They do not overlap for Flash-lite over all six (0.16-0.20
  against 0.21-0.22). Luna on the films it does not know rates 5.9 with S
  against 6.1 with W and 0.5 told the title alone. Nearly all of the
  gain survives.
* **S is worse than W where the synopsis misleads.** The premise of a
  search brief follows the distributor's synopsis, which TMDB's overview
  also follows. Where that synopsis hides what the film is (*The Last
  House*, *Obsession*), S drifts as TMDB did. The Wikipedia lead is
  written after release and says what the film turned out to be. The
  tone line helps less than expected.
* **The briefs are accurate.** 16 of 16 found the right film. No fact
  checked was invented. The slips were an incomplete country and a
  vague "kind".
* **It is cheap enough as a fallback, not as the default.** $0.022 a
  brief at OpenAI's price, about 40 times a Luna answer, and 11
  seconds. Through OpenRouter's `exa` engine it is about $0.008.

Read with care:

* **The scored test is six films that all have an article.** S was never
  scored on a film where W has nothing, because no such film has a key.
  The ten no-article briefs were judged by reading only.
* **Fewer of the S answers are rated.** 0.82 to 0.97 of each is in the
  keys. The 35 unrated titles are in the pool, and the pool for these
  keys has mostly rated low, so S is more likely to fall than rise.
* **The search reads TMDB's text, indirectly.** The premise of *The Last
  House* is close to TMDB's overview, through the distributor's synopsis
  on IMDb and Netflix. The `exa` probe was closer still. A search brief
  is not proof against what TMDB's terms are about. Whether a paraphrase
  of a synopsis found on the web is covered by them is a question for a
  reader of the terms.
* **"No English article" is a proxy.** The tier test in production would
  be what W actually returns.

**What follows: the tiered design.** W first. A web search only when W
has too little. Which films reach the search tier depends on where the
line is drawn, so here are three, priced at $0.022 a brief (OpenAI's
tool) and $0.008 (OpenRouter `exa`). New titles in the app are not
these 200, so both the all-200 and the small-film shares are given.

| search when | all 200 | small 100 | per 1,000 new titles, at $0.022 | at $0.008 |
|---|---|---|---|---|
| no Wikidata item | 6% | 13% | $1.30-2.90 | $0.50-1.00 |
| no English article | 17% | 31% | $3.80-6.90 | $1.30-2.40 |
| W not full | 32% | 58% | $7.10-12.90 | $2.50-4.50 |

Each brief is made once per title and kept, like the answer. "No
English article" is the line this data supports. Below it W sends no
lead, only Wikidata's fields, and those are thin for these films. Above
it W beats S. On that line one new title in six reaches the search, one
in three among small films. Search costs $4 to $7 per 1,000 new titles
at OpenAI's price. The answers themselves cost about $0.5 per 1,000.
The search also adds about 11 seconds to the first ask for a title.

### 2026-12-15, facts from sources other than TMDB

Sending a film's facts with its title lifts the titles named for a film
the model does not know from about 0.5 out of 10 to about 6. Those
facts came from TMDB. TMDB's API terms forbid using its content with an
AI application, so production cannot send them to a model. This round
asks how much of the gain survives with facts from other sources.

`FACTS=` in `blind_bench.py` (see the tests section above) builds T2a's
facts three other ways:

* **C**: Stremio's Cinemeta entry for the film's IMDb id.
* **W**: the English Wikipedia lead, cut to about 900 characters, and
  the Wikidata item with that IMDb id.
* **CW**: C's lines, then Wikidata's for the fields Cinemeta lacks, then
  the Wikipedia lead.

The question is T2a's: the app's question, the fallback sentence, then
the facts. Luna and Flash-lite ran three times with each source, on the
seven older films and the six recent ones. T0 and TMDB are saved answers
scored again on today's keys, not asked again. TMDB means T2a with
TMDB's facts, from the round on three ways of sending the facts below.
The raw answers are in `results/2026-12-15-fact-sources/`. The round
cost $0.16, and no call failed.

**What the sources say about this use.** These are their own pages, read
on 2026-12-15. This is not a legal reading.

* **Wikipedia.** The Wikimedia Terms of Use put the text under CC BY-SA
  4.0, and the GFDL. They say "Reuse of content that we host is
  welcome" and "these licenses do allow commercial uses". Reuse must
  attribute the authors and grant the same freedom to derivative works.
  The terms do not mention AI or machine learning. The APIs bind the
  caller to the User-Agent policy. That policy asks for contact details
  in the User-Agent and says a generic one may be blocked. The lab sends
  a User-Agent with no contact details, as the brief asked, and was not
  blocked. Wikidata answered 429 to unspaced calls, so the calls are now
  a second apart.
* **Wikidata.** The structured data is CC0: "released into the public
  domain under Creative Commons Zero". The licensing page lists no
  restriction on commercial or AI use.
* **Cinemeta.** No terms for Cinemeta or its data were found. Stremio's
  general terms (`meta.stremio.net/tos`) do not name Cinemeta. They call
  the metadata catalogue "the Database" and say Stremio "is the sole
  owner of all intellectual property rights that subsist in the
  Database". They forbid "copying, or extracting information" from the
  platform "whether done mechanically or by automated means". Whether
  that covers the public addon endpoint, the page does not say.
* **Cinemeta passes on TMDB's text.** Every Cinemeta entry carries a
  `moviedb_id`. Its description is TMDB's overview word for word for
  *Wave Twisters*, *The Devil's Mouth* and *Obsession*. For *The Last
  House* and *You Can See Everything* it is a lightly edited copy (0.80
  and 0.88 similar). For the other eight films it is different text. So
  C and CW send TMDB's words for three of the six recent films.

**What each source had.** Cinemeta, a Wikidata item and an English
Wikipedia article exist for all 13 films. The thin places:

* Cinemeta lists three cast members, and no writers for *Wave Twisters*
  or *You Can See Everything*. It gives no language for any film but
  *Wave Twisters*. Three of the six recent films have no awards line.
* Wikidata has no runtime or writers for *The Devil's Mouth*. It has no
  writers for *You Can See Everything*, and no writers or cast for *The
  Call of Cthulhu* or *Wave Twisters*.
* **Wikidata's cast for *You Can See Everything* is wrong.** It names
  Amanda Seyfried and Christopher Abbott, who are not in this
  documentary. *The Last House*'s cast leaves out Greta Lee, its lead.
* Wikidata gives *Obsession* 2025, the year of its festival premiere.
  The key says 2026.
* The Wikipedia leads run from 250 characters (*Wave Twisters*) to the
  900 cap. The recent films' leads are 351 to 878 characters.

What each source sent for the three films no model knows. CW is C's
lines, then "Original language: English", then W's Summary, for all
three.

*The Last House*:

```
C:
Overview: A family of four is suddenly sealed inside their house with no way out and must work together to survive against both their dwindling resources and the mysterious, looming threat that is keeping them trapped.
Year: 2026
Genres: Action, Horror, Mystery
Runtime: 110 minutes
Country: United Kingdom, France, United States
Director: Louis Leterrier
Writers: Matthew Robinson
Cast: Greta Lee, Wagner Moura, Riley Chung

W:
Summary: The Last House is a 2026 American science fiction horror film directed by Louis Leterrier and written by Matthew Robinson. It stars Greta Lee and Wagner Moura. The film follows a family that finds themselves inexplicably sealed in their home, with the whole world being affected by a mysterious disaster, forcing them to learn to survive. The Last House was released on Netflix on August 7, 2026.
Year: 2026
Genres: science fiction film, horror film, science fiction horror film, thriller film
Runtime: 112 minutes
Original language: English
Country: United States
Director: Louis Leterrier
Writers: Matthew Robinson
Cast: Kingsley Ben-Adir, Wagner Moura, Sam Lerner, Arden Cho
```

*The Devil's Mouth*:

```
C:
Overview: A group of college friends' Thailand adventure turns deadly when they become trapped in submerged caves with a dangerous predator. As oxygen runs low, past conflicts emerge in their desperate fight for survival.
Year: 2026
Genres: Horror, Thriller
Runtime: 106 minutes
Country: United States
Director: Jeff Wadlow
Writers: Aja Gabel, Myung Joh Wesner, Jeff Wadlow
Cast: Kathryn Newton, Gavin Casalegno, Lana Condor

W:
Summary: The Devil's Mouth is a 2026 American survival thriller film directed by Jeff Wadlow. The film stars Kathryn Newton, Lana Condor, Gavin Casalegno, and Nico Hiraga. In the film, a group of friends exploring an underwater cave system fight for survival against a ravenous bull shark. The Devil's Mouth was released on Amazon Prime Video on July 29, 2026.
Year: 2026
Genres: survival film, thriller film
Original language: English
Country: United States
Director: Jeff Wadlow
Cast: Kathryn Newton, Lana Condor, Gavin Casalegno, Nico Hiraga, Tayme Thapthimthong
```

*You Can See Everything*:

```
C:
Overview: Thirty-four days before she's sent to prison, notorious Theranos founder Elizabeth Holmes invites a skeptical film crew to document her every move. What begins as an intimate portrait becomes a mind-bending three-year journey.
Year: 2026
Genres: Documentary, Biography
Runtime: 175 minutes
Country: United States
Director: Nathan Fielder, Lance Oppenheim
Cast: Billy Evans, Nathan Fielder, Elizabeth Holmes

W:
Summary: You Can See Everything is a 2026 American documentary film directed and produced by Nathan Fielder and Lance Oppenheim. It follows businesswoman Elizabeth Holmes and her partner, Billy Evans, in the days leading up to and during Holmes's 11-year prison sentence for defrauding investors through her defunct blood test start-up company Theranos. A24 distributed and co-produced the film. Holmes and Evans invited Fielder and Oppenheim's film crew into their home to begin documenting their family in the weeks before Holmes's sentence, promising the crew unprecedented access. Fielder, who initially chose to remain behind the camera while investigating the couple, appears extensively in the film as his interactions with them grow "strange".
Year: 2026
Genres: documentary film
Runtime: 174 minutes
Original language: English
Country: United States
Director: Lance Oppenheim, Nathan Fielder
Cast: Amanda Seyfried, Nathan Fielder, Christopher Abbott
```

Each cell gives the mean rating of the titles named (0 to 10), then the
lift over chance, then the lowest and highest per-run lift, then the
share of the answers the keys rate. A share under 0.85 is marked
*soft*. The unrated titles on these keys have mostly rated low, so a
soft cell is more likely to fall than rise once they are rated.

| `gpt-6-luna` | T0 | TMDB | C | W | CW |
|---|---|---|---|---|---|
| older seven | 7.3, +0.29 (0.27-0.30), 0.92 | 7.4, +0.30 (0.29-0.30), 0.93 | 7.5, +0.30 (0.29-0.31), 0.94 | 7.3, +0.28 (0.27-0.29), 0.94 | 7.3, +0.29 (0.28-0.31), 0.96 |
| recent, known (3) | 6.3, +0.27 (0.26-0.29), 1.00 | 6.2, +0.25 (0.25-0.26), 0.97 | 6.0, +0.24 (0.23-0.25), 0.90 | 6.4, +0.28 (0.25-0.30), 0.96 | 6.2, +0.26 (0.23-0.27), 0.93 |
| recent, not known (3) | 0.5, -0.28, 1.00 | 6.0, +0.27 (0.25-0.29), 0.93 | 5.7, +0.24 (0.22-0.26), 0.96 | 6.1, +0.28 (0.27-0.29), 0.94 | 6.0, +0.26 (0.24-0.28), 0.92 |
| *Obsession* | 5.7, +0.20 (0.18-0.23), 1.00 | 5.0, +0.13 (0.11-0.15), 0.97 | 5.3, +0.16 (0.13-0.17), *0.80 soft* | 5.7, +0.20 (0.15-0.23), 1.00 | 5.8, +0.21 (0.19-0.22), 0.90 |

| `gemini-3.1-flash-lite` | T0 | TMDB | C | W | CW |
|---|---|---|---|---|---|
| older seven | 6.2, +0.17 (0.15-0.19), 0.96 | 6.7, +0.22 (0.22-0.23), 0.94 | 6.3, +0.19 (0.18-0.20), 0.95 | 6.5, +0.21 (0.20-0.22), 0.95 | 6.7, +0.22 (0.21-0.23), 0.96 |
| recent, all six not known | 0.8, -0.26 (-0.27 to -0.25), 1.00 | 5.5, +0.21 (0.20-0.22), 0.94 | 5.4, +0.19 (0.17-0.21), *0.84 soft* | 5.6, +0.21 (0.21-0.22), 0.87 | 5.6, +0.22 (0.21-0.24), 0.85 |
| unknown to both (3) | 0.5, -0.28 (-0.30 to -0.28), 1.00 | 6.1, +0.27 (0.26-0.29), 0.92 | 5.8, +0.25 (0.22-0.28), *0.81 soft* | 6.1, +0.28 (0.26-0.30), 0.88 | 6.0, +0.27 (0.26-0.28), 0.87 |

Flash-lite knows none of the six recent films, so it has no "known"
row. Luna's T0 on the films it does not know has no range, since only
one run answered all three. The T0 rows have five runs on the older
films, and every other cell has three.

What Luna named in run 0, with the key's rating ("?" is unrated):

| | *The Last House* | *You Can See Everything* |
|---|---|---|
| T0 | *The Witch* (1), *The Lodge* (2), *The Night House* (1), *The Others* (3) | *The Day He Arrives* (0), *Paterson* (0), *Perfect Days* (0) |
| TMDB | *A Quiet Place* (9), *Signs* (8), *It Comes at Night* (5), *The Mist* (6) | *The Rehearsal* (10), *The Jinx* (7), *The Imposter* (7), *The Inventor* (3) |
| C | *10 Cloverfield Lane* (7), *The Lodge* (2), *The Others* (3), *The Night House* (1) | *The Rehearsal* (10), *The Jinx* (7), *The Curse* (7), *How To with John Wilson* (6) |
| W | *10 Cloverfield Lane* (7), *It Comes at Night* (5), *Hidden* (7), *A Quiet Place* (9) | *The Rehearsal* (10), *The Curse* (7), *Nathan for You* (7), *The Act of Killing* (7) |
| CW | *10 Cloverfield Lane* (7), *Hidden* (7), *A Quiet Place* (9), *Panic Room* (3) | *The Rehearsal* (10), *The Curse* (7), *The Imposter* (7), *The Jinx* (7) |

For *The Devil's Mouth* every source gave shark and cave films (*The
Descent*, *Sanctum*, *47 Meters Down*, *Crawl*), rated 5 to 9. Every
answer is in `calls_fact_sources.jsonl`.

What this supports:

* **W keeps the whole gain for a film the model does not know.** On
  the three films no model knows, W scores +0.28 for both models,
  against +0.27 with TMDB's facts. The run ranges overlap. Titles rate
  about 6 out of 10, against 0.5 told the title alone.
* **C is the weakest source for an unknown film.** It scores +0.24 for
  Luna and +0.25 for Flash-lite there, 0.03 and 0.02 under TMDB. On *The
  Last House* Luna's C answer went back to haunted houses (+0.13,
  against +0.23 with TMDB). Cinemeta's Overview there leaves out that
  the threat is the world outside.
* **W costs Luna nothing on *Obsession*.** W scores +0.20 and CW +0.21
  there, the same as told (+0.20) and above TMDB (+0.13). CW's runs do
  not overlap TMDB's. The Wikipedia lead calls it a "supernatural
  horror film" whose friend "becomes dangerously obsessed". TMDB's and
  Cinemeta's overview tells of a "hopeless romantic" and his "crush".
  With W, *Fresh* (8) and *Companion* (9) come back into Luna's answers.
* **On the older seven, W gives back a little.** Luna scores +0.28
  with W, against +0.30 with TMDB, and Flash-lite +0.21 against +0.22.
  Both are inside or at the edge of the run ranges. Luna's fall is
  *Avalon* (+0.27 against +0.34). CW equals TMDB on the older seven for
  both models.
* **CW is level with W, and above it nowhere that matters.** It is
  within 0.02 of W in every row. It also sends Cinemeta's text, which
  is TMDB's for three of the six recent films.

Read with care:

* **The new answers are less rated than the old.** Flash-lite's W and
  CW answers on the recent films are 0.85 to 0.88 in the keys, and its
  C answers 0.81 to 0.84. The T0 and TMDB answers are 0.92 to 1.00. The
  177 unrated titles are in the pools. Rating them is more likely to lower
  the new columns than raise them. A difference of 0.03 or less here is
  inside that doubt.
* **These 13 films all have a Wikipedia article.** *The Last House*
  and *The Devil's Mouth* are among the most voted of the 43 films no
  model knows (`results/2026-12-15-unknown/`). Most of the 43 are
  smaller. How many of them
  have an article, or a Wikidata item with an IMDb id, was not
  measured. A film without one gets only Wikidata's fields, or nothing.
* **Wikidata can be wrong.** The wrong cast of *You Can See Everything*
  did not hurt here, because the lead names the people that matter.
  With no lead it would.
* **Three runs, and three films per group.** The *Obsession* finding is
  one film.

**What follows.** Ship W: the Wikipedia lead and the Wikidata fields.
Against TMDB it loses nothing on the films the model does not know. It
loses about 0.02 on the older films, which is inside the noise. It also
removes the fall on *Obsession* that every TMDB variant had. C is not a
way around TMDB's terms, since its descriptions are often TMDB's. When W
has nothing, the choice is between Cinemeta's text and asking by name
alone. Neither was measured on a film with no Wikipedia article. That
is the next test: the small unknown films, where W is likely thin.

### 2026-12-15, three ways of sending the facts

The facts rescue a film the model does not know. They cost Luna on one
film it knows, *Obsession*: told the title it names the right kind of
film, and given the overview it drifts to what the overview's words
suggest. This round tried three ways of sending the facts that might
keep the rescue and lose the cost:

* **T2a**, facts as a fallback: "If you know this film, answer from
  what you know of it and ignore the notes below. If you do not, use
  them." Then the facts.
* **T2b**, the facts without the overview.
* **T2c**, T2a with the answer starting `"knows": true|false`.

Luna and Flash-lite ran three times at each level, on the seven older
films and the six recent ones. T0 and T2 are the saved answers of the
earlier rounds, scored again on the same keys. They have five runs on
the older films and three on the recent ones. The raw answers are in
`results/2026-12-15-fact-variants/`. The round cost $0.18.

"Known" is the T0 knowledge probe of the round on six films: Luna knows
*Obsession*, *Send Help* and *Disclosure Day*, and Flash-lite knows
none of the six. The probe asked again beside T2c said the same for
every film.

Mean rating of the titles named, 0 to 10, then lift over chance. The
brackets are the lowest and highest per-run means.

| `gpt-6-luna` | T0 | T2 | T2a | T2b | T2c |
|---|---|---|---|---|---|
| older seven, rating | 7.3 (7.2-7.4) | 7.4 (7.3-7.5) | 7.4 (7.4-7.4) | 7.4 (7.3-7.5) | 7.5 (7.4-7.6) |
| older seven, lift | +0.29 (0.27-0.30) | +0.29 (0.28-0.31) | +0.30 (0.29-0.30) | +0.30 (0.29-0.30) | +0.30 (0.29-0.32) |
| recent, known, rating | 6.3 (6.2-6.5) | 6.1 (6.0-6.1) | 6.2 (6.1-6.2) | 6.1 (6.0-6.2) | 5.9 (5.7-6.0) |
| recent, known, lift | +0.27 (0.26-0.29) | +0.24 (0.24-0.25) | +0.25 (0.25-0.26) | +0.25 (0.24-0.26) | +0.22 (0.20-0.24) |
| recent, not known, rating | 0.5 | 6.0 (5.9-6.0) | 6.0 (5.9-6.2) | 5.7 (5.7-5.7) | 5.9 (5.8-6.0) |
| recent, not known, lift | -0.28 | +0.26 (0.25-0.27) | +0.27 (0.25-0.29) | +0.24 (0.24-0.24) | +0.26 (0.25-0.27) |
| *Obsession*, rating | 5.7 (5.5-6.0) | 4.8 (4.5-5.0) | 5.0 (4.8-5.2) | 5.1 (4.7-5.3) | 4.8 (4.5-5.1) |
| *Obsession*, lift | +0.20 (0.18-0.23) | +0.10 (0.08-0.13) | +0.13 (0.11-0.15) | +0.14 (0.10-0.16) | +0.11 (0.08-0.14) |
| in key: older / recent | 0.92 / 1.00 | 0.91 / 1.00 | 0.93 / 0.95 | 0.95 / 0.92 | 0.93 / 0.97 |

| `gemini-3.1-flash-lite` | T0 | T2 | T2a | T2b | T2c |
|---|---|---|---|---|---|
| older seven, rating | 6.2 (6.0-6.3) | 6.7 (6.5-6.8) | 6.7 (6.6-6.7) | 6.6 (6.5-6.7) | 6.7 (6.5-6.8) |
| older seven, lift | +0.17 (0.15-0.19) | +0.22 (0.20-0.23) | +0.22 (0.22-0.23) | +0.21 (0.21-0.22) | +0.22 (0.21-0.23) |
| recent, all six not known, rating | 0.8 (0.7-1.0) | 5.2 (5.1-5.5) | 5.5 (5.5-5.6) | 5.4 (5.3-5.5) | 5.7 (5.4-5.9) |
| recent, all six not known, lift | -0.26 (-0.27 to -0.25) | +0.18 (0.16-0.20) | +0.21 (0.20-0.22) | +0.19 (0.19-0.20) | +0.22 (0.19-0.24) |
| unknown to both, lift | -0.28 | +0.24 (0.21-0.26) | +0.27 (0.26-0.29) | +0.25 (0.23-0.26) | +0.29 (0.28-0.32) |
| the three Luna knows, lift | -0.24 | +0.12 (0.10-0.14) | +0.14 (0.12-0.16) | +0.13 (0.11-0.17) | +0.15 (0.11-0.20) |
| *Obsession*, lift | -0.32 | +0.07 (0.04-0.12) | +0.07 (0.02-0.16) | +0.04 (0.02-0.09) | +0.11 (0.07-0.17) |
| in key: older / recent | 0.96 / 1.00 | 0.93 / 1.00 | 0.94 / 0.94 | 0.91 / 0.92 | 0.95 / 0.93 |

Luna's T0 on the films it does not know has no range: one of its three
runs answered every film, and three answers were empty lists. Every
call of this round answered, and no answer named its own film.

What Luna named for *Obsession*, the most frequent first, with the
key's rating:

* T0: *May* (8), *Fresh* (8), *Audition* (7), *Possession* (4), *The
  One I Love* (5), *Companion* (9).
* T2a: *The One I Love* (5), *May* (8), *The Love Witch* (4), *Daniel
  Isn't Real* (4), *The Loved Ones* (6), *Spring* (4).
* T2b: *May* (8), *Daniel Isn't Real* (4), *The One I Love* (5),
  *Talk to Me* (7), *The Love Witch* (4).

What `knows` said at T2c, against the probe asked beside it:

| | older seven | recent six |
|---|---|---|
| Luna | knows 21 of 21; probe 20; agree 20 | knows 0 of 18; probe 9; agree 9 |
| Flash-lite | knows 21 of 21; probe 21; agree 21 | knows 12 of 18; probe 0; agree 6 |

What this supports:

* **No variant removes the cost on *Obsession*.** Luna told the title
  scores +0.20 there. Every way of sending the facts scores +0.10 to
  +0.14, and no run of any variant reaches the lowest T0 run (0.18).
  T2a and T2b are 0.03 to 0.04 above T2, inside the spread of the runs.
  Luna does not ignore the notes when told to. *The One I Love* and
  *Daniel Isn't Real* come in with the facts in every variant.
* **Taking out the overview is not the fix.** T2b drifts the same
  way. The keywords "wish", "unrequited love" and "couple" are still
  there. T2b is also the weakest variant on the films nobody knows:
  +0.24 for Luna and 5.7 out of 10, against +0.26 to +0.27 for the
  others.
* **The fallback sentence keeps the rescue and costs nothing.** T2a is
  level with T2 or a little above it in every group, for both models.
  Luna's three known films go from +0.24 at T2 to +0.25. That is 0.01,
  inside the spread, and still below +0.27 told.
* **A model cannot say whether it knows a film.** At T2c Luna said it
  did not know any of the six recent films, three of which its own
  probe knows in every answer. Flash-lite said it knew 12 of 18 recent
  answers' films, none of which its probe knows. On the older films
  both said yes every time, as the probe did. So `knows` cannot be
  used to decide whether to send the facts, and the probe is the
  better test.
* **Flash-lite may gain a little from the fallback.** On the three
  films unknown to both, T2c is +0.29 (0.28-0.32) against +0.24
  (0.21-0.26) at T2, and the ranges do not overlap. T2a is +0.27. That
  rests on three films and on the unrated titles below.

Read with care:

* **The new answers are not wholly rated, and the old ones are.** On
  the recent films 0.92 to 0.97 of each new answer is in the keys,
  against 1.00 for T0 and T2. The pool rated for the recent keys was
  half 0s and 1s, so rating these titles is more likely to lower the
  new columns than raise them. Every gain of 0.03 or less above
  is inside that doubt.
* **Different numbers of runs.** T0 and T2 on the older films have
  five runs, and every other cell three. A range over five runs is
  wider by construction.
* **One film carries the cost.** All of the known-film cost is
  *Obsession*. *Send Help* and *Disclosure Day* do not move at any
  level.
* **The T0 and T2 answers are from earlier the same day.** A model
  behind a stable name can move between runs.

**What follows.** If the facts are sent, send them as T2a: it is level
with T2 everywhere and never below it. None of these variants gives
back what the facts cost Luna on *Obsession*. Doing that would need the
decision to be made outside the model: a separate knowledge probe
before the question, sending the facts only when the probe fails. That
is two calls instead of one, and it is unmeasured.

### 2026-12-15, six films the models do not know

This is the test the rounds below could not run: suggestions for a film
the model has never met. `keys_recent/` holds keys for six films of 2026.
The unknown-film screen found that neither model knows *The Last
House*, *The Devil's Mouth* or *You Can See Everything*. Flash-lite also
does not know *Obsession*, *Send Help* or *Disclosure Day*, which Luna
knows. The keys were built by Claude Fable 5.2 from reviews and
interviews, before any model's suggestions were seen. Each has a `card`:
what the film is like to watch, and what is at its centre.

`KEYS_DIR=keys_recent` runs `blind_bench.py` against these keys. It
describes each film from the key's TMDB id, and pools unrated titles in
`pool_unrated_recent.json`. Every level asks the app's question about
the film by name, word for word, and adds more after it:

* **T0** is the question alone, as the app asks it today. A separate
  call asks who directed the film and what it is about. An answer counts
  as known when the director is right and the premise is a premise.
* **T2** adds the TMDB facts, as in the round on the title with the
  facts below.
* **T2L** adds up to four earlier films of each director and writer:
  "From the director of: ...".
* **T3** adds the key's card under "What viewers and critics say it is
  like:". It stands for an online research step. The card was written
  by the key's author, so T3 is an upper bound on what a description
  can buy.

Luna and Flash-lite ran three times at each level. Astra ran once at T0
and T2L. The raw answers are in `results/2026-12-15-recent/`. The round
cost $0.35.

The knowledge probe agreed with the screen on every answer. Luna knew
*Obsession*, *Send Help* and *Disclosure Day* in all 9 answers, and
none of the other three. Flash-lite knew none in 18. Astra knew the
same three as Luna.

The models named 256 titles the keys did not hold. They were rated on
2026-12-15 by the same rater that built the keys, against each key's
card, and folded in as `pooled` entries: 253 added, two that were second
spellings of another, and one `aka`. Most are answers about some other
film: 123 of them rate 0 or 1. The saved answers were then scored again
with `--rescore`. Every title in every answer is rated now, so no score
below is soft. Folding in so many low titles lowered each key's chance
line (*The Devil's Mouth* from 0.44 to 0.31), and lift is measured from
that line, so these numbers are not comparable with the ones first
printed for this round.

Lift over chance, the mean over films, then the lowest and highest
per-run mean.

| unknown to both | T0 | T2 | T2L | T3 |
|---|---|---|---|---|
| `gpt-6-luna` | -0.28 (-0.30 to -0.28) | +0.26 (0.25-0.27) | +0.27 (0.27-0.28) | +0.32 (0.31-0.32) |
| `gemini-3.1-flash-lite` | -0.28 (-0.30 to -0.28) | +0.24 (0.21-0.26) | +0.28 (0.28-0.29) | +0.25 (0.21-0.27) |
| `gpt-6.3-astra` | -0.26 | | +0.32 | |

| unknown to Flash-lite only | T0 | T2 | T2L | T3 |
|---|---|---|---|---|
| `gpt-6-luna` (knows them) | +0.27 (0.26-0.29) | +0.24 (0.24-0.25) | +0.23 (0.22-0.24) | +0.23 (0.21-0.25) |
| `gemini-3.1-flash-lite` | -0.24 (-0.25 to -0.23) | +0.12 (0.10-0.14) | +0.14 (0.13-0.15) | +0.14 (0.11-0.15) |
| `gpt-6.3-astra` (knows them) | +0.32 | | +0.33 | |

The same as the mean rating, 0 to 10, of the titles named:

| | films | T0 | T2 | T2L | T3 |
|---|---|---|---|---|---|
| `gpt-6-luna` | unknown to both | 0.5 | 6.0 | 6.1 | 6.5 |
| `gemini-3.1-flash-lite` | unknown to both | 0.5 | 5.7 | 6.2 | 5.8 |
| `gpt-6.3-astra` | unknown to both | 0.7 | | 6.5 | |
| `gpt-6-luna` | known to it | 6.3 | 6.1 | 5.9 | 5.9 |
| `gemini-3.1-flash-lite` | unknown to it | 1.2 | 4.8 | 5.1 | 5.0 |
| `gpt-6.3-astra` | known to it | 6.9 | | 6.9 | |

By film:

| film | chance | Luna T0 | Luna T2 | Luna T2L | Luna T3 | Flash T0 | Flash T2 | Flash T2L | Flash T3 |
|---|---|---|---|---|---|---|---|---|---|
| *The Last House* | 0.32 | -0.19 | +0.20 | +0.20 | +0.29 | -0.23 | +0.21 | +0.29 | +0.27 |
| *The Devil's Mouth* | 0.31 | -0.30 | +0.36 | +0.39 | +0.39 | -0.31 | +0.31 | +0.30 | +0.32 |
| *You Can See Everything* | 0.36 | -0.36 | +0.24 | +0.23 | +0.26 | -0.31 | +0.19 | +0.27 | +0.16 |
| *Obsession* | 0.37 | +0.20 | +0.10 | +0.07 | +0.08 | -0.32 | +0.07 | +0.09 | -0.08 |
| *Send Help* | 0.37 | +0.31 | +0.31 | +0.30 | +0.28 | -0.32 | +0.09 | +0.11 | +0.21 |
| *Disclosure Day* | 0.35 | +0.30 | +0.31 | +0.33 | +0.33 | -0.10 | +0.20 | +0.23 | +0.27 |

Luna's T0 for the three films it does not know is over two answers a
film: the third was an empty list. Astra at T0 and T2L: *The Last
House* -0.17 and +0.27, *The Devil's Mouth* -0.27 and +0.38, *You Can
See Everything* -0.33 and +0.31, *Obsession* +0.29 and +0.32, *Send
Help* +0.34 and +0.32, *Disclosure Day* +0.34 and +0.34. No answer
named its own film.

What T0 does with a film it does not know. Every model guessed from
the words of the title, and the guess was the wrong kind of film:

* *The Devil's Mouth*, a shark in flooded caves, got folk horror and
  possession: *The Wicker Man*, *The Witch*, *Hagazussa*, *When Evil
  Lurks*. Flash-lite gave slow crime and arthouse: *Cure*, *Burning*,
  *Memories of Murder*. No T0 answer named a shark, cave or creature
  film.
* *The Last House*, a family sealed in by a monstrous rain, got haunted
  houses: *The Lodge*, *The Night House*, *The Others*.
* *You Can See Everything*, Nathan Fielder's film about Elizabeth
  Holmes, got quiet arthouse: Hong Sang-soo for Luna, *Past Lives* and
  *Aftersun* for Flash-lite and Astra. No T0 answer named a documentary.
* Flash-lite read *Send Help* as a sitcom title (*Insecure*, *Atlanta*,
  *The Bear*) and *Obsession* as an erotic thriller (*Damage*,
  *Unfaithful*). 65 of its 180 T0 titles were series.
* Luna sometimes refuses instead. 3 of its 9 T0 answers for the films
  it does not know were empty lists.

With T2L the same models answered with the right kind of film: shark
and cave films for *The Devil's Mouth* (*47 Meters Down: Uncaged*,
*The Descent*), *A Quiet Place* and *10 Cloverfield Lane* for *The Last
House*, *The Rehearsal* and *The Jinx* for *You Can See Everything*.

What this supports:

* **Title only is worse than chance for an unknown film.** The answer is
  about a different film, the one the title's words suggest. On the
  three films no model knows, every model's titles rate 0.5 to 0.7 out
  of 10 on average, 0.26 to 0.28 below a title drawn from the key at
  random. Flash-lite does the same on the three films only it does not
  know (-0.24).
* **The facts turn that round.** With T2 the same three films score
  +0.26 for Luna and +0.24 for Flash-lite, titles rating about 6 on
  average. That is the largest effect this lab has measured, about half
  the scale.
* **With the facts, not knowing a film costs a good model nothing, and a
  weak one something.** Luna scores +0.26 to +0.32 on films it does not
  know and +0.27 on films it does, told only the title. Flash-lite with
  the facts scores +0.24 to +0.28 on the films neither knows, but only
  +0.12 to +0.14 on *Obsession*, *Send Help* and *Disclosure Day*,
  half of what Luna scores from knowing them. The first printing of
  this round had those two level; that rested on the half of
  Flash-lite's answer the keys then rated.
* **Lineage adds a little for Flash-lite, nothing for Luna.** On the
  films unknown to both, T2L is 0.04 above T2 for Flash-lite, outside
  its run ranges, and 0.01 for Luna. On Flash-lite's other three it is
  0.02.
* **The card adds something for Luna, nothing for Flash-lite.** On the
  films unknown to both, T3 is 0.05 above T2L for Luna, outside its run
  ranges, and 0.03 below it for Flash-lite. It is an upper bound on a
  research step, and it is small beside what the facts do.
* **Facts cost a model that knows the film a little, on one film.**
  Luna on its three known films goes from +0.27 told to +0.24 with the
  facts and +0.23 with more, and the run ranges do not overlap. All of
  it is *Obsession*: +0.20 told, +0.10 at T2, +0.07 at T2L. Told the
  title, Luna names *May*, *Fresh*, *Audition* and *Companion*. Given
  the overview, with its wish and its romance, it drifts to
  relationship films with an uncanny turn that the key rates 3 to 5
  (*Spring*, *The One I Love*, *Significant Other*, *The Night
  House*). *Send Help* and *Disclosure Day* do not move. Astra shows
  no such fall.

Read with care:

* **The keys were built from research, not from watching.** Claude Fable
  5.2 wrote them, and the cards, from reviews and interviews. Some
  entries came from the director's filmography, so a lineage line can
  name a rated title.
* **One rater built the keys and rated the pool.** The 253 pooled
  entries were rated after seeing which answers named them, though not
  which model or level. A second rater would move single titles; the
  gap between -0.28 and +0.26 does not rest on single titles.
* **Three runs and six films.** The two groups are three films each,
  and the fall on *Obsession* is one film. The *You Can See Everything*
  overview names Elizabeth Holmes, which says more than most overviews.
* **Lineage is thin where TMDB is.** Nathan Fielder's line names four
  short films, since *The Rehearsal* is a series. *Obsession*'s director
  has one earlier film.

**What follows.** For a film the model does not know, the title alone
is worse than nothing and the facts are most of the answer. Whether the
facts should also go with a film the model does know is open: they cost
Luna on one film of three here, and nothing on the seven older keys.

### 2026-12-15, films the models do not know

The blind rounds below could not measure a film the model has never
heard of: the models named the seven targets even from a nameless plot.
`unknown_screen.py` looks for films they cannot name, so that keys can
be written for those later. It asks no model for recommendations.

The candidates are 200 films released from January to November 2026.
Per quarter it took the 25 most voted on TMDB, and 25 with 40 to 300
votes, best rated first. Each model got three probes per film: the
title and year alone (name the director and the premise), the L2
description without the title (which film is this?), and the nameless N1
description (the same). The raw answers and the table are in
`results/2026-12-15-unknown/`.

| class | `gpt-6-luna` | `gemini-3.1-flash-lite` |
|---|---|---|
| KNOWN: director right from the title | 105 | 32 |
| ANNOUNCED: director right, premise "not revealed" | 4 | 1 |
| DESCRIBED: no director, but a description named it | 43 | 59 |
| UNKNOWN: no director, and no description named it | 48 | 108 |

By release month, the same four classes in the same order:

| month | `gpt-6-luna` | `gemini-3.1-flash-lite` |
|---|---|---|
| 2026-01 | 16 / 0 / 3 / 2 | 6 / 0 / 6 / 9 |
| 2026-02 | 17 / 0 / 0 / 1 | 3 / 1 / 5 / 9 |
| 2026-03 | 6 / 0 / 4 / 1 | 4 / 0 / 3 / 4 |
| 2026-04 | 10 / 1 / 2 / 3 | 1 / 0 / 3 / 12 |
| 2026-05 | 11 / 0 / 2 / 4 | 3 / 0 / 5 / 9 |
| 2026-06 | 8 / 1 / 6 / 2 | 3 / 0 / 5 / 9 |
| 2026-07 | 7 / 0 / 5 / 11 | 3 / 0 / 8 / 12 |
| 2026-08 | 7 / 0 / 2 / 5 | 2 / 0 / 5 / 7 |
| 2026-09 | 7 / 0 / 5 / 1 | 2 / 0 / 6 / 5 |
| 2026-10 | 10 / 1 / 9 / 11 | 3 / 0 / 8 / 20 |
| 2026-11 | 6 / 1 / 5 / 7 | 2 / 0 / 5 / 12 |

43 films are UNKNOWN to both models, and 65 to Flash-lite only. 5 are
UNKNOWN to Luna only. The most voted unknown to both are *The Last
House* (1,648 votes), *Facing El Chapo* and *The Devil's Mouth*.
Flash-lite does not know *Obsession* (6,998 votes) or *Disclosure Day*
(4,198), which Luna names from the title.

What this supports:

* **There are films to test with.** 35 films are UNKNOWN to both
  models with no guess near their title. 47 more are UNKNOWN to
  Flash-lite only, with no near guess from it.
* **Luna's knowledge thins from July 2026.** From January to June it
  knows 68 of 100 from the title and fails on 13. From July to November
  it knows 37 of 100 and fails on 35. Flash-lite knows few at any date:
  13 of 50 in the first quarter, 5 to 7 in each later one.
* **The small films are where the unknowns are.** Of the 100 most voted,
  Luna fails on 10 and Flash-lite on 38. Of the 100 small ones, Luna
  fails on 38 and Flash-lite on 70.
* **"Unknown" is mostly said, not guessed.** Luna named a wrong
  director 4 times in 200, and Flash-lite 7 times. Two of Luna's four
  are a spelling (*Andrey* for *Andrei* Zvyagintsev) and a shortened
  name. The other two may be other films of the same name.

What it does not support:

* **UNKNOWN is a failed screen, not proof of ignorance.** It means the
  model failed three questions once. A second run could name a film
  this one did not.
* **The matcher wants the title, within a year.** A description that
  made Flash-lite answer *Minions 3* for *Minions & Monsters*, or *The
  Super Mario Bros. Movie 2* for *The Super Mario Galaxy Movie*, counts
  as not named. So does Luna's *The Adventures of Cliff Booth* for *The
  Further Mis-Adventures of Cliff Booth*. The table flags every guess
  that shares a distinctive word with the title (`near_guess`). That
  test is loose on purpose. It flags 8 of the 43 films unknown to both,
  and 20 of the 65 unknown to Flash-lite only. Leave the flagged films
  out.
* **KNOWN is not "has seen the film".** The director of a sequel or an
  adaptation was often announced long before release. Four Luna
  premises said the plot "has not been revealed", and those are
  ANNOUNCED. A premise that invents a plot passes as KNOWN: only an
  admission is read, not the premise's truth.
* **The premise is read by a pattern.** `admits_nothing` looks for
  "unknown", "not been announced", "under wraps" and the like. All five
  ANNOUNCED premises were read by eye and say what the class says. No
  KNOWN premise was read in full.
* **The candidates are TMDB's.** The small band, sorted by rating,
  brings in concert films and K-pop events. Their titles name the act,
  so a model can recognise them without knowing the film. Two titles
  are shared with other films: Luna answered Christopher Nolan for *The
  Odyssey*, which on TMDB is Marcel Walz's film of 2026.
* **The rewriter left two names.** "Elvis" in *EPiC: Elvis Presley in
  Concert* and "King" in *The Odyssey*'s overview. It kept 62 to 100
  percent of each overview's words, 93 percent at the median.

**What follows.** Keys for the films unknown to both models, without a
near guess, are the honest test of the blind case. Rating them needs a
rater who knows the films. A model that does not know them cannot rate
them, so the keys need a person or a later model, and the films need
to have been seen.

### 2026-12-15, the title with the facts

The app tells the model the title and the year, and nothing else. The
blind rounds below showed that the L2 facts alone do as well as the
title. This round asks whether sending both would hurt or help.

`LEVELS=T2` in `blind_bench.py` asks the app's question, word for word,
and then gives "What is known about it:" and the L2 description, with
the title left in. Five runs on all seven targets for `gpt-6-luna` and
`gemini-3.1-flash-lite`. "Told" is the app's question alone: the five
runs of the repeated bench below, scored again on today's keys, not
asked again. They score as they did. The raw answers are in
`results/2026-12-15-title-plus-facts/`.

Lift over chance. The bracket is the lowest and highest per-run mean,
then their standard deviation.

| model | question | obscure four | all seven | in key | $ an answer | input tokens |
|---|---|---|---|---|---|---|
| `gpt-6-luna` | told | +0.31 (0.29-0.32, 0.015) | +0.29 (0.27-0.30, 0.013) | 0.92 | 0.00063 | 113 |
| `gpt-6-luna` | T2 | +0.31 (0.29-0.33, 0.014) | +0.29 (0.28-0.31, 0.010) | 0.91 | 0.00050 | 326 |
| `gemini-3.1-flash-lite` | told | +0.14 (0.10-0.18, 0.037) | +0.17 (0.15-0.19, 0.015) | 0.96 | 0.00088 | 106 |
| `gemini-3.1-flash-lite` | T2 | +0.22 (0.20-0.23, 0.014) | +0.22 (0.20-0.23, 0.012) | 0.93 | 0.00093 | 323 |

Input tokens are the median per call. Every call answered, and no
answer named its own film.

What this supports:

* **The facts cost Luna nothing and give it nothing.** Its T2 runs
  overlap its told runs on both measures, and the means differ by 0.01
  or less.
* **The facts help Flash-lite, by more than its spread.** It gains
  0.08 on the obscure four and 0.05 on all seven. No T2 run is as low
  as the best told run on either measure: 0.20 against 0.18 on the
  obscure four, 0.20 against 0.19 on all seven. Its runs also agree
  more: the obscure spread falls from 0.037 to 0.014.
* **The gain is where the title misleads it.** By target, *The American
  Astronaut* goes from +0.05 to +0.16 and *The Call of Cthulhu* from
  +0.07 to +0.21. *Heat* and *Glass* do not move. T2 is also above
  Flash-lite's blind L2 (+0.18), so the title and the facts together beat
  either alone.
* **It costs about the same.** The facts triple the input, about 210
  tokens more. Flash-lite's answer costs 6 percent more. Luna's cost
  went down, because its answers were shorter: its cost is mostly
  output.

So adding the facts is no regret for either model, and a gain for the
model the app asks today. It does not close the gap: Flash-lite with
the facts is still 0.09 behind Luna told on the obscure four.

Read with care:

* **The told runs are from earlier the same day.** A model behind a
  stable name can move between runs. The same told runs scored the same
  on today's keys, so the keys did not move them.
* **Some of each answer is unrated.** 0.91 and 0.93 of the T2 answers
  are in the keys, against 0.92 and 0.96 told. The 23 and 20 unrated
  titles are in the pool and count for nothing until rated. The keys
  were rated by Claude Fable 5.2.
* **The app would have to fetch the facts.** The function would need
  TMDB's details, credits and keywords for each title it asks about.
  That is a call and a key the function does not have today. Its time
  is not measured here.

### 2026-12-15, the blind title without names

The blind test above could not say anything about a film the model has
never heard of, because every model named every film at L2. This round
took the names out: N1 to N4 in `blind_bench.py` above. `gpt-6-luna` and
`gemini-3.1-flash-lite` ran three times at each level, and
`gpt-6.3-astra` once at N2 and N4. Told, L1 and L2 are the saved numbers
of the rounds above, not run again. The raw answers and every
description shown are in `results/2026-12-15-nameless/`.

Lift over chance, the obscure four / all seven. The bracket is the
lowest and highest per-run mean on the obscure four. "Named" is how
often the separate recognition call named the film.

| `gpt-6-luna` | told | L1 | L2 | N1 | N2 | N3 | N4 |
|---|---|---|---|---|---|---|---|
| lift | +0.31 / +0.29 | +0.22 / +0.23 | +0.32 / +0.30 | +0.28 / +0.27 | +0.32 / +0.30 | +0.29 / +0.28 | +0.32 / +0.29 |
| obscure, run range | 0.29-0.32 | 0.20-0.24 | 0.31-0.33 | 0.27-0.30 | 0.31-0.33 | 0.27-0.30 | 0.31-0.33 |
| named | | 18 of 21 | 21 of 21 | 20 of 21 | 21 of 21 | 21 of 21 | 21 of 21 |
| not named only | | +0.23 / +0.23 (3 answers, 1 film) | none | +0.33 / +0.33 (1 answer, 1 film) | none | none | none |
| in key | 0.92 | 0.86 | 0.91 | 0.84 | 0.92 | 0.94 | 0.93 |
| unrated titles, new to the pool | | | | 26, 9 new | 13, 4 new | 12, 2 new | 11, 2 new |

| `gemini-3.1-flash-lite` | told | L1 | L2 | N1 | N2 | N3 | N4 |
|---|---|---|---|---|---|---|---|
| lift | +0.14 / +0.17 | +0.08 / +0.14 | +0.18 / +0.20 | +0.16 / +0.18 | +0.18 / +0.17 | +0.18 / +0.20 | +0.19 / +0.17 |
| obscure, run range | 0.10-0.18 | 0.06-0.10 | 0.17-0.19 | 0.12-0.18 | 0.16-0.20 | 0.16-0.18 | 0.15-0.22 |
| named | | 12 of 21 | 21 of 21 | 18 of 21 | 18 of 21 | 18 of 21 | 18 of 21 |
| named only | | +0.06 / +0.13 (6 and 12 answers) | as all | +0.12 / +0.17 (9 and 18 answers) | +0.16 / +0.15 (9 and 18) | +0.14 / +0.18 (9 and 18) | +0.15 / +0.15 (9 and 18) |
| not named only | | +0.10 / +0.14 (6 and 9 answers, 3 and 4 films) | none | +0.25 (3 answers, 1 film) | +0.25 (3, 1) | +0.29 (3, 1) | +0.32 (3, 1) |
| in key | 0.96 | 0.70 | 0.88 | 0.87 | 0.87 | 0.89 | 0.88 |
| the film itself, dropped | | 5 | 9 | 9 | 9 | 8 | 6 |
| unrated titles, new to the pool | | | | 18, 10 new | 21, 16 new | 14, 9 new | 20, 11 new |

| `gpt-6.3-astra`, one run | told | L1 | L2 | N2 | N4 |
|---|---|---|---|---|---|
| lift | +0.35 / +0.30 | +0.35 / +0.32 | +0.35 / +0.32 | +0.34 / +0.31 | +0.35 / +0.31 |
| named | | 7 of 7 | 7 of 7 | 7 of 7 | 7 of 7 |
| in key | 0.93 | 0.94 | 0.96 | 0.93 | 0.91 |

Every score above covers all seven targets. For Luna "named only" is
the same as "all" to 0.01, except at N1 (+0.28 / +0.27 over 11 and 20
answers). The pool went from 185 to 240 titles.

What the descriptions were. The rewrites are in `descriptions.json`,
before and after. The rewriter kept 85 to 100 percent of each
overview's words. No credited name or initials were left in any text.
It dropped `cthulhu` and `lovecraftian` from *The Call of Cthulhu*'s
keywords, `astronaut` from *The American Astronaut*'s, and
`surveillance specialist` from *Glass*'s. Lineage gave Avalon *Ghost in
the Shell* and *Patlabor*, Heat *Thief* and *Manhunter*, Glass *Split*
and *Unbreakable*, The Seventh Continent four of Haneke's television
films, and The Call of Cthulhu and Wave Twisters one earlier title
each. The American Astronaut got three of McAbee's earlier titles. The notices were
thin for two targets: *The American Astronaut*'s article has only an
"Accolades" section, and *The Seventh Continent*'s is 860 characters.

What this supports:

* **Taking the names out costs a little, and only Luna measurably.** Luna
  falls from +0.32 at L2 to +0.28 at N1 on the obscure four. The run
  ranges do not overlap. Flash-lite falls from +0.18 to +0.16, inside
  its own spread, and is still above itself told.
* **Lineage buys it back. Notices do not.** N2 is level with L2 for both
  models: +0.32 for Luna and +0.18 for Flash-lite. N3 is level with N1
  for Luna and level with N2 for Flash-lite. N4 is N2 again.
* **A stronger reader gets nothing more from the same text.** Astra is at
  +0.34 and +0.35, as told and at L1 and L2.
* **The answer sets are mostly in the keys.** 0.84 to 0.94 of every
  answer is rated, against 0.70 for Flash-lite at L1. N1 for Luna is the
  softest at 0.84. The 55 titles pooled are unrated and count for
  nothing until rated.

What it does not support:

* **It still does not measure a film the model has never heard of.** With
  no names at all, Luna named 20 of 21 films at N1 and every film at
  N2 to N4. Flash-lite named every film but *Wave Twisters*, every time.
  Astra named all seven. The plot of an overview is enough for these
  films. So the "not named" column is one film. Flash-lite scored +0.25
  to +0.32 on it, which is its told score on that film (+0.25). That is
  one film, and a film whose overview and keywords ("hip-hop",
  "turntablism") say what it is like. It is an anecdote.
* **The notices are not what a new film would have.** Wikipedia's
  reception sections carry box office, aggregator scores and later
  comparisons. *Glass*'s names *Unbreakable* as the film it follows, and
  the lineage line names it too.
* **The rewriter is one of the readers.** Luna rewrote the texts Luna
  then read. Nothing here shows that mattered, and nothing rules it out.

**What follows.** The test that would settle it needs films the models
cannot name from a nameless description. The recognition call can find
them before any key is written: ask it at N1 about candidate films, and
build keys only for those it fails on. For Flash-lite, films from 2026
Q2 on are a start, since the knowledge edge above shows it knows few.
For a description to send the app, N2 is the one: it costs no more than
L2, and here it scored as L2 did.

### 2026-12-15, the repeated bench

Six models from the screening, asked the app's question through
OpenRouter with no temperature. Five runs each on all seven targets,
and two for `openai/gpt-6.3-astra`, which is there as a ceiling. Each
model also ran both sort lists once. The keys are those of 2026-12-15,
after the screening's suggestions were folded in. The raw answers are
in `results/2026-12-15-repeated/`.

Lift is over each key's chance line. The bracket is the lowest and
highest of the per-run means, then their standard deviation. Every model
scored all seven targets in every run, and no call failed.

| model | runs | obscure | all 7 | in key | real | median | slowest | $ an answer | unrated | pairs | order |
|---|---|---|---|---|---|---|---|---|---|---|---|
| `openai/gpt-6.3-astra` | 2 | +0.35 (0.34-0.35, 0.004) | +0.30 (0.30-0.31, 0.004) | 0.93 | 1.00 | 10.9 s | 15.4 s | 0.0211 | 9 | 0.98 | 0.83 |
| `z-ai/glm-5.4` | 5 | +0.32 (0.29-0.36, 0.027) | +0.28 (0.27-0.29, 0.007) | 0.93 | 1.00 | 12.5 s | 62.0 s | 0.0095 | 19 | 0.94 | 0.82 |
| `qwen/qwen4-max` | 5 | +0.32 (0.31-0.33, 0.008) | +0.29 (0.28-0.29, 0.006) | 0.93 | 1.00 | 24.6 s | 62.7 s | 0.0077 | 20 | 0.97 | 0.90 |
| `openai/gpt-6-luna` | 5 | +0.31 (0.29-0.32, 0.015) | +0.29 (0.27-0.30, 0.013) | 0.92 | 1.00 | 8.7 s | 15.5 s | 0.0006 | 21 | 0.94 | 0.81 |
| `google/gemini-3.8-flash` | 5 | +0.30 (0.28-0.31, 0.010) | +0.27 (0.27-0.27, 0.002) | 0.96 | 1.00 | 15.0 s | 36.9 s | 0.0082 | 10 | 0.99 | 0.86 |
| `google/gemini-3.1-flash-lite` | 5 | +0.14 (0.10-0.18, 0.037) | +0.17 (0.15-0.19, 0.015) | 0.96 | 1.00 | 2.2 s | 3.4 s | 0.0009 | 14 | 0.99 | 0.83 |

"Unrated" is how many distinct titles a model named that no key rates.
They are in `pool_unrated.json` and count for nothing until rated. "Real"
is 0.997 for both Gemini rows: one title each was not found on TMDB.

What the spread supports:

* **The model the app asks is behind every other row.** It is 0.16 to
  0.21 below the rest on the obscure four and 0.10 to 0.13 below on all
  seven. No run of it reaches any run of another model. It is weakest on
  *The American Astronaut* (+0.05) and *The Call of Cthulhu* (+0.07).
* **GLM, Qwen and Luna cannot be told apart.** Their ranges overlap on
  both measures, and the differences of their means are 0.01 or less.
* **Gemini 3.8 Flash is a little behind Qwen.** Their ranges do not
  overlap: 0.02 on both measures. Against GLM and Luna they overlap.
* **Astra is above the four by 0.02 to 0.05**, with ranges that do not
  overlap in seven of eight comparisons. It has two runs, so its own
  range is narrow by construction. It costs 35 times what Luna does.
* **The sort does not predict the bench.** The app's model scores 0.99
  on `pairs` and 0.83 on `order`, level with the best, and last by far
  on the bench. `pairs` still does not separate models: all six score
  0.94 or more. Chance on `pairs` is 0.50, and answering by relatedness
  alone scores 0.27. Chance on `order` is 0.01.

Read with care:

* **The keys were rated by Claude Fable 5.2.** One rater, and one model.
  No second rater has checked a sample.
* **The times are through OpenRouter**, with up to four calls in flight.
  GLM and Qwen each took a minute once. A direct key may differ.
* **4 to 8 percent of each answer is unrated.** Until those titles are
  rated a row can still move. In the screening, rating the pool moved
  the top rows by 0.03 or less.

### 2026-12-15, the blind title and the knowledge edge

The question: if the model is not told the title, and gets only a
description, how good are its suggestions? That is the case of a film
released after its training. `blind_bench.py` measured it on three
models: three runs per level for `gpt-6-luna` and the app's
`gemini-3.1-flash-lite`, one for `gpt-6.3-astra`. "Told" is the same
model with the title, from the repeated bench above. The raw answers are
in `results/2026-12-15-blind/`.

| model | | L1 | L2 | L3 | told |
|---|---|---|---|---|---|
| `openai/gpt-6-luna` | obscure | +0.22 (0.20-0.24) | +0.32 (0.31-0.33) | +0.31 (0.29-0.33) | +0.31 (0.29-0.32) |
| | all 7 | +0.23 | +0.30 | +0.29 | +0.29 |
| | named the film | 18 of 21 | 21 of 21 | 21 of 21 | |
| `google/gemini-3.1-flash-lite` | obscure | +0.08 (0.06-0.10) | +0.18 (0.17-0.19) | +0.16 (0.14-0.17) | +0.14 (0.10-0.18) |
| | all 7 | +0.14 | +0.20 | +0.18 | +0.17 |
| | named the film | 12 of 21 | 21 of 21 | 21 of 21 | |
| `openai/gpt-6.3-astra` | obscure | +0.35 | +0.35 | +0.35 | +0.35 |
| | all 7 | +0.32 | +0.32 | +0.32 | +0.30 |
| | named the film | 7 of 7 | 7 of 7 | 7 of 7 | |

The bracket is the lowest and highest of the per-run means.

Split by whether the separate call named the film, per answer:

| model, level | named it | did not name it |
|---|---|---|
| `gpt-6-luna`, L1 | obscure +0.21 (9 answers, 3 films), all +0.23 (18 answers, 6 films) | obscure +0.23 (3 answers, 1 film), all the same |
| `gemini-3.1-flash-lite`, L1 | obscure +0.06 (6 answers, 3 films), all +0.13 (12 answers, 5 films) | obscure +0.10 (6 answers, 3 films), all +0.14 (9 answers, 4 films) |

At L2 and L3 every model named every film, so those levels have no
"did not name it" column. At L1 Luna failed to name only *Wave Twisters*.
Flash-lite failed on *Wave Twisters* and *The Seventh Continent* every
time, and on *Avalon* and *The American Astronaut* some of the time. The
right-hand column is one film for Luna and four for Flash-lite. That is
an anecdote, not a measurement.

What this supports:

* **The overview alone loses a third or more.** Luna drops from +0.31 to +0.22
  on the obscure four, and Flash-lite from +0.14 to +0.08. Astra loses
  nothing, and it named every film from the overview alone.
* **L2 recovers all of it.** Luna at L2 is level with Luna told.
  Flash-lite at L2 is a little above itself told (+0.18 against +0.14),
  at the top of its told range. The facts may help it where the title
  alone misleads it: runtime 47 minutes and the keyword "silent film" for
  *The Call of Cthulhu*. That is a guess from one model and three runs.
* **L3 adds nothing.** It is level with L2 or a little below. TMDB has
  no reviews for *Avalon*, *The Call of Cthulhu*, *The Seventh
  Continent* or *Wave Twisters*, and one for *The American Astronaut*.
  So L3 is L2 for four targets, and differs from it on one obscure
  target only.

What it does not support:

* **It does not measure a film the model has never heard of.** L2 names
  the director and the cast, and with them every model named every
  film. A film released after training would not be named, although its
  director and cast would still be known. The only answers given without
  the film named are the L1 column above, and there are too few.
* **The L1 numbers rest on less of the answer.** At L1, 0.70 of
  Flash-lite's suggestions and 0.86 of Luna's are in the keys, against
  0.96 and 0.92 when told. Blind answers wander further, and their
  unrated titles are pooled. Rating them may move the L1 column.
* **Flash-lite names the film itself.** It did so 19 times in 63 blind
  answers, though the question says not to. Those were dropped before
  scoring. Luna did it 3 times, all at L1. Astra never did.
* **The recognition call is a separate guess.** Flash-lite twice named
  *Funny Games* for *The Seventh Continent* at L1, and suggested *The
  Seventh Continent* itself in the answer to the same description.

**The knowledge edge.** `knowledge_edge.py` asked for the director of
46 films, the two most voted on TMDB for each month from January 2025 to
November 2026. One run each:

| quarter | `gpt-6-luna` | `gemini-3.1-flash-lite` |
|---|---|---|
| 2025 Q1 | 6 of 6 | 5 of 6 (1 unknown) |
| 2025 Q2 | 6 of 6 | 6 of 6 |
| 2025 Q3 | 6 of 6 | 5 of 6 (1 unknown) |
| 2025 Q4 | 6 of 6 | 5 of 6 (1 wrong) |
| 2026 Q1 | 6 of 6 | 2 of 6 (1 wrong, 3 unknown) |
| 2026 Q2 | 6 of 6 | 2 of 6 (4 unknown) |
| 2026 Q3 | 6 of 6 | 1 of 6 (5 unknown) |
| 2026 Q4 | 4 of 4 | 1 of 4 (3 unknown) |

Flash-lite falls below half in 2026 Q1. Mostly it says "unknown" rather
than guess. Luna never falls below half, and so this test cannot find
its edge. Most of these films had their director announced a year or
more before release, and the question asks only for the director. Luna's
premise for *Godzilla Minus Zero* (November 2026) reads "Plot details
have not been announced", so what it knows of that film is the
announcement. Seven Luna calls were refused by OpenRouter's rate limit
for new accounts (HTTP 429) and asked again. Telling a film known from
one only announced needs films that were not announced long before, or
a scored premise.

**What follows.** For a film the model cannot name, describe it at L2.
L3 costs more words and gained nothing here. The experiment that would
settle the blind case is L2 on films released after the model's
training, or L2 with the director and cast left out.

**The model.** Luna is in the best group on the obscure four and on all
seven. It costs under a tenth of what GLM and Qwen cost per answer, and
is the fastest of the group. It doubles the obscure lift of the model the
app asks today. Astra is 0.03 better, at 35 times the cost. If the
function must stay on a Google key, Gemini 3.8 Flash is the choice:
about 0.02 behind Luna, at 14 times Luna's cost and nearly twice its
time.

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

On 2026-12-15 *Un Chien Andalou* was rated `match` 3 and folded into
the key: it shares the era and the silence, and nothing a viewer loved.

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

* **The app still asks `gemini-3.1-flash-lite`.** The repeated bench of
  2026-12-15 puts it last of six. Changing the model is a change to
  `xtremio-xervice/functions/similar.js` and its key, not to this lab.
* **The bench asks as the app does.** Since 2026-12-14 it sends no
  sampling parameters, and Gemini gets the function's `responseSchema`.
  The 2026-09 tables were taken at temperature 0.7. The vibe sort was
  taken at 0.3. The Claude models named `-5` got none.
* **The sort does not predict the bench.** On 2026-12-15 the model the
  app asks scored with the best on both lists and last on the bench.
* **One rater rated everything.** A second rater on a sample would say
  how much of a row is the rater's taste. The rater is also one of the
  models screened.
* The **series question** has never been measured. Every target is a film,
  and rating a key for a series target is the work that would fix it.
* 252 suggestions are left in the unrated pool (`pool_unrated.json`,
  which is not committed) after the 2026-12-15 runs. 88 come from the
  repeated bench, 95 only from the blind runs, 55 from the nameless
  runs, which wander further than a told answer, and 12 from the T2
  runs. Two are older.
* **Six films the models do not know have keys now** (`keys_recent/`,
  the 2026-12-15 round on them). The other films in
  `results/2026-12-15-unknown/unknown_films.tsv` have none.
* **The recent keys' pool holds 41 titles again.** The 256 titles from
  the 2026-12-15 round on six films were rated and folded in the same
  day. The fact variants of the same day added 41 (`pool_unrated_recent.json`).
* **The fact variants' answers are partly unrated.** 52 titles named
  on the older films and 41 on the recent ones. 17 were new to
  `pool_unrated.json`, which holds 269 now.
* **The fact sources' answers are partly unrated.** The C, W and CW
  answers of 2026-12-15 named 177 unrated titles, 107 distinct.
  `pool_unrated.json` now holds 281, and `pool_unrated_recent.json` 95.
* **W on a film without a Wikipedia article is unmeasured.** All 13
  films here have one. The small films no model knows may not.
* **Deciding outside the model whether to send the facts is
  unmeasured.** A knowledge probe first, then the question with or
  without the facts. The model's own `knows` cannot decide it (the
  2026-12-15 section on three ways of sending the facts).
* **The facts with the title are unshipped.** They lift Flash-lite by
  0.08 on the obscure four and cost Luna nothing (the 2026-12-15 section
  on the title with the facts). The function would need TMDB to send
  them.
* The series table above is **one run per column**. A claim that one question or
  one model beats another needs the repeats and the paired sign test that
  `model_bench.py` does, not this.
