import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../core/focus_emphasis.dart';
import '../core/prefs_client.dart';
import '../shell/device_profile.dart';
import 'remote_press.dart';

/// The tappable surface under every poster-like tile ([PosterTile],
/// [LibraryItemTile], a Discover row's "See all").
///
/// Off a television it is the plain [InkWell] those tiles always had. On a
/// TV ([DeviceScope.isTv]) the D-pad moves focus from tile to tile, so the
/// tile has to show that it holds focus and has to be on screen when it
/// does. A [FocusHighlight] marks the child while focused. Gaining focus
/// scrolls every enclosing scrollable (the row, then the rows) so the tile
/// sits in the middle of the viewport, which keeps the next tile in each
/// direction built and reachable. The remote's keys go through a
/// [RemotePress]. Select taps on release. A held select or the menu key is
/// the tile's long press, or failing that its secondary tap: the two mean
/// "more options" on a phone and a desktop.
///
/// A TV also needs somewhere for focus to start. Under a [FocusMemory] the
/// tile remembers itself (by [memoryId]) as the last focused tile of that
/// memory whenever it gains focus, and autofocuses when it is built as
/// that remembered tile. With nothing remembered yet, the tile built with
/// [defaultFocus] (a screen's first tile) autofocuses instead. The shell
/// keeps one memory per tab, so a tab rebuilt after a switch puts focus
/// back where it was. Without a memory above it, [defaultFocus] alone
/// decides.
class FocusableTile extends StatefulWidget {
  const FocusableTile({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.focusNode,
    this.memoryId,
    this.defaultFocus = false,
    this.onFocused,
    this.treatment = FocusTreatment.tile,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;

  /// The remote has come to rest on this tile (a television only).
  ///
  /// For a tile that is also a choice of what the row below it shows (a
  /// season, an episode, a group of sources), so that walking the row
  /// updates what is under it and select is kept for going deeper. It is
  /// beside [onTap], never instead of it.
  ///
  /// **The autofocus that puts the remote here on arrival does not call
  /// it.** Where focus starts is the screen's choice, not the viewer's. A
  /// card that answered it by opening its row would have every arrival open
  /// a row nobody asked for. Back would then spend a press closing that row
  /// before it will leave the screen.
  final VoidCallback? onFocused;

  /// The node the tile focuses with; one is created when null.
  final FocusNode? focusNode;

  /// What the enclosing [FocusMemory] remembers this tile as; unique within
  /// that memory and stable across rebuilds. Null: never remembered.
  final String? memoryId;

  /// Autofocus on a TV when nothing is remembered (or there is no memory).
  final bool defaultFocus;

  /// How much of the focus indicator this one wears ([FocusTreatment]).
  /// [FocusTreatment.tile] is what a poster-like tile is, and the default
  /// because that is what nearly every caller is. A line the width of the
  /// panel, such as a collapsing ladder's rung header, asks for
  /// [FocusTreatment.row] instead. A zoom on something that wide lifts it
  /// over its neighbours rather than out of them.
  final FocusTreatment treatment;

  /// Clips the ink and rounds the ring; every tile uses 8 px.
  final BorderRadius borderRadius;

  /// How long the scroll that brings a newly focused tile into view takes.
  static const Duration scrollDuration = Duration(milliseconds: 200);

  @override
  State<FocusableTile> createState() => _FocusableTileState();
}

class _FocusableTileState extends State<FocusableTile> {
  bool _focused = false;

  /// Decided once, when the tile is first built, and never again: a tile
  /// autofocuses on appearing as the remembered (or default) tile, not on
  /// later becoming it. A list that rebuilds an existing tile with another
  /// item's id (an unkeyed strip whose rows shift when one is inserted
  /// above them) must not pull focus off wherever the user has it.
  /// [Focus] re-applies autofocus whenever the flag turns true, so the flag
  /// has to stay whatever it was.
  late final bool _autofocus = _decideAutofocus(FocusMemory.maybeOf(context));

  bool _decideAutofocus(FocusMemoryStore? memory) {
    if (memory == null) return widget.defaultFocus;
    if (memory.held) return false;
    final remembered = memory.lastFocused;
    if (remembered == null) return widget.defaultFocus;
    return widget.memoryId != null && remembered == widget.memoryId;
  }

  /// Whether the next gain of focus is this tile's own autofocus; see
  /// [FocusableTile.onFocused].
  late bool _autofocusPending = _autofocus;

  /// The node this tile focuses with when it is handed none. It is the
  /// tile's own so that the tile can name it ([FocusMemoryStore.defaultStop]).
  FocusNode? _ownNode;

  FocusNode get _node =>
      widget.focusNode ?? (_ownNode ??= FocusNode(debugLabel: 'tile'));

  /// The memory this tile is the default stop of, while it is.
  FocusMemoryStore? _defaultOf;

  /// Makes [FocusMemoryStore.defaultStop] say this tile while it is built
  /// with [FocusableTile.defaultFocus]; [dispose] takes it back.
  void _nameDefault(FocusMemoryStore? memory) {
    if (!widget.defaultFocus || memory == null) return;
    memory.defaultStop = _node;
    _defaultOf = memory;
  }

  void _forgetDefault() {
    final memory = _defaultOf;
    if (memory == null) return;
    _defaultOf = null;
    final ours = _ownNode ?? widget.focusNode;
    if (identical(memory.defaultStop, ours)) memory.defaultStop = null;
  }

  @override
  void dispose() {
    _forgetDefault();
    _ownNode?.dispose();
    super.dispose();
  }

  void _onFocusChange(bool focused) {
    if (!mounted) return;
    setState(() => _focused = focused);
    if (!focused) return;
    final wasAutofocus = _autofocusPending;
    _autofocusPending = false;
    if (!wasAutofocus) widget.onFocused?.call();
    final id = widget.memoryId;
    if (id != null) FocusMemory.maybeOf(context)?.lastFocused = id;
    final row = context.getInheritedWidgetOfExactType<TileRowHold>();
    if (row != null && row.holds()) {
      _showBeyondRow();
      return;
    }
    Scrollable.ensureVisible(
      context,
      alignment: 0.5,
      duration: FocusableTile.scrollDuration,
      curve: Curves.easeOut,
    );
  }

  /// [Scrollable.ensureVisible] for every scrollable but the nearest, which
  /// is the tile's own row: the rows still bring this one to the middle,
  /// and the row itself stays as it is ([TileRowHold]).
  void _showBeyondRow() {
    final tile = context.findRenderObject();
    var inner = Scrollable.maybeOf(context)?.context;
    if (tile == null || inner == null) return;
    var outer = Scrollable.maybeOf(inner);
    while (outer != null) {
      final object = inner!.findRenderObject();
      if (object == null) return;
      outer.position.ensureVisible(
        object,
        alignment: 0.5,
        duration: FocusableTile.scrollDuration,
        curve: Curves.easeOut,
        targetRenderObject: tile,
      );
      inner = outer.context;
      outer = Scrollable.maybeOf(inner);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!DeviceScope.isTv(context)) {
      return InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onSecondaryTap: widget.onSecondaryTap,
        focusNode: widget.focusNode,
        borderRadius: widget.borderRadius,
        child: widget.child,
      );
    }
    _nameDefault(FocusMemory.maybeOf(context));
    return RemotePress(
      onTap: widget.onTap,
      onLongPress: widget.onLongPress ?? widget.onSecondaryTap,
      child: InkWell(
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        onSecondaryTap: widget.onSecondaryTap,
        focusNode: _node,
        autofocus: _autofocus,
        onFocusChange: _onFocusChange,
        borderRadius: widget.borderRadius,
        // The ring below is the whole indicator here, so the theme
        // floor's fill is turned off rather than laid under it. An ink
        // with no focus colour of its own falls through to
        // `ThemeData.focusColor`, which `FocusTheme` raised to a
        // near-white 0.28 (0.44 bold) for the controls that can wear
        // nothing else (a list row, a menu entry, a chip). Over a poster
        // that is a wash across the art under a ring that had already
        // said everything, on the one family of surfaces whose focus
        // treatment nobody asked to change.
        focusColor: Colors.transparent,
        child: FocusHighlight(
          focused: _focused,
          treatment: widget.treatment,
          borderRadius: widget.borderRadius,
          // Nothing drawn inside a tile is a focus stop. The tile takes
          // focus as a whole and the [RemotePress] above takes select, so
          // a control in here is one the remote can land on and cannot
          // press. The ring follows the tile's whole subtree, so it says the
          // tile is focused while the D-pad is really sitting on a dead
          // button inside it (an addon's ⋮ menu, say). There is no way to
          // walk past that button to whatever is below. Something that must be
          // pressed goes beside the tile.
          child: ExcludeFocus(child: widget.child),
        ),
      ),
    );
  }
}

/// A row of [FocusableTile]s that scrolls sideways, saying when it is to be
/// left as it is.
///
/// A tile that takes focus scrolls its row to put itself in the middle
/// ([FocusableTile]). That is right for a step along the row, where it
/// keeps the next tile built. It is wrong for a remote arriving from the
/// row above on a tile that is already whole on the panel: the row slid
/// sideways under a press that went straight down. The row knows which of
/// the two a focus is, and [holds] answers for the tile taking focus now.
class TileRowHold extends InheritedWidget {
  const TileRowHold({super.key, required this.holds, required super.child});

  /// Whether the row stays where it is for the tile that has just taken
  /// focus. Asked once per focus, as it lands.
  final bool Function() holds;

  @override
  bool updateShouldNotify(TileRowHold oldWidget) => false;
}

/// Which [FocusableTile] (by [FocusableTile.memoryId]) was focused last
/// under one [FocusMemory]. Mutable on purpose: the tiles write it as focus
/// moves and read it when built, and nothing has to rebuild for that.
class FocusMemoryStore {
  String? lastFocused;

  /// While set, no tile built under this memory autofocuses, neither the
  /// remembered one nor the default. The shell sets it when Back shows a tab
  /// and the remote is meant to stay on the rail. It clears it the next time
  /// a tab is chosen.
  bool held = false;

  /// The node of the tile built with [FocusableTile.defaultFocus] under
  /// this memory, while there is one: where the remote starts when nothing
  /// is remembered. The tile takes it by itself only as it is first built.
  /// The shell asks for it when it has to put the remote in a tab whose
  /// remembered tile is gone ([RootShell]).
  FocusNode? defaultStop;
}

/// Hands a [FocusMemoryStore] to the [FocusableTile]s below it; the shell
/// puts one around each tab's body.
class FocusMemory extends InheritedWidget {
  const FocusMemory({super.key, required this.store, required super.child});

  final FocusMemoryStore store;

  static FocusMemoryStore? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FocusMemory>()?.store;

  @override
  bool updateShouldNotify(FocusMemory oldWidget) => store != oldWidget.store;
}

/// How much of the focus indicator a surface family wears.
///
/// The ring is the part everything the remote can land on gets. The other
/// two are each a cue only in the right company, which is what the members
/// below are really choosing between.
///
/// The zoom and the shadow mean something on what is drawn as an object: a
/// poster lifted a twentieth out of its row reads as picked up, from three
/// metres, on a display that cannot deliver contrast. A settings row lifted
/// the same amount reads as a mistake. [AnimatedScale] is a paint
/// transform, so nothing moves aside for it and the row overlaps the two it
/// sits between, on every step of the walk down a list.
///
/// The dimming ([FocusEmphasis.bold]'s) is a comparison rather than a mark:
/// it is drawn on everything the remote is *not* on, so it is read off the
/// neighbours going dark. That works where the neighbours wear this same
/// indicator: a grid of posters dims as one, and the focused one is the one
/// left bright. A surface may be the only thing on its bar wearing one,
/// with its neighbours marked by the theme floor instead. Then there is no
/// such company. It is the single element that fades, which reads as
/// something that has gone away rather than as something the remote is not
/// on. That is [readout].
///
/// So the family decides once, where the widget is written, rather than
/// every call site deciding again.
enum FocusTreatment {
  /// Something drawn as an object: a poster, an episode card, a source. The
  /// ring, the zoom, the shadow, and in [FocusEmphasis.bold] the dimming of
  /// everything that is not focused.
  tile,

  /// Something drawn as a line or a control in a list or a row of its own
  /// kind: a menu row, a rail destination, a chip, a button on a panel. The
  /// ring and the dimming, and neither the zoom nor the shadow, so its
  /// neighbours stay put.
  row,

  /// Something the viewer reads while the remote is somewhere else, drawn
  /// among neighbours that are not marked this way: the player's seek bar,
  /// on a control bar of icon buttons the theme floor marks. The ring
  /// alone: no zoom, no shadow, and no dimming, because there is nothing
  /// dimming beside it for the dimming to be read against.
  readout;

  /// Whether [FocusEmphasis.bold] draws this at
  /// [FocusHighlight.dimmedOpacity] while something else holds focus.
  bool get dims => this != readout;

  /// Whether a focused one is zoomed and given a shadow under it.
  bool get lifts => this == tile;
}

/// The whole focus indicator on a television: the two-stroke [FocusRing],
/// a slight zoom and a shadow under what is focused, and, in
/// [FocusEmphasis.bold], this dimmed while something else is focused.
/// [treatment] says how much of that a surface gets. The dimming is the
/// member of the three easiest to reach for by accident. It is drawn on the
/// *unfocused* surface, so what a treatment turns on is one surface fading.
/// Only a family of them fading together is a cue.
///
/// One colour cannot carry this on its own. The indicator is drawn over
/// poster art, on a display the app knows nothing about. The owner's is a
/// projector in a room that is not always dark, where a mid-luminance line
/// over a busy poster is the first thing to disappear. So there are three
/// separate cues, and each survives what the others do not: two strokes of
/// opposite luminance mean any background contrasts with one of them, the
/// zoom is a size difference that no amount of ambient light can wash out,
/// and the shadow lifts the tile off the row the way the Google TV home
/// screen does.
class FocusHighlight extends StatelessWidget {
  const FocusHighlight({
    super.key,
    required this.focused,
    required this.borderRadius,
    required this.child,
    this.treatment = FocusTreatment.tile,
  });

  final bool focused;
  final BorderRadius borderRadius;
  final Widget child;

  /// Which parts of the indicator this surface wears; see
  /// [FocusTreatment].
  final FocusTreatment treatment;

  /// How much bigger the focused thing is drawn. Enough to be read as a
  /// size difference from three metres away, small enough that a row of
  /// posters does not jump about as focus walks it.
  static const double focusedScale = 1.05;

  /// How long the zoom (and the dimming) takes. Short: the remote is
  /// already on the next tile.
  static const Duration duration = Duration(milliseconds: 120);

  /// What everything that is not focused is drawn at, in
  /// [FocusEmphasis.bold] only. Dimming the surroundings is the strongest
  /// cue there is when the display itself cannot deliver contrast, and far
  /// too heavy for a dark room. Hence a choice rather than the default.
  static const double dimmedOpacity = 0.45;

  /// The shadow under the focused tile.
  static const List<BoxShadow> shadow = [
    BoxShadow(color: Color(0x99000000), blurRadius: 16, offset: Offset(0, 4)),
  ];

  /// The emphasis in force below [context]: the viewer's choice, or
  /// [FocusEmphasis.standard] where there is no [PrefsScope] (a widget
  /// test) or the preferences have not loaded yet.
  static FocusEmphasis emphasisOf(BuildContext context) =>
      PrefsScope.maybeOf(context)?.focusEmphasis ?? FocusEmphasis.standard;

  @override
  Widget build(BuildContext context) {
    final emphasis = emphasisOf(context);
    Widget content = FocusRing(
      focused: focused,
      borderRadius: borderRadius,
      emphasis: emphasis,
      child: child,
    );
    if (emphasis == FocusEmphasis.bold && treatment.dims) {
      content = AnimatedOpacity(
        opacity: focused ? 1 : dimmedOpacity,
        duration: duration,
        child: content,
      );
    }
    // A row and a readout keep their neighbours where they are: no zoom,
    // and so no shadow either, since a shadow under something that has not
    // been lifted is a smudge.
    if (!treatment.lifts) return content;
    return AnimatedScale(
      scale: focused ? focusedScale : 1,
      duration: duration,
      curve: Curves.easeOut,
      // Behind the child, so the blur falls outside the tile: an
      // elevation, not a veil over the poster.
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          boxShadow: focused ? shadow : null,
        ),
        child: content,
      ),
    );
  }
}

/// A control that takes focus itself (a [ChoiceChip], say) wearing the
/// same indicator a [FocusableTile] does, rather than growing a ring of its
/// own. [builder] is handed the [FocusNode] to give the control, and the
/// highlight follows it.
///
/// The node is the control's own, so nothing is added to the focus tree and
/// traversal is exactly what it was. Off a television this is its child and
/// nothing else: focus there follows a pointer or Tab, and Material's own
/// highlight is enough.
class FocusHighlighted extends StatefulWidget {
  const FocusHighlighted({
    super.key,
    required this.borderRadius,
    required this.builder,
    this.treatment = FocusTreatment.tile,
    this.focusNode,
    this.onFocused,
  });

  /// The node to hand [builder] instead of one of this widget's own: for a
  /// control that something else has to be able to move the remote onto.
  /// Its owner creates and disposes of it.
  final FocusNode? focusNode;

  /// The remote has come to rest on this control (a television only, like
  /// every other part of this indicator).
  final VoidCallback? onFocused;

  /// Rounds the ring; a stadium-shaped control wants a radius of at least
  /// half its height (the radii are scaled down to fit, never up).
  final BorderRadius borderRadius;

  /// Which parts of the indicator this control wears; see
  /// [FocusTreatment].
  final FocusTreatment treatment;

  final Widget Function(BuildContext context, FocusNode node) builder;

  @override
  State<FocusHighlighted> createState() => _FocusHighlightedState();
}

class _FocusHighlightedState extends State<FocusHighlighted> {
  /// This widget's own node, made only when the caller supplied none.
  FocusNode? _owned;
  bool _focused = false;

  FocusNode get _node => widget.focusNode ?? (_owned ??= FocusNode());

  @override
  void initState() {
    super.initState();
    _node.addListener(_onFocusChange);
  }

  void _onFocusChange() {
    if (!mounted || _node.hasFocus == _focused) return;
    setState(() => _focused = _node.hasFocus);
    // Off a television this widget draws nothing and says nothing: focus
    // there follows a pointer or Tab, and a Tab through a row of chips is
    // not a viewer choosing what the row below should show.
    if (_focused && DeviceScope.isTv(context)) widget.onFocused?.call();
  }

  /// A node handed in, taken away or swapped moves the listener with it, so
  /// the highlight follows the node the control is actually given.
  @override
  void didUpdateWidget(FocusHighlighted oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode == widget.focusNode) return;
    (oldWidget.focusNode ?? _owned)?.removeListener(_onFocusChange);
    if (widget.focusNode != null) {
      _owned?.dispose();
      _owned = null;
    }
    _node.addListener(_onFocusChange);
    _focused = _node.hasFocus;
  }

  @override
  void dispose() {
    _node.removeListener(_onFocusChange);
    _owned?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.builder(context, _node);
    if (!DeviceScope.isTv(context)) return child;
    return FocusHighlight(
      focused: _focused,
      borderRadius: widget.borderRadius,
      treatment: widget.treatment,
      child: child,
    );
  }
}

/// The same indicator around a control that keeps its own focus node to
/// itself: a [ListTile], a [ChoiceChip], an [IconButton] built somewhere
/// this code cannot reach a node into.
///
/// [FocusHighlighted] hands a node out for the control to take. Most of
/// Material's controls will not take one, and the ones that will are
/// scattered across every screen. So this one watches instead. A [Focus]
/// that cannot be focused and is skipped by traversal still reports
/// `hasFocus` for everything below it, and traversal is exactly what it
/// was. It is the same trick [RemotePress] plays a layer up.
///
/// **Wrap one focus stop.** The ring follows the whole subtree, so a row
/// of three buttons under one of these lights all three whenever any one
/// of them is focused. That says "focus is somewhere in here", which is
/// the fault this widget exists to fix, not a smaller version of it.
///
/// Off a television it is its child and nothing else, like
/// [FocusHighlighted]: focus there follows a pointer or Tab, and the
/// theme's own floor (`FocusTheme`) is what marks it.
class FocusMarked extends StatefulWidget {
  const FocusMarked({
    super.key,
    required this.child,
    this.treatment = FocusTreatment.row,
    this.borderRadius = const BorderRadius.all(Radius.circular(8)),
  });

  final Widget child;

  /// Defaults to [FocusTreatment.row]: what needs watching rather than
  /// building is nearly always a line in a list or a control in a bar.
  final FocusTreatment treatment;

  final BorderRadius borderRadius;

  /// A radius that comes out a stadium on anything shorter than twice it:
  /// the painter clamps a corner to half the box it is drawn on and never
  /// grows one. What the chips wear, whose theme shape is a
  /// [StadiumBorder] (`XtremioApp.themeFor`). Far past any chip's height on
  /// purpose. 24 was a stadium for a phone's 48-pixel target, but not for a
  /// television's 52, nor for a chip under a larger text size. A ring with
  /// corners tighter than the pill inside it draws its ends square.
  static const BorderRadius stadium = BorderRadius.all(Radius.circular(999));

  @override
  State<FocusMarked> createState() => _FocusMarkedState();
}

class _FocusMarkedState extends State<FocusMarked> {
  bool _focused = false;

  void _onFocusChange(bool focused) {
    if (mounted && focused != _focused) setState(() => _focused = focused);
  }

  @override
  Widget build(BuildContext context) {
    if (!DeviceScope.isTv(context)) return widget.child;
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      includeSemantics: false,
      onFocusChange: _onFocusChange,
      child: FocusHighlight(
        focused: _focused,
        borderRadius: widget.borderRadius,
        treatment: widget.treatment,
        child: widget.child,
      ),
    );
  }
}

/// The ring drawn over a focused child: a dark outer stroke and a light
/// inner one, each half of the ring's width.
///
/// Two strokes rather than one because the background is unknown: poster
/// art, on a washed-out projector image. Whatever is underneath, it
/// contrasts with one of them, which is what WCAG's focus-appearance
/// guidance asks of an indicator drawn over arbitrary content. Neither
/// stroke is the theme's violet: its luminance is the whole problem.
///
/// Nothing is painted when [focused] is false, and the tree is the same
/// shape either way, so a tile keeps its size and its child keeps its
/// state as focus comes and goes.
class FocusRing extends StatelessWidget {
  const FocusRing({
    super.key,
    required this.focused,
    required this.borderRadius,
    required this.child,
    this.emphasis = FocusEmphasis.standard,
  });

  final bool focused;
  final BorderRadius borderRadius;
  final FocusEmphasis emphasis;
  final Widget child;

  /// Both strokes together, in logical pixels: wide enough to read from
  /// the two or three metres a television is watched from, not the forty
  /// centimetres a phone is. On a 320 dpi box that is two physical pixels
  /// each.
  static const double width = 4;

  /// Both strokes together in [FocusEmphasis.bold].
  static const double boldWidth = 8;

  /// How far text inside a focusable has to be held off its edges.
  ///
  /// The ring is drawn on the tile's own bounds and over whatever is under
  /// them. Under [FocusEmphasis.bold] that is eight logical pixels of it: the
  /// first letter of a caption, or the bottom of the line under it. A picture
  /// can carry a ring across its edge and still read; a line of text cannot.
  ///
  /// Always the bold width, whatever the setting currently says, so that
  /// flipping it re-paints the ring without reflowing the screen under it.
  static const double textInset = boldWidth;

  /// The outer stroke: near-black, so it reads against a bright poster and
  /// against a bright room's washed-out whites.
  static const Color outerColor = Color(0xE6000000);

  /// The inner stroke: near-white, so it reads against a dark poster.
  static const Color innerColor = Color(0xFFF2F2F2);

  static double widthFor(FocusEmphasis emphasis) =>
      emphasis == FocusEmphasis.bold ? boldWidth : width;

  /// [radius] pulled in by [by] on every corner, so the inner stroke sits
  /// concentric inside the outer one rather than cutting its corners.
  static BorderRadius insetRadius(BorderRadius radius, double by) =>
      BorderRadius.only(
        topLeft: _insetCorner(radius.topLeft, by),
        topRight: _insetCorner(radius.topRight, by),
        bottomLeft: _insetCorner(radius.bottomLeft, by),
        bottomRight: _insetCorner(radius.bottomRight, by),
      );

  static Radius _insetCorner(Radius radius, double by) =>
      Radius.elliptical(math.max(0, radius.x - by), math.max(0, radius.y - by));

  @override
  Widget build(BuildContext context) {
    final stroke = widthFor(emphasis) / 2;
    return Stack(
      // The ring is an overlay: the child is laid out against the
      // constraints the tile was given, exactly as if it were not here.
      fit: StackFit.passthrough,
      children: [
        child,
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: borderRadius,
                border: focused
                    ? Border.all(color: outerColor, width: stroke)
                    : null,
              ),
              child: Padding(
                padding: EdgeInsets.all(stroke),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: insetRadius(borderRadius, stroke),
                    border: focused
                        ? Border.all(color: innerColor, width: stroke)
                        : null,
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
