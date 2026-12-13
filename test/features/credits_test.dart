import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';
import 'package:xtremio/features/credits/credits.dart';
import 'package:xtremio/features/details/credits_row.dart';

import '../support/fixtures.dart';

/// What a title's own metadata says about who made it, and how the row
/// counts them.
Map<String, dynamic> link(String category, String name, [String? url]) => {
  'name': name,
  'category': category,
  'url': url ?? 'stremio:///search?search=${Uri.encodeComponent(name)}',
};

MetaItem titleWith(List<Map<String, dynamic>> links) =>
    MetaItem({'id': 'tt1', 'type': 'movie', 'name': 'A film', 'links': links});

void main() {
  test('the recorded title lists its cast, then its director, then its '
      'writers', () {
    final meta = MetaDetailsState.fromJson(loadMetaDetailsFixture()).meta!;

    expect(
      [for (final credit in creditsOf(meta)) (credit.name, credit.role)],
      [
        ('Duane Jones', CreditRole.cast),
        ("Judith O'Dea", CreditRole.cast),
        ('Karl Hardman', CreditRole.cast),
        ('George A. Romero', CreditRole.director),
        ('John A. Russo', CreditRole.writer),
        ('George A. Romero', CreditRole.writer),
      ],
    );
  });

  test('the cast come first whatever order the addon lists them in', () {
    final credits = creditsOf(
      titleWith([
        link('Writers', 'W'),
        link('Directors', 'D'),
        link('Cast', 'C'),
      ]),
    );

    expect([for (final credit in credits) credit.name], ['C', 'D', 'W']);
  });

  test('a name listed twice for one job is one card, and a blank one is '
      'none', () {
    final credits = creditsOf(
      titleWith([
        link('Cast', 'Ada'),
        link('Cast', ' Ada '),
        link('Cast', '  '),
        link('Cast', 'Ben'),
      ]),
    );

    expect([for (final credit in credits) credit.name], ['Ada', 'Ben']);
  });

  test('anything that is not cast or crew is left out', () {
    final credits = creditsOf(
      titleWith([
        link('Genres', 'Horror'),
        link('imdb', '7.8', 'https://imdb.com/title/tt1'),
        link('share', 'A film', 'https://example.com/s'),
        link('Cast', 'Ada'),
      ]),
    );

    expect([for (final credit in credits) credit.name], ['Ada']);
  });

  test('the search is the one the link asks for', () {
    final credit = creditsOf(
      titleWith([
        link('Cast', 'Ada L.', 'stremio:///search?search=Ada%20Lovelace'),
      ]),
    ).single;

    expect(credit.name, 'Ada L.');
    expect(credit.query, 'Ada Lovelace');
  });

  test('and the name itself when the link asks for none', () {
    final credits = creditsOf(
      titleWith([
        link('Cast', 'Web', 'https://example.com/people/web'),
        link('Cast', 'Elsewhere', 'stremio:///discover/x/movie/top?search=y'),
        link('Cast', 'Site', 'https://example.com/search?search=other'),
        link('Cast', 'Blank', 'stremio:///search?search='),
        {'name': 'Bare', 'category': 'Cast'},
      ]),
    );

    expect(
      [for (final credit in credits) credit.query],
      ['Web', 'Elsewhere', 'Site', 'Blank', 'Bare'],
    );
  });

  test('a card says what the person did, or who they play when that is '
      'known', () {
    expect(
      const Credit(
        name: 'Ada',
        role: CreditRole.director,
        query: 'Ada',
      ).caption,
      'Director',
    );
    expect(
      const Credit(
        name: 'Ada',
        role: CreditRole.cast,
        query: 'Ada',
        character: 'The Countess',
      ).caption,
      'The Countess',
    );
  });

  test('the summary counts somebody with two jobs once', () {
    final credits = creditsOf(
      titleWith([
        link('Cast', 'Ada'),
        link('Directors', 'Ben'),
        link('Writers', 'Ben'),
      ]),
    );

    expect(credits, hasLength(3));
    expect(creditsSummary(credits), '2 people');
    expect(creditsSummary(credits.take(1).toList()), '1 person');
  });

  group('a list that says who each person is', () {
    Credit credit(String name, {String? id, String? character}) => Credit(
      name: name,
      role: CreditRole.cast,
      query: name,
      id: id,
      character: character,
    );

    test('tells two people of one name apart, and one person spelled two '
        'ways as one', () {
      final credits = [
        credit('Chris Evans', id: 'nm1'),
        credit('Chris Evans', id: 'nm2'),
        credit('Christopher Evans', id: 'nm1'),
      ];

      // The third is the first again, under another spelling.
      expect(distinctCredits(credits), credits.take(2));
      expect(peopleIn(credits), 2);
      expect(creditsSummary(credits), '2 people');
      // Counted by who they are and not by what they are called, both
      // ways round.
      expect(peopleIn(credits.take(2)), 2);
      expect(creditsSummary(credits.skip(1).take(2).toList()), '2 people');
      expect(peopleIn([credits[0], credits[2]]), 1);
      // And two that differ only in who they are are not the same credit.
      expect(credits[0], isNot(credits[1]));
    });

    test('keeps an actor who plays two parts as two cards, and one person', () {
      final credits = [
        credit('Peter Sellers', id: 'nm9', character: 'Dr. Strangelove'),
        credit('Peter Sellers', id: 'nm9', character: 'President Muffley'),
        credit('Peter Sellers', id: 'nm9', character: 'Dr. Strangelove'),
      ];

      expect(distinctCredits(credits), credits.take(2));
      expect(peopleIn(credits), 1);
    });
  });
}
