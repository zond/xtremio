import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../core/core.dart';
import '../../shell/device_profile.dart';
import '../../widgets/download_badge.dart';
import '../../widgets/focusable_tile.dart';
import '../../widgets/readout.dart';
import '../../widgets/remote_press.dart';
import '../../widgets/text_overflow.dart';
import '../../widgets/tv_ladder.dart';
import '../../widgets/tv_row_ends.dart';
import 'details_header.dart' show TrailerButton;
import 'face_buttons.dart';
import 'watched_button.dart';
import 'title_scores.dart';

/// What a title says about itself on a television: the logo, one line of
/// facts, enough of the description to know whether this is the film you
/// meant, and a row of buttons under it.
///
/// This is orientation, not reading material. A viewer sitting three
/// metres away has come to the screen to choose something to watch, and
/// the rows below are what they came to choose from, so the header takes
/// as little of the panel as it can and leaves the rest to them.
///
/// It differs from the phone header ([MetaDetailsScreen]'s own) in four
/// ways, and each is a ten-foot reason rather than a matter of taste:
///
/// - **No poster.** The artwork is already behind the whole screen as the
///   backdrop. A poster beside the text would be the same picture twice and,
///   at this size, a third of the layout.
/// - **The logo stands in for the name.** Most titles ship one. It is the
///   lettering the film is actually known by, and it reads across a room in a
///   way a text heading does not. There is a name behind it for the titles
///   that ship none, for a logo that will not load, and for a screen reader
///   ([Image.semanticLabel]): a missing image may never disturb the layout.
/// - **The facts are one line, the scores another, and the description a
///   couple.** Year, runtime and genres are one glance, and the scores
///   ([tvScoresLine]) a second. The genres and the scores are text rather
///   than the phone's chips and IMDb link, because a chip or a link is a
///   focus stop, and a remote spends presses walking past every stop between
///   it and the rows. The couple of lines are what is *shown*. A description
///   with more to say is a control the remote can press to unfold
///   ([TvDescription]), because an ellipsis with no way past it is a plot the
///   viewer cannot reach.
/// - **The buttons are one row under the plot, each with its name.** The
///   trailer, the library, the watched check (a film only) and the two faces
///   ([TvTitleButtons]). The phone puts the icons in the corner, level with
///   the title. A remote stops on nothing level with the title, so on a
///   television the corner was a place the D-pad reached only by a sideways
///   press from the plot. A row under the plot is one press down from it and
///   one press up from the rows below.
///
/// **The header is two rows of the ladder** ([TvLadderRow]): the plot at
/// [plotLevel], when it is a stop, and the buttons at [buttonsLevel]. Up
/// and down between them, and out of them, are the ladder's, so the
/// buttons are remembered and walked the way every other row is.
class TvMetaHeader extends StatelessWidget {
  const TvMetaHeader({
    super.key,
    required this.meta,
    required this.isInLibrary,
    required this.downloads,
    required this.onToggleLibrary,
    required this.plotLevel,
    required this.buttonsLevel,
    this.plotRowKey,
    this.onTrailer,
    this.ratings,
    this.face,
    this.onFace,
    this.watched,
    this.onWatched,
  });

  final MetaItem meta;

  /// The ladder row of the plot, and the one of the buttons under it.
  final int plotLevel;
  final int buttonsLevel;

  /// The plot's row, which the screen asks to take the remote when it opens.
  final GlobalKey<TvLadderRowState>? plotRowKey;

  /// What the viewer said about this title; null for nothing.
  final Face? face;

  /// Whether the film is watched; null draws no button, which is what a
  /// series gets.
  final bool? watched;
  final ValueChanged<bool>? onWatched;

  /// The happy or sad face was pressed: the face the title has now (null
  /// for none). Null draws neither button.
  final ValueChanged<Face?>? onFace;

  /// The scores beyond the addon's IMDb rating; null while none is known.
  final TitleRatings? ratings;

  /// Opens the title's trailer; null draws no button ([MetaItem.trailerUrl]).
  final VoidCallback? onTrailer;

  /// `libraryItem.removed == false`: the bookmark is filled.
  final bool isInLibrary;

  /// Every download of this title, episodes included; empty for none.
  final List<DownloadView> downloads;
  final VoidCallback onToggleLibrary;

  /// The bookmark's two tooltips; the phone header takes the same two, so
  /// both layouts say the same thing about the same button.
  static const String addTooltip = 'Add to library';
  static const String removeTooltip = 'Remove from library';

  /// How tall a logo is drawn. Wide logos are letterboxed into whatever
  /// width is left rather than overflowing it.
  static const double logoHeight = 88;

  /// How much of the description is shown before it is unfolded. Two lines is
  /// what says which film this is. The rest is a synopsis nobody reads from a
  /// sofa until they want to, which is what [TvDescription] is for.
  static const int descriptionLines = 2;

  /// The one compact line: year, runtime, genres. Empty parts are left
  /// out rather than shown as a gap, so a title the addon knows little
  /// about gets a short line and not a row of separators. The scores are
  /// the line under it ([tvScoresLine]).
  static String facts(MetaItem meta) {
    final genres = [for (final genre in meta.genres) genre.name].join(', ');
    return [
      ?meta.releaseInfo,
      ?meta.runtime,
      if (genres.isNotEmpty) genres,
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final description = meta.description;
    final scores = tvScoresLine(meta, ratings);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TvLadderRow(
            key: plotRowKey,
            level: plotLevel,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _title(context),
                const SizedBox(height: 10),
                Text(
                  facts(meta),
                  style: theme.textTheme.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                // Text, not a stop: see [tvScoresLine].
                if (scores.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    scores,
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
                if (downloads.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  DownloadSummary(downloads: downloads, metaId: meta.id),
                ],
                if (description != null) ...[
                  // Two short of the ten the other gaps are: the block
                  // holds itself off its own ring by [FocusRing.textInset]
                  // on every side, and that padding is part of the gap.
                  const SizedBox(height: 2),
                  TvDescription(text: description),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          TvLadderRow(
            level: buttonsLevel,
            child: TvTitleButtons(
              buttons: [
                if (onTrailer case final onTrailer?)
                  TvTitleButton(
                    id: TvTitleButtons.trailer,
                    icon: Icons.smart_display_outlined,
                    label: TrailerButton.label,
                    tooltip: TrailerButton.label,
                    onPressed: onTrailer,
                  ),
                TvTitleButton(
                  id: TvTitleButtons.library,
                  icon: Icons.bookmark_border,
                  onIcon: Icons.bookmark,
                  on: isInLibrary,
                  label: isInLibrary
                      ? TvTitleButtons.inLibraryLabel
                      : TvTitleButtons.addLabel,
                  tooltip: isInLibrary ? removeTooltip : addTooltip,
                  onPressed: onToggleLibrary,
                ),
                if ((watched, onWatched) case (
                  final watched?,
                  final onWatched?,
                ))
                  TvTitleButton(
                    id: TvTitleButtons.watched,
                    icon: Icons.check_circle_outline,
                    onIcon: Icons.check_circle,
                    on: watched,
                    label: watched
                        ? TvTitleButtons.watchedLabel
                        : TvTitleButtons.markWatchedLabel,
                    tooltip: watched
                        ? WatchedButton.watchedTooltip
                        : WatchedButton.markTooltip,
                    onPressed: () => onWatched(!watched),
                  ),
                if (onFace case final onFace?) ...[
                  if (FaceButtons.showsLike(face))
                    TvTitleButton(
                      id: TvTitleButtons.like,
                      icon: Icons.sentiment_satisfied_outlined,
                      onIcon: Icons.sentiment_very_satisfied,
                      on: face == Face.like,
                      label: TvTitleButtons.likeLabel,
                      tooltip: face == Face.like
                          ? FaceButtons.likedTooltip
                          : FaceButtons.likeTooltip,
                      onPressed: () =>
                          onFace(FaceButtons.after(face, Face.like)),
                    ),
                  if (FaceButtons.showsDislike(face))
                    TvTitleButton(
                      id: TvTitleButtons.dislike,
                      icon: Icons.sentiment_dissatisfied_outlined,
                      onIcon: Icons.sentiment_very_dissatisfied,
                      on: face == Face.dislike,
                      label: TvTitleButtons.dislikeLabel,
                      tooltip: face == Face.dislike
                          ? FaceButtons.dislikedTooltip
                          : FaceButtons.dislikeTooltip,
                      onPressed: () =>
                          onFace(FaceButtons.after(face, Face.dislike)),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The logo, or the name when there is none and when the logo will not
  /// load, in a box [logoHeight] tall either way.
  ///
  /// The height is the whole point of the box. An [Image] given only a height
  /// occupies exactly that from its first frame, before a byte has arrived.
  /// The name that replaces it when the fetch fails is about half as tall.
  /// Without a floor under it, the header, the season pills, the episode row
  /// and both rows of sources all jump up some forty pixels the moment a slow
  /// metahub answers 404. That happens seconds after the screen settled,
  /// under a focus ring the viewer is already using. A missing image may
  /// never disturb the layout, and a *late* missing image is the case that
  /// rule is really about.
  ///
  /// The height is also what the decode is bounded to. Metahub serves a logo
  /// at the artwork's own scale, and one decoded at that scale is megabytes
  /// of texture for a strip [logoHeight] tall on a television with two
  /// gigabytes for the whole system. The height is the dimension to give,
  /// because it is the one the logo is drawn at. The width follows it, and
  /// the lettering keeps its shape. `cacheHeight` counts physical pixels,
  /// which is why the device's ratio is in it.
  Widget _title(BuildContext context) {
    final logo = meta.logo;
    final name = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: logoHeight),
      child: Align(
        alignment: Alignment.centerLeft,
        child: Text(
          meta.name,
          style: Theme.of(context).textTheme.headlineMedium
              ?.copyWith(fontWeight: FontWeight.w600),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
    if (logo == null) return name;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return Image(
      image: DiskCachedImage.bounded(
        logo,
        cacheHeight: (logoHeight * ratio).round(),
      ),
      height: logoHeight,
      fit: BoxFit.contain,
      alignment: Alignment.centerLeft,
      semanticLabel: meta.name,
      errorBuilder: (_, _, _) => name,
    );
  }
}

/// One button of [TvTitleButtons].
class TvTitleButton {
  const TvTitleButton({
    required this.id,
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onPressed,
    this.onIcon,
    this.on = false,
  });

  /// Which button this is, whatever it says now: its key, so it keeps its
  /// focus while its neighbours come and go, and its [TvLadderStopId], so
  /// a visit finds it again.
  final String id;

  /// The icon at rest, and the filled one drawn while [on].
  final IconData icon;
  final IconData? onIcon;

  /// Whether what the button says is so: in the library, watched, liked.
  /// Drawn filled in the accent colour.
  final bool on;

  /// What is written beside the icon.
  final String label;

  /// The longer sentence a screen reader is given.
  final String tooltip;

  /// Whether the button turns something on and off (everything but the
  /// trailer), so a screen reader is told which it is now.
  bool get toggles => onIcon != null;

  final VoidCallback onPressed;
}

/// The title's buttons on a television, in one row under the plot: an icon
/// and a word or two each.
///
/// **Each says what it does.** A viewer on a sofa never sees a tooltip, so
/// an icon alone is a guess. The row writes each button's name beside its
/// icon when all of them fit. When they do not (a narrow panel, a large
/// text size), the icons stand alone and the name of the one the remote is
/// on is written after the last of them. That slot is in the row either
/// way, so a name coming and going moves nothing. Whether the names fit is
/// asked of every button the row can ever hold, each at its longest name.
/// So pressing one, or a trailer arriving, never switches the row between
/// the two, and never moves the remote ([fits]).
///
/// **A button keeps the remote while its neighbours change.** Pressing one
/// face takes the other away, and pressing it again brings it back. A
/// trailer can arrive after the row is drawn. Every button is keyed by
/// [TvTitleButton.id], so the one the remote is on keeps its element and
/// its focus node through all of that.
///
/// **Left and right walk the row and hold at both ends** ([TvRowEnds]). A
/// press past the last button stays on it, rather than going to whatever is
/// nearest that way on the panel.
class TvTitleButtons extends StatefulWidget {
  const TvTitleButtons({super.key, required this.buttons});

  final List<TvTitleButton> buttons;

  /// The buttons' ids ([TvTitleButton.id]), in the order they are drawn.
  static const String trailer = 'trailer';
  static const String library = 'library';
  static const String watched = 'watched';
  static const String like = 'like';
  static const String dislike = 'dislike';

  /// What each button says. The library and the watched check say what a
  /// press does, and once it is done they say what is so. The faces say
  /// what the viewer thought, which reads the same before and after.
  static const String addLabel = TvMetaHeader.addTooltip;
  static const String inLibraryLabel = 'In library';
  static const String markWatchedLabel = WatchedButton.markTooltip;
  static const String watchedLabel = 'Watched';
  static const String likeLabel = FaceButtons.likeTooltip;
  static const String dislikeLabel = FaceButtons.dislikeTooltip;

  /// Every name each button can show, a list per button. [fits] measures
  /// the longest of each.
  static const List<List<String>> allLabels = [
    [TrailerButton.label],
    [addLabel, inLibraryLabel],
    [markWatchedLabel, watchedLabel],
    [likeLabel],
    [dislikeLabel],
  ];

  /// Between two buttons.
  static const double spacing = 12;

  /// Each button's own room, either side of what it draws.
  static const double padding = 16;
  static const double iconSize = 20;

  /// Between a button's icon and its name.
  static const double labelGap = 8;

  /// Whether every button the row can hold fits in [width] with its name
  /// written, each at its longest ([allLabels]), at the text size and the
  /// density in force at [context].
  static bool fits(BuildContext context, double width) {
    final theme = Theme.of(context);
    final style = theme.textTheme.labelLarge;
    final scaler = MediaQuery.textScalerOf(context);
    // A button's padding grows by the density's horizontal step on either
    // side (`ButtonStyleButton`), and the television's is a step roomier.
    final density = math.max(0.0, theme.visualDensity.baseSizeAdjustment.dx);
    // The outline is drawn inside the button, and the rest is rounding:
    // a pixel or two either side, given rather than measured.
    const slack = 4.0;
    const chrome = 2 * padding + iconSize + labelGap + slack;
    var needed = spacing * (allLabels.length - 1);
    for (final labels in allLabels) {
      var widest = 0.0;
      for (final label in labels) {
        final painter = TextPainter(
          text: TextSpan(text: label, style: style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout();
        widest = math.max(widest, painter.width);
        painter.dispose();
      }
      needed += chrome + 2 * density + widest;
    }
    return needed <= width;
  }

  @override
  State<TvTitleButtons> createState() => _TvTitleButtonsState();
}

class _TvTitleButtonsState extends State<TvTitleButtons> {
  /// The button the remote is on, for the name written after the icons
  /// when the names do not fit beside them. Null with the remote elsewhere.
  String? _focused;

  void _onFocus(String id, bool focused) {
    if (focused) {
      if (_focused != id) setState(() => _focused = id);
    } else if (_focused == id) {
      setState(() => _focused = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final named = TvTitleButtons.fits(context, constraints.maxWidth);
        final focused = widget.buttons
            .where((button) => button.id == _focused)
            .firstOrNull;
        return Row(
          children: [
            TvRowEnds(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                spacing: TvTitleButtons.spacing,
                children: [
                  for (final button in widget.buttons)
                    TvLadderStopId(
                      key: ValueKey(button.id),
                      id: button.id,
                      child: Focus(
                        canRequestFocus: false,
                        skipTraversal: true,
                        includeSemantics: false,
                        onFocusChange: (focused) =>
                            _onFocus(button.id, focused),
                        // Over the backdrop, so the ring rather than the
                        // floor's fill alone: a fill of a tenth over a
                        // darkened picture is the cue a bright room takes
                        // away.
                        child: FocusHighlighted(
                          borderRadius: const BorderRadius.all(
                            Radius.circular(24),
                          ),
                          // The tooltip's sentence is the button's one
                          // name for a screen reader, in either layout: the
                          // fuller one where the two differ ("Liked, press
                          // to clear"). It goes on the button's own node,
                          // the one that takes the press, so the tooltip
                          // around the button names nothing and the words
                          // drawn are left out.
                          builder: (context, node) => Tooltip(
                            message: button.tooltip,
                            excludeFromSemantics: true,
                            child: OutlinedButton(
                              focusNode: node,
                              onPressed: button.onPressed,
                              style: ButtonStyle(
                                padding: const WidgetStatePropertyAll(
                                  EdgeInsets.symmetric(
                                    horizontal: TvTitleButtons.padding,
                                  ),
                                ),
                                backgroundColor: button.on
                                    ? WidgetStatePropertyAll(scheme.primary)
                                    : null,
                                foregroundColor: button.on
                                    ? WidgetStatePropertyAll(scheme.onPrimary)
                                    : null,
                                iconColor: button.on
                                    ? WidgetStatePropertyAll(scheme.onPrimary)
                                    : null,
                              ),
                              child: Semantics(
                                label: button.tooltip,
                                toggled: button.toggles ? button.on : null,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      button.on
                                          ? button.onIcon ?? button.icon
                                          : button.icon,
                                      size: TvTitleButtons.iconSize,
                                    ),
                                    if (named) ...[
                                      const SizedBox(
                                        width: TvTitleButtons.labelGap,
                                      ),
                                      ExcludeSemantics(
                                        child: Text(button.label, maxLines: 1),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            // The name of the button the remote is on, when the names are
            // not beside the icons. Always in the row, so it moves nothing.
            // Drawn for the eye alone: the button itself already says it.
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(left: 16),
                child: ExcludeSemantics(
                  child: Text(
                    named ? '' : focused?.label ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// The description of a title on a television: a couple of lines, and a
/// press to see the rest.
///
/// **The words are the control, because there is no other pointer.** Plain
/// text clipped to [TvMetaHeader.descriptionLines] takes no focus and answers
/// no key. So without this, the rest of a plot longer than two lines is
/// unreachable on a television, whose only pointer is the D-pad. A phone
/// already has a way past its own clamp (`ExpandableText`, in
/// `details_header.dart`, with a More button under the words). This is the
/// same idea for a remote: the words themselves are the control, and select
/// unfolds them and folds them back.
///
/// **A stop only where there is something behind the ellipsis.** The text is
/// measured against the collapsed clamp exactly as the phone's is, and a
/// description that already fits is left as words, not a stop. A ring on a
/// block whose select does nothing is the lie this widget exists to avoid,
/// and on a remote it also costs a press to walk past.
///
/// **Pressable, so dressed as something pressable.** [Readout] is the
/// neighbouring case and wears [FocusTreatment.readout], the ring alone with
/// no ink, precisely because select on it does nothing. This is the opposite,
/// so it takes what this app gives a control. It wears the ring at
/// [FocusTreatment.row], since a block the width of the panel zoomed five per
/// cent would lift over the facts above it. Under it is Material's own ink,
/// which the floor (`FocusTheme`) fills in near-white. The fill is the
/// difference a viewer reads: words that light up are words that can be
/// pressed.
///
/// **What expanding must not cost is the remote's place.** The stop is one
/// [InkWell] whose node outlives the toggle, since the tree is the same shape
/// unfolded and folded. So focus neither moves on the press nor is left on
/// something no longer drawn. The press is a [RemotePress], so select acts
/// when the key comes *up*, the way Android activates a control and the way
/// every other stop in this app does. Material's own shortcut fires on the
/// way down and again on every repeat, which on a held key is a plot flapping
/// open and shut.
///
/// **An unfolded plot can be longer than the panel**, which is the bug in a
/// new place. [ReadableBlock] is both halves of that. [walkBlock] answers the
/// D-pad while there is any of the block off the screen, a part-screenful per
/// press. [revealBlockAfterFrame] puts the block back in front of the viewer
/// when it folds. The page is scrolled wherever the walk left it, and a fold
/// that only made the words short would leave the remote standing above the
/// fold. Arriving needs nothing of its own: the ladder reveals this row from
/// the side the press came from, and traversal's own reveal puts a leading
/// edge against a leading edge, which for this block is its first line either
/// way.
///
/// **A phone is left alone.** It has its own More button, and a second
/// mechanism for the same idea is two things to keep right. Off a
/// television this is the words and nothing else.
class TvDescription extends StatefulWidget {
  const TvDescription({super.key, required this.text});

  final String text;

  /// Rounds the ring. The same eight every other block of words wears.
  static const BorderRadius radius = BorderRadius.all(Radius.circular(8));

  /// Held between the ring and the words, on every side. The ring is drawn
  /// on this block's own bounds, and in Bold that is eight logical pixels
  /// of it over the first letter of every line.
  static const EdgeInsets inset = EdgeInsets.all(FocusRing.textInset);

  @override
  State<TvDescription> createState() => _TvDescriptionState();
}

class _TvDescriptionState extends State<TvDescription>
    with ReadableBlock<TvDescription> {
  bool _expanded = false;

  /// Unfolds, or folds back, and then puts what is now drawn in front of
  /// the viewer.
  ///
  /// The reveal is the half that is easy to leave out. Unfolding a plot at
  /// the bottom of the panel grows it off the screen, and folding one the
  /// remote has walked down through leaves the header above the fold with the
  /// remote still standing on it. Both are the same question, where these
  /// words are now, and [ReadableBlock] answers it once.
  void _toggle() {
    setState(() => _expanded = !_expanded);
    revealBlockAfterFrame();
  }

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodyLarge;
    final words = Text(
      widget.text,
      style: style,
      maxLines: _expanded ? null : TvMetaHeader.descriptionLines,
      overflow: _expanded ? null : TextOverflow.ellipsis,
    );
    if (!DeviceScope.isTv(context)) return words;
    return LayoutBuilder(
      builder: (context, constraints) {
        // Measured the way the phone measures its own: the clamped text
        // laid out at the width it will really have, inside the padding.
        final overflows = textOverflows(
          context,
          widget.text,
          style: style,
          maxLines: TvMetaHeader.descriptionLines,
          maxWidth: constraints.maxWidth - TvDescription.inset.horizontal,
        );
        final padded = Padding(padding: TvDescription.inset, child: words);
        // The padding is there either way, so a title whose plot happens
        // to fit is laid out exactly where a title whose plot does not is.
        if (!overflows) return padded;
        // The [Focus] above the stop rather than the stop itself. It cannot
        // be focused and is skipped by traversal, so the walk is exactly what
        // it was. A key event from the node below still passes through it on
        // the way up, the same trick [FocusMarked] and [RemotePress] play
        // either side of it.
        return Focus(
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          onKeyEvent: (node, event) => walkBlock(event),
          child: RemotePress(
            onTap: _toggle,
            child: FocusMarked(
              borderRadius: TvDescription.radius,
              // A button to a screen reader: what it is called is the plot,
              // and what can be done is press it. A [Readout] is the other
              // half of that sentence: focusable, and explicitly not a
              // button.
              child: Semantics(
                button: true,
                child: InkWell(
                  onTap: _toggle,
                  borderRadius: TvDescription.radius,
                  child: padded,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
