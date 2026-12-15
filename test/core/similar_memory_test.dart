import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:xtremio/core/core.dart';

import '../support/fake_prefs_client.dart';

/// Where "More like this" keeps what the server has already answered, and
/// wipes the leftover `similarKey`/`similarModel` prefs an older build
/// stored locally.
///
/// The key is auth material: a preferences file that still holds one is a
/// credential on the device that nothing reads.
void main() {
  test('the version stamped on a kept answer is the one the server asks '
      'by', () {
    // The two are bumped by hand, in two languages. The app's is the newest
    // question it knows the server to ask: left behind, a device holding an
    // answer to the old question never looks for the new one.
    final source = File('xtremio-xervice/functions/similar.js')
        .readAsStringSync();
    final declared = RegExp(
      r'^const QUESTION_VERSION = (\d+);$',
      multiLine: true,
    ).allMatches(source).toList();
    expect(declared, hasLength(1), reason: 'one declaration to read');
    expect(int.parse(declared.single.group(1)!), similarQuestionVersion);
  });

  group('the preferences', () {
    test('a fresh install remembers nothing and writes nothing', () async {
      final storage = FakePrefsClient();
      final prefs = AppPrefs(client: storage);
      await prefs.load();

      expect(prefs.similarSuggestions, SimilarMemory.empty);
      expect(storage.writes, isEmpty);
    });

    test('a key and a model an older build stored are removed on load, and '
        'nothing else is', () async {
      final storage = FakePrefsClient({
        'similarApiKey': 'not-a-real-key',
        'similarModel': 'gemini-9.9-flash-latest',
        AppPrefs.bufferAheadKey: BufferAhead.wholeFile.stored,
      });
      final prefs = AppPrefs(client: storage);
      await prefs.load();

      expect(storage.stored.containsKey('similarApiKey'), isFalse);
      expect(storage.stored.containsKey('similarModel'), isFalse);
      expect(
        storage.stored[AppPrefs.bufferAheadKey],
        BufferAhead.wholeFile.stored,
        reason: 'the purge touches the retired keys and only them',
      );
      expect(prefs.bufferAhead, BufferAhead.wholeFile);

      // Once: the next start finds nothing to remove and writes nothing.
      final restarted = AppPrefs(client: storage);
      storage.writes.clear();
      await restarted.load();
      expect(storage.writes, isEmpty);
    });

    test('either one alone is removed too', () async {
      final storage = FakePrefsClient({'similarModel': 'gemini-x'});
      await AppPrefs(client: storage).load();
      expect(storage.stored, isEmpty);
      expect(storage.writes, ['similarModel']);
    });

    test(
      'answers survive a restart, and a cleared memory removes the key',
      () async {
        final storage = FakePrefsClient();
        final prefs = AppPrefs(client: storage);
        await prefs.load();

        await prefs.setSimilarSuggestions(
          SimilarMemory.empty.remembering(
            askedAs: similarQuestionVersion,
            checkedAt: 0,
            type: 'movie',
            id: 'tt1',
            suggestions: const [
              SuggestedTitle(title: 'Avalon', year: 2001, why: 'grey'),
            ],
          ),
        );

        final restarted = AppPrefs(client: storage);
        await restarted.load();
        expect(
          restarted.similarSuggestions
              .answerFor(type: 'movie', id: 'tt1')
              ?.suggestions,
          const [SuggestedTitle(title: 'Avalon', year: 2001, why: 'grey')],
        );

        await restarted.setSimilarSuggestions(SimilarMemory.empty);
        expect(
          storage.stored.containsKey(AppPrefs.similarSuggestionsKey),
          isFalse,
        );
      },
    );
  });

  group('SimilarMemory', () {
    test('nothing answered and nothing found are different answers', () {
      final memory = SimilarMemory.empty.remembering(
        askedAs: similarQuestionVersion,
        checkedAt: 0,
        type: 'movie',
        id: 'tt1',
        suggestions: const [],
      );

      // Null is "never asked" and an empty list is "asked, nothing came
      // back" -- asking again would cost a call to be told the same thing.
      expect(memory.answerFor(type: 'movie', id: 'tt1')?.suggestions, isEmpty);
      expect(memory.answerFor(type: 'movie', id: 'tt2')?.suggestions, isNull);
      // The type is half the key: ids are only unique inside one.
      expect(memory.answerFor(type: 'series', id: 'tt1')?.suggestions, isNull);
    });

    test('a title answered again replaces its row and moves to the front', () {
      var memory = SimilarMemory.empty
          .remembering(
            askedAs: similarQuestionVersion,
            checkedAt: 0,
            type: 'movie',
            id: 'tt1',
            suggestions: const [],
          )
          .remembering(
            askedAs: similarQuestionVersion,
            checkedAt: 0,
            type: 'movie',
            id: 'tt2',
            suggestions: const [],
          );
      memory = memory.remembering(
        askedAs: similarQuestionVersion,
        checkedAt: 0,
        type: 'movie',
        id: 'tt1',
        suggestions: const [
          SuggestedTitle(title: 'Avalon', year: 2001, why: 'grey'),
        ],
      );

      expect(memory.entries.map((e) => e.id), ['tt1', 'tt2']);
      expect(
        memory.answerFor(type: 'movie', id: 'tt1')?.suggestions,
        hasLength(1),
      );
    });

    test('the oldest title falls off the end', () {
      var memory = SimilarMemory.empty;
      for (var i = 0; i <= SimilarMemory.limit; i++) {
        memory = memory.remembering(
          askedAs: similarQuestionVersion,
          checkedAt: 0,
          type: 'movie',
          id: 'tt$i',
          suggestions: const [],
        );
      }

      expect(memory.entries, hasLength(SimilarMemory.limit));
      expect(memory.answerFor(type: 'movie', id: 'tt0')?.suggestions, isNull);
      expect(
        memory
            .answerFor(type: 'movie', id: 'tt${SimilarMemory.limit}')
            ?.suggestions,
        isEmpty,
      );
    });

    test('an answer to an older question is kept, and is not the last '
        'word', () {
      const asked = [SuggestedTitle(title: 'Avalon', year: 2001, why: 'grey')];
      const day = 24 * 60 * 60 * 1000;

      // No stamp at all: what every row written by the film-only question
      // looks like. A viewer standing on a series would otherwise keep
      // its ten films for the life of the install.
      final unstamped = SimilarMemory.fromJson([
        {
          'type': 'series',
          'id': 'tt1',
          'films': [
            {'title': 'Avalon', 'year': 2001, 'why': 'grey'},
          ],
        },
      ]);
      final old = unstamped.answerFor(type: 'series', id: 'tt1')!;
      expect(old.askedAs, 0);
      expect(old.checkedAt, 0);
      expect(old.suggestions, asked, reason: 'still something to show');
      expect(old.settled, isFalse);
      expect(old.dueAt(1000 * day), isTrue);

      // The question before this build's newest: provisional, and asked
      // about again a day after the server last gave it, not before.
      const before = SimilarAnswer(
        type: 'series',
        id: 'tt1',
        suggestions: asked,
        askedAs: similarQuestionVersion - 1,
        checkedAt: 1000 * day,
      );
      expect(before.settled, isFalse);
      expect(before.dueAt(1000 * day), isFalse);
      expect(before.dueAt(1001 * day - 1), isFalse);
      expect(before.dueAt(1001 * day), isTrue);
      // A clock set back leaves a check in the future, which is due.
      expect(before.dueAt(999 * day), isTrue);

      // This build's newest question, and one this build has never heard
      // of, are the last word however long ago they were given.
      for (final version in [
        similarQuestionVersion,
        similarQuestionVersion + 1,
      ]) {
        final settled = SimilarAnswer(
          type: 'series',
          id: 'tt1',
          suggestions: asked,
          askedAs: version,
        );
        expect(settled.settled, isTrue);
        expect(settled.dueAt(5000 * day), isFalse);
      }

      // The stamp and the time are what was handed in, and survive the file.
      final mine = SimilarMemory.empty.remembering(
        type: 'series',
        id: 'tt1',
        suggestions: asked,
        askedAs: 1,
        checkedAt: 77,
      );
      expect(mine.entries.single.askedAs, 1);
      expect(mine.entries.single.checkedAt, 77);
      expect(SimilarMemory.fromJson(mine.toJson()), mine);
    });

    test('a re-ask replaces the stale row rather than joining it', () {
      final stale = SimilarMemory.fromJson([
        {'type': 'series', 'id': 'tt1', 'films': []},
      ]);
      expect(stale.answerFor(type: 'series', id: 'tt1')!.settled, isFalse);

      final fresh = stale.remembering(
        askedAs: similarQuestionVersion,
        checkedAt: 0,
        type: 'series',
        id: 'tt1',
        suggestions: const [],
      );

      // One row, this version's, so the re-ask costs one call and then
      // stops costing anything.
      expect(fresh.entries, hasLength(1));
      expect(fresh.entries.single.settled, isTrue);
      expect(fresh.answerFor(type: 'series', id: 'tt1')?.suggestions, isEmpty);

      // And the two are different memories, which is what gets the new
      // stamp to disk: `setSimilarSuggestions` writes nothing when the
      // value it is handed equals the one it holds, so a re-ask that came
      // back with the same titles would otherwise never be written down
      // and the viewer would be asked again on every restart.
      expect(fresh, isNot(stale));
    });

    test('a row this build cannot read is dropped, not a failed load', () {
      final memory = SimilarMemory.fromJson([
        {'id': 'tt1', 'films': []}, // no type: nothing to look it up by
        {
          'type': 'movie',
          'id': 'tt2',
          'asked': similarQuestionVersion,
          'films': [
            {'title': 'Avalon', 'year': 2001, 'why': 'grey', 'kind': 'film'},
            {'title': 'No year', 'why': 'nothing to check it by'},
            'not even a row',
          ],
        },
      ]);

      expect(memory.entries, hasLength(1));
      final films = memory.answerFor(type: 'movie', id: 'tt2')!.suggestions;
      expect(films.map((f) => f.title), ['Avalon']);
      expect(films.single.kind, SuggestedKind.film);
      expect(SimilarMemory.fromJson('nonsense'), SimilarMemory.empty);
    });

    test('a kind survives the file, and a model\'s own words for it', () {
      const suggestion = SuggestedTitle(
        title: 'Æon Flux',
        year: 1991,
        why: 'same airless future',
        kind: SuggestedKind.series,
      );

      expect(SuggestedTitle.fromJson(suggestion.toJson()), suggestion);
      // What a model writes when it volunteers a kind the schema did not
      // ask for.
      expect(SuggestedKind.parse('tv'), SuggestedKind.series);
      expect(SuggestedKind.parse('movie'), SuggestedKind.film);
      expect(SuggestedKind.parse('anime'), isNull);
      // Stremio's own vocabulary, which is not this enum's.
      expect(SuggestedKind.film.catalogType, 'movie');
      // A kind nobody stated is not written down as one.
      expect(
        const SuggestedTitle(title: 'Avalon', year: 2001, why: 'grey').toJson(),
        isNot(contains('kind')),
      );
    });
  });
}
