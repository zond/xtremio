import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/core.dart';
import '../../shell/device_profile.dart';
import '../../shell/tv_density.dart';
import '../../widgets/content_type_label.dart';
import '../../widgets/poster_tile.dart';
import '../../widgets/shared_field_screen.dart';
import '../../widgets/tv_ladder.dart';
import '../../widgets/tv_text_field.dart';
import '../addons/failed_addons.dart';
import '../details/meta_details_screen.dart';
import '../discover/catalog_rows.dart';

/// Searches every installed addon that supports the `search` extra
/// (`search`, a `CatalogsWithExtra` like the board).
///
/// The query is debounced ([debounce]) because every `Load` also pushes the
/// query to the profile's search history. Enter searches at once. A `Load` only
/// plans one catalog per addon, so as soon as the engine reports the planned
/// catalogs for the current query, a `LoadRange` over all of them is
/// dispatched, exactly once per query. Results are one poster grid per catalog
/// that answered, labelled from `catalogLabels`. Catalogs that answered with
/// nothing are skipped. The ones that failed are gathered into one line at the
/// end ([failedAddonsLabel]) rather than dropped: this screen promises results
/// from every addon that supports search, so the ones it could not ask are part
/// of the answer. An empty query unloads the field, as does leaving the screen.
///
/// A television lays it out as Discover: no app bar, the field the top of
/// the screen where Discover has its types, and the results as Discover's
/// rows ([PosterRows]), one per catalog, rather than grids. The field is
/// typed on the platform's own screen ([TvTextField]) or straight into
/// with a hardware keyboard, and both go down the same debounced path as
/// a phone's keystrokes.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.query});

  /// What to search for as the screen opens; null on the tab, which waits
  /// to be typed into.
  ///
  /// A screen given one is pushed over another rather than shown as the
  /// tab: a name on a title's details opens it to find that person's other
  /// titles, and Back returns to the title.
  final String? query;

  /// Pause in typing before the query is sent to the engine.
  static const Duration debounce = Duration(milliseconds: 400);

  /// Name of the extra the engine searches by.
  static const String searchExtra = 'search';

  /// The line under the results for the addons that could not be searched.
  ///
  /// Counts addons where the board counts catalogs: the board's rows are
  /// what the viewer expected to see, whereas here two catalogs of one
  /// addon arrive under headers that read the same, and what was lost is
  /// the source rather than the row.
  static String failedAddonsLabel(int count) => count == 1
      ? '1 addon could not be searched'
      : '$count addons could not be searched';

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  CoreClient? _client;
  CoreFieldNotifier? _search;

  /// `ctx`, for the installed addons: a catalog that failed carries only
  /// the manifest URL it was asked at, and the profile turns that into an
  /// addon with a name that can be checked or uninstalled.
  ///
  /// Subscribed to only once a search has actually failed, by
  /// [_watchProfileForFailures]. That is the same lazy pattern as
  /// `CatalogRows._ctx`: every event on `ctx` costs an FFI serialize and a
  /// decode, not worth paying before there is a name to show.
  CoreFieldNotifier? _ctx;
  final TextEditingController _controller = TextEditingController();
  Timer? _debounce;

  /// The query the engine was last asked to load; null after an unload.
  String? _lastDispatched;

  /// The query whose planned catalogs have been requested with `LoadRange`.
  String? _rangeRequestedFor;

  /// The last results drawn for this screen's query, row by row. A row
  /// the field has no items for yet is drawn from here ([_resultsFor]).
  ///
  /// A search opened over this one (a name on a title's cast) takes the
  /// one `search` field. Back then asks for this screen's query again. The
  /// engine answers that at once with every catalog planned, then loading,
  /// then filled as each addon answers. Drawn as they came, the rows went
  /// to placeholders, and the poster the remote was on went with them, so
  /// the first select after Back pressed nothing. The rows the viewer left
  /// are still the right ones, so each stays until its addon answers
  /// again. Only a row that has settled replaces the one kept here: a
  /// half-loaded answer never replaces a good one.
  CatalogsWithExtraState? _kept;

  /// Whether this screen's route is the one on top. Two of these can be on
  /// the stack over the one `search` field (the tab, a title, a name on
  /// it), so a screen that comes back to the top asks for its own query
  /// again: see [SharedFieldOwnership].
  bool _isCurrent = true;

  /// Whether this screen's route was the one on top when the screen was
  /// first built. Asked once: the field takes focus as it appears only
  /// then, so a tab built again under a title pushed over it does not
  /// raise a keyboard nobody can see the field for.
  bool? _builtOnTop;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _builtOnTop ??= ModalRoute.of(context)?.isCurrent ?? true;
    final client = CoreScope.of(context);
    if (_client != client) {
      _search?.removeListener(_onSearchChanged);
      _search?.dispose();
      _ctx?.dispose();
      _ctx = null;
      _client = client;
      _search = CoreFieldNotifier(client, CoreField.search)
        ..addListener(_onSearchChanged);
      _lastDispatched = null;
      _rangeRequestedFor = null;
      final query = widget.query?.trim();
      if (query != null && query.isNotEmpty) {
        _controller.text = query;
        _load(query);
      }
    }
    // `ModalRoute.of` subscribes to the route's status, so this runs again
    // when a route is pushed over this one and when that route pops.
    final isCurrent = ModalRoute.of(context)?.isCurrent ?? true;
    final query = _lastDispatched;
    if (isCurrent && !_isCurrent && query != null) {
      // The field is this screen's again whatever it holds. The screen
      // that just popped may have searched for the very same words, and is
      // still in the tree for its way out: left as the owner, it would
      // unload this screen's results as it went.
      SharedFieldOwnership.claim(CoreField.search, this);
      final state = _state;
      if (state == null || queryOf(state) != query) {
        _lastDispatched = null;
        _load(query);
      }
    }
    _isCurrent = isCurrent;
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    // Only the screen whose search the field holds unloads it. One popping
    // off above another that has taken the field back leaves it alone.
    SharedFieldOwnership.release(CoreField.search, this, _client);
    _search?.removeListener(_onSearchChanged);
    _search?.dispose();
    _ctx?.dispose();
    super.dispose();
  }

  /// Each read below is one parse per change of its field, however many
  /// times a build asks.
  final _stateParse = ParsedField(CatalogsWithExtraState.fromJson);
  final _profileParse = ParsedField(ProfileState.fromCtx);

  CatalogsWithExtraState? get _state {
    final json = _search?.value;
    return json == null ? null : _stateParse.of(json);
  }

  /// The profile behind `ctx`; null until it is subscribed to and its first
  /// pull comes back.
  ProfileState? get _profile {
    final ctx = _ctx?.value;
    return ctx == null ? null : _profileParse.of(ctx);
  }

  /// New search state may be the first with an addon to name, and may have
  /// the plan the range is waiting for.
  void _onSearchChanged() {
    _watchProfileForFailures();
    _requestRangeIfPlanned();
  }

  /// Starts pulling `ctx` the first time an addon fails to answer, and
  /// keeps it from then on: an addon that is down stays down for the next
  /// query, whose names would otherwise arrive a frame late.
  void _watchProfileForFailures() {
    final client = _client;
    final state = _state;
    if (_ctx != null ||
        client == null ||
        state == null ||
        state.failedRows.isEmpty) {
      return;
    }
    setState(() => _ctx = CoreFieldNotifier(client, CoreField.ctx));
  }

  /// The query a `search` state was loaded for, or null when unloaded.
  static String? queryOf(CatalogsWithExtraState state) => state.isLoaded
      ? state.selectedExtra
            .where((extra) => extra.name == SearchScreen.searchExtra)
            .firstOrNull
            ?.value
      : null;

  void _onTextChanged(String text) {
    _debounce?.cancel();
    final query = text.trim();
    if (query.isEmpty) {
      _clear();
    } else {
      _debounce = Timer(SearchScreen.debounce, () => _submit(query));
    }
    setState(() {});
  }

  /// Enter: no need to wait for the pause.
  void _onSubmitted(String text) {
    _debounce?.cancel();
    final query = text.trim();
    if (query.isEmpty) {
      _clear();
    } else {
      _submit(query);
    }
  }

  void _submit(String query) {
    if (!mounted || query == _lastDispatched) return;
    _load(query);
    setState(() {});
  }

  /// Asks the engine for [query]. Without a rebuild, so it can run from
  /// `didChangeDependencies`.
  void _load(String query) {
    _lastDispatched = query;
    _rangeRequestedFor = null;
    SharedFieldOwnership.claim(CoreField.search, this);
    _client?.dispatch(CoreActions.loadSearch(query));
    // The engine may already hold this query's plan (a repeated search);
    // otherwise the next state will trigger the range.
    _requestRangeIfPlanned();
  }

  void _clear() {
    // Through the ownership, so the field is unloaded here and not a
    // second time when the screen goes.
    if (_lastDispatched != null) {
      SharedFieldOwnership.release(CoreField.search, this, _client);
    }
    _lastDispatched = null;
    _rangeRequestedFor = null;
  }

  void _clearField() {
    _controller.clear();
    _onTextChanged('');
  }

  /// Once the engine has planned the catalogs for the query in flight, ask
  /// for every one of them (search rows are few).
  void _requestRangeIfPlanned() {
    final query = _lastDispatched;
    final state = _state;
    if (query == null ||
        state == null ||
        queryOf(state) != query ||
        _rangeRequestedFor == query ||
        state.rows.isEmpty) {
      return;
    }
    _rangeRequestedFor = query;
    _client?.dispatch(CoreActions.loadSearchRange(0, state.rows.last.index));
  }

  /// What is drawn for [query]: the field's results for it ([live]), with
  /// each row it has no items for yet taken from [_kept] when that holds
  /// the same query; with no [live] results, all of [_kept]; else nothing
  /// yet.
  CatalogsWithExtraState? _resultsFor(
    String? query,
    CatalogsWithExtraState? live,
  ) {
    final kept = _kept;
    final usable = kept != null && query != null && queryOf(kept) == query
        ? kept
        : null;
    if (live == null) return usable;
    if (usable == null) return live;
    // By request, not by index: addons installed, removed or reordered
    // since the kept answer move a catalog to another index.
    final keptRows = {for (final row in usable.rows) row.firstRequest: row};
    return CatalogsWithExtraState(
      selectedType: live.selectedType,
      selectedExtra: live.selectedExtra,
      isLoaded: live.isLoaded,
      rows: [
        for (final row in live.rows)
          if (keptRows[row.firstRequest] case final old? when !_hasSettled(row))
            old
          else
            row,
      ],
    );
  }

  /// Whether the addon has answered for [row]: with items, with nothing,
  /// or with an error. A row planned, or loading its first page, has not.
  static bool _hasSettled(CatalogRow row) =>
      row.items.isNotEmpty || row.error != null;

  /// The walk of a television's rows of results, which the field above
  /// them sends the remote down into.
  final TvLadderController _rowsLadder = TvLadderController();

  /// Down from the field, on a television: the first row of results, on
  /// the poster the remote was left on there, as Discover's band does it
  /// ([TvLadderController.enterFromAbove]). With no rows the press is left
  /// to directional focus.
  KeyEventResult _onFieldKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent ||
        event.logicalKey != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    return _rowsLadder.enterFromAbove()
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  void _openDetails(MetaItemPreview item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MetaDetailsScreen(type: item.type, id: item.id),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([_search!, _ctx]),
      builder: (context, _) {
        final query = _lastDispatched;
        final state = _state;
        // Results are for the query in flight only; anything else the engine
        // holds (a previous query, nothing at all) counts as loading.
        final live = state != null && queryOf(state) == query ? state : null;
        final current = _resultsFor(query, live);
        if (live != null) _kept = current;
        final isLoading =
            query != null &&
            (live == null ||
                live.rows.any((row) => row.isPlanned || row.isLoading));
        final pushed = widget.query != null;
        final field = _SearchField(
          pushed: pushed,
          onTop: _builtOnTop ?? true,
          controller: _controller,
          onChanged: _onTextChanged,
          onSubmitted: _onSubmitted,
          onClear: _clearField,
        );
        final progress = isLoading
            ? const LinearProgressIndicator(minHeight: _progressHeight)
            : const SizedBox(height: _progressHeight);
        final body = query == null
            ? const _SearchHint()
            : current == null
            ? const SizedBox.expand()
            : _Results(
                query: query,
                state: current,
                isLoading: isLoading,
                failures: addonFailuresOf(current.failedRows, _profile),
                locked: _profile?.addonsLocked ?? false,
                rowsLadder: _rowsLadder,
                onOpen: _openDetails,
                onCheck: (failure) =>
                    openAddonDetails(context, failure.transportUrl),
                onUninstall: (failure) =>
                    confirmAndUninstallAddon(context, _client, failure.addon!),
              );
        if (DeviceScope.isTv(context)) {
          // At the edge of the band the shell keeps clear, as Discover's
          // types are, and clear of the status light at the right end of
          // the field's band.
          final screen = Scaffold(
            body: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    12,
                    0,
                    TvDensity.lightRoom,
                    4,
                  ),
                  child: Focus(
                    canRequestFocus: false,
                    skipTraversal: true,
                    includeSemantics: false,
                    onKeyEvent: _onFieldKey,
                    child: field,
                  ),
                ),
                progress,
                Expanded(child: body),
              ],
            ),
          );
          // The shell keeps the tab off the panel's edges. A pushed screen
          // has no shell around it.
          return pushed ? TvSafeArea(child: screen) : screen;
        }
        return Scaffold(
          appBar: AppBar(
            title: field,
            bottom: PreferredSize(
              preferredSize: const Size.fromHeight(_progressHeight),
              child: progress,
            ),
          ),
          body: body,
        );
      },
    );
  }

  static const double _progressHeight = 3;
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.pushed,
    required this.onTop,
    required this.controller,
    required this.onChanged,
    required this.onSubmitted,
    required this.onClear,
  });

  /// Opened for a query rather than shown as the tab.
  final bool pushed;

  /// Whether the screen was on top when it was built: a field under another
  /// route does not take focus as it appears.
  final bool onTop;

  final TextEditingController controller;
  final ValueChanged<String> onChanged;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceScope.isTv(context);
    return TvTextField(
      key: const Key('search-field'),
      controller: controller,
      // A keyboard is right there on a desktop or phone. On a TV taking
      // focus as soon as the tab is selected would pull it off the rail,
      // which no other tab does; the D-pad enters the field instead. (It
      // would not open a keyboard there: on a television only select on
      // the field opens the text-entry screen.)
      //
      // A pushed search is the other way round on a touchscreen. Its
      // words are already in the field, so a keyboard coming up would only
      // cover the results. A desktop has no such keyboard, and a field
      // without focus there is one more press before typing. A
      // television's pushed screen has no rail to start on, and the field
      // is the one stop that is there before the results are.
      autofocus:
          onTop &&
          (isTv ? pushed : (!pushed || !DeviceScope.of(context).hasTouch)),
      textInputAction: TextInputAction.search,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      onClear: onClear,
      typesInPlace: true,
      voice: true,
      decoration: InputDecoration(
        hintText: 'Search',
        // Off the app bar on a television, the field's own box is what
        // says it is one.
        border: isTv ? const OutlineInputBorder() : InputBorder.none,
        prefixIcon: const Icon(Icons.search),
        // As tall as Discover's type pills, the band the shell centres its
        // status light on ([TvDensity.topBandHeight]).
        contentPadding: isTv ? const EdgeInsets.symmetric(vertical: 10) : null,
      ),
    );
  }
}

/// One grid per catalog that returned items, then the account of the addons
/// that could not answer.
///
/// Catalogs with no hits are left out and stay unmentioned. The ones whose
/// addon could not answer ([CatalogRow.hasFailed], via
/// [CatalogsWithExtraState.visibleRows]) are left out too, since a header over
/// "failed to fetch: HTTP 404" is not a search result. They are named at the
/// end, though, because a search that quietly skipped half the addons looks
/// exactly like a title nobody has.
class _Results extends StatelessWidget {
  const _Results({
    required this.query,
    required this.state,
    required this.isLoading,
    required this.failures,
    required this.locked,
    required this.rowsLadder,
    required this.onOpen,
    required this.onCheck,
    required this.onUninstall,
  });

  /// [PosterRows.ladder], a television's.
  final TvLadderController rowsLadder;

  final String query;
  final CatalogsWithExtraState state;
  final bool isLoading;
  final List<AddonFailure> failures;
  final bool locked;
  final ValueChanged<MetaItemPreview> onOpen;
  final ValueChanged<AddonFailure> onCheck;
  final ValueChanged<AddonFailure> onUninstall;

  @override
  Widget build(BuildContext context) {
    // Each row's items once: [CatalogRow.items] flattens the pages on every
    // read, and the grid's builder reads it per tile.
    final sections = [
      for (final row in state.visibleRows)
        if (row.items case final items when items.isNotEmpty) (row, items),
    ];
    if (sections.isEmpty && failures.isEmpty) {
      return isLoading ? const SizedBox.expand() : _NoResults(query: query);
    }
    // Nothing to show and something that failed: saying "no results" here
    // would blame the query for a network or an addon being down, which is
    // the one thing this screen must never do.
    final nothingAnswered = sections.isEmpty && !isLoading
        ? SliverToBoxAdapter(child: _NothingAnswered(query: query))
        : null;
    final failed = failures.isEmpty
        ? null
        : SliverToBoxAdapter(
            child: FailedAddonsSection(
              failures: failures,
              summaryLabel: SearchScreen.failedAddonsLabel(failures.length),
              collapseSingle: true,
              locked: locked,
              onCheck: onCheck,
              onUninstall: onUninstall,
            ),
          );
    if (DeviceScope.isTv(context)) {
      return PosterRows(
        key: const Key('search-results'),
        // The rows forget their posters with the query: the next one's
        // rows have the same headings.
        subject: query,
        ladder: rowsLadder,
        rows: [
          for (final (row, items) in sections)
            PosterRow(
              title: _SectionHeader.titleFor(row),
              items: items,
              posterShape: row.posterShape,
            ),
        ],
        onOpen: onOpen,
        before: [?nothingAnswered],
        after: [?failed],
      );
    }
    return CustomScrollView(
      key: const Key('search-results'),
      slivers: [
        ?nothingAnswered,
        for (final (row, items) in sections) ...[
          SliverToBoxAdapter(child: _SectionHeader(row: row)),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            sliver: SliverGrid.builder(
              gridDelegate: posterGridDelegate,
              itemCount: items.length,
              itemBuilder: (context, index) {
                final item = items[index];
                return PosterTile(item: item, onTap: () => onOpen(item));
              },
            ),
          ),
        ],
        ?failed,
        const SliverPadding(padding: EdgeInsets.only(bottom: 16)),
      ],
    );
  }
}

/// `Movies · Cinemeta`: the content type and the addon that answered.
class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.row});

  final CatalogRow row;

  static String titleFor(CatalogRow row) {
    final label = row.label;
    final type = label?.type ?? row.firstRequest.path.type;
    final addon = row.addonName;
    return [
      if (type.isNotEmpty) contentTypeLabel(type),
      if (addon.isNotEmpty) addon,
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
    child: Text(
      titleFor(row),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: Theme.of(context).textTheme.titleMedium,
    ),
  );
}

class _SearchHint extends StatelessWidget {
  const _SearchHint();

  @override
  Widget build(BuildContext context) => const _CenteredMessage(
    icon: Icons.search,
    title: 'Search movies, series and channels',
    detail: 'Results come from every installed addon that supports search.',
  );
}

class _NoResults extends StatelessWidget {
  const _NoResults({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) => _CenteredMessage(
    icon: Icons.search_off,
    title: 'No results for “$query”',
    detail: 'Try another spelling, or install an addon that covers it.',
  );
}

/// Every addon that had something to say said nothing, and at least one
/// could not be asked at all: what follows is the list of those, so the
/// spelling is never what gets blamed.
class _NothingAnswered extends StatelessWidget {
  const _NothingAnswered({required this.query});

  final String query;

  @override
  Widget build(BuildContext context) => _CenteredMessage(
    icon: Icons.search_off,
    title: 'Nothing came back for “$query”',
    detail: 'The addons that could not answer are listed below.',
  );
}

class _CenteredMessage extends StatelessWidget {
  const _CenteredMessage({
    required this.icon,
    required this.title,
    required this.detail,
  });

  final IconData icon;
  final String title;
  final String detail;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 4),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
