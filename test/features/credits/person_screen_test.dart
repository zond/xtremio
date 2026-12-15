import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/credits/person_screen.dart';
import 'package:xtremio/features/credits/title_credits.dart';
import 'package:xtremio/features/credits/tmdb_logo.dart';
import 'package:xtremio/features/credits/xtremio_credits.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/similar_row.dart';
import 'package:xtremio/features/discover/catalog_rows.dart';
import 'package:xtremio/features/player/playback_engine.dart';
import 'package:xtremio/features/search/search_screen.dart';
import 'package:xtremio/features/similar/similar_resolver.dart';
import 'package:xtremio/shell/device_profile.dart';
import 'package:xtremio/widgets/poster_tile.dart';

import '../../support/fake_core_client.dart';
import '../../support/fake_credits_provider.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_prefs_client.dart';
import '../../support/fake_torrent_stats_client.dart';
import '../../support/fixtures.dart';
import '../../support/tv.dart';

/// A person's page: who they are, and their titles by what they did.
///
/// How an answer is read, and how a long list is filled in, is
/// `xtremio_credits_test.dart`.
PersonTitle title(int n, String name, {String? role, int? year}) =>
    PersonTitle(id: 'tt$n', type: 'movie', name: name, role: role, year: year);

Person taika({bool partial = false, int directed = 3}) => Person(
  id: 55934,
  name: 'Taika Waititi',
  born: '1975-08-16',
  birthplace: 'Wellington, New Zealand',
  biography:
      'Taika Waititi is a filmmaker from New Zealand. ${'He makes films. ' * 30}',
  partial: partial,
  sections: [
    PersonSection(
      key: 'directing',
      label: 'Director',
      titles: [
        for (var i = 0; i < directed; i++)
          title(100 + i, 'Directed $i', role: 'Director', year: 2020 - i),
      ],
    ),
    PersonSection(
      key: 'acting',
      label: 'Actor',
      titles: [
        title(200, 'Our Flag Means Death', role: 'Blackbeard', year: 2022),
        title(201, 'An Undated Part', role: 'Viago'),
      ],
    ),
    PersonSection(
      key: 'self',
      label: 'As themselves',
      titles: [title(300, 'A Talk Show')],
    ),
  ],
);

void main() {
  Future<FakeCoreClient> mount(
    WidgetTester tester,
    FakeCreditsProvider credits, {
    bool onTv = false,
  }) async {
    if (onTv) {
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
    } else {
      useScreen(tester, const Size(600, 1600));
    }
    final prefs = AppPrefs(client: FakePrefsClient());
    addTearDown(prefs.dispose);
    await prefs.load();
    final core = FakeCoreClient(
      state: {
        CoreField.metaDetails: loadMetaDetailsFixture(),
        CoreField.search: {
          'selected': null,
          'catalogs': <Object>[],
          'catalogLabels': <Object>[],
        },
      },
    );
    final Widget screen = CreditsScope(
      provider: credits,
      child: CoreScope(
        client: core,
        child: PrefsScope(
          prefs: prefs,
          child: PlaybackScope(
            createEngine: FakePlaybackEngine.new,
            torrentStats: FakeTorrentStatsClient(),
            child: SimilarScope(
              askFor: (_) =>
                  ({required String type, required String id}) async =>
                      const <SimilarTitle>[],
              child: const MaterialApp(
                home: PersonScreen(id: 55934, name: 'Taika Waititi'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      onTv ? DeviceScope(profile: tv, child: screen) : screen,
    );
    await tester.pump();
    return core;
  }

  /// The headings of the rows on the page, top to bottom.
  List<String> headings(WidgetTester tester) => [
    for (final row in tester.widget<PosterRows>(find.byType(PosterRows)).rows)
      row.title,
  ];

  testWidgets('asks for the person it was opened on, and waits with their '
      'name up', (tester) async {
    final answer = Completer<Person>();
    final credits = FakeCreditsProvider(people: [answer]);
    await mount(tester, credits);

    expect(credits.asked, ['person/55934']);
    expect(find.text('Taika Waititi'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.byType(PosterRows), findsNothing);

    answer.complete(taika());
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.byType(PosterRows), findsOneWidget);
  });

  testWidgets('their titles are in rows by what they did, in the order the '
      'answer gives', (tester) async {
    await mount(tester, FakeCreditsProvider(people: [taika()]));
    await tester.pumpAndSettle();

    expect(headings(tester), ['Director', 'Actor', 'As themselves']);
    expect(find.text('Directed 0'), findsOneWidget);
    expect(find.text('Our Flag Means Death'), findsOneWidget);
  });

  testWidgets('a tile says what they did on that title and when, under '
      'its name', (tester) async {
    await mount(tester, FakeCreditsProvider(people: [taika()]));
    await tester.pumpAndSettle();

    expect(find.text('Director · 2020'), findsOneWidget);
    expect(find.text('Blackbeard · 2022'), findsOneWidget);
    // Whichever of the two there is.
    expect(find.text('Viago'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('Blackbeard · 2022')).dy,
      greaterThan(tester.getTopLeft(find.text('Our Flag Means Death')).dy),
    );
    // A tile with neither keeps the line's room, so the row is one shape.
    final bare = tester.widget<PosterTile>(
      find.ancestor(
        of: find.text('A Talk Show'),
        matching: find.byType(PosterTile),
      ),
    );
    expect(bare.detail, isNull);
    expect(bare.detailLine, isTrue);
  });

  testWidgets('says who they are above the rows: when they were born and '
      'where, and a few lines that a tap opens', (tester) async {
    await mount(tester, FakeCreditsProvider(people: [taika()]));
    await tester.pumpAndSettle();

    expect(find.text('Born 1975 · Wellington, New Zealand'), findsOneWidget);
    final about = find.textContaining('Taika Waititi is a filmmaker');
    expect(tester.widget<Text>(about).maxLines, 3);
    final shut = tester.getSize(about).height;

    await tester.tap(about);
    await tester.pumpAndSettle();
    expect(tester.getSize(about).height, greaterThan(shut));

    await tester.tap(about);
    await tester.pumpAndSettle();
    expect(tester.getSize(about).height, shut);
  });

  testWidgets('a tap on a tile opens that title, over the page', (
    tester,
  ) async {
    await mount(tester, FakeCreditsProvider(people: [taika()]));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Our Flag Means Death'));
    // Not settled: a title still loading draws a spinner.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final details = tester.widget<MetaDetailsScreen>(
      find.byType(MetaDetailsScreen),
    );
    expect(details.id, 'tt200');
    expect(details.type, 'movie');
    expect(find.byType(PersonScreen, skipOffstage: false), findsOneWidget);
  });

  testWidgets('a long list arrives in parts: the page shows what it has, '
      'says more is coming, and fills in', (tester) async {
    final credits = FakeCreditsProvider(
      people: [taika(partial: true, directed: 1), taika(directed: 3)],
    );
    await mount(tester, credits);
    await tester.pump();

    expect(find.text('Directed 0'), findsOneWidget);
    expect(find.text('Directed 2'), findsNothing);
    expect(find.text(PersonScreen.fillingLine), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(credits.asked, hasLength(2));
    expect(find.text('Directed 2'), findsOneWidget);
    expect(find.text(PersonScreen.fillingLine), findsNothing);
  });

  testWidgets('says where the page came from, in TMDB\'s name', (tester) async {
    await mount(tester, FakeCreditsProvider(people: [taika()]));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Details and pictures from TMDB.'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Details and pictures from TMDB.'), findsOneWidget);
  });

  testWidgets('TMDB\'s logo is beside that line, and smaller than the line '
      'is long', (tester) async {
    await mount(tester, FakeCreditsProvider(people: [taika()]));
    await tester.pumpAndSettle();
    final line = find.text('Details and pictures from TMDB.');
    await tester.scrollUntilVisible(
      line,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    final logo = find.byType(TmdbLogo);
    expect(logo, findsOneWidget);
    final mark = tester.getRect(logo);
    final words = tester.getRect(line);
    // On the line's own row, before it, and a small mark: no taller than a
    // line of text and narrower than the words that name it.
    expect(mark.right, lessThanOrEqualTo(words.left));
    expect(mark.center.dy, closeTo(words.center.dy, words.height));
    expect(mark.height, lessThanOrEqualTo(16));
    expect(mark.width, lessThan(words.width));
  });

  testWidgets('a server that cannot be asked says so, and offers another '
      'try and a search for the name', (tester) async {
    final credits = FakeCreditsProvider(
      people: [const CreditsFailure('503'), taika()],
    );
    await mount(tester, credits);
    await tester.pumpAndSettle();

    expect(find.text('Their titles could not be loaded.'), findsOneWidget);
    expect(find.byType(PosterRows), findsNothing);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(credits.asked, hasLength(2));
    expect(find.text('Their titles could not be loaded.'), findsNothing);
    expect(find.text('Directed 0'), findsOneWidget);
  });

  testWidgets('the search it offers is for their name, over the page', (
    tester,
  ) async {
    final core = await mount(
      tester,
      FakeCreditsProvider(people: [const CreditsFailure('503')]),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Search for Taika Waititi'));
    // Not settled: a search still out draws a progress bar.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    expect(
      tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
      'Taika Waititi',
    );
    expect([
      for (final action in core.dispatched) action.action,
    ], anyElement(equals(CoreActions.loadSearch('Taika Waititi').action)));
  });

  testWidgets('somebody with nothing the app can open says so, and offers '
      'the search', (tester) async {
    await mount(
      tester,
      FakeCreditsProvider(
        people: [const Person(id: 55934, name: 'Taika Waititi', sections: [])],
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('None of their titles can be opened here.'),
      findsOneWidget,
    );
    expect(find.text('Search for Taika Waititi'), findsOneWidget);
    expect(find.text('Try again'), findsNothing);
  });

  group('on a television', () {
    testWidgets('the remote is put on the first poster when the titles '
        'arrive, and not again when more do', (tester) async {
      final credits = FakeCreditsProvider(
        people: [taika(partial: true, directed: 2), taika(directed: 6)],
      );
      await mount(tester, credits, onTv: true);
      await tester.pumpAndSettle();
      expect(focusedTileName(tester), 'Directed 0');

      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTileName(tester), 'Directed 1');

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Directed 5'), findsOneWidget);
      expect(focusedTileName(tester), 'Directed 1');
    });

    testWidgets('down and up go by row, back to the poster each row was '
        'left on, and a row holds at its ends', (tester) async {
      await mount(tester, FakeCreditsProvider(people: [taika()]), onTv: true);
      await tester.pumpAndSettle();

      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTileName(tester), 'Directed 2');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTileName(tester), 'Directed 2', reason: 'the row\'s end');

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(
        focusedTileName(tester),
        isIn(['Our Flag Means Death', 'An Undated Part']),
      );
      final landed = focusedTileName(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedTileName(tester), 'A Talk Show');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedTileName(tester), landed);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedTileName(tester), 'Directed 2');
    });

    testWidgets('the name is on the page, there being no bar to put it in, '
        'and the lines about them are whole', (tester) async {
      await mount(tester, FakeCreditsProvider(people: [taika()]), onTv: true);
      await tester.pumpAndSettle();

      expect(find.byType(AppBar), findsNothing);
      expect(find.text('Taika Waititi'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.textContaining('Taika Waititi is a filmmaker'))
            .maxLines,
        greaterThan(3),
      );
    });

    testWidgets('a failed page puts the remote on Try again', (tester) async {
      await mount(
        tester,
        FakeCreditsProvider(people: [const CreditsFailure('503')]),
        onTv: true,
      );
      await tester.pumpAndSettle();
      expect(focusedLabel(tester), 'Try again');
    });
  });

  group('a line under the names', () {
    Future<double> posterHeight(
      WidgetTester tester, {
      required bool details,
    }) async {
      useScreen(tester, const Size(600, 800));
      final item = MetaItemPreview({
        'id': 'tt1',
        'type': 'movie',
        'name': 'One',
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PosterRows(
              // Keyed by which it is, so the second mount is a new one.
              key: ValueKey(details),
              rows: [
                PosterRow(
                  title: 'Row',
                  items: [item],
                  details: details ? const {'tt1': 'Director'} : null,
                ),
              ],
              onOpen: (_) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Director'), details ? findsOneWidget : findsNothing);
      return tester.getSize(find.byType(PosterImage)).height;
    }

    testWidgets('is height the row gains, not height off the poster', (
      tester,
    ) async {
      final plain = await posterHeight(tester, details: false);
      final withLine = await posterHeight(tester, details: true);
      expect(withLine, plain);
    });
  });
}
