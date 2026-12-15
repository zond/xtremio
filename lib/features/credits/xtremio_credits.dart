/// A title's whole cast and crew, and a person's titles, asked of the
/// xtremio-xervice server.
///
/// Two routes (`xtremio-xervice/functions/credits.js`, and the server's
/// README for every field):
///
/// - `GET {base}/credits/{type}/{id}` answers `{"cast": […], "crew": […],
///   "imageBase": …}` for a Cinemeta id.
/// - `GET {base}/person/{id}` answers a person and their titles in
///   sections, by the person id a credit carries.
///
/// The server holds the TMDB key and stores every answer for everybody, so
/// nothing is sent from here but a type and an id. **The app never asks
/// TMDB anything itself.** The pictures are the one thing fetched from
/// TMDB's image host, by the addresses the server's answer gives.
///
/// **Credits never stand in the way of the page.** A failure is a
/// [CreditsFailure], and the details screen then keeps the names the title
/// itself carries.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../core/core.dart';
import '../../core/well_formed_text.dart';
import 'credits.dart';

/// Where the full credits come from.
///
/// An interface with one implementation ([XtremioCredits]) so a test can
/// answer without a network.
abstract interface class CreditsProvider {
  /// Everybody the server lists for [id] (a Cinemeta `tt…` id) of [type]
  /// (`movie` or `series`): the cast in billing order, then the crew. Or a
  /// [CreditsFailure].
  Future<List<Credit>> credits({required String type, required String id});

  /// The person with [id], as far as the server has them: see
  /// [Person.partial]. Or a [CreditsFailure].
  Future<Person> person(int id);
}

/// Why nothing came back. [detail] is a status code or an exception's
/// type -- **never a body or a URL**, because it is written to the log.
final class CreditsFailure implements Exception {
  const CreditsFailure(this.detail, {this.unknown = false});

  final String detail;

  /// The server answered that it knows no such title or person. Asking
  /// again will not change that.
  final bool unknown;

  @override
  String toString() => 'CreditsFailure($detail)';
}

/// The notice TMDB's terms ask an app that shows its data to carry, word
/// for word. Settings shows it under About.
const String tmdbNotice =
    'This application uses TMDB and the TMDB APIs but is not endorsed, '
    'certified, or otherwise approved by TMDB.';

/// How long one ask for a title's credits may take.
const Duration creditsBudget = Duration(seconds: 10);

/// How long one ask for a person may take. Longer than [creditsBudget]:
/// the first ask for somebody spends up to eight seconds on the server
/// finding their titles' ids before it answers with what it has.
const Duration personBudget = Duration(seconds: 15);

/// Whether the server answers for this title at all: Stremio's `movie` and
/// `series`, by an IMDb id. Anything else would be refused, so it is not
/// asked about.
bool creditsAskable({required String type, required String id}) =>
    (type == 'movie' || type == 'series') && _imdbId.hasMatch(id);

final RegExp _imdbId = RegExp(r'^tt\d{1,12}$');

/// [value] as words to draw: a string, safe to lay out, with something in
/// it. Null for anything else.
String? _words(Object? value) {
  if (value is! String) return null;
  final text = wellFormedText(value)?.trim();
  return text == null || text.isEmpty ? null : text;
}

/// One of a person's titles, as their page draws it.
final class PersonTitle {
  const PersonTitle({
    required this.id,
    required this.type,
    required this.name,
    this.year,
    this.poster,
    this.role,
  });

  /// A Cinemeta id and `movie` or `series`: what the details screen opens.
  final String id;
  final String type;

  final String name;
  final int? year;

  /// Where the poster is, a web address.
  final String? poster;

  /// Who they played, or what they did, in the server's words.
  final String? role;

  @override
  bool operator ==(Object other) =>
      other is PersonTitle &&
      other.id == id &&
      other.type == type &&
      other.name == name &&
      other.year == year &&
      other.poster == poster &&
      other.role == role;

  @override
  int get hashCode => Object.hash(id, type, name, year, poster, role);

  @override
  String toString() => 'PersonTitle($id, $name)';
}

/// The titles a person had one kind of job on.
final class PersonSection {
  const PersonSection({
    required this.key,
    required this.label,
    required this.titles,
  });

  /// Which job: `acting`, `directing`, `writing`, `creating`, `producing`,
  /// `other` or `self`.
  final String key;

  /// The heading over the titles.
  final String label;

  /// Each title once, in the server's order: newest first. The page draws
  /// them [inViewingOrder].
  final List<PersonTitle> titles;

  /// [titles] as the page shows them in [thisYear]: what has come out
  /// first, newest first, then what is still to come, soonest first, then
  /// what has no year.
  ///
  /// The server's newest-first put a film two years off, which nobody can
  /// watch, ahead of everything the person is known for. A year is all
  /// there is to go by, so a title of [thisYear] counts as out.
  ///
  /// [thisYear] is handed in: nothing here reads a clock.
  List<PersonTitle> inViewingOrder({required int thisYear}) {
    final out = <PersonTitle>[];
    final coming = <PersonTitle>[];
    final undated = <PersonTitle>[];
    for (final title in titles) {
      final year = title.year;
      (year == null
              ? undated
              : year > thisYear
              ? coming
              : out)
          .add(title);
    }
    return [
      ..._byYear(out, newestFirst: true),
      ..._byYear(coming, newestFirst: false),
      ...undated,
    ];
  }

  /// [dated] by year, two titles of one year left in the order they came
  /// in: a sort that says nothing about ties is given their places to
  /// break them with.
  static List<PersonTitle> _byYear(
    List<PersonTitle> dated, {
    required bool newestFirst,
  }) {
    final places = [for (var at = 0; at < dated.length; at++) at];
    places.sort((a, b) {
      final byYear = dated[a].year!.compareTo(dated[b].year!);
      if (byYear != 0) return newestFirst ? -byYear : byYear;
      return a.compareTo(b);
    });
    return [for (final at in places) dated[at]];
  }

  /// The line under [title]'s name: the year, then what the person did on
  /// it where that says more than the heading over the row does.
  ///
  /// **The year comes first.** The line is one line under a narrow poster
  /// and is cut at its end, and a character's name may be cut where a year
  /// may not: "2019 · Jojo's mo…" still says when.
  ///
  /// **A job the heading already names is left out.** Under "Director",
  /// every tile said "Director". What is left is the job that differs
  /// ("Screenplay" under "Writer") and, for an actor, the character.
  String? captionOf(PersonTitle title) {
    final parts = [
      if (title.year case final year?) '$year',
      ?_saidBy(title.role),
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  /// [role] less whatever the heading says already, or null when nothing
  /// is left.
  String? _saidBy(String? role) {
    if (role == null) return null;
    // The server joins several jobs with a comma.
    final kept = [
      for (final part in role.split(', '))
        if (!_headingSays(part.trim())) part.trim(),
    ].where((part) => part.isNotEmpty);
    return kept.isEmpty ? null : kept.join(', ');
  }

  bool _headingSays(String part) {
    final said = part.toLowerCase();
    if (said == label.toLowerCase()) return true;
    return key == 'self' && _asThemselves.contains(said);
  }

  /// What a database calls a part that is the person: the row's heading,
  /// "As themselves", has said it.
  static const Set<String> _asThemselves = {
    'self',
    'himself',
    'herself',
    'themself',
    'themselves',
  };

  /// The heading for [key]. The app's own words for the keys it knows,
  /// and the server's [fallback] for one added since this build.
  static String labelFor(String key, String? fallback) => switch (key) {
    'acting' => 'Actor',
    'directing' => 'Director',
    'writing' => 'Writer',
    'creating' => 'Creator',
    'producing' => 'Producer',
    'other' => 'Other work',
    'self' => 'As themselves',
    _ => _words(fallback) ?? 'Other work',
  };
}

/// Somebody who worked on a title, and what else they made.
final class Person {
  const Person({
    required this.id,
    required this.name,
    required this.sections,
    this.photo,
    this.born,
    this.died,
    this.birthplace,
    this.biography,
    this.partial = false,
  });

  final int id;
  final String name;

  /// Where their portrait is, a web address.
  final String? photo;

  /// `YYYY-MM-DD`, as the server sends them.
  final String? born;
  final String? died;

  final String? birthplace;
  final String? biography;

  /// In the order to show them: what the person is known for first, and
  /// appearances as themselves last. Empty when nothing of theirs can be
  /// opened here.
  final List<PersonSection> sections;

  /// The server is still finding some of the titles, and will have more
  /// the next time it is asked ([personFilling]).
  final bool partial;

  /// How many titles are listed, a title with two jobs counted twice.
  int get titleCount =>
      sections.fold(0, (count, section) => count + section.titles.length);

  /// "1975 – 2020", "Born 1975" or nothing, from [born] and [died].
  String? get years {
    final from = _yearOf(born);
    final to = _yearOf(died);
    if (from != null && to != null) return '$from – $to';
    if (from != null) return 'Born $from';
    if (to != null) return 'Died $to';
    return null;
  }

  /// [biography] ending where a sentence does.
  ///
  /// The server sends the first few sentences, and finds their ends by a
  /// full stop and a space. An abbreviation has both: De Niro's ended
  /// "…the Presidential Medal of Freedom by U.S.", cut before "President".
  /// A text that ends on an abbreviation is cut back to the sentence
  /// before it, or failing one is marked as going on.
  String? get biographyShown {
    final text = biography;
    if (text == null || !_cutShort.hasMatch(text)) return text;
    final before = text.substring(0, text.lastIndexOf(' ') + 1);
    final ends = _sentenceEnd.allMatches(before).toList();
    if (ends.isNotEmpty && ends.last.end * 2 > text.length) {
      return text.substring(0, ends.last.end).trimRight();
    }
    return '$text …';
  }

  /// A text whose last word is an abbreviation rather than the end of a
  /// sentence: initials ("U.S.", "J.") or a title ("Dr.", "Jr.").
  static final RegExp _cutShort = RegExp(
    r'(?:^|[\s(])(?:(?:[A-Z]\.)+|(?:Mr|Mrs|Ms|Dr|Jr|Sr|St|Prof|Lt|Col|Gen|Sgt|Capt|Rev|vs)\.)$',
  );

  /// A full stop, question or exclamation mark, with any closing quote,
  /// before a space.
  static final RegExp _sentenceEnd = RegExp(r'''[.!?][”"')\]]?(?=\s)''');

  static String? _yearOf(String? date) {
    if (date == null || date.length < 4) return null;
    final year = date.substring(0, 4);
    return int.tryParse(year) == null ? null : year;
  }
}

/// A person as the server fills them in: its first answer, then one more
/// each time it has found more of their titles, until it has them all.
///
/// The first ask for somebody with hundreds of titles comes back
/// [Person.partial], and each later ask goes on where the last stopped.
/// This waits [pause] between them and stops after [asks] in all, so a
/// server that never finishes is not asked for ever.
///
/// A failure of the first ask is the stream's error. A later one ends the
/// stream quietly: what was already shown stays.
Stream<Person> personFilling(
  CreditsProvider provider,
  int id, {
  Duration pause = const Duration(seconds: 3),
  int asks = 8,
}) async* {
  var person = await provider.person(id);
  yield person;
  for (var asked = 1; person.partial && asked < asks; asked++) {
    await Future<void>.delayed(pause);
    try {
      person = await provider.person(id);
    } on CreditsFailure catch (failure) {
      DiagnosticsLog.info('credits', 'person $id stopped filling: $failure');
      return;
    }
    yield person;
  }
}

final class XtremioCredits implements CreditsProvider {
  XtremioCredits({
    Uri? base,
    this.budget = creditsBudget,
    this.personWait = personBudget,
  }) : base = base ?? Uri.parse(XtremioDrivePairingService.defaultOrigin);

  /// The server's origin. A parameter so a test answers it from the
  /// loopback.
  final Uri base;

  /// How long an ask for a title's credits may take, and for a person.
  final Duration budget;
  final Duration personWait;

  @override
  Future<List<Credit>> credits({
    required String type,
    required String id,
  }) async => creditsIn(await _get(['credits', type, id], budget));

  @override
  Future<Person> person(int id) async {
    final person = personIn(await _get(['person', '$id'], personWait));
    if (person == null) throw const CreditsFailure('not a person');
    return person;
  }

  Future<Map<Object?, Object?>> _get(List<String> path, Duration budget) async {
    final client = HttpClient()..connectionTimeout = budget;
    try {
      return await _ask(client, path).timeout(budget);
    } on TimeoutException {
      throw const CreditsFailure('no answer in time');
    } on CreditsFailure {
      rethrow;
    } on Object catch (error) {
      // The type is worth keeping and the message is not: it can carry
      // the URL.
      throw CreditsFailure(error.runtimeType.toString());
    } finally {
      client.close(force: true);
    }
  }

  Future<Map<Object?, Object?>> _ask(
    HttpClient client,
    List<String> path,
  ) async {
    // Segments rather than a formatted string, so an id is always one
    // escaped path segment whatever is in it.
    final url = base.replace(
      pathSegments: [
        ...base.pathSegments.where((segment) => segment.isNotEmpty),
        ...path,
      ],
    );
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close();
    final text = await response.transform(utf8.decoder).join();
    if (response.statusCode != HttpStatus.ok) {
      throw CreditsFailure(
        '${response.statusCode}',
        unknown: response.statusCode == HttpStatus.notFound,
      );
    }
    final Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException {
      throw const CreditsFailure('not JSON');
    }
    if (decoded is! Map) throw const CreditsFailure('not an object');
    return decoded;
  }

  /// The credits in a documented `/credits` answer: the cast, then the
  /// crew, each in the server's order.
  ///
  /// An answer with neither list is a failure rather than nobody: an
  /// answer that was not understood must not replace the names the title
  /// carries with an empty row. A row that cannot be read is one person
  /// lost, not the answer.
  static List<Credit> creditsIn(Map<Object?, Object?> answer) {
    final cast = answer['cast'];
    final crew = answer['crew'];
    if (cast is! List || crew is! List) {
      throw const CreditsFailure('no lists');
    }
    final images = _Images.of(answer['imageBase']);
    return distinctCredits([
      for (final row in cast)
        if (row is Map)
          if (_words((row['name'])) case final name?)
            Credit(
              name: name,
              role: CreditRole.cast,
              query: name,
              id: _personId(row['id']),
              character: _words((row['character'])),
              photo: images.face(row['photo']),
            ),
      for (final row in crew)
        if (row is Map)
          if (_words((row['name'])) case final name?)
            Credit(
              name: name,
              role: _roleOf(row['section']),
              query: name,
              id: _personId(row['id']),
              job: _words((row['job'])),
              photo: images.face(row['photo']),
            ),
    ]);
  }

  /// The person in a documented `/person` answer, or null when it has no
  /// id or no name.
  static Person? personIn(Map<Object?, Object?> answer) {
    final id = answer['id'];
    final name = _words((answer['name']));
    if (id is! int || name == null) return null;
    final images = _Images.of(answer['imageBase']);
    final sections = answer['sections'];
    return Person(
      id: id,
      name: name,
      photo: images.portrait(answer['photo']),
      born: _text(answer['born']),
      died: _text(answer['died']),
      birthplace: _words((answer['birthplace'])),
      biography: _words((answer['biography'])),
      partial: answer['partial'] == true,
      sections: [
        if (sections is List)
          for (final section in sections)
            if (section is Map) ?_sectionIn(section, images),
      ],
    );
  }

  static PersonSection? _sectionIn(Map<Object?, Object?> json, _Images images) {
    final key = _text(json['key']);
    final rows = json['titles'];
    if (key == null || rows is! List) return null;
    final seen = <(String, String)>{};
    final titles = [
      for (final row in rows)
        if (row is Map)
          if (_titleIn(row, images) case final title?)
            // The tiles of a row are told apart by id, so a title the
            // server sent twice is drawn once.
            if (seen.add((title.type, title.id))) title,
    ];
    if (titles.isEmpty) return null;
    return PersonSection(
      key: key,
      label: PersonSection.labelFor(key, _text(json['label'])),
      titles: titles,
    );
  }

  static PersonTitle? _titleIn(Map<Object?, Object?> json, _Images images) {
    final id = _text(json['id']);
    final type = _text(json['type']);
    final name = _words((json['name']));
    if (id == null || type == null || name == null) return null;
    // Only what the details screen opens: anything else is a tile that
    // leads to a page that cannot load.
    if (!creditsAskable(type: type, id: id)) return null;
    final year = json['year'];
    return PersonTitle(
      id: id,
      type: type,
      name: name,
      year: year is int ? year : null,
      poster: images.poster(json['poster']),
      role: _words((json['role'])),
    );
  }

  static String? _text(Object? value) => value is String ? value : null;

  /// A person id as a [Credit] keeps it. Only a whole number is one: the
  /// person screen asks the server by it.
  static String? _personId(Object? value) =>
      value is int && value > 0 ? '$value' : null;

  static CreditRole _roleOf(Object? section) => switch (section) {
    'directing' => CreditRole.director,
    'writing' => CreditRole.writer,
    'creating' => CreditRole.creator,
    'producing' => CreditRole.producer,
    _ => CreditRole.crew,
  };
}

/// The person id a [credit] from the server carries, or null for a name
/// out of the title's own metadata: what tells a card that opens a
/// person's page from one that can only search.
int? personIdOf(Credit credit) {
  final id = credit.id;
  return id == null ? null : int.tryParse(id);
}

/// Where an answer's pictures are: the base it names, a size the image
/// host serves, and the path of the one picture.
final class _Images {
  const _Images(this.base);

  /// Null when the answer named none, or one that is not a secure web
  /// address. Then there are no pictures, and every card draws without.
  final String? base;

  static _Images of(Object? value) {
    if (value is! String) return const _Images(null);
    final uri = Uri.tryParse(value);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      return const _Images(null);
    }
    return _Images(value.endsWith('/') ? value : '$value/');
  }

  String? face(Object? path) => _at('w185', path);
  String? portrait(Object? path) => _at('h632', path);
  String? poster(Object? path) => _at('w342', path);

  String? _at(String size, Object? path) {
    final base = this.base;
    if (base == null || path is! String || !_path.hasMatch(path)) return null;
    return '$base$size$path';
  }

  /// One file name under the root, as the image host names them. Anything
  /// else could turn the address into one on another path.
  static final RegExp _path = RegExp(r'^/[A-Za-z0-9_-]+\.[A-Za-z0-9]{2,5}$');
}
