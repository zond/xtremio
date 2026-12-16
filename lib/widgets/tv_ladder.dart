import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../shell/device_profile.dart';
import 'focusable_tile.dart';
import 'remote_press.dart';
import 'tv_row_ends.dart';

/// Vertical navigation on a television, by level rather than by distance.
///
/// Flutter's directional focus takes the nearest node in the direction
/// pressed. "Nearest" is a question about where things happen to be drawn.
/// The rightmost season pill has no episode card below *it*, so a
/// press down leaves the episode row entirely and lands on whatever spans
/// the width further down. Coming back up is worse, because the row that
/// was skipped is skipped again in reverse, and a screen built of rows
/// then has stops the D-pad cannot reach at all.
///
/// So the rows of a screen say what order they are in, and a press up or
/// down moves to the next row that will take it. **Each row remembers the
/// card it was last on** and hands the remote back there, defaulting to
/// its first. Walking away from the third episode and coming back lands on
/// the third episode, which is what a viewer means by going back up.
///
/// **A row can name a home instead** ([TvLadderHome]): the card the remote
/// lands on whenever it arrives, whatever the memory says. It is for the
/// rows whose cards choose on focus (the season pills, the episodes).
/// There the chosen card is the one to come back to, and landing anywhere
/// else would choose that instead: a press down onto the first season
/// pill switches the list to season 1.
///
/// A row that cannot take the remote (one with no cards, a season with no
/// episodes) is passed over. A press nothing can answer is **left
/// alone** rather than swallowed, so directional focus still gets its go.
/// Swallowing it is a dead D-pad, which is the one outcome worse than
/// landing somewhere unexpected.
///
/// **On a row where landing already chooses, select moves on**
/// ([TvLadderRow.advanceOnSelect]). A season pill switches the season when
/// the remote lands on it, an episode loads its streams, a source group
/// opens. By the time select is pressed there is nothing left for it to
/// do, and a press that visibly does nothing reads as broken. On those
/// rows select still does what the card does, and then what down does.
///
/// Levels are numbers rather than positions in a list because the rows
/// they name come and go: a film has no episode row, a title nobody has
/// played has no last-used source. Leave gaps ([TvLadderRow.level]), and a
/// row that is not on screen is simply not registered.
///
/// **A ladder can collapse** ([TvLadderRung]). A screen with every rung
/// open at once is a wall: the details screen's seasons, episodes, two
/// rows of chips, last-used source, and groups and their sources would
/// fill about twice what a 720p television has room for. So each rung can
/// be a header line instead, saying what it is called and what it holds,
/// with one of them open at a time. The screen decides what is open, not
/// this widget: which rung a title is *for* is a question
/// about the title.
class TvLadder extends StatefulWidget {
  const TvLadder({
    super.key,
    this.controller,
    this.pastTheEnds,
    required this.child,
  });

  /// The rows' controller, for a screen that has to ask where the remote
  /// is on its ladder or put it somewhere itself ([TvLadderController.locate],
  /// [TvLadderController.focusStop]). One is made when null.
  final TvLadderController? controller;

  /// What a press up from the topmost row, or down from the lowest, does
  /// instead of nothing: answers whether it moved the remote (or kept it,
  /// on purpose). Null leaves such a press to directional traversal.
  final bool Function({required bool up})? pastTheEnds;

  final Widget child;

  static TvLadderController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_TvLadderScope>()?.controller;

  @override
  State<TvLadder> createState() => _TvLadderState();
}

class _TvLadderState extends State<TvLadder> {
  final TvLadderController _own = TvLadderController();

  @override
  Widget build(BuildContext context) => _TvLadderScope(
    controller: (widget.controller ?? _own).._pastTheEnds = widget.pastTheEnds,
    child: widget.child,
  );
}

class _TvLadderScope extends InheritedWidget {
  const _TvLadderScope({required this.controller, required super.child});

  final TvLadderController controller;

  @override
  bool updateShouldNotify(_TvLadderScope oldWidget) =>
      controller != oldWidget.controller;
}

/// The rows of one screen, in the order the viewer walks them.
class TvLadderController {
  final Map<int, TvLadderRowState> _rows = {};

  /// [TvLadder.pastTheEnds].
  bool Function({required bool up})? _pastTheEnds;

  /// Where the remote was in each row, by level and not by row.
  ///
  /// A row that is on screen keeps this itself. A rung that collapses
  /// takes its rows out of the tree entirely ([TvLadderRung]), so a
  /// disposed row's own memory would not survive it. Kept only there,
  /// walking into the sources and back would land on the season's first
  /// episode, not the one whose sources those were. The
  /// level is the row's identity across that, which is what it already is
  /// for the walk itself. With what the row shows ([TvLadderRow.contents])
  /// for a level that shows one of several lists in turn: each list is a
  /// row of its own to remember.
  final Map<_Memory, int> _remembered = {};

  /// The [TvLadderStopId] of that stop, by level, where it was drawn under
  /// one. A place in a row names whatever stop is there now. A stop that
  /// arrives or leaves while the remote is on another row moves every stop
  /// after it, and the place then names a neighbour. The id finds the stop
  /// itself ([TvLadderRowState.focusRemembered]).
  final Map<_Memory, String> _rememberedIds = {};

  /// The rung header select was pressed on since the last frame was drawn
  /// ([rungSelected]). Null once that frame has been.
  int? _selected;

  /// Select was pressed on the header at [level], and the screen has been
  /// told. What it does about it, a rung opened or shut, is drawn by the
  /// next frame.
  ///
  /// **A press down made before that frame waits for it** ([move]). The
  /// rows an opening rung holds are not rows of this ladder until they are
  /// built. A press that came sooner found nothing below the header, or
  /// the next rung along, and a viewer who pressed select and down in one
  /// motion was left on the header with the rung open under it.
  void rungSelected(int level) {
    _selected = level;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (_selected == level) _selected = null;
    });
    // Whatever select did, there is a frame to forget this after.
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void _register(int level, TvLadderRowState row) => _rows[level] = row;

  void _unregister(int level, TvLadderRowState row) {
    if (_rows[level] == row) _rows.remove(level);
  }

  /// Moves the remote out of [from] to the nearest row above or below that
  /// will take it, and says whether one did.
  ///
  /// Every row in that direction is tried in turn, so an empty one is
  /// stepped over rather than being a hole the walk falls into.
  bool move(int from, {required bool up}) {
    if (!up && _selected == from) {
      _selected = null;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        // Still on the header: nothing else has moved the remote since.
        if (_rows[from]?._node.hasFocus ?? false) move(from, up: false);
      });
      SchedulerBinding.instance.ensureVisualUpdate();
      return true;
    }
    final levels = _rows.keys.toList()..sort();
    final candidates = up
        ? levels.where((level) => level < from).toList().reversed
        : levels.where((level) => level > from);
    for (final level in candidates) {
      if (_rows[level]?.focusRemembered(up: up) ?? false) return true;
    }
    return _pastTheEnds?.call(up: up) ?? false;
  }

  /// Puts the remote on this ladder from above it, and says whether a row
  /// took it: the topmost row that will, by that row's own arrival rule
  /// (the stop it was last on, or [TvLadderRow.onArrive]).
  ///
  /// For a control that sits over the ladder without being a row of it: a
  /// band of filters over a board of rows, a search field over its results.
  /// Left to directional focus, a press down from there took the stop
  /// nearest the control, whatever the row remembered.
  bool enterFromAbove() {
    for (final level in _rows.keys.toList()..sort()) {
      if (_rows[level]?.focusRemembered() ?? false) return true;
    }
    return false;
  }

  /// Puts the remote back on this ladder from below it, and says whether a
  /// row took it: the lowest row, on the stop the remote was last on there.
  /// False when the remote has not been on that row, so the caller can
  /// leave the press to whatever is nearest.
  ///
  /// The other way of [enterFromAbove], for the same control: up from the
  /// board's first row is the filter the viewer last had the remote on, not
  /// the one that happens to be over the poster.
  bool returnFromBelow() {
    final levels = _rows.keys.toList()..sort();
    if (levels.isEmpty) return false;
    final row = _rows[levels.last]!;
    if (!_remembered.containsKey(row._memory)) return false;
    return row.focusRemembered(up: true);
  }

  /// Has the row at [level] remember the stop drawn under [id] as the one
  /// the remote was last on, without moving the remote there: for a screen
  /// that puts the remote back on a row below it, and whose rows above
  /// should lead back the way it was walked. [contents] is the list the
  /// row will be showing ([TvLadderRow.contents]). The row need not be
  /// drawn yet.
  void remember(int level, {required String id, Object? contents}) {
    _rememberedIds[(level, contents)] = id;
  }

  /// Where [node] is on this ladder: the level of the row it is a stop
  /// of, its place in that row's walk, and the [TvLadderStopId] it was
  /// drawn under. Null for a node that is no row's stop, such as the app
  /// bar or a screen pushed over this one.
  ({int level, int index, String? id})? locate(FocusNode node) {
    for (final MapEntry(key: level, value: row) in _rows.entries) {
      final index = row._stops.indexOf(node);
      if (index >= 0) return (level: level, index: index, id: row._idOf(node));
    }
    return null;
  }

  /// Puts the remote on a stop of the row at [level]: the one drawn under
  /// [id] when there is one, else the one at [index], clamped to the
  /// row, or the row's home when it names one ([TvLadderHome]). False when
  /// no row is at [level], it has no stops, or [id] names none of them,
  /// so the caller can wait for the stop to arrive or settle for another.
  bool focusStop(int level, {String? id, int index = 0}) {
    final row = _rows[level];
    if (row == null) return false;
    if (id != null) {
      final at = row._stops.indexWhere((stop) => row._idOf(stop) == id);
      if (at < 0) return false;
      index = at;
    }
    // The place, and the stop at it now. A row with no stops yet keeps the
    // place alone, for when they arrive.
    final stops = row._stops;
    row._remembered = index;
    row._rememberId(
      stops.isEmpty ? null : row._idOf(stops[index.clamp(0, stops.length - 1)]),
    );
    return row.focusRemembered();
  }

  /// Whether [focusStop] would find a stop: a row at [level] with stops,
  /// one of them drawn under [id] when that is given.
  bool hasStop(int level, {String? id}) {
    final row = _rows[level];
    if (row == null) return false;
    final stops = row._stops;
    if (id == null) return stops.isNotEmpty;
    return stops.any((stop) => row._idOf(stop) == id);
  }
}

/// Where a ladder keeps one row's memory: its level, and the list it is
/// showing ([TvLadderRow.contents]).
typedef _Memory = (int level, Object? contents);

/// One row of a [TvLadder]: it remembers where the remote was and answers
/// up and down presses made inside it.
///
/// Off a television this is its child and nothing else.
class TvLadderRow extends StatefulWidget {
  const TvLadderRow({
    super.key,
    required this.level,
    this.contents,
    this.advanceOnSelect = false,
    this.onArrive,
    required this.child,
  });

  /// Moves the remote out of the row enclosing [context], up or down, and
  /// says whether a row took it. For a control that has to ask on the
  /// row's behalf.
  ///
  /// A row answers up and down in its own key handler, which runs after every
  /// handler *deeper* in the tree has declined the press. Some controls install
  /// their own arrow-key shortcuts around themselves; a [MenuAnchor] does, and
  /// keeps them installed while it is shut. Such a control turns the press into
  /// a directional-focus move before the row sees it. The remote then lands
  /// wherever geometry says rather than on the next rung (measured: down from
  /// the library's sort menu skipped the filters row's first chip). Such a
  /// control calls this from a key handler of its own, placed inside the
  /// shortcuts, and returns handled when it answers true. Off a television, or
  /// outside a ladder, it answers false and the press falls through as it
  /// always did.
  static bool moveFrom(BuildContext context, {required bool up}) {
    final row = context.getInheritedWidgetOfExactType<_TvLadderRowScope>()?.row;
    return row?._moveOut(up: up) ?? false;
  }

  /// Where this row sits in the walk, low to high. The screens that use
  /// this leave gaps between them, so a row that only sometimes exists can
  /// be dropped in without renumbering the rest.
  final int level;

  /// Which list the row is showing, for a level that shows one of several
  /// in turn: the streams of whichever group is open. The ladder
  /// remembers each list apart, so a list not walked yet starts on its first stop
  /// and one walked before on the stop it was left on. A stop's place or
  /// even its id says nothing across lists: one stream can be in two
  /// groups, at different places. Null for a row that shows one list.
  final Object? contents;

  /// Whether select, once the card has done what it does, also moves the
  /// remote down a row. For rows whose cards act on focus (see [TvLadder]).
  /// Not for a row whose select is the point: a button, a sort chip, a
  /// source that plays.
  final bool advanceOnSelect;

  /// How this row takes the remote, for a row that cannot leave it to "the
  /// stop it was last on": answers whether it took it. Null is the
  /// ladder's own rule.
  ///
  /// The ladder remembers a place among the row's stops, and a row's stops
  /// are the ones that are built. A row that builds its cards lazily
  /// (Discover's strips) unbuilds them as it scrolls, so the third stop is
  /// a different poster from one moment to the next. Such a row remembers
  /// the card itself, scrolls it back into being if it has to, and lands
  /// on it. The ladder still decides which row is next, and still steps
  /// over a row that answers false.
  final bool Function({required bool up})? onArrive;

  final Widget child;

  @override
  State<TvLadderRow> createState() => TvLadderRowState();
}

class TvLadderRowState extends State<TvLadderRow> {
  final FocusNode _node = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
    debugLabel: 'ladder row',
  );

  TvLadderController? _ladder;

  /// The card the remote was last on, as an index into this row's focus
  /// stops. Kept by the ladder under this row's level, so it survives the
  /// row being taken off the screen and put back ([TvLadderController]).
  /// Zero until the remote has been here, which is what makes arriving at
  /// a row for the first time land on its first card.
  int get _remembered =>
      _ladder == null ? _ownMemory : _ladder!._remembered[_memory] ?? 0;

  set _remembered(int index) {
    _ownMemory = index;
    _ladder?._remembered[_memory] = index;
  }

  /// The same, for a row with no ladder above it to keep it.
  int _ownMemory = 0;

  /// The [TvLadderStopId] of the stop the remote was last on, null when
  /// it was drawn under none. Kept by the ladder under this row's level,
  /// beside the place ([TvLadderController._rememberedIds]).
  String? get _rememberedId =>
      _ladder == null ? _ownId : _ladder!._rememberedIds[_memory];

  /// The same, for a row with no ladder above it to keep it.
  String? _ownId;

  void _rememberId(String? id) {
    _ownId = id;
    if (id == null) {
      _ladder?._rememberedIds.remove(_memory);
    } else {
      _ladder?._rememberedIds[_memory] = id;
    }
  }

  _Memory get _memory => (widget.level, widget.contents);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final ladder = TvLadder.maybeOf(context);
    if (ladder == _ladder) return;
    _ladder?._unregister(widget.level, this);
    _ladder = ladder?.._register(widget.level, this);
  }

  @override
  void didUpdateWidget(TvLadderRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.level == widget.level) return;
    _ladder?._unregister(oldWidget.level, this);
    _ladder?._register(widget.level, this);
  }

  @override
  void dispose() {
    _ladder?._unregister(widget.level, this);
    _node.dispose();
    super.dispose();
  }

  /// This row's focus stops, in the order the D-pad walks them: the order
  /// the widgets are in ([stopsInWidgetOrder]), unless the row says
  /// otherwise.
  ///
  /// A row that knows better declares its order with [FocusTraversalOrder],
  /// the same annotation an [OrderedTraversalPolicy] above those stops
  /// walks Tab by, so the two walks read one declaration rather than
  /// agreeing by luck. All of a row's stops or none of them: an order that
  /// covers half a row is two orders.
  List<FocusNode> get _stops {
    final stops = stopsInWidgetOrder(_node);
    final declared = [for (final stop in stops) _declaredOrder(stop)];
    if (!declared.any((order) => order != null)) return stops;
    assert(
      !declared.any((order) => order == null),
      'a row declares an order for all of its stops or for none of them',
    );
    // Position breaks a tie, which is what makes the sort a stable one:
    // Dart's own is not, and a row whose stops changed places between two
    // reads of this is a row whose memory names a different card each time.
    final walked = [for (var i = 0; i < stops.length; i++) i]
      ..sort((a, b) {
        final byOrder = declared[a]!.compareTo(declared[b]!);
        return byOrder != 0 ? byOrder : a.compareTo(b);
      });
    return [for (final at in walked) stops[at]];
  }

  /// The order [stop] was declared with, null where it was not. Reads the
  /// annotation without depending on it, which is what lets this be asked
  /// from a key handler rather than only while building.
  static FocusOrder? _declaredOrder(FocusNode stop) {
    final context = stop.context;
    return context == null ? null : FocusTraversalOrder.maybeOf(context);
  }

  /// Puts the remote back where it was in this row, or on its first card.
  /// "Where it was" is the stop drawn under the same [TvLadderStopId] when
  /// the row names its stops, wherever that stop is drawn now, and the same
  /// place otherwise or when that stop has gone.
  ///
  /// False when the row has nothing to take it (a season with no episodes,
  /// a group whose sources have not arrived), so the press can be offered
  /// to the row beyond it.
  ///
  /// And brings it on screen, if it is not already. A card built on
  /// [FocusableTile] scrolls itself into view when it takes focus, but a
  /// plain control (the layout and order chips) does not. So a press down
  /// onto a row below the fold moved the remote somewhere the viewer could
  /// not see until the next press scrolled the page. It scrolls only as far
  /// as needed, from the side the remote came from, so a row already on
  /// screen does not move.
  bool focusRemembered({bool up = false}) {
    final arrive = widget.onArrive;
    if (arrive != null) return arrive(up: up);
    final stops = _stops;
    if (stops.isEmpty) return false;
    // The home, else the stop last left by its id, else by its place.
    final id = _rememberedId;
    final stop =
        stops.where(_isHome).firstOrNull ??
        (id == null
            ? null
            : stops.where((stop) => _idOf(stop) == id).firstOrNull) ??
        stops[_remembered.clamp(0, stops.length - 1)];
    stop.requestFocus();
    final target = stop.context;
    if (target != null) {
      Scrollable.ensureVisible(
        target,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        alignmentPolicy: up
            ? ScrollPositionAlignmentPolicy.keepVisibleAtStart
            : ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    }
    return true;
  }

  /// The id [stop] was drawn under ([TvLadderStopId]), inside this row.
  String? _idOf(FocusNode stop) {
    final element = stop.context;
    if (element == null) return null;
    String? id;
    element.visitAncestorElements((ancestor) {
      if (identical(ancestor, context)) return false;
      final widget = ancestor.widget;
      if (widget is TvLadderStopId) {
        id = widget.id;
        return false;
      }
      return true;
    });
    return id;
  }

  /// Whether [stop] sits under a [TvLadderHome] that is on, inside this
  /// row: a marker above the row is some other row's business.
  bool _isHome(FocusNode stop) {
    final element = stop.context;
    if (element == null) return false;
    var home = false;
    element.visitAncestorElements((ancestor) {
      if (identical(ancestor, context)) return false;
      final widget = ancestor.widget;
      if (widget is TvLadderHome) {
        home = widget.isHome;
        return false;
      }
      return true;
    });
    return home;
  }

  void _onFocusChange(bool hasFocus) {
    if (!hasFocus) return;
    final focused = FocusManager.instance.primaryFocus;
    final index = focused == null ? -1 : _stops.indexOf(focused);
    if (index >= 0) {
      _remembered = index;
      _rememberId(_idOf(focused!));
    }
  }

  /// Moves the remote down a row once the frame the card's own action
  /// schedules has been built: an episode chosen by select may put the rows
  /// below on screen, and a move made before them would step past them.
  void _advance() {
    _onFocusChange(true);
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (mounted) _ladder?.move(widget.level, up: false);
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  /// A card built on [RemotePress] takes select for itself, so the press
  /// never reaches [_onKey]; it says it was pressed instead.
  bool _onActivated(RemotePressed notification) {
    _advance();
    return true;
  }

  /// What an up or down press made in this row does: remember where it was
  /// made from, and hand the remote to the next row that will take it. The
  /// focus change on the way out arrives after this.
  bool _moveOut({required bool up}) {
    _onFocusChange(true);
    return _ladder?.move(widget.level, up: up) ?? false;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    // A card that is a plain Flutter control activates through the app's
    // shortcuts, above this row, so the press passes through here first:
    // left alone for the control to act on, and the move follows it.
    if (widget.advanceOnSelect &&
        event is KeyDownEvent &&
        RemotePress.activateKeys.contains(key)) {
      _advance();
      return KeyEventResult.ignored;
    }
    final up = key == LogicalKeyboardKey.arrowUp;
    if (!up && key != LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.ignored;
    }
    return _moveOut(up: up) ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (!DeviceScope.isTv(context)) return widget.child;
    return Focus(
      focusNode: _node,
      onFocusChange: _onFocusChange,
      onKeyEvent: _onKey,
      includeSemantics: false,
      child: _TvLadderRowScope(
        row: this,
        child: widget.advanceOnSelect
            ? NotificationListener<RemotePressed>(
                onNotification: _onActivated,
                child: widget.child,
              )
            : widget.child,
      ),
    );
  }
}

/// Marks the card of a [TvLadderRow] the remote lands on whenever it
/// arrives in the row (see [TvLadder]).
///
/// Wrap every card of such a row and turn [isHome] on for one, rather than
/// wrapping only the one: a marker that moved from card to card would
/// change the tree above the cards and take their focus with it.
class TvLadderHome extends InheritedWidget {
  const TvLadderHome({super.key, required this.isHome, required super.child});

  /// Whether this card is the row's home.
  final bool isHome;

  @override
  bool updateShouldNotify(TvLadderHome oldWidget) => false;
}

/// Names the stop below it within its [TvLadderRow], so a screen can find
/// the same card again when the row is rebuilt in another order or with
/// cards added: a source by its release, a group by its label. A place in
/// the row would name whatever card is there now
/// ([TvLadderController.locate], [TvLadderController.focusStop]).
///
/// Wrap every card of a row the same way, with a null [id] for one that
/// has none, for the reason [TvLadderHome] is: a marker that came and
/// went would change the tree above the cards and take their focus.
class TvLadderStopId extends InheritedWidget {
  const TvLadderStopId({super.key, required this.id, required super.child});

  final String? id;

  @override
  bool updateShouldNotify(TvLadderStopId oldWidget) => false;
}

/// The focus stops under [scope], in the order their widgets are in.
///
/// [FocusNode.traversalDescendants] is the order the nodes were *attached*
/// in, which is not the order of the widgets. A card that keeps its node
/// keeps its place among the nodes when the list it is in changes. So when
/// a row's cards are replaced by a longer list (the cast and crew, when the
/// whole list arrives), the cards that stayed come first, and the new ones
/// after them, wherever they are drawn. The row's "first card" was then
/// whichever of the old cards came first, the fifth card on the panel.
/// A node attached during layout ([LayoutBuilder]) comes after everything
/// built beside it in the same way.
///
/// The widgets are walked in order instead, which is the order a row
/// builds and draws its cards in. A stop whose node belongs to no widget
/// under [scope] goes last, in the order it had.
///
/// The walk does not go into a stop with no nodes under it: a card's own
/// widgets are most of a row's, and there is no stop among them. A row of
/// 150 cards was some 6,300 elements walked, 145 µs a call on a desktop.
List<FocusNode> stopsInWidgetOrder(FocusNode scope) {
  final stops = scope.traversalDescendants.toList();
  final root = scope.context;
  if (stops.length < 2 || root is! Element) return stops;
  final byElement = <Element, FocusNode>{
    for (final stop in stops)
      if (stop.context case final Element element) element: stop,
  };
  final ordered = <FocusNode>[];
  void visit(Element element) {
    if (ordered.length == byElement.length) return;
    final stop = byElement[element];
    if (stop != null) {
      ordered.add(stop);
      if (stop.children.isEmpty) return;
    }
    element.visitChildren(visit);
  }

  root.visitChildren(visit);
  if (ordered.length == stops.length) return ordered;
  final found = ordered.toSet();
  return [...ordered, ...stops.where((stop) => !found.contains(stop))];
}

/// The row a control is in, for [TvLadderRow.moveFrom].
class _TvLadderRowScope extends InheritedWidget {
  const _TvLadderRowScope({required this.row, required super.child});
  final TvLadderRowState row;
  @override
  bool updateShouldNotify(_TvLadderRowScope oldWidget) => row != oldWidget.row;
}

/// One rung of a collapsing [TvLadder]: a header line that is always on the
/// panel, and what the rung holds, drawn only while it is open.
///
/// The header is the walk's stop for this rung, so a rung that holds
/// nothing the remote can reach (the sources while every addon is still
/// answering) is still a line a press down lands on and a press down
/// leaves, rather than a hole. A rung with nothing to *say* at all is not
/// drawn by its screen, and the walk steps over it the way it steps over
/// any row that is not registered.
///
/// **Select opens, and select again shuts.** Landing on a header does not
/// open it: a walk down the ladder would otherwise open every rung it
/// passed and leave a stack of them out. So this is one of the rows
/// [TvLadderRow.advanceOnSelect] is explicitly not for: select here is
/// the point rather than a leftover. The press that opens a rung
/// leaves the remote on the header, one press above what it opened. The
/// press that shuts one leaves it there too: the header is what everything
/// that goes away was underneath.
///
/// Which rung is open is the screen's: [open] is read, never kept here,
/// and [onSelect] is the press being reported rather than an instruction.
/// Opening one is the same act as closing the one that was open. What
/// select on the open one means, with no other rung to fall back to, is a
/// question about the screen rather than about this line.
class TvLadderRung extends StatelessWidget {
  const TvLadderRung({
    super.key,
    required this.level,
    required this.label,
    required this.open,
    required this.onSelect,
    this.summary = '',
    this.trailing,
    this.children = const [],
  });

  /// Where the header sits in the walk. The rows of [children] carry their
  /// own levels, between this one and the next rung's.
  final int level;

  /// What the rung is called, on the left of the line.
  final String label;

  /// What it holds, on the right: "58 from 4 addons", "Season 1 · 13". The
  /// whole of what a viewer who never opens this rung is told, so it
  /// carries counts rather than an invitation.
  final String summary;

  /// Drawn between the label and the summary: the spinner, while the
  /// rung is still filling up.
  final Widget? trailing;

  final bool open;

  /// Select was pressed on this header. Whether that opens this rung,
  /// shuts it, or shuts whichever other one was open is the screen's.
  final VoidCallback onSelect;

  /// The rows inside it, each a [TvLadderRow] of its own.
  final List<Widget> children;

  /// The box one header line is drawn in at text scale 1.
  static const double headerHeight = 44;

  /// Between one rung and the next.
  static const double gap = 8;

  /// The margin either side of a header, so a header lines up with the
  /// rows inside it rather than with the edge of the panel.
  static const double sidePadding = 16;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(8));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ladder = TvLadder.maybeOf(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(sidePadding, gap, sidePadding, 0),
          child: TvLadderRow(
            level: level,
            // A row of one stop, and both its ends hold. The header is as
            // wide as the panel, so the nearest stop to its right was a
            // card in the middle of the row under it: a sideways press
            // here put the remote there, or on a card off the screen.
            child: TvRowEnds(
              child: FocusableTile(
                onTap: () {
                  onSelect();
                  ladder?.rungSelected(level);
                },
                borderRadius: _radius,
                // A line the width of the panel: the ring and the dimming,
                // and neither the zoom nor the shadow, which on something
                // this wide would lift it over the rungs either side of it.
                treatment: FocusTreatment.row,
                child: Container(
                  height: headerHeight,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: _radius,
                  ),
                  child: Row(
                    spacing: 8,
                    children: [
                      // Open and shut, said by the chevron as well as by
                      // whether anything is drawn underneath: a rung whose
                      // contents run off the bottom of the panel looks shut
                      // from where the viewer is sitting.
                      Icon(
                        open ? Icons.expand_more : Icons.chevron_right,
                        size: 20,
                        color: scheme.onSurfaceVariant,
                      ),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall,
                        ),
                      ),
                      ?trailing,
                      const Spacer(),
                      if (summary.isNotEmpty)
                        Flexible(
                          child: Text(
                            summary,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (open) ...children,
      ],
    );
  }
}
