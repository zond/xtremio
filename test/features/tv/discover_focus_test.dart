import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/discover/discover_screen.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/widgets/poster_tile.dart';

import '../../support/fake_core_client.dart';
import '../../support/fixtures.dart';
import '../../support/tv.dart';

final topMovies = ResourceRequest.cinemetaCatalog(type: 'movie', id: 'top');

/// Cinemeta's Popular movies, 50 of them, with types, catalogs and a genre.
FakeCoreClient fakeCore() =>
    FakeCoreClient(state: {CoreField.discover: loadDiscoverFixture()});

Widget harness(FakeCoreClient core, {Widget? home}) => DeviceScope(
  profile: tv,
  child: CoreScope(
    client: core,
    child: MaterialApp(home: home ?? DiscoverScreen(request: topMovies)),
  ),
);

/// The names of the fixture's items, in grid order.
List<String> names() => [
  for (final item in DiscoverState.fromJson(loadDiscoverFixture()).items)
    item.name,
];

/// Columns of the poster grid at [tvSize]: 1280 wide less the padding, over
/// the television's 94-wide tiles and the 12 between them.
const int columns = 11;

/// The fixture's catalog with its pages' [contents] (a `Loadable` each): the
/// first page's request, then the next page's. [more] says whether the
/// engine offers a page after them.
Map<String, dynamic> pagedState(
  List<Map<String, dynamic>> contents, {
  required bool more,
}) {
  final fixture = loadDiscoverFixture();
  final selectable = Map<String, dynamic>.of(
    fixture['selectable'] as Map<String, dynamic>,
  );
  final requests = [
    ((fixture['catalog'] as List<dynamic>).first
        as Map<String, dynamic>)['request'],
    (selectable['nextPage'] as Map<String, dynamic>)['request'],
  ];
  if (!more) selectable['nextPage'] = null;
  return {
    ...fixture,
    'selectable': selectable,
    'catalog': [
      for (final (i, content) in contents.indexed)
        {'request': requests[i], 'content': content},
    ],
  };
}

/// The fixture's fifty items, as recorded.
List<Map<String, dynamic>> firstPageItems() =>
    (((loadDiscoverFixture()['catalog'] as List<dynamic>).first
                as Map<String, dynamic>)['content']['content']
            as List<dynamic>)
        .cast<Map<String, dynamic>>();

/// Fifty items of a second page.
final List<Map<String, dynamic>> secondPageItems = [
  for (var i = 0; i < 50; i++)
    {'id': 'tt90000$i', 'type': 'movie', 'name': 'Second page $i'},
];

Map<String, dynamic> ready(List<Map<String, dynamic>> items) => {
  'type': 'Ready',
  'content': items,
};

const Map<String, dynamic> loadingPage = {'type': 'Loading'};

/// The id of the item under the remote, when it is on a poster.
String? focusedPosterId() => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<PosterTile>()
    ?.item
    .id;

/// The next pages asked for so far.
int nextPagesAsked(FakeCoreClient core) => core.dispatched
    .where((action) => action.action['action'] == 'CatalogWithFilters')
    .length;

/// A pushed Discover on two pages, the remote on the last poster of the
/// second; then another screen takes the field and Back loads the catalog
/// again. Answers the engine's first state for that, the first page loading.
Future<FakeCoreClient> backToReload(WidgetTester tester) async {
  useScreen(tester, tvSize);
  final core = FakeCoreClient(
    state: {
      CoreField.discover: pagedState([
        ready(firstPageItems()),
        ready(secondPageItems),
      ], more: false),
    },
  );
  await tester.pumpWidget(harness(core));
  await tester.pumpAndSettle();
  await press(tester, LogicalKeyboardKey.arrowDown);
  await press(tester, LogicalKeyboardKey.arrowDown);
  for (
    var i = 0;
    i < columns && focusedPosterId() != firstPageItems()[0]['id'];
    i++
  ) {
    await press(tester, LogicalKeyboardKey.arrowLeft);
  }
  // 99 is the first of the tenth row of eleven.
  for (var i = 0; i < 9; i++) {
    await press(tester, LogicalKeyboardKey.arrowDown);
  }
  expect(focusedPosterId(), secondPageItems.last['id']);

  unawaited(
    Navigator.of(tester.element(find.byType(DiscoverScreen)))
        .push(MaterialPageRoute<void>(builder: (_) => const SizedBox())),
  );
  await tester.pumpAndSettle();
  core.setState(CoreField.discover, {'selected': null, 'catalog': []});
  await tester.pump();
  Navigator.of(tester.element(find.byType(SizedBox).last)).pop();
  await tester.pumpAndSettle();
  expect(
    core.dispatched.where((action) => action.action['action'] == 'Load'),
    hasLength(2),
    reason: 'the catalog was loaded again',
  );
  core.setState(CoreField.discover, pagedState([loadingPage], more: false));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  return core;
}

/// Select on the remote opens the title with [id].
Future<void> selectOpens(WidgetTester tester, Object? id) async {
  await tester.sendKeyEvent(LogicalKeyboardKey.select);
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  expect(
    tester.widget<MetaDetailsScreen>(find.byType(MetaDetailsScreen)).id,
    id,
  );
}

void main() {
  testWidgets('the tab: a type, its catalog menu, then its rows, and Back '
      'comes down to All', (tester) async {
    useScreen(tester, tvSize);
    final core = FakeCoreClient(
      state: {
        CoreField.ctx: loadCtxLoggedOutFixture(),
        CoreField.board: loadBoardFixture(),
      },
    );
    await tester.pumpWidget(harness(core, home: const DiscoverScreen()));
    await tester.pumpAndSettle();

    // The first tile takes the remote at start-up -- this is the screen the
    // app opens on -- so up to the header first, then across the types.
    await press(tester, LogicalKeyboardKey.arrowUp);
    for (var i = 0; i < 6 && focusedLabel(tester) != 'Series'; i++) {
      await press(tester, LogicalKeyboardKey.tab);
    }
    expect(focusedLabel(tester), 'Series');
    await press(tester, LogicalKeyboardKey.select);
    // The last plan of the rows, whatever ranges followed it.
    Map<String, dynamic> lastRowsLoad() => core.dispatched
        .lastWhere(
          (action) =>
              action.field == CoreField.board &&
              action.action['action'] == 'Load',
        )
        .action;
    expect(lastRowsLoad(), CoreActions.loadBoard(type: 'series').action);

    // The type's catalog menu is on the same band, to the right of the
    // types: an icon, its words its tooltip.
    for (var i = 0; i < 6 && focusedTooltip() == null; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focusedTooltip(), startsWith('Catalog:'));
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusIn<PosterTile>(), isTrue, reason: 'on the rows');

    await systemBack(tester);
    expect(
      lastRowsLoad(),
      CoreActions.loadBoard().action,
      reason: 'Back from a type\'s rows is All',
    );
    expect(
      find.byWidgetPredicate(
        (w) => w is Tooltip && (w.message?.startsWith('Catalog:') ?? false),
      ),
      findsNothing,
    );
  });

  testWidgets('the D-pad walks the filter bar, then the grid, row by row', (
    tester,
  ) async {
    useScreen(tester, tvSize);
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();
    final items = names();
    // The tab takes no focus of its own.
    expect(focusedLabel(tester), isNull);

    // Down from nowhere lands on the type segments.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusIn<SegmentedButton<int>>(), isTrue);
    expect(focusedLabel(tester), 'Movies');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'Series');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'Channels');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'Catalog: Popular');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'Genre: Any');
    expect(find.byType(DropdownMenu<int>), findsNothing);

    // Down enters the grid; left reaches its first column; right walks the
    // row; down keeps the column and moves a row.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTileName(tester), isNotNull);
    for (var i = 0; i < columns && focusedTileName(tester) != items[0]; i++) {
      await press(tester, LogicalKeyboardKey.arrowLeft);
    }
    expect(focusedTileName(tester), items[0]);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedTileName(tester), items[1]);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedTileName(tester), items[1 + columns]);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedTileName(tester), items[columns]);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusedTileName(tester), items[0]);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusedTileName(tester), isNull, reason: 'back in the filter bar');
  });

  testWidgets('down walks the grid past the rows that were built at first', (
    tester,
  ) async {
    // Narrow, so that the fixture's fifty posters, three across, run well
    // past the screen: at 1280 wide they would fit in five rows.
    const narrow = Size(340, 720);
    const across = 3;
    const last = 8;
    useScreen(tester, narrow);
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();
    final items = names();
    // Down through the filter bar, which wraps at this width.
    for (var i = 0; i < 8 && focusedTileName(tester) == null; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    for (var i = 0; i < across && focusedTileName(tester) != items[0]; i++) {
      await press(tester, LogicalKeyboardKey.arrowLeft);
    }
    expect(focusedTileName(tester), items[0]);
    // Row 8 is well past a 720 px viewport plus its cache: each step has
    // to scroll the grid so the next row exists to move to.
    expect(find.text(items[last * across]), findsNothing);
    for (var row = 1; row <= last; row++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedTileName(tester), items[row * across], reason: 'row $row');
    }
    final focused = tester.getRect(find.text(items[last * across]));
    expect(focused.top, greaterThan(0));
    expect(focused.bottom, lessThan(narrow.height));
    expect(find.text(items[0]), findsNothing, reason: 'the grid scrolled');
  });

  testWidgets('select on a poster opens its details', (tester) async {
    useScreen(tester, tvSize);
    await tester.pumpWidget(harness(fakeCore()));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowDown);
    final name = focusedTileName(tester)!;

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    // (The details' spinner never settles: the fake has no meta for it.)
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    final details = tester.widget<MetaDetailsScreen>(
      find.byType(MetaDetailsScreen),
    );
    final item = DiscoverState.fromJson(loadDiscoverFixture()).items
        .singleWhere((item) => item.name == name);
    expect(details.id, item.id);
    expect(details.type, item.type);
  });

  testWidgets('the genre menu opens on the D-pad and dispatches a pick', (
    tester,
  ) async {
    useScreen(tester, tvSize);
    final core = fakeCore();
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 4; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focusedLabel(tester), 'Genre: Any');
    final before = core.dispatched.length;

    await press(tester, LogicalKeyboardKey.select);
    expect(focusedLabel(tester), 'Any');
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedLabel(tester), 'Action');
    await press(tester, LogicalKeyboardKey.select);

    expect(core.dispatched, hasLength(before + 1));
    final request = core.dispatched.last.action['args']['args']['request'];
    expect(request['path']['extra'], [
      ['genre', 'Action'],
    ]);
    expect(find.byType(MenuItemButton), findsNothing);
    expect(focusedLabel(tester), 'Genre: Any');
  });

  testWidgets('the catalog menu heads each addon\'s catalogs, and the remote '
      'walks from one group into the next', (tester) async {
    useScreen(tester, tvSize);
    final core = FakeCoreClient(
      state: {
        CoreField.discover: loadDiscoverFixture(),
        CoreField.ctx: loadFixture('ctx_logged_in.json'),
      },
    );
    await tester.pumpWidget(harness(core));
    await tester.pumpAndSettle();
    await press(tester, LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 3; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focusedLabel(tester), 'Catalog: Popular');

    await press(tester, LogicalKeyboardKey.select);

    expect(find.text('Cinemeta'), findsOneWidget, reason: 'a heading');
    expect(find.text('Public Domain Movies'), findsOneWidget);
    // And the remote steps over them: Cinemeta's three, then the next
    // addon's, with no dead press in between.
    expect(focusedLabel(tester), 'Popular');
    for (final next in ['New', 'Featured', 'publicdomainmovies']) {
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), next);
    }
  });

  testWidgets('a Discover pushed over another screen starts on its first '
      'poster; the tab does not', (tester) async {
    useScreen(tester, tvSize);
    await tester.pumpWidget(
      harness(
        fakeCore(),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              autofocus: true,
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DiscoverScreen(request: topMovies),
                ),
              ),
              child: const Text('See all'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(focusedLabel(tester), 'See all');

    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(DiscoverScreen), findsOneWidget);
    expect(focusedTileName(tester), names()[0]);

    // Back on the first screen, focus is where it was.
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(DiscoverScreen), findsNothing);
    expect(focusedLabel(tester), 'See all');
  });

  group('a catalog loaded again on Back', () {
    testWidgets('keeps the remote on its poster while the pages come back, '
        'and asks for each once', (tester) async {
      final core = await backToReload(tester);
      final kept = secondPageItems.last['id'];
      expect(focusedPosterId(), kept, reason: 'loading');

      // The first page alone: the remote stays, and the next is asked for.
      core.setState(
        CoreField.discover,
        pagedState([ready(firstPageItems())], more: true),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(focusedPosterId(), kept, reason: 'first page');
      expect(nextPagesAsked(core), 1);
      await tester.pump(const Duration(seconds: 1));
      expect(nextPagesAsked(core), 1, reason: 'asked once');

      core.setState(
        CoreField.discover,
        pagedState([ready(firstPageItems()), loadingPage], more: true),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(focusedPosterId(), kept, reason: 'second page loading');
      expect(nextPagesAsked(core), 1);

      core.setState(
        CoreField.discover,
        pagedState([
          ready(firstPageItems()),
          ready(secondPageItems),
        ], more: true),
      );
      await tester.pumpAndSettle();
      expect(focusedPosterId(), kept, reason: 'second page');
      expect(nextPagesAsked(core), 1, reason: 'caught up: no more asked');
      await selectOpens(tester, kept);
    });

    testWidgets('asks for a next page once, however many states come '
        'before the engine says it is loading it', (tester) async {
      final core = await backToReload(tester);
      for (var i = 0; i < 3; i++) {
        core.setState(
          CoreField.discover,
          pagedState([ready(firstPageItems())], more: true),
        );
        await tester.pump();
      }
      expect(nextPagesAsked(core), 1);
    });

    testWidgets('that ends short of the poster puts the remote on its last', (
      tester,
    ) async {
      final core = await backToReload(tester);
      core.setState(
        CoreField.discover,
        pagedState([ready(firstPageItems())], more: false),
      );
      await tester.pumpAndSettle();
      final last = firstPageItems().last['id'];
      expect(focusedPosterId(), last);
      expect(nextPagesAsked(core), 0);
      await selectOpens(tester, last);
    });

    testWidgets('whose order changed puts the remote on that title where it '
        'is now, scrolled to it', (tester) async {
      final core = await backToReload(tester);
      // The title the remote was on is fifth in the first page now, and
      // another took its place at the end.
      final kept = secondPageItems.last;
      final first = [...firstPageItems()]..[5] = kept;
      final second = [
        ...secondPageItems.take(49),
        {'id': 'tt8000000', 'type': 'movie', 'name': 'New last'},
      ];
      core.setState(CoreField.discover, pagedState([ready(first)], more: true));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      core.setState(
        CoreField.discover,
        pagedState([ready(first), ready(second)], more: true),
      );
      await tester.pumpAndSettle();
      expect(focusedPosterId(), kept['id']);
      expect(
        tester.getRect(find.text(kept['name'] as String)).top,
        greaterThan(0),
        reason: 'on the panel',
      );
      expect(nextPagesAsked(core), 1);
      await selectOpens(tester, kept['id']);
    });

    testWidgets('that fails short of the poster puts the remote on that '
        'title where it is now', (tester) async {
      final core = await backToReload(tester);
      // The title the remote was on is fifth in the first page now.
      final kept = secondPageItems.last;
      final first = [...firstPageItems()]..[5] = kept;
      core.setState(CoreField.discover, pagedState([ready(first)], more: true));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(focusedPosterId(), kept['id'], reason: 'still catching up');
      expect(nextPagesAsked(core), 1);
      core.setState(
        CoreField.discover,
        pagedState([
          ready(first),
          {
            'type': 'Err',
            'content': {
              'type': 'Env',
              'content': {'code': 1, 'message': 'down'},
            },
          },
        ], more: false),
      );
      await tester.pumpAndSettle();
      expect(focusedPosterId(), kept['id']);
      expect(
        tester.getRect(find.text(kept['name'] as String)).top,
        greaterThan(0),
        reason: 'on the panel',
      );
      await selectOpens(tester, kept['id']);
    });
  });
}
