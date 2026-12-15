import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

/// Keeps every screen above Android's navigation bar.
///
/// Android draws the app behind its navigation bar, and nothing turns that
/// off any more. The bar with three buttons is about 48 dp tall and only
/// half see-through, so the last row of a title's page, the end of a list or
/// a button at the bottom of a sheet sat under it. Gesture navigation hides
/// the same mistake behind a thin handle.
///
/// The root screen's tab bar already kept clear, but nothing else did. One
/// margin here covers every screen, dialog and sheet, including ones not
/// written yet. A screen fixed one by one would be missed again by the next
/// screen.
///
/// Only the bottom. The status bar is the app bars' to clear, and they do.
/// The sides are each page's ([PageSideClearance]), because the player is
/// a page that reaches them on purpose.
///
/// The player hides the bars while it plays, and a hidden bar takes no
/// room, so the picture still reaches the edge.
///
/// The strip under the bar is filled with the screen's background, so the
/// bar's own shading has something to sit on. A television is left alone:
/// it has no navigation bar, and its overscan margin comes down the same
/// way and is handled where each screen is laid out (`TvSafeArea`).
abstract final class NavigationBarClearance {
  /// For [MaterialApp.builder].
  static Widget builder(BuildContext context, Widget? child) {
    final content = child ?? const SizedBox.shrink();
    if (defaultTargetPlatform != TargetPlatform.android) return content;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: SafeArea(top: false, left: false, right: false, child: content),
    );
  }
}

/// Keeps every page clear of what stands at its sides: the navigation bar of
/// a phone turned on its side, and a camera cutout there.
///
/// Turned, a phone with three-button navigation puts the bar at one side,
/// and the page ran under the buttons there: a person's page, a title's
/// streams, the ends of every row of posters. Only an app bar kept clear.
///
/// It is put round each page by the page's transition, which every
/// [MaterialPageRoute] builds through the theme. So it covers every page,
/// including ones not written yet, the way [NavigationBarClearance] does
/// for the bottom. It is per page rather than round the whole app for one
/// page: the player, which is edge to edge on purpose ([edgeToEdge] names
/// it). Its bars are hidden while it plays, so they take no room. A cutout
/// still would, and the picture would stop short of it.
///
/// The strip it leaves is painted with the screen's background, as the one
/// under the bottom bar is. Unpainted, it was the window's black and read as
/// a letterbox.
///
/// A television never gets one: its overscan band comes down the same way
/// and each screen keeps clear of it itself (`TvSafeArea`).
///
/// Equal by value. The theme is built afresh on every rebuild of the app,
/// and a theme unequal to the last one starts a theme animation and
/// rebuilds everything that reads it.
@immutable
class PageSideClearance extends PageTransitionsBuilder {
  const PageSideClearance(this.inner, {this.edgeToEdge = const {}});

  /// The transition the page would have had without the margin.
  final PageTransitionsBuilder inner;

  /// The route names ([RouteSettings.name]) of pages that reach the sides
  /// on purpose.
  final Set<String> edgeToEdge;

  /// [base] with every platform's transition wrapped.
  static PageTransitionsTheme theme(
    PageTransitionsTheme base, {
    Set<String> edgeToEdge = const {},
  }) => PageTransitionsTheme(
    builders: {
      for (final platform in TargetPlatform.values)
        platform: PageSideClearance(
          base.builders[platform] ?? const ZoomPageTransitionsBuilder(),
          edgeToEdge: edgeToEdge,
        ),
    },
  );

  @override
  bool operator ==(Object other) =>
      other is PageSideClearance &&
      other.inner == inner &&
      setEquals(other.edgeToEdge, edgeToEdge);

  @override
  int get hashCode => Object.hash(inner, Object.hashAllUnordered(edgeToEdge));

  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      inner.delegatedTransition;

  @override
  Duration get transitionDuration => inner.transitionDuration;

  @override
  Duration get reverseTransitionDuration => inner.reverseTransitionDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) => inner.buildTransitions(
    route,
    context,
    animation,
    secondaryAnimation,
    edgeToEdge.contains(route.settings.name)
        ? child
        : ColoredBox(
            color: Theme.of(context).scaffoldBackgroundColor,
            child: SafeArea(top: false, bottom: false, child: child),
          ),
  );
}
