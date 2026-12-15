import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/search/search_screen.dart';
import 'package:xtremio/features/sharing/idle_sharing.dart';
import 'package:xtremio/features/sharing/sharing_activity.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/shell/root_shell.dart';

import '../support/fake_core_client.dart';
import '../support/fake_sharing.dart';
import '../support/fixtures.dart';

/// A tab's screen is the same screen whichever shape the shell is in.
///
/// At 720 wide the shell swaps its bottom bar for a rail, which a phone
/// turned on its side crosses. The screen then sits at another place in
/// the tree, and without a key of its own it was built again from nothing:
/// what was typed or scrolled to was lost, and the Search field took focus
/// as a new field does and raised the keyboard, under a title too.
void main() {
  const portrait = Size(400, 800);
  const landscape = Size(800, 400);

  Future<void> mount(WidgetTester tester) async {
    tester.view.physicalSize = portrait;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);

    final monitor = SharingActivityMonitor(
      client: FakeSharingActivity(answer: traffic(up: false)),
      period: const Duration(milliseconds: 20),
    );
    addTearDown(monitor.dispose);
    final prefs = AppPrefs.inMemory();
    final policy = IdleSharingPolicy(
      prefs: prefs,
      server: RecordingServerSettings(),
      hold: RecordingSharingHold(),
    );
    addTearDown(policy.dispose);
    policy.start();
    final core = FakeCoreClient(
      state: {
        CoreField.ctx: loadCtxLoggedInFixture(),
        CoreField.board: loadBoardFixture(),
        CoreField.continueWatchingPreview: loadContinueWatchingFixture(),
        CoreField.discover: loadDiscoverFixture(),
        CoreField.search: <String, dynamic>{
          'selected': null,
          'catalogs': <Object>[],
          'catalogLabels': <Object>[],
        },
        CoreField.library: loadLibraryFixture(),
      },
      initInfo: CoreInitInfo(
        serverBaseUrl: Uri.parse('http://127.0.0.1:11470/'),
        schemaVersion: 25,
      ),
    );
    await tester.pumpWidget(
      DeviceScope(
        profile: const DeviceProfile(isTv: false, hasTouch: true),
        child: CoreScope(
          client: core,
          initInfo: core.initInfo,
          child: PrefsScope(
            prefs: prefs,
            child: SharingScope(
              policy: policy,
              monitor: monitor,
              child: const MaterialApp(home: RootShell()),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Finder field() => find.byKey(const Key('search-field'), skipOffstage: false);

  State searchState(WidgetTester tester) =>
      tester.state(find.byType(SearchScreen, skipOffstage: false));

  String typed(WidgetTester tester) => tester
      .widget<EditableText>(
        find.descendant(
          of: field(),
          matching: find.byType(EditableText, skipOffstage: false),
          skipOffstage: false,
        ),
      )
      .controller
      .text;

  /// The search is never answered here, so its progress bar runs for as
  /// long as the screen is up and `pumpAndSettle` would not return.
  Future<void> settle(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  }

  Future<void> turn(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    await settle(tester);
  }

  Future<void> openSearchAndType(WidgetTester tester) async {
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Search'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.enterText(field(), 'heat');
    await tester.pump(SearchScreen.debounce);
    await settle(tester);
  }

  testWidgets('turning the phone keeps the tab and what was typed in it', (
    tester,
  ) async {
    await mount(tester);
    expect(find.byType(NavigationBar), findsOneWidget);
    await openSearchAndType(tester);
    final before = searchState(tester);

    await turn(tester, landscape);
    expect(find.byType(NavigationRail), findsOneWidget, reason: 'the rail');
    expect(searchState(tester), same(before));
    expect(typed(tester), 'heat');

    await turn(tester, portrait);
    expect(find.byType(NavigationBar), findsOneWidget, reason: 'the bar');
    expect(searchState(tester), same(before));
    expect(typed(tester), 'heat');
  });

  testWidgets('turning it under a pushed screen raises no keyboard', (
    tester,
  ) async {
    await mount(tester);
    await openSearchAndType(tester);
    final before = searchState(tester);

    tester
        .state<NavigatorState>(find.byType(Navigator))
        .push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('a title')),
          ),
        );
    await settle(tester);
    expect(tester.testTextInput.isVisible, isFalse, reason: 'under a title');

    await turn(tester, landscape);
    expect(find.text('a title'), findsOneWidget);
    expect(tester.testTextInput.isVisible, isFalse);
    expect(searchState(tester), same(before));
    expect(typed(tester), 'heat');
  });
}
