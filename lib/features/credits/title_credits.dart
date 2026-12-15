/// The credits one details screen shows: the names the title carries, and
/// the server's whole list once somebody has asked to see it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../core/core.dart';
import 'credits.dart';
import 'xtremio_credits.dart';

/// Supplies where the app asks for cast, crew and people, so a test can
/// answer what the server would without a network. Without one, the app
/// asks the xtremio-xervice server ([XtremioCredits]).
class CreditsScope extends InheritedWidget {
  const CreditsScope({super.key, required this.provider, required super.child});

  final CreditsProvider provider;

  static CreditsProvider of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<CreditsScope>()?.provider ??
      XtremioCredits();

  @override
  bool updateShouldNotify(CreditsScope oldWidget) =>
      provider != oldWidget.provider;
}

/// One title's credits, for as long as its details screen is up.
///
/// **The server is asked only when somebody opens the list** ([ask]), and
/// answers once. Most visits to a title never look at its credits, and the
/// first ask of a title anywhere costs the server a fetch it is rationed
/// on. An ask that failed is made again the next time the list is opened.
///
/// **The list is never worse than the title's own.** Until the server has
/// answered, and whenever it fails or lists nobody, [shown] is the names
/// the title's metadata carries.
final class TitleCredits extends ChangeNotifier {
  TitleCredits({required this.type, required this.id, required this.provider});

  final String type;
  final String id;
  final CreditsProvider provider;

  /// The names the title itself carries ([creditsOf]). Set by the screen
  /// each time it builds: the metadata arrives after the screen does.
  List<Credit> get own => _own;
  List<Credit> _own = const [];

  set own(List<Credit> names) {
    if (listEquals(_own, names)) return;
    _own = names;
    _shown = null;
  }

  /// [shown], worked out once for each list it is worked out from: the
  /// row tells a list that has changed from one that has not by which
  /// list it is handed.
  List<Credit>? _shown;

  List<Credit>? _full;

  /// An ask is on its way.
  bool _asking = false;

  /// The server has said all it will: its list, nobody, or that it knows
  /// no such title. Nothing more is asked.
  bool _settled = false;

  bool _disposed = false;

  /// What the row draws, in the order it draws them ([leadingFirst]).
  List<Credit> get shown => _shown ??= leadingFirst(_full ?? _own, type: type);

  /// Whether [shown] is the server's list.
  bool get isFull => _full != null;

  /// Whether the row keeps a face's room on every card from the start:
  /// the server is one that is asked about this title, and its list has
  /// faces. A row that grew when the list landed pushed everything under
  /// it down the page. After a failure the room stays, empty: a row that
  /// shrank back would move the page a second time.
  bool get keepsFaceRoom => creditsAskable(type: type, id: id);

  /// The viewer has opened the list: asks the server for the whole of it.
  ///
  /// Call it once for each time the list is opened. An ask that failed is
  /// made again by the next opening, so a server that was out of reach is
  /// tried again without leaving the title. Nothing is asked while an ask
  /// is on its way, nor once the server has answered, nor about a title
  /// the server does not answer for.
  ///
  /// Safe to call from a build: nothing is notified before the answer.
  void ask() {
    if (_asking || _settled) return;
    if (!creditsAskable(type: type, id: id)) {
      _settled = true;
      return;
    }
    _asking = true;
    unawaited(_fetch());
  }

  Future<void> _fetch() async {
    final List<Credit> credits;
    try {
      credits = await provider.credits(type: type, id: id);
    } on CreditsFailure catch (failure) {
      DiagnosticsLog.info('credits', 'no credits for $type $id: $failure');
      _asking = false;
      // A title the server does not know is not one to ask about again.
      _settled = failure.unknown;
      return;
    } on Object catch (error) {
      DiagnosticsLog.info(
        'credits',
        'no credits for $type $id: ${error.runtimeType}',
      );
      _asking = false;
      return;
    }
    _asking = false;
    _settled = true;
    // Nobody listed is not a better list than the title's own.
    if (_disposed || credits.isEmpty) return;
    _full = credits;
    _shown = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
