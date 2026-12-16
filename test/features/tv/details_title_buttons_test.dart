import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart' show SemanticsNode;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/app.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/details/details_header.dart'
    show TrailerButton;
import 'package:xtremio/features/details/face_buttons.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/tv_meta_header.dart';
import 'package:xtremio/features/details/watched_button.dart';
import 'package:xtremio/features/player/playback_engine.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/shell/tv_density.dart';

import '../../support/fake_core_client.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_prefs_client.dart';
import '../../support/fake_torrent_stats_client.dart';
import '../../support/fixtures.dart';
import '../../support/tv.dart';

/// The row of buttons under a title's plot on a television: what each one
/// says, and that the remote stays on the one it is on whatever the row
/// does around it.
///
/// These measure text, so they draw it in the font the television draws it
/// in. The test font is a square per letter, about twice as wide as
/// Roboto, and a row measured in it says nothing about a real panel.
const String movieId = 'tt0063350';

/// The font a television draws the app in, from the Flutter that is
/// running the test: the regular weight and the medium one buttons use.
Future<void> loadRoboto() async {
  final root = Platform.environment['FLUTTER_ROOT'];
  expect(root, isNotNull, reason: 'flutter test sets FLUTTER_ROOT');
  final loader = FontLoader('Roboto');
  for (final name in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf']) {
    final file = File('$root/bin/cache/artifacts/material_fonts/$name');
    expect(file.existsSync(), isTrue, reason: 'no Roboto at ${file.path}');
    final bytes = file.readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
}

/// The film, with its trailer or without, in the library or not.
Map<String, dynamic> film({bool trailer = true}) {
  final fixture = loadMetaDetailsFixture();
  final content =
      ((fixture['metaItems'] as List<dynamic>).first
              as Map<String, dynamic>)['content']['content']
          as Map<String, dynamic>;
  if (!trailer) content.remove('trailerStreams');
  return fixture;
}

void main() {
  // Before any test has drawn anything: a font that lands under a drawn
  // page asks it to lay itself out again, a frame nobody pumps.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await loadRoboto();
  });

  late FakeCoreClient core;

  Future<void> mount(
    WidgetTester tester,
    Map<String, dynamic> fixture, {
    Size size = const Size(960, 540),
    double textScale = 1,
  }) async {
    useScreen(tester, size);
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final prefs = AppPrefs(
      client: FakePrefsClient({'streamsSectioned': false}),
    );
    addTearDown(prefs.dispose);
    await prefs.load();
    core = FakeCoreClient(state: {CoreField.metaDetails: fixture});
    await tester.pumpWidget(
      DeviceScope(
        profile: tv,
        child: CoreScope(
          client: core,
          child: PrefsScope(
            prefs: prefs,
            child: PlaybackScope(
              createEngine: FakePlaybackEngine.new,
              torrentStats: FakeTorrentStatsClient(),
              child: MaterialApp(
                theme: XtremioApp.themeFor(isTv: true),
                builder: TvMediaQuery.builder,
                home: const MetaDetailsScreen(type: 'movie', id: movieId),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// The buttons' rects, left to right.
  List<Rect> buttonRects(WidgetTester tester) => [
    for (final element
        in find
            .descendant(
              of: find.byType(TvTitleButtons),
              matching: find.byType(OutlinedButton),
            )
            .evaluate())
      tester.getRect(find.byWidget(element.widget)),
  ]..sort((a, b) => a.left.compareTo(b.left));

  /// The words written in the row, wherever in it they are.
  List<String> written(WidgetTester tester) => [
    for (final text in tester.widgetList<Text>(
      find.descendant(
        of: find.byType(TvTitleButtons),
        matching: find.byType(Text),
      ),
    ))
      if (text.data case final data? when data.isNotEmpty) data,
  ];

  group('each button says what it does', () {
    testWidgets('beside its icon on a Chromecast\'s panel, every one at its '
        'longest', (tester) async {
      // Not in the library and not watched: the two buttons whose names
      // change are at their longer ones.
      await mount(tester, film());

      expect(written(tester), [
        TrailerButton.label,
        TvTitleButtons.addLabel,
        TvTitleButtons.markWatchedLabel,
        TvTitleButtons.likeLabel,
        TvTitleButtons.dislikeLabel,
      ]);
      final header = tester.getRect(find.byType(TvMetaHeader));
      expect(buttonRects(tester).last.right, lessThan(header.right));
      expect(tester.takeException(), isNull);
    });

    testWidgets('and once a press is done, says what is so', (tester) async {
      final fixture = film();
      final item = fixture['libraryItem'] as Map<String, dynamic>;
      item['removed'] = false;
      (item['state'] as Map<String, dynamic>)['timesWatched'] = 1;
      await mount(tester, fixture);

      expect(written(tester), [
        TrailerButton.label,
        TvTitleButtons.inLibraryLabel,
        TvTitleButtons.watchedLabel,
        TvTitleButtons.likeLabel,
        TvTitleButtons.dislikeLabel,
      ]);
      // And the two that are so are drawn filled, in the accent colour, with
      // the filled icon; the rest are outlines.
      final scheme = Theme.of(tester.element(find.byType(TvTitleButtons)))
          .colorScheme;
      Color? fill(String tooltip) => tester
          .widget<OutlinedButton>(
            find.descendant(
              of: byTooltipMessage(tooltip),
              matching: find.byType(OutlinedButton),
            ),
          )
          .style
          ?.backgroundColor
          ?.resolve({});
      expect(fill(TvMetaHeader.removeTooltip), scheme.primary);
      expect(fill(WatchedButton.watchedTooltip), scheme.primary);
      expect(fill(FaceButtons.likeTooltip), isNull);
      expect(fill(TrailerButton.label), isNull);
      expect(find.byIcon(Icons.bookmark), findsOneWidget);
      expect(find.byIcon(Icons.check_circle), findsOneWidget);
      expect(find.byIcon(Icons.bookmark_border), findsNothing);
    });

    testWidgets('at a large text size the name of the button the remote is '
        'on is written after the icons, and moves nothing', (tester) async {
      await mount(tester, film(), textScale: 2);

      expect(written(tester), isEmpty, reason: 'the icons alone');
      // Where the buttons are in the row, with the remote off it: the one
      // the remote is on is drawn a little larger.
      List<Rect> inTheRow() {
        final row = tester.getRect(find.byType(TvTitleButtons));
        return [
          for (final rect in buttonRects(tester)) rect.shift(-row.topLeft),
        ];
      }

      final before = inTheRow();
      final rowHeight = tester.getRect(find.byType(TvTitleButtons)).height;

      await standOnTitleButton(tester, TvMetaHeader.addTooltip);
      expect(written(tester), [TvTitleButtons.addLabel]);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(written(tester), [TvTitleButtons.markWatchedLabel]);
      expect(tester.getRect(find.byType(TvTitleButtons)).height, rowHeight);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(written(tester), isEmpty, reason: 'the remote has left');

      expect(inTheRow(), before);
    });

    // Every text size from the default to twice it, on the two panels: the
    // row writes the names only where they fit, and nothing overflows in
    // between. An overflowing row is an exception in a test.
    for (final size in [const Size(960, 540), tvSize]) {
      testWidgets('and never overflows at ${size.width.toInt()}x'
          '${size.height.toInt()}, whatever the text size', (tester) async {
        final named = <double>[];
        for (var step = 0; step <= 20; step++) {
          final scale = 1 + step / 20;
          await mount(tester, film(), size: size, textScale: scale);
          expect(tester.takeException(), isNull, reason: 'at $scale');
          final row = tester.getRect(find.byType(TvTitleButtons));
          expect(buttonRects(tester).last.right, lessThanOrEqualTo(row.right));
          if (written(tester).length == 5) named.add(scale);
        }
        expect(named, contains(1.0), reason: 'the default writes them all');
        expect(named, isNot(contains(2.0)), reason: 'twice it writes one');
      });
    }
  });

  group('each button is named once', () {
    /// Every node of the semantics tree that carries [name], as its label
    /// or its tooltip.
    List<SemanticsNode> naming(WidgetTester tester, String name) {
      final nodes = <SemanticsNode>[];
      void visit(SemanticsNode node) {
        if (node.label == name || node.tooltip == name) nodes.add(node);
        node.visitChildren((child) {
          visit(child);
          return true;
        });
      }

      for (final view in tester.binding.renderViews) {
        visit(view.owner!.semanticsOwner!.rootSemanticsNode!);
      }
      return nodes;
    }

    /// Each button, left to right, as a screen reader is handed it: the
    /// node that takes the press is the one node with its name, and says
    /// whether what it turns on is on.
    void expectNamed(
      WidgetTester tester,
      List<({String name, bool? on})> buttons,
    ) {
      final found = find.descendant(
        of: find.byType(TvTitleButtons),
        matching: find.byType(OutlinedButton),
      );
      final ordered =
          [for (var i = 0; i < found.evaluate().length; i++) found.at(i)]..sort(
            (a, b) => tester.getRect(a).left.compareTo(tester.getRect(b).left),
          );
      expect(ordered, hasLength(buttons.length));
      for (final (i, button) in buttons.indexed) {
        final node = tester.getSemantics(ordered[i]);
        expect(
          node,
          isSemantics(
            label: button.name,
            isButton: true,
            hasTapAction: true,
            hasToggledState: button.on != null,
            isToggled: button.on ?? false,
          ),
          reason: button.name,
        );
        expect(naming(tester, button.name), [same(node)], reason: button.name);
      }
    }

    Map<String, dynamic> likedFilm() {
      final fixture = film();
      final item = fixture['libraryItem'] as Map<String, dynamic>;
      item['removed'] = false;
      (item['state'] as Map<String, dynamic>)['timesWatched'] = 1;
      return fixture;
    }

    // In the library and watched, neither liked nor disliked: the dislike
    // button's name is the same as its words.
    const before = [
      (name: TrailerButton.label, on: null),
      (name: TvMetaHeader.removeTooltip, on: true),
      (name: WatchedButton.watchedTooltip, on: true),
      (name: FaceButtons.likeTooltip, on: false),
      (name: FaceButtons.dislikeTooltip, on: false),
    ];
    // Liked: the fuller sentence, and no dislike button.
    const liked = [
      (name: TrailerButton.label, on: null),
      (name: TvMetaHeader.removeTooltip, on: true),
      (name: WatchedButton.watchedTooltip, on: true),
      (name: FaceButtons.likedTooltip, on: true),
    ];

    Future<void> like(WidgetTester tester) async {
      await standOnTitleButton(tester, FaceButtons.likeTooltip);
      await press(tester, LogicalKeyboardKey.select);
      expect(focusedTooltip(), FaceButtons.likedTooltip);
    }

    testWidgets('with the names beside the icons', (tester) async {
      final handle = tester.ensureSemantics();
      await mount(tester, likedFilm());
      expect(written(tester), hasLength(5), reason: 'the names are drawn');
      expectNamed(tester, before);

      await like(tester);

      expectNamed(tester, liked);
      // And the shorter words drawn are no name at all.
      for (final drawn in [
        TvTitleButtons.inLibraryLabel,
        TvTitleButtons.watchedLabel,
        TvTitleButtons.likeLabel,
      ]) {
        expect(naming(tester, drawn), isEmpty, reason: drawn);
      }
      handle.dispose();
    });

    testWidgets('with the icons alone and the focused name after them', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await mount(tester, likedFilm(), textScale: 2);
      await standOnTitleButton(tester, FaceButtons.dislikeTooltip);
      expect(written(tester), [TvTitleButtons.dislikeLabel]);
      expectNamed(tester, before);

      await like(tester);
      expect(written(tester), [TvTitleButtons.likeLabel]);
      expectNamed(tester, liked);
      expect(naming(tester, TvTitleButtons.likeLabel), isEmpty);
      handle.dispose();
    });
  });

  group('the remote stays on its button', () {
    testWidgets('when a trailer arrives beside it', (tester) async {
      await mount(tester, film(trailer: false));
      await standOnTitleButton(tester, TvMetaHeader.addTooltip);
      final node = FocusManager.instance.primaryFocus;

      core.setState(CoreField.metaDetails, film());
      await tester.pumpAndSettle();

      expect(FocusManager.instance.primaryFocus, same(node));
      expect(focusedTooltip(), TvMetaHeader.addTooltip);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focusedTooltip(), TrailerButton.label, reason: 'drawn first');
    });

    testWidgets('when a trailer arrives while it is on a row below', (
      tester,
    ) async {
      await mount(tester, film(trailer: false));
      await standOnTitleButton(tester, FaceButtons.likeTooltip);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn<TvTitleButtons>(), isFalse);

      core.setState(CoreField.metaDetails, film());
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowUp);

      expect(focusedTooltip(), FaceButtons.likeTooltip);
    });

    testWidgets('when the film is marked watched from elsewhere', (
      tester,
    ) async {
      await mount(tester, film());
      await standOnTitleButton(tester, FaceButtons.likeTooltip);
      final node = FocusManager.instance.primaryFocus;

      final watched = film();
      final item = watched['libraryItem'] as Map<String, dynamic>;
      (item['state'] as Map<String, dynamic>)['timesWatched'] = 1;
      core.setState(CoreField.metaDetails, watched);
      await tester.pumpAndSettle();

      expect(
        byTooltipMessage(WatchedButton.watchedTooltip),
        findsOneWidget,
        reason: 'the check is filled',
      );
      expect(FocusManager.instance.primaryFocus, same(node));
    });

    testWidgets('when a screen pushed over this one is closed', (tester) async {
      await mount(tester, film());
      await standOnTitleButton(tester, FaceButtons.dislikeTooltip);

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => Scaffold(
            body: TextButton(
              autofocus: true,
              onPressed: () {},
              child: const Text('over it'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(focusedTooltip(), isNull, reason: 'the pushed screen has it');
      navigator.pop();
      await tester.pumpAndSettle();

      expect(focusedTooltip(), FaceButtons.dislikeTooltip);
    });
  });
}
