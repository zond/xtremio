import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/widgets/focusable_tile.dart';

import '../support/tv.dart';

void main() {
  Widget harness(FocusMemoryStore store, {required bool withDefault}) =>
      DeviceScope(
        profile: tv,
        child: MaterialApp(
          home: Scaffold(
            body: FocusMemory(
              store: store,
              child: Row(
                children: [
                  FocusableTile(onTap: () {}, child: const Text('other')),
                  if (withDefault)
                    FocusableTile(
                      defaultFocus: true,
                      onTap: () {},
                      child: const Text('first'),
                    ),
                ],
              ),
            ),
          ),
        ),
      );

  testWidgets('the tile a memory starts on is named by it while it is built', (
    tester,
  ) async {
    final store = FocusMemoryStore();
    await tester.pumpWidget(harness(store, withDefault: true));
    await tester.pumpAndSettle();

    // It took the remote itself, and it is the node the memory names.
    final stop = store.defaultStop;
    expect(stop, isNotNull);
    expect(FocusManager.instance.primaryFocus, same(stop));
    expect(focusedLabel(tester), 'first');

    // Gone from the tree, it is nobody's start: its node is disposed, and a
    // request on it would be an error.
    await tester.pumpWidget(harness(store, withDefault: false));
    await tester.pumpAndSettle();
    expect(store.defaultStop, isNull);
  });
}
