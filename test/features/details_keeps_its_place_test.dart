import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/details/credits_row.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/similar_row.dart';
import 'package:xtremio/features/details/stream_list.dart';
import 'package:xtremio/features/player/playback_engine.dart';
import 'package:xtremio/features/similar/similar_resolver.dart';

import '../support/fake_core_client.dart';
import '../support/fake_playback_engine.dart';
import '../support/fake_torrent_stats_client.dart';
import '../support/fixtures.dart';
import '../support/stream_groups.dart';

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
  Widget harness(
    FakeCoreClient core, {
    required String type,
    String? id,
    AppPrefs? prefs,
  }) => CoreScope(
    client: core,
    child: PrefsScope(
      prefs: prefs ?? AppPrefs.inMemory(),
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

  /// The series with [videoId] selected, the way the engine answers a Load
  /// of it: its streams in when [streams] is true, still out otherwise.
  /// Twenty releases at 1080p, enough to run on well past a screen, or
  /// [releases] of them while a second addon is still asking.
  Map<String, dynamic> episode(
    String videoId, {
    required bool streams,
    int? releases,
  }) {
    final fixture = loadSeriesEpisodeMetaDetailsFixture();
    final selected = fixture['selected'] as Map<String, dynamic>;
    (selected['streamPath'] as Map<String, dynamic>)['id'] = videoId;
    final group = readyGroup(
      'https://torrentio.example/manifest.json',
      [
        for (var i = 0; i < (releases ?? 20); i++)
          {
            'infoHash': '$i'.padLeft(40, 'a'),
            'name': 'Torrentio\n1080p',
            'description': 'Release $i 1080p\n👤 ${i + 1} 💾 1.5 GB',
          },
      ],
      type: 'series',
      id: videoId,
    );
    if (!streams) group['content'] = {'type': 'Loading'};
    fixture['streams'] = [
      group,
      if (releases != null)
        {
          ...readyGroup(
            'https://other.example/manifest.json',
            const [],
            type: 'series',
            id: videoId,
          ),
          'content': {'type': 'Loading'},
        },
    ];
    return fixture;
  }

  /// Preferences with the 1080p section open, so [episode]'s releases are
  /// all on the page.
  Future<AppPrefs> withReleasesOpen() async {
    final prefs = AppPrefs.inMemory();
    await prefs.setOpenStreamSections({'1080p'});
    return prefs;
  }

  /// Opens another title over the screen and comes back from it, which
  /// loads the screen's title again.
  Future<void> overAndBack(WidgetTester tester, FakeCoreClient core) async {
    Navigator.of(tester.element(find.byType(MetaDetailsScreen))).push(
      MaterialPageRoute<void>(
        builder: (_) => const MetaDetailsScreen(type: 'movie', id: movieId),
      ),
    );
    await tester.pump();
    await tester.pump();
    core.setState(CoreField.metaDetails, loadMetaDetailsFixture());
    await tester.pumpAndSettle();
    Navigator.of(tester.element(find.byType(MetaDetailsScreen))).pop();
    await tester.pumpAndSettle();
  }

  testWidgets('a tap on an episode while the title loads again is not '
      'undone when the page grows back', (tester) async {
    hold(tester, upright);
    addTearDown(tester.view.reset);
    const pilot = '$seriesId:1:1';
    const last = '$seriesId:1:7';
    final core = FakeCoreClient(
      state: {CoreField.metaDetails: episode(pilot, streams: true)},
    );
    final prefs = await withReleasesOpen();
    await tester.pumpWidget(harness(core, type: 'series', prefs: prefs));
    await tester.pumpAndSettle();
    final end = page(tester).maxScrollExtent;
    page(tester).jumpTo(end);
    await tester.pumpAndSettle();

    await overAndBack(tester, core);
    // The title is back with its streams still out: a shorter page.
    core.setState(CoreField.metaDetails, episode(pilot, streams: false));
    await tester.pump();
    await tester.pump();

    // The viewer picks the last episode of the season, and its streams
    // come in. The screen brings their heading up to meet the tap.
    await tester.tap(find.text('A No-Rough-Stuff-Type Deal'));
    await tester.pump();
    core.setState(CoreField.metaDetails, episode(last, streams: true));
    await tester.pumpAndSettle();

    final pageTop = tester.getTopLeft(find.byType(CustomScrollView)).dy;
    final heading = tester.getTopLeft(find.byType(StreamsHeader)).dy;
    expect(page(tester).pixels, lessThan(end));
    expect(heading - pageTop, lessThan(upright.height / 2));
  });

  /// A series page at the foot of twenty releases, opened over and come
  /// back to, with its streams still out: armed to go back down once they
  /// are in. Returns where it was left, as the page laid out on coming back.
  Future<double> backWhileStreamsLoad(
    WidgetTester tester,
    FakeCoreClient core,
  ) async {
    const pilot = '$seriesId:1:1';
    final prefs = await withReleasesOpen();
    await tester.pumpWidget(harness(core, type: 'series', prefs: prefs));
    await tester.pumpAndSettle();
    page(tester).jumpTo(page(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    await overAndBack(tester, core);
    final left = page(tester).pixels;
    core.setState(CoreField.metaDetails, episode(pilot, streams: false));
    await tester.pump();
    await tester.pump();
    return left;
  }

  testWidgets('back while the streams still load, the page goes down to '
      'where it was left as they come in', (tester) async {
    hold(tester, upright);
    addTearDown(tester.view.reset);
    final core = FakeCoreClient(
      state: {CoreField.metaDetails: episode('$seriesId:1:1', streams: true)},
    );
    final end = await backWhileStreamsLoad(tester, core);
    expect(page(tester).pixels, lessThan(end));

    // One addon answers with a few, and the page goes as far down as it
    // can. The other answers with the rest.
    core.setState(
      CoreField.metaDetails,
      episode('$seriesId:1:1', streams: true, releases: 8),
    );
    await tester.pump();
    await tester.pump();
    final partway = page(tester).pixels;
    expect(partway, greaterThan(832));
    expect(partway, lessThan(end));
    core.setState(
      CoreField.metaDetails,
      episode('$seriesId:1:1', streams: true),
    );
    await tester.pumpAndSettle();

    expect(page(tester).pixels, end);
  });

  testWidgets('a page moved by anything but a drag while the title loads '
      'again stays where it was moved to', (tester) async {
    // A key, a wheel, a scrollbar or the screen itself: none of them is a
    // drag, and each is someone else moving the page.
    hold(tester, upright);
    addTearDown(tester.view.reset);
    final core = FakeCoreClient(
      state: {CoreField.metaDetails: episode('$seriesId:1:1', streams: true)},
    );
    await backWhileStreamsLoad(tester, core);

    unawaited(
      page(tester).animateTo(
        0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.linear,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    core.setState(
      CoreField.metaDetails,
      episode('$seriesId:1:1', streams: true),
    );
    await tester.pumpAndSettle();

    expect(page(tester).pixels, 0);
  });

  testWidgets('a touch on the page while the title loads again leaves it '
      'where it is', (tester) async {
    // A finger put down is the viewer taking the page over, before
    // anything has scrolled.
    hold(tester, upright);
    addTearDown(tester.view.reset);
    final core = FakeCoreClient(
      state: {CoreField.metaDetails: episode('$seriesId:1:1', streams: true)},
    );
    final end = await backWhileStreamsLoad(tester, core);
    final touched = page(tester).pixels;
    expect(touched, lessThan(end));

    // Down on the page and called off, so that nothing under the finger
    // answers: only the touch itself.
    final finger = await tester.startGesture(const Offset(200, 400));
    await finger.cancel();
    await tester.pump();
    core.setState(
      CoreField.metaDetails,
      episode('$seriesId:1:1', streams: true),
    );
    await tester.pumpAndSettle();

    expect(page(tester).pixels, touched);
  });

  testWidgets('the page settling and a row of seasons scrolling do not stop '
      'it going back to where it was left', (tester) async {
    // Only the page's own scrolling is someone else moving it, and not its
    // settling back inside its ends when a part of it is measured shorter
    // than guessed. The seasons centre the last one as they are built,
    // which is not the viewer either.
    hold(tester, upright);
    addTearDown(tester.view.reset);
    const finale = '$seriesId:5:16';
    final prefs = await withReleasesOpen();
    Future<void> open(FakeCoreClient core) async {
      await tester.pumpWidget(harness(core, type: 'series', prefs: prefs));
    }

    await open(
      FakeCoreClient(
        state: {CoreField.metaDetails: episode(finale, streams: true)},
      ),
    );
    await tester.pumpAndSettle();
    page(tester).jumpTo(page(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    final left = page(tester).pixels;
    await tester.pumpWidget(const SizedBox());

    final core = FakeCoreClient(
      state: {CoreField.metaDetails: episode(finale, streams: false)},
    );
    await open(core);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    core.setState(CoreField.metaDetails, episode(finale, streams: true));
    await tester.pumpAndSettle();

    expect(page(tester).pixels, left);
  });

  testWidgets('a page left turned on its side is not put back upright at '
      'that offset', (tester) async {
    final prefs = AppPrefs.inMemory();
    Widget app(FakeCoreClient core) => CoreScope(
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
              home: MetaDetailsScreen(type: 'series', id: seriesId),
            ),
          ),
        ),
      ),
    );
    FakeCoreClient core() => FakeCoreClient(
      state: {CoreField.metaDetails: episode('$seriesId:1:1', streams: true)},
    );

    // Read on its side, down at the foot of the pane beside the streams.
    hold(tester, onItsSide);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(app(core()));
    await tester.pumpAndSettle();
    final paneEnd = page(tester).maxScrollExtent;
    page(tester).jumpTo(paneEnd);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());

    // Opened again upright: that offset means another place on this page.
    hold(tester, upright);
    await tester.pumpWidget(app(core()));
    await tester.pumpAndSettle();
    expect(page(tester).pixels, 0);

    // And on its side again, it is where it was left.
    await tester.pumpWidget(const SizedBox());
    hold(tester, onItsSide);
    await tester.pumpWidget(app(core()));
    await tester.pumpAndSettle();
    expect(page(tester).pixels, paneEnd);
  });

  testWidgets('a restore waits as long as the addons take', (tester) async {
    hold(tester, upright);
    addTearDown(tester.view.reset);
    final core = FakeCoreClient(
      state: {CoreField.metaDetails: episode('$seriesId:1:1', streams: true)},
    );
    final left = await backWhileStreamsLoad(tester, core);

    // The addons take their time, longer than a restore lives once
    // nothing more is coming.
    await tester.pump(const Duration(seconds: 25));
    core.setState(
      CoreField.metaDetails,
      episode('$seriesId:1:1', streams: true),
    );
    await tester.pumpAndSettle();

    expect(page(tester).pixels, left);
  });

  testWidgets('a restore waits as long as the title takes to answer', (
    tester,
  ) async {
    hold(tester, upright);
    addTearDown(tester.view.reset);
    const pilot = '$seriesId:1:1';
    final prefs = await withReleasesOpen();
    Map<String, dynamic> nothingIn() {
      final fixture = episode(pilot, streams: false);
      for (final item in fixture['metaItems'] as List<dynamic>) {
        (item as Map<String, dynamic>)['content'] = {'type': 'Loading'};
      }
      return fixture;
    }

    // Come back to: the title takes its time to answer the screen's Load.
    final core = FakeCoreClient(
      state: {CoreField.metaDetails: episode(pilot, streams: true)},
    );
    await tester.pumpWidget(harness(core, type: 'series', prefs: prefs));
    await tester.pumpAndSettle();
    page(tester).jumpTo(page(tester).maxScrollExtent);
    await tester.pumpAndSettle();
    await overAndBack(tester, core);
    final left = page(tester).pixels;
    await tester.pump(const Duration(seconds: 25));
    core.setState(CoreField.metaDetails, episode(pilot, streams: false));
    await tester.pump();
    await tester.pump();
    core.setState(CoreField.metaDetails, episode(pilot, streams: true));
    await tester.pumpAndSettle();
    expect(page(tester).pixels, left);

    // Opened again: the title takes its time to come in at all.
    await tester.pumpWidget(const SizedBox());
    final again = FakeCoreClient(state: {CoreField.metaDetails: nothingIn()});
    await tester.pumpWidget(harness(again, type: 'series', prefs: prefs));
    await tester.pump();
    await tester.pump(const Duration(seconds: 25));
    again.setState(CoreField.metaDetails, episode(pilot, streams: true));
    await tester.pumpAndSettle();
    expect(page(tester).pixels, left);
  });

  testWidgets('a restore with nothing on its way gives up', (tester) async {
    hold(tester, upright);
    addTearDown(tester.view.reset);
    final core = FakeCoreClient(
      state: {CoreField.metaDetails: episode('$seriesId:1:1', streams: true)},
    );
    final left = await backWhileStreamsLoad(tester, core);

    // Nothing to ask for this title's streams: the engine never says they
    // are in, and the page stays short of where it was.
    core.setState(
      CoreField.metaDetails,
      episode('$seriesId:1:1', streams: true)..['streams'] = <Object>[],
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    final waited = page(tester).pixels;
    expect(waited, lessThan(left));

    // Long after, an addon answers after all: the page is not pulled down
    // to where it was before the viewer came back.
    core.setState(
      CoreField.metaDetails,
      episode('$seriesId:1:1', streams: true),
    );
    await tester.pumpAndSettle();
    expect(page(tester).pixels, waited);
  });

  testWidgets('a page turned and left without a scroll is put back in the '
      'layout it was left in', (tester) async {
    addTearDown(tester.view.reset);
    Future<void> open(AppPrefs prefs) async {
      await tester.pumpWidget(
        harness(
          FakeCoreClient(
            state: {
              CoreField.metaDetails: episode('$seriesId:1:1', streams: true),
            },
          ),
          type: 'series',
          prefs: prefs,
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final (from, to) in [(upright, onItsSide), (onItsSide, upright)]) {
      final prefs = await withReleasesOpen();
      hold(tester, from);
      await open(prefs);
      page(tester).jumpTo(300);
      await tester.pumpAndSettle();
      // Turned, and left as it is.
      hold(tester, to);
      await tester.pumpAndSettle();
      expect(page(tester).pixels, 300);
      await tester.pumpWidget(const SizedBox());

      await open(prefs);
      expect(page(tester).pixels, 300, reason: 'opened as $to');
    }
  });
}
