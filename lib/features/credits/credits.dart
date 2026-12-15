/// Who made a title: its cast and its crew, as the details screen lists them.
///
/// A credit comes from one of two places. The title's own metadata carries
/// a few names and nothing more ([creditsOf]). The xtremio-xervice server
/// answers the whole list, with who each person is, a character or a job
/// and a photo (`xtremio_credits.dart`). Both fill the same row with the
/// same type.
library;

import '../../core/core.dart';

/// What somebody did on a title. In the order the row draws them.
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
