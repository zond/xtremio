/// A title's cast and crew, drawn as a row of name cards.
///
/// Where the names come from is `features/credits/`. This file is what the
/// viewer sees of them: a card per person with what they did under the
/// name, and a face where the list has one. A press on a card opens that
/// person.
///
/// The row draws the same on a television and on a phone. A television
/// hangs it on a rung of the details ladder, which is what folds it away
/// there. A phone has no ladder, so [CreditsSection] is the heading that
/// opens and shuts it.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../shell/tv_density.dart';
import '../../widgets/focusable_tile.dart';
import '../../widgets/poster_tile.dart';
import '../credits/credits.dart';
import 'tv_source_row.dart';

/// What the rung and the phone section are called.
const String kCastAndCrewLabel = 'Cast and crew';

/// What a shut rung or section says it holds: how many people, counting
/// somebody with two jobs once.
String creditsSummary(List<Credit> credits) {
  final people = peopleIn(credits);
  return people == 1 ? '1 person' : '$people people';
}

/// The row itself: one card per credit, in the order given.
///
/// A list from the server has faces, and its cards are drawn with one
/// each ([hasFaces]). The names a title carries by itself have none, and
/// their cards are the name and the job alone.
class CreditsRow extends StatefulWidget {
  const CreditsRow({super.key, required this.credits, required this.onOpen});

  final List<Credit> credits;

  /// Open that person: their page where the list says who they are, else
  /// a search for their name.
  final ValueChanged<Credit> onOpen;

  /// Wide enough for most names on one line, narrow enough that six fit
  /// across a 720p panel. At text scale 1: see [cardWidthOf].
  static const double cardWidth = 168;

  /// How wide a face is drawn, and how tall: a portrait's two by three.
  static const double faceWidth = 44;
  static const double faceHeight = 66;

  /// [cardWidth] for a card with a face on it: the face and its gap wider,
  /// so the name has the room it had.
  static const double faceCardWidth = cardWidth + faceWidth + 10;

  /// Whether [credits] are drawn with faces: the list says who somebody
  /// is, or has a picture of them. One card with a face makes every card
  /// one, or a row would be two shapes of thing.
  static bool hasFaces(List<Credit> credits) =>
      credits.any((credit) => credit.id != null || credit.photo != null);

  /// The card [context] draws: [cardWidth], grown with the viewer's text
  /// so a name that fits at one size is not cut at a larger one. Never
  /// narrower than [cardWidth]. The source cards are measured by the same
  /// rule. [faces] is whether the cards have a face each.
  static double cardWidthOf(BuildContext context, {bool faces = false}) =>
      (faces ? faceCardWidth : cardWidth) *
      math.max(1, TvDensity.textFactorOf(context));

  @override
  State<CreditsRow> createState() => _CreditsRowState();
}

class _CreditsRowState extends State<CreditsRow> {
  /// How far along the row the viewer has been, in logical pixels from its
  /// start: the right edge of what has been on the panel.
  ///
  /// **A face is fetched only once its card is near the panel.** Every
  /// card of the row is built at once, because a remote can only walk to a
  /// card that exists ([TvCardStrip]). A film lists up to 150 actors, and
  /// that many pictures asked for in one frame is a burst no viewer who
  /// reads the first six names needs. So the cards are all there and their
  /// faces arrive as the row is walked. Null until the row has been laid
  /// out, when the screen's own width stands in for it.
  final ValueNotifier<double?> _reach = ValueNotifier(null);

  @override
  void dispose() {
    _reach.dispose();
    super.dispose();
  }

  bool _onMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.horizontal) return false;
    final reach = metrics.pixels + metrics.viewportDimension;
    if (reach > (_reach.value ?? 0)) _reach.value = reach;
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final credits = widget.credits;
    final faces = CreditsRow.hasFaces(credits);
    final width = CreditsRow.cardWidthOf(context, faces: faces);
    final screen = MediaQuery.sizeOf(context).width;
    return NotificationListener<ScrollMetricsNotification>(
      onNotification: (notification) => _onMetrics(notification.metrics),
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) => _onMetrics(notification.metrics),
        child: TvCardStrip(
          // A long name takes two lines, and a row of cards of two heights
          // reads as a row of two kinds of thing.
          equalHeights: true,
          children: [
            for (final (index, credit) in credits.indexed)
              SizedBox(
                width: width,
                child: _CreditCard(
                  credit: credit,
                  onOpen: () => widget.onOpen(credit),
                  face: faces,
                  // Its left edge, less the gaps between the cards: a
                  // little early is the right side to be wrong on.
                  near: _Near(_reach, at: index * width, fallback: screen),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Whether a card [at] this far along the row is near enough to what the
/// viewer has seen of it to fetch its face.
final class _Near {
  const _Near(this.reach, {required this.at, required this.fallback});

  final ValueNotifier<double?> reach;
  final double at;

  /// The width of the screen: the most of the row a panel can be showing
  /// before the row has said how much it does.
  final double fallback;

  /// One more panel than has been seen, so a face is there before its
  /// card is.
  bool get now => at <= (reach.value ?? fallback) + fallback;
}

/// One person: the name, and under it who they play or what they did.
class _CreditCard extends StatelessWidget {
  const _CreditCard({
    required this.credit,
    required this.onOpen,
    required this.face,
    required this.near,
  });

  final Credit credit;
  final VoidCallback onOpen;

  /// Draw a face beside the name, or the box one would be in.
  final bool face;
  final _Near near;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(8));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final words = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      spacing: 2,
      children: [
        Text(
          credit.name,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium,
        ),
        Text(
          credit.caption,
          maxLines: face ? 2 : 1,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.labelSmall?.copyWith(
            color: scheme.onSurfaceVariant,
          ),
        ),
      ],
    );
    return FocusableTile(
      onTap: onOpen,
      borderRadius: _radius,
      // Not a node of its own: the label joins the tile's, which is the
      // one a press reaches. A button with nothing to press is what a
      // separate node here would be.
      child: Semantics(
        button: true,
        excludeSemantics: true,
        label: '${credit.name}. ${credit.caption}',
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: scheme.surfaceContainerHigh,
            borderRadius: _radius,
          ),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: face
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    spacing: 10,
                    children: [
                      // The box is the face's whether or not it has
                      // arrived, or been asked for.
                      SizedBox(
                        width: CreditsRow.faceWidth,
                        height: CreditsRow.faceHeight,
                        child: ValueListenableBuilder(
                          valueListenable: near.reach,
                          builder: (context, _, _) => PosterImage(
                            url: near.now ? credit.photo : null,
                            fallbackIcon: Icons.person_outline,
                            fallbackSize: 24,
                          ),
                        ),
                      ),
                      Expanded(child: words),
                    ],
                  )
                : words,
          ),
        ),
      ),
    );
  }
}

/// The same row on a phone and a desktop, where there is no ladder to hang
/// a rung on: a heading that opens and shuts, and the row under it.
///
/// Shut until it is pressed. The page is about what to watch, and the
/// people are one line of it until somebody asks.
class CreditsSection extends StatefulWidget {
  const CreditsSection({
    super.key,
    required this.credits,
    required this.onOpen,
    this.onOpened,
  });

  final List<Credit> credits;
  final ValueChanged<Credit> onOpen;

  /// The viewer opened the section: the moment to ask for the whole list.
  final VoidCallback? onOpened;

  @override
  State<CreditsSection> createState() => _CreditsSectionState();
}

class _CreditsSectionState extends State<CreditsSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            onTap: () {
              setState(() => _open = !_open);
              if (_open) widget.onOpened?.call();
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
              child: Row(
                spacing: 8,
                children: [
                  Text(kCastAndCrewLabel, style: theme.textTheme.titleMedium),
                  Expanded(
                    child: Text(
                      creditsSummary(widget.credits),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                  Icon(_open ? Icons.expand_less : Icons.expand_more),
                ],
              ),
            ),
          ),
        ),
        if (_open) CreditsRow(credits: widget.credits, onOpen: widget.onOpen),
      ],
    );
  }
}
