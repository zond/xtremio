import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';

import '../core/image_disk_cache.dart';
import '../core/state/meta_item_preview.dart';
import '../shell/device_profile.dart';
import '../shell/tv_density.dart';
import 'focusable_tile.dart';

/// The grid a page of [PosterTile]s is laid out in: a poster and its name
/// in each cell, as many across as fit.
const SliverGridDelegateWithMaxCrossAxisExtent posterGridDelegate =
    SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: 160,
      childAspectRatio: 0.56,
      mainAxisSpacing: 12,
      crossAxisSpacing: 12,
    );

/// The grid of posters [context] draws: [posterGridDelegate], or on a
/// television [TvPosterGridDelegate]. A television has one poster size, the
/// same as a row's ([PosterTile.tvImageHeight]), rather than whatever width
/// the window divides into.
SliverGridDelegate posterGridDelegateOf(BuildContext context) =>
    DeviceScope.isTv(context)
    ? TvPosterGridDelegate(
        textFactor: math.max(1, TvDensity.textFactorOf(context)),
      )
    : posterGridDelegate;

/// A grid of tiles exactly as big as a television row's: a
/// [PosterTile.tvImageHeight] poster, two-thirds as wide, over the caption
/// a row gives it (its box grown with the text, as a row's is), and as
/// many across as fit, from the left.
@immutable
class TvPosterGridDelegate extends SliverGridDelegate {
  const TvPosterGridDelegate({this.textFactor = 1});

  /// [TvDensity.textFactorOf], never below 1.
  final double textFactor;

  /// The gap between tiles, both ways: a row's.
  static const double spacing = 12;

  static const double tileWidth = PosterTile.tvImageWidth;

  double get tileHeight =>
      PosterTile.tvImageHeight +
      PosterTile.captionInset +
      PosterTile.tvCaptionHeight * textFactor;

  @override
  SliverGridLayout getLayout(SliverConstraints constraints) {
    final across = math.max(
      1,
      ((constraints.crossAxisExtent + spacing) / (tileWidth + spacing)).floor(),
    );
    return SliverGridRegularTileLayout(
      crossAxisCount: across,
      mainAxisStride: tileHeight + spacing,
      crossAxisStride: tileWidth + spacing,
      childMainAxisExtent: tileHeight,
      childCrossAxisExtent: tileWidth,
      reverseCrossAxis: axisDirectionIsReversed(constraints.crossAxisDirection),
    );
  }

  @override
  bool shouldRelayout(TvPosterGridDelegate oldDelegate) =>
      oldDelegate.textFactor != textFactor;
}

/// A poster with the item's name underneath; falls back to a neutral box
/// when there is no poster or it fails to load.
class PosterTile extends StatelessWidget {
  const PosterTile({
    super.key,
    required this.item,
    this.onTap,
    this.memoryId,
    this.defaultFocus = false,
    this.focusNode,
    this.detail,
    this.detailLine = false,
    this.note,
    this.noteLines = 0,
    this.nameWhilePending = false,
  });

  final MetaItemPreview item;

  /// Draw the item's name where the poster will be, until the poster has
  /// arrived: for a page whose posters are all fetched for the first time
  /// as it opens, a person's. A row of empty boxes says nothing while it
  /// waits, and a name under a box an inch away is not read as the box's.
  final bool nameWhilePending;
  final VoidCallback? onTap;

  /// A line under the name, in a quieter voice: the year of this title,
  /// on a person's page. One line, never wrapped. Drawn only with
  /// [detailLine].
  final String? detail;

  /// Keeps a line's room under the name for [detail], whether or not this
  /// tile has one, so every tile of a row is the same shape. Whoever asks
  /// for it gives the tile [detailHeightOf] more height, or the poster
  /// pays for the line.
  final bool detailLine;

  /// Words under [detail], in the same voice, broken over as many as
  /// [noteLines] lines: what somebody did on this title, on their page.
  ///
  /// Lines of its own and not the end of [detail]'s. A tile is as wide
  /// as a poster, which is a dozen letters: sharing a line with the year
  /// left a part three letters on a television and none on a phone.
  final String? note;

  /// How many lines of room [note] has under [detail], whether or not
  /// this tile has a note. Whoever asks for it gives the tile
  /// [noteHeightOf] more height. Zero draws no note.
  final int noteLines;

  /// The room [detailLine] takes at text scale 1: one line of the small
  /// label.
  static const double detailHeight = 16;

  /// [detailHeight] grown with the viewer's text, never below itself.
  static double detailHeightOf(BuildContext context) =>
      detailHeight * math.max(1, TvDensity.textFactorOf(context));

  /// The room [lines] lines of [note] take.
  static double noteHeightOf(BuildContext context, int lines) =>
      detailHeightOf(context) * lines;

  /// What [detail] and [note] are written in.
  static TextStyle? _quietOf(BuildContext context) {
    final theme = Theme.of(context);
    return theme.textTheme.labelSmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
  }

  /// How many lines the longest of [notes] takes on a tile [tileWidth]
  /// wide, and never more than [most]: what a row gives every tile's
  /// [noteLines], so the row is one height and no taller than its words.
  ///
  /// Measured, since where words break depends on the words. It stops at
  /// the first note that takes [most], which in a row of an actor's parts
  /// is an early one.
  static int noteLinesFor(
    BuildContext context,
    Iterable<String> notes, {
    required double tileWidth,
    required int most,
  }) {
    final width = tileWidth - captionInset * 2;
    if (most <= 0 || width <= 0) return 0;
    final style = DefaultTextStyle.of(context).style.merge(_quietOf(context));
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: most,
    );
    var lines = 0;
    for (final note in notes) {
      if (note.isEmpty) continue;
      painter
        ..text = TextSpan(text: note, style: style)
        ..layout(maxWidth: width);
      lines = math.max(lines, painter.computeLineMetrics().length);
      if (lines >= most) break;
    }
    painter.dispose();
    return math.min(lines, most);
  }

  /// See [FocusableTile.memoryId] and [FocusableTile.defaultFocus].
  final String? memoryId;
  final bool defaultFocus;

  /// See [FocusableTile.focusNode].
  final FocusNode? focusNode;

  /// Height of the caption under the image ([PosterImage] gets the rest):
  /// the gap above it and two lines of name.
  static const double captionHeight = 38;

  /// [captionHeight] on a television, where a name is one line, cut short
  /// at its end rather than broken across two: a [tvCaptionGap] and the
  /// one line. A column [tvImageWidth] wide holds too few letters for a
  /// second line to break anywhere but inside a word.
  static const double tvCaptionHeight = tvCaptionGap + 16;

  /// The gap between a poster and its name on a television.
  static const double tvCaptionGap = 4;

  /// [captionHeight] or [tvCaptionHeight], for [context].
  static double captionHeightOf(BuildContext context) =>
      DeviceScope.isTv(context) ? tvCaptionHeight : captionHeight;

  /// How far the name is held off the tile's edges: [FocusRing.textInset],
  /// because the ring is drawn over these bounds and the bold one lands on
  /// the words. The poster above pays for it. The row keeps the height
  /// the board picked for it, and eight pixels off a poster is nothing
  /// anyone can see, while eight pixels across a title is the title.
  static const double captionInset = FocusRing.textInset;

  /// How tall a poster is on a television, wherever it is drawn: the one
  /// size, so a title looks the same in a row as it does in a grid.
  ///
  /// The largest that puts two whole rows of Discover under its type pills
  /// on a Google TV, with the one-line heading and caption at the
  /// television's text scale. A Google TV is a 1920x1080 panel at a pixel
  /// ratio of 2, so 960x540 to lay out on, 430 of it under the pills once
  /// the overscan band is kept clear. A row there is 213.9 (`CatalogRows`), two
  /// of them 427.8; a 142 poster would make it 215.9. Divisible by three,
  /// so [tvImageWidth] is a whole two-thirds of it.
  static const double tvImageHeight = 141;

  /// [tvImageHeight]'s width: the poster's 2:3.
  static const double tvImageWidth = tvImageHeight * 2 / 3;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isTv = DeviceScope.isTv(context);
    final quiet = _quietOf(context);
    return FocusableTile(
      onTap: onTap,
      memoryId: memoryId,
      defaultFocus: defaultFocus,
      focusNode: focusNode,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: PosterImage(
              url: item.poster,
              pending: nameWhilePending ? _PendingName(item.name) : null,
            ),
          ),
          SizedBox(height: isTv ? tvCaptionGap : 6),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              captionInset,
              0,
              captionInset,
              captionInset,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.name,
                  maxLines: isTv ? 1 : 2,
                  softWrap: !isTv,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall,
                ),
                if (detailLine)
                  SizedBox(
                    height: detailHeightOf(context),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        detail ?? '',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.ellipsis,
                        style: quiet,
                      ),
                    ),
                  ),
                if (noteLines > 0)
                  SizedBox(
                    height: noteHeightOf(context, noteLines),
                    child: Align(
                      alignment: AlignmentDirectional.topStart,
                      child: Text(
                        note ?? '',
                        maxLines: noteLines,
                        overflow: TextOverflow.ellipsis,
                        style: quiet,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The rounded poster image itself, covering whatever box it is given, with
/// a neutral fallback when [url] is null or fails to load.
///
/// The decode is bounded to the box the poster is drawn in. This is the
/// most numerous image in the app (a board strip, the discover and search
/// grids, the library), and an addon is free to serve a poster at any size.
/// An unbounded TMDB-backed poster (1000x1500) decodes to 5.9 MB, against a
/// few hundred kilobytes at the tile's own width. Without this, a handful
/// of tiles fill the whole image cache and every scroll re-decodes them.
/// `cacheWidth` counts physical pixels, which is why the device's ratio is
/// in it. Only the width is given, so the source's own aspect is kept and
/// `cover` crops as it did.
class PosterImage extends StatelessWidget {
  const PosterImage({
    super.key,
    required this.url,
    this.image,
    this.fallbackIcon = Icons.movie_outlined,
    this.fallbackSize = 32,
    this.pending,
  });

  final String? url;

  /// What is drawn in the box while [url]'s picture is on its way. Null
  /// draws the bare box. It is gone with the first frame, and a picture
  /// that fails draws the icon as it always did.
  final Widget? pending;

  /// What is drawn when there is no picture: a film for a title, and a
  /// person for somebody's face.
  final IconData fallbackIcon;
  final double fallbackSize;

  /// A picture that is not at a URL (a video's own frame), drawn in
  /// place of [url]'s, falling back to the icon the same way.
  final ImageProvider? image;

  /// Width / height of a poster of the given `posterShape`
  /// (`poster` | `landscape` | `square`).
  static double aspectRatioFor(String posterShape) => switch (posterShape) {
    'landscape' => 16 / 9,
    'square' => 1,
    _ => 2 / 3,
  };

  @override
  Widget build(BuildContext context) {
    final url = this.url;
    final image = this.image;
    final fallback = _PosterFallback(fallbackIcon, fallbackSize);
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: image != null
            ? Image(
                image: image,
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                errorBuilder: (_, _, _) => fallback,
              )
            : url == null
            ? fallback
            : LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  final pixels = width.isFinite && width > 0
                      ? (width * MediaQuery.devicePixelRatioOf(context)).round()
                      : 0;
                  return Image(
                    image: DiskCachedImage.bounded(
                      url,
                      cacheWidth: pixels > 0 ? pixels : null,
                    ),
                    fit: BoxFit.cover,
                    width: double.infinity,
                    height: double.infinity,
                    frameBuilder: pending == null
                        ? null
                        : (_, picture, frame, _) =>
                              frame == null ? pending! : picture,
                    errorBuilder: (_, _, _) => fallback,
                  );
                },
              ),
      ),
    );
  }
}

/// A title's name in the box its poster is on its way to
/// ([PosterTile.nameWhilePending]).
class _PendingName extends StatelessWidget {
  const _PendingName(this.name);

  final String name;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The name is the tile's caption too, and a reader is told it once.
    return ExcludeSemantics(
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Text(
            name,
            maxLines: 4,
            textAlign: TextAlign.center,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

class _PosterFallback extends StatelessWidget {
  const _PosterFallback(this.icon, this.size);

  final IconData icon;
  final double size;

  @override
  Widget build(BuildContext context) => Center(child: Icon(icon, size: size));
}
