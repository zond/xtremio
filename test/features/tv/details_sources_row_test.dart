import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/addons/addons_screen.dart';
import 'package:xtremio/features/details/meta_details_screen.dart';
import 'package:xtremio/features/details/stream_facts.dart';
import 'package:xtremio/features/details/stream_list.dart';
import 'package:xtremio/features/details/tv_meta_header.dart';
import 'package:xtremio/features/details/tv_source_row.dart';
import 'package:xtremio/features/player/playback_engine.dart';
import 'package:xtremio/features/player/player_screen.dart';
import 'package:xtremio/shell/device_profile.dart';

import '../../support/fake_core_client.dart';
import '../../support/fake_playback_engine.dart';
import '../../support/fake_prefs_client.dart';
import '../../support/fake_torrent_stats_client.dart';
import '../../support/fixtures.dart';
import '../../support/stream_groups.dart';
import '../../support/tv.dart';

const movieId = 'tt0063350';

/// A torrent stream, named and described the way an addon writes them.
Map<String, dynamic> torrent(String hash, String name, String description) => {
  'infoHash': hash,
  'name': name,
  'description': description,
};

/// A hash that is unique to [seed] and forty hex characters long.
String hash(int seed) => seed.toRadixString(16).padLeft(40, '0');

/// The movie with [streams] instead of the recorded ones.
Map<String, dynamic> movieWith(List<Map<String, dynamic>> streams) =>
    loadMetaDetailsFixture()..['streams'] = streams;

/// [fixture] with its first addon's first stream recorded as the source it
/// was last played from.
Map<String, dynamic> withLastUsed(Map<String, dynamic> fixture) {
  final streams = fixture['streams'] as List<dynamic>;
  final first = streams.first as Map<String, dynamic>;
  fixture['lastUsedStream'] = {
    'request': first['request'],
    'content': {
      'type': 'Ready',
      'content': (first['content'] as Map<String, dynamic>)['content']![0],
    },
  };
  return fixture;
}

/// The screen under the scopes it needs, as the app's only route -- or,
/// with [pushed], one press away from a route that stays behind it, which
/// is the only arrangement where leaving the screen is something a test
/// can see happen.
Widget harness(
  FakeCoreClient core, {
  DeviceProfile device = tv,
  required AppPrefs prefs,
  bool pushed = false,
}) => DeviceScope(
  profile: device,
  child: CoreScope(
    client: core,
    child: PrefsScope(
      prefs: prefs,
      child: PlaybackScope(
        createEngine: FakePlaybackEngine.new,
        torrentStats: FakeTorrentStatsClient(),
        child: MaterialApp(
          home: pushed
              ? Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const MetaDetailsScreen(
                            type: 'movie',
                            id: movieId,
                          ),
                        ),
                      ),
                      child: const Text('open the title'),
                    ),
                  ),
                )
              : const MetaDetailsScreen(type: 'movie', id: movieId),
        ),
      ),
    ),
  ),
);

/// The layout preference as [sectioned] says, read before the first build
/// the way start-up does it.
Future<AppPrefs> prefsFor({required bool sectioned}) async {
  final prefs = AppPrefs(
    client: FakePrefsClient({'streamsSectioned': sectioned}),
  );
  addTearDown(prefs.dispose);
  await prefs.load();
  return prefs;
}

Future<FakeCoreClient> mount(
  WidgetTester tester,
  Map<String, dynamic> fixture, {
  bool sectioned = false,
  DeviceProfile device = tv,
  Size size = tvSize,
  Map<CoreField, Map<String, dynamic>> also = const {},
  bool pushed = false,
  // A spinner never stops, so a screen with an addon still answering
  // cannot be settled; it is pumped a frame at a time instead.
  bool settle = true,
  // The screen opens with the remote on its header, and what these tests
  // are about is a few presses down: walk it into the open rung first.
  // Only a settled screen can be walked, and only a television's.
  bool walkIn = true,
}) async {
  useScreen(tester, size);
  final core = FakeCoreClient(state: {CoreField.metaDetails: fixture, ...also});
  await tester.pumpWidget(
    harness(
      core,
      device: device,
      prefs: await prefsFor(sectioned: sectioned),
      pushed: pushed,
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }
  if (pushed) {
    await tester.tap(find.text('open the title'));
    await tester.pumpAndSettle();
  }
  if (walkIn && settle && device.isTv) await walkIntoTheOpenRung(tester);
  return core;
}

/// Whether a Back press would leave the screen rather than be taken by the
/// open row of sources.
///
/// The screen is the test app's only route, so a press that is *not* taken
/// leaves nothing behind to look at -- on a device it is the app exiting.
/// What the system Back asks is this `PopScope`, so this is the answer
/// itself rather than a stand-in for it.
bool backLeaves(WidgetTester tester) => tester
    .widgetList<PopScope<dynamic>>(find.byWidgetPredicate((w) => w is PopScope))
    .single
    .canPop;

/// The labels of the group row, left to right.
List<String> groupLabels(WidgetTester tester) => [
  for (final card in tester.widgetList<TvSourceGroupPill>(
    find.byType(TvSourceGroupPill),
  ))
    card.group.label,
];

/// The titles of the row of sources under it, left to right.
List<String> sourceTitles(WidgetTester tester) => [
  for (final card in tester.widgetList<TvSourceCard>(find.byType(TvSourceCard)))
    card.source.title,
];

/// The card titled [title].
TvSource cardFor(WidgetTester tester, String title) => tester
    .widgetList<TvSourceCard>(find.byType(TvSourceCard))
    .firstWhere((card) => card.source.title == title)
    .source;

/// The addon's own lines on that card, under the release.
List<String> linesOf(WidgetTester tester, String title) =>
    cardFor(tester, title).lines;

/// The pills on that card: the parse, in display order.
List<String> pillsOf(WidgetTester tester, String title) =>
    cardFor(tester, title).pills;

/// Its quiet last line, in order.
List<String> notesOf(WidgetTester tester, String title) =>
    cardFor(tester, title).notes;

/// Every string the card titled [title] actually draws, top to bottom,
/// with the break opportunities taken back out ([breakableRelease]).
List<String> drawnOn(WidgetTester tester, String title) => [
  for (final text in tester.widgetList<Text>(
    find.descendant(
      of: find.byWidgetPredicate(
        (w) => w is TvSourceCard && w.source.title == title,
      ),
      matching: find.byType(Text),
    ),
  ))
    text.data!.replaceAll('​', ''),
];

/// Walks down the ladder to the header of the rung called [label] and
/// presses select on it, which opens that rung and shuts whichever was
/// open.
Future<void> openRung(
  WidgetTester tester,
  String label, {
  int limit = 8,
}) async {
  for (var i = 0; i < limit && focusedLabel(tester) != label; i++) {
    await press(tester, LogicalKeyboardKey.arrowDown);
  }
  expect(focusedLabel(tester), label, reason: 'the walk reached $label');
  await press(tester, LogicalKeyboardKey.select);
}

/// Everything drawn inside the card titled [title].
Finder inSource(String title, Finder matching) => find.descendant(
  of: find.byWidgetPredicate(
    (w) => w is TvSourceCard && w.source.title == title,
  ),
  matching: matching,
);

/// A stream the player cannot open, the way WatchHub answers: a card the
/// remote steps over rather than one it can be left on.
Map<String, dynamic> externalStream(String name) => {
  'externalUrl': 'https://example.com/$name',
  'name': name,
  'description': 'Subscription',
};

/// A release with everything a card had to drop on it: the source, the
/// codec, the dynamic range and the audio, and two addons offering the
/// very same file.
const sharedRelease = 'Alpha.2001.1080p.WEB-DL.x265.HDR.Atmos-GRP';
Map<String, dynamic> sharedByTwoAddons() => movieWith([
  readyGroup('alpha.example', [
    torrent(hash(1), 'Alpha\n1080p', '$sharedRelease\n👤 42 💾 1.5 GB'),
  ]),
  readyGroup('beta.example', [
    torrent(hash(1), 'Beta\n1080p', '$sharedRelease\n👤 42 💾 1.5 GB'),
  ]),
]);

void main() {
  testWidgets('the groups are the resolutions, and choosing one lists that '
      'rung and only that rung', (tester) async {
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1080p', '👤 20 💾 2 GB'),
          torrent(hash(2), 'Alpha 720p', '👤 30 💾 900 MB'),
        ]),
        readyGroup('beta.example', [
          torrent(hash(3), 'Beta 1080p', '👤 90 💾 2 GB'),
        ]),
      ]),
      sectioned: true,
    );

    expect(groupLabels(tester), ['1080p', '720p']);

    // The rung the walk down lands on has its row out: both addons' 1080p
    // releases, in the order the chips choose (peers per megabyte: beta's
    // ninety peers over the same two gigabytes), and nothing of 720p's.
    expect(sourceTitles(tester), ['Beta 1080p', 'Alpha 1080p']);

    // And the next rung along lists its own, and only its own.
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(sourceTitles(tester), ['Alpha 720p']);
  });

  testWidgets('the groups are the addons when the preference says so, each '
      'holding that addon\'s own answers', (tester) async {
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1080p', '👤 20 💾 2 GB'),
          torrent(hash(2), 'Alpha 720p', '👤 30 💾 900 MB'),
        ]),
        readyGroup('beta.example', [
          torrent(hash(3), 'Beta 1080p', '👤 90 💾 2 GB'),
        ]),
      ]),
    );

    expect(groupLabels(tester), ['alpha.example', 'beta.example']);
    // A pill says how many are behind it, and nothing else: it is a word
    // wide, and the swarm is on every card of the row it opens.
    expect(
      find.descendant(
        of: find.byWidgetPredicate(
          (w) => w is TvSourceGroupPill && w.group.label == 'alpha.example',
        ),
        matching: find.text('· 2'),
      ),
      findsOneWidget,
    );

    await press(tester, LogicalKeyboardKey.select);
    expect(sourceTitles(tester), ['Alpha 1080p', 'Alpha 720p']);
  });

  testWidgets('a source card leads with the release and carries the parse '
      'as pills', (tester) async {
    // Written the way Torrentio writes them: the name is the addon and
    // the quality, and the release is the first line of the description.
    // Leading with the name instead would read "Torrentio" four times
    // over.
    const release = 'Alpha.2001.1080p.BluRay.x264-CiNEFiLE';
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha\n1080p', '$release\n👤 42 💾 1.5 GB'),
        ]),
        readyGroup('beta.example', [
          torrent(hash(1), 'Beta\n1080p', '$release\n👤 42 💾 1.5 GB'),
        ]),
      ]),
      sectioned: true,
    );

    // One release is one card, whichever addon it came from -- and the
    // release is the headline, with somewhere to break it at every dot.
    expect(sourceTitles(tester), [release]);
    expect(inSource(release, find.text(breakableRelease(release))), findsOne);
    // Every pill the parse produced, including the resolution the group
    // pill above already says: a card says what it is wherever it is
    // standing, and the two layouts put the same card under different
    // headings. The quiet line names the kind, the tags and the addon --
    // with the other addon that offered the very same source spelled out
    // rather than counted `+1`.
    expect(pillsOf(tester, release), ['1080p', '1.5 GB', '42 seeders']);
    expect(notesOf(tester, release), [
      'Torrent',
      'BluRay',
      'AVC',
      'alpha.example',
      'also from beta.example',
    ]);
    expect(
      inSource(
        release,
        find.text(
          'Torrent · BluRay · AVC · alpha.example · '
          'also from beta.example',
        ),
      ),
      findsOne,
    );
  });

  testWidgets('says everything, on the card, with nothing pressed', (
    tester,
  ) async {
    // Every card says everything about itself -- the tags, the kind and
    // the other addons that offered it -- before anything is pressed,
    // which is what lets a viewer compare two of them side by side.
    await mount(tester, sharedByTwoAddons(), sectioned: true);

    expect(focusIn<TvSourceCard>(), isFalse, reason: 'still on the pill');
    expect(focusIn<TvSourceGroupPill>(), isTrue);
    expect(drawnOn(tester, sharedRelease), [
      sharedRelease,
      '👤 42 💾 1.5 GB',
      '1080p',
      '1.5 GB',
      '42 seeders',
      'Torrent · WEB-DL · HDR · HEVC · Atmos · alpha.example · '
          'also from beta.example',
    ]);
  });

  testWidgets('every card says its own, wherever the remote is', (
    tester,
  ) async {
    // The grouped layout, where a pill is an addon: it ranks inside one
    // addon's own answer and reads nothing out of the streams, so the
    // tags are read on the card and nowhere else. Two cards, two
    // different sets of tags, both on screen at once -- which is the one
    // thing a readout for the focused card could never do.
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1080p', '👤 90 💾 2 GB'),
          torrent(hash(2), 'Beta 1080p WEB-DL x265', '👤 20 💾 2 GB'),
        ]),
      ]),
    );

    expect(notesOf(tester, 'Alpha 1080p'), ['Torrent']);
    expect(notesOf(tester, 'Beta 1080p WEB-DL x265'), [
      'Torrent',
      'WEB-DL',
      'HEVC',
    ]);
    // And walking to one changes nothing about either.
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedLabel(tester), 'Alpha 1080p');
    expect(notesOf(tester, 'Beta 1080p WEB-DL x265'), [
      'Torrent',
      'WEB-DL',
      'HEVC',
    ]);
  });

  testWidgets('an unknown draws no pill at all', (tester) async {
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [torrent(hash(1), 'Alpha 1080p', '👤 20')]),
      ]),
      sectioned: true,
    );

    // A size nobody stated is not a pill saying zero and not a pill
    // saying "unknown": it is not there. What is known is.
    expect(pillsOf(tester, 'Alpha 1080p'), ['1080p', '20 seeders']);
    expect(inSource('Alpha 1080p', find.text('0 B')), findsNothing);
  });

  testWidgets('a row the remote cannot enter still says everything about '
      'every card in it', (tester) async {
    // WatchHub answers with `externalUrl`s: not one card in the row is a
    // focus stop, so there is no card the remote is on and none it will
    // be handed. Nothing the row draws depends on that.
    await mount(tester, loadMetaDetailsFixture());

    expect(groupLabels(tester).first, 'watchhub.strem.io');
    final title = sourceTitles(tester).first;
    expect(drawnOn(tester, title).first, title);
    expect(
      pillsOf(tester, title),
      isEmpty,
      reason: 'WatchHub states no resolution, size, swarm, language or index',
    );
    expect(notesOf(tester, title).first, 'External');
  });

  testWidgets('a group whose sources have not arrived draws no cards', (
    tester,
  ) async {
    // A pill is out for an addon that is still answering, and landing on
    // it opens a row with no cards in it.
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1080p', '\u{1f464} 20 \u{1f4be} 2 GB'),
        ]),
        streamGroup('slow.example', null),
      ]),
      settle: false,
    );
    expect(groupLabels(tester), ['alpha.example', 'slow.example']);
    expect(find.byType(TvSourceCard), findsOneWidget);

    // Raw presses: a rung with an addon still out spins, and settling
    // never comes back. Down from the header to the pills first.
    for (var i = 0; i < 8 && !focusIn<TvSourceGroupPill>(); i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    expect(focusedLabel(tester), 'alpha.example');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();

    expect(focusedLabel(tester), 'slow.example');
    expect(find.byType(TvSourceCard), findsNothing);
  });

  testWidgets('another group is another row to the remote: down lands on '
      'its first card, and back in the first group on the card left there', (
    tester,
  ) async {
    // Every group's cards are drawn in one row of the ladder, a list at a
    // time. A place in one list names nothing in another, so each group is
    // remembered apart. Here by resolution, with a card no press can reach
    // at the head of the second.
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          // Nothing says how many peers any of these have, so the order
          // is the one they arrive in and the external stays at the head
          // of its own rung.
          torrent(hash(1), 'Alpha 2160p a', '💾 2 GB'),
          torrent(hash(2), 'Alpha 2160p b', '💾 2 GB'),
          externalStream('Rent 1080p'),
          torrent(hash(3), 'Alpha 1080p a', '💾 2 GB'),
          torrent(hash(4), 'Alpha 1080p b', '💾 1 GB'),
        ]),
      ]),
      sectioned: true,
    );
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'Alpha 2160p b', reason: 'the second card');

    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowRight);

    expect(sourceTitles(tester), [
      'Rent 1080p',
      'Alpha 1080p a',
      'Alpha 1080p b',
    ]);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(
      focusedLabel(tester),
      'Alpha 1080p a',
      reason: 'a group not walked yet starts at its first card',
    );

    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowLeft);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(
      focusedLabel(tester),
      'Alpha 2160p b',
      reason: 'the first group hands back the card it was left on',
    );
  });

  testWidgets('a stream in two groups is not where down lands in the other', (
    tester,
  ) async {
    // Left on the third of alpha's streams, which beta also has, last of
    // seven. Beta has not been walked, so down lands on its first.
    final shared = torrent(hash(3), 'Shared 3', '💾 2 GB');
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1', '💾 2 GB'),
          torrent(hash(2), 'Alpha 2', '💾 2 GB'),
          shared,
        ]),
        readyGroup('beta.example', [
          for (var n = 11; n <= 16; n++) torrent(hash(n), 'Beta $n', '💾 2 GB'),
          shared,
        ]),
      ]),
    );
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), contains('Shared 3'));

    await press(tester, LogicalKeyboardKey.arrowUp);
    await press(tester, LogicalKeyboardKey.arrowRight);
    await press(tester, LogicalKeyboardKey.arrowDown);

    expect(focusedLabel(tester), contains('Beta 11'));
  });

  testWidgets('a rung opened again hands the remote back the card it was '
      'on, not the first one', (tester) async {
    // Closing the rung takes the row off the screen, but not the ladder's
    // own note of where the remote was in it.
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1080p a', '👤 90 💾 2 GB'),
          torrent(hash(2), 'Alpha 1080p b', '👤 20 💾 2 GB'),
        ]),
      ]),
      sectioned: true,
    );
    await press(tester, LogicalKeyboardKey.arrowDown);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'Alpha 1080p b');

    // Shut the rung from its own header, and open it again.
    for (var i = 0; i < 6 && focusedLabel(tester) != kSourcesLabel; i++) {
      await press(tester, LogicalKeyboardKey.arrowUp);
    }
    expect(focusedLabel(tester), kSourcesLabel);
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(TvSourceCard), findsNothing);
    await press(tester, LogicalKeyboardKey.select);

    // The walk back down to the row: the header, the two
    // rungs of the heading's own controls, and the pills.
    for (var i = 0; i < 6 && !focusIn<TvSourceCard>(); i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(
      focusedLabel(tester),
      'Alpha 1080p b',
      reason: 'which is where down went',
    );
  });

  testWidgets('walking up to the pills and back leaves the panel where it '
      'was', (tester) async {
    // The rows are as tall as their content and their content does not
    // depend on where the remote is, so walking into the row and out of
    // it moves nothing: content that depended on which card was focused
    // would reflow the panel on exactly this walk.
    await mount(tester, sharedByTwoAddons(), sectioned: true);

    // Measured against the rows themselves rather than the panel, so
    // that the scroll a focused card asks for is not read as a reflow.
    Size layout() => tester.getRect(find.byType(TvSourceRows)).size;

    final onThePills = layout();
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusIn<TvSourceCard>(), isTrue);
    expect(layout(), onThePills, reason: 'down onto a card');
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusIn<TvSourceGroupPill>(), isTrue);
    expect(layout(), onThePills, reason: 'and back up to the pill');
  });

  testWidgets('the last-used rung is one card and no pills', (tester) async {
    await mount(
      tester,
      withLastUsed(
        movieWith([
          readyGroup('alpha.example', [
            torrent(hash(1), 'Alpha 1080p', '👤 20 💾 2 GB'),
          ]),
        ]),
      ),
      also: {CoreField.player: loadPlayerFixture()},
    );

    // The title has been played, so the rung that is open is the
    // last-used source: one card, on a row of its own, saying what a press
    // does and which release it would carry on with. It is a shortcut to
    // the row below rather than a listing, so it draws no pills -- the
    // card for that source, with everything on it, is in the sources rung.
    expect(find.text(kContinueWithLastSource), findsOneWidget);
    expect(find.byType(TvSourceGroupPill), findsNothing);
    expect(cardFor(tester, kContinueWithLastSource).pills, isEmpty);
    expect(linesOf(tester, kContinueWithLastSource), ['Alpha 1080p']);
  });
  testWidgets('a source the player cannot open takes no press and no focus', (
    tester,
  ) async {
    // WatchHub's answers are `externalUrl`s: a card that could be focused
    // and then did nothing is worse than one the remote steps over.
    await mount(tester, loadMetaDetailsFixture());

    expect(groupLabels(tester).first, 'watchhub.strem.io');
    await press(tester, LogicalKeyboardKey.select);
    expect(sourceTitles(tester), isNotEmpty);

    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(
      focusIn<TvSourceCard>(),
      isFalse,
      reason: 'nothing in the row it opened can be reached',
    );
    // And the card says why, at the head of its line of facts.
    expect(notesOf(tester, 'Amazon Prime Video').first, 'External');
  });

  testWidgets('a title that has been played opens on the last-used source, '
      'the first card the remote meets on its way down', (tester) async {
    await mount(
      tester,
      withLastUsed(
        movieWith([
          readyGroup('alpha.example', [
            torrent(hash(1), 'Alpha 1080p', '👤 20 💾 2 GB'),
          ]),
        ]),
      ),
      also: {CoreField.player: loadPlayerFixture()},
    );

    expect(focusIn<TvSourceCard>(), isTrue);
    expect(focusedLabel(tester), kContinueWithLastSource);
    // Its rung is above the sources, and the sources are shut: one rung
    // is open at a time, and this is the one the title is for.
    expect(
      tester.getTopLeft(find.text(kContinueWatchingLabel)).dy,
      lessThan(tester.getTopLeft(find.text(kSourcesLabel)).dy),
    );
    expect(find.byType(TvSourceGroupPill), findsNothing);
    // It says which release it is -- on the card, and on the shut rung's
    // own line, which is all a viewer needs to tell it from picking
    // another.
    expect(
      inSource(kContinueWithLastSource, find.text('Alpha 1080p')),
      findsOneWidget,
    );
    await press(tester, LogicalKeyboardKey.select);
    expect(find.byType(PlayerScreen), findsOneWidget);
  });

  testWidgets('the last-used card arriving after the streams leaves the '
      'remote on the header and the page at its top', (tester) async {
    // Opening a title from a continue-watching card: the addons answer
    // with streams before the engine has said which source the title was
    // last played from, so the card is built a moment after the screen
    // is. It opens its rung, which is what the title is for -- and takes
    // nothing: a card taking the remote scrolls itself to the middle of
    // the panel, which is the page opening scrolled past its own title.
    List<Map<String, dynamic>> streams() => [
      readyGroup('alpha.example', [
        torrent(hash(1), 'Alpha 1080p', '\u{1f464} 20 \u{1f4be} 2 GB'),
      ]),
    ];
    final core = await mount(tester, movieWith(streams()), walkIn: false);
    expect(focusIn<TvMetaHeader>(), isTrue);

    core.setState(CoreField.metaDetails, withLastUsed(movieWith(streams())));
    await tester.pumpAndSettle();

    expect(find.text(kContinueWithLastSource), findsOneWidget);
    expect(focusIn<TvMetaHeader>(), isTrue);
    expect(pageScrollOffset(tester), 0);
    // And it is a walk down away, the first card the walk meets.
    await walkIntoTheOpenRung(tester);
    expect(focusedLabel(tester), kContinueWithLastSource);
  });

  testWidgets('the last-used card appearing leaves the remote on the card '
      'it was on', (tester) async {
    // The engine writes the last-used source down while the player is up,
    // so the first time a title is played the screen comes back to a
    // sliver list one longer than it left -- and the card the viewer was
    // on has to still be the card the D-pad answers, or coming out of the
    // player moves the remote for no reason the viewer can see.
    List<Map<String, dynamic>> streams() => [
      readyGroup('alpha.example', [
        torrent(hash(1), 'Alpha 1080p', '\u{1f464} 20 \u{1f4be} 2 GB'),
        torrent(hash(2), 'Alpha 720p', '\u{1f464} 30 \u{1f4be} 900 MB'),
      ]),
    ];
    final core = await mount(tester, movieWith(streams()));
    // Select on a group's pill opens its row and moves the remote into it.
    await press(tester, LogicalKeyboardKey.select);
    expect(focusedLabel(tester), 'Alpha 1080p');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'Alpha 720p');

    core.setState(CoreField.metaDetails, withLastUsed(movieWith(streams())));
    await tester.pumpAndSettle();

    // The rung it arrives on is drawn and shut: the viewer is standing in
    // another one, and opening this would take the card they are on off
    // the screen.
    expect(find.text(kContinueWatchingLabel), findsOneWidget);
    expect(focusedLabel(tester), 'Alpha 720p');
  });

  testWidgets('the D-pad reaches the last card of a group row far longer '
      'than fits', (tester) async {
    // Directional focus only considers widgets that have been built, so a
    // lazily built strip hands the remote back at the last realised card.
    // Twelve at 208 dp is twice the width of the panel.
    await mount(
      tester,
      movieWith([
        for (var i = 0; i < 12; i++)
          readyGroup('addon$i.example', [
            torrent(hash(i + 1), 'Release $i', '👤 5 💾 1 GB'),
          ]),
      ]),
    );
    expect(find.byType(TvSourceGroupPill), findsNWidgets(12));

    for (var i = 0; i < 20 && focusedLabel(tester) != 'addon11.example'; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focusedLabel(tester), 'addon11.example');
    // And it is on the panel, not off the end of the strip.
    final row = tester.getRect(find.byType(TvSourceRows));
    final card = tester.getRect(find.byType(TvSourceGroupPill).last);
    expect(card.left, greaterThanOrEqualTo(row.left));
    expect(card.right, lessThanOrEqualTo(row.right));
  });

  testWidgets('the D-pad reaches the last card of a row of sources far '
      'longer than fits', (tester) async {
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          for (var i = 0; i < 20; i++)
            torrent(hash(i + 1), 'Release $i', '👤 5 💾 1 GB'),
        ]),
      ]),
    );

    // Select on the group goes on to its first card. (A press down as
    // well went past the cards to the next rung's header, and this passed
    // only because a sideways press there wandered back up into them.)
    await press(tester, LogicalKeyboardKey.select);
    expect(focusedLabel(tester), 'Release 0');
    expect(find.byType(TvSourceCard), findsNWidgets(20));
    for (var i = 0; i < 30 && focusedLabel(tester) != 'Release 19'; i++) {
      await press(tester, LogicalKeyboardKey.arrowRight);
    }
    expect(focusedLabel(tester), 'Release 19');
  });

  testWidgets('a sideways press at the end of a row stays in the row', (
    tester,
  ) async {
    // Directional focus takes the nearest node in the direction pressed,
    // and the nearest thing to the right of the last card is not in the
    // row at all -- it was the layout toggle in the header, three rows
    // up, reached by a press that reads as "next card".
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1080p a', '\u{1f464} 5 \u{1f4be} 1 GB'),
          torrent(hash(2), 'Alpha 1080p b', '\u{1f464} 5 \u{1f4be} 1 GB'),
          torrent(hash(3), 'Alpha 720p', '\u{1f464} 5 \u{1f4be} 1 GB'),
        ]),
      ]),
      sectioned: true,
    );

    // The group row: left at the first rung and right past the last.
    expect(focusedLabel(tester), '1080p');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedLabel(tester), '1080p');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), '720p');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), '720p');
    expect(focusIn<TvSourceGroupPill>(), isTrue);

    // And the row of sources it opens, which is the one with cards wide
    // enough to run off the panel.
    await press(tester, LogicalKeyboardKey.arrowLeft);
    // Select moves the remote into the row it opened.
    await press(tester, LogicalKeyboardKey.select);
    expect(focusedLabel(tester), 'Alpha 1080p a');
    await press(tester, LogicalKeyboardKey.arrowLeft);
    expect(focusedLabel(tester), 'Alpha 1080p a');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'Alpha 1080p b');
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusedLabel(tester), 'Alpha 1080p b');
    expect(focusIn<TvSourceCard>(), isTrue);

    // Up and down still leave: only the two keys that run along the row
    // are taken.
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusIn<TvSourceGroupPill>(), isTrue);
  });

  testWidgets('a rung the streams stop offering stops taking the Back '
      'press with it', (tester) async {
    // The row is drawn for a group that is *there*, so a label naming one
    // that has gone is nothing open -- and Back has to agree, or the press
    // that should have left the screen is swallowed by a row nobody can
    // see. Streams are re-fetched, dead addons come back, and picking an
    // episode from the row above replaces the lot.
    final core = await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1080p', '\u{1f464} 20 \u{1f4be} 2 GB'),
          torrent(hash(2), 'Alpha 720p', '\u{1f464} 30 \u{1f4be} 900 MB'),
        ]),
      ]),
      sectioned: true,
    );
    // Open on arrival: the walk down lands on the group and its row is out,
    // with no select -- which would carry the remote down into the row.
    expect(sourceTitles(tester), ['Alpha 1080p']);
    expect(backLeaves(tester), isFalse, reason: 'a row is open');

    core.setState(
      CoreField.metaDetails,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(2), 'Alpha 720p', '\u{1f464} 30 \u{1f4be} 900 MB'),
        ]),
      ]),
    );
    await tester.pumpAndSettle();

    expect(groupLabels(tester), ['720p']);
    expect(sourceTitles(tester), isEmpty, reason: 'the row went with 1080p');
    expect(backLeaves(tester), isTrue);
  });

  testWidgets('an addon that failed and one that had nothing are not '
      'accounted for anywhere on the screen', (tester) async {
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1080p', '👤 20 💾 2 GB'),
        ]),
        emptyGroup('quiet.example'),
        failedGroup('mirror.example'),
      ]),
      also: {CoreField.ctx: loadCtxLoggedOutFixture()},
    );

    // The addon that answered is still listed; the one that failed and
    // the one that had nothing are left out of the sources list, as
    // before -- but neither is accounted for anywhere else on the screen
    // any more: no rung below the sources, no summary line, no name.
    expect(groupLabels(tester), ['alpha.example']);
    expect(find.textContaining('did not answer'), findsNothing);
    expect(find.textContaining('had nothing for this'), findsNothing);
    expect(find.text('mirror.example'), findsNothing);
    expect(find.text('quiet.example'), findsNothing);
    expect(find.text('Addons'), findsNothing);
  });

  testWidgets('streams that only open elsewhere are not counted, and the '
      'notice says they cannot be played rather than that there are none', (
    tester,
  ) async {
    // An addon with nothing but links to other apps: the cards are on the
    // panel, so "No streams" over them was false, and "2 from 1 addon" on
    // the line above said the opposite of the notice under it.
    await mount(
      tester,
      movieWith([
        readyGroup('links.example', [
          {'externalUrl': 'https://one.example/watch', 'name': 'Shop one'},
          {'externalUrl': 'https://two.example/watch', 'name': 'Shop two'},
        ]),
      ]),
      also: {CoreField.ctx: loadCtxLoggedOutFixture()},
      walkIn: false,
    );

    expect(find.textContaining('from 1 addon'), findsNothing);
    expect(find.text('No streams for this title'), findsNothing);
    expect(
      find.text('None of your addons had a stream for this film.'),
      findsNothing,
    );
    // Said once: by the heading of the rung at the foot. Neither the
    // Streams line nor the card under that heading says it again.
    // (A card's text carries invisible break points: taken out here.)
    int saying(String words) => tester
        .widgetList<Text>(find.byType(Text))
        .where(
          (text) => (text.data ?? text.textSpan?.toPlainText() ?? '')
              .replaceAll('\u200B', '')
              .contains(words),
        )
        .length;
    expect(find.text(NoStreamsNotice.unplayableTitle), findsOneWidget);
    expect(find.text(kNoneThatPlayHere), findsNothing);

    // The card is the rung's one stop, and what to do about it.
    for (
      var i = 0;
      i < 12 && focusedLabel(tester) != NoStreamsNotice.unplayableTitle;
      i++
    ) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focusedLabel(tester), NoStreamsNotice.unplayableTitle);
    if (find.text(NoStreamsNotice.addonsLabel).evaluate().isEmpty) {
      await press(tester, LogicalKeyboardKey.select);
    }
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(focusedLabel(tester), NoStreamsNotice.addonsLabel);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('tv-nothing-found')),
        matching: find.text(
          breakableRelease('Find one whose streams play here.'),
        ),
      ),
      findsOneWidget,
    );
    // With every rung's text built, the heading is still the one saying it.
    expect(saying('can be played'), 1);
    expect(saying('can play'), 0);
    for (final key in [
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowDown,
    ]) {
      await press(tester, key);
      expect(focusedLabel(tester), NoStreamsNotice.addonsLabel, reason: '$key');
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AddonsScreen), findsOneWidget);
  });

  testWidgets('the count is of what can be played, and of the addons that '
      'had it', (tester) async {
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1080p', '\u{1f464} 20 \u{1f4be} 2 GB'),
          {'externalUrl': 'https://one.example/watch', 'name': 'Shop one'},
        ]),
        readyGroup('links.example', [
          {'externalUrl': 'https://two.example/watch', 'name': 'Shop two'},
        ]),
      ]),
    );

    expect(find.text('1 from 1 addon'), findsOneWidget);
    expect(find.text(kNoneThatPlayHere), findsNothing);
    expect(find.text(NoStreamsNotice.unplayableTitle), findsNothing);
  });

  testWidgets('nobody having anything at all names the rung, and the screen '
      'opens on it', (tester) async {
    await mount(
      tester,
      movieWith([emptyGroup('quiet.example'), emptyGroup('silent.example')]),
    );

    // There is no sources rung to open -- nothing answered with one -- so
    // this is the rung the screen is for, and the remote is on the one
    // thing there is to press rather than nowhere at all. Neither addon
    // that had nothing is named or counted any more.
    expect(groupLabels(tester), isEmpty);
    expect(find.text('No streams for this title'), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-nothing-found')), findsOneWidget);
    expect(sourceTitles(tester), ['Add an addon']);
    expect(focusedLabel(tester), 'Add an addon');
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(AddonsScreen), findsOneWidget);
  });

  testWidgets('nobody having anything, with a stream addon installed, says so '
      'without naming a missing torrent addon', (tester) async {
    await mount(
      tester,
      movieWith([emptyGroup('quiet.example'), emptyGroup('silent.example')]),
      // WatchHub (and others) are installed and serve `stream` for
      // `movie`, same as the bug on a title no installed addon covers.
      also: {CoreField.ctx: loadCtxLoggedOutFixture()},
      // The one card on the panel is a notice that takes no press, so
      // there is no card to walk into.
      walkIn: false,
    );

    expect(groupLabels(tester), isEmpty);
    expect(find.text('No streams for this title'), findsOneWidget);
    expect(find.byKey(const ValueKey('tv-nothing-found')), findsOneWidget);
    expect(sourceTitles(tester), [
      'None of your addons had a stream for this film.',
    ]);
    expect(find.text('Add an addon'), findsNothing);
  });

  testWidgets('off a television the sources are the vertical list they '
      'always were', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      harness(
        FakeCoreClient(
          state: {
            CoreField.metaDetails: movieWith([
              readyGroup('alpha.example', [
                torrent(hash(1), 'Alpha 1080p', '👤 20 💾 2 GB'),
              ]),
            ]),
          },
        ),
        device: DeviceProfile.fallback,
        prefs: await prefsFor(sectioned: true),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(TvSourceRows), findsNothing);
    expect(find.byType(TvSourceGroupPill), findsNothing);
    expect(find.byKey(streamSectionKey(StreamResolution.fhd1080)), findsOne);
  });

  testWidgets('the back arrow leaves the screen with a row open', (
    tester,
  ) async {
    // The arrow is an explicit way out rather than a Back press: a
    // `Navigator.maybePop` here is answered by the rung the open row
    // holds, so the press a viewer aimed at the way out would put the row
    // away and leave them on the screen. The key keeps its ladder --
    // `backLeaves` below is that ladder, still holding the press -- and
    // the two differ on purpose.
    await mount(
      tester,
      movieWith([
        readyGroup('alpha.example', [
          torrent(hash(1), 'Alpha 1080p', '\u{1f464} 20 \u{1f4be} 2 GB'),
          torrent(hash(2), 'Alpha 720p', '\u{1f464} 30 \u{1f4be} 900 MB'),
        ]),
      ]),
      sectioned: true,
      pushed: true,
    );
    await press(tester, LogicalKeyboardKey.select);
    expect(sourceTitles(tester), ['Alpha 1080p']);
    expect(backLeaves(tester), isFalse, reason: 'a row is open');

    // A television's app bar scrolls with the panel, and the open row is
    // far enough down to have taken it off the top: scroll it back first,
    // as a pointer would have to. Far enough down, the bar is past the
    // panel's cache and not built at all, so drag until it is.
    await tester.scrollUntilVisible(
      find.byType(BackButton),
      -200,
      scrollable: find
          .descendant(
            of: find.byType(MetaDetailsScreen),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Scrollable &&
                  axisDirectionToAxis(widget.axisDirection) == Axis.vertical,
            ),
          )
          .first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(MetaDetailsScreen), findsNothing);
  });
}
