import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xtremio/app.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/credits/person_screen.dart';
import 'package:xtremio/features/credits/title_credits.dart';
import 'package:xtremio/features/credits/xtremio_credits.dart';
import 'package:xtremio/features/discover/catalog_rows.dart';
import 'package:xtremio/features/player/player_screen.dart';

import '../support/fake_core_client.dart';
import '../support/fake_credits_provider.dart';

/// A phone turned on its side with three-button navigation has the bar at
/// one side, and a page ran under its buttons there.
void main() {
  const screen = Size(900, 400);
  const bar = 48.0;

  /// The bar at the right (turned one way) or at the left (the other).
  void turned(WidgetTester tester, {required bool barOnTheLeft}) {
    tester.view.physicalSize = screen;
    tester.view.devicePixelRatio = 1;
    final padding = barOnTheLeft
        ? const FakeViewPadding(left: bar)
        : const FakeViewPadding(right: bar);
    tester.view.padding = padding;
    tester.view.viewPadding = padding;
    addTearDown(tester.view.reset);
  }

  Person person() => Person(
    id: 55934,
    name: 'Taika Waititi',
    born: '1975-08-16',
    birthplace: 'Wellington, New Zealand',
    biography: 'Taika Waititi is a filmmaker. ${'He makes films. ' * 30}',
    partial: false,
    sections: [
      PersonSection(
        key: 'directing',
        label: 'Director',
        titles: [
          for (var i = 0; i < 12; i++)
            PersonTitle(
              id: 'tt${100 + i}',
              type: 'movie',
              name: 'Directed $i',
              year: 2020 - i,
            ),
        ],
      ),
    ],
  );

  /// A person's page pushed over a home page, under the theme the app runs
  /// under on a phone.
  Future<void> personPage(WidgetTester tester) async {
    final answer = Completer<Person>()..complete(person());
    await tester.pumpWidget(
      CreditsScope(
        provider: FakeCreditsProvider(people: [answer]),
        child: CoreScope(
          client: FakeCoreClient(),
          child: MaterialApp(
            theme: XtremioApp.themeFor(isTv: false),
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const PersonScreen(
                          id: 55934,
                          name: 'Taika Waititi',
                        ),
                      ),
                    ),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byType(PosterRows), findsOneWidget);
  }

  for (final barOnTheLeft in [false, true]) {
    final side = barOnTheLeft ? 'left' : 'right';
    testWidgets('a person\'s page keeps clear of a navigation bar at the '
        '$side', (tester) async {
      turned(tester, barOnTheLeft: barOnTheLeft);
      await personPage(tester);

      final clear = barOnTheLeft
          ? const Rect.fromLTRB(bar, 0, 900, 400)
          : const Rect.fromLTRB(0, 0, 900 - bar, 400);
      for (final finder in [
        find.textContaining('Taika Waititi is a filmmaker'),
        find.byType(PosterRows),
      ]) {
        final rect = tester.getRect(finder);
        expect(rect.left, greaterThanOrEqualTo(clear.left), reason: '$finder');
        expect(rect.right, lessThanOrEqualTo(clear.right), reason: '$finder');
      }
    });
  }

  /// A page that fills whatever room it is given.
  Widget pageApp({String? name}) => MaterialApp(
    theme: XtremioApp.themeFor(isTv: false),
    onGenerateRoute: (settings) => MaterialPageRoute<void>(
      settings: RouteSettings(name: name),
      builder: (_) => const _Page(),
    ),
  );

  testWidgets('a page already up moves clear when the phone turns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(pageApp());
    expect(tester.getRect(find.byType(_Page)).right, 400);

    turned(tester, barOnTheLeft: false);
    await tester.pump();
    expect(tester.getRect(find.byType(_Page)).right, 900 - bar);
  });

  testWidgets('the strip beside the page is the screen\'s background, not '
      'a black band', (tester) async {
    turned(tester, barOnTheLeft: false);
    await tester.pumpWidget(pageApp());

    final ground = XtremioApp.themeFor(isTv: false).scaffoldBackgroundColor;
    final strip = find.ancestor(
      of: find.byType(_Page),
      matching: find.byWidgetPredicate(
        (widget) => widget is ColoredBox && widget.color == ground,
      ),
    );
    expect(strip, findsOneWidget);
    expect(tester.getRect(strip).width, 900);
  });

  test('the phone\'s theme is equal to itself, so a rebuild animates '
      'nothing', () {
    expect(XtremioApp.themeFor(isTv: false), XtremioApp.themeFor(isTv: false));
  });

  testWidgets('the player still reaches the sides', (tester) async {
    turned(tester, barOnTheLeft: false);
    await tester.pumpWidget(pageApp(name: PlayerScreen.routeName));

    expect(tester.getRect(find.byType(_Page)).right, 900);
  });
}

class _Page extends StatelessWidget {
  const _Page();

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.black);
}
