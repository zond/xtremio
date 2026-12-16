import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/core.dart';
import '../../shell/device_profile.dart';
import '../../shell/external_link.dart';
import '../../shell/tv_density.dart';
import '../../widgets/filter_controls.dart';
import '../../widgets/focusable_tile.dart';
import '../../widgets/tv_ladder.dart';
import '../../widgets/shared_field_screen.dart';
import '../addons/addons_screen.dart';
import '../discover/discover_screen.dart';
import '../downloads/download_labels.dart';
import '../downloads/downloads_controller.dart';
import '../downloads/downloads_screen.dart';
import '../downloads/offline_play.dart';
import '../downloads/remove_download_dialog.dart';
import '../local/local_media.dart';
import '../local/local_playback.dart';
import '../player/player_screen.dart';
import '../ratings/xtremio_ratings.dart';
import '../similar/similar_resolver.dart';
import 'details_header.dart';
import '../credits/credits.dart';
import '../credits/person_screen.dart';
import '../credits/title_credits.dart';
import '../credits/xtremio_credits.dart';
import '../search/search_screen.dart';
import 'credits_row.dart';
import 'similar_row.dart';
import 'stream_facts.dart';
import 'stream_list.dart';
import 'stream_sources.dart';
import 'title_scores.dart';
import 'tv_backdrop.dart';
import 'tv_episode_row.dart';
import 'tv_meta_header.dart';
import 'tv_source_row.dart';

export 'stream_list.dart'
    show
        driveSourceStorageLabel,
        kContinueWatchingLabel,
        kContinueWithLastSource,
        kEpisodesLabel,
        kLookingForStreams,
        kSourcesLabel,
        kStreamsGroupedLabel,
        kStreamsSectionedLabel,
        streamAddonKey,
        streamSectionKey;

part 'meta_details_derivation.dart';
part 'meta_details_downloads.dart';
part 'meta_details_info.dart';
part 'meta_details_streams.dart';
part 'meta_details_tv_sources.dart';

/// The rungs of the television ladder that collapse: one of them is open
/// and the rest are a header line each (see [TvLadderRung]).
///
/// The title's own block is not among them, since it is what the screen is
/// about and it is always on the panel. Neither is anything a viewer cannot
/// be left standing in front of with nothing to press.
enum _DetailsRung {
  /// The one card that carries on from where the viewer left off.
  continueWatching,

  /// The season's episodes, and the season pills above them.
  episodes,

  /// The groups of sources and whichever group's row is out.
  sources,

  /// What a model says this title is like ([SimilarTitlesRow]).
  ///
  /// The one rung the screen never opens by itself. Its answer arrives
  /// seconds after the screen does and sometimes not at all, so a rung
  /// that could be the open one would be a screen whose shape depends on
  /// when a stranger's server replied. It opens when the viewer presses
  /// select on its header and at no other time.
  moreLikeThis,

  /// Who made the title ([CreditsRow]). Like [moreLikeThis], it opens when
  /// the viewer presses select on its header and at no other time: nobody
  /// arrives at a title to read its credits.
  castAndCrew,

  /// No addon had anything for this title: the notice, and a way to the
  /// addons. Drawn only then.
  addons,
}

/// The rungs of this screen's [TvLadder], numbered in the order they are
/// drawn down the panel, not the order they are declared. The title and
/// episodes come from [_infoSlivers], and everything from the last-used
/// source down comes from [_tvSourceSlivers]. The panel lays them out
/// info-then-sources, so a number out of that order is a rung the D-pad
/// cannot reach from its neighbour.
///
/// Numbered with gaps because most rungs are conditional: a film has no
/// seasons or episodes, a title nobody has played has no last-used source,
/// and a sources row only exists while a group is open. Only what is drawn
/// registers, so a press walks past the rest. On a television most rungs sit
/// inside a [TvLadderRung], whose header is a rung of its own. The walk goes
/// header, header, header down the screen, and only the open rung puts its
/// own rows between two of them.
///
/// [_ladderAppBar] has no row of its own. The app bar's Back and actions sit
/// in the bar's own slots, which no widget here wraps. But a press down out
/// of one still has to land on the ladder, and this is the level it enters
/// from ([_AboveTheLadder]).
const int _ladderAppBar = -10;

/// The block above the rungs, on a television: the title, its facts and
/// its plot, which is the row's one stop when there is more of it to read.
const int _ladderInfo = 0;

/// The row of buttons under the plot: the trailer, the library, the watched
/// check and the two faces ([TvTitleButtons]). A row of its own, so the
/// buttons are one press down from the plot and one press up from the
/// first rung.
const int _ladderTitleButtons = 10;
const int _ladderEpisodesHeader = 20;
const int _ladderSeasons = 24;
const int _ladderEpisodes = 28;
const int _ladderLastUsedHeader = 30;
const int _ladderLastUsed = 35;
const int _ladderSourcesHeader = 40;
const int _ladderStreamControls = 43;
const int _ladderStreamOrder = 46;
const int _ladderGroups = 50;
const int _ladderSources = 55;
const int _ladderSimilarHeader = 60;
const int _ladderSimilar = 65;
const int _ladderCreditsHeader = 66;
const int _ladderCredits = 68;
const int _ladderAddonsHeader = 70;
const int _ladderAddons = 75;

/// What a visit stores each row of the ladder as ([DetailsRemote.row]):
/// names, so a renumbering above does not send a stored visit to another
/// row.
const Map<int, String> _ladderRowNames = {
  _ladderInfo: 'header',
  _ladderTitleButtons: 'buttons',
  _ladderEpisodesHeader: 'episodesRung',
  _ladderSeasons: 'seasons',
  _ladderEpisodes: 'episodes',
  _ladderLastUsedHeader: 'continueRung',
  _ladderLastUsed: 'continue',
  _ladderSourcesHeader: 'sourcesRung',
  _ladderStreamControls: 'layout',
  _ladderStreamOrder: 'order',
  _ladderGroups: 'groups',
  _ladderSources: 'sources',
  _ladderSimilarHeader: 'similarRung',
  _ladderSimilar: 'similar',
  _ladderCreditsHeader: 'creditsRung',
  _ladderCredits: 'credits',
  _ladderAddonsHeader: 'addonsRung',
  _ladderAddons: 'addons',
};

/// The level a stored row name is, null for a name this build has no row
/// for.
int? _ladderLevelNamed(String name) {
  for (final MapEntry(key: level, value: row) in _ladderRowNames.entries) {
    if (row == name) return level;
  }
  return null;
}

/// Where a details screen was opened from, which is part of where it
/// opens ([MetaDetailsScreen.openedFrom]).
enum DetailsOpenedFrom {
  /// Anywhere that is not a promise to carry on: a catalogue, a search,
  /// the library. The page opens where the viewer left it, or at the top
  /// for a title never visited.
  elsewhere,

  /// A Continue watching tile, which says what the viewer came for: on a
  /// television the remote goes straight to the card that carries on with
  /// the last source, whatever the page was left on.
  continueWatching,
}

/// One title: dispatches `Load MetaDetails` for [type]/[id] on mount and
/// shows the meta item, its episodes (for a series) and every stream the
/// installed addons return for the selected video. Tapping a playable
/// stream opens the player.
///
/// The engine guesses the video to show streams for when it can (a movie, or
/// a `defaultVideoId`). For a series without one, this screen picks the first
/// sensible episode itself, and every episode tap re-`Load`s the field with
/// that video's stream path. Below [MetaDetailsScreen.wideBreakpoint] the
/// streams sit far below the episodes in one scroll view, so a tap is
/// answered where it happened: the tile goes selected at once and the stream
/// section scrolls into view while it waits for the engine's answer.
///
/// A torrent stream can be taken offline: the download button pins it through
/// the [DownloadsClient] with the play path's stream and addon requests plus
/// a meta snapshot, so Details and the Downloads screen render with no
/// network. The title is *not* put into the library: that would put it in the
/// library of every device on the account, where it is neither downloaded nor
/// linked. The library screen draws it because it is downloaded, and the
/// player records progress offline because the Rust side answers the failed
/// meta fetch from the snapshot (`downloads::kept_meta`). Playing that
/// release again plays the file on the device rather than streaming it
/// (`offline_play.dart`).
///
/// The sources list has two layouts, chosen by the global
/// [AppPrefs.streamsSectioned] rather than a per-title setting. **Sectioned**
/// (the default) groups every addon's answers by **resolution**, highest rung
/// first, with unreadable streams in a section of their own at the bottom.
/// Inside a section the order is [StreamOrder], and each row names its addon.
/// **Grouped** is a section per addon, in profile order, each addon's own
/// ranking intact. Every section or group starts collapsed until opened.
/// Which ones are open is remembered globally, under two keys because an
/// addon may share a name with a resolution ([AppPrefs.openStreamSections],
/// [AppPrefs.openStreamAddons]). A closed header still shows a count and,
/// when sectioned, the best swarm ([StreamSection.summary]).
///
/// One release is one row. Two listings of the same *content* collapse into
/// one, by [StreamInfo.sourceKey]: an info hash and file index, or a URL, the
/// identity a pin is already keyed by. The row carries the *union* of every
/// listing's trackers ([StreamSourceIndex]), so playback, a download and the
/// stats poll ask every tracker anybody named. The sectioned list collapses a
/// source across the whole list and says "Also from ..." when another addon
/// had it too. The grouped list keeps one copy per addon and collapses only
/// that addon's own repeats.
///
/// An addon that errors is collected below the working streams, named from
/// the profile and offering to open its details or uninstall it. Several at
/// once collapse into one summary row. An addon that answers with *nothing*
/// becomes one quiet line below the streams rather than its own empty
/// section. A still-waiting addon keeps its label and a spinner. The three
/// states never mix.
///
/// On a TV the artwork fills the screen ([TvBackdrop]) behind a header of
/// logo, one fact line, two of description and a row of buttons
/// ([TvMetaHeader]). Episodes are
/// a row ([TvEpisodeRow]), and sources are rows too ([TvSourceRows]): a card
/// per group and, under whichever is chosen, a row of its sources. So the
/// whole screen is one column the remote walks with four keys. Back comes
/// down a ladder: the open row of sources first, the screen second. The
/// remote starts on the header the first time a title is visited, where it
/// was left every time after ([DetailsVisit]), and on the last-used source
/// from a Continue watching tile ([openedFrom]). The remote's menu key or a
/// held select on an episode toggles watched, and a long season list is
/// picked from a [FilterMenu].
class MetaDetailsScreen extends StatefulWidget {
  const MetaDetailsScreen({
    super.key,
    required this.type,
    required this.id,
    this.videoId,
    this.openedFrom = DetailsOpenedFrom.elsewhere,
    this.driveOpener = const ServerDriveFileOpener(),
  });

  final String type;
  final String id;

  /// What the screen was opened from. On a television a title opens with the
  /// remote on the header the first time it is visited, back where it was
  /// left every time after, and on the card that carries on when it is opened
  /// from a Continue watching tile.
  final DetailsOpenedFrom openedFrom;

  /// The video to show streams for straight away (the continue-watching row
  /// knows it). Without it, the engine guesses, or the screen picks.
  final String? videoId;

  /// How a linked Drive file listed among the sources is turned into
  /// something playable. A parameter for the reason `LibraryScreen.driveOpener`
  /// is one: a widget test must not be pointed at the deployed server.
  final DriveFileOpener driveOpener;

  /// Above this width the streams sit in a side pane next to the details.
  static const double wideBreakpoint = 720;

  /// How many times any details screen has derived its sources list from
  /// scratch (see `_StreamDerivation`). A derivation is a handful of regexes
  /// per stream, a sort and a sectioning. The tests pin that a rebuild which
  /// changed none of its inputs, such as a download's progress tick once a
  /// second, does not pay for it again.
  @visibleForTesting
  static int debugStreamDerivations = 0;

  @override
  State<MetaDetailsScreen> createState() => _MetaDetailsScreenState();
}

/// The sources a details screen offers right now, as [SourcesProbe] reads
/// them: the title, the rows of the list in the order it draws them, and what
/// is still on its way. The rows are every row, including the ones a
/// collapsed section or a lazy list has not built.
typedef SourcesOnScreen = ({
  /// The title's name; null while its meta has not arrived.
  String? title,

  /// The video the rows are for: the episode's id, or the film's.
  String? videoId,

  /// Whether the list is sectioned by resolution (else grouped by addon).
  bool sectioned,

  /// A tapped episode whose streams have not come back yet: [rows] is
  /// empty rather than the previous episode's.
  bool awaiting,

  /// A series with no episode picked, so nothing has been asked for.
  bool noEpisode,

  /// The addons asked that have not answered.
  List<String> waitingFor,
  List<SourceRow> rows,
});

/// What a details screen says about its sources when asked from outside
/// the widget tree: the app driver's `streams` and `play` commands
/// (`lib/dev/driver/`, docs/DRIVING.md) and nothing else, the way
/// [PlayerProbe] is the player's. It reads the derivation the list is
/// drawn from and nothing in the app calls it.
abstract interface class SourcesProbe {
  SourcesOnScreen sourcesOnScreen();

  /// Plays [row] the way a tap on it does: the same dispatcher every
  /// layout's row calls. Completes when the player it pushed is popped.
  Future<void> playSource(SourceRow row);
}

/// Two of these screens can be on the stack at once (a genre chip opens
/// Discover, whose posters open another title), both on the one
/// `meta_details` field: see [SharedFieldScreen].
class _MetaDetailsScreenState extends State<MetaDetailsScreen>
    with SharedFieldScreen<MetaDetailsScreen, MetaDetailsState>
    implements SourcesProbe {
  @override
  SourcesOnScreen sourcesOnScreen() {
    final isSectioned = _prefs?.streamsSectioned ?? true;
    final state = _state;
    final meta = state?.meta;
    if (state == null || meta == null) {
      return (
        title: null,
        videoId: null,
        sectioned: isSectioned,
        awaiting: false,
        noEpisode: false,
        waitingFor: const [],
        rows: const [],
      );
    }
    final videoId = state.streamPath?.id ?? meta.id;
    final awaiting = _isAwaitingStreams(state);
    final derived = _deriveStreams(
      state,
      isSectioned: isSectioned,
      order: _prefs?.streamsOrder ?? StreamOrder.peersPerSize,
      driveFiles: _driveFilesFor(videoId),
      localFiles: _localFilesFor(videoId),
    );
    return (
      title: meta.name,
      videoId: awaiting ? _awaitingVideoId : videoId,
      sectioned: isSectioned,
      awaiting: awaiting,
      noEpisode:
          state.hasVideos &&
          state.streamPath == null &&
          state.allStreamGroups.isEmpty,
      waitingFor: [
        for (final group in state.allStreamGroups)
          if (group.isLoading) _addonNameOf(derived.profile, group),
      ],
      rows: awaiting
          ? const []
          : [
              if (isSectioned)
                for (final section in derived.sections) ...section.rows
              else
                for (final group in derived.grouped) ...group.rows,
            ],
    );
  }

  @override
  Future<void> playSource(SourceRow row) async {
    final state = _state;
    if (state == null) return;
    await _playRow(state, row);
  }

  CoreClient? _client;
  CoreFieldNotifier? _details;

  /// `ctx`, for the installed addons: a stream group that failed carries
  /// only the manifest URL it was asked at, and the profile is what turns
  /// that into an addon with a name that can be uninstalled.
  CoreFieldNotifier? _ctx;

  /// The downloads, when the app put a client above this screen (it always
  /// does; a test that does not care about downloads need not). Null leaves
  /// the download affordances off the tiles entirely.
  DownloadsClient? _downloadsClient;
  DownloadsController? _downloads;

  /// This title's rows as the last tick left them (see
  /// [_onDownloadsChanged]).
  List<DownloadView> _downloadsSeen = const [];

  /// The sources list as last derived, kept while its inputs stand (see
  /// [_deriveStreams]).
  _StreamDerivation? _derived;

  /// This device's Google Drive pairing, when the app put one above this
  /// screen. Null leaves the linked files out of the sources list entirely.
  /// That is also what a paired account with nothing matched to this title
  /// draws.
  DriveAccount? _driveAccount;

  /// This device's own videos, when the app put them above this screen:
  /// the matched ones are sources here the way linked Drive files are.
  LocalMedia? _localMedia;

  /// The app's preferences, for the sources list's layout. From the
  /// [PrefsScope] the app puts above every screen. A screen mounted without
  /// one (a widget test that does not care where the choice goes) gets
  /// [_ownPrefs] instead, which persists nothing.
  AppPrefs? _prefs;
  AppPrefs? _ownPrefs;

  /// The streams whose pin is in flight, by [_streamKey]. `add` blocks until
  /// the server takes the pin (for a magnet, until its metadata resolves), so
  /// a tapped tile has to say it is working.
  final Set<String> _pending = {};

  /// A play is between its tap and its player route. Held over the whole
  /// push, so the tile underneath the player cannot start a second one.
  bool _playing = false;

  /// The video of the last `Load` this screen dispatched (null lets the
  /// engine guess), so the field can be reloaded with the same selection.
  String? _requestedVideoId;

  /// Set once the screen has picked an episode on the engine's behalf (or
  /// was told which video to open), so a later state without a stream path
  /// (unload, another title) does not trigger it again.
  late bool _pickedInitialVideo = widget.videoId != null;

  /// The season the episode list shows; null until the user (or the
  /// selected episode) chooses one.
  int? _season;

  /// Where this title's screen was left last time ([DetailsVisit]), read
  /// once when the screen first has the preferences: what this screen
  /// writes while it is up must not move where it started.
  DetailsVisit? _lastVisit;
  bool _lastVisitRead = false;

  /// The write of where the viewer is, waiting for them to stop moving;
  /// see [_rememberVisit].
  Timer? _visitWrite;

  /// When the season or episode on screen was chosen, which is what a visit's
  /// [DetailsVisit.at] says: the last visit's time until something is chosen
  /// here, and the epoch for a title never visited. So leaving the screen,
  /// which writes the visit again, never makes an episode chosen before a
  /// binge look newer than the library's.
  late DateTime _visitAt =
      _lastVisit?.at ?? DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  /// Writes the visit when the app goes out of sight, which is the last
  /// moment there is to: a television's app is killed from the background
  /// without anything else being told. Hidden comes before paused on the
  /// way there, on every platform, and a minimised desktop window stops at
  /// hidden.
  late final AppLifecycleListener _lifecycle = AppLifecycleListener(
    onHide: _leaveVisit,
  );

  /// How far down the page is scrolled, as the visit stores it
  /// ([DetailsVisit.offset]). Followed while the viewer is using the page,
  /// and held at the last visit's while the page is still being put back
  /// there ([_arrival], [_offsetToRestore]).
  double _offset = 0;

  /// Whether [_offset] is the wide layout's left pane rather than the
  /// upright page ([DetailsVisit.offsetWide]). The two are one scroll view
  /// of different lengths, so an offset means something only in the layout
  /// it was taken in.
  bool _offsetWide = false;

  /// Where the remote stands on the ladder, as the visit stores it
  /// ([DetailsVisit.remote]): the last visit's until the remote is put
  /// down, then wherever it is.
  ({int level, int index, String? id})? _remoteAt;

  /// Where the remote is to be put on arrival on a television, once that
  /// stop is drawn: the stop the last visit left it on, or the
  /// last-used source from Continue watching. Null when there is nowhere
  /// to go but the header, and once the remote has been put down or the
  /// viewer has moved it ([_tryArrival]).
  ({int level, String? id, int index})? _arrival;

  /// Whether a frame is already asked to try [_arrival].
  bool _arrivalScheduled = false;

  /// The scroll offset a phone or a desktop is to be put back at once the
  /// page is long enough for it; null once it is there, once anything else
  /// has moved the page, once the layout is not the one it was taken in, or
  /// once [_restoreLife] is up ([_restoreOffset], [_dropRestore]).
  double? _offsetToRestore;

  /// Whether [_offsetToRestore] was taken in the wide layout.
  bool _restoreWide = false;

  /// How long a restore may stay armed once nothing more is on its way. The
  /// page grows as the addons answer, and a title with nothing to ask (no
  /// stream addon) never says it is done. A restore still armed after this
  /// would move a page the viewer has long been using.
  static const Duration _restoreLifetime = Duration(seconds: 20);
  Timer? _restoreLife;

  /// Set while the restore moves the page itself, so its own move is told
  /// from everyone else's ([_onPageScroll]).
  bool _restoring = false;

  /// The state on screen when the screen loaded its title again on coming
  /// back to it ([reloadField]). While it is still the one drawn, the title
  /// has not answered, so the page has not been put back yet whatever its
  /// length ([_restoreOffset]).
  MetaDetailsState? _reloadedFrom;

  /// How long the viewer has to stay on a season or an episode before it
  /// is written down. Walking the season pills changes the season once
  /// per press, and each change would otherwise be a write of the
  /// preferences file and a rebuild of everything that reads them.
  static const Duration _visitWriteDelay = Duration(seconds: 1);

  /// The load a walk along the episode row is waiting to make; see
  /// [_focusVideo].
  Timer? _focusSelect;

  /// The episode the last build drew as the selected one, so resting on it
  /// again is recognised as choosing nothing; see [_focusVideo].
  String? _shownVideoId;

  /// How long the remote has to stand still on an episode before its
  /// sources are asked for.
  ///
  /// Walking a season is one focus change per press, and each one would
  /// otherwise be a `Load` of that episode's streams: every addon asked
  /// about every episode the remote passed over. A wait is what tells
  /// passing through from arriving, and it is short enough that a viewer
  /// who has stopped does not notice it.
  static const Duration _focusSelectDelay = Duration(milliseconds: 350);

  /// The episode a tap asked for while the engine has not answered with its
  /// streams yet. The field still describes the previous selection, so
  /// until it catches up the screen follows this instead: the tile is the
  /// selected one and the stream section says it is working, rather than
  /// listing another episode's streams under this episode's name.
  ///
  /// Only a tap sets it. The pick this screen makes on the engine's behalf
  /// (see [_maybePickInitialVideo]) is not a tap and gets no such feedback.
  String? _awaitingVideoId;

  /// The stream section's header, so a tap on an episode can scroll it into
  /// view on a layout where it sits below the episode list. It is only in
  /// the tree while the viewport has reached it: a sliver far below the
  /// fold is never built, which is why [_narrowScroll] is here too.
  final GlobalKey _streamsKey = GlobalKey();

  /// The scroll view holding the title's own column: the whole page below
  /// the breakpoint, whose end is the stream section, and the left pane
  /// above it.
  final ScrollController _narrowScroll = ScrollController();

  /// That scroll view's key. It is one view at every width, so turning a
  /// phone across the breakpoint moves it rather than building it again.
  /// Built again, it started at the top with every section shut.
  final GlobalKey _pageKey = GlobalKey(debugLabel: 'details page');

  /// What the last build laid out (see [MetaDetailsScreen.wideBreakpoint]).
  /// On a wide layout the streams are already beside the episodes, so
  /// nothing has to scroll.
  bool _isWide = false;

  /// Whether the last build was the television one: one column of rows,
  /// where nothing scrolls itself either (the remote's focus is what
  /// moves, and a scroll of our own would fight it).
  bool _isTv = false;

  /// The [TvSourceGroup.label] whose sources are the second row, on a
  /// television; null with only the group row on screen.
  ///
  /// Deliberately not [AppPrefs.openStreamSections]: that is a *set* of
  /// resolutions, global and remembered across restarts, and this is one
  /// row at a time that Back closes. They share a word and nothing else.
  /// It is a label rather than an index so that streams arriving late,
  /// which re-section the list under it, cannot silently move the mark to
  /// another group.
  String? _openSourceGroup;

  /// The group whose row Back has just put away, which the card it was
  /// opened from must not reopen when focus lands back on it.
  ///
  /// Closing the row takes the card the remote was on off the screen, and the
  /// scope hands focus back to the group card above. That is a gain of focus
  /// like any other, which would otherwise reopen the very row the press had
  /// just closed and leave Back looking broken. It is cleared the moment
  /// focus reaches any other card, or the viewer presses this one again.
  String? _reopenSuppressed;

  /// Whether the build now in progress has actually drawn a row for
  /// [_openSourceGroup]: a rung the last state offered and this one does
  /// not leaves the label naming nothing, and the row went with it.
  ///
  /// Back has to ask this rather than whether the label is set, or a stale
  /// one swallows a whole press with nothing happening on screen. A label
  /// goes stale whenever the streams are re-fetched, a dead addon comes back,
  /// or an episode is picked from the row above while a resolution is open.
  bool _openSourceRowDrawn = false;

  /// The rung the viewer has settled on: the one they pressed select on, or,
  /// when they have walked away without choosing, whichever was open when
  /// they first moved the remote. Null while the screen is still the one
  /// deciding (see [_rungToOpen]).
  _DetailsRung? _chosenRung;

  /// Whether the viewer has shut the rung they had open, leaving the
  /// ladder a stack of header lines with nothing out.
  ///
  /// **What closing the chosen rung means, since it had to mean something.**
  /// The rungs are one at a time, so shutting the open one leaves no other
  /// rung for the press to fall back to. Reopening the next one down would be
  /// answering select with a rung the viewer did not ask for. So it shuts the
  /// ladder: the title block and the header lines, which is the contents page
  /// this ladder collapses into and a perfectly good thing to be looking at.
  /// The remote is not moved, because the header that was pressed is one of
  /// those lines and is still on the panel: what goes away is entirely below
  /// it.
  ///
  /// Kept apart from [_chosenRung] rather than folded into it as a null,
  /// because null there means the screen has not been told yet and falls back
  /// to the arrival order ([_rungToOpen]). That would open again, on the same
  /// frame, the rung the press had just shut.
  bool _rungsShut = false;

  /// The rung the last build drew open, so a move of the remote can freeze
  /// it (see [_watchTheRemote]) without the listener having to work out
  /// what is on screen.
  _DetailsRung? _shownRung;

  /// The plot's row on a television, which is where the remote starts
  /// ([_startAtTheTop]).
  final GlobalKey<TvLadderRowState> _headerRow = GlobalKey();

  /// The ladder's rows, asked where the remote is ([_noteTheRemote]) and
  /// told where to put it ([_tryArrival]).
  final TvLadderController _ladder = TvLadderController();

  /// How "More like this" is asked, from the [SimilarScope] above this
  /// screen (absent, a [MoreLikeThis] of the screen's own). Read once,
  /// because the question is asked once.
  late final SimilarAskBuilder _askSimilar = SimilarScope.of(context);

  /// Whether the question has gone out for this title, which is also the
  /// answer to *is there a rung*: a title that is not a film or a series
  /// is never asked about and draws none ([_maybeAskSimilar]).
  bool _similarAsked = false;

  /// What came back: the titles a catalogue confirmed, in the model's order.
  /// Null while the ask is out, which is when the header says it is looking.
  /// Empty when the server had nothing, could not be asked, or the guard
  /// dropped all of it, which takes the rung away again.
  List<SimilarTitle>? _similar;

  /// Whether there is a "More like this" rung on the panel at all.
  ///
  /// Three states and not two: never asked (not a film or a series) and
  /// asked-and-empty both draw nothing, and the wait between them is a
  /// header that says it is looking.
  bool get _hasSimilar =>
      _similarAsked && (_similar == null || _similar!.isNotEmpty);

  /// This title's cast and crew: the names it carries, and the server's
  /// whole list once the viewer has opened the list ([TitleCredits.ask]).
  /// Made the first time the screen draws them ([_creditsOf]).
  TitleCredits? _credits;

  /// Whether a television's Cast and crew rung was open when the screen
  /// was last drawn: what tells an opening, which asks for the whole list,
  /// from a redraw, which does not.
  bool _creditsWereOpen = false;

  /// What the credits row draws for [meta], and the object to ask for
  /// more through.
  TitleCredits _creditsOf(MetaItem meta) {
    var credits = _credits;
    if (credits == null) {
      credits = _credits = TitleCredits(
        type: widget.type,
        id: widget.id,
        provider: CreditsScope.of(context),
      );
      credits.addListener(_onCreditsChanged);
    }
    credits.own = creditsOf(meta);
    return credits;
  }

  /// The whole list has arrived: the row and its count are redrawn.
  void _onCreditsChanged() {
    if (mounted) setState(() {});
  }

  /// A name was chosen: that person's page where the list says who they
  /// are, else a search for the name. Over this screen either way, so Back
  /// comes back to the title, on the name.
  void _openCredit(Credit credit) {
    final person = personIdOf(credit);
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: RouteSettings(name: person == null ? 'search' : 'person'),
        builder: (_) => person == null
            ? SearchScreen(query: credit.query)
            : PersonScreen(id: person, name: credit.name),
      ),
    );
  }

  /// Whether this title's scores have been asked for ([_maybeAskRatings]).
  bool _ratingsAsked = false;

  /// The scores beyond the addon's IMDb rating: what this device
  /// remembers, then what the server answers. Null while neither is known,
  /// which the header draws as the addon's IMDb rating alone.
  TitleRatings? _ratings;

  /// Where the remote was first put down on this screen, and whether it
  /// has left. Where it starts is the screen's to choose; after that it is
  /// the viewer's, and nothing drawn later takes it off what they walked
  /// to.
  FocusNode? _startedOn;
  bool _remoteHasMoved = false;

  /// Whether the screen has put the remote down yet ([_startAtTheTop]).
  bool _placedTheRemote = false;

  /// Follows the remote, so the screen can tell the focus it chose from
  /// the focus the viewer chose.
  void _watchTheRemote() {
    final node = FocusManager.instance.primaryFocus;
    // A scope is what holds focus between one tile losing it and the next
    // taking it (a row closing, a sliver rebuilt). It is nowhere the viewer
    // can have moved the remote to.
    if (node == null || node is FocusScopeNode) return;
    _noteWhetherInTheStreams(node);
    if (_startedOn == null) {
      _startedOn = node;
    } else if (node != _startedOn && !_remoteHasMoved) {
      _remoteHasMoved = true;
      // The remote has left where the screen put it, so which rung is open
      // is the viewer's from here: a last-used source arriving late must
      // not shut the rung they walked into. Whatever is open when they
      // move is what they are looking at, even though they never pressed
      // select on its header.
      _chosenRung ??= _shownRung;
      // And where the remote is is theirs too: a remembered stop drawn
      // after this must not take it back off what they walked to.
      _arrival = null;
    }
    if (_arrival == null) _noteTheRemote(node);
  }

  /// Whether the remote is on the row of stream groups or on the open row
  /// under it: the two rows a Back press puts the open row away from.
  ///
  /// Anywhere else Back leaves the screen. The first group is opened on
  /// arrival, while the remote is still up on the header, and a press that
  /// closed a row below the fold there looked like a press that did
  /// nothing.
  bool _remoteInTheStreams = false;

  void _noteWhetherInTheStreams(FocusNode node) {
    final level = _ladder.locate(node)?.level;
    final inTheStreams = level == _ladderGroups || level == _ladderSources;
    if (inTheStreams == _remoteInTheStreams || !mounted) return;
    setState(() => _remoteInTheStreams = inTheStreams);
  }

  /// Writes down where [node] is on the ladder, when it is a stop of it: not
  /// a control of the app bar, nor a screen pushed over this one.
  void _noteTheRemote(FocusNode node) {
    final at = _ladder.locate(node);
    if (at != null) _remoteAt = at;
  }

  /// Puts the remote on the header once it is drawn: on the plot, or on the
  /// first of the buttons under it when the plot is not a stop. So a title
  /// opens at the top of its page: what it is, before what to play it from.
  ///
  /// **Every opening of the screen starts here**, a title played before
  /// included. The remote used to start on the rung the title is for: the
  /// last-used source, the episode row, the first group of sources. A card
  /// taking focus scrolls itself to the middle of the panel
  /// ([FocusableTile]), so the screen opened scrolled past its own title and
  /// plot. Which rung is *open* is still the title's choice ([_rungToOpen]):
  /// it is drawn right under the header, a press or two down. Coming back to
  /// the screen, from the player or from a screen pushed over it, is not an
  /// opening. The state is the one the viewer left, and the route hands the
  /// remote back to the card it was on.
  ///
  /// Nothing in the rungs asks for the remote on arrival. So nothing that
  /// arrives late (streams, or the last-used source the engine reports
  /// seconds after them) can take it off the header and move the page.
  ///
  /// Once, after the frame that first draws the header: its stops attach
  /// at layout, so the build is too early to ask the row for them.
  ///
  /// **A title visited before goes on to where it was left**, and one
  /// opened from Continue watching to its last-used source ([_arrival]):
  /// the header holds the remote until that stop is drawn, which for a
  /// source is when its addon answers ([_tryArrival]).
  void _startAtTheTop() {
    if (_placedTheRemote && _arrival == null) return;
    if (_arrivalScheduled) return;
    _arrivalScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _arrivalScheduled = false;
      if (!mounted) return;
      final arrived = _tryArrival();
      if (_placedTheRemote) return;
      _placedTheRemote = true;
      if (arrived) return;
      if (_headerRow.currentState?.focusRemembered(up: true) ?? false) return;
      _ladder.focusStop(_ladderTitleButtons);
    });
  }

  /// Decides where the remote goes on arrival ([_arrival]) and where a
  /// phone's page scrolls to ([_offsetToRestore]), from where the screen
  /// was opened from and the last [visit].
  ///
  /// Never visited: nothing, which is the top of the page with the remote
  /// on the header. Visited: on a television the stop the remote was left
  /// on, with the rung and the group of sources that were open around it
  /// open again (the page follows the stop, [_placeRemote]); elsewhere the
  /// page scrolled as far. From Continue watching: on a television the
  /// last-used source, whatever the visit says.
  void _planArrival(DetailsVisit? visit) {
    final isTv = DeviceScope.isTv(context);
    final remote = visit?.remote;
    final level = remote == null ? null : _ladderLevelNamed(remote.row);
    if (visit != null) {
      _offset = visit.offset ?? 0;
      _offsetWide = visit.offsetWide;
      if (level != null) {
        _remoteAt = (level: level, index: remote!.index, id: remote.id);
      }
    }
    if (widget.openedFrom == DetailsOpenedFrom.continueWatching) {
      // A phone opens at the top, the way it always opened from there:
      // there is no remote to put on the card, and the card is at the
      // head of the sources.
      if (isTv) {
        _arrival = (level: _ladderLastUsed, id: null, index: 0);
      }
      return;
    }
    if (visit == null) return;
    if (!isTv) {
      final offset = visit.offset;
      if (offset != null) _armRestore(offset, wide: visit.offsetWide);
      return;
    }
    if (remote != null) {
      _chosenRung = _DetailsRung.values.asNameMap()[remote.rung];
      _openSourceGroup = remote.group;
      // Up from a source restored is the pill of its group, the way it was
      // walked, not the first pill, which would open another group.
      final group = remote.group;
      if (level == _ladderSources && group != null) {
        _ladder.remember(_ladderGroups, id: group);
      }
    }
    _arrival = (
      level: level ?? _ladderInfo,
      id: level == null ? null : remote?.id,
      index: level == null ? 0 : remote!.index,
    );
  }

  /// Puts the remote on [_arrival]'s stop if it is drawn, and says whether
  /// it did.
  ///
  /// A stop not drawn yet is waited for while the remote waits on the header.
  /// A source turns up when its addon answers, and the last-used source with
  /// the streams. Once whatever the stop depends on has all arrived and it is
  /// still not there, the nearest stop of the same rung takes its place: the
  /// same row, then the rows above it in the rung, then the header. Either
  /// way the arrival is over, and nothing drawn later moves the remote. Nor
  /// does anything once the viewer has moved it themselves
  /// ([_watchTheRemote]).
  bool _tryArrival() {
    final state = ownState;
    final arrival = _beforeTheButtonsRow(_arrival);
    if (arrival == null || state == null) return false;
    if (_placeRemote(arrival.level, id: arrival.id, index: arrival.index)) {
      return true;
    }
    if (!_settledFor(arrival.level, state)) return false;
    _arrival = null;
    for (final level in _fallbacksOf(arrival.level)) {
      final index = level == arrival.level ? arrival.index : 0;
      if (_placeRemote(level, index: index)) return true;
    }
    return false;
  }

  /// [arrival] read the way it was written. A visit written before the
  /// buttons had a row of their own counted them as stops of the header's
  /// row, after the plot, in the order they are drawn now. So a stop of the
  /// header past its first is a button: the one at that place, counting
  /// the plot when it is a stop. A visit written since has only the plot
  /// in the header's row.
  ({int level, String? id, int index})? _beforeTheButtonsRow(
    ({int level, String? id, int index})? arrival,
  ) {
    if (arrival == null || arrival.level != _ladderInfo || arrival.index == 0) {
      return arrival;
    }
    final plot = _ladder.hasStop(_ladderInfo) ? 1 : 0;
    return (level: _ladderTitleButtons, id: null, index: arrival.index - plot);
  }

  /// Puts the remote on a stop of the row at [level]
  /// ([TvLadderController.focusStop]), when that stop is drawn.
  ///
  /// The page follows the stop. A card that takes focus scrolls itself to the
  /// middle of the panel ([FocusableTile]), which is where it was when the
  /// page was left; that is how a television's page got scrolled in the first
  /// place. So the stop brings the offset back with it, and no stored offset
  /// is laid over it.
  bool _placeRemote(int level, {String? id, int index = 0}) {
    if (!_ladder.hasStop(level, id: id)) return false;
    _arrival = null;
    _ladder.focusStop(level, id: id, index: index);
    return true;
  }

  /// Whether everything a stop at [level] depends on has arrived, so a
  /// stop still not drawn is not going to be.
  bool _settledFor(int level, MetaDetailsState state) {
    // The header and the episodes are drawn with the title.
    if (level < _ladderLastUsedHeader) return true;
    if (level >= _ladderSimilarHeader && level < _ladderAddonsHeader) {
      return !_hasSimilar || _similar != null;
    }
    return _streamsSettled(state);
  }

  /// Whether every addon asked for the selected video's sources has answered.
  /// Then the engine's last-used source has been decided too, since it is
  /// read out of those answers.
  bool _streamsSettled(MetaDetailsState state) {
    return state.allStreamGroups.isNotEmpty && !state.isLoadingStreams;
  }

  /// Where the remote goes when the stop at [level] is gone: that row, the
  /// rows above it in its rung, then the header. Never down, and never
  /// into the stream controls from a source: a remote that cannot be put
  /// back is put back above where it was, on the rung it was in.
  static Iterable<int> _fallbacksOf(int level) sync* {
    const rungs = [
      _ladderEpisodesHeader,
      _ladderLastUsedHeader,
      _ladderSourcesHeader,
      _ladderSimilarHeader,
      _ladderCreditsHeader,
      _ladderAddonsHeader,
    ];
    final rung = rungs.lastWhere((r) => r <= level, orElse: () => _ladderInfo);
    final rows = _ladderRowNames.keys.toList()..sort((a, b) => b - a);
    for (final row in rows) {
      if (row > level || row < rung) continue;
      if (row != level &&
          (row == _ladderStreamControls || row == _ladderStreamOrder)) {
        continue;
      }
      yield row;
    }
    if (rung != _ladderInfo) yield _ladderInfo;
  }

  /// Puts a phone's or a desktop's page back where the last visit left it
  /// ([_offsetToRestore]), as far as the page is long yet: the sources at
  /// the foot of it arrive after the title, so the page grows to the
  /// offset over a few frames. Done when it gets there, when everything
  /// has arrived and it is as far as it goes, or when the viewer drags the
  /// page themselves ([_onPageScroll]).
  void _restoreOffset() {
    final target = _offsetToRestore;
    final state = ownState;
    if (target == null || state == null || !_narrowScroll.hasClients) return;
    final position = _narrowScroll.position;
    final reachable = math.min(target, position.maxScrollExtent);
    if (reachable > position.pixels) {
      _restoring = true;
      try {
        position.jumpTo(reachable);
      } finally {
        _restoring = false;
      }
    }
    // The clock starts only once nothing is on its way: a title still to
    // answer the screen's Load, or addons still asking, may yet grow the
    // page however long they take.
    final waiting = identical(state, _reloadedFrom) || state.isLoadingStreams;
    if (!waiting && _restoreLife == null) _startRestoreClock();
    if (identical(state, _reloadedFrom)) return;
    _reloadedFrom = null;
    if (reachable >= target || _streamsSettled(state)) {
      _dropRestore();
      _offset = position.pixels;
    }
  }

  /// Arms a restore of the page to [offset], taken in the wide layout or
  /// not ([wide]), until [_restoreLifetime] passes with nothing on its way.
  /// The clock starts only once the page is drawn with nothing more to come
  /// ([_restoreOffset]): before that, however long, the page may yet grow.
  void _armRestore(double offset, {required bool wide}) {
    _offsetToRestore = offset;
    _restoreWide = wide;
    _restoreLife?.cancel();
    _restoreLife = null;
  }

  /// Gives the restore [_restoreLifetime] from now.
  void _startRestoreClock() {
    _restoreLife = Timer(_restoreLifetime, _dropRestore);
  }

  /// The page is no longer to be put back: it got there, something else
  /// moved it, or it waited too long.
  void _dropRestore() {
    _offsetToRestore = null;
    _reloadedFrom = null;
    _restoreLife?.cancel();
    _restoreLife = null;
  }

  /// Anything but the restore moving the page ends the restoring: a drag, a
  /// wheel, a key, a scrollbar, the screen bringing the streams into view.
  /// Only the page's own scrolling counts. A row of cards inside it scrolls
  /// itself into place as it is built. Nor does the page settling back
  /// inside its ends: a part measured shorter than it was guessed leaves it
  /// past the end for a moment, and the move back is no one's.
  bool _onPageScroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification &&
        notification.depth == 0 &&
        !notification.metrics.outOfRange &&
        !_restoring) {
      _dropRestore();
    }
    return false;
  }

  /// A finger or a pointer put down on the page is the viewer taking it
  /// over, before anything has scrolled: a tap that shuts a section shortens
  /// the page, and a restore still armed would scroll it back down.
  void _onPagePointer(PointerEvent event) => _dropRestore();

  /// Follows the page's scroll for the visit, except while the page is
  /// still being put back where the last one left it.
  void _followTheScroll() {
    if (_offsetToRestore != null || _arrival != null) return;
    if (_narrowScroll.hasClients) {
      _offset = _narrowScroll.offset;
      _offsetWide = _isWide;
    }
  }

  /// Which rung of the collapsing ladder is open.
  ///
  /// **What is open on arrival is whatever the title is for.** A viewer who
  /// has played this title before came back to carry on, so the rung with
  /// the last-used source on it is out and select plays it; a series they
  /// have not played is a choice of episode; a film they have not played is
  /// a choice of source. Rung zero would be right for none of them.
  ///
  /// Once the viewer has chosen, that choice stands, and a rung arriving late
  /// does not move it. Choosing is select on a header, or simply walking the
  /// remote off where the screen put it ([_watchTheRemote]). The last-used
  /// source is written down by the player and comes back seconds after the
  /// streams do. That is the same bug as leaving the remote where it was,
  /// wearing a different hat.
  ///
  /// A rung that is not drawn cannot be open, so a choice the next state
  /// has nothing for falls back to the arrival order rather than leaving
  /// the screen with nothing out. A viewer who shut the rung they had open
  /// is the one case where nothing being out is the answer ([_rungsShut]):
  /// they asked for it, and a late arrival does not undo it.
  ///
  /// [_DetailsRung.moreLikeThis] is in what is *drawn* and not in that
  /// arrival order: a viewer can open it and stay in it, and nothing else
  /// ever will. See the rung.
  _DetailsRung? _rungToOpen(
    MetaDetailsState state, {
    required bool hasLastUsed,
    required bool hasSources,
    required bool hasAddons,
  }) {
    if (_rungsShut) return null;
    final drawn = {
      if (hasLastUsed) _DetailsRung.continueWatching,
      if (state.hasVideos) _DetailsRung.episodes,
      if (hasSources) _DetailsRung.sources,
      if (_hasSimilar) _DetailsRung.moreLikeThis,
      if (state.meta case final meta? when creditsOf(meta).isNotEmpty)
        _DetailsRung.castAndCrew,
      if (hasAddons) _DetailsRung.addons,
    };
    final chosen = _chosenRung;
    if (chosen != null && drawn.contains(chosen)) return chosen;
    for (final rung in [
      _DetailsRung.continueWatching,
      if (state.hasVideos) _DetailsRung.episodes,
      _DetailsRung.sources,
      _DetailsRung.addons,
    ]) {
      if (drawn.contains(rung)) return rung;
    }
    return null;
  }

  /// Select on a rung's header: this one opens, and whichever was open closes
  /// with it. If this *is* the one that was open, it closes instead and the
  /// ladder is left shut ([_rungsShut]).
  ///
  /// A header that only ever opens is a control that lies about being a
  /// toggle, and on a television it is worse than on a phone: there is no
  /// scrollbar and no gesture to put away a rung opened to look at one
  /// thing. The chevron on the line says open or shut, and this is what
  /// makes the press match it.
  ///
  /// [_shownRung] and not [_chosenRung] is what the press is measured
  /// against: what a viewer means by "the one that is open" is the one
  /// they can see out, which is what the last build drew.
  void _selectRung(_DetailsRung rung) => setState(() {
    _rungsShut = _shownRung == rung;
    _chosenRung = rung;
  });

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_watchTheRemote);
    _narrowScroll.addListener(_followTheScroll);
    _lifecycle;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = CoreScope.of(context);
    if (_client != client) {
      _details?.dispose();
      _ctx?.dispose();
      _client = client;
      _details = CoreFieldNotifier(client, CoreField.metaDetails)
        ..addListener(onFieldChanged);
      _ctx = CoreFieldNotifier(client, CoreField.ctx)
        ..addListener(_onProfileChanged);
      _load(widget.videoId);
    }
    // Reading the scope here is what subscribes to it: an `InheritedNotifier`
    // rebuilds its dependents when the value changes, so a layout chosen on
    // another screen is already in place when this one comes back.
    final prefs =
        PrefsScope.maybeOf(context) ?? (_ownPrefs ??= AppPrefs.inMemory());
    if (_prefs != prefs) {
      _prefs?.removeListener(_onPrefsChanged);
      _prefs = prefs..addListener(_onPrefsChanged);
    }
    if (!_lastVisitRead) {
      _lastVisitRead = true;
      _lastVisit = prefs.detailsVisits.forMeta(widget.id);
      _planArrival(_lastVisit);
    }
    // Read here for the reason the preferences above are: [DriveAccountScope]
    // is an `InheritedNotifier` too, so a match landing while this screen is
    // up runs this again and the Drive row appears without anything here
    // subscribing to anything.
    _driveAccount = DriveAccountScope.maybeOf(context);
    // The same for this device's videos: a scan that matches one while the
    // screen is up adds its row.
    _localMedia = LocalMediaScope.maybeOf(context);
    final downloads = DownloadsScope.maybeOf(context);
    if (_downloadsClient != downloads) {
      _downloads
        ?..removeListener(_onDownloadsChanged)
        ..dispose();
      _downloadsClient = downloads;
      _downloadsSeen = const [];
      _downloads = downloads == null
          ? null
          : (DownloadsController(downloads)..addListener(_onDownloadsChanged));
    }
    trackRoute();
    // A key can arrive after the title has: the preferences are read
    // asynchronously at start-up, and the settings screen where one is pasted
    // in is a few presses from here. [PrefsScope] is an `InheritedNotifier`,
    // so a key written anywhere runs this again. That is the only moment a
    // screen already on the stack has to notice one.
    final state = ownState;
    if (state != null) _maybeAskSimilar(state);
  }

  /// A tick moved some download's numbers. Only a change to one of *this
  /// title's* rows is drawn here: the ticker reports every row that moved,
  /// once a second, for as long as anything is downloading, and a screen
  /// sitting under the player while another title comes in has nothing to
  /// redraw for it. Rows are compared by the map behind each view. A progress
  /// tick replaces the maps of the rows it moved and keeps the others, so
  /// identity is the whole test.
  void _onDownloadsChanged() {
    final downloads = _downloads;
    if (!mounted || downloads == null) return;
    final rows = downloads.ofMeta(widget.id);
    if (_sameRows(rows, _downloadsSeen)) return;
    _downloadsSeen = rows;
    setState(() {});
  }

  static bool _sameRows(List<DownloadView> a, List<DownloadView> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i].json, b[i].json)) return false;
    }
    return true;
  }

  void _onProfileChanged() {
    if (mounted) setState(() {});
  }

  void _onPrefsChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _leaveVisit();
    releaseField();
    _lifecycle.dispose();
    FocusManager.instance.removeListener(_watchTheRemote);
    _focusSelect?.cancel();
    _restoreLife?.cancel();
    _narrowScroll.dispose();
    _details?.dispose();
    _ctx
      ?..removeListener(_onProfileChanged)
      ..dispose();
    _downloads
      ?..removeListener(_onDownloadsChanged)
      ..dispose();
    _prefs?.removeListener(_onPrefsChanged);
    _ownPrefs?.dispose();
    _credits
      ?..removeListener(_onCreditsChanged)
      ..dispose();
    super.dispose();
  }

  @override
  CoreField get sharedField => CoreField.metaDetails;

  @override
  CoreClient? get coreClient => _client;

  @override
  CoreFieldNotifier? get fieldNotifier => _details;

  @override
  MetaDetailsState parseField(Map<String, dynamic> json) =>
      MetaDetailsState.fromJson(json);

  /// Its `metaPath` names this title (another title, or the unloaded field,
  /// does not).
  @override
  bool isOwnState(MetaDetailsState state) => state.metaPath?.id == widget.id;

  /// **The title on its way back waits behind the one drawn.** Coming back
  /// to this screen from another title loads this one again
  /// ([reloadField]), and the engine's first answer names this title with
  /// its meta not in yet. Drawn, that answer is the spinner. It took the
  /// page down, and the page built again after it started at the top with
  /// every section shut. So once the title has been drawn, a state without
  /// its meta keeps the page as it was. An error is still drawn. (Over a
  /// page with no meta yet, it changes nothing: both are the spinner.)
  @override
  bool waitsBehind(MetaDetailsState shown, MetaDetailsState next) =>
      next.meta == null && next.metaError == null;

  /// Back on top: load this title again with the selection it had.
  ///
  /// The streams are asked again too, and the page is shorter until they
  /// are in. So a phone's page is put back where it was left
  /// ([_offsetToRestore]) once the answers have grown it again
  /// ([_reloadedFrom]).
  @override
  void reloadField() {
    if (!_isTv && _narrowScroll.hasClients) {
      _armRestore(_narrowScroll.offset, wide: _isWide);
      _reloadedFrom = ownState;
    }
    _load(_requestedVideoId ?? ownState?.streamPath?.id);
  }

  @override
  void didReceiveOwnState(MetaDetailsState state) {
    if (_awaitingVideoId != null && state.streamPath?.id == _awaitingVideoId) {
      // The answer to the tap: the section is no longer a spinner but the
      // streams themselves, so put it back at the top of the screen.
      _awaitingVideoId = null;
      _revealStreams(atEnd: false);
    }
    _maybePickInitialVideo(state);
    _maybeAskSimilar(state);
    _maybeAskRatings(state);
  }

  /// Puts the remembered scores up and asks for newer ones, once, as soon
  /// as the title is known.
  ///
  /// Nothing waits on it. The remembered scores are assigned without a
  /// `setState` because the one caller is followed by a build:
  /// `onFieldChanged` has already marked the screen for the new own state.
  /// The preferences are always in hand by then: they are read in
  /// `didChangeDependencies`, before the field's first state can arrive. A
  /// server answer arrives whenever it does and only adds to the header. A
  /// failure leaves whatever was shown.
  void _maybeAskRatings(MetaDetailsState state) {
    final prefs = _prefs;
    if (!mounted || _ratingsAsked || state.meta == null || prefs == null) {
      return;
    }
    if (!RatingsService.askable(type: widget.type, id: widget.id)) return;
    _ratingsAsked = true;
    final service = RatingsService(
      prefs: prefs,
      provider: RatingsScope.of(context),
    );
    _ratings = service.remembered(type: widget.type, id: widget.id);
    unawaited(_ratingsFor(service));
  }

  Future<void> _ratingsFor(RatingsService service) async {
    final ratings = await service.refreshed(type: widget.type, id: widget.id);
    if (ratings != null && mounted) setState(() => _ratings = ratings);
  }

  /// Asks what this title is like, once, as soon as the title itself is
  /// known. That is when the rest of the ladder is drawn, so the rung's
  /// header arrives with it rather than after.
  ///
  /// **Every film and series is asked about.** There is no setting to wait
  /// for: the server holds the key and answers everybody. So the rung appears
  /// saying it is looking on every such title. It goes away again when an
  /// empty answer lands ([_hasSimilar]): no answer, a failure, or a list the
  /// guard emptied. Any other type is not asked about at all, because the
  /// server answers only these two and the header would be a promise the
  /// screen already knows it cannot keep.
  void _maybeAskSimilar(MetaDetailsState state) {
    final meta = state.meta;
    final prefs = _prefs;
    if (!mounted || _similarAsked || meta == null || prefs == null) return;
    if (widget.type != 'movie' && widget.type != 'series') return;
    _similarAsked = true;
    unawaited(_similarFor(prefs));
  }

  Future<void> _similarFor(AppPrefs prefs) async {
    final titles = await _askSimilar(prefs)(type: widget.type, id: widget.id);
    // Late by design: a remembered answer is quick, and the first ask of a
    // title anywhere waits on the model behind the server. Everything about
    // what this must not disturb on the way in is in [_tvSimilarRung].
    if (mounted) setState(() => _similar = titles);
  }

  /// The last visit to resume from ([_lastVisit]), or null to start the
  /// way a title never visited here does.
  ///
  /// Null when the screen was told which episode to open, since the
  /// continue-watching row and the player's next episode know better. Also
  /// null when the library has watched something since the visit: the player
  /// moves on to the next episode by itself, and a viewer back from a binge
  /// wants the episode they stopped on, not the one they chose before it.
  /// Otherwise the visit wins, because it is the newer of the two: the
  /// library's episode is what was watched, the visit is where the viewer
  /// went after.
  DetailsVisit? _visitToResume(MetaDetailsState state) {
    final visit = _lastVisit;
    if (visit == null || widget.videoId != null) return null;
    final watched = state.libraryItem?.lastWatched;
    if (watched != null && watched.isAfter(visit.at)) return null;
    return visit;
  }

  /// The episode to open on when the screen picks one: the one it was
  /// told, else the last visit's ([_visitToResume]). Null leaves the pick
  /// to [MetaDetailsState.initialVideo], which falls back on the library's
  /// last-watched episode.
  String? _preferredVideoId(MetaDetailsState state) =>
      widget.videoId ?? _visitToResume(state)?.videoId;

  /// The season to open on before the viewer or the selection chooses one:
  /// the last visit's, which need not be its episode's, since walking the
  /// pills changes the season without choosing an episode.
  int? _resumedSeason(MetaDetailsState state, List<int> seasons) {
    final season = _visitToResume(state)?.season;
    return season != null && seasons.contains(season) ? season : null;
  }

  /// Writes down the season or episode the viewer is on, once they have
  /// stayed there for [_visitWriteDelay]. See [DetailsVisitMemory].
  void _rememberVisit() {
    _visitAt = DateTime.now().toUtc();
    _visitWrite?.cancel();
    _visitWrite = Timer(_visitWriteDelay, _writeVisit);
  }

  void _writeVisit() {
    _visitWrite = null;
    final prefs = _prefs;
    final visit = _currentVisit();
    if (prefs == null || visit == null) return;
    unawaited(prefs.setDetailsVisits(prefs.detailsVisits.withVisit(visit)));
  }

  /// Where the viewer is now, as a visit: the season and episode for a
  /// series, how far the page is scrolled, and on a television where the
  /// remote stands. Null before the title is in.
  DetailsVisit? _currentVisit() {
    final state = ownState;
    final meta = state?.meta;
    if (state == null || meta == null) return null;
    final videoId = state.hasVideos
        ? _requestedVideoId ?? state.streamPath?.id
        : null;
    final remote = _remoteAt;
    final row = remote == null ? null : _ladderRowNames[remote.level];
    return DetailsVisit(
      meta: widget.id,
      season: state.hasVideos
          ? _season ??
                (videoId == null ? null : meta.videoById(videoId)?.season)
          : null,
      videoId: videoId,
      at: _visitAt,
      offset: _offset > 0 ? _offset : null,
      offsetWide: _offset > 0 && _offsetWide,
      remote: !_isTv || row == null
          ? null
          : DetailsRemote(
              row: row,
              index: remote!.index,
              id: remote.id,
              rung: _chosenRung?.name,
              group: _openSourceGroup,
            ),
    );
  }

  /// The viewer is leaving (the screen is going, the player is going over it,
  /// the app is going to the background), so where they are is written now, a
  /// season change still waiting included. It runs before the field is let
  /// go, since the field is what the visit is read from.
  /// [AppPrefs.setDetailsVisits] tells no listener, so writing while the tree
  /// comes down asks nothing of it.
  void _leaveVisit() {
    _visitWrite?.cancel();
    _writeVisit();
  }

  /// The season pills moved the episode list.
  void _chooseSeason(int season) {
    setState(() => _season = season);
    _rememberVisit();
  }

  /// The episode the screen shows as selected: the tap in flight, else the
  /// engine's own selection.
  String? _selectedVideoId(MetaDetailsState state) =>
      _awaitingVideoId ?? state.streamPath?.id;

  /// How far into [video] the library says the viewer got, `0..1`, or null
  /// when it says nothing about this episode.
  ///
  /// The engine keeps one resume point per title (`libraryItem.state`), so
  /// this answers for at most one episode of a series (the last one played)
  /// and null for every other. That is the whole of what is known: there is
  /// no per-episode progress to read, and inventing one from the watched list
  /// would draw a bar nobody's viewing produced.
  double? _resumeProgress(MetaDetailsState state, VideoInfo video) {
    final item = state.libraryItem;
    if (item == null || item.videoId != video.id) return null;
    return item.progress;
  }

  /// Whether the streams on screen are the previous selection's, because a
  /// tap has asked for another episode and nothing has come back yet.
  bool _isAwaitingStreams(MetaDetailsState state) =>
      _awaitingVideoId != null && state.streamPath?.id != _awaitingVideoId;

  MetaDetailsState? get _state => ownState;

  /// Dispatches `Load MetaDetails` for this title, showing [videoId]'s
  /// streams (or letting the engine guess), and takes the field over.
  void _load(String? videoId) {
    _requestedVideoId = videoId;
    _awaitingVideoId = null;
    // The open row is left where it is. Choosing a new season, episode or
    // group refreshes what is *below* it; it does not put away a row the
    // viewer has already chosen, because the move that asked for this is
    // usually a step along a path they picked -- the same resolution of
    // the next episode, say. A label the new answer has no group for draws
    // no row anyway ([_openSourceRowDrawn]), so nothing has to be cleared
    // for that either.
    claimField();
    _client?.dispatch(
      CoreActions.loadMetaDetails(
        type: widget.type,
        id: widget.id,
        videoId: videoId,
      ),
    );
  }

  /// Mirrors `selected_guess_stream_update`: when the engine will not pick a
  /// stream path for this title (a series without a default video), select
  /// the initial episode once the meta is in so streams load without a tap.
  void _maybePickInitialVideo(MetaDetailsState state) {
    if (_pickedInitialVideo) return;
    if (state.streamPath != null || state.engineWillGuessStream) return;
    final video = state.initialVideo(preferred: _preferredVideoId(state));
    if (video == null) return;
    _pickedInitialVideo = true;
    _selectVideo(video);
    // A visit left on a season other than its episode's opens on that season
    // still: the pills were walked after the episode was chosen.
    final season = _resumedSeason(state, state.meta?.seasons ?? const []);
    if (season != null && season != video.season && mounted) {
      setState(() => _season = season);
    }
  }

  /// Shows [video]'s streams. [reveal] is a selection the user made (a tap
  /// on an episode, the player asking for the next one) rather than one the
  /// screen made for them, and on a narrow layout it is acknowledged where
  /// the user is looking. On a wide one there is nothing to acknowledge:
  /// the streams pane is beside the episode and answers for itself. On a
  /// television there is nothing to scroll *with*: the sources are the row
  /// below the episodes and the remote is what walks to them, so a scroll
  /// of the screen's own would take the card the press was made on out
  /// from under the focus that is still on it.
  void _selectVideo(VideoInfo video, {bool reveal = false}) {
    // A press answers for itself: whatever the walk was about to ask for,
    // this is the episode the viewer means.
    _focusSelect?.cancel();
    _load(video.id);
    final acknowledge = reveal && !_isWide && !_isTv;
    if (acknowledge) _awaitingVideoId = video.id;
    if (mounted) setState(() => _season = video.season);
    _rememberVisit();
    if (acknowledge) _revealStreams(atEnd: true);
  }

  /// The remote has come to rest on a group card: open its sources,
  /// unless this is the card Back has just closed one from (see
  /// [_reopenSuppressed]).
  void _focusSourceGroup(String label) {
    if (_reopenSuppressed == label) {
      _reopenSuppressed = null;
      return;
    }
    setState(() {
      _openSourceGroup = label;
      _reopenSuppressed = null;
    });
  }

  /// The remote has come to rest on [video] in the episode row: show its
  /// sources, once it has stood there for [_focusSelectDelay].
  ///
  /// The highlight is what says which episode the rows below are about, so
  /// walking the row updates them and select is left to mean "play this", one
  /// press deeper. Nothing is asked for an episode already loaded, so walking
  /// away and back costs nothing.
  void _focusVideo(VideoInfo video) {
    // Nothing has been chosen: this is the episode whose sources are
    // already on screen, which the remote passes back over on its way
    // along the row (and lands on when it first arrives from below).
    // Asking again would re-ask every addon and refresh rows that are
    // already right.
    if (video.id == _requestedVideoId || video.id == _shownVideoId) return;
    _focusSelect?.cancel();
    _focusSelect = Timer(_focusSelectDelay, () {
      if (mounted) _selectVideo(video);
    });
  }

  /// Brings the stream section into view when it is not already beside the
  /// episode list. Below the breakpoint the two are one scroll view and the
  /// streams are far below the tap, so without this the screen looks as if
  /// nothing happened.
  ///
  /// It takes two goes, one per moment the user gets an answer, and they
  /// scroll differently because of what the viewport has laid out. On the tap
  /// the section is still below the fold: its header is in the tree but has
  /// no place in the viewport yet. So `ensureVisible` has nothing to measure,
  /// and the scroll is to the end of the page instead. That is the section,
  /// since everything it holds while it waits fits on a screen. Once the
  /// streams are in, the header is on screen and a real target: it goes to
  /// the top and the list fills the screen under it.
  ///
  /// Always after the frame the state change schedules, so it measures the
  /// section that is on its way in rather than the one going out.
  void _revealStreams({required bool atEnd}) {
    if (_isWide || _isTv) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_narrowScroll.hasClients) return;
      const duration = Duration(milliseconds: 250);
      const curve = Curves.easeOut;
      final header = atEnd ? null : _streamsKey.currentContext;
      if (header == null) {
        _narrowScroll.animateTo(
          _narrowScroll.position.maxScrollExtent,
          duration: duration,
          curve: curve,
        );
      } else {
        Scrollable.ensureVisible(header, duration: duration, curve: curve);
      }
    });
  }

  /// Bookmark: `AddToLibrary` with the meta item as received, or
  /// `RemoveFromLibrary` by id. The engine refreshes `libraryItem` itself.
  void _toggleLibrary(MetaDetailsState state, MetaItem meta) {
    _client?.dispatch(
      state.isInLibrary
          ? CoreActions.removeFromLibrary(meta.id)
          : CoreActions.addToLibrary(meta.json),
    );
  }

  /// The happy or sad face: what the viewer thought of the title, for the
  /// For you row, kept on the device and synced to the account
  /// ([markFace]).
  void _setFace(String id, Face? face) {
    final prefs = _prefs;
    if (prefs == null) return;
    unawaited(markFace(context, prefs, id, face));
  }

  /// Whether a film is watched, for the check beside the bookmark; null for a
  /// series, which shows none. Watched is the library item's `timesWatched`
  /// (stremio-core's own `LibraryItem::watched`), which is what marking and
  /// unmarking move. A film the library has never seen is not watched.
  bool? _filmWatched(MetaDetailsState state, MetaItem meta) =>
      meta.type == 'movie' ? state.libraryItem?.isWatched ?? false : null;

  /// The check pressed: `MetaItemMarkAsWatched` with [watched], which for a
  /// film the library has never seen makes the temporary item a finished
  /// playback would.
  void _markFilmWatched(MetaItem meta, bool watched) {
    _client?.dispatch(
      CoreActions.metaItemMarkAsWatched(meta.json, watched: watched),
    );
  }

  void _toggleWatched(MetaDetailsState state, VideoInfo video) {
    _client?.dispatch(
      CoreActions.markVideoAsWatched(
        video.json,
        watched: !state.isWatched(video),
      ),
    );
  }

  /// Plays one row of the sources list, whichever kind of source it is and
  /// whichever of the two layouts drew it.
  ///
  /// One dispatcher and not a branch per sliver: the two layouts draw the
  /// same row from the same reading, and a press on it has to *do* the same
  /// thing in both as well. A row with no addon group behind it is a linked
  /// Drive file or a video on this device.
  Future<void> _playRow(MetaDetailsState state, SourceRow row) {
    final drive = row.drive;
    if (drive != null) return _playDrive(state, drive);
    final local = row.local;
    if (local != null) return _playLocal(state, local);
    return _play(state, row.group!, row.stream);
  }

  /// Pushes the player at a video on this device: its own address, which
  /// needs nothing opened first, recorded under [localStreamRequest] for
  /// the video on screen for the reason [_playDrive] records under
  /// [driveStreamRequest].
  Future<void> _playLocal(MetaDetailsState state, LocalMediaFile file) async {
    if (_playing) return;
    _playing = true;
    try {
      final videoId = state.streamPath?.id ?? state.meta?.id ?? widget.id;
      await _openPlayer(
        PlayerScreen(
          stream: localStreamJson(file),
          streamRequest: localStreamRequest(
            type: widget.type,
            videoId: videoId,
          ),
          metaRequest: state.metaRequest,
          subtitlesPath: ResourcePath(
            resource: 'subtitles',
            type: widget.type,
            id: videoId,
          ),
        ),
      );
    } finally {
      _playing = false;
    }
  }

  /// Opens a linked Drive file and pushes the player at it: the same route
  /// the library's Remote list takes, by the same two calls, with this
  /// title's meta and subtitles attached. That is the whole of what being on
  /// a details page adds.
  ///
  /// **With [driveStreamRequest] for the video on screen**, because the
  /// engine keeps a resume position, a watched mark and an up-next only for
  /// a play that has a stream request. It names this app's own service
  /// rather than any installed addon, so no addon is credited with a file
  /// it never offered; see [driveStreamRequest] for what that address
  /// answers.
  ///
  /// What this knows about the credential is that it does not have it.
  /// [openLinkedDriveFile] asks the account, which is the only thing that
  /// holds one, and writes a dead pairing down on the way past. So a refusal
  /// here is a line to read and never a state to manage.
  Future<void> _playDrive(MetaDetailsState state, LinkedDriveFile file) async {
    final account = _driveAccount;
    if (account == null || _playing) return;
    _playing = true;
    try {
      final opened = await openLinkedDriveFile(
        account: account,
        file: file,
        opener: widget.driveOpener,
      );
      if (!mounted) return;
      switch (opened) {
        case DriveFilePlayable():
          final videoId = state.streamPath?.id ?? state.meta?.id ?? widget.id;
          await _openPlayer(
            PlayerScreen(
              stream: driveStreamJson(file: file, playable: opened),
              streamRequest: driveStreamRequest(
                type: widget.type,
                videoId: videoId,
              ),
              metaRequest: state.metaRequest,
              driveOpener: widget.driveOpener,
              subtitlesPath: ResourcePath(
                resource: 'subtitles',
                type: widget.type,
                id: videoId,
              ),
            ),
          );
        case DriveFileRefused(:final reason):
          _tell(driveFailureMessage(reason));
      }
    } finally {
      _playing = false;
    }
  }

  /// Opens the player on [stream], or on the file this device already holds
  /// of it.
  ///
  /// A finished download of *this* release is played from the disk even with
  /// a connection: there is nothing the server can add to a whole file. Only
  /// that release, though. Picking another stream tile is a request for that
  /// source, not for the copy on disk. The addon requests are the ones the
  /// picker has either way, which is what keeps continue-watching moving
  /// offline.
  ///
  /// A download whose file went away since it finished (an unplugged
  /// volume, a deletion from outside the app) streams instead,
  /// rather than opening a player on a URL with no file behind it.
  ///
  /// Asking the registry is a round trip, so the tile stays tappable
  /// between the tap and the push: a second tap is dropped rather than
  /// pushing a second player, each of which would load the shared `player`
  /// field and start an engine of its own.
  ///
  /// A YouTube stream (a trailer, a channel's video) is not played here at
  /// all. It opens in the YouTube app, or a browser where there is none
  /// ([StreamInfo.youtubeUrl]).
  Future<void> _play(
    MetaDetailsState state,
    StreamGroup group,
    StreamInfo stream,
  ) async {
    final youtube = stream.youtubeUrl;
    if (youtube != null) {
      await openInBrowser(context, youtube.toString());
      return;
    }
    if (_playing) return;
    _playing = true;
    try {
      await _pushPlayer(state, group, stream);
    } finally {
      _playing = false;
    }
  }

  Future<void> _pushPlayer(
    MetaDetailsState state,
    StreamGroup group,
    StreamInfo stream,
  ) async {
    final videoId = state.streamPath?.id ?? state.meta?.id ?? widget.id;
    final client = _downloadsClient;
    final download = _videoDownload(videoId);
    Map<String, dynamic>? playback;
    if (client != null &&
        download != null &&
        download.isComplete &&
        download.stream.isSameSource(stream)) {
      playback = await offlinePlayback(client, download);
    }
    if (!mounted) return;
    final result = await _openPlayer(
      PlayerScreen(
        stream: playback ?? stream.json,
        streamRequest: group.request,
        metaRequest: state.metaRequest,
        driveOpener: widget.driveOpener,
        subtitlesPath: ResourcePath(
          resource: 'subtitles',
          type: widget.type,
          id: videoId,
        ),
      ),
    );
    // The player wanted the next episode but had no stream for it: show
    // that episode's streams.
    if (result != null && mounted) _selectVideoId(result.selectVideoId);
  }

  /// Pushes [player] over the screen, every source's one way there.
  ///
  /// The player going over the screen is leaving it as far as the visit
  /// is concerned ([_leaveVisit]): an app killed from the player never
  /// comes back here to write it.
  Future<PlayerScreenResult?> _openPlayer(PlayerScreen player) {
    _leaveVisit();
    return Navigator.of(context).push<PlayerScreenResult>(
      MaterialPageRoute<PlayerScreenResult>(
        settings: const RouteSettings(name: PlayerScreen.routeName),
        builder: (_) => player,
      ),
    );
  }

  void _tell(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  void _selectVideoId(String videoId) {
    final video = ownState?.meta?.videoById(videoId);
    if (video != null) {
      _selectVideo(video, reveal: true);
    } else {
      _load(videoId);
    }
  }

  /// Everything kept on this device. Reached from here as well as from the
  /// Library and the Settings, because what is downloaded is most worth
  /// looking at from the title the downloads were taken from: the tile that
  /// keeps an episode is two taps from the list that holds the rest.
  void _openDownloads() {
    Navigator.of(context).push(DownloadsScreen.route());
  }

  /// The Addons screen, where a stream addon is installed by manifest URL.
  void _openAddons() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'addons'),
        builder: (_) => const AddonsScreen(),
      ),
    );
  }

  void _openGenre(ResourceRequest request) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'discover'),
        builder: (_) => DiscoverScreen(request: request),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = _state;
    final meta = state?.meta;
    if (state == null || meta == null) {
      final error = state?.metaError;
      return TvSafeArea(
        child: Scaffold(
          appBar: AppBar(),
          body: Center(
            child: error == null
                ? const CircularProgressIndicator()
                : Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(
                      'Could not load this title: ${error.message}',
                      textAlign: TextAlign.center,
                    ),
                  ),
          ),
        ),
      );
    }
    final isTv = DeviceScope.isTv(context);
    _isTv = isTv;
    if (isTv) _startAtTheTop();
    // Built here rather than inside the [LayoutBuilder] below because the
    // sources are the same list at every width, and because building them is
    // what answers [_openSourceRowDrawn], which the `PopScope` a few lines
    // down reads. A `LayoutBuilder` runs at layout, after the widget above it
    // was built, so the answer would be a frame old there.
    final streams = _streamSlivers(state, meta);
    final body = LayoutBuilder(
      builder: (context, constraints) {
        final isWide =
            !isTv && constraints.maxWidth >= MetaDetailsScreen.wideBreakpoint;
        // A turn moves the page without scrolling it, so nothing else tells
        // the visit which layout its offset now belongs to. Read it again
        // once the turned page is laid out, as it may be shorter.
        if (isWide != _isWide) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _followTheScroll();
          });
        }
        _isWide = isWide;
        final info = _infoSlivers(state, meta, isWide: isWide, isTv: isTv);
        // An offset is put back only into the layout it was taken in: the
        // upright page is the whole title and its streams, the wide pane
        // the title alone. One turn keeps its place without this, since
        // the view is moved whole.
        if (_offsetToRestore != null && _restoreWide != isWide) _dropRestore();
        if (!isTv && _offsetToRestore != null) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _restoreOffset();
          });
        }
        // The title's own column is one scroll view at every width. Turning
        // a phone moves it from the whole page to the left pane, and the
        // key carries it there whole: where it was scrolled to, and what
        // was open in it.
        final page = Listener(
          onPointerDown: _onPagePointer,
          onPointerSignal: _onPagePointer,
          onPointerPanZoomStart: _onPagePointer,
          child: NotificationListener<ScrollNotification>(
            onNotification: _onPageScroll,
            child: CustomScrollView(
              key: _pageKey,
              controller: _narrowScroll,
              slivers: isWide ? info : [...info, ...streams],
            ),
          ),
        );
        if (!isWide) return TvLadder(controller: _ladder, child: page);
        final paneWidth = (constraints.maxWidth * 0.38).clamp(320.0, 480.0);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: page),
            const VerticalDivider(width: 1),
            SizedBox(
              width: paneWidth,
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.only(
                      top: MediaQuery.paddingOf(context).top + 8,
                    ),
                  ),
                  ...streams,
                ],
              ),
            ),
          ],
        );
      },
    );
    if (!isTv) return TvSafeArea(child: Scaffold(body: body));
    // On a television the artwork fills the panel and the content keeps
    // clear of the overscan band inside it, which is why this is a plain
    // `SafeArea` rather than [TvSafeArea]: that one paints the band with
    // the scaffold's own colour, which would cover the backdrop with a
    // strip of ground at every edge.
    //
    // Back comes down a ladder here the way it does in the player: with
    // the remote on the stream groups or in the open row under them, the
    // row is put away first, and only a press with nothing left to put
    // away leaves the screen. From anywhere else on the screen the press
    // leaves it ([_remoteInTheStreams]).
    return PopScope(
      canPop: !(_openSourceRowDrawn && _remoteInTheStreams),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          setState(() {
            _reopenSuppressed = _openSourceGroup;
            _openSourceGroup = null;
          });
        }
      },
      child: Scaffold(
        body: TvBackdrop(
          background: meta.background,
          poster: meta.poster,
          child: SafeArea(child: body),
        ),
      ),
    );
  }
}

/// An app bar control on a television, handing a press down to the ladder
/// drawn below the bar.
///
/// The bar is not on the ladder and cannot easily be put on it: Back and the
/// actions are separate slots of the bar, and one [TvLadderRow] wraps one
/// subtree. So a press down out of one of them falls to Flutter's directional
/// traversal, which takes the nearest node in the pressed direction. That
/// geometry is wrong here. The downloads button sits far right of the bar,
/// while the description block and the row of buttons under it stop well
/// short of it. Without this, down from downloads lands on whatever is
/// nearest, and reading the plot from the downloads button means going left
/// to Back first.
///
/// Distance is the wrong question here for the same reason it is wrong
/// between the rows ([TvLadder]): what is under the bar is the header,
/// whatever each control happens to line up with. So the press enters the
/// ladder at [_ladderAppBar], and lands on the first row that takes it: the
/// plot when it is a stop, else the row of buttons, on the button the remote
/// was last on there.
///
/// A press the ladder cannot answer is **left alone** rather than
/// swallowed, so directional focus still gets its go: the bar of a screen
/// whose ladder has not been built yet still walks.
///
/// Off a television this is its child and nothing else: a phone's app bar
/// is reached by touch and a desktop's by Tab, and neither asks this
/// question.
class _AboveTheLadder extends StatelessWidget {
  const _AboveTheLadder({required this.isTv, required this.child});

  final bool isTv;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!isTv) return child;
    final ladder = TvLadder.maybeOf(context);
    return Focus(
      // Not a stop of its own: it watches the key on its way up from the
      // button below it, the way [TvLadderRow] watches its own row's.
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onKeyEvent: (node, event) {
        if (event is KeyUpEvent ||
            event.logicalKey != LogicalKeyboardKey.arrowDown) {
          return KeyEventResult.ignored;
        }
        final moved = ladder?.move(_ladderAppBar, up: false) ?? false;
        return moved ? KeyEventResult.handled : KeyEventResult.ignored;
      },
      child: child,
    );
  }
}
