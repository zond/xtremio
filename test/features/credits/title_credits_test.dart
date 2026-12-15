import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/features/credits/credits.dart';
import 'package:xtremio/features/credits/title_credits.dart';
import 'package:xtremio/features/credits/xtremio_credits.dart';

import '../../support/fake_credits_provider.dart';

/// One title's credits as its details screen holds them: the title's own
/// names until the viewer asks for the list, and never a worse list after.
const own = [
  Credit(name: 'Duane Jones', role: CreditRole.cast, query: 'Duane Jones'),
];
const full = [
  Credit(
    name: 'Duane Jones',
    role: CreditRole.cast,
    query: 'Duane Jones',
    id: '101',
    character: 'Ben',
  ),
  Credit(
    name: 'George A. Romero',
    role: CreditRole.director,
    query: 'George A. Romero',
    id: '200',
    job: 'Director',
  ),
];

TitleCredits credits(
  FakeCreditsProvider provider, {
  String type = 'movie',
  String id = 'tt0063350',
}) {
  final credits = TitleCredits(type: type, id: id, provider: provider)
    ..own = own;
  addTearDown(credits.dispose);
  return credits;
}

void main() {
  test('nothing is asked until the list is asked for, and then once', () async {
    final provider = FakeCreditsProvider(answer: full);
    final title = credits(provider);
    expect(provider.asked, isEmpty);
    expect(title.shown, own);
    expect(title.isFull, isFalse);

    title.ask();
    title.ask();
    await pumpEventQueue();
    title.ask();
    expect(provider.asked, ['credits/movie/tt0063350']);
  });

  test('the server\'s list replaces the title\'s own when it lands, and '
      'says so once', () async {
    final answer = Completer<List<Credit>>();
    final title = credits(FakeCreditsProvider(answer: answer));
    var told = 0;
    title.addListener(() => told++);

    title.ask();
    await pumpEventQueue();
    expect(title.shown, own, reason: 'the names stay while the list is out');
    expect(told, 0);

    answer.complete(full);
    await pumpEventQueue();
    // Who made it first: a film's director leads its cast.
    expect(title.shown, [full[1], full[0]]);
    expect(title.isFull, isTrue);
    expect(told, 1);
  });

  test('an ask that failed is made again by the next opening of the list, '
      'and never while one is on its way', () async {
    final provider = FakeCreditsProvider(answer: const CreditsFailure('503'));
    final title = credits(provider);

    title.ask();
    // Opened again before the first has answered.
    title.ask();
    expect(provider.asked, hasLength(1));
    await pumpEventQueue();
    expect(title.isFull, isFalse);

    // The server is back.
    provider.answer = full;
    title.ask();
    title.ask();
    expect(provider.asked, hasLength(2));
    await pumpEventQueue();
    expect(title.isFull, isTrue);

    // And once it has answered, no opening asks again.
    title.ask();
    await pumpEventQueue();
    expect(provider.asked, hasLength(2));
  });

  test('an ask that failed for any other reason is made again too', () async {
    final provider = FakeCreditsProvider(answer: StateError('anything'));
    final title = credits(provider)..ask();
    await pumpEventQueue();
    title.ask();
    expect(provider.asked, hasLength(2));
  });

  test('a title the server says it does not know, or lists nobody for, is '
      'not asked about again', () async {
    for (final answer in <Object>[
      const CreditsFailure('404', unknown: true),
      const <Credit>[],
    ]) {
      final provider = FakeCreditsProvider(answer: answer);
      final title = credits(provider)..ask();
      await pumpEventQueue();
      title.ask();
      await pumpEventQueue();
      expect(provider.asked, hasLength(1), reason: '$answer');
    }
  });

  test('the row keeps a face\'s room from the start where the server is '
      'asked about the title, and only there', () {
    final provider = FakeCreditsProvider(answer: full);
    expect(credits(provider).keepsFaceRoom, isTrue);
    expect(credits(provider, type: 'channel').keepsFaceRoom, isFalse);
    expect(credits(provider, id: 'kitsu:1').keepsFaceRoom, isFalse);
  });

  test('the list handed to the row is the same one until it changes', () async {
    final answer = Completer<List<Credit>>();
    final title = credits(FakeCreditsProvider(answer: answer));
    final first = title.shown;
    expect(identical(title.shown, first), isTrue);
    // The screen sets the title's own names each time it builds.
    title.own = [...own];
    expect(identical(title.shown, first), isTrue);

    title.ask();
    answer.complete(full);
    await pumpEventQueue();
    expect(identical(title.shown, first), isFalse);
    expect(identical(title.shown, title.shown), isTrue);
  });

  group('the order of the row', () {
    Credit of(String name, CreditRole role) =>
        Credit(name: name, role: role, query: name);
    final everybody = [
      of('Actor One', CreditRole.cast),
      of('Actor Two', CreditRole.cast),
      of('Director', CreditRole.director),
      of('Writer', CreditRole.writer),
      of('Creator', CreditRole.creator),
      of('Producer', CreditRole.producer),
      of('Composer', CreditRole.crew),
    ];

    List<String> names(String type) => [
      for (final credit in leadingFirst(everybody, type: type)) credit.name,
    ];

    test('a film\'s writers lead only where they wrote the film: who '
        'wrote what it was taken from follows the cast', () {
      Credit writer(String name, String? job) =>
          Credit(name: name, role: CreditRole.writer, query: name, job: job);
      final film = [
        of('Actor One', CreditRole.cast),
        writer('Novelist', 'Novel'),
        writer('Screenwriter', 'Screenplay'),
        writer('Drew The Comic', 'Characters'),
        writer('Both', 'Characters, Story'),
        writer('Named By The Title', null),
        writer('Unheard Of', 'Some Job Added Since'),
        of('Director', CreditRole.director),
        of('Producer', CreditRole.producer),
      ];
      expect(
        [for (final c in leadingFirst(film, type: 'movie')) c.name],
        [
          'Director',
          'Screenwriter',
          'Both',
          'Named By The Title',
          'Actor One',
          'Novelist',
          'Drew The Comic',
          'Unheard Of',
          'Producer',
        ],
      );
      // Nobody is dropped, and a series never led with its writers.
      expect(leadingFirst(film, type: 'series'), hasLength(film.length));
      expect(leadingFirst(film, type: 'series').first.name, 'Actor One');

      for (final job in [
        'Screenplay',
        'Writer',
        'Story',
        'Teleplay',
        'Screenstory',
        'Adaptation',
        'Head Writer',
        'screenplay',
        'Screenplay, Novel',
      ]) {
        expect(writesTheTitle(job), isTrue, reason: job);
      }
      for (final job in [
        'Novel',
        'Book',
        'Characters',
        'Comic Book',
        'Author',
        'Original Story',
        'Short Story',
        'Lyricist',
        'Story Editor',
      ]) {
        expect(writesTheTitle(job), isFalse, reason: job);
      }
    });

    test('a film leads with who directed and wrote it, then the cast as '
        'billed, then the rest', () {
      expect(names('movie'), [
        'Director',
        'Writer',
        'Actor One',
        'Actor Two',
        'Creator',
        'Producer',
        'Composer',
      ]);
    });

    test('a series leads with who created it, and its episodes\' directors '
        'and writers follow the cast', () {
      expect(names('series'), [
        'Creator',
        'Actor One',
        'Actor Two',
        'Director',
        'Writer',
        'Producer',
        'Composer',
      ]);
    });

    test('the title\'s own names are in that order too, before the list '
        'has been asked for', () {
      final title = TitleCredits(
        type: 'movie',
        id: 'tt1',
        provider: FakeCreditsProvider(),
      )..own = everybody;
      addTearDown(title.dispose);
      expect(title.shown.first.name, 'Director');
    });
  });

  test(
    'a failure, or a list of nobody, leaves the title\'s own names',
    () async {
      for (final answer in <Object>[
        const CreditsFailure('503'),
        StateError('anything else'),
        const <Credit>[],
      ]) {
        final title = credits(FakeCreditsProvider(answer: answer));
        var told = 0;
        title.addListener(() => told++);
        title.ask();
        await pumpEventQueue();
        expect(title.shown, own, reason: '$answer');
        expect(title.isFull, isFalse);
        expect(told, 0);
      }
    },
  );

  test('a title the server does not answer for is never asked about', () async {
    final provider = FakeCreditsProvider(answer: full);
    credits(provider, type: 'channel').ask();
    credits(provider, id: 'kitsu:1').ask();
    await pumpEventQueue();
    expect(provider.asked, isEmpty);
  });

  test('an answer that lands after the screen has gone is dropped', () async {
    final answer = Completer<List<Credit>>();
    final title = TitleCredits(
      type: 'movie',
      id: 'tt1',
      provider: FakeCreditsProvider(answer: answer),
    )..ask();
    title.dispose();
    answer.complete(full);
    // A notify on a disposed notifier throws.
    await pumpEventQueue();
  });
}
