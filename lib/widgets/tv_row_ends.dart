import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../shell/device_profile.dart';

/// The way from a screen's content to the shell's menu, on a television.
///
/// The shell puts one round each tab's body. A row asks it when the remote
/// is pressed left at the row's first stop ([TvRowEnds], and Discover's
/// strips). [toShowing] puts the remote on the menu item of the tab that is
/// showing.
///
/// Without this, the press was left to directional focus, which takes the
/// menu item level with the poster: Library from one row, Settings from the
/// next, and never the tab the viewer is on.
///
/// A screen pushed over the shell has none above it, and a left press at
/// the start of its rows stays where it is.
class TvRail extends InheritedWidget {
  const TvRail({super.key, required this.toShowing, required super.child});

  /// Puts the remote on the menu item of the tab that is showing.
  final VoidCallback toShowing;

  /// The nearest one's [toShowing], read without depending on it, so a key
  /// handler can ask.
  static VoidCallback? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<TvRail>()?.toShowing;

  @override
  bool updateShouldNotify(TvRail oldWidget) => false;
}

/// A row of stops whose ends hold: a sideways press at the first or the
/// last stop does not leave the row.
///
/// Directional focus takes the nearest node in the direction pressed, and
/// "nearest" is not confined to the row. A press past the last card found
/// a control in another row and left this one altogether, with no press
/// that obviously undoes it. So the two keys that run along the row are
/// answered at its ends. Every other key passes, so up and down still leave
/// the row.
///
/// For a row whose stops are all built ([Row], [Wrap]): the ends are the
/// leftmost and the rightmost focus stop under it. A lazy strip knows its ends by
/// item and answers them itself.
///
/// With [leftToRail], left at the first stop goes to the shell's menu
/// ([TvRail]) where there is one, and stays put where there is none.
///
/// Off a television this is its child and nothing else.
class TvRowEnds extends StatefulWidget {
  const TvRowEnds({super.key, this.leftToRail = false, required this.child});

  final bool leftToRail;
  final Widget child;

  /// Answers a sideways press made at an end of the row enclosing
  /// [context], and says whether it did.
  ///
  /// For a control that takes the arrow keys before the row sees them (a
  /// [MenuAnchor] keeps shortcuts installed while it is shut). It calls
  /// this from a key handler of its own and returns handled on true. False
  /// off a television, outside a row, or away from the row's ends.
  static bool endFrom(BuildContext context, {required bool left}) =>
      context.findAncestorStateOfType<_TvRowEndsState>()?._atEnd(left: left) ??
      false;

  @override
  State<TvRowEnds> createState() => _TvRowEndsState();
}

class _TvRowEndsState extends State<TvRowEnds> {
  final FocusNode _node = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
    debugLabel: 'row ends',
  );

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  /// Whether the remote is at the end a [left] or right press runs into,
  /// having done what that end does.
  bool _atEnd({required bool left}) {
    // Off a television the node is in no tree and has no stops.
    if (!mounted) return false;
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null) return false;
    final stops = _node.traversalDescendants.toList();
    if (!stops.contains(focused)) return false;
    // By where the stops are drawn, not by their order in the tree: a
    // control that keeps its focus node somewhere of its own (a menu's
    // anchor) is not where the tree says it is.
    final here = focused.rect;
    for (final stop in stops) {
      if (identical(stop, focused) || stop.context == null) continue;
      final there = stop.rect;
      if (left ? there.left < here.left : there.right > here.right) {
        return false;
      }
    }
    if (left && widget.leftToRail) TvRail.maybeOf(context)?.call();
    return true;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final left = key == LogicalKeyboardKey.arrowLeft;
    if (!left && key != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    return _atEnd(left: left) ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (!DeviceScope.isTv(context)) return widget.child;
    return Focus(
      focusNode: _node,
      onKeyEvent: _onKey,
      includeSemantics: false,
      child: widget.child,
    );
  }
}

/// A grid of stops whose rows hold at their right end: right at the last
/// stop of a row stays.
///
/// Directional focus takes the nearest node in the direction pressed. Past
/// the last tile of a short last row that was a button on the band above,
/// two regions up, with no press that obviously undoes it.
///
/// A row is the stops level with the one the remote is on. The grid may be
/// lazy: the stops of a row on screen are all built. Every other key
/// passes. Left at a row's first stop finds nothing in the tab and leaves
/// it, and the shell puts that on the showing tab's menu item.
///
/// Off a television this is its child and nothing else.
class TvGridEnds extends StatefulWidget {
  const TvGridEnds({super.key, required this.child});

  final Widget child;

  @override
  State<TvGridEnds> createState() => _TvGridEndsState();
}

class _TvGridEndsState extends State<TvGridEnds> {
  final FocusNode _node = FocusNode(
    canRequestFocus: false,
    skipTraversal: true,
    debugLabel: 'grid ends',
  );

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event.logicalKey != LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.ignored;
    }
    final focused = FocusManager.instance.primaryFocus;
    if (focused == null) return KeyEventResult.ignored;
    final here = focused.rect;
    var inGrid = false;
    for (final stop in _node.traversalDescendants) {
      if (identical(stop, focused)) {
        inGrid = true;
        continue;
      }
      if (stop.context == null) continue;
      final there = stop.rect;
      final level =
          there.top <= here.center.dy && here.center.dy <= there.bottom;
      // Something further along the row: the press is an ordinary step.
      if (level && there.left > here.left) return KeyEventResult.ignored;
    }
    return inGrid ? KeyEventResult.handled : KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    if (!DeviceScope.isTv(context)) return widget.child;
    return Focus(
      focusNode: _node,
      onKeyEvent: _onKey,
      includeSemantics: false,
      child: widget.child,
    );
  }
}
