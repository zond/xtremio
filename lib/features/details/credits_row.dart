/// A title's cast and crew, drawn as a row of name cards.
///
/// Where the names come from is `features/credits/`. This file is what the
/// viewer sees of them: a card per person with what they did under the
/// name, and a press on one searches for their other titles.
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
class CreditsRow extends StatelessWidget {
  const CreditsRow({super.key, required this.credits, required this.onOpen});

  final List<Credit> credits;

  /// Find that person's other titles.
  final ValueChanged<Credit> onOpen;

  /// Wide enough for most names on one line, narrow enough that six fit
  /// across a 720p panel. At text scale 1: see [cardWidthOf].
  static const double cardWidth = 168;

  /// The card [context] draws: [cardWidth], grown with the viewer's text
  /// so a name that fits at one size is not cut at a larger one. Never
  /// narrower than [cardWidth]. The source cards are measured by the same
  /// rule.
  static double cardWidthOf(BuildContext context) =>
      cardWidth * math.max(1, TvDensity.textFactorOf(context));

  @override
  Widget build(BuildContext context) => TvCardStrip(
    // A long name takes two lines, and a row of cards of two heights
    // reads as a row of two kinds of thing.
    equalHeights: true,
    children: [
      for (final credit in credits)
        SizedBox(
          width: cardWidthOf(context),
          child: _CreditCard(credit: credit, onOpen: () => onOpen(credit)),
        ),
    ],
  );
}

/// One person: the name, and under it who they play or what they did.
class _CreditCard extends StatelessWidget {
  const _CreditCard({required this.credit, required this.onOpen});

  final Credit credit;
  final VoidCallback onOpen;

  static const BorderRadius _radius = BorderRadius.all(Radius.circular(8));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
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
            child: Column(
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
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
  });

  final List<Credit> credits;
  final ValueChanged<Credit> onOpen;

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
            onTap: () => setState(() => _open = !_open),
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
