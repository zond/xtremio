import 'dart:ui' show Tristate;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/credits/credits.dart';
import 'package:xtremio/features/details/credits_row.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/similar_row.dart';
import 'package:xtremio/features/player/playback_engine.dart';
import 'package:xtremio/features/search/search_screen.dart';
import 'package:xtremio/features/similar/similar_resolver.dart';

import '../support/fake_core_client.dart';
import '../support/fake_playback_engine.dart';
import '../support/fake_prefs_client.dart';
import '../support/fake_torrent_stats_client.dart';
import '../support/fixtures.dart';

/// The cast and crew where there is no ladder: a heading on the phone's
/// page that opens and shuts.
///
/// The television's rung is `tv/details_credits_test.dart`. What the names
/// are is `credits_test.dart`.
const movieId = 'tt0063350';

/// The recorded title with every cast and crew link taken off it.
Map<String, dynamic> withoutCredits() {
  final fixture = loadMetaDetailsFixture();
  final meta =
      (((fixture['metaItems'] as List<dynamic>)[0]
                  as Map<String, dynamic>)['content']
              as Map<String, dynamic>)['content']
          as Map<String, dynamic>;
  meta['links'] = [
    for (final link in meta['links'] as List<dynamic>)
      if (!const {
        'Cast',
        'Directors',
        'Writers',
      }.contains((link as Map<String, dynamic>)['category']))
        link,
  ];
  return fixture;
}

/// The recorded title, with one name whose link asks for other words than
/// the name itself.
Map<String, dynamic> withAnotherSearch() {
  final fixture = loadMetaDetailsFixture();
  final meta =
      (((fixture['metaItems'] as List<dynamic>)[0]
                  as Map<String, dynamic>)['content']
              as Map<String, dynamic>)['content']
          as Map<String, dynamic>;
  for (final link in meta['links'] as List<dynamic>) {
    if ((link as Map<String, dynamic>)['name'] == "Judith O'Dea") {
      link['url'] = 'stremio:///search?search=Judith%20O%27Dea%20actor';
    }
  }
  return fixture;
}

void main() {
  Future<FakeCoreClient> mount(
    WidgetTester tester, {
    Map<String, dynamic>? fixture,
    String type = 'movie',
    String id = movieId,
  }) async {
    tester.view.physicalSize = const Size(600, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final prefs = AppPrefs(client: FakePrefsClient());
    addTearDown(prefs.dispose);
    await prefs.load();
    final core = FakeCoreClient(
      state: {
        CoreField.metaDetails: fixture ?? loadMetaDetailsFixture(),
        // Unloaded, as it is until something is searched for.
        CoreField.search: {
          'selected': null,
          'catalogs': <Object>[],
          'catalogLabels': <Object>[],
        },
      },
    );
    await tester.pumpWidget(
      CoreScope(
        client: core,
        child: PrefsScope(
          prefs: prefs,
          child: PlaybackScope(
            createEngine: FakePlaybackEngine.new,
            torrentStats: FakeTorrentStatsClient(),
            child: SimilarScope(
              // Nothing like it, at once: no row and no spinner to wait on.
              askFor: (_) =>
                  ({required String type, required String id}) async =>
                      const <SimilarTitle>[],
              child: MaterialApp(
                home: MetaDetailsScreen(type: type, id: id),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return core;
  }

  testWidgets('the section is shut on arrival, and says how many people '
      'are in it', (tester) async {
    await mount(tester);

    expect(find.text(kCastAndCrewLabel), findsOneWidget);
    // Six credits between five people: one both wrote and directed.
    expect(find.text('5 people'), findsOneWidget);
    expect(find.byType(CreditsRow), findsNothing);
    expect(find.text('Duane Jones'), findsNothing);
  });

  testWidgets('it sits straight under the title\'s own block, above a '
      'series\' episodes', (tester) async {
    // Sixty episodes under the header: a line below them is a line nobody
    // finds.
    await mount(
      tester,
      fixture: loadSeriesMetaDetailsFixture(),
      type: 'series',
      id: 'tt0903747',
    );

    expect(
      tester.getTopLeft(find.text(kCastAndCrewLabel)).dy,
      lessThan(tester.getTopLeft(find.text('Pilot')).dy),
    );
  });

  testWidgets('a tap opens it on the names and what each did, and a second '
      'tap shuts it', (tester) async {
    await mount(tester);
    // The heading says which way it is, to a reader as to the chevron.
    SemanticsData heading() =>
        tester.getSemantics(find.text(kCastAndCrewLabel)).getSemanticsData();
    expect(heading().flagsCollection.isExpanded, Tristate.isFalse);
    expect(heading().hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(find.text(kCastAndCrewLabel));
    await tester.pumpAndSettle();

    expect(heading().flagsCollection.isExpanded, Tristate.isTrue);
    expect(find.byType(CreditsRow), findsOneWidget);
    expect(find.text('Duane Jones'), findsOneWidget);
    expect(find.text('Cast'), findsNWidgets(3));
    expect(find.text('Director'), findsOneWidget);
    expect(find.text('Writer'), findsNWidgets(2));
    // Once as a director and once as a writer.
    expect(find.text('George A. Romero'), findsNWidgets(2));
    // And a reader hears both lines of a card as one, on the thing a
    // press reaches: a name that is read out and cannot be pressed is no
    // use to them.
    expect(find.bySemanticsLabel('Duane Jones. Cast'), findsOneWidget);
    final card = tester
        .getSemantics(find.bySemanticsLabel('Duane Jones. Cast'))
        .getSemanticsData();
    expect(card.hasAction(SemanticsAction.tap), isTrue);
    expect(card.flagsCollection.isButton, isTrue);

    await tester.tap(find.text(kCastAndCrewLabel));
    await tester.pumpAndSettle();
    expect(find.byType(CreditsRow), findsNothing);
  });

  testWidgets('a tap on a name searches for it, over the title', (
    tester,
  ) async {
    final core = await mount(tester, fixture: withAnotherSearch());
    await tester.tap(find.text(kCastAndCrewLabel));
    await tester.pumpAndSettle();

    // Behind who made the film, and off the end of a phone's row.
    await tester.dragUntilVisible(
      find.text("Judith O'Dea"),
      find.byType(CreditsRow),
      const Offset(-200, 0),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text("Judith O'Dea"));
    // Not settled: a search still out draws a progress bar, which never
    // stops.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final search = tester.widget<SearchScreen>(find.byType(SearchScreen));
    // The words the link asks for, which are not always the name.
    expect(search.query, "Judith O'Dea actor");
    expect([
      for (final action in core.dispatched) action.action,
    ], anyElement(equals(CoreActions.loadSearch("Judith O'Dea actor").action)));
    // Pushed, so the title is still under it to go back to.
    expect(find.byType(MetaDetailsScreen, skipOffstage: false), findsOneWidget);
  });

  testWidgets('every card is as tall as the tallest, so a name on two '
      'lines does not leave a ragged row', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CreditsRow(
            credits: const [
              Credit(name: 'Ada', role: CreditRole.cast, query: 'Ada'),
              Credit(
                name: 'Bartholomew Featherstonehaugh the Younger',
                role: CreditRole.cast,
                query: 'B',
              ),
            ],
            onOpen: (_) {},
          ),
        ),
      ),
    );

    final short = tester.getSize(find.bySemanticsLabel('Ada. Cast'));
    final long = tester.getSize(find.bySemanticsLabel(RegExp('^Bartholomew')));
    // The long name really is on two lines and the short one on one, or
    // two cards the same height would say nothing.
    expect(
      tester.getSize(find.textContaining('Bartholomew')).height,
      greaterThan(tester.getSize(find.text('Ada')).height),
    );
    expect(short.height, long.height);
  });

  testWidgets('a card grows with the viewer\'s text, so a name that fits '
      'at one size is not cut at a larger one', (tester) async {
    Future<void> at(double scale) => tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: CreditsRow(
              credits: const [
                Credit(
                  name: 'George A. Romero',
                  role: CreditRole.director,
                  query: 'George A. Romero',
                ),
              ],
              onOpen: (_) {},
            ),
          ),
        ),
      ),
    );
    bool nameIsCut() => tester
        .renderObject<RenderParagraph>(
          find.descendant(
            of: find.text('George A. Romero'),
            matching: find.byType(RichText),
          ),
        )
        .didExceedMaxLines;

    await at(1);
    expect(nameIsCut(), isFalse);
    final narrow = tester.getSize(find.bySemanticsLabel(RegExp('^George')));
    // Six across a 720p television, the gaps and the row's edges counted.
    expect(narrow.width * 6 + 12 * 5 + 16 * 2, lessThanOrEqualTo(1280));

    await at(2);
    expect(nameIsCut(), isFalse);
    expect(
      tester.getSize(find.bySemanticsLabel(RegExp('^George'))).width,
      narrow.width * 2,
    );
  });

  testWidgets('a title that names nobody has no section', (tester) async {
    await mount(tester, fixture: withoutCredits());

    expect(find.text(kCastAndCrewLabel), findsNothing);
    expect(find.byType(CreditsSection), findsNothing);
  });
}
