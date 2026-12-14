/// Filter controls shared by the screens that browse an engine-filtered
/// list (Discover's `CatalogWithFilters`, the Library's
/// `LibraryWithFilters`).
///
/// They are stateless on purpose: every option carries the request the
/// engine attached to it, a tap hands that request to `onSelect` verbatim,
/// and the control re-renders from the next state's `selected` flags. No
/// selection is tracked here.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../shell/device_profile.dart';
import 'back_rung.dart';
import 'focusable_tile.dart';
import 'tv_ladder.dart';
import 'tv_row_ends.dart';

/// One selectable entry of a filter: what to show, whether the engine flags
/// it as the current one, and the request to dispatch to select it.
final class FilterOption<R> {
  const FilterOption({
    required this.label,
    required this.selected,
    required this.request,
    this.group,
  });

  /// Display-ready label.
  final String label;
  final bool selected;
  final R request;

  /// What this option is listed under, in a menu that groups its entries:
  /// Discover's catalogs are grouped by the addon that provides them, since
  /// a profile of a dozen addons offers a list nobody can read and two
  /// addons may both call a catalog `Popular`.
  ///
  /// Null in a menu that does not group. Options that share one are
  /// expected to arrive together: a header is drawn wherever this changes
  /// from the option before, so an interleaved list would repeat it.
  final String? group;
}

/// The options as a segmented button (wide layouts).
class FilterSegments<R> extends StatelessWidget {
  const FilterSegments({
    super.key,
    required this.options,
    required this.onSelect,
  });

  /// From this width on, a screen's types are a segmented button rather
  /// than [FilterChips].
  static const double breakpoint = 720;

  final List<FilterOption<R>> options;
  final ValueChanged<R> onSelect;

  @override
  Widget build(BuildContext context) {
    // A television's band holds the types beside other controls, and a
    // label that wrapped to a second line there would grow the band and
    // push the rows under it down: one line, cut short at its end where
    // the band is too narrow.
    final isTv = DeviceScope.isTv(context);
    return SegmentedButton<int>(
      showSelectedIcon: false,
      segments: [
        for (final (index, option) in options.indexed)
          ButtonSegment(
            value: index,
            label: isTv
                ? Text(
                    option.label,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                  )
                : Text(option.label),
          ),
      ],
      selected: {
        for (final (index, option) in options.indexed)
          if (option.selected) index,
      },
      emptySelectionAllowed: true,
      onSelectionChanged: (selection) {
        if (selection.isNotEmpty) onSelect(options[selection.first].request);
      },
    );
  }
}

/// The options as choice chips (narrow layouts).
///
/// Each chip is wrapped as well as left to the theme's focus floor. The floor's
/// *fill* does reach a chip: `RawChip` builds an `InkWell` with no focus colour
/// of its own, so it falls through to `ThemeData.focusColor` like any list row.
/// Its *stroke* cannot. A `ChipThemeData` does take a per-state side, but
/// `ChipThemeData.lerp` then resolves it for the empty state and dereferences
/// it. So a border that exists only while focused throws the first time the
/// emphasis is changed. A fill alone is what a chip on a busy row of chips has,
/// and the ring is the outline it cannot be given. See `FocusTheme`.
class FilterChips<R> extends StatelessWidget {
  const FilterChips({super.key, required this.options, required this.onSelect});

  final List<FilterOption<R>> options;
  final ValueChanged<R> onSelect;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    children: [
      for (final option in options)
        FocusMarked(
          borderRadius: FocusMarked.stadium,
          child: ChoiceChip(
            label: Text(option.label),
            selected: option.selected,
            onSelected: (_) {
              if (!option.selected) onSelect(option.request);
            },
          ),
        ),
    ],
  );
}

/// Whether [options] at [index] opens a group, and so is drawn under a
/// heading naming it.
bool _headsGroup<R>(List<FilterOption<R>> options, int index) {
  final group = options[index].group;
  return group != null && (index == 0 || options[index - 1].group != group);
}

/// A read-only dropdown over [options]; the selected one is the entry the
/// engine flagged, so a new state moves the selection without local state.
///
/// On a TV ([DeviceScope.isTv]) it is a button that opens a menu instead
/// ([_FilterMenuButton]). A [DropdownMenu] that cannot take focus itself
/// is a text field whose only focusable part is its trailing arrow. The
/// menu it opens highlights entries in step with the arrow keys but
/// picks one only on Enter, which a remote does not send.
class FilterMenu<R> extends StatelessWidget {
  const FilterMenu({
    super.key,
    required this.label,
    required this.options,
    required this.onSelect,
    this.icon,
  });

  final String label;
  final List<FilterOption<R>> options;
  final ValueChanged<R> onSelect;

  /// On a television, draws the button as this icon alone, for a band with
  /// no room for the words. The words ("Label: selected") become its
  /// tooltip and its name for a screen reader, and the open menu marks the
  /// selected entry with a check. Off a television it changes nothing.
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    int? selectedIndex;
    for (final (index, option) in options.indexed) {
      if (option.selected) {
        selectedIndex = index;
        break;
      }
    }
    if (DeviceScope.isTv(context)) {
      return _FilterMenuButton<R>(
        label: label,
        options: options,
        selectedIndex: selectedIndex,
        onSelect: onSelect,
        icon: icon,
      );
    }
    return DropdownMenu<int>(
      // A new option list (another type or catalog) gets a fresh menu, so
      // its text never shows an entry that no longer exists.
      key: ValueKey(
        Object.hashAll([
          label,
          for (final option in options) ...[option.label, option.group],
        ]),
      ),
      label: Text(label),
      initialSelection: selectedIndex,
      requestFocusOnTap: false,
      inputDecorationTheme: const InputDecorationTheme(
        isDense: true,
        border: OutlineInputBorder(),
        constraints: BoxConstraints(maxHeight: 44),
      ),
      dropdownMenuEntries: [
        for (final (index, option) in options.indexed) ...[
          // A heading, which is an entry that cannot be chosen: the value
          // is negative so it can never collide with an option's index.
          if (_headsGroup(options, index))
            DropdownMenuEntry(
              value: -index - 1,
              label: option.group!,
              enabled: false,
            ),
          DropdownMenuEntry(value: index, label: option.label),
        ],
      ],
      onSelected: (index) {
        if (index == null || index < 0) return;
        if (!options[index].selected) onSelect(options[index].request);
      },
    );
  }
}

/// [FilterMenu] for a remote: a button reading "Label: selected" that opens
/// a [MenuAnchor] of one focusable [MenuItemButton] per option.
///
/// Opening puts focus on the selected entry (the first, when none is), so
/// up and down start from where the engine is. The menu keeps the D-pad
/// inside itself. Select picks the focused entry (or just closes, on the
/// one already selected) and hands focus back to the button. The remote's
/// BACK is a route pop, which would leave the screen with the menu still
/// drawn. While the menu is open, a [BackRung] turns BACK into closing it.
class _FilterMenuButton<R> extends StatefulWidget {
  const _FilterMenuButton({
    required this.label,
    required this.options,
    required this.selectedIndex,
    required this.onSelect,
    this.icon,
  });

  final String label;
  final List<FilterOption<R>> options;
  final int? selectedIndex;
  final ValueChanged<R> onSelect;

  /// [FilterMenu.icon].
  final IconData? icon;

  @override
  State<_FilterMenuButton<R>> createState() => _FilterMenuButtonState<R>();
}

class _FilterMenuButtonState<R> extends State<_FilterMenuButton<R>> {
  final MenuController _controller = MenuController();
  final FocusNode _button = FocusNode(debugLabel: 'filter menu');
  bool _open = false;

  @override
  void dispose() {
    _button.dispose();
    super.dispose();
  }

  void _setOpen(bool open) {
    if (mounted && open != _open) setState(() => _open = open);
  }

  @override
  Widget build(BuildContext context) {
    final selectedIndex = widget.selectedIndex;
    final selected = selectedIndex == null
        ? null
        : widget.options[selectedIndex].label;
    final words = selected == null
        ? widget.label
        : '${widget.label}: $selected';
    return BackRung(
      active: _open,
      onBack: _controller.close,
      child: MenuAnchor(
        controller: _controller,
        childFocusNode: _button,
        onOpen: () => _setOpen(true),
        onClose: () => _setOpen(false),
        menuChildren: [
          for (final (index, option) in widget.options.indexed) ...[
            // A heading and not a stop: it takes no focus, so the D-pad
            // walks from the last entry of one group to the first of the
            // next without a dead press in between.
            if (_headsGroup(widget.options, index))
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
                child: Text(
                  option.group!,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            MenuItemButton(
              autofocus: index == (selectedIndex ?? 0),
              // An icon-only button says nothing of the selection, so the
              // menu does.
              leadingIcon: widget.icon == null
                  ? null
                  : Icon(option.selected ? Icons.check : null),
              onPressed: () {
                if (!option.selected) widget.onSelect(option.request);
              },
              child: Text(option.label),
            ),
          ],
        ],
        // A [MenuAnchor] keeps arrow-key shortcuts installed around its
        // button while the menu is shut, which move focus by geometry
        // before any row this button sits in can answer the press. So an
        // up or down made on the shut button is offered to the enclosing
        // ladder row first ([TvLadderRow.moveFrom]), and a left or right to
        // the row's ends ([TvRowEnds.endFrom]). Every press while the menu
        // is open is left to the anchor.
        builder: (context, controller, _) => Focus(
          canRequestFocus: false,
          skipTraversal: true,
          includeSemantics: false,
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent || controller.isOpen) {
              return KeyEventResult.ignored;
            }
            final key = event.logicalKey;
            final left = key == LogicalKeyboardKey.arrowLeft;
            if (left || key == LogicalKeyboardKey.arrowRight) {
              return TvRowEnds.endFrom(context, left: left)
                  ? KeyEventResult.handled
                  : KeyEventResult.ignored;
            }
            final up = key == LogicalKeyboardKey.arrowUp;
            if (!up && key != LogicalKeyboardKey.arrowDown) {
              return KeyEventResult.ignored;
            }
            return TvLadderRow.moveFrom(context, up: up)
                ? KeyEventResult.handled
                : KeyEventResult.ignored;
          },
          child: widget.icon != null
              ? IconButton(
                  focusNode: _button,
                  tooltip: words,
                  onPressed: () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
                  icon: Icon(widget.icon),
                )
              : OutlinedButton.icon(
                  focusNode: _button,
                  onPressed: () => controller.isOpen
                      ? controller.close()
                      : controller.open(),
                  iconAlignment: IconAlignment.end,
                  icon: const Icon(Icons.arrow_drop_down),
                  label: Text(words),
                ),
        ),
      ),
    );
  }
}
