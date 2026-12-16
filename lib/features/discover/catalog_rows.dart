import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/core.dart';
import '../../shell/device_profile.dart';
import '../../shell/tv_density.dart';
import '../../widgets/focusable_tile.dart';
import '../../widgets/library_item_actions_sheet.dart';
import '../../widgets/library_item_tile.dart';
import '../../widgets/poster_tile.dart';
import '../../widgets/tv_ladder.dart';
import '../../widgets/tv_row_ends.dart';
import '../addons/addons_screen.dart';
import '../addons/failed_addons.dart';
import '../details/meta_details_screen.dart';
import '../for_you/for_you_controller.dart';
import '../for_you/for_you_rules.dart';

/// Discover's rows: a "Continue watching" row, a "For you" row
/// ([ForYouController]), then one row per catalog that can be asked with
/// nothing chosen, of [type] or of every type (`board`, a
/// `CatalogsWithExtra`).
///
/// `Load CatalogsWithExtra` only plans the catalogs. Their first pages are
/// fetched by `LoadRange` for the rows on screen (plus overscan), which is
/// re-issued as the user scrolls whenever the requested range grows, like
/// stremio-web. Changing [type] plans the rows again and starts them from the
/// top. The continue-watching row is never loaded or unloaded: the engine keeps
/// it in step with the library, and it follows [type] here.
class CatalogRows extends StatefulWidget {
  const CatalogRows({
    super.key,
    required this.onSeeAll,
    this.type,
    this.defaultFocus = false,
    this.empty,
    this.ladder,
    this.onUpFromTop,
  });

  /// Up was pressed on the first row: puts the remote on what is above the
  /// rows and says whether it did. Null, or false, leaves the press to
  /// directional focus, which takes the nearest control above.
  final bool Function()? onUpFromTop;

  /// The rows' walk, for a screen with a control above the board that has
  /// to send the remote down into it ([TvLadderController.enterFromAbove]).
  /// One is made when null.
  final TvLadderController? ladder;

  /// The one type to show, or every type (null). The "Continue watching"
  /// row follows it too.
  final String? type;

  /// A row's "See all" was pressed.
  final ValueChanged<CatalogRow> onSeeAll;

  /// Whether the first tile takes the remote when nothing else has it. It does
  /// at start-up, since Discover is the screen the app opens on. It does not
  /// when the tab is walked to from the rail, where the remote stays as on
  /// every other tab.
  final bool defaultFocus;

  /// Drawn where there are no rows at all, in place of the "install an
  /// addon" note.
  final Widget? empty;

  /// Every row (continue watching included) has this extent, so the visible
  /// rows follow from the scroll offset alone. A tile's width follows from
  /// it (the strip is what is left under the header, and the poster's shape
  /// turns that height into a width), so this is also how big the posters
  /// are.
  ///
  /// A television's is the other way round: the poster is
  /// [PosterTile.tvImageHeight], every television screen's one size, and the
  /// row is that plus what goes round it. That is what puts two whole rows on a
  /// Google TV's screen ([PosterTile.tvImageHeight] says how).
  static double rowExtentFor(double width, {bool isTv = false}) => isTv
      ? _RowLayout.tvBaseExtent
      : width >= 720
      ? roomyExtent
      : 200;

  /// A wide window's row, for a narrow one whose posters have words under
  /// them ([PosterRows.roomy]).
  static const double roomyExtent = 260;

  /// The For you row's heading.
  static const String forYouTitle = 'For you';

  /// The For you long-press sheet's actions.
  static const String notInterestedLabel = 'Not interested';
  static const String markWatchedLabel = 'Mark as watched';
  static const String addToLibraryLabel = 'Add to library';

  /// Rows requested beyond the visible ones, on each side.
  static const int overscanRows = 1;

  /// How long scrolling must pause before the range is recomputed.
  static const Duration scrollDebounce = Duration(milliseconds: 200);

  /// Tiles shown per catalog row before the "See all" tile.
  static const int maxTilesPerRow = 30;

  /// The line under the rows for the catalogs that were dropped. It counts
  /// catalogs, not addons: a catalog is what the viewer expected to see,
  /// and one dead addon can take several of them down at once.
  static String failedCatalogsLabel(int count) => count == 1
      ? '1 catalog could not be loaded'
      : '$count catalogs could not be loaded';

  @override
  State<CatalogRows> createState() => CatalogRowsState();
}

/// Which row a remote left the rows by, to put it back there
/// ([CatalogRowsState.placeOf], [CatalogRowsState.returnTo]): the row,
/// and the rows that were drawn around it then.
typedef CatalogRowPlace = ({String id, List<String> shown});

class CatalogRowsState extends State<CatalogRows> {
  /// Where [row] is now, to come back to with [returnTo].
  CatalogRowPlace placeOf(CatalogRow row) =>
      (id: _CatalogRow(row).id, shown: _shown);

  /// Puts the remote on the row [place] names, wherever it is drawn now:
  /// rows above it may have come or gone meanwhile. On the tile it was last
  /// on there. A row that has gone hands the remote on as a row leaving
  /// under it does ([_rowsChanging]): to the nearest row below it that is
  /// still drawn, which is drawn where it was, else the nearest above.
  void returnTo(CatalogRowPlace place) {
    final at = place.shown.indexOf(place.id);
    final candidates = [
      place.id,
      if (at >= 0) ...[
        for (var i = at + 1; i < place.shown.length; i++) place.shown[i],
        for (var i = at - 1; i >= 0; i--) place.shown[i],
      ],
    ];
    for (final id in candidates) {
      final level = _shown.indexOf(id);
      if (level >= 0 && _ladder.focusStop(level)) return;
    }
  }

  CoreClient? _client;
  CoreFieldNotifier? _board;
  CoreFieldNotifier? _continueWatching;

  /// The engine's whole library, removed and temporary items too: what
  /// the For you row's sources and exclusions are read from.
  CoreFieldNotifier? _libraryItems;
  ForYouController? _forYou;
  AppPrefs? _prefs;
  AppPrefs? _ownPrefs;

  /// `ctx`, for the installed addons: a catalog that failed carries only
  /// the manifest URL it was asked at, and the profile is what turns that
  /// into an addon with a name that can be checked or uninstalled.
  ///
  /// Subscribed to only once a catalog has actually failed, by
  /// [_watchProfileForFailures]. `ctx` is the profile with its notifications
  /// and events. Every event that touches it costs a serialize across FFI and a
  /// decode here, and the board stays mounted under the player while a film
  /// reports its progress.
  CoreFieldNotifier? _ctx;
  final ScrollController _scroll = ScrollController();
  Timer? _debounce;

  /// The union of every `LoadRange` dispatched so far (inclusive), so the
  /// range only ever grows and never repeats.
  int? _requestedStart;
  int? _requestedEnd;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_scheduleRangeUpdate);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final client = CoreScope.of(context);
    if (_client != client) {
      _board?.removeListener(_onBoardChanged);
      _board?.dispose();
      _continueWatching?.dispose();
      _libraryItems?.dispose();
      _ctx?.dispose();
      _client = client;
      // [_rowsChanging] first on each: it reads the rows as they are still
      // drawn, before anything else answers the change.
      _board = CoreFieldNotifier(client, CoreField.board)
        ..addListener(_rowsChanging)
        ..addListener(_onBoardChanged);
      _continueWatching =
          CoreFieldNotifier(client, CoreField.continueWatchingPreview)
            ..addListener(_rowsChanging)
            ..addListener(_onContinueWatchingChanged);
      _libraryItems = CoreFieldNotifier(client, CoreField.libraryItems)
        ..addListener(_tellForYou);
      _ctx = null;
      _requestedStart = null;
      _requestedEnd = null;
      client.dispatch(_loadAction());
      WidgetsBinding.instance.addPostFrameCallback((_) => _updateRange());
    }
    _bindForYou();
  }

  /// The preferences, and the For you row's controller over them: built
  /// once per preferences, since it holds the work in flight.
  void _bindForYou() {
    final prefs =
        PrefsScope.maybeOf(context) ?? (_ownPrefs ??= AppPrefs.inMemory());
    if (identical(prefs, _prefs)) return;
    _prefs?.removeListener(_onPrefsForYou);
    _forYou?.dispose();
    _prefs = prefs..addListener(_onPrefsForYou);
    _forYou = ForYouController(
      prefs: prefs,
      ask: ForYouScope.of(context)(prefs),
    )..addListener(_rowsChanging);
    _tellForYou();
  }

  /// Faces are preferences: a like, a dislike or a dismissal changes the row.
  /// Every other preference leaves it alone.
  Faces? _faces;
  void _onPrefsForYou() {
    final faces = _prefs?.faces;
    if (faces == _faces) return;
    _faces = faces;
    _forYou?.facesChanged();
  }

  /// Hands the controller the library and the Continue watching row once
  /// the library has been pulled.
  void _tellForYou() {
    final items = _libraryItems?.value;
    final forYou = _forYou;
    if (items == null || forYou == null) return;
    forYou.update(
      library: LibraryItemView.listFromJson(items['items']),
      continueWatching: {
        for (final item in _continueWatchingState.items) item.id,
      },
    );
  }

  @override
  void didUpdateWidget(CatalogRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.type == widget.type) return;
    // Another type is another set of rows: planned again, requested again
    // from the first, and looked at from the top. A row of the new plan can
    // be the same catalog in the same place as one of the old, and is still
    // a row the viewer has not been in: it starts from its first poster
    // ([_strips]), and remembers none.
    _rowMemory.clear();
    _strips = PageStorageBucket();
    _requestedStart = null;
    _requestedEnd = null;
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _client?.dispatch(_loadAction());
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateRange());
  }

  CoreAction _loadAction() => CoreActions.loadBoard(type: widget.type);

  CoreAction _rangeAction(int start, int end) =>
      CoreActions.loadBoardRange(start, end);

  @override
  void dispose() {
    _debounce?.cancel();
    _scroll.dispose();
    _client?.dispatch(CoreActions.unload(CoreField.board));
    _board?.removeListener(_onBoardChanged);
    _board?.dispose();
    _continueWatching?.dispose();
    _libraryItems?.dispose();
    _prefs?.removeListener(_onPrefsForYou);
    _forYou?.dispose();
    _ownPrefs?.dispose();
    _ctx?.dispose();
    _boardFocus.dispose();
    super.dispose();
  }

  /// New board state may add or drop rows under the same scroll offset,
  /// and may be the first state with an addon to name.
  void _onBoardChanged() {
    _watchProfileForFailures();
    WidgetsBinding.instance.addPostFrameCallback((_) => _updateRange());
  }

  /// Starts pulling `ctx` the first time a catalog fails, and keeps it from
  /// then on: a profile that has one dead addon usually keeps it, and the
  /// names would otherwise arrive a frame after each new failure.
  void _watchProfileForFailures() {
    final client = _client;
    if (_ctx != null || client == null || _boardState.failedRows.isEmpty) {
      return;
    }
    setState(() => _ctx = CoreFieldNotifier(client, CoreField.ctx));
  }

  void _scheduleRangeUpdate() {
    _debounce?.cancel();
    _debounce = Timer(CatalogRows.scrollDebounce, _updateRange);
  }

  /// Each read below is one parse per change of its field, however many
  /// times a build asks.
  final _boardParse = ParsedField(CatalogsWithExtraState.fromJson);
  final _continueWatchingParse = ParsedField(ContinueWatchingState.fromJson);
  final _profileParse = ParsedField(ProfileState.fromCtx);

  CatalogsWithExtraState get _boardState =>
      _boardParse.of(_board?.value ?? const {});

  ContinueWatchingState get _continueWatchingState =>
      _continueWatchingParse.of(_continueWatching?.value ?? const {});

  /// The profile behind `ctx`; null until its first pull comes back.
  ProfileState? get _profile {
    final ctx = _ctx?.value;
    return ctx == null ? null : _profileParse.of(ctx);
  }

  /// The addons behind the rows that were dropped, one card's worth each. The
  /// count the summary line reports is still catalogs, because that is what
  /// went missing, even where two of them are one card.
  List<AddonFailure> _failures(CatalogsWithExtraState board) =>
      addonFailuresOf(board.failedRows, _profile);

  /// The rows as laid out: continue watching first when it has items, For you
  /// under it when it has any, then every catalog row that has something to
  /// show. Rows the addon answered empty and rows it could not answer at all
  /// are both left out.
  List<_BoardRow> _rows(
    CatalogsWithExtraState board,
    ContinueWatchingState continueWatching,
  ) {
    final type = widget.type;
    final watching = [
      for (final item in continueWatching.items)
        if (type == null || item.type == type) item,
    ];
    final forYou = [
      for (final title in _forYou?.titles ?? const <ForYouTitle>[])
        if (type == null || title.item.type == type) title,
    ];
    return [
      if (watching.isNotEmpty) _ContinueWatchingRow(watching),
      if (forYou.isNotEmpty) _ForYouRow(forYou),
      for (final row in board.visibleRows) _CatalogRow(row),
    ];
  }

  /// Dispatches `LoadRange` for the catalogs whose rows are on screen (plus
  /// overscan) when that widens what has been requested so far.
  void _updateRange() {
    if (!mounted || _client == null) return;
    final extent = _RowLayout.of(context).extent;
    final position = _scroll.hasClients ? _scroll.position : null;
    final offset = position?.pixels ?? 0;
    final viewport =
        position?.viewportDimension ?? MediaQuery.sizeOf(context).height;
    final firstVisual = math.max(
      0,
      (offset / extent).floor() - CatalogRows.overscanRows,
    );
    final lastVisual =
        ((offset + viewport) / extent).ceil() - 1 + CatalogRows.overscanRows;

    final rows = _rows(_boardState, _continueWatchingState);
    int start;
    int end;
    if (_boardState.rows.isEmpty) {
      // Nothing planned yet (the Load has not come back): assume one catalog
      // per row so the first rows are requested as soon as they exist.
      start = firstVisual;
      end = lastVisual;
    } else {
      final visible = [
        for (var i = firstVisual; i <= lastVisual && i < rows.length; i++)
          if (rows[i] case _CatalogRow(:final row)) row.index,
      ];
      // Planned, but no catalog is on screen -- every one of them failed,
      // and what is scrolling is the account of that. Those offsets are
      // card heights, so no catalog index can be read off them.
      if (visible.isEmpty) return;
      start = visible.first;
      end = visible.last;
    }

    final nextStart = math.min(_requestedStart ?? start, start);
    final nextEnd = math.max(_requestedEnd ?? end, end);
    if (nextStart == _requestedStart && nextEnd == _requestedEnd) return;
    _requestedStart = nextStart;
    _requestedEnd = nextEnd;
    _client!.dispatch(_rangeAction(nextStart, nextEnd));
  }

  void _openDetails(
    String type,
    String id, {
    String? videoId,
    DetailsOpenedFrom openedFrom = DetailsOpenedFrom.elsewhere,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MetaDetailsScreen(
          type: type,
          id: id,
          videoId: videoId,
          openedFrom: openedFrom,
        ),
      ),
    );
  }

  /// The item the remote was last on in each row ([_RowWalk.memory]).
  final Map<String, String> _rowMemory = {};

  /// How far along each row is scrolled, by row ([_HorizontalStrip]).
  ///
  /// A row that leaves the panel is unbuilt, and came back at its first
  /// poster: the half of it showing above the focused row had jumped to its
  /// start, and jumped back as the remote returned to it. Kept here, a row
  /// comes back as it left. Another type's rows get another bucket, and
  /// start from their first poster ([_RowWalk.strips]).
  PageStorageBucket _strips = PageStorageBucket();

  final TvLadderController _ownLadder = TvLadderController();

  /// The rows' walk: a row's level on it is its place in [_shown].
  TvLadderController get _ladder => widget.ladder ?? _ownLadder;

  /// The ids of the rows as they were last drawn, top to bottom.
  List<String> _shown = const [];

  /// The rows are about to change, and are still drawn as they were: keeps
  /// the remote on a row, and that row on the panel.
  ///
  /// **The row the remote is on is leaving** (a row that was still loading
  /// failed, or answered with nothing; the last title left Continue
  /// watching). Its stops go with it, and a remote on a stop that is gone is
  /// on nothing: the next press started from wherever the framework put
  /// it, which was a row up. The remote goes to the next row down that is
  /// staying, which is drawn where the lost row was, so nothing moves
  /// upward without a press. The row above takes it only when nothing is
  /// below. It moves now, while the row it is on still says where it is.
  ///
  /// **Rows above it came or went** (Continue watching after a first play,
  /// For you once it is worked out). The row it is on moves by a row's
  /// height for each, and half or all of the focused poster was pushed off
  /// the panel with nothing to scroll it back. The row is brought to where
  /// landing on it would have put it, once it has moved.
  ///
  /// Only for a remote that is on the board: nothing here takes it from a
  /// menu, the band, or a screen over this one.
  void _rowsChanging() {
    if (!mounted || !DeviceScope.isTv(context)) return;
    final focused = FocusManager.instance.primaryFocus;
    final at = focused == null ? null : _ladder.locate(focused)?.level;
    if (at == null || at >= _shown.length) return;
    final next = [
      for (final row in _rows(_boardState, _continueWatchingState)) row.id,
    ];
    final place = next.indexOf(_shown[at]);
    if (place == at) return;
    if (place < 0) {
      final staying = [
        for (var level = at + 1; level < _shown.length; level++)
          if (next.contains(_shown[level])) level,
        for (var level = at - 1; level >= 0; level--)
          if (next.contains(_shown[level])) level,
      ];
      for (final level in staying) {
        if (_ladder.focusStop(level)) break;
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _showFocused());
  }

  /// Scrolls the tile the remote is on back to where landing on it put it
  /// ([FocusableTile]), if the remote is still on the board.
  void _showFocused() {
    if (!mounted) return;
    final focused = FocusManager.instance.primaryFocus;
    final tile = focused?.context;
    if (focused == null || tile == null) return;
    if (_ladder.locate(focused) == null) return;
    Scrollable.ensureVisible(
      tile,
      alignment: 0.5,
      duration: FocusableTile.scrollDuration,
      curve: Curves.easeOut,
    );
  }

  /// Above every tile of the board, so a lost remote can be put back on
  /// one of them ([_refocusAfterRemoval]). Not focusable itself.
  final FocusNode _boardFocus = FocusNode(
    debugLabel: 'board',
    canRequestFocus: false,
    skipTraversal: true,
  );

  /// A Continue-watching tile the remote was on has just been taken off
  /// the row: its id, and where it was on screen. Null otherwise.
  ({String id, Rect at})? _removed;

  Future<void> _continueWatchingLongPress(LibraryItemView item) async {
    final focused = FocusManager.instance.primaryFocus;
    final at = _boardFocus.hasFocus ? focused?.rect : null;
    final removed = await showContinueWatchingActions(context, _client, item);
    if (!removed || at == null || !mounted) return;
    _removed = (id: item.id, at: at);
    _onContinueWatchingChanged();
  }

  /// The For you tile's long press: "Not interested", asked first. It marks the
  /// title dismissed, which is kept on the device and synced like a face, and
  /// takes it off the row at once.
  Future<void> _forYouLongPress(ForYouTitle title) async {
    final focused = FocusManager.instance.primaryFocus;
    final at = _boardFocus.hasFocus ? focused?.rect : null;
    final choice = await showModalBottomSheet<Object>(
      context: context,
      // As tall as it needs: by default a sheet stops at nine-sixteenths of
      // the screen, and on a television that cut the last reason in half
      // under the actions, where the remote took it for the stop above them.
      isScrollControlled: true,
      builder: (_) => _NotInterestedSheet(title: title),
    );
    final prefs = _prefs;
    if (!mounted || prefs == null) return;
    switch (choice) {
      case _ForYouChoice.notInterested:
        await markFace(context, prefs, title.item.id, Face.dismissed);
      case _OpenSource(:final source):
        _openDetails(source.type, source.id);
        return;
      case _ForYouChoice.addToLibrary:
        // The bookmark's own action: a saved title, synced to the account,
        // which the row leaves out and counts as a saved source.
        unawaited(_client?.dispatch(CoreActions.addToLibrary(title.item.json)));
        _forYou?.hide(title.item.id);
      case _ForYouChoice.markWatched:
        // Seen elsewhere: watched as a finished film is, in the engine's own
        // library state, which also makes it a source of the row.
        unawaited(
          _client?.dispatch(CoreActions.metaItemMarkAsWatched(title.item.json)),
        );
        _forYou?.hide(title.item.id);
      default:
        return;
    }
    if (at == null || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _refocusAfterRemoval(at),
    );
  }

  /// Once the row no longer has the title the remote was on, the remote
  /// goes to the tile nearest where it was.
  void _onContinueWatchingChanged() {
    _tellForYou();
    final removed = _removed;
    if (removed == null ||
        _continueWatchingState.items.any((item) => item.id == removed.id)) {
      return;
    }
    _removed = null;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _refocusAfterRemoval(removed.at),
    );
  }

  /// Puts the remote on the board's tile nearest [at], if it was left on
  /// nothing.
  ///
  /// A strip's tiles are not keyed, so a tile taken out of the middle of the
  /// row hands its place, and the remote with it, to the one after it, and
  /// nothing needs doing. The last tile of a row has no one after it, and the
  /// row's only tile takes the row with it. In those two cases the remote would
  /// be left on the tab's bare scope, with no ring anywhere. Nearest is the
  /// tile before it in the row, or, with the row gone, the tile of the row that
  /// moved up into its place.
  void _refocusAfterRemoval(Rect at) {
    if (!mounted || _boardFocus.hasFocus) return;
    FocusNode? nearest;
    var best = double.infinity;
    for (final node in _boardFocus.traversalDescendants) {
      if (!node.canRequestFocus || node.context == null) continue;
      final distance = (node.rect.center - at.center).distance;
      if (distance < best) {
        best = distance;
        nearest = node;
      }
    }
    nearest?.requestFocus();
  }

  @override
  Widget build(BuildContext context) => _body(_RowLayout.of(context));

  Widget _body(_RowLayout layout) => ListenableBuilder(
    listenable: Listenable.merge([_board!, _continueWatching!, _ctx, _forYou]),
    builder: (context, _) {
      if (_board!.value == null) {
        return const Center(child: CircularProgressIndicator());
      }
      final board = _boardState;
      final rows = _rows(board, _continueWatchingState);
      final failures = _failures(board);
      if (rows.isEmpty && failures.isEmpty) {
        if (!board.isLoaded || board.isLoading) {
          return const Center(child: CircularProgressIndicator());
        }
        return widget.empty ?? const _EmptyBoard();
      }
      final isTv = DeviceScope.isTv(context);
      // A row is keyed by which row it is, and found again by that key. A
      // row that appears above the others (Continue watching, after a film
      // is first played) then moves them down as they are, each with its
      // own sideways scroll and the remote still on its tile. Unkeyed, the
      // widgets that drew row n drew row n - 1 instead.
      final places = {
        for (final (index, row) in rows.indexed) ValueKey(row.id): index,
      };
      _shown = [for (final row in rows) row.id];
      _RowWalk walk(int index) => _RowWalk(
        id: rows[index].id,
        level: index,
        memory: _rowMemory,
        strips: _strips,
      );
      final rowsView = CustomScrollView(
        key: const Key('board-rows'),
        controller: _scroll,
        // On a television a row's strip is wider than the board, out to
        // the edge of the screen ([_WiderBy]), so this does not clip: the
        // board's clip is [_BleedRight], round all of it.
        clipBehavior: isTv ? Clip.none : Clip.hardEdge,
        slivers: [
          // Every row has the same extent, which is what lets the
          // requested range be read off the scroll offset alone.
          SliverFixedExtentList.builder(
            itemExtent: layout.extent,
            itemCount: rows.length,
            findChildIndexCallback: (key) => places[key],
            itemBuilder: (context, index) => switch (rows[index]) {
              _ContinueWatchingRow(:final items) => _ContinueWatchingRowView(
                key: ValueKey(rows[index].id),
                walk: walk(index),
                items: items,
                layout: layout,
                isFirstRow: widget.defaultFocus && index == 0,
                onOpen: (item) => _openDetails(
                  item.type,
                  item.id,
                  videoId: item.videoId,
                  openedFrom: DetailsOpenedFrom.continueWatching,
                ),
                onLongPress: (item) =>
                    unawaited(_continueWatchingLongPress(item)),
              ),
              _ForYouRow(:final titles) => _ForYouRowView(
                key: ValueKey(rows[index].id),
                walk: walk(index),
                titles: titles,
                layout: layout,
                isFirstRow: widget.defaultFocus && index == 0,
                onOpen: (title) => _openDetails(title.item.type, title.item.id),
                onLongPress: (title) => unawaited(_forYouLongPress(title)),
              ),
              _CatalogRow(:final row) => _CatalogRowView(
                key: ValueKey(rows[index].id),
                walk: walk(index),
                row: row,
                layout: layout,
                isFirstRow: widget.defaultFocus && index == 0,
                onOpen: (item) => _openDetails(item.type, item.id),
                onSeeAll: () => widget.onSeeAll(row),
              ),
            },
          ),
          // What the rows above do not account for, once, at the end:
          // a catalog that simply vanished is a bug report nobody can
          // write, and the board is where the loss is noticed.
          if (failures.isNotEmpty)
            SliverToBoxAdapter(
              child: FailedAddonsSection(
                failures: failures,
                summaryLabel: CatalogRows.failedCatalogsLabel(
                  board.failedRows.length,
                ),
                collapseSingle: true,
                locked: _profile?.addonsLocked ?? false,
                onCheck: (failure) =>
                    openAddonDetails(context, failure.transportUrl),
                onUninstall: (failure) =>
                    confirmAndUninstallAddon(context, _client, failure.addon!),
              ),
            ),
          const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
        ],
      );
      final focusable = Focus(
        focusNode: _boardFocus,
        child: PageStorage(bucket: _strips, child: rowsView),
      );
      // Up and down between the rows go by the ladder: the next row on the
      // board ([_RowWalk]). Up from the first row is the screen's to answer
      // ([CatalogRows.onUpFromTop]), and otherwise left to directional
      // focus, which finds the control nearest above it.
      return isTv
          ? _BleedRight(
              child: TvLadder(
                controller: _ladder,
                pastTheEnds: ({required bool up}) =>
                    up && (widget.onUpFromTop?.call() ?? false),
                child: focusable,
              ),
            )
          : focusable;
    },
  );
}

/// One row of [PosterRows]: a heading over posters.
@immutable
class PosterRow {
  const PosterRow({
    required this.title,
    required this.items,
    this.subtitle,
    this.posterShape = 'poster',
    this.details,
    this.notes,
  });

  final String title;
  final String? subtitle;
  final List<MetaItemPreview> items;

  /// A line to draw under an item's name, by the item's id
  /// ([PosterTile.detail]): on a person's page, the year of the title. A
  /// row that has these is a line taller, so its posters stay the height
  /// they are everywhere else.
  final Map<String, String>? details;

  /// Words to draw under that line, by the item's id ([PosterTile.note]):
  /// on a person's page, what they did on the title. A row that has these
  /// is taller by the lines its longest takes, up to
  /// [PosterRows.mostNoteLines]. A row with none has no room for any: a
  /// director's row under "Director" has nothing more to say, and a gap
  /// where the words would be looked like words that had not loaded.
  final Map<String, String>? notes;

  /// The `posterShape` the row's catalog declares, which sets the tiles'
  /// width ([PosterImage.aspectRatioFor]).
  final String posterShape;
}

/// Rows of posters in Discover's geometry, for a screen whose rows are already
/// in hand rather than planned and fetched as the board's are: Search's hits,
/// on a television. The geometry is the same extent, heading, tiles and focus
/// room, and on a television the same run into the band at the right.
///
/// [before] and [after] are slivers drawn above and below the rows, in the
/// same scroll. On a television they are inside the rows' [TvLadder], so a
/// [TvLadderRow] in [before] at [aboveTheRows] is a rung over the first
/// row: a person's page stands its header there.
class PosterRows extends StatefulWidget {
  const PosterRows({
    super.key,
    required this.rows,
    required this.onOpen,
    this.before = const [],
    this.after = const [],
    this.subject,
    this.ladder,
    this.namesWhilePending = false,
    this.roomy = false,
  });

  /// Posters the size a wide window's are, in a narrow one too
  /// ([CatalogRows.roomyExtent]).
  ///
  /// A phone's row is sized to show five posters across, each as wide as
  /// eight letters. That is a poster to recognise a title by, and no room
  /// for words under it: a person's page, where what they did on each
  /// title is under its poster, asks for this.
  final bool roomy;

  /// The most lines a row keeps for [PosterRow.notes]: three on a
  /// television, whose one poster size holds a dozen letters a line, and
  /// two elsewhere.
  static int mostNoteLines(BuildContext context) =>
      DeviceScope.isTv(context) ? 3 : 2;

  final List<PosterRow> rows;
  final ValueChanged<MetaItemPreview> onOpen;
  final List<Widget> before;
  final List<Widget> after;

  /// [PosterTile.nameWhilePending], for every tile.
  final bool namesWhilePending;

  /// A level for a [TvLadderRow] in [before]: over every row, whose levels
  /// are their places from zero.
  static const int aboveTheRows = -1;

  /// What the rows are rows of: Search's query. Rows of another subject
  /// remember nothing of the last one's.
  ///
  /// A row is told from the others by its heading, and two queries are
  /// answered under the same headings. Without this, the poster the remote
  /// was left on in one query's row was looked for in the next query's, and
  /// found whenever both had it: the remote went to the middle of a row the
  /// viewer had not been in.
  final Object? subject;

  /// As [CatalogRows.ladder].
  final TvLadderController? ladder;

  /// What each of [rows] is told from the others by, in order: its title
  /// and subtitle, and how many rows above it have the same two.
  ///
  /// Not its place: rows arrive as their addons answer, and one that
  /// arrives above another moves it down. The count is what keeps two rows
  /// with one heading apart (two addons can both answer "Movies"). Such a
  /// pair cannot be told apart if the upper one arrives second, and then
  /// each is taken for the other.
  static List<String> idsOf(List<PosterRow> rows) {
    final seen = <String, int>{};
    return [
      for (final row in rows)
        () {
          final heading = jsonEncode([row.title, row.subtitle]);
          final above = seen.update(heading, (n) => n + 1, ifAbsent: () => 0);
          return jsonEncode([row.title, row.subtitle, above]);
        }(),
    ];
  }

  @override
  State<PosterRows> createState() => _PosterRowsState();
}

class _PosterRowsState extends State<PosterRows> {
  /// The item the remote was last on in each row ([_RowWalk.memory]).
  final Map<String, String> _rowMemory = {};

  final TvLadderController _ownLadder = TvLadderController();

  /// The rows' walk: a row's level on it is its place in [PosterRows.rows].
  TvLadderController get _ladder => widget.ladder ?? _ownLadder;

  late List<String> _ids = PosterRows.idsOf(widget.rows);

  /// As [_CatalogRowsState._strips]: another subject's rows get another.
  PageStorageBucket _strips = PageStorageBucket();

  /// How many lines each row keeps for its notes, by the row's id, with
  /// what that was measured from: the page is built again far more often
  /// than its words change.
  final Map<String, _NoteRoom> _noteRooms = {};

  /// [PosterTile.noteLinesFor] for [row], measured once for the same
  /// words at the same width and text size.
  int _noteLinesOf(BuildContext context, String id, PosterRow row, double w) {
    final notes = row.notes;
    if (notes == null || notes.isEmpty) return 0;
    final most = PosterRows.mostNoteLines(context);
    final scaler = MediaQuery.textScalerOf(context);
    final had = _noteRooms[id];
    if (had != null &&
        had.width == w &&
        had.most == most &&
        had.scaler == scaler &&
        mapEquals(had.notes, notes)) {
      return had.lines;
    }
    final lines = PosterTile.noteLinesFor(
      context,
      notes.values,
      tileWidth: w,
      most: most,
    );
    _noteRooms[id] = _NoteRoom(notes, w, most, scaler, lines);
    return lines;
  }

  @override
  void didUpdateWidget(PosterRows oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.subject != widget.subject) {
      _rowMemory.clear();
      _strips = PageStorageBucket();
    }
    final shown = _ids;
    _ids = PosterRows.idsOf(widget.rows);
    if (!DeviceScope.isTv(context)) return;
    // A row arrived above the one the remote is on, or left: that row has
    // moved by a row's height, and is brought back to where landing on it
    // put it ([_CatalogRowsState._rowsChanging]).
    final focused = FocusManager.instance.primaryFocus;
    final at = focused == null ? null : _ladder.locate(focused)?.level;
    // A rung over the rows ([PosterRows.aboveTheRows]) is no row of these.
    if (at == null || at < 0 || at >= shown.length) return;
    final place = _ids.indexOf(shown[at]);
    if (place < 0 || place == at) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final focused = FocusManager.instance.primaryFocus;
      final tile = focused?.context;
      if (focused == null || tile == null) return;
      if (_ladder.locate(focused) == null) return;
      Scrollable.ensureVisible(
        tile,
        alignment: 0.5,
        duration: FocusableTile.scrollDuration,
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final rows = widget.rows;
    final ids = _ids;
    // Keyed and found again by which row it is, as the board's rows are:
    // a row that arrives above the others moves them down as they are,
    // each with its own sideways scroll and the remote still on its tile.
    final places = {for (final (index, id) in ids.indexed) ValueKey(id): index};
    final layout = _RowLayout.of(context, roomy: widget.roomy);
    final isTv = DeviceScope.isTv(context);
    final view = _rowsView(context, isTv, layout, rows, ids, places);
    // As the board: up and down between the rows go by the ladder.
    return isTv
        ? _BleedRight(
            child: TvLadder(controller: _ladder, child: view),
          )
        : view;
  }

  Widget _rowsView(
    BuildContext context,
    bool isTv,
    _RowLayout layout,
    List<PosterRow> rows,
    List<String> ids,
    Map<ValueKey<String>, int> places,
  ) {
    // Lines under the names are height a row gains, not height off its
    // posters: the strip is whatever the row's extent leaves it. Each row
    // by its own words, so the rows are not all one height.
    final noteLines = [
      for (final (index, row) in rows.indexed)
        _noteLinesOf(
          context,
          ids[index],
          row,
          layout.tileWidthFor(row.posterShape),
        ),
    ];
    _noteRooms.removeWhere((id, _) => !ids.contains(id));
    double extentOf(int index) =>
        layout.extent +
        (rows[index].details != null ? PosterTile.detailHeightOf(context) : 0) +
        PosterTile.noteHeightOf(context, noteLines[index]);
    final view = CustomScrollView(
      // As the board's: the strips reach the band, and [_BleedRight] is
      // the clip.
      clipBehavior: isTv ? Clip.none : Clip.hardEdge,
      slivers: [
        ...widget.before,
        SliverVariedExtentList.builder(
          itemExtentBuilder: (index, _) =>
              index < rows.length ? extentOf(index) : null,
          itemCount: rows.length,
          findChildIndexCallback: (key) => places[key],
          itemBuilder: (context, index) {
            final row = rows[index];
            final tileWidth = layout.tileWidthFor(row.posterShape);
            return Column(
              key: ValueKey(ids[index]),
              children: [
                _RowHeader(
                  title: row.title,
                  subtitle: row.subtitle,
                  height: layout.headerHeight,
                  inline: layout.inlineHeader,
                ),
                Expanded(
                  child: _HorizontalStrip(
                    padding: layout.stripPadding,
                    walk: _RowWalk(
                      id: ids[index],
                      level: index,
                      memory: _rowMemory,
                      strips: _strips,
                    ),
                    idOf: (index) => row.items[index].id,
                    widthOf: (_) => tileWidth,
                    itemCount: row.items.length,
                    itemBuilder: (context, at) {
                      final item = row.items[at];
                      return SizedBox(
                        width: tileWidth,
                        child: PosterTile(
                          item: item,
                          onTap: () => widget.onOpen(item),
                          detail: row.details?[item.id],
                          detailLine: row.details != null,
                          note: row.notes?[item.id],
                          noteLines: noteLines[index],
                          nameWhilePending: widget.namesWhilePending,
                        ),
                      );
                    },
                  ),
                ),
                SizedBox(height: layout.bottomPadding),
              ],
            );
          },
        ),
        ...widget.after,
        const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
      ],
    );
    return PageStorage(bucket: _strips, child: view);
  }
}

/// What a row's room for notes was measured from, and what it came to
/// ([_PosterRowsState._noteLinesOf]).
final class _NoteRoom {
  const _NoteRoom(this.notes, this.width, this.most, this.scaler, this.lines);

  final Map<String, String> notes;
  final double width;
  final int most;
  final TextScaler scaler;
  final int lines;
}

/// [child] clipped to its own box, except at the right, where it may paint
/// on to the edge of the screen: through the television's overscan band,
/// which the shell keeps clear of every control but which a row of posters
/// runs on under, the way it would off the edge of any TV screen.
///
/// A row's strip is [widthIn] wider than the board for that ([_WiderBy]),
/// and as much longer at its end, so a poster the band crops loses some
/// picture and nothing else: a focused tile is scrolled to the middle of
/// the strip ([FocusableTile]), and the last one in a row, which cannot be,
/// still stops short of the band.
class _BleedRight extends StatelessWidget {
  const _BleedRight({required this.child});

  final Widget child;

  /// How far the board's right edge is from the screen's: the band,
  /// [TvDensity.overscan] of the screen. The board reaches the shell's
  /// safe area on that side, and the shell is all that keeps out of it.
  static double widthIn(BuildContext context) =>
      TvDensity.overscanPadding(MediaQuery.sizeOf(context)).right;

  @override
  Widget build(BuildContext context) =>
      ClipRect(clipper: _RightBleedClipper(widthIn(context)), child: child);
}

/// [child] laid out [extra] wider than the box it is given, out past the
/// box's right edge: the strip a row scrolls in, reaching the edge of the
/// screen ([_BleedRight]).
class _WiderBy extends StatelessWidget {
  const _WiderBy(this.extra, {required this.child});

  final double extra;
  final Widget child;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) => OverflowBox(
      alignment: AlignmentDirectional.centerStart,
      minWidth: constraints.maxWidth + extra,
      maxWidth: constraints.maxWidth + extra,
      child: child,
    ),
  );
}

class _RightBleedClipper extends CustomClipper<Rect> {
  const _RightBleedClipper(this.bleed);

  final double bleed;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, 0, size.width + bleed, size.height);

  @override
  bool shouldReclip(_RightBleedClipper oldClipper) => oldClipper.bleed != bleed;
}

sealed class _BoardRow {
  const _BoardRow();

  /// Which row this is ([_RowWalk.id]): its key in the list, and what the
  /// remote's place in it is remembered under. Unique on a board.
  String get id;
}

final class _ContinueWatchingRow extends _BoardRow {
  const _ContinueWatchingRow(this.items);

  /// The row's items: every one, or only those of the type being shown.
  final List<LibraryItemView> items;

  @override
  String get id => 'continue-watching';
}

final class _ForYouRow extends _BoardRow {
  const _ForYouRow(this.titles);

  /// What the row shows: of every type, or only of the type being shown.
  final List<ForYouTitle> titles;

  @override
  String get id => 'for-you';
}

final class _CatalogRow extends _BoardRow {
  const _CatalogRow(this.row);

  final CatalogRow row;

  /// The catalog it asks, and its place in the plan. The place alone would
  /// name another catalog once another type is planned. The catalog alone
  /// is not promised to be on a board only once.
  @override
  String get id {
    final request = row.firstRequest;
    return 'catalog/${row.index}/${request.base}/'
        '${request.path.type}/${request.path.id}';
  }
}

/// Shared geometry of one row: a header, then a horizontal strip whose tile
/// width follows from the strip height and the poster shape.
class _RowLayout {
  const _RowLayout(
    this.baseExtent, {
    this.textFactor = 1,
    this.focusSlack = 0,
    this.inlineHeader = false,
  });

  /// The row's height at text scale 1: what [CatalogRows.rowExtentFor]
  /// picked for this window.
  final double baseExtent;

  /// [TvDensity.textFactorOf], never below 1. The header and the caption are
  /// text in boxes of a fixed height, so both boxes grow with it, and so does
  /// the row, rather than the strip between them shrinking.
  ///
  /// Never below 1: the boxes are an exact fit at scale 1 (52 dp of header is
  /// 12 of padding around 40 of title and subtitle), and the padding is fixed.
  /// So shrinking the box for a smaller system font overflows the text out of
  /// it. Android's "Small" is 0.85, and a GTK text-scaling-factor goes under 1
  /// too. A small font just leaves the row roomy.
  final double textFactor;

  /// Room kept above and below the tiles in a strip, out of the strip's own
  /// height, for a focused tile to grow into.
  ///
  /// A strip clips to its own bounds and lays a tile out to exactly the
  /// viewport's height, so without this room the zoom a focused tile wears
  /// ([FocusHighlight.focusedScale]) and the shadow it casts would be cut
  /// off at both edges, reading as a crop rather than the lift it is meant
  /// to be. Only a television zooms anything, so only a television spends
  /// poster height on the room.
  final double focusSlack;

  /// On a television the header is one line, the catalog's subtitle after its
  /// title rather than under it, and the rows have no gap of their own between
  /// them (the strip's [focusSlack] and the header's padding are gap enough). A
  /// television's rows share the screen two at a time, and these are height off
  /// the poster.
  final bool inlineHeader;

  /// The row geometry [context] is in.
  static _RowLayout of(BuildContext context, {bool roomy = false}) {
    final isTv = DeviceScope.isTv(context);
    return _RowLayout(
      roomy && !isTv
          ? CatalogRows.roomyExtent
          : CatalogRows.rowExtentFor(
              MediaQuery.sizeOf(context).width,
              isTv: isTv,
            ),
      textFactor: math.max(1, TvDensity.textFactorOf(context)),
      focusSlack: isTv ? focusRoom : 0,
      inlineHeader: isTv,
    );
  }

  static const double tallHeaderHeight = 52;

  /// [tallHeaderHeight] for a header of one line ([inlineHeader]): 2 of
  /// padding above the 24 of a title, and none below, where the strip's
  /// [focusSlack] is the gap down to the posters.
  static const double inlineHeaderHeight = 26;

  static const double rowGap = 8;

  /// A television's row at text scale 1: a [PosterTile.tvImageHeight] poster
  /// plus everything round it (the one-line header, the room a focused tile
  /// grows into above and below, and the caption's box and inset).
  static const double tvBaseExtent =
      inlineHeaderHeight +
      focusRoom * 2 +
      PosterTile.captionInset +
      PosterTile.tvCaptionHeight +
      PosterTile.tvImageHeight;
  static const double stripSidePadding = 16;
  static const double tileSpacing = 12;

  /// [focusSlack] on a television: the zoom (five percent of a 172 tile,
  /// split between the two edges, is 4.3) and a little of the shadow under
  /// a focused tile. It is also the whole gap between a row's heading and
  /// its posters, and, with the heading's own 2, between one row's tiles
  /// and the next row's heading.
  static const double focusRoom = 6;

  /// What a strip insets its tiles by: the side margin, and [focusSlack]
  /// above and below.
  EdgeInsets get stripPadding =>
      EdgeInsets.symmetric(horizontal: stripSidePadding, vertical: focusSlack);

  /// What the list scrolls by: [baseExtent] plus exactly the room the two text
  /// boxes gained. The poster between them therefore keeps the same height at
  /// every text scale, instead of being squeezed. Without this, the height goes
  /// negative past a 2.1x text scale, which is a `NOT NORMALIZED` constraints
  /// failure, not just a cramped layout.
  double get extent =>
      baseExtent + (baseHeaderHeight + captionHeight) * (textFactor - 1);

  /// The caption's box at text scale 1: a television's is one line.
  double get captionHeight =>
      inlineHeader ? PosterTile.tvCaptionHeight : PosterTile.captionHeight;

  double get baseHeaderHeight =>
      inlineHeader ? inlineHeaderHeight : tallHeaderHeight;

  double get bottomPadding => inlineHeader ? 0 : rowGap;

  double get headerHeight => baseHeaderHeight * textFactor;

  double get stripHeight => extent - headerHeight - bottomPadding;

  /// The poster's box: the strip less the room a focused tile grows into,
  /// the caption's own box, and the inset that keeps the ring off the
  /// words ([PosterTile.captionInset], which is a constant and so is not
  /// scaled with the text the way the caption box is).
  double get imageHeight =>
      stripHeight -
      focusSlack * 2 -
      PosterTile.captionInset -
      captionHeight * textFactor;

  double tileWidthFor(String posterShape) =>
      (imageHeight * PosterImage.aspectRatioFor(posterShape)).roundToDouble();
}

class _RowHeader extends StatelessWidget {
  const _RowHeader({
    required this.title,
    required this.height,
    this.subtitle,
    this.inline = false,
  });

  final String title;

  /// [_RowLayout.headerHeight]: the row's geometry decides it, since what
  /// is left over is the strip.
  final double height;

  final String? subtitle;

  /// [_RowLayout.inlineHeader]: the subtitle on the title's line.
  final bool inline;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subtitle = this.subtitle;
    final hasSubtitle = subtitle != null && subtitle.isNotEmpty;
    final subtitleStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return SizedBox(
      height: height,
      child: Padding(
        padding: inline
            ? const EdgeInsets.fromLTRB(16, 2, 16, 0)
            : const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: inline
            ? Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text.rich(
                  TextSpan(
                    text: title,
                    style: theme.textTheme.titleMedium,
                    children: [
                      if (hasSubtitle)
                        TextSpan(text: '   $subtitle', style: subtitleStyle),
                    ],
                  ),
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                ),
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium,
                  ),
                  if (hasSubtitle)
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: subtitleStyle,
                    ),
                ],
              ),
      ),
    );
  }
}

class _ContinueWatchingRowView extends StatelessWidget {
  const _ContinueWatchingRowView({
    super.key,
    required this.walk,
    required this.items,
    required this.layout,
    required this.isFirstRow,
    required this.onOpen,
    required this.onLongPress,
  });

  final _RowWalk walk;
  final List<LibraryItemView> items;
  final _RowLayout layout;

  /// The row's first tile is where TV focus starts on a fresh Board.
  final bool isFirstRow;

  final ValueChanged<LibraryItemView> onOpen;

  /// The long-press menu ([showContinueWatchingActions]): a title never
  /// added to the library has no other way off this row (today's
  /// workaround was add to library, Rewind, remove from library).
  final ValueChanged<LibraryItemView> onLongPress;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _RowHeader(
          title: 'Continue watching',
          height: layout.headerHeight,
          inline: layout.inlineHeader,
        ),
        Expanded(
          child: _HorizontalStrip(
            padding: layout.stripPadding,
            walk: walk,
            idOf: (index) => items[index].id,
            widthOf: (index) => layout.tileWidthFor(items[index].posterShape),
            itemCount: items.length,
            itemBuilder: (context, index) {
              final item = items[index];
              return SizedBox(
                width: layout.tileWidthFor(item.posterShape),
                child: LibraryItemTile(
                  item: item,
                  onTap: () => onOpen(item),
                  onLongPress: () => onLongPress(item),
                  showWatchedMark: false,
                  memoryId: 'continue-watching/${item.id}',
                  defaultFocus: isFirstRow && index == 0,
                ),
              );
            },
          ),
        ),
        SizedBox(height: layout.bottomPadding),
      ],
    );
  }
}

/// "For you": suggestions from the library's watched-through, saved and liked
/// titles ([ForYouController]). Each tile is the poster and the name, like
/// every other row's. There is no room on a tile for why, so the why is the
/// long press's ([_NotInterestedSheet]), and a screen reader's.
class _ForYouRowView extends StatelessWidget {
  const _ForYouRowView({
    super.key,
    required this.walk,
    required this.titles,
    required this.layout,
    required this.isFirstRow,
    required this.onOpen,
    required this.onLongPress,
  });

  final _RowWalk walk;
  final List<ForYouTitle> titles;
  final _RowLayout layout;
  final bool isFirstRow;
  final ValueChanged<ForYouTitle> onOpen;
  final ValueChanged<ForYouTitle> onLongPress;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      _RowHeader(
        title: CatalogRows.forYouTitle,
        height: layout.headerHeight,
        inline: layout.inlineHeader,
      ),
      Expanded(
        child: _HorizontalStrip(
          padding: layout.stripPadding,
          walk: walk,
          idOf: (index) => titles[index].item.id,
          widthOf: (index) =>
              layout.tileWidthFor(titles[index].item.posterShape),
          itemCount: titles.length,
          itemBuilder: (context, index) {
            final title = titles[index];
            return SizedBox(
              width: layout.tileWidthFor(title.item.posterShape),
              child: _ForYouTile(
                title: title,
                onTap: () => onOpen(title),
                onLongPress: () => onLongPress(title),
                defaultFocus: isFirstRow && index == 0,
              ),
            );
          },
        ),
      ),
      SizedBox(height: layout.bottomPadding),
    ],
  );
}

/// One suggestion: a [PosterTile], with the reason read to a screen reader
/// and drawn nowhere.
class _ForYouTile extends StatelessWidget {
  const _ForYouTile({
    required this.title,
    required this.onTap,
    required this.onLongPress,
    this.defaultFocus = false,
  });

  final ForYouTitle title;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final bool defaultFocus;

  @override
  Widget build(BuildContext context) => FocusableTile(
    onTap: onTap,
    onLongPress: onLongPress,
    memoryId: 'for-you/${title.item.id}',
    defaultFocus: defaultFocus,
    // Inside the tile, so the tile's own press stays what a reader acts on.
    child: Semantics(
      container: true,
      excludeSemantics: true,
      label: '${title.item.name}. ${title.reasonLine}',
      child: _ForYouPoster(item: title.item),
    ),
  );
}

/// A [PosterTile]'s face (the poster and the name, one line on a television and
/// two elsewhere) under the For you row's own [FocusableTile], since
/// [PosterTile] cannot take a long press.
class _ForYouPoster extends StatelessWidget {
  const _ForYouPoster({required this.item});

  final MetaItemPreview item;

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceScope.isTv(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: PosterImage(url: item.poster)),
        SizedBox(height: isTv ? PosterTile.tvCaptionGap : 6),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            PosterTile.captionInset,
            0,
            PosterTile.captionInset,
            PosterTile.captionInset,
          ),
          child: Text(
            item.name,
            maxLines: isTv ? 1 : 2,
            softWrap: !isTv,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}

/// What the For you sheet was left with; null is Cancel, and an
/// [_OpenSource] is one of its source lines.
enum _ForYouChoice { addToLibrary, markWatched, notInterested }

/// A source line of the For you sheet was pressed: open that title.
final class _OpenSource {
  const _OpenSource(this.source);

  final ForYouContribution source;
}

/// The For you long press (a held OK on a television, through the same
/// `RemotePress` path as Continue watching). The sheet shows the title, then
/// every source that suggested it, strongest first, each with what it counted
/// for (`Watched and saved: Heat (×2)`), and the total that ranked it. Each
/// source is a stop that closes the sheet and opens that title's details page.
/// Then come "Add to library" (the bookmark's action), "Mark as watched" for a
/// film (seen elsewhere), "Not interested", and Cancel. A series gets no "Mark
/// as watched": its watched state is which episodes, the details page's to say.
/// A television's remote starts on Cancel, so a key held a moment too long
/// dismisses nothing. All of it is in the row's kept result, so nothing is
/// fetched to draw it.
class _NotInterestedSheet extends StatelessWidget {
  const _NotInterestedSheet({required this.title});

  final ForYouTitle title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodyMedium?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
            child: Text(
              title.item.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium,
            ),
          ),
          // Stops, in reading order between the title and the choices: a
          // press on one closes the sheet and opens that title. The remote
          // still starts on Cancel.
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final source in title.sources)
                    Semantics(
                      label: 'Opens ${source.name}',
                      child: ListTile(
                        dense: true,
                        title: Text(
                          forYouContributionLine(source),
                          style: theme.textTheme.bodyMedium,
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () =>
                            Navigator.of(context).pop(_OpenSource(source)),
                      ),
                    ),
                  if (title.sources.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
                      child: Text(forYouPoints(title.points), style: muted),
                    ),
                ],
              ),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.bookmark_add_outlined),
            title: const Text(CatalogRows.addToLibraryLabel),
            onTap: () => Navigator.of(context).pop(_ForYouChoice.addToLibrary),
          ),
          if (title.item.type == 'movie')
            ListTile(
              leading: const Icon(Icons.done_all_outlined),
              title: const Text(CatalogRows.markWatchedLabel),
              onTap: () => Navigator.of(context).pop(_ForYouChoice.markWatched),
            ),
          ListTile(
            leading: const Icon(Icons.thumb_down_off_alt_outlined),
            title: const Text(CatalogRows.notInterestedLabel),
            onTap: () => Navigator.of(context).pop(_ForYouChoice.notInterested),
          ),
          ListTile(
            autofocus: DeviceScope.isTv(context),
            leading: const Icon(Icons.arrow_back),
            title: const Text('Cancel'),
            onTap: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}

class _CatalogRowView extends StatefulWidget {
  const _CatalogRowView({
    super.key,
    required this.walk,
    required this.row,
    required this.layout,
    required this.isFirstRow,
    required this.onOpen,
    required this.onSeeAll,
  });

  final _RowWalk walk;
  final CatalogRow row;
  final _RowLayout layout;

  /// The row's first tile is where TV focus starts on a fresh Board.
  final bool isFirstRow;

  final ValueChanged<MetaItemPreview> onOpen;
  final VoidCallback onSeeAll;

  /// What the See all tile is remembered as in its row.
  static const String seeAllId = 'see-all';

  @override
  State<_CatalogRowView> createState() => _CatalogRowViewState();
}

class _CatalogRowViewState extends State<_CatalogRowView> {
  /// The stop a row has while its posters are still out
  /// ([_PlaceholderStrip]).
  final FocusNode _waiting = FocusNode(debugLabel: 'row still loading');

  /// Above the row's tiles, to find the first of them when they arrive.
  final FocusNode _tiles = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
    debugLabel: 'catalog row',
  );

  @override
  void didUpdateWidget(_CatalogRowView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The posters arrived under a remote that was waiting on the row: the
    // stop it stood on is gone with the placeholders, and the remote goes
    // to the row's first poster, which is drawn where that stop was.
    if (oldWidget.row.items.isEmpty &&
        widget.row.items.isNotEmpty &&
        _waiting.hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tiles.traversalDescendants.firstOrNull?.requestFocus();
      });
    }
  }

  @override
  void dispose() {
    _waiting.dispose();
    _tiles.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final row = widget.row;
    final layout = widget.layout;
    return Column(
      children: [
        _RowHeader(
          title: row.title,
          subtitle: row.subtitle,
          height: layout.headerHeight,
          inline: layout.inlineHeader,
        ),
        Expanded(
          child: Focus(
            focusNode: _tiles,
            includeSemantics: false,
            child: _content(layout),
          ),
        ),
        SizedBox(height: layout.bottomPadding),
      ],
    );
  }

  Widget _content(_RowLayout layout) {
    final row = widget.row;
    // A row that failed never reaches here: `visibleRows` drops it, and the
    // board accounts for it once at the end instead.
    final items = row.items;
    if (items.isEmpty) {
      // Planned but outside the requested range, or still loading.
      return _PlaceholderStrip(
        tileWidth: layout.tileWidthFor(row.posterShape),
        imageHeight: layout.imageHeight,
        padding: layout.stripPadding,
        level: widget.walk.level,
        stop: _waiting,
        defaultFocus: widget.isFirstRow,
      );
    }
    final shown = math.min(items.length, CatalogRows.maxTilesPerRow);
    final tileWidth = layout.tileWidthFor(row.posterShape);
    return _HorizontalStrip(
      padding: layout.stripPadding,
      walk: widget.walk,
      idOf: (index) =>
          index == shown ? _CatalogRowView.seeAllId : items[index].id,
      widthOf: (_) => tileWidth,
      itemCount: shown + 1,
      itemBuilder: (context, index) {
        if (index == shown) {
          return SizedBox(
            width: tileWidth,
            child: _SeeAllTile(
              onTap: widget.onSeeAll,
              memoryId: 'catalog/${row.index}/see-all',
            ),
          );
        }
        final item = items[index];
        return SizedBox(
          width: tileWidth,
          child: PosterTile(
            item: item,
            onTap: () => widget.onOpen(item),
            memoryId: 'catalog/${row.index}/${item.id}',
            defaultFocus: widget.isFirstRow && index == 0,
          ),
        );
      },
    );
  }
}

/// The trailing tile of a catalog row: opens the whole catalog in Discover.
class _SeeAllTile extends StatelessWidget {
  const _SeeAllTile({required this.onTap, required this.memoryId});

  final VoidCallback onTap;
  final String memoryId;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return FocusableTile(
      onTap: onTap,
      memoryId: memoryId,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: theme.colorScheme.outlineVariant),
              ),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.arrow_forward,
                    color: theme.colorScheme.primary,
                    size: 28,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'See all',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Stands in for a tile's caption, so this box lines up with the
          // posters beside it: the inset below their words is part of it.
          SizedBox(
            height:
                PosterTile.captionHeightOf(context) + PosterTile.captionInset,
          ),
        ],
      ),
    );
  }
}

/// Neutral boxes standing in for tiles that have not arrived.
///
/// **On a television the first box is a stop** ([stop]), and the row is a
/// row of the board's walk like any other. A row with nothing to land on is
/// a hole in the walk: a press down onto it either did nothing or went on to
/// the row after it, two rows from where the remote was. The first box, and
/// not the heading or the whole row, because that is where the row's first
/// poster is drawn when it arrives, and the remote goes to that poster then
/// ([_CatalogRowViewState.didUpdateWidget]). The ring does not move. Select
/// on it does nothing, since there is nothing to open yet.
class _PlaceholderStrip extends StatelessWidget {
  const _PlaceholderStrip({
    required this.tileWidth,
    required this.imageHeight,
    required this.padding,
    required this.level,
    required this.stop,
    required this.defaultFocus,
  });

  final double tileWidth;
  final double imageHeight;

  /// [_RowLayout.stripPadding], as the real strip beside it uses.
  final EdgeInsets padding;

  /// [_RowWalk.level]: the row's place in the walk.
  final int level;

  /// The focus node of the first box, a television's only.
  final FocusNode stop;

  /// Whether the stop takes the remote when nothing else has it, as the
  /// row's first poster would ([CatalogRows.defaultFocus]). The board's
  /// first row is usually still loading when the app starts, and the
  /// remote was on nothing until its posters came.
  final bool defaultFocus;

  static const int count = 6;

  /// What a screen reader says of the stop.
  static const String loadingLabel = 'Loading';

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surfaceContainerHighest;
    final isTv = DeviceScope.isTv(context);
    final bleed = isTv ? _BleedRight.widthIn(context) : 0.0;
    final list = ListView.builder(
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      padding: padding + EdgeInsets.only(right: bleed),
      itemCount: count,
      itemBuilder: (context, index) {
        final box = DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(8),
          ),
        );
        return Padding(
          padding: const EdgeInsets.only(right: _RowLayout.tileSpacing),
          child: Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              width: tileWidth,
              height: imageHeight,
              child: isTv && index == 0
                  ? FocusableTile(
                      focusNode: stop,
                      defaultFocus: defaultFocus,
                      onTap: () {},
                      child: Semantics(label: loadingLabel, child: box),
                    )
                  : box,
            ),
          ),
        );
      },
    );
    if (!isTv) return list;
    return TvLadderRow(
      level: level,
      // One stop: left is the menu, and right stays.
      child: TvRowEnds(leftToRail: true, child: _WiderBy(bleed, child: list)),
    );
  }
}

/// What makes a strip one row of a board the remote walks, on a television.
///
/// Up and down between the rows go by [TvLadder]: the next row in board
/// order, never the nearest poster on the panel. Each row scrolls sideways on
/// its own, so "the poster below this one" depended on how far two unrelated
/// rows happened to be scrolled, and a row of two tiles was skipped altogether
/// from any column past its second.
class _RowWalk {
  const _RowWalk({
    required this.id,
    required this.level,
    required this.memory,
    required this.strips,
  });

  /// Which row this is, the same for as long as the row is the same row: a
  /// row that moves down because another appeared above it keeps its id.
  final String id;

  /// Where the row is in the walk: its place on the board.
  final int level;

  /// The item the remote was last on in each row, by row [id]. The board's,
  /// so it outlives a row scrolled off the panel and built again.
  ///
  /// An item and not a place: a strip builds its tiles lazily and unbuilds
  /// them as it scrolls, so "the third stop" is a different poster from one
  /// moment to the next.
  final Map<String, String> memory;

  /// Where the board keeps how far along each row is scrolled. A new one
  /// is a new set of rows (another type, another query), and a strip that
  /// is still built goes back to its start for it.
  final PageStorageBucket strips;
}

/// A horizontal list of tiles with its own controller so desktop gets a
/// visible scrollbar (touch platforms keep the default fading one).
///
/// A television gets none at all: a thumb is there to be dragged, and a remote
/// has nothing to drag it with. The row scrolls when focus moves off its end,
/// which is the only way it ever scrolls there.
///
/// **On a television the strip is a row of the board's walk** ([_RowWalk]),
/// and owns three things directional focus got wrong:
///
///  * **Its ends.** Right at the last tile stays there. Left at the first
///    goes to the shell's menu, on the tab that is showing ([TvRail]), and
///    stays put on a screen with no menu. Directional focus took the nearest
///    node in that direction instead, which was a poster of another row, a
///    type pill, or whichever menu item was level with the row.
///  * **Where the remote lands when it arrives** ([_arrive]): the tile it
///    was last on in this row. The first time, its first tile.
///  * **What it remembers**: the item, written as focus lands on it.
class _HorizontalStrip extends StatefulWidget {
  const _HorizontalStrip({
    required this.itemCount,
    required this.itemBuilder,
    required this.padding,
    required this.walk,
    required this.idOf,
    required this.widthOf,
  });

  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  /// [_RowLayout.stripPadding]: the side margin, and the room a focused
  /// tile grows into rather than being clipped by the viewport's edge.
  final EdgeInsets padding;

  final _RowWalk walk;

  /// What the item at an index is remembered as: the same for the same item
  /// wherever it sits in the row.
  final String Function(int index) idOf;

  /// How wide the tile at an index is, which is what says where a tile that
  /// is not built would be.
  final double Function(int index) widthOf;

  @override
  State<_HorizontalStrip> createState() => _HorizontalStripState();
}

class _HorizontalStripState extends State<_HorizontalStrip> {
  final ScrollController _controller = ScrollController();

  /// Above the tiles (a television only), for the sideways keys.
  final FocusNode _node = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
    debugLabel: 'strip',
  );

  /// The tiles that are built, by index.
  final Map<int, _StripItemState> _built = {};

  /// The stop the remote is arriving on from another row, when that tile
  /// is already whole on the panel: the strip does not scroll for it
  /// ([TileRowHold]). Null otherwise.
  FocusNode? _arrivingOn;

  /// [TileRowHold.holds], for the tile taking focus now.
  bool _holds() {
    final stop = _arrivingOn;
    _arrivingOn = null;
    return stop != null && stop == FocusManager.instance.primaryFocus;
  }

  /// Puts the remote on [stop] as an arrival from another row.
  void _land(FocusNode stop) {
    _arrivingOn = _isWhole(stop) ? stop : null;
    stop.requestFocus();
  }

  /// Whether all of [stop]'s tile is on the board: inside the strip's box,
  /// which ends where the screen's edge band begins.
  bool _isWhole(FocusNode stop) {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return false;
    final panel = box.localToGlobal(Offset.zero) & box.size;
    final at = stop.rect;
    return at.left >= panel.left - 0.5 && at.right <= panel.right + 0.5;
  }

  @override
  void didUpdateWidget(_HorizontalStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    // The rows are another set of rows now, and this strip is one of them
    // only because it has the same catalog in the same place.
    if (!identical(oldWidget.walk.strips, widget.walk.strips) &&
        _controller.hasClients) {
      _controller.jumpTo(0);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _node.dispose();
    super.dispose();
  }

  /// The focus stop of the tile at [index]; null while it is not built.
  FocusNode? _stopAt(int index) => _built[index]?.stop;

  /// The index of the tile the remote is on; null when it is not in this
  /// strip.
  int? get _focusedIndex {
    for (final MapEntry(key: index, value: item) in _built.entries) {
      if (item.hasFocus) return index;
    }
    return null;
  }

  /// Left at the first tile and right at the last; every other key passes.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final left = key == LogicalKeyboardKey.arrowLeft;
    if (!left && key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final index = _focusedIndex;
    if (index == null) return KeyEventResult.ignored;
    if (left && index == 0) {
      TvRail.maybeOf(context)?.call();
      return KeyEventResult.handled;
    }
    if (!left && index == widget.itemCount - 1) return KeyEventResult.handled;
    return KeyEventResult.ignored;
  }

  /// Takes the remote as it arrives from another row, and says whether it
  /// did ([TvLadderRow.onArrive]).
  ///
  /// The tile it was last on here, when the row still has that item. A tile
  /// that is not built is scrolled to first: the strip unbuilds what it
  /// scrolls away from, and a whole row is unbuilt once it is far enough off
  /// the panel. The remote follows a frame later, when the tile exists.
  ///
  /// Otherwise, and when the row no longer has that item, its first tile.
  /// Never the tile under the column the remote came from: which poster
  /// that is depends on how far the row is scrolled and where the control
  /// above it happens to sit. Down from the search field landed on the
  /// fourth poster of a row nobody had been in.
  bool _arrive({required bool up}) {
    if (widget.itemCount == 0) return false;
    final remembered = widget.walk.memory[widget.walk.id];
    var index = 0;
    if (remembered != null) {
      for (var at = 0; at < widget.itemCount; at++) {
        if (widget.idOf(at) != remembered) continue;
        index = at;
        break;
      }
    }
    final stop = _stopAt(index);
    if (stop != null) {
      _land(stop);
      return true;
    }
    if (!_bring(index)) {
      final first = _firstBuilt();
      if (first == null) return false;
      _land(first);
      return true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final stop = _stopAt(index) ?? _firstBuilt();
      if (stop != null) _land(stop);
    });
    WidgetsBinding.instance.ensureVisualUpdate();
    return true;
  }

  /// The built tile furthest left, for a strip that cannot scroll yet.
  FocusNode? _firstBuilt() {
    for (final index in _built.keys.toList()..sort()) {
      final stop = _stopAt(index);
      if (stop != null) return stop;
    }
    return null;
  }

  /// Scrolls so the tile at [index] is in the middle of the strip, which
  /// builds it. False when the strip is not laid out yet.
  bool _bring(int index) {
    if (!_controller.hasClients) return false;
    final position = _controller.position;
    if (!position.hasViewportDimension) return false;
    final bleed = _BleedRight.widthIn(context);
    var before = widget.padding.left;
    for (var i = 0; i < index; i++) {
      before += widget.widthOf(i) + _RowLayout.tileSpacing;
    }
    var all = before;
    for (var i = index; i < widget.itemCount; i++) {
      all += widget.widthOf(i) + _RowLayout.tileSpacing;
    }
    all += widget.padding.right + bleed;
    final furthest = math.max(0.0, all - position.viewportDimension);
    final middle =
        before + widget.widthOf(index) / 2 - position.viewportDimension / 2;
    position.jumpTo(middle.clamp(0.0, furthest));
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = switch (Theme.of(context).platform) {
      TargetPlatform.linux ||
      TargetPlatform.macOS ||
      TargetPlatform.windows => true,
      _ => false,
    };
    final isTv = DeviceScope.isTv(context);
    final bleed = isTv ? _BleedRight.widthIn(context) : 0.0;
    final list = ListView.builder(
      // How far along it is scrolled is kept under the row's identity, by
      // the board ([_CatalogRowsState._strips]).
      key: PageStorageKey<String>(widget.walk.id),
      controller: _controller,
      scrollDirection: Axis.horizontal,
      padding: widget.padding + EdgeInsets.only(right: bleed),
      itemCount: widget.itemCount,
      itemBuilder: (context, index) {
        final tile = Padding(
          padding: const EdgeInsets.only(right: _RowLayout.tileSpacing),
          child: widget.itemBuilder(context, index),
        );
        if (!isTv) return tile;
        return _StripItem(
          strip: this,
          index: index,
          onFocused: () =>
              widget.walk.memory[widget.walk.id] = widget.idOf(index),
          child: tile,
        );
      },
    );
    if (isTv) {
      return TvLadderRow(
        level: widget.walk.level,
        onArrive: _arrive,
        child: Focus(
          focusNode: _node,
          onKeyEvent: _onKey,
          includeSemantics: false,
          child: TileRowHold(
            holds: _holds,
            child: _WiderBy(bleed, child: list),
          ),
        ),
      );
    }
    return Scrollbar(
      controller: _controller,
      thumbVisibility: isDesktop,
      child: list,
    );
  }
}

/// One built tile of a television's strip: it tells the strip it exists, and
/// says when the remote lands on it.
class _StripItem extends StatefulWidget {
  const _StripItem({
    required this.strip,
    required this.index,
    required this.onFocused,
    required this.child,
  });

  final _HorizontalStripState strip;
  final int index;
  final VoidCallback onFocused;
  final Widget child;

  @override
  State<_StripItem> createState() => _StripItemState();
}

class _StripItemState extends State<_StripItem> {
  final FocusNode _node = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
    debugLabel: 'strip item',
  );

  /// The tile's own focus stop: the one thing in it the remote lands on.
  FocusNode? get stop => _node.traversalDescendants.firstOrNull;

  bool get hasFocus => _node.hasFocus;

  @override
  void initState() {
    super.initState();
    widget.strip._built[widget.index] = this;
  }

  @override
  void didUpdateWidget(_StripItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index == widget.index) return;
    if (widget.strip._built[oldWidget.index] == this) {
      widget.strip._built.remove(oldWidget.index);
    }
    widget.strip._built[widget.index] = this;
  }

  @override
  void dispose() {
    if (widget.strip._built[widget.index] == this) {
      widget.strip._built.remove(widget.index);
    }
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    focusNode: _node,
    includeSemantics: false,
    onFocusChange: (focused) {
      if (focused) widget.onFocused();
    },
    child: widget.child,
  );
}

class _EmptyBoard extends StatelessWidget {
  const _EmptyBoard();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.extension_off_outlined,
              size: 48,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 12),
            Text('No catalogs', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(
              'Install an addon with catalogs to see titles here.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.tonalIcon(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const AddonsScreen()),
              ),
              icon: const Icon(Icons.extension_outlined),
              label: const Text('Browse addons'),
            ),
          ],
        ),
      ),
    );
  }
}
