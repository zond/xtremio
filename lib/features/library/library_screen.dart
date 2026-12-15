import 'dart:async';

import 'package:flutter/foundation.dart' show setEquals;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/core.dart';
import '../../shell/device_profile.dart';
import '../../shell/tv_density.dart';
import '../../widgets/content_type_label.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/filter_controls.dart';
import '../../widgets/focusable_tile.dart';
import '../../widgets/library_item_actions_sheet.dart';
import '../../widgets/library_item_tile.dart';
import '../../widgets/poster_tile.dart';
import '../../widgets/tv_ladder.dart';
import '../../widgets/tv_row_ends.dart';
import '../details/meta_details_screen.dart';
import '../downloads/download_labels.dart';
import '../downloads/downloads_controller.dart';
import '../downloads/downloads_screen.dart';
import '../downloads/remove_download_dialog.dart';
import '../drive/drive_match.dart';
import '../drive/remote_files.dart';
import '../local/local_media.dart';
import '../local/local_thumbnail.dart';
import '../local/local_playback.dart';
import '../player/player_screen.dart';
import '../similar/similar_resolver.dart';

/// The library (`library`, a `LibraryWithFilters<NotRemovedFilter>`): every
/// title added or followed, filtered by type and sorted.
///
/// On mount it dispatches `Load LibraryWithFilters` for every type sorted by
/// last watched. The engine answers with `selectable` (the types present, the
/// six sorts, the next page), where every entry carries the request that
/// selects it, and the filter row dispatches those verbatim. `catalog` is
/// cumulative: `LoadNextPage` makes the engine publish a longer list, so the
/// grid replaces its items rather than appending. Item actions (remove, mark
/// watched, rewind, notifications) are `Ctx` actions, and the engine refreshes
/// this field on its own after each. The field is unloaded on dispose. The
/// anonymous library is shown with a hint to sign in, and a signed-in profile
/// gets a "Sync now" button.
///
/// The app bar also carries the way to the [DownloadsScreen] ("Manage
/// downloads", while anything is downloaded): what is kept on the device is
/// a view of the library rather than a place of its own, so the Library is
/// where one would look for it. The Downloaded pill beside the types says
/// what to look at; this button is where downloads are removed.
///
/// It carries **Remote** for a related but not identical reason, and the
/// difference is the whole of why that option is built the way it is: see
/// [_FilterRow] and [_remote].
///
/// A matched linked Drive file appears under the ordinary options too, and
/// that is a merge of *the list* and of nothing else: the cards the engine
/// sent are checked for the one a matched file belongs to, and only the
/// missing ones are drawn after them. No pill is invented, nothing is
/// dispatched and nothing is written to the engine's library. See
/// [_appended].
///
/// The app bar carries the [RemoteFilesButton]. A file on the viewer's own
/// Drive is theirs; Discover is what an addon catalogue offers, which is
/// why the button moved here.
///
/// A television has no app bar here (the rail says which tab this is): the
/// bar's buttons sit at the right end of the band across the top, beside
/// the types and the sort, clear of the status light.
///
/// On a TV the filter row and the grid are separate [FocusTraversalGroup]s,
/// the tiles remember which one had focus for the shell's per-tab memory,
/// the remote's menu key or a held select opens an item's actions (what a
/// long press does on a phone), and the sheet puts focus on its first
/// action so the D-pad can walk it.
///
/// **A [TvLadder] over the bar and the filter rows.** The screen went without
/// one while its controls were a single row spanning the width under the bar.
/// "The nearest node in that direction" and "the next region down" were then
/// the same answer, and geometry got it right on its own. They are two rows now
/// (the types with the sort, and the app's own filters), each left-aligned and
/// shorter than the width. Nothing under the bar's right-hand buttons is in
/// their vertical band, so a press down out of the bar re-sorted every node on
/// the page by distance and landed on the filters row (measured: `Downloaded`,
/// past the types and the sort). So the bar's actions are rung 0 and the rows
/// rungs 1 and 2, and up and down walk them in order. The grid below is not a
/// rung, since it spans the width: geometry reaches it from the last row and
/// comes back to it from the grid. The stop index a rung remembers can name at
/// worst the control beside the one the remote left. `library_focus_test.dart`
/// walks every step of it.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    this.driveOpener = const ServerDriveFileOpener(),
    this.driveSearch = cinemetaSearch,
    this.driveLister = const XtremioDriveFileLister(),
  });

  /// How a linked Drive file nothing matched is turned into something
  /// playable when its card is pressed. A parameter for the reason
  /// `DrivePairingScreen.opener` is one: a widget test must not be pointed
  /// at the deployed server.
  final DriveFileOpener driveOpener;

  /// How the catalogue is asked when a linked Drive file is matched to a title,
  /// for the same reason: a widget test answers it with a list rather than
  /// reaching Cinemeta. This screen owns that pass
  /// ([_LibraryScreenState._matching]), so the seam is here.
  final CatalogueSearch driveSearch;

  /// How Drive is asked what the linked files are called now, for **Reload**.
  /// It is a parameter for the same reason again: the real one goes to the
  /// pairing service and to Google, and a widget test goes to neither.
  final DriveFileLister driveLister;

  /// The initial request: every type, last watched first, page 1.
  static const LibraryRequest initialRequest = LibraryRequest();

  /// Display names of `library_with_filters::Sort`, in the engine's order.
  static String sortLabel(String sort) => switch (sort) {
    LibrarySort.lastWatched => 'Last watched',
    LibrarySort.name => 'Name (A–Z)',
    LibrarySort.nameReverse => 'Name (Z–A)',
    LibrarySort.timesWatched => 'Times watched',
    LibrarySort.watched => 'Watched',
    LibrarySort.notWatched => 'Not watched',
    _ => capitalise(sort),
  };

  /// Label of the `type: null` entry.
  static const String allTypesLabel = 'All';

  /// Label of the app's own option, which is not one of the engine's types.
  ///
  /// Not "Google Drive", and not "Linked": the same word as the button that
  /// links them, because a share on a NAS arrives under it too.
  static const String remoteLabel = 'Remote';

  /// The pill that narrows the grid to the videos on this device
  /// ([LocalMedia]): the matched ones under their titles, and the rest as
  /// files.
  static const String localLabel = 'Local';

  /// Tooltip of the reload button drawn just before the Remote pill while it is
  /// on: fetch the linked files again. An icon and not a chip, so the pill
  /// beside it keeps its one job (on and off, the way Downloaded works), and
  /// the button costs no row of its own. A chip on a row under the filters
  /// would move the grid every time Remote is toggled, and making the pill's
  /// second press the reload would take away the only way to turn it off.
  /// "Reload", not refresh: what it does is fetch the list again, and refresh
  /// is what a television does sixty times a second.
  static const String reloadLabel = 'Reload';

  /// The button beside Local while Android lets the app see only the videos
  /// the viewer picked: the system's picker, to choose more.
  static const String chooseVideosLabel = 'Choose videos';

  /// The one action a long press offers on a card nothing matched: off the
  /// list, the file itself untouched.
  static const String removeFromLocalLabel = 'Remove from Local';
  static const String removeFromRemoteLabel = 'Remove from Remote';
  static const String undoLabel = 'Undo';

  /// The line [_NamingNote] draws above the linked files.
  ///
  /// **It earns its place because the failure is invisible otherwise.** The
  /// name is the whole of the evidence, and a file in somebody's own Drive
  /// is named however they named it. A viewer looking at a raw
  /// `holiday video 2.avi` has no way to know that the file's *name* is
  /// what was searched for, and so no way to know that renaming it would
  /// fix it.
  ///
  /// **It names the button, and the button is what makes it true.**
  /// `files.list` answers with each file's *current* name, so a rename
  /// reaches this device when [reloadLabel] asks (`reloadLinkedDriveFiles`),
  /// a new name drops the match the old one earned
  /// ([LinkedDriveFile.renamed]), and the search runs again against it.
  /// The button is an icon with no word on it, so the sentence places it:
  /// just before the [remoteLabel] pill. A test holds the two together, so
  /// this cannot start naming a control that is not there.
  static const String matchedByNameNote =
      'Titles are matched from the file name. Rename a file in Drive, then '
      'press the reload button beside Remote to try once more:';

  /// Shown under [matchedByNameNote] rather than described: somebody
  /// skimming copies the example and does not read the sentence. Both are
  /// walked by `drive_match_test.dart`, so a change to the parser that
  /// stopped either one parsing fails there rather than leaving the note
  /// telling a lie.
  static const List<String> nameExamples = [
    'The Matrix 1999.mkv',
    'Breaking Bad S02E11.mkv',
  ];

  /// What the app bar's way to the downloads screen is called. Not
  /// "Downloaded": that is the pill beside the types, and it says what to
  /// *look at*. This one is where downloads are removed and disk is got
  /// back, which is a different thing to go and do.
  static const String downloadsLabel = 'Manage downloads';

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  CoreClient? _client;
  CoreFieldNotifier? _library;
  CoreFieldNotifier? _ctx;
  StreamSubscription<CoreEvent>? _events;
  int _nextPageRequestedAt = -1;

  /// A `SyncLibraryWithAPI` is in flight. The engine has no state for it,
  /// so this is cleared by the `LibrarySyncWithAPIPlanned` event (or the
  /// `Error` whose source is that event).
  bool _syncing = false;

  /// The **Remote** filter is on: the body is narrowed to what has a linked
  /// Drive file, under whatever type and sort the engine has selected.
  ///
  /// **A filter over the engine's list, the way Downloaded is one.** The type
  /// pills are not the app's: they come from `selectable.types`, each one
  /// carries the request that selects it, and pressing one dispatches that
  /// request verbatim and then re-renders from the `selected` flags the engine
  /// sends back. The engine has never heard of Google Drive and is never going
  /// to, so Remote cannot be one of them. A synthetic entry with a sentinel
  /// request would need a branch at the dispatch and a second, local notion of
  /// which entry is current. So it is a [FilterChip] on the row under the
  /// types, and it narrows what the engine answered:
  ///
  ///  * the engine's cards that have a linked file ([_shown]);
  ///  * the matched titles the engine has no card for, of the selected
  ///    type ([_appended]);
  ///  * the files nothing matched, under "All" and under "Other" only,
  ///    since a file with no title has no type to be a movie or a series
  ///    by ([_unmatched]) -- the same as without the filter.
  ///
  /// It dispatches nothing, and the engine's controls never turn it off: a type
  /// or a sort pressed under Remote is the same filter over a different list.
  /// Swapping the whole body for Remote instead of filtering it would make
  /// this, the one local filter that cannot combine with a type, look as if it
  /// could.
  ///
  /// A core reload cannot take it away, because it is not in the field:
  /// `selectable` arriving again republishes the engine's pills, and this
  /// flag is the screen's. The row that holds it is drawn whether or not
  /// the engine has anything to say: see [_FilterRow].
  bool _remote = false;

  /// Whether the body is filtered down to what is on this device's disk.
  ///
  /// A filter over the engine's own items and not a body of its own, which is
  /// what tells it from [_remote]: a downloaded title *is* a library title, so
  /// it belongs in the engine's list with the rest, while a linked Drive file
  /// is not one and is merged in beside it. Nothing is dispatched for either,
  /// since the engine knows nothing about downloads or Drive.
  bool _downloadedOnly = false;

  /// Whether the body is the videos on this device ([LocalMedia]): the
  /// library's cards that have a local file, the matched titles it has no
  /// card for, and the files nothing matched. The third local filter, and
  /// an alternative to the other two like they are to each other.
  ///
  /// **The unmatched files are drawn only here**, while the unmatched Drive
  /// files are drawn in "All" too. A Drive file was linked by hand, and a video
  /// on this device was not chosen by anybody: a phone's Download folder is not
  /// a list of films.
  bool _local = false;

  /// This device's videos, as the scope last gave them.
  LocalMedia? _localMedia;

  /// A reload is in flight, so a second press is dropped. Nothing is drawn
  /// from it: a chip that turned into a spinner under a viewer's thumb is a
  /// chip a remote loses its focus on, and the answer to "did that do
  /// anything" is the sentence the reload finishes with.
  bool _reloading = false;

  /// A play is between its press and its player. Asking the server for the
  /// file is a round trip and the card stays hit-testable across it, so a
  /// second press would push a second player over the first, each with an
  /// engine of its own.
  bool _playing = false;

  /// This device's Drive pairing, as it was last read off the scope.
  DriveAccount? _drive;

  /// **The one matching pass over the linked files, and the only one.**
  ///
  /// It lives here because matching is what decides whether a linked file
  /// has a card under **Movies**, **Series** and **All** at all
  /// ([_appended]), and those are this screen's: it runs whether or not
  /// anybody presses Remote, so a film linked and never looked at under
  /// Remote still has its card.
  ///
  /// **One run, so one notion of "already asked".** [DriveMatchRun] claims each
  /// file in its own `_asked` set before it awaits, and that is the whole of
  /// what stops a file being searched for twice. A second run beside it would
  /// be a second set that knew nothing of the first, and two passes walking the
  /// same files. So this is the only [DriveMatchRun] the app builds, and
  /// **Reload** clears this one ([DriveMatchRun.askAgain]).
  DriveMatchRun? _matching;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = CoreScope.of(context);
    if (_client != client) {
      _library?.dispose();
      _ctx?.dispose();
      _events?.cancel();
      _client = client;
      _library = CoreFieldNotifier(client, CoreField.library);
      _ctx = CoreFieldNotifier(client, CoreField.ctx);
      _events = client.events.listen(_onEvent);
      _nextPageRequestedAt = -1;
      client.dispatch(CoreActions.loadLibrary(LibraryScreen.initialRequest));
    }
    // What is on disk, for the Downloaded pill and the button that cleans it
    // up. `maybeOf`, not `of`: a screen that can be drawn without a downloads
    // client (a widget test, a build with the service off) answers "nothing is
    // downloaded", which is true and draws neither control, rather than
    // throwing on the way to a library.
    final downloadsClient = DownloadsScope.maybeOf(context);
    if (_downloadsClient != downloadsClient) {
      _downloads
        ?..removeListener(_onDownloadsChanged)
        ..dispose();
      _downloadsClient = downloadsClient;
      _downloadKeys = const {};
      _downloadedMeta = const {};
      _downloads = downloadsClient == null
          ? null
          : (DownloadsController(downloadsClient)
              ..addListener(_onDownloadsChanged));
    }
    // The Drive account is depended on *here* and not only inside the build
    // that merges its matches, and that is what makes this method the driver.
    // [DriveAccountScope] is an [InheritedNotifier], so the dependency
    // registered here outlives every rebuild. The account notifying brings this
    // method round again: a pairing screen linking a file, a Reload renaming
    // one, a match being written down. That is exactly the list of occasions on
    // which there might be something new to ask Cinemeta about. Nothing waits
    // for a build to be the trigger and nothing runs per frame.
    final drive = DriveAccountScope.maybeOf(context);
    if (_drive != drive) {
      _drive = drive;
      _matching = drive == null
          ? null
          : DriveMatchRun(account: drive, search: widget.driveSearch);
    }
    // The filter cannot outlive the pill that works it. A reload that finds
    // every file gone (the grant revoked, the files deleted) takes the Remote
    // pill with it. A grid still narrowed to linked files with no control on
    // screen to widen it again is a page a viewer cannot leave. The same rule
    // [_onDownloadsChanged] keeps for the other local filter.
    if (_remote && (drive?.files.entries.isEmpty ?? true)) {
      _remote = false;
    }
    // Depended on here for the same reason the Drive account is: a scan or
    // a match landing rebuilds the grid.
    _localMedia = LocalMediaScope.maybeOf(context);
    if (_local && _localMedia == null) _local = false;
    _resumePairing();
    _matchLinkedFiles();
  }

  /// Collects a pairing the service is still holding.
  ///
  /// **This is where a lost pairing gets found.** A finished pairing sits on
  /// the service for about ten minutes and is handed over exactly once, to
  /// whoever asks. The id of one that has not been collected is written down
  /// (`PrefsClient.drivePendingSessionKey`). So if the app is killed, or the
  /// network drops at the wrong second, the next library asks for it. Without
  /// this, a Google sign-in and consent that already produced a list of files
  /// is lost with no error anywhere, because nothing failed.
  ///
  /// Nothing waits for it and nothing is drawn from it: the files simply
  /// appear, which is what the viewer expected when they picked them.
  void _resumePairing() {
    final account = _drive;
    if (account == null) return;
    final pending = account.prefs.drivePendingSession;
    if (pending == null || account.pairing.running) return;
    unawaited(account.pairing.resume(pending));
  }

  /// Asks about every linked file that has no match yet, without being
  /// waited for.
  ///
  /// `unawaited` and sequential, because the grid is not allowed to wait on a
  /// catalogue: it draws the engine's own cards, and a linked file as its raw
  /// name, long before Cinemeta has answered about anybody's Drive. Each answer
  /// is written to the account. Its notification redraws the one card it was
  /// about, and brings [didChangeDependencies] round again. There a pass with
  /// nothing left to ask about is a walk over the files and no request at all.
  void _matchLinkedFiles() {
    final matching = _matching;
    if (matching != null) unawaited(matching.run());
  }

  @override
  void dispose() {
    _downloads
      ?..removeListener(_onDownloadsChanged)
      ..dispose();
    _client?.dispatch(CoreActions.unload(CoreField.library));
    _events?.cancel();
    _library?.dispose();
    _ctx?.dispose();
    super.dispose();
  }

  /// A download finished, started or was removed. Both controls this
  /// screen draws about downloads are derived from that list, and one of
  /// them can appear or vanish on it, so the row is rebuilt.
  ///
  /// Only when an entry came or went. The feed ticks about once a second while
  /// anything is arriving, and a tick moves bytes, which this screen does not
  /// draw, so it rebuilds nothing.
  void _onDownloadsChanged() {
    if (!mounted) return;
    final items = _downloads?.registry.items ?? const {};
    if (setEquals(items.keys.toSet(), _downloadKeys)) return;
    // The filter cannot outlive the thing it filters: with the last
    // download gone the pill goes with it, and a body still filtered by it
    // would be empty with no control on screen to explain why.
    setState(() {
      _downloadKeys = items.keys.toSet();
      _downloadedMeta = {for (final view in items.values) view.metaId};
      if (!_hasDownloads) _downloadedOnly = false;
    });
  }

  void _onEvent(CoreEvent event) {
    if (!_syncing || event is! RuntimeCoreEvent) return;
    if (event.settlesLibrarySync && mounted) setState(() => _syncing = false);
  }

  /// Selects one of the engine's own options: its request, verbatim. The
  /// local filters stay as they are, since each one narrows whatever list
  /// the engine answers with.
  void _select(LibraryRequest request) {
    _nextPageRequestedAt = -1;
    _client?.dispatch(CoreActions.loadLibrary(request));
  }

  void _showRemote({required bool remote}) {
    if (_remote == remote) return;
    // The two local filters are alternatives, not layers: one says the
    // files are on this device and the other that they are in Drive, and a
    // title narrowed by both would be a third thing neither pill names.
    setState(() {
      _remote = remote;
      if (remote) {
        _downloadedOnly = false;
        _local = false;
      }
    });
  }

  void _showDownloaded({required bool downloaded}) {
    if (_downloadedOnly == downloaded) return;
    setState(() {
      _downloadedOnly = downloaded;
      if (downloaded) {
        _remote = false;
        _local = false;
      }
    });
  }

  /// Turning Local on is also when the device is asked: a scan, and on Android
  /// the permission the first time. That happens here, where the viewer asked
  /// to see their videos, and not at start-up.
  void _showLocal({required bool local}) {
    if (_local == local) return;
    setState(() {
      _local = local;
      if (local) {
        _remote = false;
        _downloadedOnly = false;
      }
    });
    if (local) unawaited(_localMedia?.refresh(ask: true));
  }

  /// Plays a local video nothing matched: straight into the player, with
  /// no title to keep progress on.
  Future<void> _playLocal(LocalMediaFile file) async {
    if (_playing) return;
    _playing = true;
    try {
      final requests = localMatchRequests(file);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: const RouteSettings(name: PlayerScreen.routeName),
          builder: (_) => PlayerScreen(
            stream: localStreamJson(file),
            streamRequest: requests?.stream,
            metaRequest: requests?.meta,
          ),
        ),
      );
    } finally {
      _playing = false;
    }
  }

  /// Asks Drive what the linked files are called now, and says what came of
  /// it in one line.
  ///
  /// **Every outcome is a sentence and none of them is a state.** A reload that
  /// reconciled nothing, one that could not reach Google, and one that found
  /// the grant revoked are all a snack bar, the same register as a file that
  /// would not play ([driveFailureMessage]). There is nothing on this screen
  /// for a viewer to clear, retry or dismiss. The one that says "nothing has
  /// changed" is not padding: a button that answers with silence is a button
  /// pressed again.
  ///
  /// No scope above this is the same picture as a device nobody has paired.
  /// It is a build of the app that cannot link anything, so the line it
  /// gets is the one for no account.
  Future<void> _reloadRemote() async {
    if (_reloading) return;
    final account = DriveAccountScope.maybeOf(context);
    if (account == null) {
      _sayReload(const DriveReloadRefused(DriveListingFailure.notLinked));
      return;
    }
    _reloading = true;
    final DriveReloaded outcome;
    try {
      outcome = await reloadLinkedDriveFiles(
        account: account,
        lister: widget.driveLister,
      );
    } finally {
      _reloading = false;
    }
    if (!mounted) return;
    // Only a whole listing counts: a refusal changed nothing, so there is
    // nothing new for the matching pass to be told about either.
    //
    // Whatever the reload renamed has already lost its match and will be asked
    // about on its own. [DriveMatchRun.askAgain] is the other half: the files
    // that matched nothing and kept their names, which the run would otherwise
    // remember as hopeless for the rest of the session. It is said straight to
    // the run, because the run is this screen's. There is no count handed down
    // to a view to mean this.
    if (outcome is DriveReloadDone) {
      _matching?.askAgain();
      _matchLinkedFiles();
    }
    _sayReload(outcome);
  }

  void _sayReload(DriveReloaded outcome) =>
      ScaffoldMessenger.maybeOf(context)
          ?.showSnackBar(SnackBar(content: Text(driveReloadMessage(outcome))));

  /// Asks for the engine's next page while a pill narrows the grid.
  ///
  /// **A narrowed grid cannot page by scrolling.** Remote, Local and Downloaded
  /// keep a few of the engine's cards, which fit on one screen, so [_onScroll]
  /// never fires. The merged cards ([_appended], [_kept]) wait for the last
  /// page, so a matched title the library does not hold never appeared under
  /// its own pill until something else had paged the library through. The pages
  /// are the engine's own, cumulative and cheap. One is asked for per length,
  /// as [_onScroll] asks.
  void _pageThroughUnderAPill(LibraryState? state) {
    if (state == null || !state.isLoaded || !state.hasNextPage) return;
    if (!_remote && !_local && !_downloadedOnly) return;
    if (_nextPageRequestedAt == state.items.length) return;
    _nextPageRequestedAt = state.items.length;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _client?.dispatch(CoreActions.loadLibraryNextPage());
    });
  }

  bool _onScroll(ScrollNotification notification, LibraryState state) {
    if (notification.metrics.extentAfter < 600 &&
        state.hasNextPage &&
        _nextPageRequestedAt != state.items.length) {
      _nextPageRequestedAt = state.items.length;
      _client?.dispatch(CoreActions.loadLibraryNextPage());
    }
    return false;
  }

  void _sync() {
    if (_syncing) return;
    setState(() => _syncing = true);
    _client?.dispatch(CoreActions.syncLibraryWithAPI());
  }

  void _openDownloads() {
    Navigator.of(context).push(DownloadsScreen.route());
  }

  /// What is on this device's disk, for the two controls that are about it.
  ///
  /// One per screen, from the shared client, which is what the details screen
  /// and the downloads screen already do. The engine knows nothing about
  /// downloads, which are this device's and not the account's, so there is
  /// nowhere else this could come from.
  DownloadsController? _downloads;
  DownloadsClient? _downloadsClient;

  /// The registry's entries as this screen last drew them, and the titles
  /// they are of; see [_onDownloadsChanged].
  Set<String> _downloadKeys = const {};
  Set<String> _downloadedMeta = const {};

  /// Whether anything is on disk at all, finished or still arriving.
  ///
  /// **In progress counts.** A download that is still running is the one a
  /// viewer most needs to reach (to watch it land, or to stop it), and a
  /// control that appeared only once it finished would hide the running one
  /// behind a screen with no way to it.
  bool get _hasDownloads => _downloads?.registry.items.isNotEmpty ?? false;

  /// Whether [metaId] is one of them.
  bool _isDownloaded(String metaId) => _downloadedMeta.contains(metaId);

  /// The details screen for a linked file's [match], reached the way a search
  /// result reaches it: the type, the meta id, the video id for an episode, and
  /// no flag for the details screen to read.
  void _openDriveMatch(LinkedDriveMatch match) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MetaDetailsScreen(
          type: match.type,
          id: match.cinemetaId,
          videoId: match.videoId,
        ),
      ),
    );
  }

  void _open(LibraryItemView item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MetaDetailsScreen(
          type: item.type,
          id: item.id,
          videoId: item.videoId,
        ),
      ),
    );
  }

  /// Takes a local video nothing matched off the Local list, after asking,
  /// with an undo. The file stays where it is.
  Future<void> _removeLocal(LocalMediaFile file) async {
    final media = _localMedia;
    if (media == null) return;
    final remove = await _askFileAction(
      name: file.name,
      icon: Icons.visibility_off_outlined,
      label: LibraryScreen.removeFromLocalLabel,
      detail: 'The file stays on this device.',
    );
    if (!remove || !mounted) return;
    await media.hide(file.uri);
    _sayRemoved(
      'Removed from Local',
      undo: () => unawaited(media.hide(file.uri, hidden: false)),
    );
  }

  /// Takes a linked Drive file nothing matched off the Remote list, after
  /// asking, with an undo. The file stays in Drive, and picking it again
  /// links it again.
  Future<void> _removeRemote(LinkedDriveFile file) async {
    final account = _drive;
    if (account == null) return;
    final remove = await _askFileAction(
      name: file.name,
      icon: Icons.link_off_outlined,
      label: LibraryScreen.removeFromRemoteLabel,
      detail: 'The file stays in your Google Drive.',
    );
    if (!remove || !mounted) return;
    await account.forgetFile(file.fileId);
    _sayRemoved(
      'Removed from Remote',
      undo: () => unawaited(account.rememberFile(file)),
    );
  }

  /// Takes every linked Drive file matched to [match]'s title off Remote, after
  /// asking, with an undo. This is the long press of a merged card, the only
  /// way off the list for a file that matched. The files stay in Drive, and
  /// picking them again links them again.
  Future<void> _removeRemoteTitle(LinkedDriveMatch match) async {
    final account = _drive;
    if (account == null) return;
    final count = account.files.matching(match.cinemetaId).length;
    final remove = await _askFileAction(
      name: match.name,
      icon: Icons.link_off_outlined,
      label: LibraryScreen.removeFromRemoteLabel,
      detail: count == 1
          ? 'The file stays in your Google Drive.'
          : 'The $count files stay in your Google Drive.',
    );
    if (!remove || !mounted) return;
    final gone = await account.forgetTitle(match.cinemetaId);
    _sayRemoved(
      'Removed from Remote',
      undo: () => unawaited(account.rememberFiles(gone)),
    );
  }

  /// Deletes a download whose card is the Library's own, after the same
  /// question the Downloads screen asks.
  Future<void> _deleteKept(DownloadView view) async {
    final client = _downloadsClient;
    final downloads = _downloads;
    if (client == null || downloads == null) return;
    if (!await askToRemoveDownload(context, view) || !mounted) return;
    DownloadRemoveResult? result;
    try {
      result = await client.remove(view.key, deleteFiles: true);
    } on Object {
      result = null;
    }
    await downloads.refresh();
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(
        content: Text(
          result == null
              ? 'This download could not be removed.'
              : downloadRemovedMessage(result, view),
        ),
      ),
    );
  }

  /// A sheet naming [name] with one action on it: true when it was picked.
  Future<bool> _askFileAction({
    required String name,
    required IconData icon,
    required String label,
    required String detail,
  }) async =>
      await showModalBottomSheet<bool>(
        context: context,
        builder: (_) => _FileActionSheet(
          name: name,
          icon: icon,
          label: label,
          detail: detail,
        ),
      ) ??
      false;

  void _sayRemoved(String message, {required VoidCallback undo}) =>
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(
          content: Text(message),
          action: SnackBarAction(
            label: LibraryScreen.undoLabel,
            onPressed: undo,
          ),
        ),
      );

  Future<void> _showActions(LibraryItemView item) async {
    final action = await showModalBottomSheet<LibraryItemAction>(
      context: context,
      builder: (_) => LibraryItemActionsSheet(item: item),
    );
    if (action == null) return;
    for (final each in libraryItemActionsFor(action, item)) {
      _client?.dispatch(each);
    }
  }

  /// The matched linked files that belong in the body being drawn, after the
  /// engine's own items.
  ///
  /// **A merge of the list, and nothing else.** The engine answers with a page
  /// of cards. Each matched linked file asks whether the card it belongs to is
  /// among them, and only the ones with no card there are drawn. Nothing is
  /// dispatched, nothing is written to the engine's library, and
  /// [LibrarySelectable.types] is untouched. So there is no second opinion
  /// anywhere about which option is current, which is the one thing an
  /// arrangement like this has to avoid.
  ///
  /// [LinkedDriveFiles.unlistedMatches] holds the rule: the card and not the
  /// file, one card per title, and the engine's own `selected.request.type`
  /// compared against the match's own type word. Read from the engine and
  /// never re-derived.
  ///
  /// The order is link order, newest first, after everything the engine
  /// sent. A linked file has never been watched, so interleaving it into a
  /// `lastwatched` sort would be inventing the one thing it does not have.
  ///
  /// Under **Remote** the rule is the same, over the narrowed grid: a
  /// matched title whose card [_shown] kept is not added twice, and one the
  /// engine has no card for is added under its own type.
  ///
  /// **What a merged card does not get** is everything the engine derives from
  /// its own library: no continue-watching row, no notifications, no place in a
  /// sync, and none of the library item's long-press actions, since "remove
  /// from library" on a title the library does not hold is an offer that cannot
  /// be kept. A Drive match's long press is "Remove from Remote" instead
  /// ([_removeRemoteTitle]), which forgets the linked files. That is the
  /// accepted price of not writing, and the alternative was worse: a write
  /// syncs to a Stremio account and puts a title on a phone that cannot play
  /// it, and makes "remove from library" and "unlink" two acts a viewer expects
  /// to be one.
  ///
  /// [context] is the one being built rather than the screen's own, so that
  /// the [DriveAccountScope] dependency is registered where it is read: the
  /// account notifies when a match is written, and this list is what has to
  /// be recomputed when it does.
  List<LinkedDriveMatch> _appended(
    BuildContext context,
    LibraryState? state,
    List<LibraryItemView> shown,
    List<DownloadView> kept,
  ) {
    // An unloaded field has no selection to read, and a merge that guessed
    // at one would be the second opinion this whole arrangement avoids.
    if (state == null || !state.isLoaded) return const [];
    // Only once the engine has no page left to send, as [_kept] waits: a
    // matched title in the library but on a page not loaded yet has a card
    // coming, and one appended now would be drawn twice when that page
    // arrives. This is drawn after the last page anyway.
    if (state.hasNextPage) return const [];
    // Downloaded is a filter on what is on this device, and a linked file is by
    // definition not: a matched title with no download has no card under it,
    // and one with a download is already in the grid. Without this the pill
    // narrowed the engine's list and this merge put every matched remote title
    // straight back. Downloaded read as Remote.
    if (_downloadedOnly) return const [];
    // What is *drawn*, not what the engine sent: under Remote the grid is
    // already narrowed to titles that have a linked file, so a match whose
    // title was filtered out of it is one this list has to put back.
    final listed = {
      for (final item in shown) item.id,
      // A matched title that is also downloaded already has a card.
      for (final view in kept) view.metaId,
    };
    final type = state.selected!.type;
    // Drive's matches, then this device's, each only where its own pill or no
    // pill is on. A build that cannot link anything has nothing of the one kind
    // to merge, which is not a failure to report.
    final drive = _local
        ? null
        : DriveAccountScope.maybeOf(context)?.files
              .unlistedMatches(listed: listed, type: type);
    final local = _remote
        ? null
        : _localMedia?.files.unlistedMatches(
            listed: {
              ...listed,
              for (final match in drive ?? const <LinkedDriveMatch>[])
                match.cinemetaId,
            },
            type: type,
          );
    return [...?drive, ...?local];
  }

  bool get _isLoggedIn {
    final ctx = _ctx?.value;
    return ctx != null && _profileParse.of(ctx).isLoggedIn;
  }

  /// One parse of each field per change of it, however often it is read.
  final _libraryParse = ParsedField(LibraryState.fromJson);
  final _profileParse = ParsedField(ProfileState.fromCtx);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_library!, _ctx!]),
      builder: (context, _) {
        final json = _library!.value;
        final state = json == null ? null : _libraryParse.of(json);
        // Each list once per build: the grid, the merges and the choice of
        // empty message all read them.
        final shown = state == null ? const <LibraryItemView>[] : _shown(state);
        final kept = _kept(state, shown);
        final appended = _appended(context, state, shown, kept);
        final unmatched = state == null || !state.isLoaded
            ? const <LinkedDriveFile>[]
            : _unmatched(state);
        final unmatchedLocal = state == null || !state.isLoaded
            ? const <LocalMediaFile>[]
            : _unmatchedLocal(state);
        _pageThroughUnderAPill(state);
        final isLoggedIn = _isLoggedIn;
        // The lines that explain the body, above it. Over a grid they are
        // its first item and scroll away with it ([_buildGrid]): fixed
        // above the posters they took that height off every screenful,
        // which on a television was the second row. Over a message there
        // is nothing to scroll, and they stay where they are.
        final notes = [
          if (!isLoggedIn &&
              !_remote &&
              !_local &&
              state != null &&
              !state.isLibraryEmpty)
            const _SignInHint(),
          // Shown only under Remote: a viewer looking at their linked
          // files is the one who needs to know that renaming is how a
          // file gets matched.
          if (_remote) const _NamingNote(),
        ];
        final hasGrid =
            state != null &&
            state.isLoaded &&
            (shown.isNotEmpty ||
                kept.isNotEmpty ||
                appended.isNotEmpty ||
                unmatched.isNotEmpty ||
                unmatchedLocal.isNotEmpty);
        final isTv = DeviceScope.isTv(context);
        // The bar's buttons: in the app bar off a television, and on a
        // television at the right end of the top band, beside the types
        // (the rail already says this is the Library, so there is no title
        // to keep a bar for).
        final barButtons = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (isLoggedIn)
              _syncing
                  ? const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      child: SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      tooltip: 'Sync now',
                      icon: const Icon(Icons.sync),
                      onPressed: _sync,
                    ),
            // Shown only while there is something to clean up.
            // Housekeeping is a different intention from browsing:
            // the pill below says what to look at, this says what
            // to get rid of, and a control that did both would
            // blur the two.
            if (_hasDownloads)
              IconButton(
                tooltip: LibraryScreen.downloadsLabel,
                // A "downloads" glyph, not a tick: the pill below wears
                // the tick and means "show me what is here", this opens
                // the place they are managed.
                icon: const Icon(Icons.download_for_offline_outlined),
                onPressed: _openDownloads,
              ),
            const RemoteFilesButton(),
          ],
        );
        return TvLadder(
          child: Scaffold(
            appBar: isTv
                ? null
                : AppBar(
                    title: const Text('Library'),
                    actions: [
                      // One rung for the bar's buttons, so a press down out
                      // of it reaches the first filter row and not whichever
                      // control happens to be nearest (see the class
                      // comment).
                      TvLadderRow(level: 0, child: barButtons),
                    ],
                  ),
            body: Column(
              children: [
                _tvGroup(
                  context,
                  _FilterRow(
                    // A television's bar buttons, at the end of the top band.
                    barButtons: isTv ? barButtons : null,
                    // The engine's half of the row, empty until it has
                    // loaded something: its options are meaningless
                    // without its state, and a type filter over a library
                    // that is still arriving would offer types nothing is
                    // in.
                    selectable:
                        state != null && state.isLoaded && !state.isLibraryEmpty
                        ? state.selectable
                        : const LibrarySelectable.empty(),
                    remote: _remote,
                    local: _local,
                    downloaded: _downloadedOnly,
                    // A control with nothing to act on is not drawn. Neither
                    // of these is the engine's, so neither appears merely
                    // because a library did.
                    hasRemote: (_drive?.files.entries.isNotEmpty ?? false),
                    hasDownloads: _hasDownloads,
                    // Always there where a device can have videos: the pill
                    // is also how the permission is first asked for.
                    hasLocal: _localMedia != null,
                    onSelect: _select,
                    onRemote: (on) => _showRemote(remote: on),
                    onLocal: (on) => _showLocal(local: on),
                    onDownloaded: (on) => _showDownloaded(downloaded: on),
                    onReload: () => unawaited(_reloadRemote()),
                    onChooseLocal:
                        _localMedia?.accessState == LocalMediaAccess.partial
                        ? () => unawaited(_localMedia?.chooseMore())
                        : null,
                  ),
                ),
                if (!hasGrid) ...notes,
                Expanded(
                  child: state == null || !state.isLoaded
                      ? const Center(child: CircularProgressIndicator())
                      // Both "nothing here" messages are about an empty
                      // *body*, not only the engine's catalog: a viewer who
                      // has just linked a film into an otherwise empty
                      // library is the most likely of anybody to be hunting
                      // for it, and a page saying there is nothing with the
                      // thing they are looking for one merge away is the
                      // worst answer on this screen. The engine still
                      // decides *which* message, because it is the engine's
                      // filter either one is about.
                      : hasGrid
                      ? _tvGroup(
                          context,
                          _buildGrid(
                            state,
                            shown,
                            kept,
                            appended,
                            unmatched,
                            unmatchedLocal,
                            notes: notes,
                          ),
                        )
                      : _local && _localMedia != null
                      ? _LocalEmpty(
                          media: _localMedia!,
                          type: state.selected?.type,
                        )
                      // A local filter that narrowed the grid to nothing
                      // says so in its own words: the library is not empty,
                      // and there may well be movies in it.
                      : _remote || _downloadedOnly
                      ? _EmptyLocal(type: state.selected?.type, remote: _remote)
                      : state.isFilteredEmpty
                      ? _EmptyFilter(type: state.selected!.type!)
                      : _EmptyLibrary(isLoggedIn: isLoggedIn),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// The engine's items as this screen draws them: all of them, or only
  /// the ones this device has on disk.
  ///
  /// The walk is over the page the engine has already handed over, not over a
  /// library (the engine pages as the grid is scrolled), so this costs a pass
  /// over what is in memory and nothing more. There is no way to ask the engine
  /// for it: downloads are this device's and the engine has never heard of
  /// them.
  List<LibraryItemView> _shown(LibraryState state) {
    if (_downloadedOnly) {
      return [
        for (final item in state.items)
          if (_isDownloaded(item.id)) item,
      ];
    }
    if (_remote) {
      final files = _drive?.files;
      if (files == null) return const [];
      return [
        for (final item in state.items)
          if (files.matching(item.id).isNotEmpty) item,
      ];
    }
    if (_local) {
      final files = _localMedia?.files;
      if (files == null) return const [];
      return [
        for (final item in state.items)
          if (files.matching(item.id).isNotEmpty) item,
      ];
    }
    return state.items;
  }

  /// Plays a linked file nothing matched, and says so in one line when it
  /// will not play.
  Future<void> _playUnmatched(LinkedDriveFile file) async {
    final account = _drive;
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
          await Navigator.of(context).push(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: PlayerScreen.routeName),
              builder: (_) => PlayerScreen(
                stream: driveStreamJson(file: file, playable: opened),
              ),
            ),
          );
        case DriveFileRefused(:final reason):
          ScaffoldMessenger.maybeOf(
            context,
          )?.showSnackBar(SnackBar(content: Text(driveFailureMessage(reason))));
      }
    } finally {
      _playing = false;
    }
  }

  /// The downloaded titles the grid has no card for, one card per title, of
  /// the engine's selected type.
  ///
  /// **A title with a source on this device is in the library**, whether or not
  /// anybody added it: the player's "keep whole file" pins a download without
  /// adding the title, and removing a title (here or on another device) leaves
  /// its download in place. Without this such a film is on disk and reachable
  /// only from the Downloads screen. It is a merge of the list, like
  /// [_appended] and for the same reasons: nothing is written to the engine's
  /// library, so nothing syncs to an account.
  ///
  /// Not under Remote, which is the files in Drive. Only once the engine has no
  /// page left to send: a downloaded title in the library but on a page not
  /// loaded yet has a card coming, and one appended now would be drawn twice
  /// when that page arrives. The grid is scrolled to its end by the time this
  /// matters anyway, since this is drawn after the last page.
  List<DownloadView> _kept(LibraryState? state, List<LibraryItemView> shown) {
    if (state == null || !state.isLoaded || _remote || _local) {
      return const [];
    }
    if (state.hasNextPage) return const [];
    final type = state.selected?.type;
    final cards = {for (final item in shown) item.id};
    return [
      for (final view
          in _downloads?.registry.items.values ?? const <DownloadView>[])
        if (type == null || view.type == type)
          if (cards.add(view.metaId)) view,
    ];
  }

  /// A downloaded title with no card of its own, pressed. It opens its details
  /// page when the download kept the title's meta, which is what that page is
  /// drawn from offline. It is played straight off the device when it did not,
  /// since a page about a title nothing describes would be empty.
  Future<void> _openKept(DownloadView view) async {
    if (view.meta != null) {
      _open(_cardForDownload(view));
      return;
    }
    final client = DownloadsScope.maybeOf(context);
    if (client == null || _playing) return;
    _playing = true;
    try {
      await DownloadsScreen.playFromDevice(context, client, view);
    } finally {
      _playing = false;
    }
  }

  /// The linked files nothing matched, which have no title to filter by and
  /// so have no card of their own anywhere else.
  ///
  /// Drawn in the library like every other linked file, under Remote or not,
  /// since a file with a source in Drive is in the library. Not under
  /// Downloaded, which is what is on this device. They are drawn as themselves
  /// (the raw name, no poster), because that is all that is known about them,
  /// and pressing one plays it: there is no details page to send anybody to.
  /// Without this a file whose name Cinemeta cannot read would be linked, would
  /// have cost a grant, and would be reachable from nowhere in the app.
  List<LinkedDriveFile> _unmatched(LibraryState state) {
    if (_downloadedOnly || _local) return const [];
    // No title, so no type to be a movie or a series by: drawn under "All"
    // and under "Other", which is where a card of type `other` belongs.
    final type = state.selected?.type;
    if (type != null && type != 'other') return const [];
    return [
      for (final file in _drive?.files.entries ?? const <LinkedDriveFile>[])
        if (file.match == null) file,
    ];
  }

  /// The local videos nothing matched: drawn under Local only, and there under
  /// "All" and "Other" (no title, so no type), like Drive's.
  List<LocalMediaFile> _unmatchedLocal(LibraryState state) {
    if (!_local) return const [];
    final type = state.selected?.type;
    if (type != null && type != 'other') return const [];
    return [
      for (final file in _localMedia?.files.entries ?? const <LocalMediaFile>[])
        if (file.match == null && !file.hidden) file,
    ];
  }

  /// The engine's items, then [appended]: one lazy grid and not two, so that
  /// merging a card does not cost a page of tiles that nobody has scrolled to.
  /// The count grows by what was appended and the builder picks the list by
  /// index. Nothing walks the engine's items to build them.
  Widget _buildGrid(
    LibraryState state,
    List<LibraryItemView> items,
    List<DownloadView> kept,
    List<LinkedDriveMatch> appended,
    List<LinkedDriveFile> unmatched,
    List<LocalMediaFile> unmatchedLocal, {
    List<Widget> notes = const [],
  }) {
    // The engine's items, then the merged cards in a fixed order: what is
    // on this device, what is matched in Drive, and what nothing matched.
    final afterItems = items.length;
    final afterKept = afterItems + kept.length;
    final afterAppended = afterKept + appended.length;
    final afterUnmatched = afterAppended + unmatched.length;
    final grid = NotificationListener<ScrollNotification>(
      onNotification: (n) => _onScroll(n, state),
      child: CustomScrollView(
        slivers: [
          if (notes.isNotEmpty)
            SliverToBoxAdapter(
              child: Column(
                key: const Key('library-notes'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: notes,
              ),
            ),
          SliverPadding(
            padding: const EdgeInsets.all(12),
            sliver: SliverGrid.builder(
              gridDelegate: posterGridDelegateOf(context),
              itemCount: afterUnmatched + unmatchedLocal.length,
              itemBuilder: (context, index) {
                if (index >= afterUnmatched) {
                  final file = unmatchedLocal[index - afterUnmatched];
                  final media = _localMedia;
                  return LibraryItemTile(
                    item: _cardForLocal(file),
                    posterImage: media == null
                        ? null
                        : LocalThumbnail(file.uri, source: media.source),
                    onTap: () => unawaited(_playLocal(file)),
                    onLongPress: () => unawaited(_removeLocal(file)),
                    memoryId: 'local-file-${file.uri}',
                  );
                }
                if (index >= afterAppended) {
                  final file = unmatched[index - afterAppended];
                  return LibraryItemTile(
                    item: _cardForFile(file),
                    // Straight into the film: there is no details page for a file
                    // nothing identified, and inventing one would be a page about
                    // a title nobody knows.
                    onTap: () => unawaited(_playUnmatched(file)),
                    onLongPress: () => unawaited(_removeRemote(file)),
                    memoryId: 'linked-file-${file.fileId}',
                  );
                }
                if (index >= afterKept) {
                  final match = appended[index - afterKept];
                  // Not the library item's sheet: every action in it is a `Ctx`
                  // action about a library item, and this title is not one.
                  // Instead, what an unmatched file's card offers: off Remote.
                  // A match among this device's files has none yet.
                  final fromDrive =
                      _drive?.files.matching(match.cinemetaId).isNotEmpty ??
                      false;
                  return LibraryItemTile(
                    item: _cardFor(match),
                    onTap: () => _openDriveMatch(match),
                    onLongPress: fromDrive
                        ? () => unawaited(_removeRemoteTitle(match))
                        : null,
                    memoryId: 'linked-${match.cinemetaId}',
                  );
                }
                if (index >= afterItems) {
                  final view = kept[index - afterItems];
                  return LibraryItemTile(
                    item: _cardForDownload(view),
                    onTap: () => unawaited(_openKept(view)),
                    // Not the library item's sheet, whose actions are about a
                    // library item, and this is not one. Instead, the one thing
                    // there is to do about a download: delete it.
                    onLongPress: () => unawaited(_deleteKept(view)),
                    memoryId: 'kept-${view.metaId}',
                  );
                }
                final item = items[index];
                return LibraryItemTile(
                  item: item,
                  onTap: () => _open(item),
                  onLongPress: () => _showActions(item),
                  memoryId: item.id,
                );
              },
            ),
          ),
        ],
      ),
    );
    // Each row of the grid holds at its right end ([TvGridEnds]).
    return TvGridEnds(child: grid);
  }

  /// A linked file nothing matched, as a card. Its own name and no poster,
  /// because that is the whole of what is known about it.
  static LibraryItemView _cardForFile(LinkedDriveFile file) => LibraryItemView({
    // Not a meta id and deliberately not shaped like one: nothing looks this
    // up, and a card keyed on a Drive id must never collide with a title's.
    '_id': 'drive-file:${file.fileId}',
    'type': 'other',
    'name': file.name.isEmpty ? file.fileId : file.name,
  });

  /// A local video nothing matched as its card: its file name, with no
  /// poster, the way an unmatched Drive file is drawn.
  static LibraryItemView _cardForLocal(LocalMediaFile file) => LibraryItemView({
    // Keyed on the address, never shaped like a meta id.
    '_id': 'local-file:${file.uri}',
    'type': 'other',
    'name': file.name,
  });

  /// A downloaded title as its card: the title's own meta when the download
  /// kept it (a series download names the episode, but the card is the show),
  /// and the row's own name and poster when it did not.
  static LibraryItemView _cardForDownload(DownloadView view) {
    final meta = view.meta;
    final poster = meta?['poster'] as String? ?? view.poster;
    return LibraryItemView({
      '_id': view.metaId,
      'type': meta?['type'] as String? ?? view.type,
      'name': meta?['name'] as String? ?? view.name,
      'poster': ?poster,
    });
  }

  /// [match] as the card it belongs to.
  ///
  /// A [LibraryItemView] and not a tile of its own, so that a merged card is
  /// drawn by the same widget as its neighbours and cannot drift from them:
  /// the poster treatment, the caption and the shape are the grid's, not a
  /// second copy of them. The poster is [LinkedDriveMatch.posterUrl], which
  /// is the id and not a stored string.
  ///
  /// **What is deliberately absent is everything that would be invented.** No
  /// `state`: no progress bar, no watched mark, no notification badge and no
  /// episode caption. The card is the *show*, and three linked episodes of it
  /// are one card, so naming one of them under the poster would be a claim
  /// about the card that the card cannot make. The press still opens the
  /// episode, because that is what the file is.
  static LibraryItemView _cardFor(LinkedDriveMatch match) => LibraryItemView({
    '_id': match.cinemetaId,
    'type': match.type,
    'name': match.name,
    'poster': match.posterUrl,
  });

  /// [child] as its own traversal group on a TV; [child] itself elsewhere.
  static Widget _tvGroup(BuildContext context, Widget child) =>
      DeviceScope.isTv(context) ? FocusTraversalGroup(child: child) : child;
}

/// The types present in the library and the sort, plus the two options that
/// are the app's own.
///
/// Stateless over the engine's half: [onSelect] gets the request the engine
/// attached to the chosen entry, and nothing about which one is current is
/// decided here.
///
/// **Two of these controls are not the engine's.** Remote and Downloaded
/// are [FilterChip]s rather than the [ChoiceChip]s the types are, because
/// they are not the engine's choices and a widget tree that said they were
/// would be the first place the two got confused. Each narrows whatever the
/// engine's selection answers with, and each turns off with a second press.
/// See [LibraryScreen._remote].
///
/// **The rows are drawn whether the engine has anything to say or not.**
/// A row that appeared only once a non-empty library had loaded would be
/// exactly how a local option vanishes: Remote is true of this device
/// whatever the core is doing, and a viewer whose library is empty is the
/// *most* likely to be looking for the file they just linked. So the
/// engine's controls come and go with its state (an empty
/// [LibrarySelectable] draws neither), and the app's own are always there.
///
/// **Two rows, in the order a viewer narrows things down.** The engine's
/// controls come first: the types, and the sort beside them, wrapping under
/// them only where the width forces it. So a wide screen spends one line on the
/// engine's half and a phone two. Then come the app's own filters, Remote and
/// Downloaded, with the reload button just before Remote while Remote is on.
/// With one wrapped row holding all of them, which control a press lands on
/// would depend on how the wrap happens to break at that width. On a
/// television, where the remote walks the rows, that is a layout that has to be
/// learned per screen size. A row that has nothing to draw is left out rather
/// than left empty.
class _FilterRow extends StatelessWidget {
  const _FilterRow({
    required this.selectable,
    required this.remote,
    required this.onSelect,
    required this.onRemote,
    required this.onReload,
    required this.downloaded,
    required this.hasRemote,
    required this.hasDownloads,
    required this.onDownloaded,
    this.local = false,
    this.hasLocal = false,
    this.onLocal,
    this.onChooseLocal,
    this.barButtons,
  });

  /// The app bar's buttons on a television, which has no app bar here. They are
  /// drawn at the right end of the first row, clear of the status light the
  /// shell puts at the band's end ([TvDensity.lightRoom]). That row is then the
  /// screen's top band: the types and the sort, at the edge of the overscan
  /// band, as Discover's types are.
  final Widget? barButtons;

  /// Opens the system's picker for more videos; null while there is no
  /// picking to do (every video is allowed, or none).
  final VoidCallback? onChooseLocal;

  final bool local;
  final bool hasLocal;
  final ValueChanged<bool>? onLocal;

  final LibrarySelectable selectable;

  /// The local option is the one showing, so none of the engine's is drawn as
  /// current, without anything having been dispatched to make that so.
  final bool remote;

  final ValueChanged<LibraryRequest> onSelect;

  /// Turns the Remote filter on and off, the way Downloaded's pill does.
  final ValueChanged<bool> onRemote;

  /// Asks Drive what the linked files are called now. Only drawn while
  /// [remote] is on, just before the pill, because it is about the linked
  /// files and about nothing else: a reload beside the engine's types would
  /// be a button whose subject a viewer has to guess.
  final VoidCallback onReload;

  /// Whether the Downloaded pill is current.
  final bool downloaded;

  /// Whether there is anything for each local pill to be about. A pill that
  /// filters to nothing is a control a viewer presses once, learns nothing
  /// from, and has to press again to escape.
  final bool hasRemote;
  final bool hasDownloads;

  final ValueChanged<bool> onDownloaded;

  static const String downloadedLabel = 'Downloaded';

  @override
  Widget build(BuildContext context) {
    final isWide =
        MediaQuery.sizeOf(context).width >= FilterSegments.breakpoint;
    final types = [
      for (final type in selectable.types)
        FilterOption(
          label: switch (type.type) {
            null => LibraryScreen.allTypesLabel,
            final type => contentTypeLabel(type),
          },
          selected: type.selected,
          request: type.request,
        ),
    ];
    final sorts = [
      for (final sort in selectable.sorts)
        FilterOption(
          label: LibraryScreen.sortLabel(sort.sort),
          selected: sort.selected,
          request: sort.request,
        ),
    ];
    final barButtons = this.barButtons;
    final engines = Wrap(
      spacing: 12,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (types.isNotEmpty)
          isWide
              ? FilterSegments(options: types, onSelect: onSelect)
              : FilterChips(options: types, onSelect: onSelect),
        if (sorts.isNotEmpty)
          FilterMenu(
            label: 'Sort',
            options: sorts,
            onSelect: onSelect,
            // On the television's band the words do not fit beside the
            // types and the bar's buttons in 960 dp ("Sort: Last watched"
            // is 362 of them): the icon, its words as its tooltip, and
            // the menu marking the selected order.
            icon: barButtons != null ? Icons.sort : null,
          ),
      ],
    );
    final rows = <Widget>[
      if (barButtons != null)
        // The top band, one rung: the engine's controls, then the bar's buttons
        // at its right end. Nothing is above it, and an up press there stays.
        // Left to directional traversal, up from the buttons at its end found
        // nothing above, gave up to the shell's scope, and came back down on
        // the row under the band.
        Focus(
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          onKeyEvent: (node, event) =>
              event is! KeyUpEvent &&
                  event.logicalKey == LogicalKeyboardKey.arrowUp
              ? KeyEventResult.handled
              : KeyEventResult.ignored,
          child: Row(
            children: [
              Expanded(
                child: types.isNotEmpty || sorts.isNotEmpty
                    ? engines
                    : const SizedBox.shrink(),
              ),
              barButtons,
            ],
          ),
        )
      else if (types.isNotEmpty || sorts.isNotEmpty)
        engines,
      // The app's own filters, together and under the engine's controls: a
      // choice of what to look at, made after the type and the order. Chips
      // in both layouts: at wide widths the engine's types become one
      // segmented button, and a local option added as a segment of it would
      // be inside the control whose selection is the engine's. Wrapped,
      // because the floor fills a chip and cannot outline one.
      // Its two stops declare their order, so the rung hands the remote
      // to Remote first whatever order the chips' nodes happen to register
      // in (`TvLadderRow` sorts stops by a declared order when they all
      // have one).
      if (hasRemote || hasDownloads || hasLocal)
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            // Just before the pill it belongs to, and only while that pill
            // is on: an icon rather than a chip, so it takes no row and the
            // pill keeps its one job. Its order puts it first on the rung,
            // where it is drawn.
            //
            // Keyed, all three: the button is inserted *in front of* the pill
            // the moment the pill is selected, and unkeyed siblings of one type
            // are matched by position. Unkeyed, the pill's element went to the
            // button, the pill was built afresh, and the focus a remote had
            // just used to select it went with the old one, to "All".
            if (hasRemote && remote)
              FocusTraversalOrder(
                key: const ValueKey('reload'),
                order: const NumericFocusOrder(0),
                child: IconButton(
                  tooltip: LibraryScreen.reloadLabel,
                  icon: const Icon(Icons.refresh),
                  visualDensity: VisualDensity.compact,
                  onPressed: onReload,
                ),
              ),
            if (hasRemote)
              FocusTraversalOrder(
                key: const ValueKey('remote'),
                order: const NumericFocusOrder(1),
                child: FocusMarked(
                  borderRadius: FocusMarked.stadium,
                  child: FilterChip(
                    avatar: const Icon(Icons.cloud_outlined, size: 18),
                    label: const Text(LibraryScreen.remoteLabel),
                    selected: remote,
                    onSelected: onRemote,
                  ),
                ),
              ),
            // Like Reload before Remote: only while its pill is on.
            if (hasLocal && local && onChooseLocal != null)
              FocusTraversalOrder(
                key: const ValueKey('choose-local'),
                order: const NumericFocusOrder(1.4),
                child: IconButton(
                  tooltip: LibraryScreen.chooseVideosLabel,
                  icon: const Icon(Icons.video_library_outlined),
                  visualDensity: VisualDensity.compact,
                  onPressed: onChooseLocal,
                ),
              ),
            if (hasLocal)
              FocusTraversalOrder(
                key: const ValueKey('local'),
                order: const NumericFocusOrder(1.5),
                child: FocusMarked(
                  borderRadius: FocusMarked.stadium,
                  child: FilterChip(
                    avatar: const Icon(Icons.phone_android_outlined, size: 18),
                    label: const Text(LibraryScreen.localLabel),
                    selected: local,
                    onSelected: onLocal,
                  ),
                ),
              ),
            // A pill, like Remote, and for the same reason: it says what the
            // body is showing. The way to the downloads screen is an icon in
            // the app bar instead. A chip that also navigated there would make
            // one control mean two things ("show me these" and "let me delete
            // these"), and would leave Remote and Downloaded looking alike
            // while behaving differently.
            if (hasDownloads)
              FocusTraversalOrder(
                key: const ValueKey('downloaded'),
                order: const NumericFocusOrder(2),
                child: FocusMarked(
                  borderRadius: FocusMarked.stadium,
                  child: FilterChip(
                    avatar: const Icon(Icons.download_done_outlined, size: 18),
                    label: const Text(downloadedLabel),
                    selected: downloaded,
                    onSelected: onDownloaded,
                  ),
                ),
              ),
          ],
        ),
    ];
    return Padding(
      padding: barButtons != null
          ? const EdgeInsets.fromLTRB(12, 0, TvDensity.lightRoom, 8)
          : const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Each row is a rung of the screen's ladder, in this order, so a
          // press down out of the bar walks them one at a time on a television
          // (see [LibraryScreen]'s class comment). Off one, a [TvLadderRow] is
          // its child and nothing else. Levels count from 1 and skip nothing: a
          // row that is not drawn is not registered.
          for (final (index, row) in rows.indexed)
            Padding(
              padding: EdgeInsets.only(top: index == 0 ? 0 : 8),
              // Each row's ends hold, and left at its first stop is the
              // shell's menu, on the Library's item ([TvRowEnds]).
              child: TvLadderRow(
                level: index + 1,
                child: TvRowEnds(leftToRail: true, child: row),
              ),
            ),
        ],
      ),
    );
  }
}

/// The long press on a card nothing matched: the file's name and the one
/// thing to do about it.
class _FileActionSheet extends StatelessWidget {
  const _FileActionSheet({
    required this.name,
    required this.icon,
    required this.label,
    required this.detail,
  });

  final String name;
  final IconData icon;
  final String label;
  final String detail;

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          title: Text(
            name,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleMedium,
          ),
        ),
        ListTile(
          // A remote has nothing to point with, as in
          // [LibraryItemActionsSheet].
          autofocus: DeviceScope.isTv(context),
          leading: Icon(icon),
          title: Text(label),
          subtitle: Text(detail),
          onTap: () => Navigator.of(context).pop(true),
        ),
      ],
    ),
  );
}

/// Shown above a non-empty anonymous library.
class _SignInHint extends StatelessWidget {
  const _SignInHint();

  static const String text = 'Sign in to sync';

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          Icon(
            Icons.cloud_off_outlined,
            size: 16,
            color: theme.colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              '$text under Settings → Account. This library is on this '
              'device only.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shown when the selected type matches nothing while the library is not
/// empty; the filter row above it still offers "All".
class _EmptyFilter extends StatelessWidget {
  const _EmptyFilter({required this.type});

  final String type;

  /// The message for [type] (`'No movies in your library'`; an acronym
  /// such as `TV` keeps its case).
  static String message(String type) {
    final label = contentTypeLabel(type);
    final word = label == label.toUpperCase() ? label : label.toLowerCase();
    return 'No $word in your library';
  }

  @override
  Widget build(BuildContext context) => Center(
    child: EmptyState(
      icon: Icons.filter_list_off_outlined,
      title: message(type),
      detail:
          'Pick "${LibraryScreen.allTypesLabel}" above to see every '
          'title you have.',
    ),
  );
}

/// A local filter (Remote or Downloaded) that left nothing under the engine's
/// current type. Not [_EmptyFilter]'s "No movies in your library": the library
/// may be full of them, just none linked or none on this device.
class _EmptyLocal extends StatelessWidget {
  const _EmptyLocal({required this.type, required this.remote});

  /// The engine's selected type, null for every type.
  final String? type;
  final bool remote;

  static String message({required String? type, required bool remote}) {
    if (type == null) {
      return remote ? 'No linked files' : 'No downloaded titles';
    }
    final label = contentTypeLabel(type);
    final word = label == label.toUpperCase() ? label : label.toLowerCase();
    return remote ? 'No linked $word' : 'No downloaded $word';
  }

  @override
  Widget build(BuildContext context) => Center(
    child: EmptyState(
      icon: Icons.filter_list_off_outlined,
      title: message(type: type, remote: remote),
      detail: type == null
          ? null
          : 'Pick "${LibraryScreen.allTypesLabel}" above to see every '
                '${remote ? 'linked file' : 'download'}.',
    ),
  );
}

/// What Local shows with no video to draw: why, and the one thing that would
/// change it (the permission on Android, a folder on a desktop).
class _LocalEmpty extends StatelessWidget {
  const _LocalEmpty({required this.media, required this.type});

  final LocalMedia media;
  final String? type;

  static const String askTitle = 'Allow access to your videos';
  static const String askDetail =
      'Local lists the films and episodes on this device. The camera\'s own '
      'clips are left out.';
  static const String allowLabel = 'Allow';
  static const String nothingTitle = 'No videos found';
  static const String pickedTitle = 'No videos chosen';
  static const String pickedDetail =
      'Xtremio sees only the videos you pick. Choose some, or allow all '
      'videos.';

  @override
  Widget build(BuildContext context) {
    if (media.scanning) {
      return const Center(child: CircularProgressIndicator());
    }
    return Center(
      child: switch (media.accessState) {
        LocalMediaAccess.askable => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const EmptyState(
              icon: Icons.video_file_outlined,
              title: askTitle,
              detail: askDetail,
            ),
            FilledButton(
              onPressed: () => unawaited(media.refresh(ask: true)),
              child: const Text(allowLabel),
            ),
          ],
        ),
        LocalMediaAccess.unavailable => EmptyState(
          icon: Icons.video_file_outlined,
          title: media.source.setupTitle,
          detail: media.source.setupDetail,
        ),
        LocalMediaAccess.granted => EmptyState(
          icon: Icons.video_file_outlined,
          title: switch (type) {
            null => nothingTitle,
            final type => 'No local ${contentTypeLabel(type).toLowerCase()}',
          },
        ),
        LocalMediaAccess.partial => Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const EmptyState(
              icon: Icons.video_file_outlined,
              title: pickedTitle,
              detail: pickedDetail,
            ),
            FilledButton(
              onPressed: () => unawaited(media.chooseMore()),
              child: const Text(LibraryScreen.chooseVideosLabel),
            ),
          ],
        ),
      },
    );
  }
}

class _EmptyLibrary extends StatelessWidget {
  const _EmptyLibrary({required this.isLoggedIn});

  final bool isLoggedIn;

  @override
  Widget build(BuildContext context) => Center(
    child: EmptyState(
      icon: Icons.video_library_outlined,
      title: 'Your library is empty',
      detail: isLoggedIn
          ? 'Add titles from their details page and they show '
                'up here on every device.'
          : '${_SignInHint.text} under Settings → Account, and your '
                'Stremio library shows up here.',
    ),
  );
}

/// How a linked file gets a title, said where the linked files are.
///
/// Worth its place because the answer is not guessable: nothing about a row
/// suggests that the *name in Drive* is what was looked up, or that renaming it
/// and pressing reload is how to try again. The examples are shown rather than
/// described, because somebody skimming copies one and does not read the
/// sentence. `drive_match_test.dart` walks both, so a parser change that
/// stopped either parsing fails there rather than leaving this telling a lie.
class _NamingNote extends StatelessWidget {
  const _NamingNote();

  @override
  Widget build(BuildContext context) {
    final quiet = Theme.of(context).textTheme.bodySmall
        ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(LibraryScreen.matchedByNameNote, style: quiet),
          const SizedBox(height: 2),
          for (final example in LibraryScreen.nameExamples)
            Text(
              example,
              style: quiet?.copyWith(fontFamily: 'monospace'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
        ],
      ),
    );
  }
}
