import 'dart:io';

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/credits/person_screen.dart';
import 'package:xtremio/features/credits/title_credits.dart';
import 'package:xtremio/features/credits/xtremio_credits.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/widgets/poster_tile.dart';

import '../../support/fake_core_client.dart';
import '../../support/fake_credits_provider.dart';
import '../../support/fake_prefs_client.dart';
import '../../support/fixtures.dart';
import '../../support/tv.dart';

/// Whether what a person did on a title can be read under its poster, in
/// the letters a device draws.
///
/// A file of its own because of the font. Every other test measures text
/// in the test font, whose letters are all one square: a word's width
/// there says nothing about whether "Executive Producer" fits under a
/// poster. This loads the font the app is drawn in, which stays loaded for
/// the rest of the file.
///
/// What the lines say is `xtremio_credits_test.dart` and
/// `person_screen_test.dart`.

/// The longest things a tile has had to say, from real pages.
const parts = ['Nelson Mandela (voice)', 'Blackbeard', 'Viago'];
// The shorter of the two is last: a row is as tall as its longest part,
// not its last.
const jobs = ['Co-Producer', 'Executive Producer'];
const writing = ['Screenplay, Story', 'Screenplay'];

DateTime today() => DateTime(2026, 12, 15);

Person somebody() => Person(
  id: 7,
  name: 'Somebody',
  sections: [
    for (final (at, (key, label, roles)) in [
      ('acting', 'Actor', parts),
      ('producing', 'Producer', jobs),
      ('writing', 'Writer', writing),
    ].indexed)
      PersonSection(
        key: key,
        label: label,
        titles: [
          for (final (n, role) in roles.indexed)
            PersonTitle(
              id: 'tt$at$n',
              type: 'movie',
              name: 'Title $at $n',
              role: role,
              year: 2003 + n,
            ),
        ],
      ),
  ],
);

/// The font a phone and a television draw the app in, from the Flutter
/// that is running the test.
Future<void> loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  expect(root, isNotNull, reason: 'flutter test sets FLUTTER_ROOT');
  final file = File(
    '$root/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf',
  );
  expect(file.existsSync(), isTrue, reason: 'no Roboto at ${file.path}');
  final bytes = file.readAsBytesSync();
  await (FontLoader(
    'Roboto',
  )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
}

void main() {
  // Before any test has drawn anything: a font that lands under a drawn
  // page asks it to lay itself out again, a frame nobody pumps.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadRoboto();
  });

  Future<void> mount(WidgetTester tester, {required bool onTv}) async {
    if (onTv) {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
    } else {
      // A phone held upright.
      useScreen(tester, const Size(412, 915));
    }
    final prefs = AppPrefs(client: FakePrefsClient());
    addTearDown(prefs.dispose);
    await prefs.load();
    final core = FakeCoreClient(
      state: {CoreField.metaDetails: loadMetaDetailsFixture()},
    );
    final Widget screen = CreditsScope(
      provider: FakeCreditsProvider(people: [somebody()]),
      child: CoreScope(
        client: core,
        child: PrefsScope(
          prefs: prefs,
          child: const MaterialApp(
            home: PersonScreen(id: 7, name: 'Somebody', now: today),
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      onTv ? DeviceScope(profile: tv, child: screen) : screen,
    );
    await tester.pumpAndSettle();
  }

  /// What is drawn of [role]: every letter of it, inside its tile.
  void expectWholeUnderItsPoster(WidgetTester tester, String role) {
    final text = find.text(role);
    expect(text, findsOneWidget, reason: role);
    final drawn = tester.renderObject<RenderParagraph>(
      find.descendant(of: text, matching: find.byType(RichText)),
    );
    // The letters are the font's, not the test font's squares, each as
    // wide as the text is tall.
    final letters = drawn.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: 4),
    );
    final size = drawn.textScaler.scale(drawn.text.style!.fontSize!);
    expect(
      letters.last.right - letters.first.left,
      lessThan(4 * size * 0.75),
      reason: 'drawn in the test font, so this measures nothing',
    );
    expect(drawn.didExceedMaxLines, isFalse, reason: '"$role" is cut');
    // Every line is inside the room the tile keeps for it.
    final tile = tester.getRect(
      find.ancestor(of: text, matching: find.byType(PosterTile)),
    );
    final box = tester.getRect(text);
    expect(box.bottom, lessThanOrEqualTo(tile.bottom), reason: role);
    expect(box.right, lessThanOrEqualTo(tile.right), reason: role);
    final last = drawn.getPositionForOffset(
      Offset(drawn.size.width, drawn.size.height - 1),
    );
    expect(last.offset, role.length, reason: '"$role" ends early');
  }

  for (final onTv in [false, true]) {
    testWidgets('${onTv ? 'a television' : 'a phone'} shows the whole of '
        'what they did under each poster, and the year over it', (
      tester,
    ) async {
      await mount(tester, onTv: onTv);

      for (final role in [...parts, ...jobs, ...writing]) {
        await tester.scrollUntilVisible(
          find.text(role),
          100,
          scrollable: find.byType(Scrollable).first,
        );
        expectWholeUnderItsPoster(tester, role);
      }
      // The year is a line of its own, whole.
      final year = find.text('2003');
      expect(year, findsWidgets);
      final drawn = tester.renderObject<RenderParagraph>(
        find.descendant(of: year.first, matching: find.byType(RichText)),
      );
      expect(drawn.didExceedMaxLines, isFalse);
    });
  }

  testWidgets('every tile of a row is one height, the one with the '
      'longest part and the one with the shortest', (tester) async {
    await mount(tester, onTv: false);

    Rect tileOf(String role) => tester.getRect(
      find.ancestor(of: find.text(role), matching: find.byType(PosterTile)),
    );
    expect(tileOf('Nelson Mandela (voice)').height, tileOf('Viago').height);
    expect(tileOf('Nelson Mandela (voice)').top, tileOf('Viago').top);
    // And the posters over them are one size.
    Size posterOf(String role) => tester.getSize(
      find.descendant(
        of: find.ancestor(
          of: find.text(role),
          matching: find.byType(PosterTile),
        ),
        matching: find.byType(PosterImage),
      ),
    );
    expect(posterOf('Nelson Mandela (voice)'), posterOf('Viago'));
  });
}
