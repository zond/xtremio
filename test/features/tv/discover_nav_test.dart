/// Where a remote's four arrows go on Discover's board of rows, in the shell
/// as the app mounts it.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/discover/catalog_rows.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/shell/root_shell.dart';
import 'package:xtremio/widgets/focusable_tile.dart';

import '../../support/fake_core_client.dart';
import '../../support/fixtures.dart';
import '../../support/tv.dart';

const up = LogicalKeyboardKey.arrowUp;
const down = LogicalKeyboardKey.arrowDown;
const left = LogicalKeyboardKey.arrowLeft;
const right = LogicalKeyboardKey.arrowRight;
const select = LogicalKeyboardKey.select;

/// The board fixture, with catalog row [short] cut down to [shortTo] items.
///
/// The fixture's rows are Popular movies, Popular series and Featured
/// movies, loaded, and then three more that are planned and not loaded.
Map<String, dynamic> board({int? short, int shortTo = 2}) {
  final json = loadBoardFixture();
  if (short != null) {
    final page =
        ((json['catalogs'] as List<dynamic>)[short] as List<dynamic>).first
            as Map<String, dynamic>;
    final content = page['content'] as Map<String, dynamic>;
    content['content'] = (content['content'] as List<dynamic>)
        .take(shortTo)
        .toList();
  }
  return json;
}

const Map<String, dynamic> nothingToContinue = {'items': <Object>[]};

/// An engine whose library list never arrives.
class _NoLibraryList extends FakeCoreClient {
  _NoLibraryList({super.state});

  @override
  Future<Map<String, dynamic>> state(CoreField field) =>
      field == CoreField.libraryItems
      ? Completer<Map<String, dynamic>>().future
      : super.state(field);
}

FakeCoreClient fakeCore({
  Map<String, dynamic>? boardJson,
  Map<String, dynamic>? continueWatching,
  bool libraryList = true,
  bool discover = false,
}) => (libraryList ? FakeCoreClient.new : _NoLibraryList.new)(
  state: {
    if (discover) CoreField.discover: loadDiscoverFixture(),
    CoreField.board: boardJson ?? board(),
    CoreField.continueWatchingPreview:
        continueWatching ?? loadContinueWatchingFixture(),
    CoreField.library: loadLibraryFixture(),
    CoreField.ctx: loadCtxLoggedOutFixture(),
  },
);

/// The shell on a Google TV: a 1920x1080 panel at a pixel ratio of 2.
Future<void> pumpShell(WidgetTester tester, FakeCoreClient core) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    DeviceScope(
      profile: tv,
      child: CoreScope(
        client: core,
        child: const MaterialApp(home: RootShell()),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The ids of the items of catalog row [row], as the fixture has them.
List<String> ids(int row) => [
  for (final item in CatalogsWithExtraState.fromJson(
    loadBoardFixture(),
  ).rows[row].items)
    item.id,
];

/// Where the remote is.
///
/// A poster of catalog row 1 is `1:4`, by its place in the row, and the
/// row's last tile is `1:see-all`. Continue watching's tile is `continue`,
/// a row that is still loading is `1:loading` by the heading over it, a
/// menu item is `menu:Discover`, and a control on the band is `band`.
String where(WidgetTester tester) {
  final node = FocusManager.instance.primaryFocus;
  final context = node?.context;
  if (node == null || context == null) return 'nothing';
  final tile = context.findAncestorWidgetOfExactType<FocusableTile>();
  if (tile != null) {
    final id = tile.memoryId;
    if (id == null) {
      // The stop of a row with no posters yet. The row says which it is
      // in its key, which starts as its tiles' ids do.
      String? row;
      context.visitAncestorElements((element) {
        final key = element.widget.key;
        if (key is! ValueKey<String> || !key.value.startsWith('catalog/')) {
          return true;
        }
        row = key.value.split('/')[1];
        return false;
      });
      return '$row:loading';
    }
    final parts = id.split('/');
    if (parts.first == 'continue-watching') return 'continue';
    final row = int.parse(parts[1]);
    final place = parts[2] == 'see-all'
        ? 'see-all'
        : '${ids(row).indexOf(parts[2])}';
    return '$row:$place';
  }
  if (context.findAncestorWidgetOfExactType<NavigationRail>() != null) {
    final texts = find.descendant(
      of: find.byWidget(context.widget),
      matching: find.byType(Text),
    );
    return 'menu:${tester.widget<Text>(texts.first).data}';
  }
  return 'band';
}

Future<void> presses(
  WidgetTester tester,
  LogicalKeyboardKey key,
  int count,
) async {
  for (var i = 0; i < count; i++) {
    await press(tester, key);
  }
}

/// The board with catalog row [row] in the state [content] says: null is
/// planned and not yet answered.
Map<String, dynamic> boardWith(int row, Object? content) {
  final json = board();
  (((json['catalogs'] as List<dynamic>)[row] as List<dynamic>).first
          as Map<String, dynamic>)['content'] =
      content;
  return json;
}

/// A catalog whose addon could not answer.
const Map<String, dynamic> failed = {
  'type': 'Err',
  'content': {
    'type': 'Env',
    'content': {'code': 1, 'message': 'no answer'},
  },
};

/// A catalog whose addon answered with nothing.
const Map<String, dynamic> answeredEmpty = {
  'type': 'Err',
  'content': {'type': 'EmptyContent'},
};

/// The panel the board is drawn on: 1920x1080 at a pixel ratio of 2.
const Size panel = Size(960, 540);

void main() {
  testWidgets('up and down go to the next row and back to the poster left '
      'there, however far each row is scrolled', (tester) async {
    await pumpShell(tester, fakeCore());
    expect(where(tester), 'continue');
    await press(tester, down);
    expect(where(tester), '0:0');
    // Far enough that the row has scrolled and the tile sits mid-panel.
    await presses(tester, right, 8);
    expect(where(tester), '0:8');

    // A first visit: the row's first poster, whatever column the remote
    // was in.
    await press(tester, down);
    expect(where(tester), '1:0');
    // Every focus centres its tile, so two scrolled rows line their
    // focused tiles up and "the one above" is the one that was left. A
    // tile near a row's start is not centred: the upper row is left on its
    // second tile, and the lower one far along.
    await press(tester, up);
    expect(where(tester), '0:8');
    await presses(tester, left, 7);
    expect(where(tester), '0:1');
    final second = FocusManager.instance.primaryFocus!.rect.center.dx;
    await press(tester, down);
    await presses(tester, right, 6);
    final lower = where(tester);
    expect(lower, startsWith('1:'));
    expect(
      FocusManager.instance.primaryFocus!.rect.center.dx,
      greaterThan(second + 200),
      reason: 'the lower tile is columns away from the upper one',
    );

    await press(tester, up);
    expect(where(tester), '0:1', reason: 'the poster left in the row above');
    await press(tester, down);
    expect(where(tester), lower, reason: 'and the one left in the row below');
  });

  testWidgets('a row comes back to the poster left in it after it was '
      'scrolled off the panel and unbuilt', (tester) async {
    await pumpShell(tester, fakeCore());
    await press(tester, down);
    await presses(tester, right, 12);
    expect(where(tester), '0:12');
    final names = [
      for (final item in CatalogsWithExtraState.fromJson(
        loadBoardFixture(),
      ).rows[0].items)
        item.name,
    ];
    expect(find.text(names[12]), findsOneWidget);

    // Down the board until the first catalog row is gone altogether.
    await presses(tester, down, 5);
    expect(find.text(names[12]), findsNothing, reason: 'the row is unbuilt');
    expect(find.text(names[0]), findsNothing);

    await presses(tester, up, 5);
    expect(where(tester), '0:12');
    final at = FocusManager.instance.primaryFocus!.rect;
    expect(at.left, greaterThan(0));
    expect(at.right, lessThan(960));
  });

  testWidgets('a row of two posters is a stop from any column, down and up', (
    tester,
  ) async {
    await pumpShell(tester, fakeCore(boardJson: board(short: 1)));
    await press(tester, down);
    await presses(tester, right, 8);
    expect(where(tester), '0:8');

    await press(tester, down);
    // Two posters and See all: the first of the three, as for any row the
    // remote has not been in.
    expect(where(tester), '1:0', reason: 'the short row');
    await presses(tester, right, 2);
    expect(where(tester), '1:see-all');
    await press(tester, down);
    expect(where(tester), '2:0');
    await presses(tester, right, 3);
    final lower = where(tester);

    await press(tester, up);
    expect(where(tester), '1:see-all', reason: 'not skipped on the way up');
    await press(tester, up);
    expect(where(tester), '0:8');
    await presses(tester, down, 2);
    expect(where(tester), lower);
  });

  testWidgets('a row that is still loading is a stop of its own, and gives '
      'the remote to its first poster when they arrive', (tester) async {
    // The second catalog row has not loaded: planned, with no content.
    final json = board();
    ((json['catalogs'] as List<dynamic>)[1] as List<dynamic>).first['content'] =
        null;
    final core = fakeCore(boardJson: json);
    await pumpShell(tester, core);
    await press(tester, down);
    await presses(tester, right, 3);
    expect(where(tester), '0:3');

    await press(tester, down);
    expect(where(tester), '1:loading');
    expect(find.bySemanticsLabel('Loading'), findsWidgets);
    // Its ends are a row's ends.
    await press(tester, right);
    expect(where(tester), '1:loading');
    await press(tester, down);
    expect(where(tester), startsWith('2:'), reason: 'one row a press');
    await press(tester, up);
    expect(where(tester), '1:loading');
    await press(tester, up);
    expect(where(tester), '0:3');
    await press(tester, down);

    // The posters arrive under the remote.
    core.setState(CoreField.board, board());
    await tester.pumpAndSettle();
    expect(where(tester), '1:0');
  });

  testWidgets('right at a row\'s last tile stays on it', (tester) async {
    await pumpShell(tester, fakeCore(boardJson: board(short: 1)));
    // Continue watching has one tile, with rows of posters under it.
    await press(tester, right);
    expect(where(tester), 'continue');
    // The short row ends in See all, with longer rows above and below.
    await presses(tester, down, 2);
    await presses(tester, right, 2);
    expect(where(tester), '1:see-all');
    await press(tester, right);
    expect(where(tester), '1:see-all');
  });

  testWidgets('left at a row\'s first tile is the menu item of the tab that '
      'is showing, from every row', (tester) async {
    await pumpShell(tester, fakeCore());
    for (var row = 0; row < 4; row++) {
      await press(tester, left);
      expect(where(tester), 'menu:Discover', reason: 'row $row');
      await press(tester, right);
      await press(tester, down);
    }
    // A row whose tiles are walked back to its start.
    await presses(tester, up, 2);
    await presses(tester, right, 3);
    final place = where(tester);
    await presses(tester, left, 3);
    expect(where(tester), '${place.split(':').first}:0');
    await press(tester, left);
    expect(where(tester), 'menu:Discover');
  });

  testWidgets('right from the menu goes back to the tile the remote left, '
      'from whichever menu item', (tester) async {
    await pumpShell(tester, fakeCore());
    await presses(tester, down, 3);
    expect(where(tester), '2:0');
    await press(tester, left);
    expect(where(tester), 'menu:Discover');
    await press(tester, right);
    expect(where(tester), '2:0');

    // Down the menu, without choosing: Discover is still showing.
    await press(tester, left);
    await presses(tester, down, 3);
    expect(where(tester), 'menu:Settings');
    await press(tester, right);
    expect(where(tester), '2:0');
    await press(tester, left);
    expect(where(tester), 'menu:Discover', reason: 'the tab that is showing');

    // From the band too: the tile is not the last thing the menu was
    // entered from, it is the last stop the remote was on in the tab.
    await press(tester, right);
    await presses(tester, up, 3);
    expect(where(tester), 'continue');
    await press(tester, up);
    expect(where(tester), 'band');
    await press(tester, left);
    expect(where(tester), 'menu:Discover');
    await presses(tester, down, 3);
    await press(tester, right);
    expect(where(tester), 'band');
  });

  testWidgets('a row keeps its poster when Continue watching appears above '
      'it', (tester) async {
    final core = fakeCore(continueWatching: nothingToContinue);
    await pumpShell(tester, core);
    expect(where(tester), '0:0');
    await presses(tester, right, 9);
    await press(tester, down);
    await presses(tester, right, 4);
    final lower = where(tester);
    expect(lower, startsWith('1:'));
    // To the row's first poster, to the menu, and on: left of the menu
    // is nothing, and the remote stays on it.
    await presses(tester, left, 20);
    expect(where(tester), 'menu:Discover');

    core.setState(
      CoreField.continueWatchingPreview,
      loadContinueWatchingFixture(),
    );
    await tester.pumpAndSettle();
    expect(find.text('Continue watching'), findsOneWidget);

    // The rows moved down one. Each is still the row it was.
    await press(tester, right);
    expect(where(tester), '1:0');
    await press(tester, up);
    expect(where(tester), '0:9');
    await press(tester, down);
    expect(where(tester), '1:0');
    await press(tester, up);
    await press(tester, up);
    expect(where(tester), 'continue');
  });

  testWidgets('up from the first row is the band, whose ends hold', (
    tester,
  ) async {
    await pumpShell(tester, fakeCore());
    await press(tester, down);
    await presses(tester, right, 4);
    await press(tester, up);
    expect(where(tester), 'continue');
    await press(tester, up);
    expect(where(tester), 'band');
    expect(focusIn<CatalogRows>(), isFalse);

    // To the band's last control, and one more.
    await presses(tester, right, 8);
    expect(where(tester), 'band');
    final last = FocusManager.instance.primaryFocus;
    await press(tester, right);
    expect(FocusManager.instance.primaryFocus, same(last));
    await press(tester, left);
    expect(FocusManager.instance.primaryFocus, isNot(same(last)));
    expect(where(tester), 'band');

    // To its first, and one more: the menu, on this tab.
    await presses(tester, left, 8);
    expect(where(tester), 'menu:Discover');
    await press(tester, right);
    expect(where(tester), 'band');
    expect(focusedLabel(tester), 'All');
  });

  testWidgets('down from the band is the poster left in the first row, '
      'wherever on the band the press is made', (tester) async {
    await pumpShell(tester, fakeCore(continueWatching: nothingToContinue));
    await press(tester, right);
    expect(where(tester), '0:1');
    await press(tester, up);
    expect(where(tester), 'band');
    // Along the band, to a control that is over another poster.
    await presses(tester, right, 3);
    expect(where(tester), 'band');
    await press(tester, down);
    expect(where(tester), '0:1');

    // And a poster the row has scrolled to, from the band's first control.
    await presses(tester, right, 13);
    expect(where(tester), '0:14');
    await press(tester, up);
    await presses(tester, left, 3);
    expect(where(tester), 'band');
    expect(focusedLabel(tester), 'All');
    await press(tester, down);
    expect(where(tester), '0:14');
  });

  testWidgets('down from the band into a row the remote has not been in '
      'lands on its first poster, whatever control it came from', (
    tester,
  ) async {
    final core = fakeCore(continueWatching: nothingToContinue);
    await pumpShell(tester, core);
    await presses(tester, right, 2);
    await press(tester, up);
    await presses(tester, right, 3);
    expect(where(tester), 'band');
    final control = FocusManager.instance.primaryFocus!.rect.center.dx;
    expect(control, greaterThan(200), reason: 'a control right of the start');

    // Another board under the band: the same rows in another order are
    // other rows, and the remote has been in none of them.
    final json = board();
    final catalogs = json['catalogs'] as List<dynamic>;
    json['catalogs'] = [
      catalogs[2],
      catalogs[1],
      catalogs[0],
      ...catalogs.skip(3),
    ];
    core.setState(CoreField.board, json);
    await tester.pumpAndSettle();
    expect(where(tester), 'band');

    await press(tester, down);
    expect(focusIn<CatalogRows>(), isTrue);
    final tile = FocusManager.instance.primaryFocus!.rect;
    expect(tile.top, lessThan(panel.height / 2), reason: 'the first row');
    expect(tile.left, lessThan(control - 100), reason: 'not under the control');
    // The row's first poster: left from it is the menu.
    await press(tester, left);
    expect(where(tester), 'menu:Discover');
  });

  testWidgets('the focused poster stays on the panel when Continue watching '
      'appears above its row', (tester) async {
    // Before the library list is read, when nothing but Continue watching
    // itself says that it changed: the For you row is told of it only
    // once there is a library to tell it with.
    final core = fakeCore(
      continueWatching: nothingToContinue,
      libraryList: false,
    );
    await pumpShell(tester, core);
    await presses(tester, down, 2);
    await presses(tester, right, 3);
    expect(where(tester), '2:3');
    final before = FocusManager.instance.primaryFocus!.rect;

    core.setState(
      CoreField.continueWatchingPreview,
      loadContinueWatchingFixture(),
    );
    await tester.pumpAndSettle();
    expect(where(tester), '2:3');
    final after = FocusManager.instance.primaryFocus!.rect;
    expect(after.bottom, lessThanOrEqualTo(panel.height));
    expect(after.top, closeTo(before.top, 1), reason: 'where it was');
    expect(after.left, closeTo(before.left, 1));
    // The new row is there, a row further up than there used to be one.
    await presses(tester, up, 3);
    expect(where(tester), 'continue');
  });

  for (final (how, answer) in [
    ('fails', failed),
    ('answers with nothing', answeredEmpty),
  ]) {
    testWidgets('a loading row that $how under the remote gives it to the '
        'row below', (tester) async {
      final core = fakeCore(boardJson: boardWith(1, null));
      await pumpShell(tester, core);
      await press(tester, down);
      await presses(tester, right, 3);
      await press(tester, down);
      expect(where(tester), '1:loading');
      final stop = FocusManager.instance.primaryFocus!.rect;

      core.setState(CoreField.board, boardWith(1, answer));
      await tester.pumpAndSettle();
      // The row below is drawn where the lost one was, and the remote is
      // on the poster of it that is where the stop was.
      expect(where(tester), '2:0');
      final now = FocusManager.instance.primaryFocus!.rect;
      // A poster's ring is drawn a little above a waiting box's.
      expect(now.top, closeTo(stop.top, 20));
      expect(now.left, closeTo(stop.left, 1));
      await press(tester, up);
      expect(where(tester), '0:3', reason: 'the row above kept its poster');
    });
  }

  testWidgets('the last row failing under the remote gives it to the row '
      'above', (tester) async {
    // One catalog, still loading, and nothing to continue: the remote
    // starts on the row and has been nowhere else on the board.
    final json = boardWith(0, null);
    json['catalogs'] = (json['catalogs'] as List<dynamic>).take(1).toList();
    final core = fakeCore(boardJson: json, continueWatching: nothingToContinue);
    await pumpShell(tester, core);
    expect(where(tester), '0:loading');
    core.setState(
      CoreField.continueWatchingPreview,
      loadContinueWatchingFixture(),
    );
    await tester.pumpAndSettle();
    expect(where(tester), '0:loading');

    final gone = boardWith(0, failed);
    gone['catalogs'] = (gone['catalogs'] as List<dynamic>).take(1).toList();
    core.setState(CoreField.board, gone);
    await tester.pumpAndSettle();
    expect(where(tester), 'continue');
  });

  testWidgets('at start-up a first row that is still loading takes the '
      'remote, and gives it to its first poster', (tester) async {
    final core = fakeCore(
      boardJson: boardWith(0, null),
      continueWatching: nothingToContinue,
    );
    await pumpShell(tester, core);
    expect(where(tester), '0:loading');

    core.setState(CoreField.board, board());
    await tester.pumpAndSettle();
    expect(where(tester), '0:0');
  });

  testWidgets('a row whose remembered poster has left it takes the remote '
      'on its first poster, not the one under the remote', (tester) async {
    final core = fakeCore();
    await pumpShell(tester, core);
    await press(tester, down);
    await presses(tester, right, 12);
    expect(where(tester), '0:12');
    await press(tester, down);
    await presses(tester, right, 5);
    expect(where(tester), '1:5');

    // The row above loses the poster the remote was on, and those round it.
    final json = board();
    final content =
        (((json['catalogs'] as List<dynamic>)[0] as List<dynamic>).first
                as Map<String, dynamic>)['content']
            as Map<String, dynamic>;
    final all = content['content'] as List<dynamic>;
    content['content'] = [...all.take(8), ...all.skip(16)];
    core.setState(CoreField.board, json);
    await tester.pumpAndSettle();

    await press(tester, up);
    expect(where(tester), '0:0');
  });

  testWidgets('left on the menu stays on the menu', (tester) async {
    await pumpShell(tester, fakeCore());
    await presses(tester, down, 2);
    await presses(tester, right, 4);
    await presses(tester, left, 5);
    expect(where(tester), 'menu:Discover');
    await press(tester, left);
    expect(where(tester), 'menu:Discover');
    await press(tester, down);
    final item = where(tester);
    expect(item, startsWith('menu:'));
    expect(item, isNot('menu:Discover'));
    await press(tester, left);
    expect(where(tester), item);
  });

  /// The names of the posters of catalog row [row], in row order.
  List<String> names(int row) => [
    for (final item in CatalogsWithExtraState.fromJson(
      loadBoardFixture(),
    ).rows[row].items)
      item.name,
  ];

  testWidgets('another type is other rows: down from the band lands on '
      'the first poster of a row at its start', (tester) async {
    // The engine here answers every type with the same board, which is the
    // case that matters: a catalog in the same place under both types.
    await pumpShell(tester, fakeCore(continueWatching: nothingToContinue));
    await presses(tester, right, 14);
    expect(where(tester), '0:14');
    expect(find.text(names(0)[0]), findsNothing, reason: 'scrolled away');

    // To the band's first control by way of the menu, then to Movies.
    await press(tester, up);
    await presses(tester, left, 8);
    expect(where(tester), 'menu:Discover');
    await press(tester, right);
    await press(tester, right);
    expect(focusedLabel(tester), 'Movies');
    await press(tester, LogicalKeyboardKey.select);
    expect(where(tester), 'band');
    final control = FocusManager.instance.primaryFocus!.rect.center.dx;
    expect(
      tester.getTopLeft(find.text(names(0)[0])).dx,
      greaterThan(0),
      reason: 'the row is back at its first poster',
    );

    await press(tester, down);
    expect(where(tester), '0:0', reason: 'not the poster of All');
    final tile = FocusManager.instance.primaryFocus!.rect;
    expect(tile.center.dx, lessThan(control), reason: 'not under the control');
  });

  testWidgets('another type\'s rows start at their first posters, the ones '
      'off the panel too', (tester) async {
    // A fifth row with posters, which is far enough down to be unbuilt
    // while the remote is on the band.
    final json = board();
    final catalogs = json['catalogs'] as List<dynamic>;
    ((catalogs[4] as List<dynamic>).first as Map<String, dynamic>)['content'] =
        ((catalogs[0] as List<dynamic>).first
            as Map<String, dynamic>)['content'];
    await pumpShell(
      tester,
      fakeCore(boardJson: json, continueWatching: nothingToContinue),
    );
    bool onFifth() =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<FocusableTile>()
            ?.memoryId
            ?.startsWith('catalog/4/') ??
        false;
    double along() =>
        Scrollable.of(FocusManager.instance.primaryFocus!.context!)
            .position
            .pixels;

    await presses(tester, down, 4);
    expect(onFifth(), isTrue);
    await presses(tester, right, 12);
    expect(along(), greaterThan(300));

    await presses(tester, up, 5);
    expect(where(tester), 'band');
    await presses(tester, left, 8);
    expect(where(tester), 'menu:Discover');
    for (var i = 0; i < 4 && focusedLabel(tester) != 'Series'; i++) {
      await press(tester, right);
    }
    expect(focusedLabel(tester), 'Series');
    await press(tester, LogicalKeyboardKey.select);

    for (var i = 0; i < 8 && !onFifth(); i++) {
      await press(tester, down);
    }
    expect(onFifth(), isTrue);
    expect(along(), 0);
  });

  testWidgets('down from the last row stays on it, wherever the remote has '
      'been', (tester) async {
    await pumpShell(tester, fakeCore(continueWatching: nothingToContinue));
    await press(tester, up);
    expect(where(tester), 'band');
    await presses(tester, down, 8);
    final last = where(tester);
    expect(last, '5:loading');
    await press(tester, down);
    expect(where(tester), last);
  });

  testWidgets('a row that left the panel comes back scrolled as it was', (
    tester,
  ) async {
    await pumpShell(tester, fakeCore());
    await press(tester, down);
    await presses(tester, right, 12);
    expect(where(tester), '0:12');
    final was = tester.getTopLeft(find.text(names(0)[12])).dx;

    await presses(tester, down, 5);
    expect(find.text(names(0)[12]), findsNothing, reason: 'the row is unbuilt');

    // Back up to the row under it: the row is built again, above the one
    // the remote is on, and nobody has landed on it.
    await presses(tester, up, 4);
    expect(where(tester), startsWith('1:'));
    expect(find.text(names(0)[0]), findsNothing, reason: 'not at its start');
    // Within the little a focused poster's zoom moves its caption by.
    expect(tester.getTopLeft(find.text(names(0)[12])).dx, closeTo(was, 3));

    await press(tester, up);
    expect(where(tester), '0:12');
    expect(tester.getTopLeft(find.text(names(0)[12])).dx, closeTo(was, 0.5));
  });

  testWidgets('a press down onto a poster that is whole on the panel does '
      'not move its row', (tester) async {
    await pumpShell(tester, fakeCore(continueWatching: nothingToContinue));
    await presses(tester, right, 5);
    expect(where(tester), '0:5');
    final first = find.text(names(1)[0]);
    final was = tester.getTopLeft(first).dx;
    double along() =>
        Scrollable.of(FocusManager.instance.primaryFocus!.context!)
            .position
            .pixels;

    // Into the row and along it, which scrolls it, and back up. Then the
    // row is put back at its start, so the poster the row remembers is
    // whole on the panel and right of the middle.
    await press(tester, down);
    expect(where(tester), '1:0');
    await presses(tester, right, 5);
    expect(where(tester), '1:5');
    expect(along(), greaterThan(0));
    final row = Scrollable.of(FocusManager.instance.primaryFocus!.context!);
    await press(tester, up);
    row.position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(first).dx, was);

    await press(tester, down);
    expect(where(tester), '1:5');
    final tile = FocusManager.instance.primaryFocus!.rect;
    expect(tile.left, greaterThan(0));
    expect(tile.right, lessThan(panel.width));
    // The row has room to move for this poster, so staying is a choice.
    final strip = tester.getRect(
      find.ancestor(of: first, matching: find.byType(ListView)).first,
    );
    expect(
      tile.center.dx - strip.center.dx,
      greaterThan(5),
      reason: 'right of the middle, where a row scrolls to centre a tile',
    );
    expect(tester.getTopLeft(first).dx, was);
    expect(along(), 0);

    // A step along the row still brings the next poster to the middle.
    await press(tester, right);
    expect(along(), greaterThan(0));
  });

  testWidgets('up from the first row is the band control the remote was '
      'last on', (tester) async {
    await pumpShell(tester, fakeCore(continueWatching: nothingToContinue));
    await presses(tester, right, 6);
    // The remote has not been on the band: the control nearest above.
    await press(tester, up);
    expect(where(tester), 'band');
    final nearest = focusedLabel(tester);
    expect(nearest, isNot('All'));

    for (var i = 0; i < 8 && focusedLabel(tester) != 'All'; i++) {
      await press(tester, left);
    }
    expect(where(tester), 'band');
    expect(focusedLabel(tester), 'All');
    await press(tester, down);
    expect(where(tester), '0:6');

    await press(tester, up);
    expect(where(tester), 'band');
    expect(focusedLabel(tester), 'All');
    await press(tester, down);
    expect(where(tester), '0:6');
  });

  group('Back from a catalog a row\'s See all opened', () {
    /// How far down the board is scrolled.
    double boardScroll(WidgetTester tester) => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byKey(const Key('board-rows')),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position
        .pixels;

    /// The types the rows were planned for, in order: null is All.
    List<String?> rowPlans(FakeCoreClient core) => [
      for (final action in core.dispatched)
        if (action.field == CoreField.board &&
            action.action['action'] == 'Load')
          ((action.action['args'] as Map)['args'] as Map)['type'] as String?,
    ];

    /// Walks down to catalog row [row], cut short so its See all is near,
    /// and presses it.
    /// Continue watching is the first row unless [continuing] is false.
    Future<void> openSeeAllOf(
      WidgetTester tester,
      int row, {
      bool continuing = true,
    }) async {
      await presses(tester, down, continuing ? row + 1 : row);
      await presses(tester, right, 2);
      expect(where(tester), '$row:see-all');
      // Pumped, not settled: a catalog not yet answered is a spinner.
      await tester.sendKeyEvent(select);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('See all'), findsNothing, reason: 'the catalog is up');
    }

    testWidgets('is the rows it was opened from, where they were, with the '
        'remote on that See all', (tester) async {
      final core = fakeCore(boardJson: board(short: 2));
      await pumpShell(tester, core);
      await presses(tester, down, 3);
      final scrolled = boardScroll(tester);
      expect(scrolled, greaterThan(0), reason: 'a row down the page');
      await presses(tester, up, 3);
      await openSeeAllOf(tester, 2);

      await systemBack(tester);

      expect(where(tester), '2:see-all');
      expect(boardScroll(tester), scrolled);
      expect(rowPlans(core), [null], reason: 'All\'s rows, kept');
      expect(focusedLabel(tester), isNot('Movies'));
    });

    testWidgets('a row that has gone meanwhile hands the remote to the '
        'nearest row still there', (tester) async {
      final core = fakeCore(boardJson: board(short: 1));
      await pumpShell(tester, core);
      await openSeeAllOf(tester, 1);

      // The board loses every row from that one on.
      final fewer = board(short: 1);
      (fewer['catalogs'] as List<dynamic>).removeRange(1, 6);
      core.setState(CoreField.board, fewer);
      await tester.pump();
      await systemBack(tester);

      expect(where(tester), startsWith('0:'));
    });

    /// [json] with catalog rows [rows] failed: they leave the board, and
    /// every other row keeps its name.
    Map<String, dynamic> failing(Map<String, dynamic> json, List<int> rows) {
      for (final row in rows) {
        (((json['catalogs'] as List<dynamic>)[row] as List<dynamic>).first
                as Map<String, dynamic>)['content'] =
            failed;
      }
      return json;
    }

    testWidgets('a row that appeared above meanwhile moves the row down, and '
        'Back is still to its See all', (tester) async {
      final core = fakeCore(
        boardJson: board(short: 1),
        continueWatching: nothingToContinue,
      );
      await pumpShell(tester, core);
      await openSeeAllOf(tester, 1, continuing: false);

      core.setState(
        CoreField.continueWatchingPreview,
        loadContinueWatchingFixture(),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await systemBack(tester);

      expect(where(tester), '1:see-all');
    });

    testWidgets('a row above that failed meanwhile moves the row up, and '
        'Back is still to its See all', (tester) async {
      final core = fakeCore(boardJson: board(short: 2));
      await pumpShell(tester, core);
      await openSeeAllOf(tester, 2);

      core.setState(CoreField.board, failing(board(short: 2), [0]));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await systemBack(tester);

      expect(where(tester), '2:see-all');
    });

    testWidgets('the row itself gone meanwhile hands the remote to the row '
        'that was below it, wherever that is drawn now', (tester) async {
      final core = fakeCore(boardJson: board(short: 2));
      await pumpShell(tester, core);
      await openSeeAllOf(tester, 2);

      // It and a row above it.
      core.setState(CoreField.board, failing(board(short: 2), [0, 2]));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await systemBack(tester);

      expect(where(tester), startsWith('3:'));
    });

    testWidgets('a catalog the menu opened afterwards is not one a See all '
        'opened: Back from it stays on the band', (tester) async {
      final core = fakeCore(boardJson: board(short: 2), discover: true);
      await pumpShell(tester, core);
      await openSeeAllOf(tester, 2);
      await systemBack(tester);
      expect(where(tester), '2:see-all');

      // Up to the band, Movies, and a catalog from its menu.
      for (var i = 0; i < 6 && where(tester) != 'band'; i++) {
        await press(tester, up);
      }
      for (var i = 0; i < 6 && focusedLabel(tester) != 'Movies'; i++) {
        await press(tester, right);
      }
      expect(focusedLabel(tester), 'Movies');
      await press(tester, select);
      for (var i = 0; i < 6 && focusedTooltip() == null; i++) {
        await press(tester, right);
      }
      expect(focusedTooltip(), startsWith('Catalog:'));
      await press(tester, select);
      await press(tester, down);
      await press(tester, down);
      await tester.sendKeyEvent(select);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('See all'), findsNothing, reason: 'the catalog is up');

      await systemBack(tester);

      expect(where(tester), 'band');
    });

    testWidgets('a genre chosen in the catalog meanwhile is the same '
        'catalog: Back is still to its See all', (tester) async {
      final core = fakeCore(boardJson: board(short: 0), discover: true);
      await pumpShell(tester, core);
      await openSeeAllOf(tester, 0);
      // Up to the band, along to the genre menu, and a genre.
      for (var i = 0; i < 4 && where(tester) != 'band'; i++) {
        await press(tester, up);
      }
      for (var i = 0; i < 8 && focusedTooltip() != 'Genre: Any'; i++) {
        await press(tester, right);
      }
      expect(focusedTooltip(), 'Genre: Any');
      await press(tester, select);
      await press(tester, down);
      expect(focusedLabel(tester), 'Action');
      await press(tester, select);

      await systemBack(tester);

      expect(where(tester), '0:see-all');
    });
  });
}
