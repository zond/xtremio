import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/app.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/addons/addon_details_screen.dart';
import 'package:xtremio/features/credits/person_screen.dart';
import 'package:xtremio/features/credits/title_credits.dart';
import 'package:xtremio/features/credits/xtremio_credits.dart';
import 'package:xtremio/features/addons/addons_screen.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/tv_source_row.dart';
import 'package:xtremio/features/diagnostics/clear_cache.dart';
import 'package:xtremio/features/diagnostics/diagnostics_screen.dart';
import 'package:xtremio/features/diagnostics/server_storage_screen.dart';
import 'package:xtremio/features/discover/discover_screen.dart';
import 'package:xtremio/features/downloads/downloads_screen.dart';
import 'package:xtremio/features/drive/drive_native_pair_screen.dart';
import 'package:xtremio/features/drive/drive_pairing_screen.dart';
import 'package:xtremio/features/drive/remote_files.dart';
import 'package:xtremio/features/library/library_screen.dart';
import 'package:xtremio/features/player/playback_tracks.dart';
import 'package:xtremio/features/player/track_menus.dart';
import 'package:xtremio/features/search/search_screen.dart';
import 'package:xtremio/features/settings/account_section.dart';
import 'package:xtremio/features/settings/settings_screen.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/shell/root_shell.dart';
import 'package:xtremio/shell/tv_density.dart';
import 'package:xtremio/widgets/explained.dart';
import 'package:xtremio/widgets/readout.dart';
import 'package:xtremio/widgets/tv_text_field.dart';

import '../../support/explained.dart';
import '../../support/fake_core_client.dart';
import '../../support/fake_credits_provider.dart';
import '../../support/fake_diagnostics_client.dart';
import '../../support/fake_downloads_client.dart';
import '../../support/fake_drive_native_picker.dart';
import '../../support/fake_drive_pairing_service.dart';
import '../../support/fake_secret_store.dart';
import '../../support/fake_server_cache.dart';
import '../../support/fixtures.dart';
import '../../support/player_harness.dart';
import '../../support/text_entry.dart';
import '../../support/tv.dart';

/// What this file does not catch.
///
/// It is a guard on a cosmetic fault -- a focusable the remote can land on
/// with nothing drawn to say so -- and one that shows itself the first time
/// anybody uses a television. It is worth what it costs and no more, so the
/// gaps below are recorded rather than closed:
///
/// - `countStops` gives up at its limit without saying so, so a screen with
///   more stops than that has the rest of its tab order unpressed.
/// - A claim in `unopened` is only as good as the state its mount draws. A
///   mount whose fixture leaves an action disabled proves nothing about that
///   action, because a disabled control is not a stop.
/// - Each mount attaches its own `Pushed` observer by hand. One that does not
///   turns the route half of the check off silently.
/// - A surface that appears without pushing a route -- an overlay, an inline
///   expansion -- is not seen as something opening.
///
/// Each of those was measured by planting an unmarked stop and watching the
/// suite stay green. Fix one if it ever hides something real; do not mistake
/// a pass here for coverage.

/// One walk: a screen mounted under a television and driven with a remote.
typedef Walk = Future<void> Function(WidgetTester tester);

/// A walk, the `*_screen.dart` it is about, and what it is called.
typedef Case = ({String screen, String name, Walk walk});

Case walk(String screen, String name, Walk walk) =>
    (screen: screen, name: name, walk: walk);

/// One mount: a screen put under a television, with the observer that
/// counts what it pushes.
///
/// A mount rather than a walk, because proving that a screen opens nothing
/// means pressing one stop at a time on a screen nothing has been pressed
/// on yet -- so the mount is run again for every press.
typedef Mount = Future<Pushed> Function(WidgetTester tester);

/// A screen that opens nothing over itself, and the mount that is driven
/// to prove it.
typedef Claim = ({String screen, String name, Mount mount});

Claim claim(String screen, String name, Mount mount) =>
    (screen: screen, name: name, mount: mount);

/// What a screen has put on its navigator since it was mounted.
///
/// A dialog, a sheet, a menu with a route of its own and another screen are
/// all a push, and [unopened] is about a screen that makes none: counting
/// them is how the claim that a screen opens nothing is checked.
class Pushed extends NavigatorObserver {
  int count = 0;

  /// What was pushed last, so a failure can say what appeared.
  Route<dynamic>? last;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previous) {
    count++;
    last = route;
  }
}

/// Every screen the remote can reach, walked stop by stop under a
/// television profile, checking that this app says where the remote is.
///
/// Everything built on Material's own primitives draws Flutter's default
/// focus tint unless told otherwise -- an overlay of about a tenth, no
/// outline, deaf to the Bold switch -- which on a projector in a lit room
/// is no indicator at all. A screen added without one fails here rather
/// than being invisible until somebody watches it on a projector.
///
/// [focusMarks] says what "marked" means -- what is drawn on the control
/// the remote is standing on -- and, more usefully, what it does not.
///
/// **Two walks per screen, and the second is the one that has to be
/// proved.** [drawn] walks every screen as it is first drawn. [opened]
/// walks what a screen puts *over* itself -- a dialog, a menu, a sheet --
/// which is not an extra: each of those is a route with a scope and a
/// surface of its own, and they are where most of the controls a viewer
/// presses on a television actually are. A screen that opens nothing over
/// itself on a television is in [unopened] instead.
///
/// **Nothing here is excused by writing a reason.** A written claim that a
/// screen opens nothing can be wrong and still read as covered, so an
/// entry in [unopened] is a *mount*, and the claim is a measurement:
/// [proveNothingOpens] drives every stop of that screen with the two
/// presses a remote has -- select, and the menu key, which is how a
/// television delivers a hold -- and fails on a route being pushed or a
/// menu opening. A screen with a dialog behind any of its stops cannot be
/// listed there whatever is written about it.
///
/// **Why the claims are checked rather than every screen probed.** A
/// stronger mechanism -- drive every stop of every screen, walk whatever
/// answers -- would push a details screen with no downloads scope from a
/// poster tile, spin forever on a catalog card's progress bar, and want a
/// real libmpv from a source card, so a third of its presses would fail
/// for reasons that are about this harness rather than about the app.
/// That trades a claim that can be false for a suite that is flaky, which
/// is the same bargain in another currency. So the screens that open
/// something are walked by hand in [opened], where writing the walk is
/// what says the surface exists, and the screens that open nothing say so
/// by being driven.
///
/// All three lists are tables rather than prose, and the tests below are
/// built from them, so a screen cannot be *named* as covered without a
/// walk really running. The last test in the file reads the source tree
/// and requires every `*_screen.dart` to appear in [drawn], and in exactly
/// one of [opened] and [unopened].
void main() {
  /// [screen] under a television, in the theme `XtremioApp` would have
  /// given it, with the emphasis turned up -- the setting this whole
  /// mechanism exists for, and the one under which a missing indicator is
  /// most obviously missing.
  ///
  /// [pushed] puts it on the navigator over a blank route, which is how
  /// the app reaches everything that is not one of the shell's four tabs.
  /// That is not a detail of the harness: an [AppBar] grows its back
  /// button only when there is something to pop, and on a protected
  /// addon's detail screen -- installed, official and up to date, so no
  /// Install, Update or Uninstall is drawn -- that button is the only
  /// thing the remote can land on at all.
  ///
  /// [pushes] watches the navigator, and keys the subtree as well: a mount
  /// run a second time with the same widgets would otherwise update the
  /// screen that is already there, state and all, and what
  /// [proveNothingOpens] needs is a screen nothing has been pressed on.
  Widget onTv(
    Widget screen, {
    AppPrefs? prefs,
    bool pushed = false,
    Pushed? pushes,
  }) {
    final emphasis = prefs?.focusEmphasis ?? FocusEmphasis.bold;
    return KeyedSubtree(
      key: pushes == null ? null : ObjectKey(pushes),
      child: DeviceScope(
        profile: tv,
        child: MaterialApp(
          theme: XtremioApp.themeFor(isTv: true, emphasis: emphasis),
          builder: TvMediaQuery.builder,
          navigatorObservers: [?pushes],
          initialRoute: pushed ? '/screen' : '/',
          routes: {
            '/': (_) => pushed ? const Scaffold() : screen,
            if (pushed) '/screen': (_) => screen,
          },
        ),
      ),
    );
  }

  /// Preferences that persist nothing, set to bold.
  AppPrefs bold() => AppPrefs.inMemory()..setFocusEmphasis(FocusEmphasis.bold);

  /// A Drive pairing over fakes, for the screens that need the scope: the
  /// board, because its link button pushes the pairing screen, and the
  /// pairing screen itself.
  DriveAccount drive() {
    final prefs = AppPrefs.inMemory();
    final account = DriveAccount(prefs: prefs, secrets: FakeSecretStore());
    addTearDown(() {
      account.dispose();
      prefs.dispose();
    });
    return account;
  }

  /// Everything the core has to answer for the screens below to settle,
  /// with [overrides] laid over it for a walk that needs a state the
  /// recorded fixtures do not have.
  FakeCoreClient fullCore([
    Map<CoreField, Map<String, dynamic>> overrides = const {},
  ]) => FakeCoreClient(
    state: {
      CoreField.ctx: loadCtxLoggedOutFixture(),
      CoreField.board: loadBoardFixture(),
      CoreField.continueWatchingPreview: loadContinueWatchingFixture(),
      CoreField.discover: loadDiscoverFixture(),
      CoreField.search: loadSearchFixture(),
      CoreField.library: loadLibraryFixture(),
      CoreField.metaDetails: loadMetaDetailsFixture(),
      CoreField.installedAddons: loadInstalledAddonsFixture(),
      CoreField.remoteAddons: loadRemoteAddonsFixture(),
      CoreField.addonDetails: loadAddonDetailsFixture(),
      ...overrides,
    },
  );

  /// An `Err` page: what a catalog whose addon could not answer looks like.
  Map<String, dynamic> failedPage(String message) => {
    'type': 'Err',
    'content': {
      'type': 'Env',
      'content': {'code': 1, 'message': message},
    },
  };

  /// The board fixture with the catalog at [index] failed. Catalog 4 is
  /// the channels addon's, which the logged-out profile has installed and
  /// does not protect -- so the failure card offers Uninstall, which is
  /// the dialog this screen opens over itself.
  Map<String, dynamic> boardWithFailure(int index, String message) {
    final board = loadBoardFixture();
    final catalogs = board['catalogs'] as List<dynamic>;
    ((catalogs[index] as List<dynamic>)[0] as Map<String, dynamic>)['content'] =
        failedPage(message);
    return board;
  }

  /// The addon details fixture with the protected flag cleared.
  ///
  /// What is recorded is Cinemeta, which every profile protects: the
  /// screen then draws no action at all, and a screen with nothing to
  /// press proves nothing about what its presses open.
  Map<String, dynamic> removableAddonDetails() {
    final details = loadAddonDetailsFixture();
    final local = details['localAddon'] as Map<String, dynamic>;
    final flags = local['flags'] as Map<String, dynamic>;
    flags['protected'] = false;
    return details;
  }

  /// The movie kept offline from another release, finished.
  ///
  /// A source card's hold is then the download affordance, and taking it
  /// asks before dropping the copy already on the device -- the one
  /// `showDialog` the details screen makes on a television.
  FakeDownloadsClient keptFromAnotherRelease() {
    const entry = {
      'metaId': 'tt0063350',
      'videoId': 'tt0063350',
      'name': 'Night of the Living Dead',
      'stream': {'infoHash': 'ffff', 'fileIdx': 0},
      'infoHash': 'ffff',
      'fileIdx': 0,
      'size': 4200000000,
      'downloaded': 4200000000,
      'state': 'complete',
      'path': null,
    };
    return FakeDownloadsClient(
      registry: DownloadsRegistry(
        items: {DownloadView(entry).key: DownloadView(entry)},
      ),
    );
  }

  /// Somebody with two rows of titles, for the person's page.
  Person somebody() => Person(
    id: 1,
    name: 'Somebody',
    biography: 'They made films.',
    sections: [
      for (final (key, label) in [
        ('acting', 'Actor'),
        ('self', 'As themselves'),
      ])
        PersonSection(
          key: key,
          label: label,
          titles: [
            for (var i = 0; i < 3; i++)
              PersonTitle(
                id: 'tt${key.length}$i',
                type: 'movie',
                name: '$label $i',
                role: 'A part',
              ),
          ],
        ),
    ],
  );

  /// The query the recorded search fixture answers, so the results the
  /// screen gets back are the recorded ones -- among them the one addon
  /// that failed.
  const searchQuery = 'night of the living dead';

  /// Walks the focus order with Tab, checking every stop.
  ///
  /// Tab and not the D-pad: a directional press is about where things are
  /// on the panel and dead-ends on purpose in several places (a row
  /// swallows a sideways press at its end, the rail swallows up and down
  /// at its ends), so it would visit some of a screen and quietly stop.
  /// Tab order visits every focusable widget that is built, which is what
  /// this wants to be exhaustive about.
  ///
  /// [stops] is a bound, not a count: it goes round the order more than
  /// once on a short screen, which costs nothing and checks nothing twice
  /// that matters.
  Future<void> walkEveryStop(WidgetTester tester, {int stops = 30}) async {
    final seen = <String>{};
    for (var i = 0; i < stops; i++) {
      await press(tester, LogicalKeyboardKey.tab);
      final node = FocusManager.instance.primaryFocus;
      if (node is FocusScopeNode || node == null) continue;
      seen.add(node.debugLabel ?? '${node.context?.widget.runtimeType}');
      expect(
        focusMarks(),
        isNotEmpty,
        reason:
            'the remote can land on a ${node.context?.widget.runtimeType} '
            '(${node.debugLabel ?? 'unlabelled'}) with no ring lit on it, '
            'no stroke round it and no fill under it -- nothing a viewer '
            'three metres away could find',
      );
    }
    expect(
      seen,
      isNotEmpty,
      reason: 'nothing on this screen can be reached with a remote',
    );
  }

  /// Presses [key] until [reached] answers, and says what it was looking
  /// for when it never does.
  Future<void> pressUntil(
    WidgetTester tester,
    LogicalKeyboardKey key,
    bool Function() reached, {
    required String target,
    int limit = 30,
  }) async {
    for (var i = 0; i < limit && !reached(); i++) {
      await press(tester, key);
    }
    expect(reached(), isTrue, reason: 'the remote never reached $target');
  }

  /// The failure card's Uninstall, which is the one thing the failed-addon
  /// section opens a dialog for. The card is behind a summary line the
  /// remote has to open first.
  Future<void> openUninstallDialog(WidgetTester tester, String summary) async {
    await pressUntil(
      tester,
      LogicalKeyboardKey.arrowDown,
      () => focusedLabel(tester) == summary,
      target: 'the "$summary" line',
    );
    await press(tester, LogicalKeyboardKey.select);
    await pressUntil(
      tester,
      LogicalKeyboardKey.tab,
      () => focusedLabel(tester) == 'Uninstall',
      target: "the failed addon's Uninstall",
      limit: 8,
    );
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(AlertDialog), findsOneWidget);
  }

  /// The first words on each [Readout] the screen has built right now --
  /// the same words [focusedLabel] answers with when the remote is
  /// standing on one, so the two can be compared.
  Set<String> readoutWords(WidgetTester tester) {
    final words = <String>{};
    for (final element in find.byType(Readout).evaluate()) {
      final texts = find
          .descendant(
            of: find.byWidget(element.widget),
            matching: find.byType(Text),
          )
          .evaluate();
      if (texts.isEmpty) continue;
      final data = (texts.first.widget as Text).data;
      if (data != null) words.add(data);
    }
    return words;
  }

  /// Every stop the remote can land on right now.
  ///
  /// The same filter directional traversal applies: a node under an
  /// [ExcludeFocus], or in a route a dialog is standing over, answers
  /// `canRequestFocus` false and is not one.
  List<FocusNode> stopsNow() => FocusManager
      .instance
      .rootScope
      .traversalDescendants
      .where((node) => node is! FocusScopeNode)
      .toList();

  /// What the remote is standing on, named as a failure would have to name
  /// it.
  String focusedName(WidgetTester tester) {
    final node = FocusManager.instance.primaryFocus;
    final context = node?.context;
    if (context == null) return 'nothing';
    final label = focusedTooltip() ?? focusedLabel(tester);
    final type = context.widget.runtimeType;
    return label == null ? '$type' : '$type "$label"';
  }

  /// How many stops the tab order has: it is walked until it comes back
  /// round to where it started, or until [limit], whichever comes first.
  ///
  /// Hitting the limit is not reported. A screen with more stops than that
  /// is walked as far as the limit and no further, so a stop past it is
  /// never pressed -- see the note on what this file does not catch, at the
  /// top.
  Future<int> countStops(WidgetTester tester, {int limit = 40}) async {
    FocusNode? first;
    var stops = 0;
    for (var i = 0; i < limit; i++) {
      await press(tester, LogicalKeyboardKey.tab);
      final node = FocusManager.instance.primaryFocus;
      if (node == null || node is FocusScopeNode) continue;
      if (first == null) {
        first = node;
      } else if (identical(node, first)) {
        break;
      }
      stops++;
    }
    return stops;
  }

  /// Puts the remote on the [index]th stop of a freshly mounted screen.
  Future<void> tabTo(WidgetTester tester, int index) async {
    for (var i = 0; i <= index; i++) {
      await press(tester, LogicalKeyboardKey.tab);
    }
  }

  /// Fails on a stop among [nodes] this app draws nothing on.
  ///
  /// [walkEveryStop] reads the mark off whatever the tab order lands on;
  /// this reads it off a node handed to it, which is what a stop that has
  /// only just appeared -- a snack bar's action, a row that expanded under
  /// the press -- needs, since the order is not walked again.
  Future<void> markEvery(WidgetTester tester, Iterable<FocusNode> nodes) async {
    for (final node in nodes) {
      if (node.context == null) continue;
      node.requestFocus();
      await tester.pumpAndSettle();
      if (!identical(FocusManager.instance.primaryFocus, node)) continue;
      expect(
        focusMarks(),
        isNotEmpty,
        reason:
            'a press left a ${focusedName(tester)} the remote can land on '
            'with no ring lit on it, no stroke round it and no fill under '
            'it',
      );
    }
  }

  /// One press on the stop the remote is standing on: fails if it opened
  /// anything over the screen, and answers with the stops it revealed.
  ///
  /// What counts as opening something is a route being pushed -- a dialog,
  /// a sheet, a popup menu and another screen are all one -- or a
  /// [MenuAnchor] menu, which is the one surface this app draws with no
  /// route of its own. Whatever appears that is neither is more of this
  /// screen, and is walked instead: every stop of it is marked or this
  /// fails too.
  Future<List<FocusNode>> pressAndProve(
    WidgetTester tester,
    Pushed pushed,
    LogicalKeyboardKey key,
  ) async {
    final before = pushed.count;
    final where = focusedName(tester);
    final known = stopsNow().toSet();
    await press(tester, key);
    expect(
      pushed.count,
      before,
      reason:
          '${key.keyLabel} on $where pushed a ${pushed.last.runtimeType}: '
          'this screen opens something over itself, so it belongs in the '
          'walks above rather than here',
    );
    expect(
      find.byType(MenuItemButton),
      findsNothing,
      reason:
          '${key.keyLabel} on $where opened a menu: this screen opens '
          'something over itself, so it belongs in the walks above rather '
          'than here',
    );
    final fresh = stopsNow().where((node) => !known.contains(node)).toList();
    await markEvery(tester, fresh);
    return fresh;
  }

  /// Drives every stop of [mount]'s screen with both presses a remote has,
  /// and with them whatever those presses put in reach.
  ///
  /// Select is the tap and the menu key is the hold ([RemotePress] takes
  /// either a held select or that key), so between them every callback a
  /// stop carries is called. Each press is made on a screen freshly
  /// mounted and tabbed to, because what the press before it did -- opened
  /// a section, played something, left the screen -- must not decide which
  /// stop comes next.
  Future<void> proveNothingOpens(WidgetTester tester, Mount mount) async {
    await mount(tester);
    final stops = await countStops(tester);
    expect(
      stops,
      greaterThan(0),
      reason:
          'nothing on this screen can be reached with a remote, so '
          'driving it proves nothing',
    );
    for (var i = 0; i < stops; i++) {
      for (final key in const [
        LogicalKeyboardKey.select,
        LogicalKeyboardKey.contextMenu,
      ]) {
        final pushed = await mount(tester);
        await tabTo(tester, i);
        // A press that revealed more of the screen is followed one level
        // down, because that is where a television keeps most of its
        // actions: a card opens a row of cards, and the dialog is on a
        // hold two presses in rather than one. Two levels and no more --
        // the walks in [opened] are what reach further than that.
        for (final revealed in await pressAndProve(tester, pushed, key)) {
          if (revealed.context == null) continue;
          revealed.requestFocus();
          await tester.pumpAndSettle();
          if (!identical(FocusManager.instance.primaryFocus, revealed)) {
            continue;
          }
          for (final second in const [
            LogicalKeyboardKey.select,
            LogicalKeyboardKey.contextMenu,
          ]) {
            await pressAndProve(tester, pushed, second);
          }
        }
      }
    }
  }

  /// Every screen as it is first drawn.
  final drawn = <Case>[
    walk('discover_screen.dart', 'the shell, rail and Discover together', (
      tester,
    ) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: onTv(const RootShell(), prefs: bold()),
        ),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('discover_screen.dart', 'Discover', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(client: fullCore(), child: onTv(const DiscoverScreen())),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk(
      'drive_pairing_screen.dart',
      'the pairing screen, waiting for a '
          'phone',
      (tester) async {
        // A television's shape of it: the QR, and the Back it was pushed
        // with. Nothing else on this screen can be pressed while it is
        // waiting, which is the point of it.
        useScreen(tester, tvSize);
        await tester.pumpWidget(
          DriveAccountScope(
            account: drive(),
            child: onTv(
              DrivePairingScreen(
                service: FakeDrivePairingService(),
                now: () => pairingNow,
              ),
              pushed: true,
            ),
          ),
        );
        await tester.pump();
        expect(find.byType(PairingQrCode), findsOneWidget);
        await walkEveryStop(tester, stops: 8);
      },
    ),
    walk('drive_native_pair_screen.dart', 'the phone\'s half of a pairing', (
      tester,
    ) async {
      // The other end of the same QR: a phone that has this app is handed
      // the link Android verified, and picks natively rather than in a
      // browser -- the web Google Picker cannot take more than one file on
      // a phone. Walked with the picker unavailable, which is the state
      // that draws both stops (Try again, Done) rather than a spinner.
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        onTv(
          DriveNativePairScreen(
            sessionId: 'session-1',
            picker: const NoNativePicker(),
            service: FakeDrivePairingService(),
          ),
          pushed: true,
        ),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('search_screen.dart', 'Search', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(client: fullCore(), child: onTv(const SearchScreen())),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('library_screen.dart', 'Library', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(client: fullCore(), child: onTv(const LibraryScreen())),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('settings_screen.dart', 'Settings', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(client: fullCore(), child: onTv(const SettingsScreen())),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('settings_screen.dart', 'and the read-only blocks on Settings', (
      tester,
    ) async {
      // The other way round from the rest of this file: not a stop with
      // nothing drawn on it, but words with no stop at all. The page
      // scrolls by moving focus, so a block the D-pad jumps over is a
      // block the page never scrolls to -- worst when the block is both
      // the longest thing on the screen and the last.
      //
      // Named by nothing: the walk collects the [Readout]s the screen
      // builds as it goes and the ones it lands on, and the two sets have
      // to match. A block added to this screen without a way to reach it
      // fails here whatever it says.
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(client: fullCore(), child: onTv(const SettingsScreen())),
      );
      await tester.pumpAndSettle();

      final built = <String>{};
      final reached = <String>{};
      for (var i = 0; i < 80; i++) {
        built.addAll(readoutWords(tester));
        if (focusIn<Readout>()) {
          reached.add(focusedLabel(tester) ?? 'unnamed');
          // Marked, and marked as something to read: the ring alone, with
          // none of the fill the floor puts under a control that can be
          // pressed.
          expect(focusMarks(), {FocusMark.ring});
        }
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      built.addAll(readoutWords(tester));

      expect(
        built,
        isNotEmpty,
        reason: 'this screen is made of read-only rows; none was built',
      );
      expect(
        built.difference(reached),
        isEmpty,
        reason: 'a block of words on Settings the D-pad walked straight past',
      );
      // And the blocks by name, because the check above is satisfied by a
      // screen with no readouts on it at all: these are the specific
      // blocks that have to be reached, each named by enough of itself to
      // tell it from its neighbours.
      for (final words in [
        AccountSection.libraryNote,
        'Subtitle preview',
        'Status',
        'Peer discovery',
        'stremio-core storage schema',
      ]) {
        expect(
          reached.any((landed) => landed.contains(words)),
          isTrue,
          reason: 'the remote never reached "$words"',
        );
      }
    }),
    walk('addons_screen.dart', 'Addons', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: onTv(const AddonsScreen(), pushed: true),
        ),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('addon_details_screen.dart', 'an addon in detail', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: onTv(
            const AddonDetailsScreen(
              transportUrl: 'https://v3-cinemeta.strem.io/manifest.json',
            ),
            pushed: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('meta_details_screen.dart', 'a title in detail', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: onTv(
            const MetaDetailsScreen(type: 'movie', id: 'tt0063350'),
            pushed: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('downloads_screen.dart', 'Downloads', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: DownloadsScope(
            client: FakeDownloadsClient(
              registry: DownloadsRegistry.fromJson(loadDownloadsFixture()),
            ),
            child: onTv(const DownloadsScreen(), pushed: true),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('diagnostics_screen.dart', 'Diagnostics', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: onTv(
            DiagnosticsScreen(client: FakeDiagnosticsClient()),
            pushed: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('server_storage_screen.dart', 'server storage', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: onTv(
            const ServerStorageScreen(client: _StuckCache()),
            pushed: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    // The same screen with a server that answers, which is the only state
    // that draws the control this screen exists for: where torrent data
    // lives. It is hand-rolled -- rows that are radio buttons by icon, and
    // a text field where the platform offers no directories -- so nothing
    // Material puts a focus treatment on covers it, and both shapes are
    // walked. Under a stuck server the control is not built at all and
    // neither would be.
    walk(
      'server_storage_screen.dart',
      'server storage, on a television '
          'that can be moved between its volumes',
      (tester) async {
        useScreen(tester, tvSize);
        await tester.pumpWidget(
          CoreScope(
            client: fullCore(),
            child: onTv(
              ServerStorageScreen(
                client: FakeServerCache(usage: overLimitEvictable),
                roots: () async => const [
                  '/storage/emulated/0/Android/data/com.zond.xtremio/files',
                  '/storage/1A2B-3C4D/Android/data/com.zond.xtremio/files',
                ],
              ),
              pushed: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(ServerStorageScreen.rootTitle),
          findsOneWidget,
          reason: 'the control this case is about has to be on screen',
        );
        await walkEveryStop(tester);
      },
    ),
    walk(
      'server_storage_screen.dart',
      'server storage, where the folder is '
          'typed instead of picked',
      (tester) async {
        useScreen(tester, tvSize);
        await tester.pumpWidget(
          CoreScope(
            client: fullCore(),
            child: onTv(
              ServerStorageScreen(
                client: FakeServerCache(usage: overLimitEvictable),
                roots: () async => const [],
              ),
              pushed: true,
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(TvTextField), findsOneWidget);
        await walkEveryStop(tester);
      },
    ),
    walk('player_screen.dart', 'the player, with its bar up', (tester) async {
      useScreen(tester, tvSize);
      final player = PlayerHarness(device: tv, prefs: bold());
      await player.pump(tester);
      player.engine.emitDuration(const Duration(minutes: 96));
      player.engine.emitPlaying(true);
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('person_screen.dart', 'a person and their titles', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CreditsScope(
          provider: FakeCreditsProvider(people: [somebody()]),
          child: CoreScope(
            client: fullCore(),
            child: onTv(
              const PersonScreen(id: 1, name: 'Somebody'),
              pushed: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await walkEveryStop(tester);
    }),
    walk('person_screen.dart', 'a person whose titles could not be loaded', (
      tester,
    ) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CreditsScope(
          provider: FakeCreditsProvider(people: [const CreditsFailure('503')]),
          child: CoreScope(
            client: fullCore(),
            child: onTv(
              const PersonScreen(id: 1, name: 'Somebody'),
              pushed: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Try again'), findsOneWidget);
      await walkEveryStop(tester, stops: 8);
    }),
  ];

  /// The same walk over what a screen puts *over* itself.
  final opened = <Case>[
    // Server storage's one dialog: "Clear the cache" asks before it stops
    // anything, and on a television it opens on Cancel. With it the screen
    // opens something over itself, so it is walked here rather than
    // driven to prove it opens nothing; refresh, clean and the root
    // control still report through a snack bar.
    walk('server_storage_screen.dart', 'the Clear the cache confirmation', (
      tester,
    ) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: onTv(
            ServerStorageScreen(
              client: FakeServerCache(usage: overLimitEvictable),
              roots: () async => const [
                '/storage/emulated/0/Android/data/com.zond.xtremio/files',
              ],
            ),
            pushed: true,
          ),
        ),
      );
      await tester.pumpAndSettle();
      await pressUntil(
        tester,
        LogicalKeyboardKey.tab,
        () => focusedLabel(tester) == ClearCacheTile.title,
        target: 'the Clear the cache button',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(ClearCacheDialog), findsOneWidget);
      await walkEveryStop(tester, stops: 6);
    }),
    // A settings row's explanation, which a held OK opens over the screen.
    // Close is its one stop.
    walk('settings_screen.dart', "a settings row's explanation", (
      tester,
    ) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(client: fullCore(), child: onTv(const SettingsScreen())),
      );
      await tester.pumpAndSettle();
      await holdOkOn(tester, 'Addons');
      expect(find.byType(ExplanationDialog), findsOneWidget);
      await walkEveryStop(tester, stops: 4);
    }),
    walk('discover_screen.dart', 'the Uninstall dialog on a failed catalog', (
      tester,
    ) async {
      // Tall enough for the sliver that accounts for the failures, which
      // is under every row of the board and is not built until it is.
      // Continue watching is emptied for the same reason: it is one more
      // row between the remote and the end.
      useScreen(tester, const Size(1280, 2400));
      await tester.pumpWidget(
        CoreScope(
          client: fullCore({
            CoreField.board: boardWithFailure(4, 'Failed to fetch: HTTP 404'),
            CoreField.continueWatchingPreview: {'items': <Object>[]},
          }),
          child: onTv(const DiscoverScreen()),
        ),
      );
      await tester.pumpAndSettle();
      await openUninstallDialog(tester, '1 catalog could not be loaded');
      await walkEveryStop(tester, stops: 12);
    }),
    walk('library_screen.dart', 'the list of services the link button opens', (
      tester,
    ) async {
      // Down rather than up: the bar is above the filter row here, and
      // down from nothing lands on it first.
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        DriveAccountScope(
          account: drive(),
          child: CoreScope(
            client: fullCore(),
            child: onTv(const LibraryScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Onto the top band, and along it to its end.
      await press(tester, LogicalKeyboardKey.arrowDown);
      await pressUntil(
        tester,
        LogicalKeyboardKey.arrowRight,
        () => focusedTooltip() == RemoteFilesButton.label,
        target: 'the link button',
        limit: 8,
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(AlertDialog), findsOneWidget);
      await walkEveryStop(tester, stops: 12);
    }),
    walk('discover_screen.dart', 'the catalog menu on Discover', (
      tester,
    ) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(client: fullCore(), child: onTv(const DiscoverScreen())),
      );
      await tester.pumpAndSettle();

      // The first tile takes the remote at start-up; up to the header
      // before the types are walked. The catalog menu is a type's: choose
      // one first.
      await press(tester, LogicalKeyboardKey.arrowUp);
      await pressUntil(
        tester,
        LogicalKeyboardKey.tab,
        () => focusedLabel(tester) == 'Movies',
        target: 'the Movies type',
      );
      await press(tester, LogicalKeyboardKey.select);
      await pressUntil(
        tester,
        LogicalKeyboardKey.tab,
        // An icon on the band; its words are its tooltip.
        () => focusedTooltip()?.startsWith('Catalog:') ?? false,
        target: 'the Catalog button',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(MenuItemButton), findsWidgets);
      await walkEveryStop(tester, stops: 12);
    }),
    walk(
      'search_screen.dart',
      'the Uninstall dialog on an addon that could '
          'not be searched',
      (tester) async {
        // A television types on a screen of the platform's own, so the query
        // arrives as a reply on the device channel rather than as key
        // presses. It is the fixture's own query, so what comes back is the
        // recorded result set -- one of whose addons failed.
        useScreen(tester, const Size(1280, 4000));
        answerTextEntry(searchQuery);
        await tester.pumpWidget(
          CoreScope(client: fullCore(), child: onTv(const SearchScreen())),
        );
        await tester.pumpAndSettle();

        await press(tester, LogicalKeyboardKey.tab);
        // Not `press`: confirming a query starts a search, and a progress
        // bar never settles while it is out.
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await settleTextEntry(tester);
        await tester.pumpAndSettle();
        expect(find.text(searchQuery), findsWidgets);

        await openUninstallDialog(tester, '1 addon could not be searched');
        await walkEveryStop(tester, stops: 12);
      },
    ),
    walk('library_screen.dart', 'the actions sheet on a library item', (
      tester,
    ) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(client: fullCore(), child: onTv(const LibraryScreen())),
      );
      await tester.pumpAndSettle();

      await pressUntil(
        tester,
        LogicalKeyboardKey.arrowDown,
        () => focusedTileName(tester) != null,
        target: 'a library tile',
      );
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(find.byType(BottomSheet), findsOneWidget);
      await walkEveryStop(tester, stops: 12);
    }),
    walk(
      'library_screen.dart',
      'a filter menu, which a television gets in '
          'place of a dropdown',
      (tester) async {
        useScreen(tester, tvSize);
        await tester.pumpWidget(
          CoreScope(client: fullCore(), child: onTv(const LibraryScreen())),
        );
        await tester.pumpAndSettle();

        await pressUntil(
          tester,
          LogicalKeyboardKey.tab,
          // An icon on the television's band; its words are its tooltip.
          () => focusedTooltip()?.startsWith('Sort:') ?? false,
          target: 'the Sort button',
        );
        await press(tester, LogicalKeyboardKey.select);
        expect(find.byType(MenuItemButton), findsWidgets);
        await walkEveryStop(tester, stops: 12);
      },
    ),
    walk('settings_screen.dart', 'a choice menu on a settings row', (
      tester,
    ) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(client: fullCore(), child: onTv(const SettingsScreen())),
      );
      await tester.pumpAndSettle();

      await pressUntil(
        tester,
        LogicalKeyboardKey.arrowDown,
        () => focusIn<DropdownButton<BufferAhead>>(),
        target: 'Buffer ahead',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text(BufferAhead.wholeFile.label), findsWidgets);
      await walkEveryStop(tester, stops: 12);
    }),
    walk('addons_screen.dart', 'the Add addon dialog', (tester) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: onTv(const AddonsScreen(), pushed: true),
        ),
      );
      await tester.pumpAndSettle();

      await pressUntil(
        tester,
        LogicalKeyboardKey.arrowUp,
        () => focusedTooltip() == 'Back',
        target: 'the app bar',
        limit: 8,
      );
      await pressUntil(
        tester,
        LogicalKeyboardKey.arrowRight,
        () => focusedTooltip() == 'Add addon',
        target: 'the Add addon button',
        limit: 4,
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(AlertDialog), findsOneWidget);
      await walkEveryStop(tester, stops: 12);
    }),
    walk('downloads_screen.dart', 'the actions menu on a download', (
      tester,
    ) async {
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: DownloadsScope(
            client: FakeDownloadsClient(
              registry: DownloadsRegistry.fromJson(loadDownloadsFixture()),
            ),
            child: onTv(const DownloadsScreen(), pushed: true),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await pressUntil(
        tester,
        LogicalKeyboardKey.tab,
        () => focusedTooltip() == 'Download actions',
        target: 'a download\'s ⋮',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('Delete'), findsOneWidget);
      await walkEveryStop(tester, stops: 12);
    }),
    walk(
      'meta_details_screen.dart',
      'the replace dialog a hold on a source card opens',
      (tester) async {
        useScreen(tester, tvSize);
        final downloads = keptFromAnotherRelease();
        addTearDown(downloads.dispose);
        await tester.pumpWidget(
          CoreScope(
            client: fullCore(),
            child: DownloadsScope(
              client: downloads,
              child: onTv(
                const MetaDetailsScreen(type: 'movie', id: 'tt0063350'),
                pushed: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // A group card opens the row of sources under it; the hold on one
        // of those is the download the vertical list draws a button for.
        await pressUntil(
          tester,
          LogicalKeyboardKey.tab,
          () => focusIn<TvSourceGroupPill>(),
          target: 'a group of sources',
        );
        await press(tester, LogicalKeyboardKey.select);
        if (!focusIn<TvSourceCard>()) {
          await press(tester, LogicalKeyboardKey.arrowDown);
        }
        expect(focusIn<TvSourceCard>(), isTrue);
        await press(tester, LogicalKeyboardKey.contextMenu);
        expect(find.byType(AlertDialog), findsOneWidget);
        await walkEveryStop(tester, stops: 12);
      },
    ),
    walk('player_screen.dart', "the player's track menu", (tester) async {
      useScreen(tester, tvSize);
      final player = PlayerHarness(device: tv, prefs: bold());
      await player.pump(tester);
      player.engine.emitDuration(const Duration(minutes: 96));
      player.engine.emitTracks(
        const PlaybackTracks(
          audio: [
            TrackInfo(id: '1', title: 'English'),
            TrackInfo(id: '2', title: 'German'),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await press(tester, LogicalKeyboardKey.arrowUp);
      await pressUntil(
        tester,
        LogicalKeyboardKey.arrowRight,
        () => focusedTooltip() == 'Audio track (A)',
        target: 'the audio menu button',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(AudioMenu), findsOneWidget);
      await walkEveryStop(tester, stops: 12);
    }),
    walk('player_screen.dart', "the player's settings sheet", (tester) async {
      useScreen(tester, tvSize);
      final player = PlayerHarness(device: tv, prefs: bold());
      await player.pump(tester);
      player.engine.emitDuration(const Duration(minutes: 96));
      await tester.pumpAndSettle();

      await press(tester, LogicalKeyboardKey.arrowUp);
      await pressUntil(
        tester,
        LogicalKeyboardKey.arrowRight,
        () => focusedTooltip() == 'Playback settings',
        target: 'the settings button',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(PlayerSettingsSheet), findsOneWidget);
      await walkEveryStop(tester, stops: 20);
    }),
    // A person's page opens other screens and nothing else: a title from
    // a poster, and the search it offers when it has no titles to show.
    // The search is the one walked, since it settles on recorded results.
    walk('person_screen.dart', 'the search a page with no titles offers', (
      tester,
    ) async {
      useScreen(tester, const Size(1280, 4000));
      await tester.pumpWidget(
        CreditsScope(
          provider: FakeCreditsProvider(people: [const CreditsFailure('503')]),
          child: CoreScope(
            client: fullCore(),
            // The name is the recorded query, so the search it opens is
            // answered by the recorded results.
            child: onTv(
              const PersonScreen(id: 1, name: searchQuery),
              pushed: true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await pressUntil(
        tester,
        LogicalKeyboardKey.tab,
        () => focusedLabel(tester) == 'Search for $searchQuery',
        target: 'the Search button',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(SearchScreen), findsOneWidget);
      await walkEveryStop(tester, stops: 12);
    }),
  ];

  /// The screens no walk in [opened] covers, each as a mount
  /// [proveNothingOpens] drives: every stop pressed and held, and a route
  /// or a menu appearing is the failure.
  ///
  /// Read on a television. What a phone or a desktop opens over one of
  /// these is not this file's business -- and what a mount here has to be
  /// is the screen in the state where it draws the *most* it can, since a
  /// button that is not built is a button nothing presses. The addon
  /// details mount is an installed, unprotected addon for exactly that
  /// reason: the protected one the walk above uses draws no action at all.
  final unopened = <Claim>[
    // Install, Update, Uninstall and Configure dispatch to the core and
    // report through a snack bar -- which is neither a route nor, on this
    // screen, a focus stop. Written down as what the driving found, not as
    // what lets it be skipped.
    claim('addon_details_screen.dart', 'an addon in detail', (tester) async {
      final pushes = Pushed();
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore({CoreField.addonDetails: removableAddonDetails()}),
          child: onTv(
            const AddonDetailsScreen(
              transportUrl: 'https://v3-cinemeta.strem.io/manifest.json',
            ),
            pushed: true,
            pushes: pushes,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return pushes;
    }),
    // The phone's half of a Drive pairing, which opens nothing of this
    // app's: the picker it drives is a window the platform puts up, and the
    // only routing here is Done popping back. Walked with the picker saying
    // it is not available, because that is the state with both stops on
    // screen at once -- Try again and Done.
    claim('drive_native_pair_screen.dart', 'a Drive pairing on a phone', (
      tester,
    ) async {
      final pushes = Pushed();
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: onTv(
            DriveNativePairScreen(
              sessionId: 'session-1',
              picker: const NoNativePicker(),
              service: FakeDrivePairingService(),
            ),
            pushed: true,
            pushes: pushes,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return pushes;
    }),
    // The same shape: every action here reports through a snack bar.
    claim('diagnostics_screen.dart', 'Diagnostics', (tester) async {
      final pushes = Pushed();
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        CoreScope(
          client: fullCore(),
          child: onTv(
            DiagnosticsScreen(client: FakeDiagnosticsClient()),
            pushed: true,
            pushes: pushes,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return pushes;
    }),
    // The pairing screen makes no route of its own. Every press on it is
    // either the Back it was pushed with or a button that asks the service
    // for a fresh session and redraws in place -- a QR, a sentence, a tick.
    // Mounted in the state with the most to press: the service refusing to
    // open one, which draws the refusal and "New code" beside Back. Written
    // down as what the driving found, not as what lets it be skipped.
    claim('drive_pairing_screen.dart', 'a pairing nothing would open', (
      tester,
    ) async {
      final pushes = Pushed();
      useScreen(tester, tvSize);
      await tester.pumpWidget(
        DriveAccountScope(
          account: drive(),
          child: onTv(
            DrivePairingScreen(
              service: FakeDrivePairingService(
                openings: const [
                  DrivePairingUnavailable(
                    XtremioDrivePairingService.tooManyCodes,
                  ),
                ],
              ),
              now: () => pairingNow,
            ),
            pushed: true,
            pushes: pushes,
          ),
        ),
      );
      await tester.pumpAndSettle();
      return pushes;
    }),
  ];

  group('every screen marks what the remote lands on', () {
    for (final entry in drawn) {
      testWidgets(entry.name, entry.walk);
    }
  });

  /// Each of these is a route with a focus scope of its own, drawn on a
  /// surface of its own, sometimes under a theme of its own -- which is
  /// the shape of every fault this file exists to catch. The base state
  /// walked above is also the state a screen spends the least of its life
  /// in: the controls a viewer presses most on a television are on a menu
  /// that opened over something.
  group('and what a screen opens over itself', () {
    for (final entry in opened) {
      testWidgets(entry.name, entry.walk);
    }
  });

  /// And the other half of that: a screen that opens nothing is driven
  /// until it has had every press a remote can give it, so the claim is
  /// something this suite found out rather than something somebody wrote.
  group('and a screen that opens nothing is driven until it proves it', () {
    for (final entry in unopened) {
      testWidgets(entry.name, (tester) async {
        await proveNothingOpens(tester, entry.mount);
      });
    }
  });

  /// What "one surface, one indicator" is really a rule about.
  ///
  /// A ring turns the floor's fill off only where the surface owns the ink
  /// that would paint it, and the details screen draws all four cases at
  /// once. Pinned here because the rule is written down in AGENTS.md, and
  /// a rule with no test under it is the sort that drifts into being
  /// wrong.
  testWidgets('a ring turns the fill off only where the surface owns the '
      'ink', (tester) async {
    useScreen(tester, tvSize);
    await tester.pumpWidget(
      CoreScope(
        client: fullCore(),
        child: onTv(
          const MetaDetailsScreen(type: 'movie', id: 'tt0063350'),
          pushed: true,
        ),
      ),
    );
    await tester.pumpAndSettle();

    /// The marks on the stop the walk reaches by [label], whether that is
    /// a tooltip or the first text on it.
    Future<Set<FocusMark>> marksOn(String label) async {
      await pressUntil(
        tester,
        LogicalKeyboardKey.tab,
        () => focusedTooltip() == label || focusedLabel(tester) == label,
        target: label,
      );
      return focusMarks();
    }

    // A source card builds its own [InkWell], so it can and does hand it a
    // transparent focus colour: over poster art the floor's near-white
    // wash says nothing the ring has not.
    expect(await marksOn('1080p'), {FocusMark.ring});
    // A chip's ink is Material's and falls through to
    // `ThemeData.focusColor`; the floor can fill one and cannot outline
    // one, so the ring is the half put on by hand.
    expect(await marksOn('Peers per MB'), {FocusMark.ring, FocusMark.fill});
    // The bookmark is an [IconButton] under a [FocusHighlighted]: the
    // floor reaches a Material button with both its marks, and the ring is
    // a third because this one is drawn over a darkened backdrop.
    expect(await marksOn('Add to library'), {
      FocusMark.ring,
      FocusMark.stroke,
      FocusMark.fill,
    });
    // And the app bar's button, which is the floor alone -- asked with the
    // page at the top, because on a television the bar is not pinned. Every
    // stop the walk above passed through scrolled itself into view, and a
    // bar that has scrolled under is restyled by Material with an icon
    // theme of its own: the floor's fill is a property of the bar this
    // test is about, not of how far the walk happened to travel.
    await marksOn('Back');
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();
    expect(focusMarks(), {FocusMark.stroke, FocusMark.fill});
  });

  testWidgets('and a text field keeps the fill although it owns its ink', (
    tester,
  ) async {
    // The exception, with a reason: a plain removal would leave the field
    // wearing an ink of its own that the Bold switch cannot reach, so its
    // fill is handed to the floor instead, with the ring on top.
    useScreen(tester, tvSize);
    await tester.pumpWidget(
      CoreScope(client: fullCore(), child: onTv(const SearchScreen())),
    );
    await tester.pumpAndSettle();

    await pressUntil(
      tester,
      LogicalKeyboardKey.tab,
      () => focusIn<TvTextField>(),
      target: 'the search field',
    );
    expect(focusMarks(), {FocusMark.ring, FocusMark.fill});
  });

  testWidgets('and a tab is filled, which is the only mark a tab can wear', (
    tester,
  ) async {
    // The bar's indicator marks the tab that is *open*, and is drawn on
    // one whether or not the remote is anywhere near it -- so it is not
    // this, and a tab that wore nothing else was a stop the D-pad could
    // land on invisibly. The tabs of the Addons screen are the app's only
    // ones.
    useScreen(tester, tvSize);
    await tester.pumpWidget(
      CoreScope(
        client: fullCore(),
        child: onTv(const AddonsScreen(), pushed: true),
      ),
    );
    await tester.pumpAndSettle();

    // Either of them: which tab the Tab order reaches first is the bar's
    // business, and both wear what this is about.
    await pressUntil(
      tester,
      LogicalKeyboardKey.tab,
      () => const {'Installed', 'Community'}.contains(focusedLabel(tester)),
      target: 'a tab of the Addons screen',
      limit: 60,
    );

    expect(focusMarks(), {FocusMark.fill});
  });

  test('every screen in the app is walked, and twice where it opens '
      'anything', () {
    // The half of this that survives somebody adding a screen. A file
    // named `*_screen.dart` under `lib/features` is a screen a remote can
    // be pointed at, and there is no way to write one without also
    // putting it in the tables above -- in [drawn], and in either [opened]
    // or [unopened].
    final found = Directory('lib/features')
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => file.uri.pathSegments.last)
        .where((name) => name.endsWith('_screen.dart'))
        .toSet();
    final firstWalked = {for (final entry in drawn) entry.screen};
    final secondWalked = {for (final entry in opened) entry.screen};
    final excused = {for (final entry in unopened) entry.screen};

    expect(
      found.difference(firstWalked),
      isEmpty,
      reason: 'a screen with no focus-reach walk over it',
    );
    expect(
      firstWalked.difference(found),
      isEmpty,
      reason: 'a screen walked here that no longer exists',
    );
    expect(
      found.difference(secondWalked.union(excused)),
      isEmpty,
      reason:
          'a screen that is neither walked with something open over it nor '
          'said to open nothing',
    );
    expect(
      secondWalked.union(excused).difference(found),
      isEmpty,
      reason: 'a screen classified here that no longer exists',
    );
    expect(
      secondWalked.intersection(excused),
      isEmpty,
      reason:
          'a screen both walked with something open and driven to prove it '
          'opens nothing; one of the two is wrong, and the walk is the one '
          'holding the evidence',
    );
  });
}

/// A cache report that never arrives, so the screen settles on the state a
/// television actually sits in while the embedded server is starting: the
/// heading, the refresh and the clean button, and nothing measured yet.
class _StuckCache implements ServerCacheControl {
  const _StuckCache();

  @override
  Future<CacheUsage> cacheUsage() async =>
      throw StateError('server not running');

  @override
  Future<EvictionReport> cleanCacheNow() async =>
      throw StateError('server not running');

  @override
  Future<CacheClearReport> clearCache() async =>
      throw StateError('server not running');

  @override
  Future<ServerStorage> storage() async =>
      throw StateError('server not running');

  @override
  Future<Map<String, dynamic>> updateSettings(
    Map<String, dynamic> patch,
  ) async => throw StateError('server not running');
}
