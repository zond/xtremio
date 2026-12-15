/// The credits one details screen shows: the names the title carries, and
/// the server's whole list once somebody has asked to see it.
library;

import 'dart:async';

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
/// once. Most visits to a title never look at its credits, and the first
/// ask of a title anywhere costs the server a fetch it is rationed on.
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
  List<Credit> own = const [];

  List<Credit>? _full;
  bool _asked = false;
  bool _disposed = false;

  /// What the row draws.
  List<Credit> get shown => _full ?? own;

  /// Whether [shown] is the server's list.
  bool get isFull => _full != null;

  /// Asks the server for the whole list, the first time it is called. A
  /// title the server does not answer for is not asked about.
  ///
  /// Safe to call from a build: nothing is notified before the answer.
  void ask() {
    if (_asked) return;
    _asked = true;
    if (!creditsAskable(type: type, id: id)) return;
    unawaited(_fetch());
  }

  Future<void> _fetch() async {
    final List<Credit> credits;
    try {
      credits = await provider.credits(type: type, id: id);
    } on CreditsFailure catch (failure) {
      DiagnosticsLog.info('credits', 'no credits for $type $id: $failure');
      return;
    } on Object catch (error) {
      DiagnosticsLog.info(
        'credits',
        'no credits for $type $id: ${error.runtimeType}',
      );
      return;
    }
    // Nobody listed is not a better list than the title's own.
    if (_disposed || credits.isEmpty) return;
    _full = credits;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
