import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/app.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/discover/catalog_rows.dart';
import 'package:xtremio/features/search/search_screen.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/shell/speech_input.dart';
import 'package:xtremio/widgets/poster_tile.dart';
import 'package:xtremio/widgets/tv_text_field.dart';

import '../../support/fake_core_client.dart';
import '../../support/fake_downloads_client.dart';
import '../../support/fake_sharing.dart';
import '../../support/fixtures.dart';
import '../../support/speech.dart';
import '../../support/text_entry.dart';
import '../../support/tv.dart';

/// A Google TV: a 1920x1080 panel at a pixel ratio of 2, so the app lays
/// out on 960x540.
const Size logical = Size(960, 540);

/// The band a television may crop, top and bottom, in logical pixels.
const double band = 540 * 0.05;

/// The query the search fixture was recorded for.
const String recorded = 'night of the living dead';

/// The app on [device] with nothing searched yet.
Future<FakeCoreClient> pumpApp(
  WidgetTester tester, {
  DeviceProfile device = tv,
}) async {
  final core = FakeCoreClient(
    state: {
      CoreField.ctx: loadCtxLoggedOutFixture(),
      CoreField.board: loadBoardFixture(),
      CoreField.continueWatchingPreview: loadContinueWatchingFixture(),
      CoreField.metaDetails: loadMetaDetailsFixture(),
      CoreField.search: {
        'selected': null,
        'catalogs': <Object>[],
        'catalogLabels': <Object>[],
      },
    },
  );
  await tester.pumpWidget(
    XtremioApp(
      core: core,
      device: device,
      downloads: FakeDownloadsClient(),
      sharingActivity: FakeSharingActivity(),
    ),
  );
  await tester.pumpAndSettle();
  return core;
}

void useTv(WidgetTester tester) {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
}

/// From Discover's first tile, where the app starts, to the Search tab,
/// which takes the remote in on its first stop, the field.
Future<void> openSearch(WidgetTester tester) async {
  await press(tester, LogicalKeyboardKey.arrowLeft);
  expect(focusIn<NavigationRail>(), isTrue);
  // Left lands on whichever destination is level with the tile: up to the
  // first, Discover, then down one.
  for (var i = 0; i < 4; i++) {
    await press(tester, LogicalKeyboardKey.arrowUp);
  }
  await press(tester, LogicalKeyboardKey.arrowDown);
  await press(tester, LogicalKeyboardKey.select);
  expect(find.byType(SearchScreen), findsOneWidget);
}

/// The Searches dispatched so far, by query.
List<String> searches(FakeCoreClient core) => [
  for (final action in core.dispatched)
    if (action.field == CoreField.search && action.action['action'] == 'Load')
      ((action.action['args']['args'] as Map<String, dynamic>)['extra']
                  as List<dynamic>)
              .cast<List<dynamic>>()
              .single[1]
          as String,
];

/// Types [query] on the platform's screen, from the focused field, and
/// lets the recorded answer come back.
Future<void> searchFor(
  WidgetTester tester,
  FakeCoreClient core,
  String query,
) async {
  answerTextEntry(query);
  await tester.sendKeyEvent(LogicalKeyboardKey.select);
  await settleTextEntry(tester);
  core.setState(CoreField.search, loadSearchFixture());
  await tester.pumpAndSettle();
}

void main() {
  group('on a television', () {
    testWidgets('the field is the top of the screen, inside the band, under '
        'no title', (tester) async {
      useTv(tester);
      await pumpApp(tester);
      await openSearch(tester);

      expect(
        find.descendant(
          of: find.byType(SearchScreen),
          matching: find.byType(AppBar),
        ),
        findsNothing,
      );
      final field = tester.getRect(find.byType(TvTextField));
      expect(field.top, band, reason: 'at the edge of the band, not in it');
      expect(
        tester.widget<TvTextField>(find.byType(TvTextField)).decoration.border,
        isA<OutlineInputBorder>(),
        reason: 'out of the app bar, a box of its own says it is a field',
      );
      // Before anything is searched, the phone's hint, under the field.
      final hint = tester.getRect(
        find.text('Search movies, series and channels'),
      );
      expect(hint.top, greaterThan(field.bottom));
      expect(hint.bottom, lessThan(logical.height - band));
    });

    testWidgets('the microphone is right of the field, and what it hears '
        'is searched for', (tester) async {
      useTv(tester);
      final core = await pumpApp(tester);
      await openSearch(tester);
      final field = tester.getRect(find.byType(InputDecorator));
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(
        FocusManager.instance.primaryFocus?.debugLabel,
        'TvTextField voice',
      );
      final mic = tester.getRect(find.byKey(const Key('tv-text-field-voice')));
      expect(mic.top, greaterThanOrEqualTo(field.top));
      expect(mic.bottom, lessThanOrEqualTo(field.bottom));
      expect(mic.right, field.right);

      final speech = FakeSpeech();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settleTextEntry(tester);
      expect(speech.calls, [SpeechInput.startMethod]);
      speech.partial('night of the');
      await tester.pump();
      expect(find.text('night of the'), findsOneWidget);
      expect(searches(core), isEmpty, reason: 'not while it is said');

      speech.finish(recorded);
      await settleTextEntry(tester);
      expect(
        tester.widget<TvTextField>(find.byType(TvTextField)).controller.text,
        recorded,
      );
      expect(searches(core), [recorded]);
    });

    testWidgets('a hardware keyboard types into the field, and the search '
        'follows the pause in typing', (tester) async {
      useTv(tester);
      final core = await pumpApp(tester);
      await openSearch(tester);
      expect(focusIn<TvTextField>(), isTrue);
      // No screen opens for a keyboard's typing.
      final calls = answerTextEntry('never asked for');

      for (final key in [
        LogicalKeyboardKey.keyN,
        LogicalKeyboardKey.keyI,
        LogicalKeyboardKey.keyX,
        LogicalKeyboardKey.backspace,
        LogicalKeyboardKey.keyG,
      ]) {
        await tester.sendKeyEvent(key);
        await tester.pump(SearchScreen.debounce ~/ 2);
      }
      expect(
        tester.widget<TvTextField>(find.byType(TvTextField)).controller.text,
        'nig',
      );
      expect(searches(core), isEmpty, reason: 'still typing');
      expect(calls, isEmpty);

      await tester.pump(SearchScreen.debounce);
      expect(searches(core), ['nig']);
      expect(focusIn<TvTextField>(), isTrue);

      // A shortcut is not typing, and neither is a control character.
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.tab, character: '\t');
      await tester.pump(SearchScreen.debounce);
      expect(
        tester.widget<TvTextField>(find.byType(TvTextField)).controller.text,
        'nig',
      );
      expect(searches(core), ['nig']);
    });

    testWidgets('the results are rows of the television\'s posters, two of '
        'them whole at rest', (tester) async {
      useTv(tester);
      final core = await pumpApp(tester);
      await openSearch(tester);
      await searchFor(tester, core, recorded);
      expect(searches(core), [recorded]);

      expect(find.byType(PosterRows), findsOneWidget);
      expect(find.byType(SliverGrid), findsNothing);
      final field = tester.getRect(find.byType(TvTextField));
      final safeBottom = logical.height - band;
      final first = tester.getRect(
        find.textContaining('Movies · Cinemeta', findRichText: true).first,
      );
      final second = tester.getRect(
        find.textContaining('Series · Cinemeta', findRichText: true).first,
      );
      expect(first.top, greaterThan(field.bottom));
      expect(second.top, greaterThan(first.bottom));
      final tiles = tester.getRect(find.byType(PosterTile).first);
      expect(tiles.top, greaterThan(first.bottom));
      expect(tiles.bottom, lessThanOrEqualTo(second.top));
      final last = find.descendant(
        of: find.byType(SliverVariedExtentList),
        matching: find.byType(PosterTile),
      );
      // The second row's one tile, Cinemeta's only series hit.
      final secondRowTile = tester
          .getRect(last.evaluate().length > 1 ? last.at(1) : last)
          .bottom;
      expect(secondRowTile, lessThanOrEqualTo(safeBottom));
      expect(
        tester.getSize(find.byType(PosterTile).first).width,
        PosterTile.tvImageWidth,
      );
      // The first row runs on into the band at the right, as Discover's do.
      expect(
        tester.getRect(find.byType(PosterTile).at(6)).right,
        greaterThan(logical.width * 0.95),
      );
    });

    testWidgets('down from the field is the first row\'s first poster, and '
        'then the poster left there', (tester) async {
      useTv(tester);
      final core = await pumpApp(tester);
      await openSearch(tester);
      expect(focusIn<TvTextField>(), isTrue);
      await searchFor(tester, core, recorded);

      final field = FocusManager.instance.primaryFocus!.rect.center.dx;
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn<PosterTile>(), isTrue);
      // The row's first poster, at the panel's left: not the one under the
      // middle of the field. Left from it is the rail.
      final first = focusedTileName(tester);
      expect(
        FocusManager.instance.primaryFocus!.rect.center.dx,
        lessThan(field - 100),
      );
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focusIn<NavigationRail>(), isTrue);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTileName(tester), first);

      // Along the row, up, and down again: the poster left.
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowRight);
      final left = focusedTileName(tester);
      expect(left, isNot(first));
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusIn<TvTextField>(), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedTileName(tester), left);
    });

    testWidgets('the next query\'s rows do not take the remote to the poster '
        'left in the last query\'s', (tester) async {
      useTv(tester);
      final core = await pumpApp(tester);
      await openSearch(tester);
      await searchFor(tester, core, recorded);
      await press(tester, LogicalKeyboardKey.arrowDown);
      // A first visit: the row's first poster. From it, three along.
      final start = FocusManager.instance.primaryFocus!.rect.center.dx;
      for (var i = 0; i < 3; i++) {
        await press(tester, LogicalKeyboardKey.arrowRight);
      }
      expect(focusIn<PosterTile>(), isTrue);
      final left = FocusManager.instance.primaryFocus!.rect.center.dx;
      expect(left, greaterThan(start + 100));
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusIn<TvTextField>(), isTrue);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(
        FocusManager.instance.primaryFocus!.rect.center.dx,
        left,
        reason: 'the same query: the poster left',
      );
      await press(tester, LogicalKeyboardKey.arrowUp);

      // Another query, answered at once and with the same titles under the
      // same headings: the rows are never off the screen between the two.
      const next = 'living dead';
      final answer = loadSearchFixture();
      (((answer['selected'] as Map<String, dynamic>)['extra'] as List<dynamic>)
                  .single
              as List<dynamic>)[1] =
          next;
      final rows = tester.state(find.byType(PosterRows));
      core.setState(CoreField.search, answer);
      tester.widget<TvTextField>(find.byType(TvTextField)).onSubmitted!(next);
      await tester.idle();
      await tester.pumpAndSettle();
      expect(searches(core).last, next);
      expect(
        tester.state(find.byType(PosterRows)),
        same(rows),
        reason: 'the same rows, kept through the change of query',
      );

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn<PosterTile>(), isTrue);
      expect(
        FocusManager.instance.primaryFocus!.rect.center.dx,
        closeTo(start, 1),
        reason: 'as a first visit',
      );
    });

    testWidgets('the remote walks between the field, the rows and the rail', (
      tester,
    ) async {
      useTv(tester);
      final core = await pumpApp(tester);
      await openSearch(tester);
      expect(
        focusIn<TvTextField>(),
        isTrue,
        reason: 'opening the tab puts the remote in it, as every tab',
      );
      await searchFor(tester, core, recorded);

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn<PosterTile>(), isTrue, reason: 'down: the first row');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusIn<TvTextField>(), isTrue, reason: 'up: the field');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focusIn<NavigationRail>(), isTrue, reason: 'left: the rail');

      // Back down into the row, and along it to its first tile: one more
      // left is the rail.
      await press(tester, LogicalKeyboardKey.arrowRight);
      if (!focusIn<PosterTile>()) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(focusIn<PosterTile>(), isTrue);
      for (var i = 0; i < 40 && focusIn<PosterTile>(); i++) {
        await press(tester, LogicalKeyboardKey.arrowLeft);
      }
      expect(
        focusIn<NavigationRail>(),
        isTrue,
        reason: 'left from a row\'s first tile: the rail',
      );
      // On Search, the tab that is showing, though the row is level with
      // another item. Right is the tile again.
      expect(focusedLabel(tester), 'Search');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusIn<PosterTile>(), isTrue, reason: 'right: the tile left');
    });

    testWidgets('Back to the results from a search of their own keeps the '
        'rows and the remote on its poster while they load again', (
      tester,
    ) async {
      useTv(tester);
      final core = await pumpApp(tester);
      await openSearch(tester);
      await searchFor(tester, core, recorded);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight);
      final poster = focusedTileName(tester);
      expect(poster, isNotNull);

      // A name on a title's cast opens a search of its own over the tab,
      // and the one field holds that search's results.
      final navigator = Navigator.of(tester.element(find.byType(SearchScreen)));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const SearchScreen(query: 'living dead'),
          ),
        ),
      );
      // Loading shows a moving bar, which never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final other = loadSearchFixture();
      (((other['selected'] as Map<String, dynamic>)['extra'] as List<dynamic>)
                  .single
              as List<dynamic>)[1] =
          'living dead';
      core.setState(CoreField.search, other);
      await tester.pumpAndSettle();

      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/navigation',
        const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
        (_) {},
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SearchScreen), findsOneWidget);
      expect(searches(core).last, recorded, reason: 'asked for again');

      // The engine answers the Load at once with every catalog planned,
      // then asks them all, then fills them as the addons answer. Until a
      // row's addon answers, the rows are the ones the remote left.
      Map<String, dynamic> answer(Map<String, dynamic>? content) {
        final state = loadSearchFixture();
        for (final pages in state['catalogs'] as List<dynamic>) {
          for (final page in pages as List<dynamic>) {
            (page as Map<String, dynamic>)['content'] = content;
          }
        }
        return state;
      }

      Future<void> stillOnThePoster(String step) async {
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
        expect(find.byType(SearchScreen), findsOneWidget, reason: step);
        expect(focusedTileName(tester), poster, reason: step);
      }

      await stillOnThePoster('asked');
      core.setState(CoreField.search, answer(null));
      await stillOnThePoster('planned');
      core.setState(CoreField.search, answer({'type': 'Loading'}));
      await stillOnThePoster('loading');

      // Select in the gap opens the poster the remote is on.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final opened = tester.widget<MetaDetailsScreen>(
        find.byType(MetaDetailsScreen),
      );
      // The remote went down to the first row and right once: its second.
      final firstRow = [
        for (final pages in loadSearchFixture()['catalogs'] as List<dynamic>)
          if ((pages as List<dynamic>).first
              case {
                'content': {
                  'type': 'Ready',
                  'content': final List<dynamic> items,
                },
              }
              when items.isNotEmpty)
            items.cast<Map<String, dynamic>>(),
      ].first;
      expect(firstRow[1]['name'], poster);
      expect(opened.id, firstRow[1]['id'], reason: 'the poster selected');

      // Back again: the answer this time arrives, and the remote stays.
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/navigation',
        const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
        (_) {},
      );
      core.setState(CoreField.search, answer({'type': 'Loading'}));
      await stillOnThePoster('loading again');
      core.setState(CoreField.search, loadSearchFixture());
      await stillOnThePoster('answered');

      // A row whose addon has answered with nothing this time is gone,
      // though rows were kept for it.
      int rows() => tester
          .widget<PosterRows>(find.byKey(const Key('search-results')))
          .rows
          .length;
      final before = rows();
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/navigation',
        const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
        (_) {},
      );
      final emptied = answer({'type': 'Loading'});
      final first = (loadSearchFixture()['catalogs'] as List<dynamic>)
          .indexWhere(
            (pages) =>
                ((pages as List<dynamic>).first
                    as Map<String, dynamic>)['content']?['type'] ==
                'Ready',
          );
      (((emptied['catalogs'] as List<dynamic>)[first] as List<dynamic>).first
          as Map<String, dynamic>)['content'] = {
        'type': 'Err',
        'content': {'type': 'EmptyContent'},
      };
      core.setState(CoreField.search, emptied);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(rows(), before - 1);
    });

    testWidgets('a kept row stands in only for its own catalog when the '
        'addons changed while another search was on top', (tester) async {
      useTv(tester);
      final core = await pumpApp(tester);
      await openSearch(tester);
      await searchFor(tester, core, recorded);

      final navigator = Navigator.of(tester.element(find.byType(SearchScreen)));
      unawaited(
        navigator.push(
          MaterialPageRoute<void>(
            builder: (_) => const SearchScreen(query: 'living dead'),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final other = loadSearchFixture();
      (((other['selected'] as Map<String, dynamic>)['extra'] as List<dynamic>)
                  .single
              as List<dynamic>)[1] =
          'living dead';
      core.setState(CoreField.search, other);
      await tester.pumpAndSettle();
      await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'flutter/navigation',
        const JSONMethodCodec().encodeMethodCall(const MethodCall('popRoute')),
        (_) {},
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(searches(core).last, recorded, reason: 'asked for again');

      // Meanwhile one catalog's addon was removed and the others reordered:
      // the engine plans the public domain catalog, then Cinemeta's movies,
      // both loading.
      final recordedState = loadSearchFixture();
      final catalogs = recordedState['catalogs'] as List<dynamic>;
      final labels = recordedState['catalogLabels'] as List<dynamic>;
      List<String> ids(int catalog) => [
        for (final item
            in ((catalogs[catalog] as List<dynamic>).first
                    as Map<String, dynamic>)['content']['content']
                as List<dynamic>)
          (item as Map<String, dynamic>)['id'] as String,
      ];
      const order = [4, 0];
      final changed = loadSearchFixture()
        ..['catalogs'] = [
          for (final i in order)
            [
              {
                ...((catalogs[i] as List<dynamic>).first
                    as Map<String, dynamic>),
                'content': {'type': 'Loading'},
              },
            ],
        ]
        ..['catalogLabels'] = [for (final i in order) labels[i]];
      core.setState(CoreField.search, changed);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      // Each catalog keeps its own posters, in the new order. The removed
      // one's posters are not drawn, and none is drawn twice.
      final drawn = tester
          .widget<PosterRows>(find.byKey(const Key('search-results')))
          .rows;
      expect(
        [
          for (final row in drawn) [for (final item in row.items) item.id],
        ],
        [for (final i in order) ids(i)],
      );
    });

    testWidgets('Back on the keyboard\'s screen leaves the field and the tab '
        'as they were', (tester) async {
      useTv(tester);
      final core = await pumpApp(tester);
      await openSearch(tester);
      await searchFor(tester, core, recorded);
      final before = core.dispatched.length;

      // The screen answers null when Back closes it.
      final calls = answerTextEntry(null);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await settleTextEntry(tester);
      await tester.pump(SearchScreen.debounce);

      expect(calls.single.method, 'editText');
      expect(find.byType(SearchScreen), findsOneWidget);
      expect(focusIn<TvTextField>(), isTrue);
      expect(
        tester.widget<TvTextField>(find.byType(TvTextField)).controller.text,
        recorded,
      );
      expect(core.dispatched.length, before);
    });
  });

  testWidgets('a phone keeps the field in its app bar and the results as '
      'grids', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final core = await pumpApp(tester, device: DeviceProfile.fallback);
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(AppBar),
        matching: find.byType(TextField),
      ),
      findsOneWidget,
    );
    await tester.enterText(find.byType(TextField), recorded);
    await tester.pump(SearchScreen.debounce);
    core.setState(CoreField.search, loadSearchFixture());
    await tester.pumpAndSettle();
    expect(searches(core), [recorded]);
    expect(find.byType(SliverGrid), findsWidgets);
    expect(find.byType(PosterRows), findsNothing);
  });
}
