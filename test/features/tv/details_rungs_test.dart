import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/details/credits_row.dart';
import 'package:xtremio/features/details/face_buttons.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/watched_button.dart';
import 'package:xtremio/features/details/tv_episode_row.dart';
import 'package:xtremio/features/details/details_header.dart'
    show TrailerButton;
import 'package:xtremio/features/details/tv_meta_header.dart';
import 'package:xtremio/features/details/tv_source_row.dart';
import 'package:xtremio/features/downloads/download_labels.dart';
import 'package:xtremio/features/player/playback_engine.dart';
import 'package:xtremio/features/player/player_screen.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/widgets/focusable_tile.dart';
import 'package:xtremio/widgets/tv_ladder.dart';

import '../../support/fake_core_client.dart';
import '../../support/fake_downloads_client.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_prefs_client.dart';
import '../../support/fake_torrent_stats_client.dart';
import '../../support/fixtures.dart';
import '../../support/stream_groups.dart';
import '../../support/tv.dart';

/// The ladder itself: which rung a title opens on, what select and down do
/// to the headers, and what happens to a rung nothing can be done in.
///
/// The rungs' *contents* are the other files here (`details_sources_row`,
/// `details_episode_row`, `details_focus`); this one is about the ladder
/// they hang on.
const movieId = 'tt0063350';
const seriesId = 'tt0903747';
const pilotId = '$seriesId:1:1';

Map<String, dynamic> torrent(String hash, String name, String description) => {
  'infoHash': hash,
  'name': name,
  'description': description,
};

String hash(int seed) => seed.toRadixString(16).padLeft(40, '0');

/// A plot that runs past the header's two lines, whatever the fixture
/// records: that is what makes the description a stop of the walk, and a
/// walk that depends on how a recorded synopsis happens to wrap is a walk
/// that changes when somebody re-records it.
const String longPlot =
    'A chemistry teacher diagnosed with inoperable lung cancer turns to '
    'manufacturing and selling methamphetamine with a former student to '
    'secure his family\'s future. Everybody in it lies to somebody, at '
    'length, and the synopsis says so at greater length still, which is '
    'the whole of why the words are worth a press of their own.';

/// [fixture] with [longPlot] as the title's description.
Map<String, dynamic> plotted(Map<String, dynamic> fixture) {
  final content =
      ((fixture['metaItems'] as List<dynamic>).first
              as Map<String, dynamic>)['content']['content']
          as Map<String, dynamic>;
  content['description'] = longPlot;
  return fixture;
}

/// The film, with one addon answering.
Map<String, dynamic> film() => loadMetaDetailsFixture()
  ..['streams'] = [
    readyGroup('alpha.example', [
      torrent(hash(1), 'Alpha 1080p', '👤 20 💾 2 GB'),
    ]),
  ];

/// The same film with the first stream recorded as the one it was last
/// played from.
Map<String, dynamic> playedFilm() {
  final fixture = film();
  final first =
      (fixture['streams'] as List<dynamic>).first as Map<String, dynamic>;
  fixture['lastUsedStream'] = {
    'request': first['request'],
    'content': {
      'type': 'Ready',
      'content': (first['content'] as Map<String, dynamic>)['content']![0],
    },
  };
  return fixture;
}

/// The series with its torrent recorded as the source it was last played
/// from.
Map<String, dynamic> playedSeries() {
  final fixture = series();
  final first =
      (fixture['streams'] as List<dynamic>).first as Map<String, dynamic>;
  fixture['lastUsedStream'] = {
    'request': first['request'],
    'content': {
      'type': 'Ready',
      'content': (first['content'] as Map<String, dynamic>)['content']![0],
    },
  };
  return fixture;
}

/// Breaking Bad at the pilot, with a torrent for it -- and an addon that
/// could not answer, so the screen has all three rungs on it.
Map<String, dynamic> series() =>
    loadSeriesEpisodeMetaDetailsFixture()
      ..['streams'] = [
        readyGroup('alpha.example', type: 'series', id: pilotId, [
          torrent(hash(1), 'Pilot 1080p', '👤 20 💾 2 GB'),
        ]),
        {
          ...streamGroup('mirror.example', null, type: 'series', id: pilotId),
          'content': {
            'type': 'Err',
            'content': {
              'type': 'Env',
              'content': {'code': 1, 'message': 'Failed to fetch: 404'},
            },
          },
        },
      ];

/// Walks [key] to the end of the ladder and says which rung headers the
/// remote stood on along the way, counting the one it started on.
///
/// The walk stops when a press moves nothing, which is what the top and
/// the foot of the ladder answer with: a press nothing can take is left
/// alone rather than swallowed, so the remote stays where it is.
Future<List<String>> walkRungs(
  WidgetTester tester,
  LogicalKeyboardKey key,
) async {
  final headers = rungs(tester).toSet();
  final stood = <String>[];
  void note() {
    final here = focusedLabel(tester);
    if (here == null || !headers.contains(here)) return;
    if (stood.isEmpty || stood.last != here) stood.add(here);
  }

  note();
  var last = focusedLabel(tester);
  for (var i = 0; i < 12; i++) {
    await press(tester, key);
    final here = focusedLabel(tester);
    if (here == last) break;
    last = here;
    note();
  }
  return stood;
}

/// Walks [key] to the end of the ladder and says every stop the remote
/// stood on along the way, counting the one it started on.
///
/// Every stop, not only the rung headers: what a rung *holds* is on the
/// ladder too, and a walk that only looked at headers would not notice a
/// row of cards nothing can reach or a line under one that swallows a
/// press.
Future<List<String>> walkStops(
  WidgetTester tester,
  LogicalKeyboardKey key,
) async {
  final stood = <String>[focusedLabel(tester) ?? '(nothing focused)'];
  for (var i = 0; i < 16; i++) {
    await press(tester, key);
    final here = focusedLabel(tester) ?? '(nothing focused)';
    // A press nothing can take leaves the remote where it was, which is
    // how the top and the foot of the ladder answer.
    if (here == stood.last) break;
    stood.add(here);
  }
  return stood;
}

/// Walks down until the remote is on the header of the rung called [label].
Future<void> stepDownToRung(WidgetTester tester, String label) async {
  for (var i = 0; i < 6 && focusedLabel(tester) != label; i++) {
    await press(tester, LogicalKeyboardKey.arrowDown);
  }
  expect(focusedLabel(tester), label);
}

/// Walks up until the remote is on the header of the rung called [label].
Future<void> stepUpToRung(WidgetTester tester, String label) async {
  for (var i = 0; i < 6 && focusedLabel(tester) != label; i++) {
    await press(tester, LogicalKeyboardKey.arrowUp);
  }
  expect(focusedLabel(tester), label);
}

Future<void> mount(
  WidgetTester tester,
  Map<String, dynamic> fixture, {
  String type = 'movie',
  String id = movieId,
  bool sectioned = false,
  FakeCoreClient? client,
  DeviceProfile device = tv,
  Size size = tvSize,
  // The screen as a viewer really meets it: pushed over the one they came
  // from, so the app bar draws Back, and with a downloads client, so it
  // draws the button at the other end of the bar. Both are drawn only
  // where there is something behind them, so a screen mounted as the whole
  // app has a bar with nothing on it and no press down out of one to make.
  bool overRoute = false,
  DownloadsClient? downloads,
  // A spinner never stops, so a screen that is still waiting cannot be
  // settled; it is pumped a frame at a time instead.
  bool settle = true,
  // The screen opens with the remote on its header, and what most of
  // these tests are about is a few presses down: walk it into the open
  // rung first. Only a settled screen can be walked, and only a
  // television's.
  bool walkIn = true,
}) async {
  useScreen(tester, size);
  final prefs = AppPrefs(
    client: FakePrefsClient({'streamsSectioned': sectioned}),
  );
  addTearDown(prefs.dispose);
  await prefs.load();
  final screen = MetaDetailsScreen(type: type, id: id);
  Widget app = MaterialApp(
    home: overRoute
        ? Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: TextButton(
                  onPressed: () => Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => screen)),
                  child: const Text(openDetails),
                ),
              ),
            ),
          )
        : screen,
  );
  if (downloads != null) {
    app = DownloadsScope(client: downloads, child: app);
  }
  await tester.pumpWidget(
    DeviceScope(
      profile: device,
      child: CoreScope(
        client:
            client ?? FakeCoreClient(state: {CoreField.metaDetails: fixture}),
        child: PrefsScope(
          prefs: prefs,
          child: PlaybackScope(
            createEngine: FakePlaybackEngine.new,
            torrentStats: FakeTorrentStatsClient(),
            child: app,
          ),
        ),
      ),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }
  if (overRoute) {
    await tester.tap(find.text(openDetails));
    await tester.pumpAndSettle();
  }
  if (walkIn && settle && device.isTv) await walkIntoTheOpenRung(tester);
}

/// [fixture] with the title's description set to [plot], or taken away
/// when it is null, and with its trailers taken away unless [trailer].
Map<String, dynamic> headed(
  Map<String, dynamic> fixture, {
  required String? plot,
  required bool trailer,
}) {
  final content =
      ((fixture['metaItems'] as List<dynamic>).first
              as Map<String, dynamic>)['content']['content']
          as Map<String, dynamic>;
  if (plot == null) {
    content.remove('description');
  } else {
    content['description'] = plot;
  }
  if (!trailer) content.remove('trailerStreams');
  return fixture;
}

/// The header's focus stops, the plot and the trailer of its text column
/// top first, and the bookmark last; the faces beside it are neither.
({List<FocusNode> column, FocusNode bookmark}) headerStops(
  WidgetTester tester,
) {
  bool inHeader(FocusNode node) =>
      node.context?.findAncestorWidgetOfExactType<TvMetaHeader>() != null;
  final stops = [
    for (final node in FocusManager.instance.rootScope.descendants)
      if (inHeader(node) &&
          node.canRequestFocus &&
          !node.skipTraversal &&
          node is! FocusScopeNode)
        node,
  ];
  final bookmark = stops.singleWhere(
    (node) =>
        node.context?.findAncestorWidgetOfExactType<Tooltip>()?.message ==
        TvMetaHeader.addTooltip,
  );
  // The watched check and the faces stand right of the bookmark, in the
  // corner and not the column (`details_faces_test.dart` walks them).
  bool isFace(FocusNode node) => {
    FaceButtons.likeTooltip,
    FaceButtons.dislikeTooltip,
    WatchedButton.markTooltip,
    WatchedButton.watchedTooltip,
  }.contains(node.context?.findAncestorWidgetOfExactType<Tooltip>()?.message);
  return (
    column: stops.where((node) => node != bookmark && !isFace(node)).toList()
      ..sort((a, b) => a.rect.top.compareTo(b.rect.top)),
    bookmark: bookmark,
  );
}

/// The button on the screen [mount] pushes the details screen from.
const String openDetails = 'open';

/// The label of every rung header on the panel, top to bottom.
List<String> rungs(WidgetTester tester) => [
  for (final rung in tester.widgetList<TvLadderRung>(find.byType(TvLadderRung)))
    rung.label,
];

/// The label of the rung that is open, or null when none is.
String? openRungLabel(WidgetTester tester) => tester
    .widgetList<TvLadderRung>(find.byType(TvLadderRung))
    .where((rung) => rung.open)
    .map((rung) => rung.label)
    .singleOrNull;

void main() {
  /// **The remote starts at the top of the page**, on the header, and the
  /// page is not scrolled: the title, its facts and its plot are what a
  /// screen opens on. What the title is for decides which rung is *open*
  /// under the header -- and is where the walk down goes first.
  group('what is open on arrival is whatever the title is for', () {
    /// The screen as it opens: the remote on the header, the page at its
    /// top -- whichever rung is open below.
    void expectAtTheTop(WidgetTester tester) {
      expect(focusIn<TvMetaHeader>(), isTrue, reason: 'the remote');
      expect(pageScrollOffset(tester), 0, reason: 'the page');
    }

    testWidgets('a film nobody has played opens on its sources: there is '
        'nothing to choose but which one', (tester) async {
      await mount(tester, film(), walkIn: false);

      expect(openRungLabel(tester), kSourcesLabel);
      expectAtTheTop(tester);
      await walkIntoTheOpenRung(tester);
      expect(focusIn<TvSourceGroupPill>(), isTrue);
      expect(focusedLabel(tester), 'alpha.example');
    });

    testWidgets('a series nobody has played opens on its episodes, not on '
        'the sources of an episode nobody picked', (tester) async {
      await mount(
        tester,
        series(),
        type: 'series',
        id: seriesId,
        walkIn: false,
      );

      expect(openRungLabel(tester), kEpisodesLabel);
      expect(find.byType(TvSourceGroupPill), findsNothing);
      expectAtTheTop(tester);
      await walkIntoTheOpenRung(tester);
      expect(focusIn<TvEpisodeCard>(), isTrue);
    });

    testWidgets('a film that has been played opens on the last-used source', (
      tester,
    ) async {
      await mount(tester, playedFilm(), walkIn: false);

      expect(openRungLabel(tester), kContinueWatchingLabel);
      expectAtTheTop(tester);
      // And it is the first card down from the header: select from there
      // carries on watching, which is what the viewer came back for.
      await walkIntoTheOpenRung(tester);
      expect(focusedLabel(tester), kContinueWithLastSource);
    });

    testWidgets('and so does a series: carrying on beats picking an episode '
        'that has already been picked', (tester) async {
      await mount(
        tester,
        playedSeries(),
        type: 'series',
        id: seriesId,
        walkIn: false,
      );

      expect(openRungLabel(tester), kContinueWatchingLabel);
      expect(find.byType(TvEpisodeCard), findsNothing);
      expectAtTheTop(tester);
      await walkIntoTheOpenRung(tester);
      expect(focusedLabel(tester), kContinueWithLastSource);
    });

    testWidgets('coming back from the player is not an opening: the remote '
        'is on the source it played, and the page where it was', (
      tester,
    ) async {
      final core = FakeCoreClient(
        state: {
          CoreField.metaDetails: film(),
          CoreField.player: loadPlayerFixture(),
        },
      );
      await mount(tester, film(), client: core);
      await press(tester, LogicalKeyboardKey.select);
      expect(focusedLabel(tester), 'Alpha 1080p', reason: 'the source');
      final scrolled = pageScrollOffset(tester);

      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(PlayerScreen), findsOneWidget);
      Navigator.of(tester.element(find.byType(PlayerScreen))).pop();
      await tester.pumpAndSettle();

      expect(focusedLabel(tester), 'Alpha 1080p');
      expect(pageScrollOffset(tester), scrolled);
    });

    testWidgets('streams arriving after the screen take nothing: the remote '
        'stays on the header and the page at its top', (tester) async {
      // The addons answer after the title is drawn, and the first group
      // then opens under its pill. Nothing in it may take the remote: a
      // card that takes focus scrolls itself to the middle of the panel,
      // which is the page opening scrolled past its own title.
      final waiting = film()
        ..['streams'] = [streamGroup('alpha.example', null)];
      final core = FakeCoreClient(state: {CoreField.metaDetails: waiting});
      await mount(tester, waiting, client: core, settle: false);
      expect(find.text(kLookingForStreams), findsOneWidget);
      expectAtTheTop(tester);

      core.setState(CoreField.metaDetails, film());
      await tester.pumpAndSettle();

      expect(find.byType(TvSourceCard), findsWidgets, reason: 'they landed');
      expectAtTheTop(tester);
    });

    testWidgets('and the rung that is open is the only one that is: the '
        'rest are a line each', (tester) async {
      await mount(tester, playedFilm());

      expect(rungs(tester), [
        kContinueWatchingLabel,
        kSourcesLabel,
        kCastAndCrewLabel,
      ]);
      expect(find.byType(TvSourceGroupPill), findsNothing);
      expect(find.byType(TvSourceCard), findsOneWidget);
    });

    testWidgets('and a line says what it holds, which is the whole of what '
        'a viewer who never opens it is told', (tester) async {
      await mount(tester, series(), type: 'series', id: seriesId);

      // The season and the count of it, and how many sources there are
      // between how many addons -- the two things worth knowing before
      // deciding which rung to spend a press on.
      expect(find.text('Season 1 · 7'), findsOneWidget);
      expect(find.text('1 from 1 addon'), findsOneWidget);
    });
  });

  group('walking the ladder', () {
    testWidgets('down walks the headers, one press each', (tester) async {
      await mount(tester, series(), type: 'series', id: seriesId);
      // Out of the open rung first: the episodes are what the screen
      // opened on.
      await press(tester, LogicalKeyboardKey.arrowDown);

      expect(focusedLabel(tester), kSourcesLabel);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), kCastAndCrewLabel);
      // The cast and crew are the last rung, so one more press down goes
      // nowhere.
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), kCastAndCrewLabel);
      // And back up the same way, into the episodes rung it came from --
      // still open, so up lands on the card rather than its header.
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedLabel(tester), kSourcesLabel);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusIn<TvEpisodeCard>(), isTrue);
    });

    testWidgets('select on a header opens that rung and shuts the one that '
        'was open', (tester) async {
      await mount(tester, series(), type: 'series', id: seriesId);
      expect(openRungLabel(tester), kEpisodesLabel);

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), kSourcesLabel);
      await press(tester, LogicalKeyboardKey.select);

      expect(openRungLabel(tester), kSourcesLabel);
      expect(find.byType(TvEpisodeCard), findsNothing);
      // The press opens the rung and nothing else: the remote is left on
      // the header, one press above what it opened.
      expect(focusedLabel(tester), kSourcesLabel);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn<TvEpisodeCard>(), isFalse);
    });

    testWidgets('select on the sources puts a row of sources out, not a row '
        'of pills with nothing under them', (tester) async {
      await mount(tester, series(), type: 'series', id: seriesId);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), kSourcesLabel);

      await press(tester, LogicalKeyboardKey.select);

      expect(find.byType(TvSourceGroupPill), findsOneWidget);
      expect(
        find.byType(TvSourceCard),
        findsWidgets,
        reason: 'the first group is open, as it is on arrival',
      );
      // And the remote is still on the header: the row appearing under it
      // is not the row taking it.
      expect(focusedLabel(tester), kSourcesLabel);
    });

    testWidgets('and select on the open rung shuts it: a header that only '
        'ever opens is a toggle that lies', (tester) async {
      await mount(tester, film());
      await stepUpToRung(tester, kSourcesLabel);
      expect(openRungLabel(tester), kSourcesLabel);

      await press(tester, LogicalKeyboardKey.select);

      expect(openRungLabel(tester), isNull, reason: 'the ladder is all lines');
      expect(find.byType(TvSourceGroupPill), findsNothing);
      expect(find.byType(TvSourceCard), findsNothing);

      await press(tester, LogicalKeyboardKey.select);
      expect(openRungLabel(tester), kSourcesLabel, reason: 'and open again');
      expect(find.byType(TvSourceGroupPill), findsOneWidget);
    });

    testWidgets('and shutting one leaves the remote on the header it was '
        'pressed on, which is still on the panel', (tester) async {
      await mount(tester, playedSeries(), type: 'series', id: seriesId);
      await stepUpToRung(tester, kContinueWatchingLabel);

      await press(tester, LogicalKeyboardKey.select);

      expect(openRungLabel(tester), isNull);
      expect(focusedLabel(tester), kContinueWatchingLabel);
      // On the panel and not merely in the tree: a remote standing on
      // something scrolled off the bottom is the same dead end as a remote
      // standing on nothing.
      final header = find.ancestor(
        of: find.text(kContinueWatchingLabel),
        matching: find.byType(TvLadderRung),
      );
      expect(header, findsOneWidget);
      expect(tester.getRect(header).top, lessThan(tvSize.height));
      // And the walk still works from there, in both directions.
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedLabel(tester), kEpisodesLabel);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), kContinueWatchingLabel);
    });

    testWidgets('up from the continue-watching row lands on the episodes '
        'rung drawn above it, rather than stepping over it', (tester) async {
      await mount(tester, playedSeries(), type: 'series', id: seriesId);
      expect(focusedLabel(tester), kContinueWithLastSource);

      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedLabel(tester), kContinueWatchingLabel, reason: 'its own');
      await press(tester, LogicalKeyboardKey.arrowUp);

      expect(focusedLabel(tester), kEpisodesLabel);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), kContinueWatchingLabel, reason: 'and back');
    });

    testWidgets('and the whole ladder walks both ways: no rung can be '
        'stepped over', (tester) async {
      await mount(tester, playedSeries(), type: 'series', id: seriesId);
      final drawn = rungs(tester);
      expect(drawn, [
        kEpisodesLabel,
        kContinueWatchingLabel,
        kSourcesLabel,
        kCastAndCrewLabel,
      ], reason: 'the order they are drawn down the panel');

      // Down to the foot of the ladder, then up the whole of it and down
      // the whole of it: what the walk stops on is the panel's own order,
      // backwards and forwards, with nothing missing from either.
      await walkRungs(tester, LogicalKeyboardKey.arrowDown);
      expect(
        await walkRungs(tester, LogicalKeyboardKey.arrowUp),
        drawn.reversed.toList(),
      );
      expect(await walkRungs(tester, LogicalKeyboardKey.arrowDown), drawn);
    });

    testWidgets('and so does every stop inside the open rung', (tester) async {
      // The ladder counts levels; the viewer counts what is on the screen.
      // The two only agree while everything drawn between two levels can
      // be stepped over or is deliberately excluded from the walk (an
      // `ExcludeFocus`). So this walks the stops rather than the headers,
      // down and back up, with the sources rung open and one shut rung to
      // walk on to below it.
      await mount(tester, film(), sectioned: true, walkIn: false);
      await stepDownToRung(tester, kSourcesLabel);

      final down = await walkStops(tester, LogicalKeyboardKey.arrowDown);
      expect(
        down,
        [
          kSourcesLabel,
          kStreamsSectionedLabel,
          StreamOrder.peersPerSize.label,
          '1080p',
          'Alpha 1080p',
          kCastAndCrewLabel,
        ],
        reason:
            'the header, its two controls, the pill, the card -- and '
            'past the card the one shut rung below the sources, which is '
            'a line and nothing more',
      );

      final up = await walkStops(tester, LogicalKeyboardKey.arrowUp);
      expect(
        up.take(down.length),
        down.reversed,
        reason: 'and back over the same stops, none skipped, none stranded',
      );
      // Up does not stop at the top rung: above it is the title's own
      // header, which hands the remote back to the trailer the walk down
      // left it from, then the plot over it, and then the bookmark, which
      // has no text of its own.
      expect(up.skip(down.length), [
        TrailerButton.label,
        tester.widget<TvDescription>(find.byType(TvDescription)).text,
        '(nothing focused)',
      ]);
      expect(focusIn<TvMetaHeader>(), isTrue);
      // And nothing the rung holds is stranded off the walk: every pill
      // and every card drawn under the sources header is one of the stops
      // above, which a row reachable only sideways would not be.
      expect(
        down,
        containsAll([
          for (final pill in tester.widgetList<TvSourceGroupPill>(
            find.byType(TvSourceGroupPill),
          ))
            pill.group.label,
          for (final card in tester.widgetList<TvSourceCard>(
            find.byType(TvSourceCard),
          ))
            card.source.title,
        ]),
      );
    });

    testWidgets('and it still does with the header\'s description standing '
        'in the walk', (tester) async {
      // The description is a focus stop, so the plot can be unfolded with
      // a remote -- but a stop added to the top of a ladder is exactly how
      // a rung gets stepped over: the header is the row at level 0, and a
      // press out of it has to reach the rung drawn under it and come
      // back. So the whole ladder is walked again from up there.
      await mount(
        tester,
        plotted(playedSeries()),
        type: 'series',
        id: seriesId,
        walkIn: false,
      );
      final drawn = rungs(tester);
      expect(drawn, [
        kEpisodesLabel,
        kContinueWatchingLabel,
        kSourcesLabel,
        kCastAndCrewLabel,
      ]);

      // The screen opens on the plot, the header's first stop.
      expect(focusIn<TvDescription>(), isTrue, reason: 'the top of the walk');

      expect(
        await walkRungs(tester, LogicalKeyboardKey.arrowDown),
        drawn,
        reason:
            'down from the plot is the panel\'s own order, with the '
            'rung drawn under the header first',
      );

      // And back up, by hand at the top: what the rungs know nothing about
      // is the header's own three stops, and the walk has to reach them
      // all and leave again.
      await stepUpToRung(tester, kEpisodesLabel);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(
        focusedLabel(tester),
        TrailerButton.label,
        reason:
            'above the top rung is the trailer the walk left the header '
            'from, under the plot',
      );
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(
        focusIn<TvDescription>(),
        isTrue,
        reason: 'and above the trailer the plot',
      );
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(
        focusedTooltip(),
        TvMetaHeader.addTooltip,
        reason: 'and above that the bookmark, which is the top of the walk',
      );
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(
        focusedLabel(tester),
        kEpisodesLabel,
        reason:
            'and one press out of the header is the rung drawn under '
            'it, not the one after that',
      );
    });
  });

  group('a rung nothing can be done in', () {
    testWidgets('is still a line the walk lands on and leaves', (tester) async {
      // Every addon is still answering, so the sources rung holds a
      // spinner and not one card. The header is still a stop of the walk,
      // and a press down out of it that nothing can answer is left alone
      // rather than swallowed -- a dead D-pad is the one outcome worse
      // than landing somewhere unexpected.
      final loading = film()..['streams'] = [streamGroup('slow.example', null)];
      await mount(tester, loading, sectioned: true, settle: false);

      expect(rungs(tester), [kSourcesLabel, kCastAndCrewLabel]);
      expect(openRungLabel(tester), kSourcesLabel);
      expect(find.byType(TvSourceCard), findsNothing);
      expect(find.byType(TvSourceGroupPill), findsNothing);
      expect(find.text(kLookingForStreams), findsOneWidget);

      // Down from the title's header, where the screen starts the remote.
      for (var i = 0; i < 6 && focusedLabel(tester) != kSourcesLabel; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      expect(focusedLabel(tester), kSourcesLabel, reason: 'the header');

      // Down goes as far as the rung's own controls and no further, and
      // the press past them leaves the remote where it is.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(focusedLabel(tester), isNotNull, reason: 'not a dead D-pad');
    });

    testWidgets('and a collapsed one the walk can pass over is passed over', (
      tester,
    ) async {
      // The episodes are what a series opens on, and the sources below
      // them are a shut line with nothing in it yet. Walking down has to
      // reach the line and then leave it, both.
      final loading = series()
        ..['streams'] = [
          streamGroup('slow.example', null, type: 'series', id: pilotId),
        ];
      await mount(tester, loading, type: 'series', id: seriesId, settle: false);

      expect(openRungLabel(tester), kEpisodesLabel);
      // Down from the title's header into the episodes first.
      for (var i = 0; i < 6 && !focusIn<TvEpisodeCard>(); i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
      }
      expect(focusIn<TvEpisodeCard>(), isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(focusedLabel(tester), kSourcesLabel);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(focusIn<TvEpisodeCard>(), isTrue, reason: 'and back again');
    });

    testWidgets('and a rung with nothing to say is not drawn, so the walk '
        'steps over it', (tester) async {
      // A film has no episodes, and nothing answered with anything other
      // than streams, so neither of those rungs is a line on the panel.
      await mount(tester, film());

      expect(rungs(tester), [kSourcesLabel, kCastAndCrewLabel]);
      expect(find.text(kEpisodesLabel), findsNothing);
    });
  });

  group('the density the ladder was collapsed for', () {
    testWidgets('a group is a pill as tall as its word, not a card with a '
        'summary under it', (tester) async {
      await mount(tester, film());

      final pill = tester.getRect(find.byType(TvSourceGroupPill).first);
      expect(pill.height, TvSourceRows.pillHeight);
      // The numbers the drawing was made at, spelled out so that changing
      // one is a decision rather than a slip.
      expect(TvSourceRows.pillHeight, 36);
      // As wide as its own label rather than a fixed box, and never
      // wider than the card it replaced: the row reads as a set of
      // choices rather than as a wall of equal boxes.
      expect(pill.width, lessThanOrEqualTo(TvSourceRows.maxPillWidth));
    });

    testWidgets('a source is a card as tall as what the addon wrote, and '
        'never below the floor', (tester) async {
      await mount(tester, film());
      await press(tester, LogicalKeyboardKey.select);

      final card = tester.getRect(find.byType(TvSourceCard).first);
      expect(card.width, TvSourceRows.sourceCardWidth);
      // This read `card.height == sourceCardHeight`, a fixed 96: two lines
      // of release over one line of facts, with everything that did not
      // fit handed to a readout under the row. The card carries the
      // addon's whole answer now, so 96 is the floor rather than the box
      // -- the cost of that is measured card by card in
      // `details_sources_row_test.dart`.
      expect(card.height, greaterThan(TvSourceRows.minSourceCardHeight));
      expect(TvSourceRows.sourceCardWidth, 260);
      expect(TvSourceRows.minSourceCardHeight, 96);
    });

    testWidgets('and a header line is what the sources are headed with, '
        'rather than a heading of their own above them', (tester) async {
      await mount(tester, film());

      // The rung and the phone's heading say the same word, so one widget
      // carrying it is the rung alone: no heading drawn above the sources.
      expect(kSourcesLabel, 'Streams');
      expect(
        find.text(kSourcesLabel),
        findsOneWidget,
        reason: 'the rung header is the heading here',
      );
    });
  });

  testWidgets('a rung header wears the ring and none of the lift', (
    tester,
  ) async {
    // A line the width of the panel drawn five per cent larger overlaps
    // the rungs either side of it, on every step of a walk down the
    // ladder -- which is what [FocusTreatment.row] exists to say.
    await mount(tester, film());
    await stepUpToRung(tester, kSourcesLabel);

    final lit = tester
        .widgetList<FocusHighlight>(find.byType(FocusHighlight))
        .where((highlight) => highlight.focused)
        .single;
    expect(lit.treatment, FocusTreatment.row);
    expect(lit.treatment.lifts, isFalse);
  });

  testWidgets('a last-used source arriving late opens the rung it is on, '
      'and leaves the remote on the header', (tester) async {
    // The addons answer with streams before the engine says which source
    // the title was last played from, so the rung the screen means to
    // offer is built after the one standing in for it. Nobody has touched
    // the D-pad, so which rung is open is still the screen's to choose --
    // but where the remote is was decided when the screen opened.
    final core = FakeCoreClient(state: {CoreField.metaDetails: film()});
    await mount(tester, film(), client: core, walkIn: false);
    expect(openRungLabel(tester), kSourcesLabel);
    expect(focusIn<TvMetaHeader>(), isTrue);

    core.setState(CoreField.metaDetails, playedFilm());
    await tester.pumpAndSettle();

    expect(openRungLabel(tester), kContinueWatchingLabel);
    expect(focusIn<TvMetaHeader>(), isTrue);
    expect(pageScrollOffset(tester), 0);
  });

  testWidgets('but once the remote has been walked anywhere, the rung it is '
      'in is the viewer\'s and a late arrival leaves it alone', (tester) async {
    final core = FakeCoreClient(state: {CoreField.metaDetails: film()});
    await mount(tester, film(), client: core);
    // A walk with no select in it: choosing a rung is not the only way to
    // be standing in one.
    await stepUpToRung(tester, kSourcesLabel);

    core.setState(CoreField.metaDetails, playedFilm());
    await tester.pumpAndSettle();

    expect(openRungLabel(tester), kSourcesLabel);
    expect(focusedLabel(tester), kSourcesLabel);
  });

  /// The app bar sits above the ladder without being part of it, so a
  /// press down out of it reaches the header by declared order rather
  /// than by distance: unguided, the downloads button at the right of the
  /// bar would land on the bookmark at the right of the header, past the
  /// plot block that stops well short of both, needing a press left to
  /// Back and then down just to reach it.
  ///
  /// These press the real bar, which means the screen has to be pushed
  /// over another one -- Back is drawn only where there is something to go
  /// back to -- and to have a downloads client, since the button at the
  /// other end is drawn only where there is one.
  group('down out of the app bar', () {
    Future<void> mountUnderTheBar(WidgetTester tester) => mount(
      tester,
      plotted(film()),
      overRoute: true,
      downloads: FakeDownloadsClient(),
      walkIn: false,
    );

    testWidgets('lands on the plot from the downloads button, which is the '
        'press that landed on the bookmark', (tester) async {
      await mountUnderTheBar(tester);
      await standOn(tester, kDownloadsScreenTooltip);

      await press(tester, LogicalKeyboardKey.arrowDown);

      expect(focusIn<TvDescription>(), isTrue);
    });

    testWidgets('and from Back at the other end of the bar, which is where '
        'the viewer had to walk first', (tester) async {
      await mountUnderTheBar(tester);
      await standOn(tester, kBackTooltip);

      await press(tester, LogicalKeyboardKey.arrowDown);

      expect(focusIn<TvDescription>(), isTrue);
    });

    testWidgets('and the bookmark is one press right of the plot, and one '
        'press under the button it sits below', (tester) async {
      await mountUnderTheBar(tester);
      await standOn(tester, kBackTooltip);
      await press(tester, LogicalKeyboardKey.arrowDown);

      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTooltip(), TvMetaHeader.addTooltip);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(
        focusedTooltip(),
        kDownloadsScreenTooltip,
        reason: 'and the way back to the bar from there is one press too',
      );
      // And the header hands the remote back where it left it, the way
      // every other row of the ladder does: a viewer who went to the
      // bookmark does not pay for it twice, from either end of the bar.
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedTooltip(), TvMetaHeader.addTooltip);
      await standOn(tester, kBackTooltip);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedTooltip(), TvMetaHeader.addTooltip);
    });

    testWidgets('and Tab walks the header the same way, because it is one '
        'declared order and not two', (tester) async {
      // Tab rather than the D-pad, which is the point: the header states
      // its order once and both walks read the statement. Two walks that
      // agree by luck are two answers to the same question, and the one
      // that is wrong is wrong quietly.
      await mountUnderTheBar(tester);
      await standOn(tester, kBackTooltip);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn<TvDescription>(), isTrue, reason: 'on the plot');

      await press(tester, LogicalKeyboardKey.tab);
      expect(focusedLabel(tester), TrailerButton.label, reason: 'under it');

      await press(tester, LogicalKeyboardKey.tab);
      expect(focusedTooltip(), TvMetaHeader.addTooltip);
    });

    testWidgets('and up from the plot is the app bar again, so the header '
        'is a row the walk leaves as well as arrives in', (tester) async {
      await mountUnderTheBar(tester);
      await standOn(tester, kDownloadsScreenTooltip);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusIn<TvDescription>(), isTrue);

      await press(tester, LogicalKeyboardKey.arrowUp);

      expect(focusedTooltip(), kBackTooltip);
    });

    testWidgets('and the whole ladder still walks, from the bar down and '
        'back up, with nothing stepped over', (tester) async {
      await mountUnderTheBar(tester);
      await standOn(tester, kDownloadsScreenTooltip);
      await press(tester, LogicalKeyboardKey.arrowDown);

      final down = await walkStops(tester, LogicalKeyboardKey.arrowDown);
      expect(
        down,
        [
          tester.widget<TvDescription>(find.byType(TvDescription)).text,
          TrailerButton.label,
          kSourcesLabel,
          kStreamsSectionedLabel,
          'alpha.example',
          'Alpha 1080p',
          kCastAndCrewLabel,
        ],
        reason:
            'the plot, the trailer under it, the rung under the header, '
            'the rung\'s own control, the one group there is, the one '
            'source in it and the shut rung under them',
      );

      final up = await walkStops(tester, LogicalKeyboardKey.arrowUp);
      expect(
        up.take(down.length),
        down.reversed,
        reason: 'and back over the same stops, none skipped, none stranded',
      );
      // One stop further than it came down, and off the ladder: above the
      // plot is the bar the walk entered from, whose buttons have no text
      // of their own.
      expect(up.skip(down.length), ['(nothing focused)']);
      expect(focusedTooltip(), kBackTooltip);
    });
  });

  /// The bookmark is the one stop of the header outside its text column,
  /// drawn in the top corner, level with the logo rather than with any
  /// stop beside it -- so a press right out of the trailer went wherever
  /// geometry found the nearest thing: the plot above it, or with no plot
  /// to stop on, the first rung's header below it. The bookmark had no
  /// press that reached it from there. Right from any stop of the column
  /// is the bookmark, and left from the bookmark is the stop it was
  /// reached from, in every shape the header comes in -- on the panel
  /// these tests are written for and on a Chromecast's, which is 960 by
  /// 540 logical pixels.
  group('the bookmark', () {
    final shapes = [
      for (final size in [tvSize, const Size(960, 540)])
        for (final series in [false, true])
          for (final plot in [longPlot, 'Short.', null])
            for (final trailer in [true, false])
              (size: size, series: series, plot: plot, trailer: trailer),
    ];
    for (final (:size, :series, :plot, :trailer) in shapes) {
      final shape = [
        series ? 'a series' : 'a film',
        'at ${size.width.toInt()}x${size.height.toInt()}',
        switch (plot) {
          null => 'no plot',
          longPlot => 'a long plot',
          _ => 'a short plot',
        },
        trailer ? 'a trailer' : 'no trailer',
      ].join(', ');
      testWidgets('is right of every stop of the column, and left of it is '
          'where the remote came from: $shape', (tester) async {
        await mount(
          tester,
          headed(
            series ? playedSeries() : film(),
            plot: plot,
            trailer: trailer,
          ),
          type: series ? 'series' : 'movie',
          id: series ? seriesId : movieId,
          size: size,
          overRoute: true,
          downloads: FakeDownloadsClient(),
          walkIn: false,
        );
        final (:column, :bookmark) = headerStops(tester);
        expect(
          column,
          hasLength((plot == longPlot ? 1 : 0) + (trailer ? 1 : 0)),
          reason: 'a plot that fits is words, not a stop',
        );
        expect(focusIn<TvMetaHeader>(), isTrue, reason: 'the arrival');
        if (column.isEmpty) {
          expect(
            FocusManager.instance.primaryFocus,
            bookmark,
            reason: 'the only stop is where the screen opens',
          );
        }
        for (final stop in column) {
          stop.requestFocus();
          await tester.pumpAndSettle();
          await press(tester, LogicalKeyboardKey.arrowRight);
          expect(FocusManager.instance.primaryFocus, bookmark);
          await press(tester, LogicalKeyboardKey.arrowLeft);
          expect(FocusManager.instance.primaryFocus, stop);
        }
      });
    }

    testWidgets('is a press right of an unfolded plot read down to its '
        'end, and on the panel when the remote gets there', (tester) async {
      await mount(
        tester,
        headed(
          film(),
          plot: List.filled(12, longPlot).join(' '),
          trailer: true,
        ),
        overRoute: true,
        downloads: FakeDownloadsClient(),
        walkIn: false,
      );
      expect(focusIn<TvDescription>(), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      for (
        var i = 0;
        i < 12 && focusedLabel(tester) != TrailerButton.label;
        i++
      ) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(focusedLabel(tester), TrailerButton.label);
      expect(pageScrollOffset(tester), greaterThan(0), reason: 'read down');

      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTooltip(), TvMetaHeader.addTooltip);
      final bookmark = tester.getRect(find.byTooltip(TvMetaHeader.addTooltip));
      // Its middle rather than its edge: it is revealed at its resting
      // size, and the focus zoom then grows it a little past that.
      expect(bookmark.center.dy, greaterThan(0), reason: 'on the panel');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focusedLabel(tester), TrailerButton.label);
      final trailer = tester.getRect(
        find.widgetWithText(OutlinedButton, TrailerButton.label),
      );
      expect(trailer.center.dy, lessThanOrEqualTo(tvSize.height));
    });

    testWidgets('is a press right of where up out of the first rung lands', (
      tester,
    ) async {
      await mount(
        tester,
        plotted(series()),
        type: 'series',
        id: seriesId,
        overRoute: true,
        downloads: FakeDownloadsClient(),
      );
      await stepUpToRung(tester, kEpisodesLabel);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusIn<TvMetaHeader>(), isTrue);

      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTooltip(), TvMetaHeader.addTooltip);
    });
  });

  group('a phone has none of this', () {
    testWidgets('no declared order, and an app bar that answers the touch '
        'on it and nothing else', (tester) async {
      await mount(
        tester,
        plotted(film()),
        device: phone,
        overRoute: true,
        downloads: FakeDownloadsClient(),
      );

      expect(find.byType(TvMetaHeader), findsNothing);
      expect(
        find.descendant(
          of: find.byType(MetaDetailsScreen),
          matching: find.byType(FocusTraversalOrder),
        ),
        findsNothing,
        reason: 'the order is the television header\'s and nobody else\'s',
      );
      // And nothing stands between the press and the button: the bar's
      // Back still leaves the screen.
      await tester.tap(find.byTooltip(kBackTooltip));
      await tester.pumpAndSettle();
      expect(find.text(openDetails), findsOneWidget);
    });
  });
}

/// A phone: a touchscreen and no remote.
const DeviceProfile phone = DeviceProfile(isTv: false, hasTouch: true);

/// What Material calls the app bar's own Back button.
const String kBackTooltip = 'Back';

/// Walks the remote up out of the ladder and onto the app bar's button
/// called [tooltip].
///
/// Which end of the bar a press up out of the header reaches depends on
/// which of the header's stops it was made from, and that is the thing
/// under test -- so this asks only to be *on* the bar and then walks to
/// the end it wants: Back is at the left of the bar and the downloads
/// button at the right, so one press that way reaches either from either.
Future<void> standOn(WidgetTester tester, String tooltip) async {
  for (var i = 0; i < 8 && !focusIn<TvMetaHeader>(); i++) {
    await press(tester, LogicalKeyboardKey.arrowUp);
  }
  expect(focusIn<TvMetaHeader>(), isTrue, reason: 'the top of the ladder');
  await press(tester, LogicalKeyboardKey.arrowUp);
  expect(
    focusedTooltip(),
    anyOf(kBackTooltip, kDownloadsScreenTooltip),
    reason: 'and up out of the header is the app bar',
  );
  final sideways = tooltip == kBackTooltip
      ? LogicalKeyboardKey.arrowLeft
      : LogicalKeyboardKey.arrowRight;
  for (var i = 0; i < 2 && focusedTooltip() != tooltip; i++) {
    await press(tester, sideways);
  }
  expect(focusedTooltip(), tooltip, reason: 'standing on the app bar');
}
