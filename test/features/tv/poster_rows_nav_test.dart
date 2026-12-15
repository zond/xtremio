/// Where a remote's arrows go in [PosterRows], the rows Search draws its
/// results in on a television.
library;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/discover/catalog_rows.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/widgets/tv_row_ends.dart';

import '../../support/fixtures.dart';
import '../../support/tv.dart';

const up = LogicalKeyboardKey.arrowUp;
const down = LogicalKeyboardKey.arrowDown;
const left = LogicalKeyboardKey.arrowLeft;
const right = LogicalKeyboardKey.arrowRight;

List<MetaItemPreview> items(int row) =>
    CatalogsWithExtraState.fromJson(loadBoardFixture()).rows[row].items;

/// Three rows: twelve posters, two, and twelve.
List<PosterRow> rows() => [
  PosterRow(title: 'Long', items: items(0).take(12).toList()),
  PosterRow(title: 'Short', items: items(1).take(2).toList()),
  PosterRow(title: 'Other', items: items(2).take(12).toList()),
];

/// [shown] as Search mounts its rows, on a Google TV's panel: under [rail]
/// when there is a menu, and as the rows of [subject].
Future<void> show(
  WidgetTester tester,
  List<PosterRow> shown, {
  VoidCallback? rail,
  Object? subject,
}) async {
  tester.view.physicalSize = const Size(1920, 1080);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final view = PosterRows(
    key: const Key('results'),
    rows: shown,
    subject: subject,
    onOpen: (_) {},
  );
  await tester.pumpWidget(
    DeviceScope(
      profile: tv,
      child: MaterialApp(
        home: Scaffold(
          body: rail == null ? view : TvRail(toShowing: rail, child: view),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// The rows on a Google TV's panel, under [rail] when there is a menu.
Future<void> pumpRows(
  WidgetTester tester, {
  VoidCallback? rail,
  List<PosterRow>? shown,
  Object? subject,
}) async {
  await show(tester, shown ?? rows(), rail: rail, subject: subject);
  // Nothing in these rows asks for the remote, so it is put on the first.
  FocusScope.of(tester.element(find.byType(PosterRows)))
      .traversalDescendants
      .first
      .requestFocus();
  await tester.pumpAndSettle();
}

/// Where the remote is: `row:place`, among [shown].
String where(WidgetTester tester, [List<PosterRow>? shown]) {
  final name = focusedTileName(tester);
  for (final (index, row) in (shown ?? rows()).indexed) {
    final place = row.items.indexWhere((item) => item.name == name);
    if (place >= 0) return '$index:$place';
  }
  return 'elsewhere';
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

void main() {
  testWidgets('a short row is a stop, and each row keeps its poster', (
    tester,
  ) async {
    await pumpRows(tester);
    expect(where(tester), '0:0');
    await presses(tester, right, 9);
    expect(where(tester), '0:9');

    // A row the remote has not been in takes it on its first poster,
    // whatever column it came from.
    await press(tester, down);
    expect(where(tester), '1:0');
    await press(tester, right);
    expect(where(tester), '1:1');
    await press(tester, down);
    expect(where(tester), '2:0');
    await presses(tester, right, 2);
    final lower = where(tester);

    await press(tester, up);
    expect(where(tester), '1:1');
    await press(tester, up);
    expect(where(tester), '0:9');
    await presses(tester, down, 2);
    expect(where(tester), lower);
  });

  testWidgets('right at a row\'s last poster stays, and left at its first '
      'stays where there is no menu', (tester) async {
    await pumpRows(tester);
    await press(tester, down);
    expect(where(tester), '1:0');
    await press(tester, left);
    expect(where(tester), '1:0');
    await press(tester, right);
    expect(where(tester), '1:1');
    await press(tester, right);
    expect(where(tester), '1:1');
  });

  testWidgets('left at a row\'s first poster asks for the menu', (
    tester,
  ) async {
    var asked = 0;
    await pumpRows(tester, rail: () => asked++);
    await press(tester, down);
    await press(tester, right);
    await press(tester, left);
    expect(asked, 0, reason: 'not from the second poster');
    await press(tester, left);
    expect(asked, 1);
    expect(where(tester), '1:0');
  });

  testWidgets('a row that arrives above the others leaves the remote on its '
      'poster, on the panel, and each row its own', (tester) async {
    // No title is in two of them, so a name says which row it is in.
    final a = PosterRow(title: 'A', items: items(1).take(12).toList());
    final b = PosterRow(title: 'B', items: items(0).take(12).toList());
    final c = PosterRow(title: 'C', items: items(0).skip(12).take(12).toList());
    expect({
      for (final row in [a, b, c])
        for (final item in row.items) item.name,
    }, hasLength(36));
    await pumpRows(tester, shown: [b, c]);
    await presses(tester, right, 6);
    await press(tester, down);
    // To the lower row's start, which is not under the upper row's sixth
    // poster: only what each row remembers takes the remote between them.
    await presses(tester, left, 12);
    final lower = where(tester, [b, c]);
    expect(lower, '1:0');
    await press(tester, up);
    expect(where(tester, [b, c]), '0:6');

    // Another addon answers, and its row goes in above.
    await show(tester, [a, b, c]);
    expect(where(tester, [a, b, c]), '1:6', reason: 'the poster it was on');
    final after = FocusManager.instance.primaryFocus!.rect;

    await press(tester, down);
    expect(where(tester, [b, c]), lower, reason: 'the lower row\'s own');
    await press(tester, up);
    expect(where(tester, [b, c]), '0:6');
    // The row had been scrolled to where landing on it puts it.
    final landed = FocusManager.instance.primaryFocus!.rect;
    expect(after.top, closeTo(landed.top, 1));
    expect(after.left, closeTo(landed.left, 1));
    await press(tester, up);
    expect(where(tester, [a, b, c]), startsWith('0:'), reason: 'the new row');
  });

  testWidgets('the rows of another query remember nothing of the last', (
    tester,
  ) async {
    await pumpRows(tester, subject: 'one');
    await presses(tester, right, 9);
    await press(tester, down);
    await press(tester, down);
    await presses(tester, left, 12);
    expect(where(tester), '2:0');
    // The same query again, as when more of its rows arrive: kept.
    await show(tester, rows(), subject: 'one');
    await presses(tester, up, 2);
    expect(where(tester), '0:9');
    await presses(tester, down, 2);
    expect(where(tester), '2:0');

    // Another query, answered with the very same rows.
    await show(tester, rows(), subject: 'two');
    await press(tester, up);
    expect(where(tester), '1:0', reason: 'under the poster come from');
    await press(tester, up);
    final place = where(tester);
    expect(place, startsWith('0:'));
    expect(place, isNot('0:9'), reason: 'not the last query\'s poster');
  });

  testWidgets('the rows of another query start from their first posters', (
    tester,
  ) async {
    final first = find.text(items(0).first.name);
    await pumpRows(tester, subject: 'one');
    await presses(tester, right, 9);
    await press(tester, down);
    await press(tester, right);
    expect(where(tester), '1:1');
    expect(first, findsNothing, reason: 'the row above is scrolled along');
    // The same query again: as it was.
    await show(tester, rows(), subject: 'one');
    expect(first, findsNothing);

    await show(tester, rows(), subject: 'two');
    expect(tester.getTopLeft(first).dx, greaterThan(0));
    expect(where(tester), '1:1', reason: 'the remote is where it was');
  });

  testWidgets('a row that left the panel starts from its first poster for '
      'another query, and as it was for the same one', (tester) async {
    final five = [
      for (final (index, title) in ['A', 'B', 'C', 'D', 'E'].indexed)
        PosterRow(
          title: title,
          items: items(index % 3).skip(index ~/ 3 * 12).take(12).toList(),
        ),
    ];
    final first = find.text(five[4].items.first.name);
    final ninth = find.text(five[4].items[9].name);
    await pumpRows(tester, shown: five, subject: 'one');
    await presses(tester, down, 4);
    await presses(tester, right, 9);
    expect(where(tester, five), '4:9');
    await presses(tester, up, 4);
    expect(where(tester, five), startsWith('0:'));
    expect(ninth, findsNothing, reason: 'the row is unbuilt');

    // The same query again: the row comes back as it was.
    await show(tester, five, subject: 'one');
    await presses(tester, down, 3);
    expect(where(tester, five), startsWith('3:'));
    expect(ninth, findsOneWidget);
    expect(first, findsNothing);
    await presses(tester, up, 3);
    expect(ninth, findsNothing);

    await show(tester, five, subject: 'two');
    await presses(tester, down, 3);
    expect(where(tester, five), startsWith('3:'));
    expect(tester.getTopLeft(first).dx, greaterThan(0));
  });

  testWidgets('two rows under one heading are two rows', (tester) async {
    final twins = [
      PosterRow(title: 'Movies', items: items(0).take(12).toList()),
      PosterRow(title: 'Movies', items: items(1).take(12).toList()),
    ];
    expect(PosterRows.idsOf(twins).toSet(), hasLength(2));
    await pumpRows(tester, shown: twins);
    await presses(tester, right, 8);
    await press(tester, down);
    await presses(tester, left, 5);
    final lower = where(tester, twins);
    expect(lower, startsWith('1:'));
    await press(tester, up);
    expect(where(tester, twins), '0:8');
    await press(tester, down);
    expect(where(tester, twins), lower);
  });
}
