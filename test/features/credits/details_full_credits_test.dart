import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/credits/credits.dart';
import 'package:xtremio/features/credits/person_screen.dart';
import 'package:xtremio/features/credits/title_credits.dart';
import 'package:xtremio/features/credits/xtremio_credits.dart';
import 'package:xtremio/features/details/credits_row.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/similar_row.dart';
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
import '../../support/stream_groups.dart';
import '../../support/tv.dart';

/// The whole cast and crew on the details screen: asked for when the
/// viewer opens the list, drawn with faces, and never worse than the names
/// the title carries.
///
/// What the title's own names are is `credits_test.dart`. The section and
/// the rung with only those are `details_credits_section_test.dart` and
/// `tv/details_credits_test.dart`.
const movieId = 'tt0063350';

/// Breaking Bad, whose own names are three of its cast and a writer.
const seriesId = 'tt0903747';

/// What the server lists for the series: who created it first, as a
/// series' list is drawn, then the cast the title names, with who each is.
final seriesFull = [
  const Credit(
    name: 'Vince Gilligan',
    role: CreditRole.creator,
    query: 'Vince Gilligan',
    id: '66633',
    job: 'Creator',
  ),
  actor('Bryan Cranston', 'Walter White', 17419),
  actor('Aaron Paul', 'Jesse Pinkman', 84497),
  actor('Anna Gunn', 'Skyler White', 134531),
];

Credit actor(String name, String character, int id, {String? photo}) => Credit(
  name: name,
  role: CreditRole.cast,
  query: name,
  id: '$id',
  character: character,
  photo: photo,
);

/// What the server lists for the film: more people than the title names,
/// with who each is.
final full = [
  actor('Duane Jones', 'Ben', 101, photo: 'https://image.example/w185/a.jpg'),
  actor("Judith O'Dea", 'Barbra', 102),
  actor('Karl Hardman', 'Harry', 103),
  actor('Marilyn Eastman', 'Helen', 104),
  const Credit(
    name: 'George A. Romero',
    role: CreditRole.director,
    query: 'George A. Romero',
    id: '200',
    job: 'Director',
  ),
  const Credit(
    name: 'Somebody Unlisted',
    role: CreditRole.crew,
    query: 'Somebody Unlisted',
    job: 'Original Music Composer',
  ),
];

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

void main() {
  Future<FakeCoreClient> mount(
    WidgetTester tester,
    FakeCreditsProvider credits, {
    bool onTv = false,
    bool series = false,
    DetailsVisit? visit,
  }) async {
    // Taller than a television's 720, so the ladder's last rung is built.
    useScreen(tester, onTv ? const Size(1280, 900) : const Size(600, 1600));
    final prefs = AppPrefs(client: FakePrefsClient());
    addTearDown(prefs.dispose);
    await prefs.load();
    if (visit != null) {
      await prefs.setDetailsVisits(DetailsVisitMemory.empty.withVisit(visit));
    }
    final core = FakeCoreClient(
      state: {
        CoreField.metaDetails: series
            ? loadSeriesMetaDetailsFixture()
            : onTv
            ? film()
            : loadMetaDetailsFixture(),
        // Unloaded, as it is until something is searched for.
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
              // Nothing like it, at once: no row and no spinner.
              askFor: (_) =>
                  ({required String type, required String id}) async =>
                      const <SimilarTitle>[],
              child: MaterialApp(
                home: series
                    ? const MetaDetailsScreen(type: 'series', id: seriesId)
                    : const MetaDetailsScreen(type: 'movie', id: movieId),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpWidget(
      onTv ? DeviceScope(profile: tv, child: screen) : screen,
    );
    await tester.pumpAndSettle();
    return core;
  }

  /// Walks a television's remote down to the rung's header.
  Future<void> stepDownToTheRung(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
      if (focusedLabel(tester) == kCastAndCrewLabel) return;
    }
    fail('never reached it; the remote is on ${focusedLabel(tester)}');
  }

  /// Walks the remote along the row until it is on [name].
  Future<void> stepRightTo(WidgetTester tester, String name) async {
    for (var i = 0; i < 12; i++) {
      if (focusedLabel(tester) == name) return;
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    fail('never reached $name; the remote is on ${focusedLabel(tester)}');
  }

  /// The names on the row's cards, left to right.
  List<String> namesInTheRow(WidgetTester tester) => [
    for (final credit
        in tester.widget<CreditsRow>(find.byType(CreditsRow)).credits)
      credit.name,
  ];

  group('on a phone', () {
    testWidgets('the server is asked when the section is opened, not when '
        'the title is, and once', (tester) async {
      final credits = FakeCreditsProvider(answer: full);
      await mount(tester, credits);
      expect(credits.asked, isEmpty);
      expect(find.text('5 people'), findsOneWidget);

      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();
      expect(credits.asked, ['credits/movie/$movieId']);

      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();
      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();
      expect(credits.asked, hasLength(1));
    });

    testWidgets('the title\'s own names are there at once, and the whole '
        'list takes their place when it lands', (tester) async {
      final answer = Completer<List<Credit>>();
      await mount(tester, FakeCreditsProvider(answer: answer));
      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();

      expect(find.text('Duane Jones'), findsOneWidget);
      expect(find.text('Cast'), findsNWidgets(3));
      expect(find.text('Ben'), findsNothing);

      answer.complete(full);
      await tester.pumpAndSettle();

      expect(find.text('Duane Jones'), findsOneWidget);
      expect(find.text('Ben'), findsOneWidget);
      expect(find.text('Cast'), findsNothing);
      expect(find.text('Marilyn Eastman'), findsOneWidget);
      expect(find.text('Original Music Composer'), findsOneWidget);
      // The count is of the list that is shown.
      expect(find.text('6 people'), findsOneWidget);
      // A reader hears who somebody plays with their name.
      expect(find.bySemanticsLabel('Duane Jones. Ben'), findsOneWidget);
    });

    testWidgets('a server that fails leaves the title\'s own names', (
      tester,
    ) async {
      await mount(
        tester,
        FakeCreditsProvider(answer: const CreditsFailure('503')),
      );
      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();

      expect(find.text('Duane Jones'), findsOneWidget);
      expect(find.text('Cast'), findsNWidgets(3));
      expect(find.text('5 people'), findsOneWidget);
    });

    testWidgets('who made the film leads the row, before the list is '
        'asked for and after: the director, the writers, then the cast as '
        'billed, then the rest', (tester) async {
      final answer = Completer<List<Credit>>();
      await mount(tester, FakeCreditsProvider(answer: answer));
      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();

      // The title's own names, which it lists cast first.
      expect(namesInTheRow(tester), [
        'George A. Romero',
        'John A. Russo',
        'George A. Romero',
        'Duane Jones',
        "Judith O'Dea",
        'Karl Hardman',
      ]);
      expect(
        tester.getTopLeft(find.text('George A. Romero').first).dx,
        lessThan(tester.getTopLeft(find.text('Duane Jones')).dx),
      );

      // The server's, which lists four actors before the director.
      answer.complete(full);
      await tester.pumpAndSettle();
      expect(namesInTheRow(tester), [
        'George A. Romero',
        'Duane Jones',
        "Judith O'Dea",
        'Karl Hardman',
        'Marilyn Eastman',
        'Somebody Unlisted',
      ]);
    });

    testWidgets('nothing under the row moves when the list lands, faces '
        'and two lines of words and all', (tester) async {
      final answer = Completer<List<Credit>>();
      await mount(tester, FakeCreditsProvider(answer: answer));
      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();
      final before = tester.getRect(find.byType(CreditsRow));
      // A face's box on every card already, with nothing in it yet.
      expect(find.byType(PosterImage), findsWidgets);

      // Everybody with two lines of name and two of who they play.
      answer.complete([
        for (var i = 0; i < 6; i++)
          actor(
            'Somebody With A Name That Takes Two Lines $i',
            'A Part With A Name That Takes Two Lines As Well $i',
            300 + i,
            photo: 'https://image.example/w185/$i.jpg',
          ),
      ]);
      await tester.pumpAndSettle();
      expect(find.textContaining('Somebody With A Name'), findsWidgets);
      expect(tester.getRect(find.byType(CreditsRow)), before);
    });

    testWidgets('a server that failed is asked again when the section is '
        'next opened, and not before', (tester) async {
      final credits = FakeCreditsProvider(answer: const CreditsFailure('503'));
      await mount(tester, credits);
      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();
      expect(credits.asked, hasLength(1));
      expect(find.text('Ben'), findsNothing);

      // Shut. Nothing is asked for a list nobody is looking at.
      credits.answer = full;
      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();
      expect(credits.asked, hasLength(1));

      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();
      expect(credits.asked, hasLength(2));
      expect(find.text('Ben'), findsOneWidget);
    });

    testWidgets('a tap on somebody the list knows opens their page, over '
        'the title', (tester) async {
      await mount(tester, FakeCreditsProvider(answer: full));
      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(
        find.text("Judith O'Dea"),
        find.byType(CreditsRow),
        const Offset(-200, 0),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text("Judith O'Dea"));
      await tester.pumpAndSettle();

      final page = tester.widget<PersonScreen>(find.byType(PersonScreen));
      expect(page.id, 102);
      expect(page.name, "Judith O'Dea");
      expect(find.byType(SearchScreen), findsNothing);
      // Pushed, so the title is still under it to go back to.
      expect(
        find.byType(MetaDetailsScreen, skipOffstage: false),
        findsOneWidget,
      );
    });

    testWidgets('a tap on somebody the list cannot place searches for '
        'their name, as every name did before', (tester) async {
      await mount(tester, FakeCreditsProvider(answer: full));
      await tester.tap(find.text(kCastAndCrewLabel));
      await tester.pumpAndSettle();

      await tester.dragUntilVisible(
        find.text('Somebody Unlisted'),
        find.byType(CreditsRow),
        const Offset(-200, 0),
      );
      await tester.tap(find.text('Somebody Unlisted'));
      // Not settled: a search still out draws a progress bar.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      expect(
        tester.widget<SearchScreen>(find.byType(SearchScreen)).query,
        'Somebody Unlisted',
      );
      expect(find.byType(PersonScreen), findsNothing);
    });
  });

  group('on a television', () {
    testWidgets('the server is asked when the rung is opened, not when the '
        'title is', (tester) async {
      final credits = FakeCreditsProvider(answer: full);
      await mount(tester, credits, onTv: true);
      expect(credits.asked, isEmpty);
      expect(rungCalled(tester, kCastAndCrewLabel).summary, '5 people');

      await stepDownToTheRung(tester);
      expect(credits.asked, isEmpty, reason: 'standing on it is not opening');
      await press(tester, LogicalKeyboardKey.select);

      expect(credits.asked, ['credits/movie/$movieId']);
      expect(rungCalled(tester, kCastAndCrewLabel).summary, '6 people');
      expect(find.text('Ben'), findsOneWidget);
    });

    testWidgets('the list landing under the remote leaves it on the card '
        'it was on', (tester) async {
      final answer = Completer<List<Credit>>();
      await mount(tester, FakeCreditsProvider(answer: answer), onTv: true);
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);
      // The fifth of the title's own names, behind who made the film.
      await stepRightTo(tester, "Judith O'Dea");
      expect(namesInTheRow(tester).indexOf("Judith O'Dea"), 4);

      answer.complete(full);
      await tester.pumpAndSettle();

      // The third of the server's list, and still where the remote is.
      expect(namesInTheRow(tester).indexOf("Judith O'Dea"), 2);
      expect(focusedLabel(tester), "Judith O'Dea");
      expect(find.text('Barbra'), findsOneWidget);
    });

    testWidgets('a press down made before the opened rung is drawn lands '
        'on its first card', (tester) async {
      await mount(tester, FakeCreditsProvider(answer: full), onTv: true);
      await stepDownToTheRung(tester);

      // Select and down in one motion: no frame between them, so the row
      // of names is not there yet when down is pressed.
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      expect(find.byType(CreditsRow), findsNothing);
      await tester.pumpAndSettle();

      expect(rungCalled(tester, kCastAndCrewLabel).open, isTrue);
      expect(focusedLabel(tester), namesInTheRow(tester).first);
      expect(focusedLabel(tester), 'George A. Romero');
    });

    testWidgets('and the same press with the list landing in that frame '
        'too', (tester) async {
      final answer = Completer<List<Credit>>();
      await mount(tester, FakeCreditsProvider(answer: answer), onTv: true);
      await stepDownToTheRung(tester);

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      answer.complete([actor('Somebody First', 'A Part', 900), ...full]);
      await tester.pumpAndSettle();

      // Who made the film still leads the whole list.
      expect(namesInTheRow(tester).first, 'George A. Romero');
      expect(focusedLabel(tester), 'George A. Romero');
    });

    testWidgets('a press down made after the list has landed lands on its '
        'first card, not on the first of the title\'s own names', (
      tester,
    ) async {
      await mount(
        tester,
        FakeCreditsProvider(
          answer: [
            // Two directors the title does not name, ahead of the one it
            // does: the title's own first card is third in the list.
            for (var i = 0; i < 2; i++)
              Credit(
                name: 'Director $i',
                role: CreditRole.director,
                query: 'Director $i',
                id: '${500 + i}',
                job: 'Director',
              ),
            ...full,
          ],
        ),
        onTv: true,
      );
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      expect(namesInTheRow(tester).first, 'Director 0');

      await press(tester, LogicalKeyboardKey.arrowDown);

      expect(focusedLabel(tester), 'Director 0');
      // And the walk along the row is the drawn order.
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedLabel(tester), 'Director 1');
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), 'Director 1');
    });

    testWidgets('a press down on a header nobody has just pressed select '
        'on is answered at once', (tester) async {
      await mount(tester, FakeCreditsProvider(answer: full), onTv: true);
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      // No frame: the row was there to take it.
      expect(
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<CreditsRow>(),
        isNotNull,
      );
    });

    testWidgets('a sideways press on the rung\'s header stays on the '
        'header', (tester) async {
      await mount(tester, FakeCreditsProvider(answer: full), onTv: true);
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);

      // The header is as wide as the panel, so the nearest stop to its
      // right was a card in the middle of the row under it.
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedLabel(tester), kCastAndCrewLabel);
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focusedLabel(tester), kCastAndCrewLabel);
    });

    testWidgets('a list without the card the remote is on leaves the '
        'remote in the row, on the card that took its place', (tester) async {
      final answer = Completer<List<Credit>>();
      await mount(tester, FakeCreditsProvider(answer: answer), onTv: true);
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);
      // The title names him a writer, and the list does not have him.
      await stepRightTo(tester, 'John A. Russo');
      final place = namesInTheRow(tester).indexOf('John A. Russo');

      answer.complete(full);
      await tester.pumpAndSettle();

      expect(namesInTheRow(tester), isNot(contains('John A. Russo')));
      expect(focusedLabel(tester), namesInTheRow(tester)[place]);
      expect(focusedTileName(tester), isNotNull);

      // And the remote still walks from there.
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedLabel(tester), namesInTheRow(tester)[place + 1]);
    });

    testWidgets('and so does one whose row the title\'s own names had '
        'already changed', (tester) async {
      final answer = Completer<List<Credit>>();
      final core = await mount(
        tester,
        FakeCreditsProvider(answer: answer),
        onTv: true,
      );
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);

      // The title comes again naming a director ahead of the one it named.
      final again = film();
      final meta =
          ((again['metaItems'] as List<dynamic>).first['content']
                  as Map<String, dynamic>)['content']
              as Map<String, dynamic>;
      (meta['links'] as List<dynamic>).insert(0, {
        'name': 'Somebody New',
        'category': 'Directors',
        'url': 'stremio:///search?search=Somebody%20New',
      });
      core.setState(CoreField.metaDetails, again);
      await tester.pumpAndSettle();
      expect(namesInTheRow(tester).first, 'Somebody New');

      await stepRightTo(tester, 'John A. Russo');
      final place = namesInTheRow(tester).indexOf('John A. Russo');
      answer.complete(full);
      await tester.pumpAndSettle();

      expect(namesInTheRow(tester), isNot(contains('John A. Russo')));
      expect(focusedTileName(tester), isNotNull);
      expect(focusedLabel(tester), namesInTheRow(tester)[place]);
    });

    testWidgets('a card the list moves far along the row takes the row '
        'with it, so the remote is not left off the screen', (tester) async {
      final answer = Completer<List<Credit>>();
      await mount(tester, FakeCreditsProvider(answer: answer), onTv: true);
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await stepRightTo(tester, "Judith O'Dea");

      // Thirty directors nobody had heard of, ahead of her.
      answer.complete([
        for (var i = 0; i < 30; i++)
          Credit(
            name: 'Director $i',
            role: CreditRole.director,
            query: 'Director $i',
            id: '${500 + i}',
            job: 'Director',
          ),
        ...full,
      ]);
      await tester.pumpAndSettle();

      expect(focusedLabel(tester), "Judith O'Dea");
      final card = tester.getRect(find.text("Judith O'Dea"));
      final screen = Offset.zero & const Size(1280, 900);
      expect(screen.contains(card.topLeft), isTrue, reason: '$card');
      expect(screen.contains(card.bottomRight), isTrue, reason: '$card');
    });

    testWidgets('nothing under the row moves when the list lands', (
      tester,
    ) async {
      final answer = Completer<List<Credit>>();
      await mount(tester, FakeCreditsProvider(answer: answer), onTv: true);
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      final before = tester.getSize(find.byType(CreditsRow));

      answer.complete([
        for (var i = 0; i < 6; i++)
          actor(
            'Somebody With A Name That Takes Two Lines $i',
            'A Part With A Name That Takes Two Lines As Well $i',
            300 + i,
            photo: 'https://image.example/w185/$i.jpg',
          ),
      ]);
      await tester.pumpAndSettle();
      expect(find.textContaining('Somebody With A Name'), findsWidgets);
      expect(tester.getSize(find.byType(CreditsRow)), before);
    });

    testWidgets('a server that failed is asked again when the rung is next '
        'opened, and by nothing else', (tester) async {
      final credits = FakeCreditsProvider(answer: const CreditsFailure('503'));
      final core = await mount(tester, credits, onTv: true);
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      expect(credits.asked, hasLength(1));

      // The screen is built again with the rung still open, as it is
      // whenever an addon answers: that is not an opening.
      credits.answer = full;
      core.setState(CoreField.metaDetails, film());
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedLabel(tester), kCastAndCrewLabel);
      expect(rungCalled(tester, kCastAndCrewLabel).open, isTrue);
      expect(credits.asked, hasLength(1));

      // Shut and opened.
      await press(tester, LogicalKeyboardKey.select);
      expect(rungCalled(tester, kCastAndCrewLabel).open, isFalse);
      expect(credits.asked, hasLength(1));
      await press(tester, LogicalKeyboardKey.select);
      expect(rungCalled(tester, kCastAndCrewLabel).open, isTrue);
      expect(credits.asked, hasLength(2));
      expect(find.text('Ben'), findsOneWidget);
    });

    testWidgets('select on a name opens that person, and Back returns to '
        'the name', (tester) async {
      await mount(tester, FakeCreditsProvider(answer: full), onTv: true);
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await stepRightTo(tester, "Judith O'Dea");

      await press(tester, LogicalKeyboardKey.select);
      expect(tester.widget<PersonScreen>(find.byType(PersonScreen)).id, 102);

      await systemBack(tester);

      expect(find.byType(PersonScreen), findsNothing);
      expect(rungCalled(tester, kCastAndCrewLabel).open, isTrue);
      expect(focusedLabel(tester), "Judith O'Dea");
    });
  });

  group('on a television, a row the remote has entered and not walked', () {
    /// How far the row of names is scrolled along.
    double rowScroll(WidgetTester tester) => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(CreditsRow),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position
        .pixels;

    /// Opens the rung and presses down into it before anything has landed.
    Future<Completer<List<Credit>>> enterBeforeTheList(
      WidgetTester tester, {
      bool series = true,
    }) async {
      final answer = Completer<List<Credit>>();
      await mount(
        tester,
        FakeCreditsProvider(answer: answer),
        onTv: true,
        series: series,
      );
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);
      return answer;
    }

    testWidgets('a series: the list landing with its creator first moves '
        'the remote to the creator, the row at its start', (tester) async {
      final answer = await enterBeforeTheList(tester);
      // The series' own names: its cast first.
      expect(namesInTheRow(tester).first, 'Bryan Cranston');
      expect(focusedLabel(tester), 'Bryan Cranston');

      answer.complete(seriesFull);
      await tester.pumpAndSettle();

      expect(namesInTheRow(tester).first, 'Vince Gilligan');
      expect(focusedLabel(tester), 'Vince Gilligan');
      expect(rowScroll(tester), 0);
    });

    testWidgets('a series: down after the list has landed is on the '
        'creator', (tester) async {
      await mount(
        tester,
        FakeCreditsProvider(answer: seriesFull),
        onTv: true,
        series: true,
      );
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);

      expect(focusedLabel(tester), 'Vince Gilligan');
    });

    testWidgets('a series walked along, even back to where it started, '
        'keeps the person the remote is on', (tester) async {
      final answer = await enterBeforeTheList(tester);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedLabel(tester), 'Aaron Paul');
      await press(tester, LogicalKeyboardKey.arrowLeft);
      expect(focusedLabel(tester), 'Bryan Cranston');

      answer.complete(seriesFull);
      await tester.pumpAndSettle();

      expect(namesInTheRow(tester).indexOf('Bryan Cranston'), 1);
      expect(focusedLabel(tester), 'Bryan Cranston');
    });

    testWidgets('a series left before the list lands is entered again on '
        'the creator', (tester) async {
      final answer = await enterBeforeTheList(tester);
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedLabel(tester), kCastAndCrewLabel);

      answer.complete(seriesFull);
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);

      expect(focusedLabel(tester), 'Vince Gilligan');
    });

    testWidgets('a series left after the list landed under the remote is '
        'entered again on the creator, not on the actor now second', (
      tester,
    ) async {
      final answer = await enterBeforeTheList(tester);
      answer.complete(seriesFull);
      await tester.pumpAndSettle();

      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(focusedLabel(tester), kCastAndCrewLabel);
      await press(tester, LogicalKeyboardKey.arrowDown);

      expect(focusedLabel(tester), 'Vince Gilligan');
    });

    testWidgets('select pressed before the list lands and released after '
        'opens the person it went down on', (tester) async {
      final answer = await enterBeforeTheList(tester);
      expect(focusedLabel(tester), 'Bryan Cranston');

      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      answer.complete(seriesFull);
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();

      expect(tester.widget<PersonScreen>(find.byType(PersonScreen)).id, 17419);
    });

    /// The film again, naming a director ahead of the ones it named.
    Map<String, dynamic> filmNamingSomebodyNew() {
      final again = film();
      final meta =
          ((again['metaItems'] as List<dynamic>).first['content']
                  as Map<String, dynamic>)['content']
              as Map<String, dynamic>;
      (meta['links'] as List<dynamic>).insert(0, {
        'name': 'Somebody New',
        'category': 'Directors',
        'url': 'stremio:///search?search=Somebody%20New',
      });
      return again;
    }

    Credit director(String name, int id) => Credit(
      name: name,
      role: CreditRole.director,
      query: name,
      id: '$id',
      job: 'Director',
    );

    /// The list, with somebody else first and the new director further on.
    List<Credit> listLedBySomebodyElse() => [
      director('Somebody Else', 600),
      ...full,
      director('Somebody New', 601),
    ];

    testWidgets('a row left and entered again, on a first card that changed '
        'meanwhile, has not been walked', (tester) async {
      final answer = Completer<List<Credit>>();
      final core = await mount(
        tester,
        FakeCreditsProvider(answer: answer),
        onTv: true,
      );
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);
      await press(tester, LogicalKeyboardKey.arrowUp);
      core.setState(CoreField.metaDetails, filmNamingSomebodyNew());
      await tester.pumpAndSettle();
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), 'Somebody New');

      answer.complete(listLedBySomebodyElse());
      await tester.pumpAndSettle();

      expect(focusedLabel(tester), 'Somebody Else');
    });

    testWidgets('the remote the row moved to its first card itself is '
        'still on the first card when the next list lands', (tester) async {
      final answer = Completer<List<Credit>>();
      final core = await mount(
        tester,
        FakeCreditsProvider(answer: answer),
        onTv: true,
      );
      await stepDownToTheRung(tester);
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), 'George A. Romero');

      // The title comes again naming a director ahead of him: the first
      // card is that director now, and the remote goes with it.
      core.setState(CoreField.metaDetails, filmNamingSomebodyNew());
      await tester.pumpAndSettle();
      expect(focusedLabel(tester), 'Somebody New');

      // And the list, with somebody else first and him further along.
      answer.complete(listLedBySomebodyElse());
      await tester.pumpAndSettle();

      expect(namesInTheRow(tester).first, 'Somebody Else');
      expect(namesInTheRow(tester), contains('Somebody New'));
      expect(focusedLabel(tester), 'Somebody Else');
    });

    testWidgets('a visit that puts the remote back on a card further along '
        'keeps it on that person when the list lands', (tester) async {
      final answer = Completer<List<Credit>>();
      await mount(
        tester,
        FakeCreditsProvider(answer: answer),
        onTv: true,
        series: true,
        visit: DetailsVisit(
          meta: seriesId,
          at: DateTime.utc(2026, 9, 1),
          remote: const DetailsRemote(
            row: 'credits',
            index: 2,
            rung: 'castAndCrew',
          ),
        ),
      );
      expect(focusedLabel(tester), 'Anna Gunn');

      answer.complete(seriesFull);
      await tester.pumpAndSettle();

      expect(namesInTheRow(tester).indexOf('Anna Gunn'), 3);
      expect(focusedLabel(tester), 'Anna Gunn');
    });

    testWidgets('a row walked, shut and opened again lands on the person '
        'left, and stays there when the list lands', (tester) async {
      final answer = await enterBeforeTheList(tester);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(focusedLabel(tester), 'Aaron Paul');
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.byType(CreditsRow), findsNothing, reason: 'shut');
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(focusedLabel(tester), 'Aaron Paul');

      answer.complete(seriesFull);
      await tester.pumpAndSettle();

      expect(focusedLabel(tester), 'Aaron Paul');
    });

    testWidgets('Back from the page of the person on the first card is to '
        'that person, the list having landed meanwhile or after', (
      tester,
    ) async {
      final answer = await enterBeforeTheList(tester);
      expect(focusedLabel(tester), 'Bryan Cranston');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SearchScreen), findsOneWidget, reason: 'no id yet');

      // The list lands while their page is up.
      answer.complete(seriesFull);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await systemBack(tester);
      await tester.pumpAndSettle();

      expect(namesInTheRow(tester).indexOf('Bryan Cranston'), 1);
      expect(focusedLabel(tester), 'Bryan Cranston');
    });

    testWidgets('Back from the page of the person on the first card before '
        'the list lands is to that person, and stays when it lands', (
      tester,
    ) async {
      final answer = await enterBeforeTheList(tester);
      expect(focusedLabel(tester), 'Bryan Cranston');
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(find.byType(SearchScreen), findsOneWidget, reason: 'no id yet');
      await systemBack(tester);
      await tester.pumpAndSettle();
      expect(focusedLabel(tester), 'Bryan Cranston');

      answer.complete(seriesFull);
      await tester.pumpAndSettle();

      expect(focusedLabel(tester), 'Bryan Cranston');
    });

    testWidgets('a film: the list landing with who made it first leaves '
        'the remote on them, the first card', (tester) async {
      final answer = await enterBeforeTheList(tester, series: false);
      expect(focusedLabel(tester), 'George A. Romero');

      answer.complete(full);
      await tester.pumpAndSettle();

      expect(namesInTheRow(tester).first, 'George A. Romero');
      expect(focusedLabel(tester), 'George A. Romero');
      expect(rowScroll(tester), 0);
    });
  });

  group('the row', () {
    /// Forty people with a face each, in a row on a narrow screen.
    final crowd = [
      for (var i = 0; i < 40; i++)
        actor('Actor $i', 'Part $i', i + 1, photo: 'https://i.example/$i.jpg'),
    ];

    Future<void> mountRow(WidgetTester tester, List<Credit> credits) async {
      useScreen(tester, const Size(600, 400));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CreditsRow(credits: credits, onOpen: (_) {}),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    String? faceOf(WidgetTester tester, String name) => tester
        .widget<PosterImage>(
          find.descendant(
            of: find
                .ancestor(
                  of: find.text(name, skipOffstage: false),
                  matching: find.byType(Row),
                )
                .first,
            matching: find.byType(PosterImage, skipOffstage: false),
          ),
        )
        .url;

    testWidgets('a list with faces draws one on every card, and the names '
        'a title carries are drawn without', (tester) async {
      await mountRow(tester, full);
      // Every card, the two with no picture among them: a row is one
      // shape of thing.
      expect(find.byType(PosterImage), findsNWidgets(full.length));
      expect(
        tester.getSize(find.byType(PosterImage).first),
        const Size(CreditsRow.faceWidth, CreditsRow.faceHeight),
      );

      await mountRow(tester, const [
        Credit(name: 'Duane Jones', role: CreditRole.cast, query: 'Duane'),
      ]);
      expect(find.byType(PosterImage), findsNothing);
    });

    testWidgets('a card with a face is wider by the face, so the name has '
        'the room it had', (tester) async {
      await mountRow(tester, full);
      final withFace = tester.getSize(
        find.bySemanticsLabel('Duane Jones. Ben'),
      );
      expect(withFace.width, CreditsRow.faceCardWidth);
      expect(
        CreditsRow.faceCardWidth - CreditsRow.cardWidth,
        greaterThanOrEqualTo(CreditsRow.faceWidth),
      );
    });

    testWidgets('a face is fetched as the row reaches it, not all forty at '
        'once', (tester) async {
      await mountRow(tester, crowd);

      expect(faceOf(tester, 'Actor 0'), 'https://i.example/0.jpg');
      expect(faceOf(tester, 'Actor 39'), isNull);

      await tester.drag(find.byType(CreditsRow), const Offset(-20000, 0));
      await tester.pumpAndSettle();

      expect(faceOf(tester, 'Actor 39'), 'https://i.example/39.jpg');
      // And one that has been fetched stays.
      expect(faceOf(tester, 'Actor 0'), 'https://i.example/0.jpg');
    });
  });
}
