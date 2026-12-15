# xtremio-xervice

This service pairs a television with files in a Google Drive, over a QR
code. Beside that it serves the manifest that Drive plays are tracked
under, the "More like this" answers ([below](#more-like-this)), a title's
scores ([Ratings](#ratings)) and what is kept for a signed-in account
([Your account](#your-account)). It is served at
`https://xtremio-xervice.web.app`.

The television cannot run the Google Picker, which is web-only. Nor can it
hold an OAuth client secret, because it is an app anybody can unpack. So
the phone does the picking, and this service does the two things that
need the secret: turning an authorization code into tokens, and turning a
refresh token into an access token.

**This is a proof of concept.** What it is proving is one thing: that
this flow can produce a *working ranged read* of a file in somebody's
Drive. Everything the app needs after that is the same call, repeated.

## The flow

| step | who | what |
|---|---|---|
| 1 | app | `POST /session` → a session and the link a QR carries |
| 2 | phone | opens `/link?s=…`, signs in with `drive.file` |
| 3 | here | `/oauth/callback` exchanges the code, keeps the tokens on the session |
| 4 | phone | `/pick?s=…` draws the Picker; the viewer chooses **one file or several** |
| 5 | app | `GET /session/{id}` collects, **once** — the session is then deleted |
| 6 | app | `POST /refresh` when the access token ages out mid-film |

A television draws the QR for step 2, and a phone opens that link itself.
That is the only place the two shapes differ, and the one thing the
service is told about it (see *Two shapes* below).

Nothing of a pairing is stored long-term. A refresh token lives here for
the minutes between a phone signing in and a television collecting it.

## What a session carries

`GET /session/{id}` answers a `ready` session with the tokens and the
files:

```json
{
  "status": "ready",
  "refreshToken": "…",
  "accessToken": "…",
  "accessExpiresAt": "2026-09-25T21:00:00.000Z",
  "files": [
    {"fileId": "…", "name": "S01E01.mkv", "mimeType": "video/x-matroska"},
    {"fileId": "…", "name": "S01E02.mkv", "mimeType": "video/x-matroska"}
  ]
}
```

`files` is the list, in the order the viewer picked them.

## Two shapes, and the hand-back

`POST /session` takes `{"shape": "tv" | "phone" | "desktop"}` (anything
else is `tv`). That is the only thing this service knows about which kind
of device asked.

A television's viewer looks up at the screen, so the pick page ends with
"on the way to your television" and stops. A phone's viewer was handed to a
browser *by the app on the same phone*, and stopping there leaves them in a
browser with nothing to do. So for those sessions the page navigates to
`stremio:///pair` when the picking is done, which brings the app back to the
front.

The app **does not act on that link**. It already drops a `stremio://`
link with no host (those are the official Stremio clients' own in-app
routes). So the scheme gains no second meaning, and a launch link the
platform replays on a cold start days later is dropped then too. The whole
effect is the platform switching tasks. The URL is this service's constant
(`HAND_BACK_LINK`) and never the app's to send, because a page on this
origin navigating to a client-supplied URL, with a signed-in viewer in front
of it, is an open redirect.

Only a build that asked for the hand-back ever sends `phone`. That is what
makes it safe to navigate to a custom scheme: the app that asked is the app
on the device. The confirmation is drawn and a **Back to Xtremio** button shown
before the navigation is attempted, so a browser that refuses to follow a
custom scheme without a tap leaves a page that says what happened and offers
the tap.

## The addon manifest, which offers nothing

`/manifest.json` is a Stremio addon manifest (`public/manifest.json`)
declaring `stream` for `movie` and `series` ids, and every `/stream/**` is
rewritten to one static `public/no-streams.json`, `{"streams":[]}`, cached
for a day. No function runs for either.

It exists for the app's Drive plays. stremio-core keeps a play's progress
(the resume position, the watched mark, Continue Watching, the up-next)
only when the player was loaded with a stream request. That request names
the addon the stream came from. A Drive file came from this service, so the app names
this manifest (`driveStreamRequest` in `lib/core/drive_playback.dart`)
rather than borrowing an installed addon that never offered the file. The
core then asks it for the next episode's streams like any addon, and gets
the static empty answer. The app finds the next episode's Drive file
itself. It is not meant to be installed, and installing it adds
nothing.

## More like this

`GET /similar/{type}/{id}` (a Cinemeta id, `movie` or `series`) answers
`{"titles": [{title, year, kind, why}, …], "version": 2, "model": "…"}`:
what a model suggests watching after that title. It is its own function
(`functions/similar.js`) with its own secrets, so a model's outage cannot
touch pairing. The question is built here from what the catalogues hold
for the id, so nobody can put their own text through the keys. The first
answer for a title is stored in Firestore under the title and served to
everyone after: one model call per title, until the model or the question
changes. There is no "ask again". `tool/recommendations/README.md` says
how the model and the wording were chosen.

**The question** is the title's name and year from Cinemeta, then what is
known about the title: a summary, year, genres, runtime, language,
country, director, writers, six actors, main subject and what it is based
on. A series also says who created it and how many seasons it has. The
model is told to answer from what it knows of the title and to use the
facts only when it does not know it. Without them a title newer than the
model is answered about another film, the one its name suggests.

**The facts come from Wikipedia and Wikidata** (`functions/wiki.js`,
`FACTS_FROM` in `similar.js`): the Wikidata item that carries the title's
IMDb id, a few of its statements, and the lead of its English Wikipedia
article, up to about 900 characters. A title with no English lead gets
the lead of another language's article instead: the one in the title's
original language when there is one, otherwise the largest Wikipedia
that has it. That lead is sent in its own language, the model is told to
answer in English all the same, and the stored answer says which
language it was (`factsLang`). About six new films in a hundred are in that
case. They are kept in Firestore
(`wiki/{type}_{id}`): 90 days for a title from before last year, 7 days
for a newer one, 3 days for "Wikidata has no such item", and 1 day when
another language's article could not be fetched (the statements are kept
and used meanwhile). A lead in Chinese or Japanese is cut at about 300
characters and one in Thai, Lao, Khmer or Burmese at about 450, which
cost about what 900 English ones do. A title they
have nothing for is asked about by name alone.

Why those two:

- The bench measured them against TMDB's facts and found no loss
  (`tool/recommendations/README.md`, 2026-12-15).
- TMDB's API terms forbid TMDB content "in connection with … a machine
  learning (ML) or artificial intelligence (AI) based Application". So
  nothing from TMDB goes into the question, and the function holds no
  TMDB key.
- Cinemeta's description of a title is often TMDB's overview word for
  word, so it does not go into the question either. Only the name and the
  year do.
- Wikipedia's text is under CC BY-SA 4.0 and Wikidata's statements are
  CC0. The lead is sent to the model and is not shown to anybody. Whether
  that use calls for a credit to Wikipedia in the app is not settled
  here. An About line naming Wikipedia and Wikidata as sources would cost
  little.

**Wikimedia's request limits** are counted a minute, across all its sites
together, and a title takes four requests, at most five. A caller with a generic
User-Agent gets 10 requests a minute for its address. One whose
User-Agent follows Wikimedia's policy (a name, a version and a contact: a
website or an email address) gets 200. `USER_AGENT` in `wiki.js` names
this service and the repository as its contact, which is that form. An
email address joins the contact when `WIKIMEDIA_CONTACT` holds one
(`functions/.env`, which Firebase loads into the function); the source
names none. The contact goes to Wikimedia's two hosts in that one header
and nowhere else: not to a model, the catalogue, a log or a stored
document. `firebase deploy` runs `functions/predeploy.js` first, which
refuses while `USER_AGENT` is not of that form: at 10 a minute, shared
with whatever else leaves Google's addresses, most titles would be
answered by name alone. A fetch that fails holds that title back
15 minutes. A 429 that cannot be waited out holds every title back for as
long as it says (`wiki/_limit`), since the limit is on the caller.

**Which ids are titles.** Cinemeta answers an episode's id, and a series'
id asked for as a film, with an entry that looks like a title. So its
entry must say the kind asked for, and either carry the id as its own
`imdb_id` or have a Wikidata item that is a film or a series as asked. An
item that is an episode or a season is refused (404) whatever Cinemeta
says. The lead is used only from the title's own article: not when the
link was a redirect, a disambiguation page or a list.

An item of the other kind is refused too, with one exception. Cinemeta
lists a live special as a film where Wikidata calls it a television
series. That is one title under two words, so it is answered when
Cinemeta's entry carries the id as its own `imdb_id` and has the item's
name. Both are needed: Cinemeta answers a series' id asked for as a film
with the series' name and no `imdb_id`, or with the id under another
film's name. `test/fixtures/wiki-kinds.json` holds real cases of each.

**What a model wrote is checked.** At most ten entries. A title or a
reason with a web or email address, markup or a control character in it,
or longer than 150 and 200 characters, is not kept: the entry is dropped
for its title, and the reason alone for the reason. A kind is `film`,
`series` or none. Both models are capped at 4000 output tokens, reasoning
included; an answer has taken 1667 at most.

Another source of facts, such as a web search for the titles Wikipedia
does not cover, would be one more entry in `SOURCES` in `similar.js` and a
name after `wiki` in `FACTS_FROM`.

**Two models.** GPT-6 Luna is asked at OpenAI (`OPENAI_API_KEY`), for a
JSON schema. When that fails (an error, a refusal, an answer of the wrong
shape, or its share of the time gone), a first ask goes to Gemini
(`GEMINI_API_KEY`) with the same question. That answer is stored as
Gemini's, so it is re-asked by itself, below.

**A first ask has the caller's wait less 2 seconds**, from the request
arriving to the answer written. The caller says its wait in whole seconds
as `?wait=30`, which the app does: the budget is then 28 seconds. A
caller that says nothing has 18, because the app's releases up to 0.1.40
wait twenty and say nothing. A wait only lengthens the budget, and by no
more than a wait of 35 would: a short one would make the model give up
and Gemini answer, two answers paid for one title. Nothing stored and no
count depends on it.

Cinemeta has up to 4 of the seconds and the facts up to 4. The last 4.5
are Gemini's and the write's. The model has what is between: of 18
seconds, 13.5 less what Cinemeta and the facts took, about 12 as a rule;
of 28, about 22. Its median answer is 7.5 seconds, and on the day of the
deploy 4 first asks in 18 ran out of 12. Slow facts shorten the model's
wait, never the viewer's.

A caller that hangs up does not stop the ask. The answer is still
written, and the next request for the title reads it.

**A day's spend is counted.** At most 3000 first asks a day
(`FIRST_ASK_CAP`, counted in `similarAsks/{day}` when the model is about
to be asked) and 2000 re-asks, about $3 at $0.0006 an answer. Past the
first-ask cap a title nobody has asked about yet answers 503 with
`Retry-After` until the next UTC day; stored answers are served as ever.
An id that is no title is refused before it is counted.

**Changing the model or the question** is: change `MODEL`, or the wording
and `QUESTION_VERSION`, in `functions/similar.js`, deploy, done. Every
stored answer names the model that gave it and the question version it
answered. A read that finds another model's answer, or one to an earlier
question, serves it at once and queues the title
(`similarRevalidate/{doc id}`), and that is all the request does. A
scheduled function, `similarRevalidate` (every ten minutes, europe-west1,
the same two secrets), takes up to fourteen queued titles a pass,
oldest first, claims each as a first ask does, asks the model (never the
fallback) and replaces the stored answer when it lands. A failed re-ask
leaves the old answer, and the title stays queued for three passes. The
re-ask is not work after the response: on 2nd-gen functions that runs with
the CPU throttled once the response is flushed, and can be stopped at any
moment. At most 2000 re-asks a day are spent (`REASK_CAP`, counted in
`similarReasks/{day}`). 144 passes of 14 is 2016, so the counter is what
holds it. A switch therefore trickles through the titles people actually
open rather than spiking the bill: at about $0.0006 an answer that is at
most $1.20 a day, and 100,000 stored titles would take fifty days and $60
if every one were opened. Past the cap the queue waits for the next day.
A re-ask is counted when the model is about to be asked, so a title that
never gets that far costs nothing against the cap. Each title has 32
seconds in a pass, and a pass starts none it could not finish inside 480,
a minute short of the function's nine.

An answer given with no description of the title is looked up again, by
the same queue, on one of two schedules. Wikidata had nothing: after
fourteen days, three times, and then the answer stands. Wikimedia could
not be reached, which says nothing about the title: after a day, then
two, four, eight, and every fourteen days from there, for as long as the
title has no description. Either way the pass looks for the facts first
and asks the model only when it has some to give: the same question by
name would buy the same guess.

An answer built from the facts of a title from this year or the last is
asked once more after ninety days, when the article has grown and the
model may know the film. That is one more answer per new title opened: a
few thousand a year at most, a few dollars.

The stored documents keep the `v1_` prefix they have always had (`STORE`).
Only an answer of another shape would need a new one, and that is the one
change that drops what is stored.

The edge keeps a current answer a day and serves it for a week beyond that
while it fetches a fresh copy (`stale-while-revalidate`), so a replaced
answer reaches the edge within a day. An answer about to be replaced is
kept ten minutes, so the replacement is picked up soon after it lands.

## Cast and crew, and a person's titles

`functions/credits.js` answers two routes from TMDB, through
`functions/tmdb.js`, the one file that talks to TMDB. Both are open, as
`/ratings` is, and both are their own function, `credits`.

### `GET /credits/{movie|series}/{tt…}`

A title's whole cast and crew, by its Cinemeta id.

```json
{"cast": [{"id": 17419, "name": "Bryan Cranston", "character": "Walter White",
           "photo": "/7Jah….jpg", "episodes": 62}],
 "crew": [{"id": 66633, "name": "Vince Gilligan", "section": "creating",
           "job": "Creator", "photo": "/z3E….jpg"}],
 "imageBase": "https://image.tmdb.org/t/p/",
 "fetchedAt": "2026-12-15T12:00:00.000Z"}
```

- `id` is TMDB's id for the person, an integer, and what `/person` takes.
  It can be `null`; such a person has no page.
- `cast` is in billing order, at most 150. `character` can be `null`.
- `crew` has each person once per section, with their jobs there joined
  by a comma (`"Screenplay, Story"`, at most three). `job` is TMDB's
  wording, for display, and can be `null`. `section` is one of the keys
  below, never `acting` or `self`. The entries come in section order:
  directing, writing, creating, producing, other.
- Every director, writer, creator and producer kept is listed. `other`
  stops at 40, heads of department first: director of photography,
  composer, editor, production design, costume design, casting.
- `episodes` is there for a series only: how many episodes the person is
  in. A series lists the people of all its episodes together, the
  regulars first.
- A series' creators are in `crew` under `creating`, with the job
  `Creator` and no `episodes`. They come from the series itself (TMDB's
  `created_by`): its list of episode credits has them only as writers,
  directors and producers. A series stored before they were kept is
  fetched again the next time it is asked for.
- `writing` is who wrote the title and who wrote what it was taken from
  (`Novel`, `Characters`). Which of them head a list is for the reader
  of this answer to decide, by `job`. A lyricist, a storyboard artist and
  the writers' assistants, which TMDB files under Writing, are `other`.
- `photo` is a path, or `null`. The picture is at
  `imageBase + size + photo`, where size is one TMDB names: `w185` for a
  face in a row, `h632` for a portrait.
- A title TMDB does not know is `404 {"error": "no such title"}`. So is
  one TMDB flags as adult.

### `GET /person/{id}`

A person and their titles, by the `id` from `/credits`.

```json
{"id": 55934, "name": "Taika Waititi", "knownFor": "directing",
 "photo": "/tQe….jpg", "born": "1975-08-16", "died": null,
 "birthplace": "Wellington, New Zealand", "biography": "…",
 "imdb": "nm0169806",
 "sections": [
   {"key": "directing", "label": "Director", "titles": [
     {"id": "tt2584384", "type": "movie", "name": "Jojo Rabbit",
      "year": 2019, "poster": "/7GsM….jpg", "role": "Director"}]},
   {"key": "acting", "label": "Actor", "titles": [
     {"id": "tt11691774", "type": "series", "name": "Our Flag Means Death",
      "year": 2022, "poster": "/…jpg", "role": "Blackbeard", "episodes": 18}]}],
 "partial": false,
 "imageBase": "https://image.tmdb.org/t/p/",
 "fetchedAt": "2026-12-15T12:00:00.000Z"}
```

- `sections` are in the order to show them. The one the person is known
  for is first (`knownFor` names it), and `self` is last. A section with
  no titles is not sent, so the list can be empty.
- The keys and their headings:

  | `key` | `label` | What is in it |
  | --- | --- | --- |
  | `acting` | Actor | Parts played, voices included |
  | `directing` | Director | Director, co-director, series director |
  | `writing` | Writer | What TMDB files under Writing, less lyrics, storyboards and the writers' staff |
  | `creating` | Creator | Series created |
  | `producing` | Producer | Every kind of producer |
  | `other` | Other crew | Every other job, assistant directors and casting included |
  | `self` | As themselves | Talk shows, documentaries, archive footage |

  `label` is English. The app can show its own words by `key`.
- A title is once in a section and can be in several sections. Within a
  section the newest is first, a title not out yet before those, and a
  title with no date last.
- `id` and `type` are a Cinemeta id and `movie` or `series`: what the
  details screen opens. `year` can be `null`, and so can `poster` and
  `role`.
- `role` is the character in `acting` and `self`, and the job elsewhere,
  in TMDB's words. Several are joined by a comma, at most three.
- `episodes` is there for a series when TMDB counts them.
- `poster` is a path like `photo`: `imageBase + "w342" + poster`.
- `born` and `died` are `YYYY-MM-DD` or `null`. `biography` is at most
  600 characters, cut at a sentence, or `null`. `imdb` is the person's
  IMDb id, or `null`.
- A person TMDB does not know, or flags as adult, is
  `404 {"error": "no such person"}`.

**`partial`.** TMDB lists a person's titles by its own ids and the app
opens a title by its IMDb id. Wikidata is asked first, about all of them
in one request, and has between a third and nine tenths of them. TMDB is
asked for the rest and has no way to ask for several at once, so each of
those costs a request the first time anybody's list has it. A request
spends at most 8 seconds on that. When it runs out it answers with the
titles it has and says `"partial": true`. **The app shows what it got
and asks the same URL again after a few seconds**, until `partial` is
false. Each ask goes on where the last stopped. A partial answer is
`Cache-Control: no-store`.

`partial` can stay true for longer than a few seconds, so the app stops
asking after a few tries and shows what it has. That happens when TMDB
refuses for asking too fast, when it is failing, and when the hour's
count is spent. The server then rests that list a minute, and answers
with what it has without asking TMDB. A few titles TMDB keeps failing on
are given up after an hour of trying, and the person is then whole. That
needs TMDB to be answering for other titles meanwhile: one of the same
pass, or, when every one of them failed, the film TMDB's documentation
uses as its example. With TMDB failing for that too nothing is given up,
however few titles are left.

A title with no IMDb id is left out, since the app could not open it.
So is a title TMDB flags as adult, and a credit that is only thanks.

### Measured, 2026-12-15

With the real key, from this machine:

| | Titles | Requests | Seconds |
| --- | --- | --- | --- |
| A title's credits, first ask | | 2 | 0.15 to 0.3 |
| Greta Gerwig, translating by TMDB alone | 69 | 69 | 2.7 |
| Stephen Colbert, translating by TMDB alone | 141 | 141 | 3.6 |
| Christopher Lee, translating by TMDB alone | 392 | 392 | 12.3, so two asks |
| Anybody, once stored | | 0 | under 0.01 |

First asks through the route's own code with nothing stored, and nothing
of the person cached at TMDB's edge. Each person was asked one way only,
since the first ask warms TMDB's edge for the second:

| | Titles | From Wikidata | Requests to TMDB | Seconds |
| --- | --- | --- | --- | --- |
| Wikidata first | 210 | 74% | 55 | 3.5 |
| Wikidata first | 263 | 71% | 81 | 3.7 |
| Wikidata first | 291 | 67% | 107 | 4.5 |
| Wikidata first | 192 | 33% | 150 | 5.5 |
| TMDB alone | 187 | | 188 | 4.9 |
| TMDB alone | 232 | | 233 | 5.7 |
| TMDB alone | 283 | | 284 | 7.3 |
| TMDB alone | 289 | | 290 | 7.0 |

- **Wikidata.** One query for the whole list took 0.5 to 2.7 seconds,
  and 3.7 twice. On nine people it had the IMDb id for 33% to 93% of
  the titles, most often about two thirds. Where Wikidata and TMDB both
  answered, in 150 sampled titles, they agreed on every one. It refused
  nothing.
- Wikidata is given one second alone. After that TMDB is asked as well,
  the least known titles first, so a slow query costs the viewer that
  second and no more. A Wikidata that has still not answered when every
  title has its id is not waited for, and what it says later is dropped.
- The query is a POST with the list in its body: 500 ids make some
  seven thousand characters, too many for a URL. Three lists of 500 ids
  answered that way in 0.5 to 1.0 seconds, 3.5 once, and once with a
  502, after which the same list answered.
- Once Wikidata has answered for a person's list it is not asked about
  that list again. A list still being translated is fetched afresh
  within a day, and Wikidata is asked again then.
- TMDB runs 20 requests at a time, for the whole instance. With nothing
  cached at TMDB's edge that translated 392 titles in 12.3 seconds with
  no refusal. 40 at a time drew 19 refusals (429) in 763 requests.
- At most 500 titles are kept for a person, the best known by TMDB's
  vote count, so the cut falls on walk-on parts.
- Of the titles with an IMDb id, Cinemeta knew every one in two samples
  (186 of 186). Between 3% and 20% of a person's titles have no IMDb id,
  nearly all of them with fewer than five votes on TMDB.
- A stored person is 20 to 150 kB in Firestore, and an answer 18 to
  80 kB.

### What is stored, and for how long

TMDB's API terms allow nothing to be kept longer than six months. No
lifetime here is longer. Nothing is served more than 180 days after its
oldest part was fetched, even when TMDB cannot be reached, and
`Cache-Control` never names more seconds than an answer has left.

| Collection | What | Used | Deleted |
| --- | --- | --- | --- |
| `tmdb/{type}_{tt…}` | A title's record, cast and crew | 90 days; 7 for a title from the last year; 3 for "TMDB does not know it" | 177 days after TMDB's id for it was found; 30 for "does not know it" |
| `tmdbPeople/{id}` | A person and their titles | 60 days for somebody who has died; 7 for the living; 3 for "no such person" | 177 days after its oldest part was fetched |
| `tmdbPairs/{movie\|tv}_{id}` | One title's IMDb id, from TMDB | 169 days; 14 for "it has none" | 177 days; 14 |
| `wikidataPairs/{movie\|tv}_{id}` | One title's IMDb id, from Wikidata | a year | a year |
| `tmdbAsks/{hour}` | The hour's counts | | 2 hours |
| `rate/{hour}-tmdb-{caller}` | One caller's counts that hour | | 2 hours |

- **A record is as old as its oldest part.** A person's list holding an
  IMDb id that TMDB gave another list five months ago has a month left,
  whatever its own lifetime. So an id is put into a list only while it
  has more than eight days left. A title's record is as old as TMDB's
  own id for it, which is used again for 80 days and then looked up
  afresh.
- **An id from Wikidata is Wikidata's.** Its statements are CC0. It is
  stored apart, says `source: "wikidata"`, is kept a year so that a
  correction arrives, and ages no list. Where TMDB's own answer is
  stored and fresh, TMDB's is used. Wikidata's is taken only when it
  gives exactly one title id for the TMDB id.
- **Each is stored from its own answer.** Both can answer for one title
  in the same request. The list keeps whichever came first.
  `wikidataPairs` is written from what Wikidata said and `tmdbPairs`
  from what TMDB said, so nothing of TMDB's is kept as Wikidata's.
- **Deleted, not only ignored.** Every document carries `expiresAt`,
  and Firestore's TTL policies remove it then
  ([Setting it up](#setting-it-up) has the commands). Firestore deletes
  "typically within 24 hours" after that time, so the time is three
  days short of the six months. A record found too old when read is
  deleted at once.
- A person whose list is still being translated is worked from for a
  day, then fetched again.

At the edge: a current answer is kept a day. One served because TMDB
could not be asked is kept ten minutes. A 404 is kept an hour. A partial
answer and a failure are not kept.

### What a caller can cost

TMDB asks no money, so the cost is requests, time and writes.

- **Each UTC hour counts what is fetched for the first time**: 2,000
  titles, 600 people and 40,000 id translations asked of TMDB. Past a
  count nothing new of that kind is fetched that hour. What is stored is
  still served, and a new title or person is `503`.
  - An honest busy hour stays under it. A hundred viewers who each open
    ten titles and three people nobody opened before are 1,000 titles,
    300 people and about 30,000 translations.
  - A spent hour is about 45,000 requests to TMDB, 12 a second on
    average. One instance was measured at 32 a second with no refusal,
    and TMDB's own limit is some 50 a second for an address.
  - In Firestore it is at most 42,600 documents written. At $0.09 to
    $0.18 for 100,000 writes that is under eight cents an hour, and
    under two dollars a day for somebody who spends every hour's count.
- **Each caller has a count of its own**: 120 titles, 50 people and
  4,000 translations an hour. Past it the answer is `429`. The caller is
  the first address of `X-Forwarded-For`. It is stored as a digest keyed
  with a value derived from the function's TMDB key, with the hour in
  it. A plain digest of an address can be undone by trying every
  address, and this one cannot without the key.
- **One instance has at most 20 requests open to TMDB**, whoever asked,
  and the function runs at most two instances, of 512 MiB each.
- **Two asks at once for one person are one fetch** in an instance.
  Across instances both work, and neither undoes the other's.
- An id that IMDb could not have given (fewer than seven digits) and a
  person id of more than eight digits are `400` before anything is
  counted or stored.
- A failed fetch holds that title or person back for 15 minutes and
  serves what is stored. A count that says no, or cannot be written,
  holds nothing back.

**What a determined abuser can still do.** A caller can write
`X-Forwarded-For` itself and so get a fresh count for every request.
What stops that caller is the hour's count for everybody. Spending it
closes the routes to *new* titles and people for the rest of that hour,
and has to be done again every hour. Nothing stored is lost by it, no
person is left looking whole with titles missing, and the cost is
bounded: at most 2,000 title and 600 person documents and 40,000 id
documents an hour.

**Which address can be trusted is not settled.** Google's front end
appends addresses of its own to `X-Forwarded-For`, and how many differs
between Hosting and the function's own address. The function logs how
many entries the header holds, once for each number an instance sees on
each way in, as `credits: x-forwarded-for holds 2 entries (hosting)`. It
logs that number and nothing else of the header. Send one request with a
made-up `X-Forwarded-For` and one without, read the two numbers, and
the entry the caller cannot write is the one counted from the right.
`clientOf` in `credits.js` is then the one place to change.

### TMDB's terms

- An app that shows TMDB's data must show TMDB's logo, less prominent
  than its own, and the notice "This application uses TMDB and the TMDB
  APIs but is not endorsed, certified, or otherwise approved by TMDB."
  **The app owes this from the release that shows these routes.**
- TMDB content may not be used with a machine-learning or AI application.
  `similar.js` and `wiki.js` load neither `tmdb.js` nor `credits.js`, the
  `similar` functions hold no TMDB key, and tests hold all of it.
  `tmdb.js` does load `wikipairs.js`, which uses `wiki.js` to ask
  Wikidata's query service. That road is one way: only TMDB's numeric
  ids go out to Wikidata, and nothing comes back into `wiki.js` or
  reaches a model.
- The free licence is for non-commercial use.
- The test fixtures are invented, in TMDB's shape. A real answer in the
  repository would be TMDB's content kept past six months.

The secret, `TMDB_API_KEY`, is a v4 read access token, sent as a header.
A v3 key also works, but TMDB takes it only in the query string, so prefer
the token. It is bound to the `credits` function and to no other. **It
must be set before the next deploy**, which otherwise fails on the
missing secret.

## Ratings

`GET /ratings/{type}/{id}` (a Cinemeta id, `movie` or `series`) answers a
title's scores from [MDBList](https://mdblist.com):

```json
{"imdb": {"score": 8.1, "votes": 673852}, "tmdb": {"score": 7.6, "votes": 10114},
 "tomatoes": {"score": 97, "votes": 102}, "popcorn": {"score": 90},
 "fetchedAt": "2026-10-03T12:00:00.000Z"}
```

IMDb and TMDB are out of ten. The Tomatometer (`tomatoes`) and the
Popcornmeter (`popcorn`) are percentages. A source with no score is `null`,
and `votes` is there only where MDBList states it. It is its own function (`functions/ratings.js`) with
its own secret, `MDBLIST_API_KEY`. The MDBList URL is built from the type
(`movie` → `movie`, `series` → `show`) and an id that must match
`tt` and digits, so nothing else can be asked through the key.

The answer is stored in Firestore (`ratings/{type}_{id}`) and served for
seven days, or one day when MDBList had no score at all. The edge keeps it
a day. MDBList's free tier is a daily request count. A `429` writes the
reset it names to `ratings/_limit`, and no title is fetched again until
then. Any other failure holds that title back an hour. Either way the
answer is the stored one however old, or else every score `null` with
`fetchedAt: null`, kept at the edge ten minutes. It is never an error
status and never a retry.
Two first requests for a title pay for one fetch. The key travels in the
query string, so neither the URL nor a fetch error's text is ever logged.

Tests: `cd functions && npm test` (Node's own runner; no install needed).

## Your account

`POST /identity` takes `{"authKey": "…"}`, the session key of a device
signed in to Stremio. It answers `{"token": "…", "expiresAt": "…"}`: a
token of this service's own, good for an hour, naming the account's
Stremio user id. The routes that keep something for an account take it as
`Authorization: Bearer …`. A missing, forged or expired one is `401`, and
renewing is the same call again. It is its own function
(`functions/account.js`) with its own secret, `IDENTITY_KEY`, which signs
the tokens (HMAC-SHA256). A token carries its own expiry, so nothing about
a session is stored.

The function asks Stremio whose key it is, with the request stremio-core
itself sends: `POST https://api.strem.io/api/getUser` with
`{"type": "GetUser", "authKey"}`. It reads one field of the answer, the
user's `_id`. **The auth key passes through here once per
token, to prove who you are, and is not kept**: not stored, not logged,
not in the token. Nor is the e-mail Stremio answers with. A log line names
an account by the first twelve hex of its id's SHA-256 at most.

**Faces.** `GET /faces` answers what the account has said about titles,
`{"faces": {"<title id>": {"kind": "like" | "dislike" | "dismissed" |
"none", "at": <ms>}}, "clearedAt": <ms>}`. `PUT /faces` with the same
shape merges what a device sent into it and answers the result: newest per
title wins, and a title only one side has is kept. `DELETE /faces` empties
it and stamps `clearedAt`. No mark at or before that time is taken from
any device afterwards. The marks are kept in `faces/{user id}`, at most
five thousand. **Likes are stored under the Stremio user id in the
clear.** They are title ids and times and nothing else, and the app's
Settings deletes them.

**The Drive vault.** `PUT /vault/drive` with `{"refreshToken": "…"}` keeps
the account's Google Drive grant, the latest pairing's, and answers
`{"storedAt"}`. `GET /vault/drive` answers `{"refreshToken", "storedAt"}`
or `404`. `DELETE /vault/drive` forgets it. It is kept in `vault/{user id}`
**encrypted at rest**: AES-256-GCM under the `GRANT_KEY` secret, a random
IV per write, the user id as additional data so a sealed grant opens only
under its own account. The function opens it only to hand it to a device
holding a live token for that account, and never logs it. Revoking the
grant itself is Google's: myaccount.google.com/permissions.

**The trust statement.** The Stremio auth key transits xervice once to
prove who you are, and is not kept. Your likes are stored under your
Stremio user id in the clear, and your Drive grants encrypted at rest.
Delete them any time from Settings (the app's Settings -> Account has "Forget my
likes everywhere" and "Forget my Drive grants everywhere").

`/identity` is limited to thirty calls an hour per calling address (the
first address of `X-Forwarded-For`, which Hosting puts the caller in), and
every route behind a token to six hundred an hour per account, in the same
`rate` collection as the pairing limits.

## Why there is no App Check

App Check attests that a request came from a build Google Play
distributed. Every install of this app is sideloaded, from Drive or from a
GitHub release. So App Check would reject every real user while stopping
nobody. `/refresh` is useless without a refresh token this OAuth client
issued, and the only way to hold one is to have completed this flow with
your own Google account. What is left to defend against is **cost**, and
that is what the per-hour rate limits are for.

## Setting it up

The console work, once:

1. **APIs** — enable *Google Drive API* and *Google Picker API*. The
   second is easy to miss; the Picker will not load without it.
2. **OAuth client**, type *Web application*. Redirect URIs:
   ```
   https://xtremio-xervice.web.app/oauth/callback
   https://xtremio-xervice.firebaseapp.com/oauth/callback
   http://localhost:5000/oauth/callback
   ```
   JavaScript origins: the same three, without the path.
3. **Browser API key**, restricted by HTTP referrer to
   `https://xtremio-xervice.web.app/*`. This is the Picker's
   `developerKey`.
4. **OAuth consent screen**: External, and **published to Production**.
   In Testing, Google expires refresh tokens after seven days, which
   looks exactly like a bug a fortnight later. Only `drive.file` is
   requested, which is non-sensitive, so there is no verification to sit
   through.

Then the secrets and the two values the pages need:

```sh
firebase use xtremio-xervice
firebase functions:secrets:set OAUTH_CLIENT_ID        # the web client id
firebase functions:secrets:set OAUTH_CLIENT_SECRET    # its secret
firebase functions:secrets:set OPENAI_API_KEY         # for /similar: the model
firebase functions:secrets:set GEMINI_API_KEY         # for /similar: the fallback
firebase functions:secrets:set TMDB_API_KEY           # for /credits and /person: the v4 read access token
firebase functions:secrets:set MDBLIST_API_KEY        # for /ratings
# Signs the /identity tokens. Paste 32 random bytes, base64, at the prompt
# (`openssl rand -base64 32`). Changing it refuses every token out until
# the device renews it, which it does by itself on the refusal.
firebase functions:secrets:set IDENTITY_KEY           # for /identity
# Seals the Drive vault: 32 random bytes, base64, the same way. Keep it:
# a new one cannot open what the old one sealed, and every account's
# vault reads as unreadable until its next pairing writes it again.
firebase functions:secrets:set GRANT_KEY              # for /vault/drive

# The pages carry two public values; neither is a secret.
sed -i "s/__CLIENT_ID__/<the web client id>/" public/link.html
sed -i "s/__API_KEY__/<the browser api key>/;s/__APP_ID__/<the project number>/" public/pick.html
```

Then deploy. The scheduled `similarRevalidate` runs on Cloud Scheduler.
The CLI enables the Cloud Scheduler API on the first deploy of a scheduled
function, given an account that may enable APIs. Otherwise run
`gcloud services enable cloudscheduler.googleapis.com --project=xtremio-xervice`
first:

```sh
cd functions && npm install && cd ..
firebase deploy --only functions,hosting,firestore:rules
```

The `npm install` is not optional, and its absence does not say so.
Without `functions/node_modules` the CLI warns once, in passing, that it
"couldn't find firebase-functions package", and then fails with
`Error: An unexpected error has occurred`. **Hosting does not go out
either**, so the pages stay on the last deployed version while the command
looks like it ran.
`node_modules/` is not in the repo, so a fresh clone needs this. Check a
deploy by fetching something you changed (`curl -s
https://xtremio-xervice.web.app/pick | grep ...`) rather than by its exit
code, which a pipe to `tail` will hand you as 0.

Finally, set a **TTL policy** on Firestore so abandoned sessions clean
themselves up. The field is `expiresAt`, on both `sessions` and `rate`:

```sh
gcloud firestore fields ttls update expiresAt \
  --collection-group=sessions --enable-ttl --project=xtremio-xervice
gcloud firestore fields ttls update expiresAt \
  --collection-group=rate --enable-ttl --project=xtremio-xervice
```

The same field on the collections that hold TMDB's data is what deletes
it within TMDB's six months, and on the fifth it keeps Wikidata's ids
from piling up. **These five policies were set on 2026-12-15.** The
commands, for a new project:

```sh
for c in tmdb tmdbPeople tmdbPairs tmdbAsks wikidataPairs; do
  gcloud firestore fields ttls update expiresAt \
    --collection-group=$c --enable-ttl --project=xtremio-xervice
done
```

Firestore deletes a document within a day or so of its `expiresAt`, not
at it. The code does not rely on that for what it serves: it checks the
age itself.

**Deploy order for the `credits` routes.** `firebase.json` rewrites
`/credits/**` and `/person/**` to the `credits` function. Deploy the
function before or together with hosting (`--only functions`, or
`--only functions,hosting`), never hosting alone first: a rewrite to a
function that does not exist yet has nothing to point at. The app can
also reach the function at its own address without hosting.

## Proving it works, without the app

The whole point of the proof is the last step. No television needed:

```sh
HOST=https://xtremio-xervice.web.app

# 1. Stand in for the television. (A phone pairing sends
#    -H 'Content-Type: application/json' -d '{"shape":"phone"}' instead.)
curl -s -X POST $HOST/session | tee /tmp/s.json
# open the `link` from that on a phone, sign in, pick one video or several

# 2. Collect, as the television would. This deletes the session.
ID=$(python3 -c "import json;print(json.load(open('/tmp/s.json'))['sessionId'])")
curl -s $HOST/session/$ID | tee /tmp/t.json

# 3. The proof: one kilobyte, from the middle of the first file picked.
TOKEN=$(python3 -c "import json;print(json.load(open('/tmp/t.json'))['accessToken'])")
FILE=$(python3 -c "import json;print(json.load(open('/tmp/t.json'))['files'][0]['fileId'])")
curl -s -D- -o /tmp/chunk.bin \
  -H "Authorization: Bearer $TOKEN" -H "Range: bytes=1048576-1049599" \
  "https://www.googleapis.com/drive/v3/files/$FILE?alt=media" | head -20
ls -l /tmp/chunk.bin        # expect 1024 bytes, and a 206 above
```

A `206 Partial Content` and exactly 1024 bytes is the answer: this flow
can serve byte ranges out of a viewer's Drive, which is all the streaming
server needs. stream-server's `docs/design/translated-sources.md`
specifies `DriveSource` as "a `ProxySource` with a header supplier that
refreshes", and the header supplier is `POST /refresh`.

## The question this proof no longer turns on

**Does picking a *folder* grant `drive.file` access to what is inside
it?** Google's documentation does not say: the scopes guide, the Picker
overview and the folders guide are silent on it. Multiselect already
covers picking more than one file at a time, so the folder question does
not block anything. It is worth an answer, but nothing depends on it. The
Picker still allows a folder to be selected, so the answer can be had by
hand. Pick a folder rather than a file, then run

```sh
curl -s -H "Authorization: Bearer $TOKEN" \
  "https://www.googleapis.com/drive/v3/files?q='$FILE'+in+parents&fields=files(id,name)"
```

An empty list means folders buy nothing, and a folder picked by mistake is
one row in the app's list that will not play. A list of the folder's videos
means a viewer can pair once per folder without naming the episodes. Then
the second question is worth asking: whether a file *added later* is
included too, the only thing multiselect cannot do.

## What is deliberately not here

* **No pairing's token on this server after pickup.** The session is
  deleted in the same request that hands it over. The one refresh token
  kept is the one a signed-in device chose to put in its account's vault
  ([Your account](#your-account)), sealed under `GRANT_KEY`.
* **No client-side Firestore access.** The rules deny everything; only
  the function, running as admin, touches it.
* **No App Check**, for the reason above.
* **No production hardening**: no structured logging, no alerting, no
  budget cap. Set a budget alert on the project before pointing anything
  at this.
