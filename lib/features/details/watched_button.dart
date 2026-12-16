import 'package:material_ui/material_ui.dart';

/// Whether a film is watched, and the way to say it is or is not: a check
/// beside the bookmark on the details page, before the faces. A television
/// draws it in its row of buttons under the plot (`TvTitleButtons`), with
/// these tooltips.
///
/// Films only. A series' watched state is which episodes, and its episode
/// list is where that is seen and changed.
///
/// It is drawn the way the faces are ([IconButton.filled],
/// `face_buttons.dart`): an outlined check when unwatched, a filled check on
/// the accent disc when watched. Pressing it sends stremio-core's
/// `MetaItemMarkAsWatched` with the other value. That also works for a film
/// the library has never seen (it makes the temporary item a finished
/// playback would).
abstract final class WatchedButton {
  static const String markTooltip = 'Mark as watched';
  static const String watchedTooltip = 'Watched, press to clear';

  /// The button. [focusNode] is for a television, where the ring is put on
  /// by hand around it.
  static Widget of({
    required bool watched,
    required ValueChanged<bool> onWatched,
    FocusNode? focusNode,
  }) => IconButton.filled(
    focusNode: focusNode,
    tooltip: watched ? watchedTooltip : markTooltip,
    isSelected: watched,
    icon: const Icon(Icons.check_circle_outline),
    selectedIcon: const Icon(Icons.check_circle),
    onPressed: () => onWatched(!watched),
  );
}
