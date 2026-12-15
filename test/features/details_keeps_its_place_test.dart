import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/details/credits_row.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/similar_row.dart';
import 'package:xtremio/features/player/playback_engine.dart';
import 'package:xtremio/features/similar/similar_resolver.dart';

import '../support/fake_core_client.dart';
import '../support/fake_playback_engine.dart';
import '../support/fake_torrent_stats_client.dart';
import '../support/fixtures.dart';

/// A phone's details page keeps where it was scrolled to and what was open
/// in it: when the phone is turned, and when the viewer comes back to it
/// from a title opened on top of it.
const seriesId = 'tt0903747';
const movieId = 'tt0063350';

/// A phone held upright, and the same phone on its side: wider than
/// [MetaDetailsScreen.wideBreakpoint], so the streams move to a pane.
const upright = Size(400, 800);
const onItsSide = Size(800, 400);

void main() {
  Widget harness(FakeCoreClient core, {required String type, String? id}) =>
      CoreScope(
        client: core,
        child: PrefsScope(
          prefs: AppPrefs.inMemory(),
          child: PlaybackScope(
            createEngine: FakePlaybackEngine.new,
            torrentStats: FakeTorrentStatsClient(),
            child: SimilarScope(
              // Nothing like it, at once: no section and no spinner.
              askFor: (_) =>
                  ({required String type, required String id}) async =>
                      const <SimilarTitle>[],
              child: MaterialApp(
                home: MetaDetailsScreen(type: type, id: id ?? seriesId),
              ),
            ),
          ),
        ),
      );

  void hold(WidgetTester tester, Size size) {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
  }

  /// The page's own scroll view: the whole page upright, the left pane on
  /// its side. Either way the first one on the screen.
  ScrollPosition page(WidgetTester tester) => tester
      .state<ScrollableState>(
        find
            .descendant(
              of: find.byType(CustomScrollView).first,
              matching: find.byType(Scrollable),
            )
            .first,
      )
      .position;

  Future<void> openCastAndCrew(WidgetTester tester) async {
    await tester.tap(find.text(kCastAndCrewLabel));
    await tester.pumpAndSettle();
    expect(find.byType(CreditsRow), findsOneWidget);
  }

  testWidgets('a turned phone keeps the page where it was, with Cast and '
      'crew still open', (tester) async {
    hold(tester, upright);
    addTearDown(tester.view.reset);
    final core = FakeCoreClient(
      state: {CoreField.metaDetails: loadSeriesMetaDetailsFixture()},
    );
    await tester.pumpWidget(harness(core, type: 'series'));
    await tester.pumpAndSettle();
    await openCastAndCrew(tester);

    // Down among the episodes.
    page(tester).jumpTo(600);
    await tester.pumpAndSettle();
    expect(page(tester).pixels, 600);

    hold(tester, onItsSide);
    await tester.pumpAndSettle();
    expect(find.byType(VerticalDivider), findsOneWidget);
    expect(page(tester).pixels, 600);
    expect(find.byType(CreditsRow, skipOffstage: false), findsOneWidget);

    hold(tester, upright);
    await tester.pumpAndSettle();
    expect(find.byType(VerticalDivider), findsNothing);
    expect(page(tester).pixels, 600);
    expect(find.byType(CreditsRow, skipOffstage: false), findsOneWidget);
  });

  testWidgets('back from a title opened over it, the page is where it was '
      'left, with Cast and crew still open', (tester) async {
    hold(tester, upright);
    addTearDown(tester.view.reset);
    final movie = loadMetaDetailsFixture();
    final core = FakeCoreClient(state: {CoreField.metaDetails: movie});
    await tester.pumpWidget(harness(core, type: 'movie', id: movieId));
    await tester.pumpAndSettle();
    await openCastAndCrew(tester);
    // Down at the streams, at the foot of the page.
    final end = page(tester).maxScrollExtent;
    expect(end, greaterThan(0));
    page(tester).jumpTo(end);
    await tester.pumpAndSettle();

    // A name, then one of their titles: another details screen on the one
    // field.
    Navigator.of(tester.element(find.byType(MetaDetailsScreen))).push(
      MaterialPageRoute<void>(
        builder: (_) => const MetaDetailsScreen(type: 'series', id: seriesId),
      ),
    );
    await tester.pump();
    await tester.pump();
    core.setState(CoreField.metaDetails, loadSeriesMetaDetailsFixture());
    await tester.pumpAndSettle();

    Navigator.of(tester.element(find.byType(MetaDetailsScreen))).pop();
    await tester.pumpAndSettle();
    // The screen loads its title again. The engine answers in steps, as
    // the addons do: first the title with nothing in, then its meta, then
    // the streams.
    expect(core.dispatched.last.action['action'], 'Load');
    List<Map<String, dynamic>> waiting(String key) => [
      for (final item in movie[key] as List<dynamic>)
        {
          ...item as Map<String, dynamic>,
          'content': {'type': 'Loading'},
        },
    ];
    core.setState(CoreField.metaDetails, {
      ...movie,
      'metaItems': waiting('metaItems'),
      'streams': waiting('streams'),
    });
    // (A spinner turns while anything is out, so this never settles.)
    await tester.pump();
    await tester.pump();
    core.setState(CoreField.metaDetails, {
      ...movie,
      'streams': waiting('streams'),
    });
    // (A spinner turns while anything is out, so this never settles.)
    await tester.pump();
    await tester.pump();
    core.setState(CoreField.metaDetails, movie);
    await tester.pumpAndSettle();

    expect(find.byType(CreditsRow, skipOffstage: false), findsOneWidget);
    expect(page(tester).pixels, end);
  });
}
