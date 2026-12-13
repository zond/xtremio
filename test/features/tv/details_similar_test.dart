import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/credits_row.dart';
import 'package:xtremio/features/details/similar_row.dart';
import 'package:xtremio/features/details/tv_source_row.dart';
import 'package:xtremio/features/player/playback_engine.dart';
import 'package:xtremio/features/similar/similar_resolver.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/widgets/poster_tile.dart';
import 'package:xtremio/widgets/tv_ladder.dart';

import '../../support/fake_core_client.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_prefs_client.dart';
import '../../support/fake_torrent_stats_client.dart';
import '../../support/fixtures.dart';
import '../../support/stream_groups.dart';
import '../../support/tv.dart';

/// The "More like this" rung: when there is one at all, and what an answer
/// that arrives seconds after the viewer does is allowed to disturb.
///
/// Everything behind the row is `features/similar/` and tested there; this
/// file is about the row's arrival, which is the dangerous part. Nothing
/// here reaches the server or a catalogue: the ask is a [Completer] the test
/// completes when it wants the answer to land.
const movieId = 'tt0063350';

/// The film, with one addon answering.
Map<String, dynamic> film() => loadMetaDetailsFixture()
  ..['streams'] = [
    readyGroup('alpha.example', [
      {
        'infoHash': '1'.padLeft(40, '0'),
        'name': 'Alpha 1080p',
        'description': '👤 20 💾 2 GB',
      },
    ]),
  ];

/// One resolved suggestion, as the guard hands them over: a real catalogue
/// item and the model's sentence about it. No poster, so nothing here
/// reaches the network for an image either.
SimilarTitle suggestion(String id, String name, int year) => SimilarTitle(
  item: MetaItemPreview({
    'id': id,
    'type': 'movie',
    'name': name,
    'releaseInfo': '$year',
  }),
  why: 'the same grey and the same pace',
);

final stalker = suggestion('tt0079944', 'Stalker', 1979);
final existenz = suggestion('tt0120907', 'eXistenZ', 1999);

/// The labels of every rung header on the panel, top to bottom.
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

/// The summary on the rung called [label].
String summaryOf(WidgetTester tester, String label) => tester
    .widgetList<TvLadderRung>(find.byType(TvLadderRung))
    .firstWhere((rung) => rung.label == label)
    .summary;

/// Walks down until the remote is on the header of the rung called
/// [label], and says how many presses it took.
Future<int> stepDownToRung(WidgetTester tester, String label) async {
  for (var i = 1; i <= 8; i++) {
    await press(tester, LogicalKeyboardKey.arrowDown);
    if (focusedLabel(tester) == label) return i;
  }
  fail('never reached $label; the remote is on ${focusedLabel(tester)}');
}

void main() {
  /// What the screen asked for, and the answer it is still waiting on.
  ///
  /// Both are made in [mount] rather than in a `setUp`, and that is not
  /// housekeeping: a [Completer] built outside the test body belongs to
  /// the real zone, and its completion is a microtask the fake clock's
  /// `pump` never runs. The answer would land after the test had ended.
  late List<String> asked;
  late Completer<List<SimilarTitle>> answer;

  /// An asker that records the question and answers when the test says so.
  SimilarAsk waiting(AppPrefs prefs) =>
      ({required String type, required String id}) {
        asked.add('$type $id');
        return answer.future;
      };

  /// One that fails the test if anything asks it anything at all.
  SimilarAsk never(AppPrefs prefs) =>
      ({required String type, required String id}) {
        fail('the server was asked about $type $id');
      };

  Future<void> mount(
    WidgetTester tester, {
    String type = 'movie',
    SimilarAskBuilder? askFor,
    Map<String, dynamic>? fixture,
  }) async {
    asked = [];
    answer = Completer<List<SimilarTitle>>();
    // Taller than a television's 720, so the ladder's last rung is built:
    // what these tests ask is whether the rung is there (and when), not
    // where the fold falls under a header the trailer button makes taller.
    useScreen(tester, const Size(1280, 900));
    final prefs = AppPrefs(client: FakePrefsClient());
    addTearDown(prefs.dispose);
    await prefs.load();
    await tester.pumpWidget(
      DeviceScope(
        profile: tv,
        child: CoreScope(
          client: FakeCoreClient(
            state: {CoreField.metaDetails: fixture ?? film()},
          ),
          child: PrefsScope(
            prefs: prefs,
            child: PlaybackScope(
              createEngine: FakePlaybackEngine.new,
              torrentStats: FakeTorrentStatsClient(),
              child: SimilarScope(
                askFor: askFor ?? waiting,
                child: MaterialApp(
                  home: MetaDetailsScreen(type: type, id: movieId),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Lands the answer on the screen. The completion is a microtask and
  /// [WidgetTester.pumpAndSettle] does not run one before its first frame,
  /// so the tree is pumped once for it and settled after.
  Future<void> land(WidgetTester tester, List<SimilarTitle> titles) async {
    answer.complete(titles);
    await tester.pump();
    await tester.pumpAndSettle();
  }

  /// Opens the rung, walks the remote down into the strip and along it to
  /// the far end, and says what it stood on at every step.
  Future<List<String?>> walkTheRow(WidgetTester tester) async {
    await stepDownToRung(tester, kMoreLikeThisLabel);
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowDown);
    final walk = <String?>[focusedLabel(tester)];
    for (var i = 0; i < 2; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
      walk.add(focusedLabel(tester));
    }
    return walk;
  }

  group('whether there is a rung at all', () {
    testWidgets('a title that is not a film or a series has none, and '
        'nothing is asked: the server answers only those two', (tester) async {
      await mount(tester, type: 'channel', askFor: never);

      expect(rungs(tester), [kSourcesLabel, kCastAndCrewLabel]);
      expect(find.text(kMoreLikeThisLabel), findsNothing);
      expect(find.byType(SimilarTitlesRow), findsNothing);
    });

    testWidgets('a film has one with nothing set up: the header is on the '
        'panel before the answer is, and says it is looking', (tester) async {
      await mount(tester);

      expect(rungs(tester), [
        kSourcesLabel,
        kMoreLikeThisLabel,
        kCastAndCrewLabel,
      ]);
      expect(summaryOf(tester, kMoreLikeThisLabel), kLookingForSimilar);
      // The type and the id are the question, asked once.
      expect(asked, ['movie $movieId']);
    });

    testWidgets('and fills when the answer arrives', (tester) async {
      await mount(tester);

      await land(tester, [stalker, existenz]);

      expect(summaryOf(tester, kMoreLikeThisLabel), '2 titles');
      // Still shut: the answer landing is not the viewer asking for it.
      expect(find.byType(SimilarTitlesRow), findsNothing);
    });

    testWidgets('an answer of nothing takes the rung away rather than '
        'leaving a header over an empty row', (tester) async {
      await mount(tester);
      expect(find.text(kMoreLikeThisLabel), findsOneWidget);

      await land(tester, const []);

      expect(rungs(tester), [kSourcesLabel, kCastAndCrewLabel]);
      expect(find.text(kMoreLikeThisLabel), findsNothing);
    });

    testWidgets('and the screen never opens it by itself, even when it is '
        'the only rung there is', (tester) async {
      // No addon answered at all, so there is no sources rung to be open
      // instead -- and this one still is not, because what is in it
      // arrives when a stranger's server feels like answering.
      await mount(tester, fixture: loadMetaDetailsFixture()..['streams'] = []);

      // The cast and crew are a rung the screen never opens either.
      expect(rungs(tester), [kMoreLikeThisLabel, kCastAndCrewLabel]);
      expect(openRungLabel(tester), isNull);

      // Not settled: the rung this press opens holds the spinner, and a
      // spinner never stops.
      await stepDownToRung(tester, kMoreLikeThisLabel);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(openRungLabel(tester), kMoreLikeThisLabel, reason: 'the viewer');
    });
  });

  group('a row that arrives late', () {
    testWidgets('does not take a remote the viewer has moved, and does not '
        'move the panel under it', (tester) async {
      await mount(tester);
      // A walk with no select in it: the viewer is standing where they
      // put themselves, in the rung above.
      await stepDownToRung(tester, kMoreLikeThisLabel);
      await press(tester, LogicalKeyboardKey.arrowUp);
      final standingOn = focusedLabel(tester);
      final panel = {
        for (final label in rungs(tester))
          label: tester.getRect(find.text(label)),
      };

      await land(tester, [stalker, existenz]);

      expect(focusedLabel(tester), standingOn, reason: 'the remote stayed');
      expect(
        {
          for (final label in rungs(tester))
            label: tester.getRect(find.text(label)),
        },
        panel,
        reason: 'and so did every rung',
      );
    });

    testWidgets('and lands in a box the size of the row it fills, so even a '
        'viewer standing in the open rung sees nothing move', (tester) async {
      await mount(tester);
      await stepDownToRung(tester, kMoreLikeThisLabel);
      // Open it while the answer is still out: the spinner's own box.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      final waiting = tester.getRect(find.byType(SimilarTitlesRow));
      expect(find.byType(CircularProgressIndicator), findsWidgets);

      await land(tester, [stalker, existenz]);

      expect(tester.getRect(find.byType(SimilarTitlesRow)), waiting);
      expect(find.text('Stalker'), findsOneWidget);
      expect(
        focusedLabel(tester),
        kMoreLikeThisLabel,
        reason: 'a row appearing is not a row taking the remote',
      );
    });
  });

  group('walking to it', () {
    testWidgets('the D-pad reaches it from the sources rung and gives the '
        'remote back', (tester) async {
      await mount(tester);
      await land(tester, [stalker, existenz]);
      await walkIntoTheOpenRung(tester);
      expect(focusIn<TvSourceGroupPill>(), isTrue, reason: 'the sources');

      final presses = await stepDownToRung(tester, kMoreLikeThisLabel);

      for (var i = 0; i < presses; i++) {
        await press(tester, LogicalKeyboardKey.arrowUp);
      }
      expect(focusIn<TvSourceGroupPill>(), isTrue);
    });

    testWidgets('select opens it, and the row is a press below the header', (
      tester,
    ) async {
      await mount(tester);
      await land(tester, [stalker, existenz]);
      await stepDownToRung(tester, kMoreLikeThisLabel);

      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(SimilarTitlesRow), findsOneWidget);
      expect(find.text('Stalker'), findsOneWidget);
      expect(find.text('1979'), findsOneWidget);
      // The press opens the rung and nothing else, as every rung does.
      expect(focusedLabel(tester), kMoreLikeThisLabel);

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), 'Stalker');
    });

    testWidgets('and a poster opens that title', (tester) async {
      await mount(tester);
      await land(tester, [stalker, existenz]);
      await stepDownToRung(tester, kMoreLikeThisLabel);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), 'Stalker');

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      // Not settled: the screen pushed over this one is loading a title
      // the fake core has no state for, and a spinner never settles.
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(
        tester
            .widgetList<MetaDetailsScreen>(
              find.byType(MetaDetailsScreen, skipOffstage: false),
            )
            .map((screen) => screen.id),
        contains('tt0079944'),
      );
    });
  });

  testWidgets('the row ends at its last poster: there is nothing to ask '
      'again past it', (tester) async {
    // The server's answer is everybody's, so there is no re-ask to put at
    // the end of the strip, and a press past the last poster stays on it.
    await mount(tester);
    await land(tester, [stalker, existenz]);

    final walk = await walkTheRow(tester);

    expect(walk, ['Stalker', 'eXistenZ', 'eXistenZ']);
  });

  testWidgets('the poster is the television\'s one size', (tester) async {
    // The same as Discover's, the Library's and Search's: a title looks
    // the same wherever a television draws it.
    await mount(tester);
    await land(tester, [stalker, existenz]);
    await stepDownToRung(tester, kMoreLikeThisLabel);
    await press(tester, LogicalKeyboardKey.select);

    final poster = tester.getRect(find.byType(PosterImage).first);
    expect(poster.height, PosterTile.tvImageHeight);
    expect(poster.width, PosterTile.tvImageWidth);
    // Its caption: the name on one line, cut at its end, and the year under
    // it, not beside it -- beside, it left the name three letters.
    final name = tester.getRect(find.text('Stalker'));
    final year = tester.getRect(find.text('1979'));
    expect(year.top, greaterThanOrEqualTo(name.bottom));
    expect(year.left, name.left);
    expect(name.width, greaterThan(PosterTile.tvImageWidth / 2));
    // Off a television the drawing's own size is kept.
    expect(SimilarTitlesRow.posterWidth, 120);
    expect(SimilarTitlesRow.posterHeight, 180);
  });
}
