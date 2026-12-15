import 'dart:convert';
import 'dart:io';

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/features/credits/credits.dart';
import 'package:xtremio/features/credits/xtremio_credits.dart';

import '../../support/fake_credits_provider.dart';
import '../../support/real_http.dart';

/// The app's half of the server's two credit routes: what is asked, how an
/// answer is read, and how a person's list is filled in.
///
/// The answers here are invented, in the shape the server's README gives.
const images = 'https://image.example/t/p/';

/// Through JSON and back, so the lists are the loose ones a decoded answer
/// has and a test can put anything in them.
Map<String, Object?> _loose(Map<String, Object?> json) =>
    jsonDecode(jsonEncode(json)) as Map<String, Object?>;

Map<String, Object?> creditsAnswer() => _loose({
  'cast': [
    {
      'id': 17419,
      'name': 'Bryan Cranston',
      'character': 'Walter White',
      'photo': '/face1.jpg',
      'episodes': 62,
    },
    {'id': null, 'name': 'A Walk-on', 'character': null, 'photo': null},
  ],
  'crew': [
    {
      'id': 66633,
      'name': 'Vince Gilligan',
      'section': 'creating',
      'job': 'Creator',
      'photo': '/face2.jpg',
    },
    {
      'id': 7,
      'name': 'A Director',
      'section': 'directing',
      'job': 'Director',
      'photo': null,
    },
    {
      'id': 8,
      'name': 'A Writer',
      'section': 'writing',
      'job': 'Screenplay, Story',
      'photo': null,
    },
    {
      'id': 9,
      'name': 'A Producer',
      'section': 'producing',
      'job': null,
      'photo': null,
    },
    {
      'id': 10,
      'name': 'A Composer',
      'section': 'other',
      'job': 'Original Music Composer',
      'photo': null,
    },
  ],
  'imageBase': images,
  'fetchedAt': '2026-12-15T12:00:00.000Z',
});

Map<String, Object?> personAnswer({bool partial = false, int titles = 2}) =>
    _loose({
      'id': 55934,
      'name': 'Taika Waititi',
      'knownFor': 'directing',
      'photo': '/portrait.jpg',
      'born': '1975-08-16',
      'died': null,
      'birthplace': 'Wellington, New Zealand',
      'biography': 'A director from Wellington.',
      'imdb': 'nm0169806',
      'sections': [
        {
          'key': 'directing',
          'label': 'Director',
          'titles': [
            for (var i = 0; i < titles; i++)
              {
                'id': 'tt${2584384 + i}',
                'type': 'movie',
                'name': 'Film $i',
                'year': 2019 - i,
                'poster': '/poster$i.jpg',
                'role': 'Director',
              },
          ],
        },
        {
          'key': 'acting',
          'label': 'Actor',
          'titles': [
            {
              'id': 'tt11691774',
              'type': 'series',
              'name': 'Our Flag Means Death',
              'year': 2022,
              'poster': null,
              'role': 'Blackbeard',
              'episodes': 18,
            },
          ],
        },
      ],
      'partial': partial,
      'imageBase': images,
      'fetchedAt': '2026-12-15T12:00:00.000Z',
    });

Person person({bool partial = false, int titles = 1}) =>
    XtremioCredits.personIn(personAnswer(partial: partial, titles: titles))!;

void main() {
  group('XtremioCredits', () {
    late HttpServer server;
    late List<String> requests;
    late ({int status, String body}) reply;

    setUp(() async {
      useRealHttp();
      requests = [];
      reply = (status: 200, body: '{}');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        requests.add('${request.method} ${request.uri}');
        request.response.statusCode = reply.status;
        request.response.write(reply.body);
        await request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    XtremioCredits provider() => XtremioCredits(
      base: Uri.parse('http://${server.address.address}:${server.port}'),
    );

    test('asks GET /credits/{type}/{id} and GET /person/{id}, and nothing '
        'else', () async {
      reply = (status: 200, body: jsonEncode(creditsAnswer()));
      await provider().credits(type: 'series', id: 'tt0903747');
      reply = (status: 200, body: jsonEncode(personAnswer()));
      await provider().person(55934);
      expect(requests, ['GET /credits/series/tt0903747', 'GET /person/55934']);
    });

    test('a status that is not 200, or a body that is not an answer, is a '
        'failure rather than nobody', () async {
      final failsWith = throwsA(isA<CreditsFailure>());
      reply = (status: 503, body: '{"error":"busy"}');
      await expectLater(
        provider().credits(type: 'movie', id: 'tt1'),
        failsWith,
      );
      await expectLater(provider().person(1), failsWith);
      reply = (status: 200, body: '<html>');
      await expectLater(
        provider().credits(type: 'movie', id: 'tt1'),
        failsWith,
      );
      reply = (status: 200, body: '[]');
      await expectLater(provider().person(1), failsWith);
      // An object with no lists was not understood: it must not replace
      // the names a title carries with an empty row.
      reply = (status: 200, body: '{"error":"no such title"}');
      await expectLater(
        provider().credits(type: 'movie', id: 'tt1'),
        failsWith,
      );
      // And one with no name is not a person.
      reply = (status: 200, body: '{"id": 5, "sections": []}');
      await expectLater(provider().person(5), failsWith);
    });

    test('a 404 says the server knows no such title or person, and no '
        'other status does', () async {
      reply = (status: 404, body: '{"error":"no such person"}');
      await expectLater(
        provider().person(1),
        throwsA(
          isA<CreditsFailure>().having((f) => f.unknown, 'unknown', isTrue),
        ),
      );
      reply = (status: 500, body: '{}');
      await expectLater(
        provider().person(1),
        throwsA(
          isA<CreditsFailure>().having((f) => f.unknown, 'unknown', isFalse),
        ),
      );
    });

    test('no server at all is a failure that names no address', () async {
      final port = server.port;
      await server.close(force: true);
      final gone = XtremioCredits(base: Uri.parse('http://127.0.0.1:$port'));
      await expectLater(
        gone.credits(type: 'movie', id: 'tt1'),
        throwsA(
          isA<CreditsFailure>().having(
            (f) => f.detail,
            'detail',
            isNot(contains('127.0.0.1')),
          ),
        ),
      );
    });
  });

  group('a title\'s credits', () {
    test('are the cast in the server\'s order, then the crew, each with '
        'who they are, what they did and where their face is', () {
      final credits = XtremioCredits.creditsIn(creditsAnswer());
      expect(
        [for (final credit in credits) (credit.name, credit.caption)],
        [
          ('Bryan Cranston', 'Walter White'),
          ('A Walk-on', 'Cast'),
          ('Vince Gilligan', 'Creator'),
          ('A Director', 'Director'),
          ('A Writer', 'Screenplay, Story'),
          ('A Producer', 'Producer'),
          ('A Composer', 'Original Music Composer'),
        ],
      );
      expect(
        [for (final credit in credits) credit.role],
        [
          CreditRole.cast,
          CreditRole.cast,
          CreditRole.creator,
          CreditRole.director,
          CreditRole.writer,
          CreditRole.producer,
          CreditRole.crew,
        ],
      );
      expect(credits.first.photo, '${images}w185/face1.jpg');
      expect(credits[1].photo, isNull);
      expect(credits.first.query, 'Bryan Cranston');
    });

    test('a credit with a person id opens a person, and one without only '
        'searches', () {
      final credits = XtremioCredits.creditsIn(creditsAnswer());
      expect(personIdOf(credits.first), 17419);
      expect(personIdOf(credits[1]), isNull);
      // Only a whole number above nothing is somebody to ask about.
      for (final id in [0, -3, '17419', 1.5]) {
        final answer = creditsAnswer();
        (answer['cast']! as List).first['id'] = id;
        expect(
          personIdOf(XtremioCredits.creditsIn(answer).first),
          isNull,
          reason: '$id',
        );
      }
      expect(
        personIdOf(const Credit(name: 'A', role: CreditRole.cast, query: 'A')),
        isNull,
      );
    });

    test('somebody with two jobs in one part of the crew is listed for '
        'each, and a row sent twice is listed once', () {
      final answer = creditsAnswer();
      Map<String, Object?> job(String job) => {
        'id': 77,
        'name': 'Two Jobs',
        'section': 'other',
        'job': job,
        'photo': null,
      };
      (answer['crew']! as List).addAll([
        job('Editor'),
        job('Director of Photography'),
        job('Editor'),
      ]);
      expect(
        [
          for (final credit in XtremioCredits.creditsIn(answer))
            if (credit.name == 'Two Jobs') credit.caption,
        ],
        ['Editor', 'Director of Photography'],
      );
    });

    test('a row that cannot be read is one person lost, not the answer', () {
      final answer = creditsAnswer();
      (answer['cast']! as List).insertAll(0, [
        'not a row',
        {'id': 1, 'name': '   '},
        {'id': 2, 'character': 'Nobody'},
        {'id': 'x', 'name': 'An Odd Id', 'photo': 5},
      ]);
      final credits = XtremioCredits.creditsIn(answer);
      expect(credits.first.name, 'An Odd Id');
      expect(credits.first.id, isNull);
      expect(credits.first.photo, isNull);
      expect(credits, hasLength(8));
    });

    test('a picture is only ever at the image address the answer names, '
        'over a secure connection', () {
      Credit first(Map<String, Object?> answer) =>
          XtremioCredits.creditsIn(answer).first;
      expect(
        first(creditsAnswer()..['imageBase'] = 'http://image.example/'),
        isA<Credit>().having((c) => c.photo, 'photo', isNull),
      );
      expect(
        first(creditsAnswer()..remove('imageBase')).photo,
        isNull,
        reason: 'no base, no picture',
      );
      // A base without its closing slash still makes a whole address.
      expect(
        first(creditsAnswer()..['imageBase'] = 'https://image.example/t/p')
            .photo,
        'https://image.example/t/p/w185/face1.jpg',
      );
      for (final path in [
        '//evil.example/a.jpg',
        '/../a.jpg',
        'a.jpg',
        '/a.jpg?x=1',
        '/a/b.jpg',
      ]) {
        final answer = creditsAnswer();
        ((answer['cast']! as List).first as Map)['photo'] = path;
        expect(first(answer).photo, isNull, reason: path);
      }
    });
  });

  group('a person', () {
    test('is read with their sections in the server\'s order', () {
      final taika = XtremioCredits.personIn(personAnswer())!;
      expect(taika.id, 55934);
      expect(taika.name, 'Taika Waititi');
      expect(taika.photo, '${images}h632/portrait.jpg');
      expect(taika.years, 'Born 1975');
      expect(taika.birthplace, 'Wellington, New Zealand');
      expect(taika.partial, isFalse);
      expect([for (final s in taika.sections) s.key], ['directing', 'acting']);
      expect([for (final s in taika.sections) s.label], ['Director', 'Actor']);
      final film = taika.sections.first.titles.first;
      expect(film.id, 'tt2584384');
      expect(film.type, 'movie');
      expect(film.poster, '${images}w342/poster0.jpg');
      expect(taika.sections.first.captionOf(film), '2019');
      expect(
        taika.sections.last.captionOf(taika.sections.last.titles.single),
        '2022 · Blackbeard',
      );
      expect(taika.titleCount, 3);
    });

    test('says when they lived in the fewest words', () {
      Person with_(String? born, String? died) => XtremioCredits.personIn(
        personAnswer()
          ..['born'] = born
          ..['died'] = died,
      )!;
      expect(with_('1924-04-03', '2004-07-01').years, '1924 – 2004');
      expect(with_(null, '2004-07-01').years, 'Died 2004');
      expect(with_(null, null).years, isNull);
      expect(with_('soon', null).years, isNull);
    });

    test('has the app\'s own heading for each kind of work, and the '
        'server\'s for one it does not know yet', () {
      expect(PersonSection.labelFor('self', 'X'), 'As themselves');
      expect(PersonSection.labelFor('other', 'X'), 'Other work');
      expect(PersonSection.labelFor('stunts', 'Stunts'), 'Stunts');
      expect(PersonSection.labelFor('stunts', null), 'Other work');
    });

    test('lists only what the details screen can open, each title once in '
        'a section, and no section left empty', () {
      final answer = personAnswer();
      final sections = answer['sections']! as List;
      ((sections[0] as Map)['titles'] as List).addAll([
        {'id': 'tt2584384', 'type': 'movie', 'name': 'Film 0 again'},
        {'id': 'tmdb:5', 'type': 'movie', 'name': 'No IMDb id'},
        {'id': 'tt5', 'type': 'channel', 'name': 'Not a film'},
        {'id': 'tt6', 'type': 'movie'},
        'not a row',
      ]);
      ((sections[1] as Map)['titles'] as List)
        ..clear()
        ..add({'id': 'nope', 'type': 'movie', 'name': 'Unopenable'});
      final taika = XtremioCredits.personIn(answer)!;
      expect([for (final s in taika.sections) s.key], ['directing']);
      expect(
        [for (final t in taika.sections.single.titles) t.name],
        ['Film 0', 'Film 1'],
      );
    });
  });

  group('the line under a title on a person\'s page', () {
    PersonSection section(String key, String label) =>
        PersonSection(key: key, label: label, titles: const []);
    PersonTitle title({String? role, int? year}) => PersonTitle(
      id: 'tt1',
      type: 'movie',
      name: 'A Film',
      role: role,
      year: year,
    );

    test('leads with the year, which a cut at the end never takes', () {
      final acting = section('acting', 'Actor');
      expect(
        acting.captionOf(title(role: 'Rosie Betzler', year: 2019)),
        '2019 · Rosie Betzler',
      );
      expect(acting.captionOf(title(role: 'Viago')), 'Viago');
      expect(acting.captionOf(title(year: 2014)), '2014');
      expect(acting.captionOf(title()), isNull);
    });

    test('leaves out a job the row\'s heading already names', () {
      final directing = section('directing', 'Director');
      expect(directing.captionOf(title(role: 'Director', year: 2019)), '2019');
      expect(directing.captionOf(title(role: 'Director')), isNull);
      // Whatever its capitals.
      expect(directing.captionOf(title(role: 'director', year: 2019)), '2019');

      final writing = section('writing', 'Writer');
      expect(
        writing.captionOf(title(role: 'Screenplay', year: 2019)),
        '2019 · Screenplay',
      );
      // Of several jobs, the ones the heading does not say.
      expect(
        writing.captionOf(title(role: 'Writer, Story', year: 2016)),
        '2016 · Story',
      );
      expect(
        section(
          'producing',
          'Producer',
        ).captionOf(title(role: 'Executive Producer', year: 2021)),
        '2021 · Executive Producer',
      );
    });

    test('under "As themselves", leaves out a part that only says so', () {
      final self = section('self', 'As themselves');
      expect(self.captionOf(title(role: 'Self', year: 2020)), '2020');
      expect(self.captionOf(title(role: 'Himself', year: 2020)), '2020');
      expect(
        self.captionOf(title(role: 'Self - Host', year: 2020)),
        '2020 · Self - Host',
      );
      // An actor who plays somebody called Self is not that.
      expect(
        section('acting', 'Actor').captionOf(title(role: 'Self', year: 2020)),
        '2020 · Self',
      );
    });
  });

  group('the order of a person\'s titles', () {
    PersonTitle title(String name, int? year) => PersonTitle(
      id: 'tt${name.hashCode.abs()}',
      type: 'movie',
      name: name,
      year: year,
    );

    PersonSection acting(List<PersonTitle> titles) =>
        PersonSection(key: 'acting', label: 'Actor', titles: titles);

    List<String> names(PersonSection section, {required int thisYear}) => [
      for (final title in section.inViewingOrder(thisYear: thisYear))
        title.name,
    ];

    test('is what has come out, newest first, then what is still to come, '
        'then what has no year', () {
      // As the server sends them: newest first, the undated last.
      final section = acting([
        title('Two years off', 2028),
        title('Next year', 2027),
        title('This year', 2026),
        title('Last year', 2025),
        title('Old', 1995),
        title('Undated', null),
      ]);
      expect(names(section, thisYear: 2026), [
        'This year',
        'Last year',
        'Old',
        'Next year',
        'Two years off',
        'Undated',
      ]);
    });

    test('goes by the year it is handed, not by a clock', () {
      final section = acting([title('A', 2027), title('B', 2026)]);
      expect(names(section, thisYear: 2026), ['B', 'A']);
      expect(names(section, thisYear: 2027), ['A', 'B']);
      expect(names(section, thisYear: 2025), ['B', 'A']);
    });

    test('keeps the order it was given among titles of one year, and '
        'sorts a list that came in no order', () {
      final section = acting([
        title('Old', 1995),
        title('First of 2020', 2020),
        title('Coming', 2030),
        title('Second of 2020', 2020),
        title('Third of 2020', 2020),
        title('Sooner', 2029),
      ]);
      expect(names(section, thisYear: 2026), [
        'First of 2020',
        'Second of 2020',
        'Third of 2020',
        'Old',
        'Sooner',
        'Coming',
      ]);
    });
  });

  group('the lines about a person', () {
    Person about(String? biography) => Person(
      id: 1,
      name: 'Somebody',
      sections: const [],
      biography: biography,
    );

    test('are shown as they came when they end where a sentence does', () {
      const whole = 'An actor from New York. He has won two awards.';
      expect(about(whole).biographyShown, whole);
      expect(about(null).biographyShown, isNull);
      // Cut by the server at a word, and marked by it.
      const marked = 'An actor from New York who has won …';
      expect(about(marked).biographyShown, marked);
    });

    test('cut at an abbreviation, end at the sentence before it', () {
      expect(
        about(
          'An American actor and film producer. He received the AFI '
          'Life Achievement Award in 2003. De Niro was presented with '
          'the Presidential Medal of Freedom by U.S.',
        ).biographyShown,
        'An American actor and film producer. He received the AFI '
        'Life Achievement Award in 2003.',
      );
      expect(
        about(
          'She is a director. She studied in London. Her first film '
          'was made with Dr.',
        ).biographyShown,
        'She is a director. She studied in London.',
      );
    });

    test('with no sentence before the cut worth keeping, say they go on', () {
      expect(
        about(
          'Short. Then a very long sentence that goes on and on about '
          'the work he did in the U.S.',
        ).biographyShown,
        'Short. Then a very long sentence that goes on and on about '
        'the work he did in the U.S. …',
      );
      expect(about('Born in the U.S.').biographyShown, 'Born in the U.S. …');
    });
  });

  group('filling a person in', () {
    test('asks again after a pause while the server is still finding '
        'titles, and stops when it has them all', () {
      fakeAsync((async) {
        final provider = FakeCreditsProvider(
          people: [
            person(partial: true, titles: 1),
            person(partial: true, titles: 2),
            person(titles: 3),
          ],
        );
        final seen = <int>[];
        var done = false;
        personFilling(
          provider,
          55934,
        ).listen((p) => seen.add(p.titleCount), onDone: () => done = true);
        async.flushMicrotasks();
        expect(seen, [2]);
        async.elapse(const Duration(seconds: 2));
        expect(provider.asked, hasLength(1), reason: 'not before the pause');
        async.elapse(const Duration(seconds: 1));
        expect(seen, [2, 3]);
        async.elapse(const Duration(seconds: 3));
        expect(seen, [2, 3, 4]);
        expect(done, isTrue);
        async.elapse(const Duration(minutes: 1));
        expect(provider.asked, hasLength(3));
      });
    });

    test('a whole first answer is the only ask', () {
      fakeAsync((async) {
        final provider = FakeCreditsProvider(people: [person()]);
        var done = false;
        personFilling(provider, 1).listen((_) {}, onDone: () => done = true);
        async.elapse(const Duration(minutes: 1));
        expect(provider.asked, ['person/1']);
        expect(done, isTrue);
      });
    });

    test('a server that never finishes is asked a bounded number of '
        'times', () {
      fakeAsync((async) {
        final provider = FakeCreditsProvider(people: [person(partial: true)]);
        var done = false;
        personFilling(
          provider,
          1,
          asks: 4,
        ).listen((_) {}, onDone: () => done = true);
        async.elapse(const Duration(minutes: 5));
        expect(provider.asked, hasLength(4));
        expect(done, isTrue);
      });
    });

    test('a failure of the first ask is the error, and a later one ends '
        'the filling with what there was', () {
      fakeAsync((async) {
        Object? error;
        personFilling(
          FakeCreditsProvider(people: [const CreditsFailure('503')]),
          1,
        ).listen((_) {}, onError: (Object e) => error = e);
        async.flushMicrotasks();
        expect(error, isA<CreditsFailure>());

        final provider = FakeCreditsProvider(
          people: [person(partial: true), const CreditsFailure('503')],
        );
        final seen = <Person>[];
        Object? later;
        var done = false;
        personFilling(provider, 1).listen(
          seen.add,
          onError: (Object e) => later = e,
          onDone: () => done = true,
        );
        async.elapse(const Duration(minutes: 1));
        expect(seen, hasLength(1));
        expect(later, isNull);
        expect(done, isTrue);
        expect(provider.asked, hasLength(2));
      });
    });
  });

  test('only a film or a series with an IMDb id is asked about', () {
    expect(creditsAskable(type: 'movie', id: 'tt0063350'), isTrue);
    expect(creditsAskable(type: 'series', id: 'tt1'), isTrue);
    expect(creditsAskable(type: 'channel', id: 'tt1'), isFalse);
    expect(creditsAskable(type: 'movie', id: 'kitsu:1'), isFalse);
    expect(creditsAskable(type: 'movie', id: 'tt1:1:1'), isFalse);
  });

  test('the notice is TMDB\'s own, word for word', () {
    expect(
      tmdbNotice,
      'This application uses TMDB and the TMDB APIs but is not endorsed, '
      'certified, or otherwise approved by TMDB.',
    );
  });
}
