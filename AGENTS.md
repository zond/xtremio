# Working on Xtremio

The rules a change to this repository has to keep. The [README](README.md)
says what the app is; [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) explains
how each part works and why. This file states each rule once, says where it
lives in the code and what test holds it, and points at the explanation
rather than repeating it. When a doc and the code disagree, the code wins
and the doc is fixed.

## Read first

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md), at least
  [What crosses the bridge](docs/ARCHITECTURE.md#what-crosses-the-bridge) and
  [Wire conventions](docs/ARCHITECTURE.md#wire-conventions) before touching
  anything that dispatches an action or reads a model field.
- The pinned stremio-core source (`rust/Cargo.toml` names the rev) is the
  authority on wire shapes. Do not guess a field name; read the `serde`
  attributes.

## Commits

- Small, single-concept commits whose message says what changed and why,
  in prose. Do not push unless asked.
- Every commit an agent wrote ends with a `Co-Authored-By: <model name>
  <noreply@anthropic.com>` trailer naming the model that wrote it.
- Latest dependency versions. `flutter_rust_bridge` is the same exact
  version in `pubspec.yaml`, `rust/Cargo.toml` and the codegen. Nothing
  under `rust/src/api` changes without regenerating the bindings and
  committing them.

## Write for the reader, in plain order

Everything a person reads is written for that reader, not for the author.
There are two readers, and one rule each on words; the rest holds for both.

**A viewer** reads on-screen copy and release notes. Nothing there names an
internal thing: no "source", "recompute", "flag", "cell", "signature",
"rendition". Say what the viewer sees and can do -- "clear the watched
check and the suggestions leave the row", not "the count alone decides
now". The mechanism belongs in the commit message.

**A developer** reads docs, doc comments and commit messages. Those may use
the internal name when no common word exists, and should, since the name
is what they will search for; where a common word does exist, use it.

For both:

- **One idea per sentence, in natural order.** Subject, verb, object; the
  condition after the claim, not before it. Do not front-load a sentence
  with a qualifying clause, and do not chain ideas with dashes and
  semicolons. If a sentence has to be read twice, split it.
- **Shorter beats complete.** Cut what the reader does not need in order
  to act or to understand the next line.
- **Read it aloud.** If it would sound odd said to a friend across a
  table, rewrite it.

## Verification, with real exit codes

**`make check` runs every gate below, in order, and stops at the first
that fails.** Run it before every commit and read its exit code, not the
tail of its output. The block below is the commands it runs, for running
one on its own. Never pipe a test command into `tail`/`head`/`grep` before
an `&&`-gated commit, since the pipe's exit code is the filter's. Redirect
to a log and `echo EXIT=$?`.

```bash
# Rust first. The closing `cargo build` leaves the debug library
# (rust/target/debug/libxtremio_core.*) that the FFI-backed Dart tests load.
# Skip it after touching rust/src and they run against a stale library.
(cd rust && cargo fmt --all --check && cargo clippy --all-targets -- -D warnings && RUSTDOCFLAGS='-D warnings' cargo doc --no-deps && RUSTDOCFLAGS='-D warnings' cargo doc --no-deps --document-private-items && cargo test && cargo build); echo EXIT=$?
dart format --output=none --set-exit-if-changed lib test; echo EXIT=$?
flutter analyze; echo EXIT=$?
flutter test > /tmp/flutter-test.log 2>&1; echo EXIT=$?
# Anything under rust/src/api (make compares before and after instead, so it
# also passes on a tree whose regenerated bindings are not committed yet):
flutter_rust_bridge_codegen generate && git diff --exit-code lib/src/rust rust/src/frb_generated.rs; echo EXIT=$?
# Kotlin with no device in it (DownloadsProgressBar,
# DownloadsNotificationText, CastPicture, InstallOutcome):
(cd android && ./gradlew :app:testDebugUnitTest); echo EXIT=$?
```

CI (`.github/workflows/ci.yml`) runs four jobs: the Rust checks above, a
`cargo check --target armv7-linux-androideabi`, the Flutter checks, and
the codegen drift check.
`build.yml` builds every platform weekly and on tags, and its Android job
runs the Kotlin unit tests. iOS is built in neither
([Building for iOS](docs/OPERATIONS.md#building-for-ios)).

New behaviour needs a test that fails without it. Prove at least one by
stashing the `lib/` (or `rust/src`) change and running the new test
(`git stash push -- lib && flutter test <file>; git stash pop`).

## Tests and fixtures

- **No fixed sleeps.** A test waits for the thing it is about: a
  `Completer` it holds, a fake clock (`fakeAsync`, `tester.pump(duration)`),
  `pumpEventQueue`, a poll with a deadline. It never waits on a `sleep` or
  a `Future.delayed` that is long enough on this machine. A timing bound written on a
  fast machine is a flake on a slow runner.
- **Every assertion must be able to fail.** One that holds whatever the code
  does (a widget that is never built, a list that is always empty) is not a
  test. Prove a new one by breaking the hunk it covers and watching it fail.
- **Copy pinned verbatim is pinned on purpose.** A test that quotes a whole
  sentence of on-screen copy holds that wording; changing the copy means
  changing the test in the same commit, not loosening it to a fragment.
- Widget tests run against `FakeCoreClient`, `FakePlaybackEngine` and the
  other fakes in `test/support/`. Nothing in `test/features` touches FFI or
  libmpv. The FFI tests (`test/bridge/`, `test/core/core_client_test.dart`
  and a few others under `test/core/`) load the library through
  `test/support/rust_lib.dart`. `rust/tests/` holds the Rust side's tests,
  `core.rs` the engine's.
- Model-field states come from fixtures under `rust/tests/fixtures/`,
  recorded by the `#[ignore]` tests in `rust/tests/` (the commands are in
  [docs/OPERATIONS.md](docs/OPERATIONS.md#re-recording-fixtures)) and loaded
  through `test/support/fixtures.dart`. Refresh a fixture by re-running its
  recorder, never by hand-editing recorded JSON. Trim large catalogs. The
  downloads recorder is idempotent on purpose (it fixes the tmp path and the
  timestamps the Dart tests quote). Keep it that way.
- `ctx_logged_in.json` is hand-authored with a fake account. Never commit a
  recorded session. Redact `auth.key`, `_id` and `email` from anything
  captured against a real account.

## Never log auth material

Five things are never logged, printed, put in a URL, a fixture, a test, a
bug report or the text of a logged exception (log the exception's *type*):

- **The Stremio password and session key.** `Authenticate` actions and the
  `UserAuthenticated` / `Error{source}` events carry the password;
  `ctx.profile.auth.key` is the session key. Log only event names and
  `source.event`. Never log `RuntimeCoreEvent.args`, a `Ctx` action's args,
  or the `ctx` JSON.
- **The embedded server's bearer token** (`ServerHandle::auth_token`, read
  by `server::token_for` in `rust/src/server.rs`, which `Env::fetch` in
  `rust/src/env.rs` asks). It never crosses FFI and
  exists only inside the Rust crate.
- **The Google Drive refresh token.** It does not expire and reaches every
  file the account ever picked through this OAuth client. It lives in
  `SecretStore` (`lib/core/secret_store.dart`), reached only through
  `DriveAccount`, and never in `xtremio_prefs.json`. The one copy outside
  it is in Rust memory while the account is linked
  (`DriveAccount.grantSink` → `server_drive_grant`, `null` on unlink and
  `pairAgain`). That copy serves the Drive pins nobody presses a button for
  and the Drive media ids the player resolves. Rust writes it nowhere.
  When the user is signed in, a pairing also sends it to the account's
  vault on xtremio-xervice (`DriveVault`). The vault keeps it sealed and
  hands it only to a device that proved it is the account's. It crosses in
  one request body and one answer and is never logged
  (`test/core/drive_vault_test.dart`).
- **A published cast token** (`media_publish`, `media_publish_rendition`):
  `<lan base>/cast/<token>` is a URL into this device for as long as it is
  published. The player logs the listener's address and never the URL
  (`_deliverToReceiver`), and `DiagnosticsLog.url` writes any `/cast/…` path
  without it. The Cast plugin would log every media status with the URL
  in it, so it is held at warnings (`GoogleCastClient.pluginLogLevel`).
- **Addon, debrid and subtitle URLs**, which carry keys in the path as well
  as the query. `DiagnosticsLog.write` (`lib/core/diagnostics_log.dart`)
  rewrites every `http(s)` URL through `DiagnosticsLog.url` before the line
  is stored. Nothing below FFI redacts, and `rust/src/logging.rs` re-emits
  every line to logcat. `redactSecrets` is the second lock on the copied
  report. **Verbose logging is the one deliberate exception: it redacts
  nothing, so while it is on the log includes credentials** (addon and
  debrid keys, anything else a line carries). Do not add redaction to it: a
  redacted line is where the problem being chased hides. Do not soften its
  tile either. `DiagnosticsTraceSync.description` says "credentials" in
  that word, and `test/features/core_settings_test.dart` holds it.
  A fetch error is stripped of its URL (`without_url`, `rust/src/env.rs`)
  before it becomes a message.

Tests: `test/features/diagnostics_test.dart`, `test/core/drive_*_test.dart`,
`test/core/actions_test.dart`, `test/features/player/player_cast_test.dart`,
`test/features/player/player_direct_cast_test.dart`,
`test/features/cast/google_cast_client_test.dart`.

## The app never speaks HTTP to the embedded server

libmpv reads every stream by media id through the `xtremio://` protocol
(`rust/src/mpv_stream.rs`), which is no HTTP at all. The player registers
what it plays over FFI (`rust/src/api/media.rs`). libmpv fetches a media
route only for a link the server reads forward (`/proxy`) or a route it
names no id for. A cast receiver fetches a published token on the LAN
listener. stremio-core's `StreamingServer` model calls its handful of
control routes through `Env::fetch`, which adds the bearer token.
Everything the app itself asks of the server is an FFI function over
`ServerHandle` in `rust/src/api/server.rs`, `rust/src/api/media.rs` or
`rust/src/api/downloads.rs`. That covers settings, stats, storage,
downloads, Drive, media ids, publishing a cast, the LAN listener and the
lean background footprint. A new need is a new Rust function there: never
a `dart:io` `HttpClient` call, and never a new route on the server
(stream-server's `AGENTS.md`, "Routes"). The Dart side makes no HTTP
request to the server at all. The player keeps no disk cache of its own
(`cache-on-disk=no`). Every storage question is `server_storage_report`. See
[The embedded server](docs/ARCHITECTURE.md#the-embedded-server).

The server's lean background footprint (`server_set_background`) is set
only by `ServerFootprint` (`lib/shell/server_footprint.dart`): lean when the
app is hidden or paused, full when it resumes, and full regardless while a
download is on its way, a cast is up or the LAN listener runs. Tests:
`test/shell/server_footprint_test.dart`, `rust/tests/embedded.rs`.

## The downloads registry

`rust/src/downloads.rs` owns what is kept offline; the server owns the pin
and the bytes. See
[Downloads and offline play](docs/ARCHITECTURE.md#downloads-and-offline-play).
Tests: `rust/tests/downloads.rs`, the unit tests in `rust/src/downloads.rs`,
`test/core/downloads_client_test.dart`, `test/features/downloads_*_test.dart`.

- **Progress has one source of truth, and the registry is not it.**
  `downloaded`/`size`/`path`/`state` are merged from the server's
  `downloads()` and cached in the file. Never compute progress locally or
  add a field the server could answer. A tick that moved only `downloaded`
  does not rewrite the file. A tick pushes the narrow `progress` row, never
  a whole entry.
- **The file is forgiving and additive.** Keys are camelCase. Unknown keys
  survive a round trip, an entry this build cannot parse is written back
  verbatim, and a new field is optional with a default. A file that is not the shape this
  build writes is an error, never an empty registry (empty is the pin set
  that sweeps every download).
- **The row leads the server in and follows it out.** `add` writes the row
  (with `replaces`) before the pin. `remove` marks `pendingRemoval` before
  the unpin and drops the row after. `reconcile_pins_in` finishes either at
  boot. Keep every new server call on that side of its write.
- **One client, one sink.** One `DownloadsClient`, built in `XtremioApp` and
  handed down through `DownloadsScope`; widget tests put
  `FakeDownloadsClient` there.
- **A download has no location.** One torrent-data root, the server's
  `cacheRoot`; a pin decides bytes are kept, never where. The registry
  records no destination. The only write the app makes to `cacheRoot` on
  its own is `moveOffPurgeableRoot` (`lib/main.dart`).
- **A kept download is not a file.** `downloads_open` answers what the
  download is of: the server's media route for a torrent, otherwise the
  link or `xtremio-drive:<fileId>`. The player plays that by media id and
  the server resolves it off the disk. Never play `entry.path`.
- **The row is not evidence; ask the server.** `downloads_open` hands back a
  URL only when the server also says it holds the file whole, and refuses
  with `notHeld` otherwise (a URL for a hash the session lacks would start
  a magnet add). At boot a finished row the server does not hold becomes
  `gone` and is never re-pinned by itself.
- **A row's source is its stream, keyed by the server.** A torrent row is
  `(infoHash, fileIdx)`. A link or Drive row is the server's 64-hex key and
  `0` (`is_proxy_key`). The key is asked for (`proxy_download_key`) before
  the row is written.

## Deep links open an addon; they never install one

A `stremio://host/manifest.json` link opens that addon's details screen and
stops. `lib/shell/deep_link.dart` decides and `XtremioApp` acts. The tests
are in `test/app_deep_link_test.dart`, through `FakeDeepLinks`. See
[docs/DEEP_LINKS.md](docs/DEEP_LINKS.md).

- **Nothing is dispatched but the `Load`.** No path reaches `InstallAddon`.
- **The URL is passed on unmodified.** stremio-core's `AddonDetails` does
  the scheme rewrite on the whole string. Do not parse and rebuild it.
- **A link never logs the URL**, only the scheme.
- **A host-less link is dropped**, including the Drive pairing's
  `stremio:///pair` hand-back. Do not give that link a meaning.

## Nothing re-times a subtitle but the viewer

A declared frame rate says where an upload came from, not how it is timed,
so it decides nothing about a subtitle. `sub-speed` and `sub-delay` are
written only through the "Adjust timing" panel's state (`SubtitleTiming`,
`lib/features/player/subtitle_timing.dart`). The behaviour and the
measurements behind each rule are in
[Subtitles](docs/ARCHITECTURE.md#subtitles). The tests are
`test/features/player/subtitle_*_test.dart`,
`test/features/player/player_subtitle_*_test.dart`, `rust/src/subtitles.rs`
and `rust/tests/subtitle_threshold.rs`.

- **A multiplier is measured, never judged or declared**: from a match
  against another file (`subtitles_match`) or from two marks
  (`SubtitleCalibration`). Never derive one from a rate an addon or a
  container claims.
- **A mark pairs the cue's raw time with where it is drawn**, never with the
  instant of the press. `sub-start` is the raw time in the file. That was
  measured against a running libmpv and is written down at
  `MediaKitEngine.subtitleCueStart`, its only reader. It is the one rule no
  test can reach.
- **The panel shows the multiplier and cannot press it.** The shift
  accelerates only under a hold (`shiftStrideAt`). Every tap is a tenth.
- **Every path that changes what is shown goes through
  `PlayerScreen._resetSubtitleTiming`**, which replaces the whole
  `SubtitleTiming`. A new path gets its reset and its test.
- **Only a press on the panel is remembered** (`_adjustTiming`), and the
  write waits (`_pendingSync`) until the adjusting ends. The flush in
  `dispose` runs after the preferences listener is removed.
- **Memory keys** (`SubtitleSyncMemory`, `lib/core/subtitle_sync.dart`). A
  speed is keyed on the series and the lower-cased `releaseGroup` (never
  `g`, a per-answer index). A shift is keyed on those plus the video
  release (`castFilename`). Nothing is remembered when nobody can name a
  key part. Reset forgets rather than storing zero. `_rememberedSpeed` refuses a
  stored multiplier outside mpv's `0.1-10.0`.
- **A re-open restores the addon file before the timing**
  (`_restoreExternalSubtitle` then `_applySubtitleTiming`).
- **A pick or a press by hand stops the auto-pick** for that media
  (`SubtitleAutoPick.byHand`). A late auto-pick revert undoes only its own
  id and moves `_timing` inside a `setState`.
- **The panel is not the OSD.** It is drawn outside the fade, has its own
  focus scope and Back rung, and scrolls in whatever height it gets.
- **The match** (`rust/src/subtitles.rs`) compares on-screen bitmaps from
  both timestamps of every cue, scores overlap above chance, and applies
  only at `CONVINCING` (0.45). That number was measured. Do not move it
  without re-running `cargo test --release --test subtitle_threshold --
  --ignored`. The reference is always the viewer's pick, and a subtitle URL
  is never quoted back.
- **Ordering**: every consumer goes through `PlayerScreen._offeredSubtitles`.
  `subtitlesByRelease` ranks files cut for the playing release, then a group
  already adjusted for. `subtitleMatchesRelease` matches whole contiguous
  tokens only. Language rows are alphabetical. The menu lifts at most two
  most-picked languages (`SubtitlePickMemory.pinned`) and never hands an
  unused slot down. A row names the addon and why it is first, never a rate.
- **Pick memory** (`SubtitlePickMemory`, `lib/core/subtitle_picks.dart`):
  only a pick by hand writes, nothing the episode does not offer is
  preselected, Off is a value, and the auto-pick never sets the session's
  pick by hand (`SessionSubtitlePick`).

## The surface shows only what MediaCodec decodes

On Android with hardware decoding on, a film can go to its own `SurfaceView`
instead of media_kit's texture (`VideoOutput`,
`lib/features/player/video_output.dart`; see
[Where the picture goes](docs/ARCHITECTURE.md#where-the-picture-goes)). Tests:
`test/features/player/video_output_test.dart`,
`test/features/player/decode_keep_up_test.dart`,
`android/app/src/test/kotlin/com/zond/xtremio/HwVideoDecodersTest.kt`,
`test/features/player/subtitle_lines_test.dart`,
`test/features/player/screen_awake_test.dart`.

- **Decide before decoding.** A player that may use the surface starts with
  `vo=null` and `vid=no`, and attaches nothing until mpv's track list names the
  codec. MediaCodec started with nowhere to draw fails, and the player reads
  that as a failed open.
- **A codec the device decodes in software goes to the texture.** The
  surface's codecs and `hwdec-codecs` are one set (`HardwareDecoders`,
  `lib/shell/video_decoders.dart`), Android's answer or `surfaceCodecs`
  without one, and a test holds them equal.
- **A surface with no picture gives the film to the texture**, on
  `hwdec-current` saying `no` or on mpv's log (`surfaceLostPicture`), once.
  The texture then decodes in software, and a film it cannot keep up with
  says so once (`DecodeKeepUp`).
- **Attach in media_kit's order, detach whenever the surface goes**
  (`surfaceAttach`, `surfaceDetach`). Nothing may draw into a destroyed
  surface.
- **Hybrid composition only** (`initExpensiveAndroidView`). The other platform
  view modes copy the surface into a texture and lose what it is for.
- **Anything drawn over the film is Flutter's**, subtitles included
  (`SubtitleLines`). Nothing is drawn by mpv on the surface.
- **The screen stays on while a film plays, on either output.**
  `ScreenAwakeWhilePlaying` (`lib/features/player/screen_awake.dart`) wraps
  both outputs and is the one owner of that flag. The surface builds no
  media_kit `Video`, and the texture's `Video` is built with
  `wakelock: false`. `Video` does more than draw, so anything the surface
  needs from it is done by the player for both outputs.

## The stats panel draws a reading or nothing at all

A number that does not exist takes its row (or its half of one) away,
never a dash. That holds in `lib/features/player/playback_stats_overlay.dart`
and its cast twin `cast_stats_overlay.dart`. Tests:
`test/features/player/player_stats_osd*_test.dart`,
`test/features/player/playback_stats_test.dart`,
`test/features/player/player_cast_stats_test.dart`. What each row means is in
[The stats OSD](docs/OPERATIONS.md#the-stats-osd).

- No retention policy, no window; no bitrate, no time. A proxied stream has
  no sharing row. mpv's `collecting…` holds back only mpv's readings.
- The transfer counters cover the torrent's current live period and the row
  says `since it last went live`. Label them; never persist them.
- The server is asked about what the engine was handed. That is the
  stream's media id (`_registeredMediaId` from the moment it is registered,
  else `_playingMediaId`). It is the URL (`_heldStreamUrl`) only when that
  URL is on the embedded server: any loopback URL in a build that started
  one (`isEmbeddedServerHost`: there is no other server on this device).
  The torrent stats poll asks about every torrent, since all of them are
  the embedded server's (`core::pin_to_embedded`). It asks nothing in a
  build with no embedded server, because a stats call creates the engine it
  asks about.
- Nothing outlives its poll (`_stopStreamNumbers`), and a late answer for
  another video is dropped. There is one unit ladder, decimal, and binary
  only for piece lengths: `formatBitrate`, `formatAge`,
  `TorrentProgressCard.formatSpeed`, and for bytes `formatBytes` in
  `lib/core/units.dart`. That is the app's one byte formatter, and every
  byte count on every screen goes through it.
  Stream pills follow the addon's 1024-based size text (`StreamFacts`),
  because they repeat what the addon wrote.

## A cast is judged by what mpv read, and nothing else

`CastCompatibility.of` (`lib/features/cast/cast_compatibility.dart`) decides
from two things: mpv's report (the reader that opened the file, the codecs,
the pixel format, the transfer) and the model name the receiver announces
(`ReceiverTable.of`, `lib/features/cast/receiver_table.dart`). A
conversion also asks what this phone's hardware can do. See
[What can be cast](docs/CASTING.md#what-can-be-cast). Tests:
`test/features/cast/cast_compatibility_test.dart`,
`test/features/cast/receiver_table_test.dart`.

- **No name is read.** Not a file name, a URL's extension, a
  server-resolved name or a release title (`x265`, `DDP5.1`): they are
  often absent and sometimes wrong. A test holds it: a `.mp4` that mpv
  calls Matroska is a Matroska.
- **The answer is "not yet" until mpv has reported**
  (`CastRefusal.pending`), never a guess. A report is dropped when the
  screen moves to another stream.
- **A picture no receiver decodes is refused up front**
  (`ReceiverTable.deepestPicture`; 10-bit H.264 among them), whether the
  film would go as it is or repackaged: a rendition copies the picture.
  The one way past it is a conversion.
- **A picture is converted only where a copy will not do, and never made
  smaller.** `CastCompatibility.of` asks `choosePicture`
  (`lib/features/cast/picture_plan.dart`) only for a film played by id that
  would otherwise be refused for its picture, or whose codec the receiver
  showed no picture for. A copy will not do either for a container that
  carries no presentation times. A B-frame film copied from an AVI would
  play in decode order, so a film from a container that is neither MP4 nor
  Matroska is converted, its sound too. A transport stream does carry
  presentation times and could be copied later. It is converted today
  because nothing has measured a copy from one. It needs the phone's own word that it decodes the codec
  (`MediaIds.pictureSupport`): in hardware, or in software for 8-bit
  pictures up to 1920x1080 (`softwareDecodes`). HDR goes only to 10-bit
  HEVC, never to SDR. The receiver is judged by `atBest ?? row`, as a copy
  is. Tests: `test/features/cast/picture_conversion_test.dart`.
- **A converted cast holds the wake lock from its publish to its
  unpublish** (`_castUrl`, `_unpublishCast`, `KeepAwake`). Nothing else
  takes or lets go of it. Tests: `player_cast_test.dart`, "a film whose
  picture this phone converts".

## The addon health record keys on a hash, never the URL

`rust/src/addon_health.rs` keys every record by `key_for`: `host[:port]#`
plus 12 hex of `sha256(transport URL)`. The URL, its query, the resource
id, request timestamps and error strings are never stored.
`lib/features/addons/addon_health.dart` mirrors `key_for`. The tests
`the_key_is_the_digest_the_app_computes` and "is the digest the Rust side
computes" pin the two together, so change one only with the other. Rust counts, Dart
judges (`AddonHealth.verdict`, a pure function). See
[docs/ADDONS.md](docs/ADDONS.md).

## The player keeps its state in named objects

`PlayerScreen` (`lib/features/player/player_screen.dart`) is one `State`,
split into `part` files by concern. Each piece of its state that has rules
of its own lives in a class of its own, with a test of its own under
`test/features/player/` named after it. A new rule goes into that class
and its test, not into a new field on the screen.

- Where the screen is in its life: `_ScreenPhase`. It only moves forward.
- The controls' fade: `ControlsVisibility`. The up-next countdown:
  `UpNextCountdown`.
- What the core is told about time: `CoreTimeReporter`. The waits mpv does
  not report: `PlaybackWatchdog`. A playback's stalls: `StallAccount`.
- The server polls: `TorrentStatsPoll` and `StreamNumbersPoll`
  (`server_polls_test.dart`).
- Subtitles: `SubtitleAutoPick` and `SubtitleTiming`.
- A cast: `CastPreparation` while a rendition is prepared, then
  `CastSession` from the hand-over to the end. The screen holds each only
  while it lasts, so nothing in it outlives its cast.
- What the middle of the screen says: `PlayerStatus`. The keyboard
  shortcuts: `PlayerShortcut`.

The part files are extensions, so they call the State's `_update`, never
`setState`. None of them switches an analyzer check off.

## Rules a real device taught us

Each is easy to write again, and each has a test in `test/features/tv/`
unless it says otherwise.

- **A window shown again gives Flutter its focus back.** Android can show a
  stopped window again with no view inside it focused, and then no key
  reaches Flutter: Space is spent leaving touch mode, and a media key goes
  to whichever app last registered for media buttons.
  `MainActivity.onWindowFocusChanged` focuses the FlutterView when nothing
  has focus. No test: only a device shows it (minimise the window, restore
  it, press Space).

- **Nothing vetoes the OSD's fade on a focus.** `PlayerScreen._canAutoHide`
  does not list "a control has focus". `ControlsVisibility.hide` hides the
  bar, and its `onHidden` hands the remote back to the video, as one act.
- **A direction key never leaves a layer**, and Back comes down a ladder,
  most transient first. A rung exists only while it visibly does something,
  and asks what is on screen, never a field. An on-screen back arrow is not
  on the ladder: it leaves outright (`_leavePlayer`, the details app bar's
  own `leading`), never `Navigator.maybePop`.
- **A button drawn inside a focusable thing is not a button.** Put it
  beside the thing, outside its `RemotePress` (`TvTextField.onClear`, the
  addon verdict chip). `FocusableTile` wraps its child in `ExcludeFocus` on
  a television.
- **A subtitle's position is pushed, not configured**:
  `VideoState.setSubtitleViewPadding`, on the next frame, only on change.
  No widget test can see this.
- **A scrolling strip clips, so a focused tile needs room**
  (`_RowLayout.focusSlack`, television only).
- **A row a remote walks reaches its last item.** Directional focus sees
  only built widgets, so the details screen's rows (`TvCardStrip`,
  `TvEpisodeRow`, the season pills) are built all at once
  (`SingleChildScrollView` over a `Row`, never `ListView.builder`), with
  each image's decode bounded instead. Discover's strips are lazy
  `ListView.builder`s and get away with it only because every focus
  centres its tile (`FocusableTile`'s `ensureVisible`), which builds the
  next before it is asked for. Each kind has a test walking a row longer
  than the screen (`details_episode_row_test.dart`,
  `details_sources_row_test.dart`, `catalog_rows_focus_test.dart`).
- **What is left of a held key after its long press is nobody's.** The
  long press opens something that takes focus while the key is still
  down. Android repeats the key until it comes up, and Flutter's
  shortcuts activate on repeats, so the first repeat pressed the new
  sheet's Cancel. `RemotePress` swallows the key's repeats and release
  app-wide once the long press fires (`_SpentHold`). A widget test that
  holds a key sends its repeats (`continue_watching_remove_test.dart`,
  `test/widgets/remote_press_test.dart`).
- **A sideways press at the end of a row stays in the row.** Directional
  focus takes the nearest node that way, which is in another row. Rows whose
  stops are all built wrap in `TvRowEnds` (`TvCardStrip`, Discover's band,
  the details screen's season pills, its row of title buttons
  (`TvTitleButtons`) and its two rows of stream chips);
  the lazy poster strips of Discover and Search answer their own ends
  (`_HorizontalStrip`); the rail holds up, down and left
  (`RootShell._onRailKey`). A row's ends are its leftmost and rightmost
  stops as drawn, not its first and last in the tree. A grid's rows hold at
  their right end (`TvGridEnds`: Discover's catalog, the Library). One end
  leads somewhere on purpose: left at the first stop of a tab's row is the
  rail, on the item of the tab that is showing (`TvRail`), and right from
  the rail is the stop the remote left (`tv_row_ends_test.dart`,
  `discover_nav_test.dart`, `poster_rows_nav_test.dart`,
  `details_focus_test.dart`, `details_rungs_test.dart`).
- **Whatever leaves a tab's content arrives on that tab's rail item.** A
  grid's first column and a list of settings leave left to directional
  focus, which takes the item level with the tile. `RootShell._onFocusMoved`
  sends a move from the showing tab's content onto another tab's item on
  to the showing one, before a frame is drawn (`shell_focus_test.dart`,
  `library_focus_test.dart`, `discover_layout_test.dart`).
- **Choosing a rail item enters its tab, whichever tab it is, whenever the
  tab has a stop** (`RootShell._enterWhenShown`, `_tabStop`). A tab that
  was already showing takes the remote on the stop it left. A tab just
  shown restores the tile it remembers (`FocusMemory`), and is given three
  frames to build it. Failing that it is the tile the tab starts on
  (`FocusMemoryStore.defaultStop`: Discover's first poster), else the stop
  nearest the tab's top left corner (`_firstStop`). A tab fills in after it
  is shown, so for two seconds a stop that appears nearer the corner takes
  a remote that was put down by place and has not moved. Back showing a
  tab is a step outward and stays on the rail (`shell_focus_test.dart`).
- **Up and down between rows of posters go by row, not by geometry**
  (`TvLadder`; a lazy row takes the remote itself through
  `TvLadderRow.onArrive`). Each row scrolls on its own, so the poster
  "below" depended on two unrelated scroll offsets, and a short row was
  skipped. A row lands on the item it was left on, remembered by item and by
  row identity (rows unbuild tiles, and rows appear above others), else on
  its first item. A level that shows one list at a time, such as the
  details screen's streams of the open group, names the list it shows
  (`TvLadderRow.contents`), and each list is a row of its own to remember
  (`details_sources_row_test.dart`). Never on the tile under the column pressed from: which
  tile that is depends on how far the row is scrolled. That holds from the
  control above the rows too: Discover's band and Search's field send the
  remote down through `TvLadderController.enterFromAbove`. Only a grid
  keeps the column (a catalog's grid, the Library), because its rows scroll
  together. A row's "first" is the first in widget order
  (`stopsInWidgetOrder`), not in focus-node order: a card that keeps its
  node keeps its place among the nodes when the list around it changes, so
  the cast and crew row's first stop was its fifth card once the whole list
  had landed (`details_full_credits_test.dart`). A remote that entered
  that row and has not walked along it is on "the first card", not on a
  person: a list that lands with somebody else first takes it there. Once
  it has walked, opened a card, or select is down, or it arrived on a
  card that is not the first (a stored visit, the ladder's memory), it
  stays on the person (`_CreditsRowState._chosen`). Up from the first row is the band control the
  remote was last on (`TvLadderController.returnFromBelow`), and the
  nearest one before it has been on any. Search's rows forget with the
  query (`PosterRows.subject`), and Discover's with the type: both then
  start from their first posters. A search opened over another takes the
  one `search` field, and Back asks for the first one's query again. The
  engine answers that at once with every catalog planned, then loading, so
  each row keeps its posters until its own addon has answered
  (`_SearchScreenState._kept`), or the remote lost its poster and the first
  select pressed nothing (`search_layout_test.dart`). Every screen that
  loads a shared field again on Back does the same: Discover's grid
  (`_DiscoverScreenState._lastShown`) and a title (`waitsBehind` on
  `SharedFieldScreen`). Discover's grid starts again from its first
  page, so it keeps the old posters and asks for pages until it has as
  many again. A catalog that ends or fails short of them puts the remote
  on the same title, else on the nearest poster left
  (`discover_focus_test.dart`). Back from a catalog a row's "See all"
  opened is the rows it was opened from, as they were, with the remote on
  that See all, found by which row it is, not its place
  (`CatalogRowsState.returnTo`, `discover_nav_test.dart`). A row that is
  still loading has one stop,
  its first placeholder, which takes the remote at start-up as a first
  poster would.
- **A row of posters moves sideways only for a step along it.** A row that
  leaves the panel is unbuilt, and comes back scrolled as it left
  (`_CatalogRowsState._strips`, a `PageStorageBucket` per set of rows). A
  remote that arrives on a poster already whole on the panel leaves the row
  where it is (`TileRowHold`), and the rows still scroll to it
  (`discover_nav_test.dart`, `poster_rows_nav_test.dart`).
- **Rows that change under the remote do not move it off a row or off the
  panel** (`_CatalogRowsState._rowsChanging`). When the row it is on leaves
  (a loading row failed or answered empty), it goes to the next row down
  that stays, and up only when none is below. When rows arrive or leave
  above it, its tile is scrolled back to where landing on it put it
  (`discover_nav_test.dart`, `poster_rows_nav_test.dart`,
  `for_you_row_test.dart`).
- **Anything the remote can land on wears the app's own focus indicator.**
  It comes two ways: `FocusTheme`, the floor derived into `ThemeData`, and
  the ring put on by hand (`FocusHighlighted`, `FocusMarked`, with
  `FocusTreatment` saying how much of it a surface family wears). **Prefer
  the floor.** Wrap only what it cannot reach or what sits over video or
  poster art, and say which in a comment. A ring turns the floor's fill off
  only where the surface owns the ink (`FocusableTile`). Two or three marks
  is normal. A television pins `AlwaysShowFocus`. `focus_reach_test.dart`
  walks every screen through its `drawn`, `opened` and `unopened` tables,
  and fails on a `*_screen.dart` in neither. An `unopened` entry is driven
  by `proveNothingOpens`, not trusted.
- **What marks a thing as chosen is not the colour of the focus ring.** A
  chosen group of streams was outlined in the scheme's primary, a pale two
  pixels on the dark scheme, and read as focused wherever the remote was
  (`TvSourceGroupPill`, `details_focus_test.dart`).
- **An image holds its box before it arrives**: pending, failed and loaded
  are one size (`TvBackdrop`, `EpisodeThumbnail`, `TvMetaHeader`).
- **A sliver that comes and goes is keyed**, or focus is lost when it
  appears (the details screen's last-used rung,
  `meta_details_tv_sources.dart`).
- **A width shared between N things is clamped at zero.** `(width - gaps) /
  n` goes negative on a phone; debug builds throw where release clamps.

## Brand assets are generated, never hand-edited

Every icon, the Android TV banner, the splash mark and the README logo come
from `tool/generate_branding.sh` (ImageMagick 7, Cantarell Extra Bold).
Change a colour or a coordinate there and re-run it. Never touch the PNGs,
the `ic_launcher_*` XML or `values*/ic_launcher_background.xml`. The
adaptive icon's foreground keeps the mark inside the circle every launcher
mask leaves. Widening the X means checking that.

## Driving the app on a device

`tool/drive-start` runs a profile build of `lib/main_driver.dart` on a
phone as the separate `com.zond.xtremio.debug` app, and `tool/drive`
reads the screen and acts on it through the semantics tree and the app's
own navigator ([docs/DRIVING.md](docs/DRIVING.md)). Never install a
debug or profile build in a way that touches the release app
(`com.zond.xtremio`): never uninstall it, `pm clear` it or install over
it. Nothing outside `lib/main_driver.dart` imports `lib/dev/driver/`, and
`lib/main.dart` never imports `flutter_driver`. No test holds those two,
so `git grep dev/driver lib` is the check. The driver's commands are
tested in `test/dev/app_driver_test.dart`.

## Use cheaper models for mechanical work

When an agent delegates, mechanical subtasks go to a smaller model:
formatting, renames, moving code, re-recording fixtures, running the checks
above. Keep the larger one for design and for reading stremio-core to
decide a wire shape.
