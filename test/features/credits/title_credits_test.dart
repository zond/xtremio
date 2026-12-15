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
    expect(title.shown, full);
    expect(title.isFull, isTrue);
    expect(told, 1);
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
