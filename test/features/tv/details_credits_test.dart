import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/details/credits_row.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/similar_row.dart';
import 'package:xtremio/features/player/playback_engine.dart';
import 'package:xtremio/features/search/search_screen.dart';
import 'package:xtremio/features/similar/similar_resolver.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/widgets/tv_ladder.dart';

import '../../support/fake_core_client.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_prefs_client.dart';
import '../../support/fake_torrent_stats_client.dart';
import '../../support/fixtures.dart';
import '../../support/stream_groups.dart';
import '../../support/tv.dart';

/// The cast and crew rung: a line on the ladder until the viewer opens it,
/// then a row of names the remote walks, each of which searches.
///
/// What the names are is `credits_test.dart`. The phone's section is
/// `details_credits_section_test.dart`.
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

TvLadderRung rungCalled(WidgetTester tester, String label) => tester
    .widgetList<TvLadderRung>(find.byType(TvLadderRung))
    .firstWhere((rung) => rung.label == label);

/// The labels of every rung header on the panel, top to bottom.
List<String> rungs(WidgetTester tester) => [
  for (final rung in tester.widgetList<TvLadderRung>(find.byType(TvLadderRung)))
    rung.label,
];

/// Walks down until the remote is on the cast and crew header.
Future<void> stepDownToTheRung(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await press(tester, LogicalKeyboardKey.arrowDown);
    if (focusedLabel(tester) == kCastAndCrewLabel) return;
  }
  fail('never reached it; the remote is on ${focusedLabel(tester)}');
}

void main() {
  Future<FakeCoreClient> mount(
    WidgetTester tester, {
    Map<String, dynamic>? fixture,
  }) async {
    // Taller than a television's 720, so the ladder's last rung is built.
    useScreen(tester, const Size(1280, 900));
    final prefs = AppPrefs(client: FakePrefsClient());
    addTearDown(prefs.dispose);
    await prefs.load();
    final core = FakeCoreClient(
      state: {
        CoreField.metaDetails: fixture ?? film(),
        // Unloaded, as it is until something is searched for.
        CoreField.search: {
          'selected': null,
          'catalogs': <Object>[],
          'catalogLabels': <Object>[],
        },
      },
    );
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
              child: SimilarScope(
                // Nothing like it, at once: no rung and no spinner.
                askFor: (_) =>
                    ({required String type, required String id}) async =>
                        const <SimilarTitle>[],
                child: const MaterialApp(
                  home: MetaDetailsScreen(type: 'movie', id: movieId),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return core;
  }

  /// Opens the rung and walks the remote onto its first card.
  Future<void> walkOntoTheFirstCard(WidgetTester tester) async {
    await stepDownToTheRung(tester);
    await press(tester, LogicalKeyboardKey.select);
    await press(tester, LogicalKeyboardKey.arrowDown);
  }

  testWidgets('the rung is the last line of the ladder, shut, and says how '
      'many people are in it', (tester) async {
    await mount(tester);

    expect(rungs(tester).last, kCastAndCrewLabel);
    final rung = rungCalled(tester, kCastAndCrewLabel);
    // Six credits between five people: one both wrote and directed.
    expect(rung.summary, '5 people');
    expect(rung.open, isFalse);
    expect(find.byType(CreditsRow), findsNothing);
  });

  testWidgets('the screen never opens it by itself, even when it is the '
      'only rung there is', (tester) async {
    // No addon answered at all, so there is no streams rung to be open
    // instead. Nobody arrives at a title to read its credits.
    await mount(tester, fixture: loadMetaDetailsFixture()..['streams'] = []);

    expect(rungs(tester), [kCastAndCrewLabel]);
    expect(rungCalled(tester, kCastAndCrewLabel).open, isFalse);
  });

  testWidgets('select on its header opens it, and again shuts it', (
    tester,
  ) async {
    await mount(tester);
    await stepDownToTheRung(tester);

    await press(tester, LogicalKeyboardKey.select);
    expect(rungCalled(tester, kCastAndCrewLabel).open, isTrue);
    expect(find.byType(CreditsRow), findsOneWidget);

    await press(tester, LogicalKeyboardKey.select);
    expect(rungCalled(tester, kCastAndCrewLabel).open, isFalse);
    expect(find.byType(CreditsRow), findsNothing);
  });

  testWidgets('the remote walks the names end to end, and a press past '
      'either end stays in the row', (tester) async {
    await mount(tester);
    await walkOntoTheFirstCard(tester);

    // Who made the film leads: its director, its writers, then the cast.
    expect(focusedLabel(tester), 'George A. Romero');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedLabel(tester), 'George A. Romero', reason: 'the first card');

    final walk = <String?>[];
    for (var i = 0; i < 5; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
      walk.add(focusedLabel(tester));
    }
    expect(walk, [
      'John A. Russo',
      'George A. Romero',
      'Duane Jones',
      "Judith O'Dea",
      'Karl Hardman',
    ]);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'Karl Hardman', reason: 'the last card');
    expect(focusedTileName(tester), 'Karl Hardman');

    // And up out of the row is its own header.
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusedLabel(tester), kCastAndCrewLabel);
  });

  testWidgets('select on a name searches for it, and Back returns to the '
      'name', (tester) async {
    final core = await mount(tester);
    await walkOntoTheFirstCard(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'John A. Russo');

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    // Not settled: a search still out draws a progress bar, which never
    // stops.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
      'John A. Russo',
    );
    expect([
      for (final action in core.dispatched) action.action,
    ], anyElement(equals(CoreActions.loadSearch('John A. Russo').action)));

    await systemBack(tester);

    expect(find.byType(SearchScreen), findsNothing);
    expect(rungCalled(tester, kCastAndCrewLabel).open, isTrue);
    expect(focusedLabel(tester), 'John A. Russo');
  });

  testWidgets('Back from a title opened over this one finds the remote '
      'where it was', (tester) async {
    final core = await mount(tester);
    await walkOntoTheFirstCard(tester);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'John A. Russo');

    // One of their titles: another details screen on the one field.
    Navigator.of(tester.element(find.byType(MetaDetailsScreen))).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            const MetaDetailsScreen(type: 'series', id: 'tt0903747'),
      ),
    );
    await tester.pump();
    await tester.pump();
    core.setState(CoreField.metaDetails, loadSeriesMetaDetailsFixture());
    await tester.pumpAndSettle();

    await systemBack(tester);
    // The screen loads its title again, and the engine answers in steps:
    // first the title with nothing in, then all of it.
    final again = film();
    core.setState(CoreField.metaDetails, {
      ...again,
      'metaItems': [
        for (final item in again['metaItems'] as List<dynamic>)
          {
            ...item as Map<String, dynamic>,
            'content': {'type': 'Loading'},
          },
      ],
    });
    await tester.pump();
    await tester.pump();
    core.setState(CoreField.metaDetails, again);
    await tester.pumpAndSettle();

    expect(find.byType(MetaDetailsScreen), findsOneWidget);
    expect(rungCalled(tester, kCastAndCrewLabel).open, isTrue);
    expect(focusedLabel(tester), 'John A. Russo');
  });
}
