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
import 'package:xtremio/widgets/tv_ladder.dart';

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

/// The day the page is drawn on, in every test here.
DateTime today() => DateTime(2026, 12, 15);

/// Whether the remote is on the portrait: the stop over the rows.
bool onThePortrait() =>
    FocusManager.instance.primaryFocus?.context
        ?.findAncestorWidgetOfExactType<TvLadderRow>()
        ?.level ==
    PosterRows.aboveTheRows;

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
        title(199, 'Not Out Yet', role: 'A Pirate', year: 2028),
        title(200, 'Our Flag Means Death', role: 'Blackbeard', year: 2022),
        title(201, 'An Undated Part', role: 'Viago'),
      ],
    ),
    PersonSection(
      key: 'writing',
      label: 'Writer',
      titles: [title(250, 'Jojo Rabbit', role: 'Screenplay', year: 2019)],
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
                home: PersonScreen(
                  id: 55934,
                  name: 'Taika Waititi',
                  now: today,
                ),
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

    expect(headings(tester), ['Director', 'Actor', 'Writer', 'As themselves']);
    expect(find.text('Directed 0'), findsOneWidget);
    expect(find.text('Our Flag Means Death'), findsOneWidget);
  });

  testWidgets('a tile says when, and under that what they did where the '
      'heading has not said it', (tester) async {
    await mount(tester, FakeCreditsProvider(people: [taika()]));
    await tester.pumpAndSettle();

    // The year on a line of its own, and the part under it.
    expect(find.text('2022'), findsOneWidget);
    expect(find.text('Blackbeard'), findsOneWidget);
    expect(find.text('Screenplay'), findsOneWidget);
    expect(find.textContaining(' · Blackbeard'), findsNothing);
    final name = tester.getTopLeft(find.text('Our Flag Means Death')).dy;
    final year = tester.getTopLeft(find.text('2022')).dy;
    expect(year, greaterThan(name));
    expect(tester.getTopLeft(find.text('Blackbeard')).dy, greaterThan(year));
    // Whichever of the two there is.
    expect(find.text('Viago'), findsOneWidget);
    // Under "Director", the year alone: every tile there is one they
    // directed.
    expect(find.text('2020'), findsOneWidget);
    expect(find.text('Director'), findsOneWidget, reason: 'the heading');
  });

  testWidgets('a row where no tile says more than its heading keeps no '
      'empty line for it, and the rows that do are that much taller', (
    tester,
  ) async {
    await mount(tester, FakeCreditsProvider(people: [taika()]));
    await tester.pumpAndSettle();

    PosterTile tileOf(String name) => tester.widget<PosterTile>(
      find.ancestor(of: find.text(name), matching: find.byType(PosterTile)),
    );
    double rowHeight(String name) {
      final tile = find.ancestor(
        of: find.text(name),
        matching: find.byType(PosterTile),
      );
      return tester.getSize(tile).height;
    }

    // The directors' row: a year, and no room for a part.
    expect(tileOf('Directed 0').detail, '2020');
    expect(tileOf('Directed 0').noteLines, 0);
    // The actors' row: one line, on every tile, the one with no year too.
    final lines = tileOf('Our Flag Means Death').noteLines;
    expect(lines, greaterThan(0));
    expect(tileOf('An Undated Part').noteLines, lines);
    expect(tileOf('An Undated Part').detail, isNull);
    expect(tileOf('An Undated Part').detailLine, isTrue);
    expect(
      rowHeight('Our Flag Means Death') - rowHeight('Directed 0'),
      PosterTile.detailHeight * lines,
    );
    // And the posters are one size in both.
    Size posterOf(String name) => tester.getSize(
      find.descendant(
        of: find.ancestor(
          of: find.text(name),
          matching: find.byType(PosterTile),
        ),
        matching: find.byType(PosterImage),
      ),
    );
    expect(posterOf('Our Flag Means Death'), posterOf('Directed 0'));
  });

  testWidgets('a row leads with what is out, and what is still to come '
      'follows it', (tester) async {
    await mount(tester, FakeCreditsProvider(people: [taika()]));
    await tester.pumpAndSettle();

    // The answer lists the 2028 film first. On a day in 2026 it is not
    // what the row opens on.
    final acting = tester
        .widget<PosterRows>(find.byType(PosterRows))
        .rows
        .firstWhere((row) => row.title == 'Actor');
    expect(
      [for (final item in acting.items) item.name],
      ['Our Flag Means Death', 'Not Out Yet', 'An Undated Part'],
    );
    expect(
      tester.getTopLeft(find.text('Our Flag Means Death')).dx,
      lessThan(tester.getTopLeft(find.text('Not Out Yet')).dx),
    );
  });

  testWidgets('a poster that has not arrived has the title\'s name in its '
      'box', (tester) async {
    final arrives = Completer<Uint8List>();
    DiskCachedImage.debugFetch = (_) => arrives.future;
    addTearDown(() => DiskCachedImage.debugFetch = null);
    final person = Person(
      id: 55934,
      name: 'Taika Waititi',
      sections: [
        PersonSection(
          key: 'directing',
          label: 'Director',
          titles: const [
            PersonTitle(
              id: 'tt1',
              type: 'movie',
              name: 'Boy',
              poster: 'https://image.example/w342/boy.jpg',
            ),
          ],
        ),
      ],
    );
    await mount(tester, FakeCreditsProvider(people: [person]));
    await tester.pump();
    await tester.pump();

    // In the box, and under it as every tile has it.
    final inTheBox = find.descendant(
      of: find.byType(PosterImage),
      matching: find.text('Boy'),
    );
    expect(inTheBox, findsOneWidget);
    expect(find.text('Boy'), findsNWidgets(2));
  });

  testWidgets('only the posters near the screen are asked for, however '
      'many titles there are', (tester) async {
    final asked = <String>{};
    final never = Completer<Uint8List>();
    DiskCachedImage.debugFetch = (url) {
      asked.add('$url');
      return never.future;
    };
    addTearDown(() => DiskCachedImage.debugFetch = null);
    PersonSection section(String key, String label, int from) => PersonSection(
      key: key,
      label: label,
      titles: [
        for (var i = 0; i < 150; i++)
          PersonTitle(
            id: 'tt${from + i}',
            type: 'movie',
            name: 'Title ${from + i}',
            year: 2020,
            poster: 'https://image.example/w342/p${from + i}.jpg',
          ),
      ],
    );
    final person = Person(
      id: 55934,
      name: 'Taika Waititi',
      sections: [
        section('acting', 'Actor', 1000),
        section('directing', 'Director', 2000),
        section('writing', 'Writer', 3000),
        section('producing', 'Producer', 4000),
        section('other', 'Other work', 5000),
        section('self', 'As themselves', 6000),
        section('creating', 'Creator', 7000),
        section('more', 'More', 8000),
      ],
    );
    await mount(tester, FakeCreditsProvider(people: [person]));
    await tester.pump();
    await tester.pump();

    // 1,200 titles. What is asked for is the first of each row on or just
    // off the screen, so the first screenful waits behind nothing.
    expect(asked, isNotEmpty);
    expect(asked.length, lessThan(100));
    expect(asked, contains('https://image.example/w342/p1000.jpg'));
    // Not the far end of a row that is on the screen.
    expect(asked, isNot(contains('https://image.example/w342/p1149.jpg')));
  });

  testWidgets('says who they are above the rows: when they were born and '
      'where, and a few lines that a tap opens', (tester) async {
    await mount(tester, FakeCreditsProvider(people: [taika()]));
    await tester.pumpAndSettle();

    expect(find.text('Born 1975 · Wellington, New Zealand'), findsOneWidget);
    final about = find.textContaining('Taika Waititi is a filmmaker');
    final shut = tester.getSize(about).height;
    // Shut, it ends on a whole word and the mark that it goes on, and
    // what opens it is written under it.
    final shown = tester.widget<Text>(about).data!;
    expect(shown, endsWith(' …'));
    final kept = shown.substring(0, shown.length - 2);
    final whole = taika().biography!;
    expect(whole, startsWith(kept));
    expect(whole[kept.length], ' ', reason: 'cut inside a word: "$kept"');
    expect(kept, isNot(endsWith(' ')));
    expect(tester.widget<Text>(about).maxLines, 5);
    expect(find.text('More'), findsOneWidget);
    expect(find.text('Less'), findsNothing);

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(tester.getSize(about).height, greaterThan(shut));
    expect(tester.widget<Text>(about).data, taika().biographyShown);
    expect(find.text('Less'), findsOneWidget);
    expect(find.text('More'), findsNothing);

    await tester.tap(find.text('Less'));
    await tester.pumpAndSettle();
    expect(tester.getSize(about).height, shut);
    expect(find.text('More'), findsOneWidget);
  });

  testWidgets('lines that fill their last line give up a whole word to '
      'the mark that they go on, not letters', (tester) async {
    // Two of these to a line with no room left over, so the mark does not
    // fit after the last word the lines hold.
    const word = 'Extraordinariness';
    final long = Person(
      id: 55934,
      name: 'Taika Waititi',
      biography: List.filled(30, word).join(' '),
      sections: taika().sections,
    );
    await mount(tester, FakeCreditsProvider(people: [long]));
    await tester.pumpAndSettle();

    final shown = tester.widget<Text>(find.textContaining(word)).data!;
    expect(shown, endsWith(' …'));
    final kept = shown.substring(0, shown.length - 2).split(' ');
    expect(kept, everyElement(word), reason: shown);
    // And as many of them as there is room for.
    expect(kept, hasLength(9));
    expect(find.text('More'), findsOneWidget);
  });

  testWidgets('lines that fit whole have nothing under them to open', (
    tester,
  ) async {
    final brief = Person(
      id: 55934,
      name: 'Taika Waititi',
      biography: 'A filmmaker from New Zealand.',
      sections: taika().sections,
    );
    await mount(tester, FakeCreditsProvider(people: [brief]));
    await tester.pumpAndSettle();

    expect(find.text('A filmmaker from New Zealand.'), findsOneWidget);
    expect(find.text('More'), findsNothing);
    expect(find.text('Less'), findsNothing);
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
    testWidgets('the page opens with the remote on the portrait, and the '
        'name, the dates and the portrait whole on the screen', (tester) async {
      await mount(tester, FakeCreditsProvider(people: [taika()]), onTv: true);
      await tester.pumpAndSettle();

      expect(onThePortrait(), isTrue);
      expect(pageScrollOffset(tester), 0);
      final screen = Offset.zero & tester.view.physicalSize / 2;
      for (final part in [
        find.text('Taika Waititi'),
        find.text('Born 1975 · Wellington, New Zealand'),
        find.textContaining('Taika Waititi is a filmmaker'),
        find.ancestor(
          of: find.byIcon(Icons.person_outline),
          matching: find.byType(PosterImage),
        ),
      ]) {
        final at = tester.getRect(part);
        expect(screen.contains(at.topLeft), isTrue, reason: '$part');
        expect(screen.contains(at.bottomRight), isTrue, reason: '$part');
      }
    });

    testWidgets('down from the portrait is the first poster of the first '
        'row, and up from there is the portrait, with the header back whole', (
      tester,
    ) async {
      // Enough rows that standing on the first one scrolls the page.
      await mount(tester, FakeCreditsProvider(people: [taika()]), onTv: true);
      await tester.pumpAndSettle();

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedTileName(tester), 'Directed 0');
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedTileName(tester), 'Our Flag Means Death');
      expect(pageScrollOffset(tester), greaterThan(0));

      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedTileName(tester), 'Directed 0');
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(onThePortrait(), isTrue);
      expect(pageScrollOffset(tester), 0);
      expect(tester.getRect(find.text('Taika Waititi')).top, greaterThan(0));

      // Up again has nowhere to go, and stays.
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(onThePortrait(), isTrue);
    });

    testWidgets('select on the portrait goes on to the titles, there being '
        'nothing else for it to do', (tester) async {
      await mount(tester, FakeCreditsProvider(people: [taika()]), onTv: true);
      await tester.pumpAndSettle();
      expect(onThePortrait(), isTrue);

      await press(tester, LogicalKeyboardKey.select);
      expect(focusedTileName(tester), 'Directed 0');
    });

    testWidgets('titles that arrive later do not move the remote', (
      tester,
    ) async {
      final credits = FakeCreditsProvider(
        people: [taika(partial: true, directed: 2), taika(directed: 6)],
      );
      await mount(tester, credits, onTv: true);
      await tester.pumpAndSettle();
      expect(onThePortrait(), isTrue);

      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTileName(tester), 'Directed 1');

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.text('Directed 5'), findsOneWidget);
      expect(focusedTileName(tester), 'Directed 1');
    });

    testWidgets('titles that arrive while the remote is on the portrait '
        'leave it there', (tester) async {
      final credits = FakeCreditsProvider(
        people: [taika(partial: true, directed: 2), taika(directed: 6)],
      );
      await mount(tester, credits, onTv: true);
      await tester.pumpAndSettle();
      expect(onThePortrait(), isTrue);

      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(credits.asked, hasLength(2));
      expect(onThePortrait(), isTrue);
      expect(pageScrollOffset(tester), 0);
    });

    testWidgets('while the page is on its way it says whose it is', (
      tester,
    ) async {
      final answer = Completer<Person>();
      await mount(tester, FakeCreditsProvider(people: [answer]), onTv: true);

      expect(find.byType(AppBar), findsNothing);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Taika Waititi'), findsOneWidget);
      final waiting = tester.getTopLeft(find.text('Taika Waititi'));

      answer.complete(taika());
      await tester.pumpAndSettle();
      // Where the header then draws it: the name does not jump.
      expect(tester.getTopLeft(find.text('Taika Waititi')), waiting);
    });

    testWidgets('somebody with nothing to open: the remote is on the search '
        'the page offers', (tester) async {
      await mount(
        tester,
        FakeCreditsProvider(
          people: [
            const Person(id: 55934, name: 'Taika Waititi', sections: []),
          ],
        ),
        onTv: true,
      );
      await tester.pumpAndSettle();
      expect(focusedLabel(tester), 'Search for Taika Waititi');
    });

    testWidgets('down and up go by row, back to the poster each row was '
        'left on, and a row holds at its ends', (tester) async {
      await mount(tester, FakeCreditsProvider(people: [taika()]), onTv: true);
      await tester.pumpAndSettle();

      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTileName(tester), 'Directed 2');
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedTileName(tester), 'Directed 2', reason: 'the row\'s end');

      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(
        focusedTileName(tester),
        isIn(['Our Flag Means Death', 'Not Out Yet', 'An Undated Part']),
      );
      final landed = focusedTileName(tester);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedTileName(tester), 'Jojo Rabbit');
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
