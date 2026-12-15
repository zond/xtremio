import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/credits/tmdb_logo.dart';
import 'package:xtremio/features/settings/settings_screen.dart';

import '../../support/explained.dart';
import '../../support/fake_core_client.dart';
import '../../support/fixtures.dart';

/// TMDB's terms ask an app that shows its data to name it and to carry its
/// notice. Settings does, under About.
void main() {
  testWidgets('Settings names TMDB and carries its notice, word for word', (
    tester,
  ) async {
    final core = FakeCoreClient(
      state: {CoreField.ctx: loadCtxLoggedOutFixture()},
    );
    await tester.pumpWidget(
      CoreScope(
        client: core,
        child: const MaterialApp(home: SettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    final tile = find.byKey(const ValueKey('setting-tmdb'));
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.descendant(of: tile, matching: find.text('Cast and crew from TMDB')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: tile,
        matching: find.text(
          'This application uses TMDB and the TMDB APIs but is not '
          'endorsed, certified, or otherwise approved by TMDB.',
        ),
      ),
      findsOneWidget,
    );

    // Its logo too, as its terms ask: on the tile, and a small thing beside
    // the words.
    final logo = find.descendant(of: tile, matching: find.byType(TmdbLogo));
    expect(logo, findsOneWidget);
    expect(tester.getSize(logo).height, lessThanOrEqualTo(24));
    expect(
      tester.getSize(logo).width,
      lessThan(tester.getSize(tile).width / 4),
    );

    await openExplanation(tester, 'Cast and crew from TMDB');
    expect(
      inExplanation(
        'The full cast and crew of a title, and the page about a person, '
        'come from TMDB. It is a film database that its users write.',
      ),
      findsOneWidget,
    );
  });
}
