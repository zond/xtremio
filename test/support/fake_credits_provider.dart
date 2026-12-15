import 'dart:async';

import 'package:xtremio/features/credits/credits.dart';
import 'package:xtremio/features/credits/xtremio_credits.dart';

/// A provider that answers what a test tells it to, and counts asks.
class FakeCreditsProvider implements CreditsProvider {
  FakeCreditsProvider({this.answer = const <Credit>[], List<Object>? people})
    : people = people ?? [];

  /// The answer for a title: a list, a [Completer] the test finishes, or
  /// an exception to throw.
  Object answer;

  /// The answers for a person, one per ask, the last repeated: a [Person],
  /// a [Completer] the test finishes, or an exception to throw.
  final List<Object> people;

  final List<String> asked = [];

  @override
  Future<List<Credit>> credits({
    required String type,
    required String id,
  }) async {
    asked.add('credits/$type/$id');
    final answer = this.answer;
    if (answer is List<Credit>) return answer;
    if (answer is Completer<List<Credit>>) return answer.future;
    throw answer;
  }

  int _personAsks = 0;

  @override
  Future<Person> person(int id) async {
    asked.add('person/$id');
    if (people.isEmpty) throw const CreditsFailure('404', unknown: true);
    final at = _personAsks < people.length ? _personAsks : people.length - 1;
    final answer = people[at];
    _personAsks++;
    if (answer is Person) return answer;
    if (answer is Completer<Person>) return answer.future;
    throw answer;
  }
}
