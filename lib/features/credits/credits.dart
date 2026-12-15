/// Who made a title: its cast and its crew, as the details screen lists them.
///
/// A credit comes from one of two places. The title's own metadata carries
/// a few names and nothing more ([creditsOf]). The xtremio-xervice server
/// answers the whole list, with who each person is, a character or a job
/// and a photo (`xtremio_credits.dart`). Both fill the same row with the
/// same type.
library;

import '../../core/core.dart';

/// What somebody did on a title. The row draws them [leadingFirst].
enum CreditRole {
  cast('Cast', 'Cast'),
  director('Directors', 'Director'),
  writer('Writers', 'Writer'),
  creator(null, 'Creator'),
  producer(null, 'Producer'),
  crew(null, 'Crew');

  const CreditRole(this.category, this.label);

  /// The link category a metadata addon files these names under. Null for
  /// a job no addon names, which only the server's list has.
  final String? category;

  /// What a card says under the name.
  final String label;
}

/// One person on one title.
final class Credit {
  const Credit({
    required this.name,
    required this.role,
    required this.query,
    this.id,
    this.character,
    this.job,
    this.photo,
  });

  final String name;
  final CreditRole role;

  /// Which person this is, where the list says: two people can share a
  /// name, and one can be spelled two ways. Nothing in a title's own
  /// metadata says.
  final String? id;

  /// What tells one person from another: the [id] where there is one, else
  /// the name.
  String get person => id ?? name;

  /// What to search for to find their other titles.
  final String query;

  /// Who they play. Nothing in a title's own metadata says.
  final String? character;

  /// What they did, in the list's own words: "Director of Photography".
  /// Nothing in a title's own metadata says more than the [role].
  final String? job;

  /// Where their face is, a web address. Nothing in a title's own metadata
  /// has one.
  final String? photo;

  /// The line under the name: the character where it is known, else the
  /// job in the list's words, else the [role].
  String get caption => character ?? job ?? role.label;

  @override
  bool operator ==(Object other) =>
      other is Credit &&
      other.name == name &&
      other.role == role &&
      other.query == query &&
      other.id == id &&
      other.character == character &&
      other.job == job &&
      other.photo == photo;

  @override
  int get hashCode => Object.hash(name, role, query, id, character, job, photo);

  @override
  String toString() => 'Credit($name, ${role.name})';
}

/// The credits [meta] itself carries: cast first, then directors, then
/// writers, each in the addon's order.
///
/// A name is listed once per job. Somebody who wrote and directed is two
/// cards, because those are two facts about the title.
List<Credit> creditsOf(MetaItem meta) {
  final links = meta.links;
  return distinctCredits([
    for (final role in CreditRole.values)
      for (final link in links)
        if (role.category != null && link.category == role.category)
          if (link.name.trim() case final name when name.isNotEmpty)
            Credit(name: name, role: role, query: _queryOf(link) ?? name),
  ]);
}

/// [credits] with the repeats dropped, the first of each kept in place.
///
/// A repeat is the same person in the same job as the same character. An
/// actor who plays two parts is two cards, as a writer who also directed
/// is, and as somebody with two jobs in one part of the crew is.
List<Credit> distinctCredits(Iterable<Credit> credits) {
  final seen = <(String, CreditRole, String?, String?)>{};
  return [
    for (final credit in credits)
      if (seen.add((credit.person, credit.role, credit.character, credit.job)))
        credit,
  ];
}

/// [credits] in the order the row draws them for a title of [type]: who
/// shaped it, then who is in it, then everybody else.
///
/// - A film: its directors, its writers, the cast, then the rest of the
///   crew.
/// - A series: its creators, the cast, then the rest of the crew. A series
///   lists a director and a writer for every episode, dozens of each, and
///   they are not who the series is by.
///
/// The cast came first once, and a film's director sat behind ninety
/// actors, a hundred swipes along. Each group keeps the order it came in:
/// the cast is in billing order.
///
/// **A film's writers here are who wrote the film** ([writesTheTitle]).
/// The author of the novel it was taken from, and of the characters in
/// it, is a writer of it too, and follows the cast with the rest: a film
/// of a comic led with the eleven people who had ever drawn the comic.
List<Credit> leadingFirst(Iterable<Credit> credits, {required String type}) {
  final lead = type == 'series'
      ? const [CreditRole.creator]
      : const [CreditRole.director, CreditRole.writer];
  bool leads(Credit credit) =>
      credit.role != CreditRole.writer || writesTheTitle(credit.job);
  final all = credits.toList();
  return [
    for (final role in lead)
      for (final credit in all)
        if (credit.role == role && leads(credit)) credit,
    for (final credit in all)
      if (credit.role == CreditRole.cast) credit,
    for (final role in CreditRole.values)
      if (role != CreditRole.cast)
        for (final credit in all)
          if (credit.role == role && !(lead.contains(role) && leads(credit)))
            credit,
  ];
}

/// Whether a writing credit worded [job] is for writing the title itself,
/// and not for what it was taken from.
///
/// The server's list words a job as its source does, several joined by
/// commas ("Screenplay, Story"), and any one of these is enough. A writer
/// with no job is one the title's own metadata names, which names only
/// its writers.
///
/// A list of what counts and not of what does not: the sources a title
/// can be taken from are many ("Novel", "Book", "Characters", "Comic
/// Book", "Short Story", "Theatre Play", "Original Story"…), and one
/// this did not know would lead the row.
bool writesTheTitle(String? job) {
  if (job == null) return true;
  return job
      .split(',')
      .any((part) => _writingJobs.contains(part.trim().toLowerCase()));
}

const _writingJobs = {
  'screenplay',
  'writer',
  'co-writer',
  'story',
  'teleplay',
  'screenstory',
  'adaptation',
  'head writer',
  'staff writer',
  'scenario writer',
  'series composition',
  'dialogue',
};

/// How many people [credits] name, counting somebody with two jobs once.
int peopleIn(Iterable<Credit> credits) =>
    {for (final credit in credits) credit.person}.length;

/// The search a `stremio:///search?search=<words>` link asks for; null for
/// any other address.
String? _queryOf(MetaLink link) {
  final uri = Uri.tryParse(link.url ?? '');
  if (uri == null || uri.scheme != 'stremio') return null;
  if (uri.pathSegments.length != 1 || uri.pathSegments.single != 'search') {
    return null;
  }
  final query = uri.queryParameters['search']?.trim();
  return query == null || query.isEmpty ? null : query;
}
