import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/widgets/tv_row_ends.dart';

import '../support/tv.dart';

const left = LogicalKeyboardKey.arrowLeft;
const right = LogicalKeyboardKey.arrowRight;

/// A row of three buttons between a button on each side of it, which is
/// where directional focus would take a press off the row's ends.
Widget harness({
  required DeviceProfile profile,
  bool leftToRail = false,
  VoidCallback? rail,
}) {
  Widget button(String label) => ElevatedButton(
    focusNode: FocusNode(debugLabel: label),
    onPressed: () {},
    child: Text(label),
  );
  final row = TvRowEnds(
    leftToRail: leftToRail,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [button('a'), button('b'), button('c')],
    ),
  );
  return DeviceScope(
    profile: profile,
    child: MaterialApp(
      home: Scaffold(
        body: Row(
          children: [
            button('before'),
            rail == null ? row : TvRail(toShowing: rail, child: row),
            button('after'),
          ],
        ),
      ),
    ),
  );
}

String? focused() => FocusManager.instance.primaryFocus?.debugLabel;

Future<void> start(WidgetTester tester, String label) async {
  Focus.of(tester.element(find.text(label))).requestFocus();
  await tester.pumpAndSettle();
  expect(focused(), label);
}

void main() {
  testWidgets('a sideways press at either end of the row stays on it', (
    tester,
  ) async {
    useScreen(tester, tvSize);
    await tester.pumpWidget(harness(profile: tv));
    await start(tester, 'b');
    await press(tester, right);
    expect(focused(), 'c');
    await press(tester, right);
    expect(focused(), 'c');
    await press(tester, left);
    await press(tester, left);
    expect(focused(), 'a');
    await press(tester, left);
    expect(focused(), 'a');
  });

  testWidgets('left at the first stop asks for the menu when the row is '
      'told to, and only there', (tester) async {
    useScreen(tester, tvSize);
    var asked = 0;
    await tester.pumpWidget(
      harness(profile: tv, leftToRail: true, rail: () => asked++),
    );
    await start(tester, 'b');
    await press(tester, left);
    expect(asked, 0);
    await press(tester, left);
    expect(asked, 1);
    expect(focused(), 'a');
    await press(tester, right);
    await press(tester, right);
    await press(tester, right);
    expect(asked, 1, reason: 'right is not the way to the menu');

    // A row that was not told to holds, menu or no menu.
    await tester.pumpWidget(harness(profile: tv, rail: () => asked++));
    await start(tester, 'a');
    await press(tester, left);
    expect(asked, 1);
    expect(focused(), 'a');
  });

  testWidgets('off a television the row is its child, and a press leaves it', (
    tester,
  ) async {
    useScreen(tester, tvSize);
    await tester.pumpWidget(
      harness(profile: const DeviceProfile(isTv: false, hasTouch: false)),
    );
    await start(tester, 'c');
    await press(tester, right);
    expect(focused(), 'after');
  });
}
