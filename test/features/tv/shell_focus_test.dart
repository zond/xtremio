import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/discover/discover_screen.dart';
import 'package:xtremio/features/library/library_screen.dart';
import 'package:xtremio/features/search/search_screen.dart';
import 'package:xtremio/features/settings/settings_screen.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/shell/root_shell.dart';
import 'package:xtremio/shell/tv_text_entry.dart';
import 'package:xtremio/widgets/focusable_tile.dart';
import 'package:xtremio/widgets/tv_text_field.dart';

import '../../support/fake_core_client.dart';
import '../../support/fixtures.dart';
import '../../support/text_entry.dart';
import '../../support/tv.dart';

/// A core with the Discover, Library and Search tabs all able to settle.
FakeCoreClient fakeCore({Map<String, dynamic>? continueWatching}) =>
    FakeCoreClient(
      state: {
        CoreField.board: loadBoardFixture(),
        CoreField.continueWatchingPreview:
            continueWatching ?? loadContinueWatchingFixture(),
        CoreField.library: loadLibraryFixture(),
        CoreField.ctx: loadCtxLoggedOutFixture(),
        CoreField.search: {
          'selected': null,
          'catalogs': <Object>[],
          'catalogLabels': <Object>[],
        },
      },
    );

/// The shell as the app mounts it, on [device].
Widget harness(FakeCoreClient core, {DeviceProfile device = tv}) => DeviceScope(
  profile: device,
  child: CoreScope(
    client: core,
    child: const MaterialApp(home: RootShell()),
  ),
);

/// The widget with primary focus sits under a [T].
bool focusIn<T extends Widget>() =>
    FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<T>() !=
    null;

/// The name on the tile holding primary focus, null when focus is elsewhere.
String? focusedTileName(WidgetTester tester) {
  final context = FocusManager.instance.primaryFocus?.context;
  final tile = context?.findAncestorWidgetOfExactType<FocusableTile>();
  if (tile == null) return null;
  final texts = find.descendant(
    of: find.byWidget(tile),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(texts.first).data;
}

/// The label of the rail destination holding primary focus, null when focus
/// is not on a destination.
String? focusedRailLabel(WidgetTester tester) {
  final context = FocusManager.instance.primaryFocus?.context;
  if (context?.findAncestorWidgetOfExactType<NavigationRail>() == null) {
    return null;
  }
  final texts = find.descendant(
    of: find.byWidget(context!.widget),
    matching: find.byType(Text),
  );
  return tester.widget<Text>(texts.first).data;
}

/// Discover's first catalog row (Cinemeta Popular movies), by name.
List<String> popularNames() => [
  for (final item in CatalogsWithExtraState.fromJson(
    loadBoardFixture(),
  ).rows.first.items)
    item.name,
];

/// Walks focus from wherever it is to the rail's first destination
/// (Discover).
Future<void> focusRailTop(WidgetTester tester) async {
  while (!focusIn<NavigationRail>()) {
    await press(tester, LogicalKeyboardKey.arrowLeft);
  }
  for (var i = 0; i < 5; i++) {
    await press(tester, LogicalKeyboardKey.arrowUp);
  }
  expect(focusIn<NavigationRail>(), isTrue);
}

/// Walks focus from wherever it is to the rail's Search destination.
Future<void> focusSearchDestination(WidgetTester tester) async {
  await focusRailTop(tester);
  await press(tester, LogicalKeyboardKey.arrowDown);
  expect(focusedRailLabel(tester), 'Search');
}

void main() {
  testWidgets('a TV gets the rail whatever its width', (tester) async {
    useScreen(tester, const Size(400, 800));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('a phone at the same width keeps the bottom bar', (tester) async {
    useScreen(tester, const Size(400, 800));
    await tester.pumpWidget(
      harness(fakeCore(), device: DeviceProfile.fallback),
    );
    await tester.pumpAndSettle();

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
  });

  testWidgets('focus starts on the first tile of Discover', (tester) async {
    useScreen(tester, const Size(1280, 720));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();

    // The continue-watching row is first; its one item is the movie.
    expect(focusIn<DiscoverScreen>(), isTrue);
    expect(focusedTileName(tester), 'Night of the Living Dead');
  });

  testWidgets('left from the body\'s first column reaches the rail, right '
      'from the rail enters the body', (tester) async {
    useScreen(tester, const Size(1280, 720));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();
    expect(focusIn<DiscoverScreen>(), isTrue);

    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusIn<NavigationRail>(), isTrue);
    expect(focusIn<DiscoverScreen>(), isFalse);

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusIn<DiscoverScreen>(), isTrue);
    expect(focusIn<NavigationRail>(), isFalse);

    // And back once more, from a tile further down.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTileName(tester), popularNames().first);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusIn<NavigationRail>(), isTrue);

    // Tab walks the rail as one group: from its last destination it moves
    // on to the body rather than to a tile in between.
    await focusRailTop(tester);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.tab);
      expect(focusIn<NavigationRail>(), isTrue, reason: 'tab $i');
    }
    await press(tester, LogicalKeyboardKey.tab);
    expect(focusIn<DiscoverScreen>(), isTrue);
  });

  testWidgets('select on a rail destination switches the tab and enters the '
      'new body, at its top left', (tester) async {
    useScreen(tester, const Size(1280, 720));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();

    await focusRailTop(tester);
    for (var i = 0; i < 2; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(find.byType(DiscoverScreen), findsNothing);
    expect(focusIn<LibraryScreen>(), isTrue);
    expect(focusIn<NavigationRail>(), isFalse);
    // The first stop is where reading starts: the first of the types on
    // the band, not a button at the band's far end.
    expect(focusIn<SegmentedButton<int>>(), isTrue);
    final stop = FocusManager.instance.primaryFocus!.rect;
    final tab = tester.getRect(find.byType(LibraryScreen));
    expect(stop.left - tab.left, lessThan(40));
    expect(stop.top - tab.top, lessThan(40));

    // Left is the rail, and right from it the stop left.
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedRailLabel(tester), 'Library');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(FocusManager.instance.primaryFocus!.rect, stop);
  });

  testWidgets('tapping a destination while a tile is focused enters its tab '
      'as a select does', (tester) async {
    useScreen(tester, const Size(1280, 720));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();
    expect(focusIn<DiscoverScreen>(), isTrue);

    // A touch remote or mouse taps the rail without focusing it first. The
    // Library has nothing to restore, so focus goes to its first stop, as
    // it does after a select on the rail, rather than sit on the tab's
    // bare scope where nothing shows it.
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(focusIn<SegmentedButton<int>>(), isTrue);

    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedRailLabel(tester), 'Library');
  });

  testWidgets('coming back to a tab restores the tile that was focused', (
    tester,
  ) async {
    useScreen(tester, const Size(1280, 720));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();
    final popular = popularNames();

    // Down into the Popular row, right to its second tile.
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedTileName(tester), popular[1]);

    // Switch tabs by tapping the rail so focus leaves the tile exactly where
    // it is (walking left with the D-pad would first retrace the arrow-right
    // step, as directional traversal does, and remember the first tile).
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(find.byType(LibraryScreen), findsOneWidget);
    expect(focusedTileName(tester), isNull);

    await tester.tap(find.text('Discover'));
    await tester.pumpAndSettle();

    expect(find.byType(DiscoverScreen), findsOneWidget);
    expect(focusIn<DiscoverScreen>(), isTrue);
    expect(focusedTileName(tester), popular[1]);
  });

  testWidgets('with the D-pad the tile focus left from is the one restored', (
    tester,
  ) async {
    useScreen(tester, const Size(1280, 720));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();
    final popular = popularNames();

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTileName(tester), popular[0]);
    await focusRailTop(tester);
    for (var i = 0; i < 2; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(LibraryScreen), findsOneWidget);
    // The Library took the remote in: left is its destination again.
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedRailLabel(tester), 'Library');
    for (var i = 0; i < 2; i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    await press(tester, LogicalKeyboardKey.select);

    expect(find.byType(DiscoverScreen), findsOneWidget);
    expect(focusedTileName(tester), popular[0]);
  });

  testWidgets('select on the destination of the tab that is showing enters '
      'it on the tile left', (tester) async {
    useScreen(tester, const Size(1280, 720));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();
    final popular = popularNames();

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTileName(tester), popular[0]);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedRailLabel(tester), 'Discover');

    // At once: the tab is on screen, so there is no tile to wait for.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(focusIn<NavigationRail>(), isFalse);
    expect(focusedTileName(tester), popular[0]);
    await tester.pumpAndSettle();
    expect(focusedTileName(tester), popular[0]);
  });

  testWidgets('select on a tab whose remembered tile is gone enters it on '
      'the tile it starts on', (tester) async {
    useScreen(tester, const Size(1280, 720));
    final core = fakeCore();
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    final popular = popularNames();
    // Discover remembers the one item it is continuing.
    expect(focusedTileName(tester), 'Night of the Living Dead');

    await focusRailTop(tester);
    for (var i = 0; i < 2; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(LibraryScreen), findsOneWidget);
    // That item leaves while another tab is showing.
    core.setState(CoreField.continueWatchingPreview, {'items': <Object>[]});
    await tester.pumpAndSettle();

    await press(tester, LogicalKeyboardKey.arrowLeft);
    for (var i = 0; i < 2; i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    expect(focusedRailLabel(tester), 'Discover');
    await press(tester, LogicalKeyboardKey.select);

    expect(find.byType(DiscoverScreen), findsOneWidget);
    expect(find.text('Continue watching'), findsNothing);
    // Not left on the rail, and not on the type above the rows, which is
    // nearer the corner: the first poster, where Discover starts.
    expect(focusIn<NavigationRail>(), isFalse);
    expect(focusedTileName(tester), popular[0]);
  });

  testWidgets('a remembered tile built a frame after its tab is shown still '
      'takes the remote', (tester) async {
    useScreen(tester, const Size(1280, 720));
    final core = fakeCore();
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    final popular = popularNames();

    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedTileName(tester), popular[1]);
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    // The rows have not answered when Discover is next shown.
    core.setState(CoreField.board, {
      ...loadBoardFixture(),
      'catalogs': <Object>[],
      'catalogLabels': <Object>[],
    });
    await tester.pumpAndSettle();

    await press(tester, LogicalKeyboardKey.arrowLeft);
    for (var i = 0; i < 2; i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    expect(focusedRailLabel(tester), 'Discover');
    // One frame with the tab shown and no such tile in it, then the rows.
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(find.byType(DiscoverScreen), findsOneWidget);
    expect(find.text(popular[1]), findsNothing);
    expect(focusIn<NavigationRail>(), isTrue);
    core.setState(CoreField.board, loadBoardFixture());
    await tester.pumpAndSettle();

    // The tile left, not the first poster the remote would have been put
    // on had it not been waited for.
    expect(focusedTileName(tester), popular[1]);
  });

  testWidgets('a row arriving while the rail is focused leaves focus on the '
      'rail', (tester) async {
    useScreen(tester, const Size(1280, 720));
    final core = fakeCore(continueWatching: {'items': <Object>[]});
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    final popular = popularNames();
    expect(focusedTileName(tester), popular[0]);

    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusIn<NavigationRail>(), isTrue);

    // The continue-watching row appears above the Popular row, so every row
    // moves down one slot and the widgets that showed row n now show row
    // n - 1, among them the tile Discover remembers. That is a rebuild,
    // not a key press, so focus must stay where the user put it.
    core.setState(
      CoreField.continueWatchingPreview,
      loadContinueWatchingFixture(),
    );
    await tester.pumpAndSettle();
    expect(find.text('Continue watching'), findsOneWidget);

    expect(focusIn<NavigationRail>(), isTrue);
    expect(focusedTileName(tester), isNull);

    // Right from the rail still enters Discover on the remembered tile.
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusIn<DiscoverScreen>(), isTrue);
  });

  testWidgets('select on Search enters the field, and Back showing a tab '
      'stays on the rail', (tester) async {
    useScreen(tester, const Size(1280, 720));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();

    // Choosing a tab takes the remote into it, whichever tab it is. The
    // field takes focus without opening a keyboard: on a television select
    // is what types.
    await focusSearchDestination(tester);
    final calls = answerTextEntry('never asked for');
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(SearchScreen), findsOneWidget);
    expect(focusIn<TvTextField>(), isTrue);
    expect(calls, isEmpty);

    // Back is a step outward: the rail, then Discover, still on the rail.
    await systemBack(tester);
    expect(focusedRailLabel(tester), 'Search');
    await systemBack(tester);
    expect(find.byType(DiscoverScreen), findsOneWidget);
    expect(focusedRailLabel(tester), 'Discover');
  });

  testWidgets('the D-pad leaves the search field, full or empty', (
    tester,
  ) async {
    useScreen(tester, const Size(1280, 720));
    final core = fakeCore();
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    await focusSearchDestination(tester);
    await press(tester, LogicalKeyboardKey.select);
    expect(focusIn<TvTextField>(), isTrue);

    // Left is the way back to the rail, on the tab that is showing.
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedRailLabel(tester), 'Search');

    // Select is what types on a television: it opens the platform's own
    // text-entry screen, which comes back with the whole query.
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusIn<TvTextField>(), isTrue);
    final calls = answerTextEntry('night of the living dead');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settleTextEntry(tester);
    core.setState(CoreField.search, loadSearchFixture());
    await tester.pumpAndSettle();
    expect(calls.single.method, TvTextEntry.method);
    expect(find.byType(FocusableTile), findsWidgets);

    // And a field with text in it is no different: there is no caret for an
    // arrow key to walk, so nothing here can hold the D-pad.
    expect(focusIn<TvTextField>(), isTrue);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusIn<NavigationRail>(), isTrue);
  });

  testWidgets('right from a full search field passes the microphone and '
      'reaches Clear, and it presses', (tester) async {
    useScreen(tester, const Size(1280, 720));
    final core = fakeCore();
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    await focusSearchDestination(tester);
    await press(tester, LogicalKeyboardKey.select);
    expect(focusIn<TvTextField>(), isTrue);

    answerTextEntry('night of the living dead');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settleTextEntry(tester);
    core.setState(CoreField.search, loadSearchFixture());
    await tester.pumpAndSettle();
    expect(find.widgetWithIcon(IconButton, Icons.close), findsOneWidget);

    // The microphone at the field's right end comes first.
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'TvTextField voice');
    // The button is beside the field, so the D-pad walks to it, and it is
    // outside the field's RemotePress, so select is its own press rather
    // than another trip to the typing screen.
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(
      Focus.of(tester.element(find.byIcon(Icons.close))).hasPrimaryFocus,
      isTrue,
    );

    final calls = answerTextEntry('never asked for');
    await press(tester, LogicalKeyboardKey.select);
    expect(calls, isEmpty);
    expect(find.widgetWithIcon(IconButton, Icons.close), findsNothing);
    expect(
      tester.widget<TvTextField>(find.byType(TvTextField)).controller.text,
      isEmpty,
    );
  });

  testWidgets('down from the search field goes to the results', (tester) async {
    useScreen(tester, const Size(1280, 720));
    final core = fakeCore();
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    await focusSearchDestination(tester);
    await press(tester, LogicalKeyboardKey.select);
    expect(focusIn<TvTextField>(), isTrue);

    answerTextEntry('night of the living dead');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await settleTextEntry(tester);
    core.setState(CoreField.search, loadSearchFixture());
    await tester.pumpAndSettle();
    expect(find.byType(FocusableTile), findsWidgets);
    expect(focusIn<TvTextField>(), isTrue);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusIn<TvTextField>(), isFalse);
    expect(focusIn<FocusableTile>(), isTrue);

    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusIn<TvTextField>(), isTrue);
  });

  testWidgets('Back showing Discover stays on the rail even when Discover '
      'remembers no tile', (tester) async {
    useScreen(tester, const Size(1280, 720));
    // No board yet, so no poster has had the remote.
    final core = FakeCoreClient(
      state: {
        CoreField.ctx: loadCtxLoggedOutFixture(),
        CoreField.continueWatchingPreview: {'items': <Object>[]},
        CoreField.search: {
          'selected': null,
          'catalogs': <Object>[],
          'catalogLabels': <Object>[],
        },
      },
    );
    await tester.pumpWidget(harness(core));
    await tester.pump();
    await tester.pump();
    await tester.tap(find.text('Search'));
    await tester.pump();
    await tester.pump();
    expect(focusIn<TvTextField>(), isTrue);

    core.setState(CoreField.board, loadBoardFixture());
    await tester.pump();
    await systemBack(tester);
    expect(focusedRailLabel(tester), 'Search');
    await systemBack(tester);
    expect(find.byType(DiscoverScreen), findsOneWidget);
    expect(find.byType(FocusableTile), findsWidgets);
    expect(focusedRailLabel(tester), 'Discover');
  });

  testWidgets('select on Settings enters its list, and left from the list '
      'is Settings on the rail', (tester) async {
    useScreen(tester, const Size(1280, 720));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();

    await focusRailTop(tester);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focusedRailLabel(tester), 'Settings');
    await press(tester, LogicalKeyboardKey.select);
    expect(focusIn<SettingsScreen>(), isTrue);
    final first = FocusManager.instance.primaryFocus!.rect;

    // Rows of a list are as wide as the tab, so nothing says which
    // destination is level with one: every one of them leaves to Settings.
    for (var row = 0; row < 4; row++) {
      final here = FocusManager.instance.primaryFocus!.rect;
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focusedRailLabel(tester), 'Settings', reason: 'row $row');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(FocusManager.instance.primaryFocus!.rect, here);
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(FocusManager.instance.primaryFocus!.rect, isNot(first));
  });

  testWidgets('up from the first and down from the last destination stay on '
      'the rail', (tester) async {
    useScreen(tester, const Size(1280, 720));
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();

    // Directional traversal is geometric and knows nothing of the rail as
    // a unit: past either end of the menu it would find a Discover tile
    // that happens to lie above or below, and a select there opens its
    // details when the user meant to keep walking the menu.
    await focusRailTop(tester);
    expect(focusedRailLabel(tester), 'Discover');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusedRailLabel(tester), 'Discover');

    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focusedRailLabel(tester), 'Settings');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedRailLabel(tester), 'Settings');
    expect(focusIn<DiscoverScreen>(), isFalse);

    // Right still enters the body.
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusIn<DiscoverScreen>(), isTrue);
  });

  group("the rail wears the app's own ring", () {
    /// Whether each of the rail's four destinations is ringed, in the
    /// order they are drawn. One ring per destination: only one of
    /// `icon`/`selectedIcon` is built at a time.
    List<bool> railRings(WidgetTester tester) => tester
        .widgetList<FocusRing>(
          find.descendant(
            of: find.byType(NavigationRail),
            matching: find.byType(FocusRing),
          ),
        )
        .map((ring) => ring.focused)
        .toList();

    testWidgets('and it follows the destination the remote is on', (
      tester,
    ) async {
      useScreen(tester, const Size(1280, 720));
      await tester.pumpWidget(harness(fakeCore()));
      await tester.pumpAndSettle();
      // Focus starts in the body, so nothing in the rail is ringed.
      expect(railRings(tester), [false, false, false, false]);

      await focusRailTop(tester);
      expect(railRings(tester), [true, false, false, false]);

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedRailLabel(tester), 'Search');
      expect(railRings(tester), [false, true, false, false]);

      // And it goes out again when the remote leaves the rail entirely.
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusIn<NavigationRail>(), isFalse);
      expect(railRings(tester), [false, false, false, false]);
    });

    testWidgets('off a television the rail is left to Material', (
      tester,
    ) async {
      useScreen(tester, const Size(1280, 720));
      await tester.pumpWidget(
        harness(fakeCore(), device: DeviceProfile.fallback),
      );
      await tester.pumpAndSettle();

      expect(
        find
            .descendant(
              of: find.byType(NavigationRail),
              matching: find.byType(FocusRing),
            )
            .evaluate(),
        isEmpty,
      );
    });
  });

  group('Back comes down the ladder', () {
    testWidgets('from Discover\'s rows: the rail, and there it stays', (
      tester,
    ) async {
      useScreen(tester, const Size(1280, 720));
      await tester.pumpWidget(harness(fakeCore()));
      await tester.pumpAndSettle();
      expect(focusIn<DiscoverScreen>(), isTrue);

      await systemBack(tester);
      expect(focusedRailLabel(tester), 'Discover');

      await systemBack(tester);
      expect(focusedRailLabel(tester), 'Discover');
      expect(find.byType(DiscoverScreen), findsOneWidget);
    });

    testWidgets('from another tab: its rail destination, then Discover', (
      tester,
    ) async {
      useScreen(tester, const Size(1280, 720));
      await tester.pumpWidget(harness(fakeCore()));
      await tester.pumpAndSettle();
      await focusRailTop(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusIn<LibraryScreen>(), isTrue);

      await systemBack(tester);
      expect(focusedRailLabel(tester), 'Library');
      expect(find.byType(LibraryScreen), findsOneWidget);

      await systemBack(tester);
      expect(focusedRailLabel(tester), 'Discover');
      expect(find.byType(DiscoverScreen), findsOneWidget);

      // The rail held the remote; right still enters the tab.
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusIn<DiscoverScreen>(), isTrue);
    });

    testWidgets('a rung inside the tab takes the press, and only it does', (
      tester,
    ) async {
      useScreen(tester, const Size(1280, 720));
      final core = fakeCore();
      await tester.pumpWidget(harness(core));
      await tester.pumpAndSettle();

      // Up from the rows to the types, across to one, and select it: the
      // tab is now on a type, which Back takes back to All.
      await press(tester, LogicalKeyboardKey.arrowUp);
      for (var i = 0; i < 6 && focusedLabel(tester) != 'Series'; i++) {
        await press(tester, LogicalKeyboardKey.tab);
      }
      expect(focusedLabel(tester), 'Series');
      await press(tester, LogicalKeyboardKey.select);
      final loads = core.dispatched.length;

      await systemBack(tester);
      expect(
        core.dispatched
            .skip(loads)
            .lastWhere(
              (action) =>
                  action.field == CoreField.board &&
                  action.action['action'] == 'Load',
            )
            .action,
        CoreActions.loadBoard().action,
        reason: 'the tab came back to All',
      );
      expect(focusIn<NavigationRail>(), isFalse, reason: 'and nothing else');
      expect(focusIn<DiscoverScreen>(), isTrue);

      // With nothing left open in the tab, the shell's own rungs follow.
      await systemBack(tester);
      expect(focusedRailLabel(tester), 'Discover');
    });
  });
}
