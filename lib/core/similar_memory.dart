/// What a model answered when it was asked what a title is like, and where
/// that answer is kept.
///
/// "More like this" is asked of the xtremio-xervice server. It asks a model
/// once per title and keeps that answer for everybody. The same model asked the
/// same question twice agrees with itself about half the time
/// (`tool/recommendations/README.md`, the `consistent` column). A row that
/// changed every time a title was opened would be a row nobody could point at.
/// **The first answer is the answer**, and this is the device's copy of it. It
/// is written down under the title it was asked about and read back for the
/// life of the install, so a title reaches the server once per install. What is
/// stored is the *model's* answer (titles and years) rather than the catalogue
/// items it resolved to. The resolution is a lookup against whatever the
/// catalogues hold now; it is cheap, and it is the half that is allowed to
/// change when a poster does.
///
/// Nothing here is a claim that a suggestion is real. A model invents films:
/// one invented twenty out of seventy-one in the measurements. Every stored row
/// goes through the same guard on the way to the screen (`resolveSuggestions`),
/// so an invented title is stored, resolves to nothing, and costs one search.
///
/// The one thing allowed to replace an answer is a newer *question*. Every row
/// carries the version of the wording the server says it came from
/// ([SimilarAnswer.askedAs]). A row from an older question than the newest this
/// build knows of ([similarQuestionVersion]) is still shown, and the server is
/// asked again for it once a day until it has the newer answer
/// ([SimilarAnswer.dueAt]). Without that, a change to the wording would reach
/// only fresh installs.
library;

import 'package:flutter/foundation.dart';

/// The newest version of the question this build knows the server to ask.
///
/// A kept answer is the answer for the life of the install once it is an
/// answer to this question or a later one. That makes the row point-at-able,
/// and it is also a trap: a change to the wording is a change nobody who has
/// already opened a title ever sees. So an answer to an *older* question is
/// only provisional ([SimilarAnswer.settled]).
///
/// The stamp on a row is not this number. It is the version the server named
/// in the answer it gave, because the server
/// (`xtremio-xervice/functions/similar.js`) serves what it has: after its
/// `QUESTION_VERSION` goes up it keeps handing out the old answer to a title
/// until its own pass has asked the new question, and a server that has not
/// been deployed yet knows nothing of the new question at all. Stamping this
/// number on whatever came back would call that old answer new and keep it
/// for good.
///
/// Version 1 is the first question that asks about television as well as
/// film. Version 2 sends what Wikipedia and Wikidata hold about the title
/// beside its name. The film-only question that shipped before either wrote
/// no stamp at all, and an unstamped row reads back as 0.
///
/// **Bump this when the server's `QUESTION_VERSION` bumps.** Otherwise a
/// device that already holds an answer never looks for the new one.
/// `test/core/similar_memory_test.dart` reads the server's constant and fails
/// while the two disagree.
const int similarQuestionVersion = 2;

/// How long a provisional answer is left alone before the server is asked
/// again whether it has a newer one.
///
/// A day: the server's pass works through at most a couple of thousand titles
/// a day, so asking on every visit would mostly be told the same thing.
const Duration similarRecheck = Duration(days: 1);

/// Which catalogue a suggestion is to be looked for in.
///
/// A model asked for films like one film answers with television too, and is
/// right to. Asked what is like *Wave Twisters*, it named *Æon Flux*, which is
/// a series, and the app plays series. So the kind travels with the suggestion
/// rather than being taken from whatever the viewer is looking at.
enum SuggestedKind {
  film('film', 'movie'),
  series('series', 'series');

  const SuggestedKind(this.stored, this.catalogType);

  /// The word written to the preferences file, and the one a model is
  /// understood to have used when it volunteers a kind.
  final String stored;

  /// The `type` in an addon's catalogue path (`/catalog/{type}/...`), which
  /// is stremio's own vocabulary and not this enum's.
  final String catalogType;

  /// [stored] read back, or what a model called it. Null for anything else,
  /// including nothing at all, which is the ordinary case.
  static SuggestedKind? parse(Object? value) => switch (value) {
    'film' || 'movie' => SuggestedKind.film,
    'series' || 'tv' || 'show' || 'tv series' => SuggestedKind.series,
    _ => null,
  };
}

/// One thing a model named: a title, the year it puts on it, and why.
///
/// [year] is not decoration and it is not optional. Searching an invented title
/// does not fail; it answers with a real, unrelated film. That is how *The
/// Otherside (2022)*, which does not exist, resolved happily to a 2008 film and
/// a 2013 one. The year is the only thing in the answer that can tell those
/// apart from a hit, so a suggestion that names no year is not one this can
/// use.
@immutable
final class SuggestedTitle {
  const SuggestedTitle({
    required this.title,
    required this.year,
    required this.why,
    this.kind,
  });

  /// The title as the model wrote it, un-normalised. Matching normalises
  /// both sides ([resolveSuggestions]); this is kept as it came so that a
  /// stored answer can be read by a person.
  final String title;

  /// The year the model put on it. Matched within a year either way,
  /// because release years genuinely differ by one between a festival and
  /// a country, and by more than one only when the answer is wrong.
  final int year;

  /// The model's own sentence about the connection, in a dozen words or
  /// so. Kept because a row of posters says nothing about why they are
  /// there, and because the reason is what a viewer judges the row by.
  final String why;

  /// Which catalogue to look in. The schema asks for it now, so an answer to
  /// the current question states one. Null is what a word [SuggestedKind.parse]
  /// does not know reads back as, and what every row stored before the schema
  /// asked reads as; see [resolveSuggestions] for what happens then.
  final SuggestedKind? kind;

  /// The row as it is written to the preferences file. The kind is written
  /// only when there is one, so a file someone reads does not claim the
  /// model said "film" when it said nothing.
  Map<String, Object> toJson() => {
    'title': title,
    'year': year,
    'why': why,
    'kind': ?kind?.stored,
  };

  /// One stored row, or null when it is not one this build can use: no title,
  /// no year, a value of the wrong type. A row that cannot be read is dropped,
  /// never a failed load. The worst it costs is one request to the server the
  /// next time the title is opened.
  static SuggestedTitle? fromJson(Object? json) {
    if (json is! Map) return null;
    final title = json['title'];
    final year = json['year'];
    if (title is! String || title.trim().isEmpty) return null;
    if (year is! int) return null;
    final why = json['why'];
    return SuggestedTitle(
      title: title.trim(),
      year: year,
      why: why is String ? why.trim() : '',
      kind: SuggestedKind.parse(json['kind']),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SuggestedTitle &&
      other.title == title &&
      other.year == year &&
      other.why == why &&
      other.kind == kind;

  @override
  int get hashCode => Object.hash(title, year, why, kind);

  @override
  String toString() => 'SuggestedTitle($title, $year, ${kind?.stored})';
}

/// Every answer that has been kept, most recently asked first.
@immutable
final class SimilarMemory {
  const SimilarMemory(this.entries);

  /// Nothing asked yet: a fresh install, and what an unreadable stored
  /// value reads as.
  static const SimilarMemory empty = SimilarMemory(<SimilarAnswer>[]);

  /// One per title asked about. The order is recency and nothing reads it
  /// as anything else, so [remembering] is free to move what it touches to
  /// the front.
  final List<SimilarAnswer> entries;

  /// How many titles are remembered. At ten suggestions each and a few hundred
  /// bytes a row, this is a couple of hundred kilobytes at the very most,
  /// against a preferences file that is otherwise a few kilobytes. What falls
  /// off the end is the title asked about longest ago, and all it costs is
  /// being asked again.
  static const int limit = 128;

  /// The row kept for [id] of [type], or null when nothing was ever
  /// answered about it.
  ///
  /// A row with an empty list is a *value*: the model answered and nothing it
  /// named survived parsing. Asking again would cost a call to be told the
  /// same thing, so null and empty are kept apart here the way they are
  /// everywhere else in this file.
  ///
  /// Whether the row is the last word is the row's to say
  /// ([SimilarAnswer.settled], [SimilarAnswer.dueAt]). A viewer who opened a
  /// series while the question was film-only has ten films written down under
  /// it; that row is found here, and is due to be asked about again.
  SimilarAnswer? answerFor({required String type, required String id}) {
    for (final entry in entries) {
      if (entry.type == type && entry.id == id) return entry;
    }
    return null;
  }

  /// This memory with [suggestions] written in under [type] and [id], moved
  /// to the front, and the oldest row dropped once [limit] is past.
  ///
  /// [askedAs] is the question the server says they answer, and [checkedAt]
  /// when it said so, in milliseconds since the epoch.
  ///
  /// The row this replaces goes whatever it was stamped with, so a title has
  /// one row however often it is asked about.
  SimilarMemory remembering({
    required String type,
    required String id,
    required List<SuggestedTitle> suggestions,
    required int askedAs,
    required int checkedAt,
  }) {
    final kept = [
      for (final entry in entries)
        if (!(entry.type == type && entry.id == id)) entry,
    ];
    return SimilarMemory(
      [
        SimilarAnswer(
          type: type,
          id: id,
          suggestions: suggestions,
          askedAs: askedAs,
          checkedAt: checkedAt,
        ),
        ...kept,
      ].take(limit).toList(growable: false),
    );
  }

  List<Map<String, Object>> toJson() => [
    for (final entry in entries) entry.toJson(),
  ];

  /// The stored value read back, dropping every row this build cannot
  /// read. A value that is not a list at all is [empty].
  static SimilarMemory fromJson(Object? json) {
    if (json is! List) return empty;
    final entries = <SimilarAnswer>[];
    for (final row in json) {
      final entry = SimilarAnswer.fromJson(row);
      if (entry != null) entries.add(entry);
    }
    return entries.isEmpty ? empty : SimilarMemory(entries);
  }

  @override
  bool operator ==(Object other) =>
      other is SimilarMemory && listEquals(other.entries, entries);

  @override
  int get hashCode => Object.hashAll(entries);
}

/// What one title was answered with.
@immutable
final class SimilarAnswer {
  const SimilarAnswer({
    required this.type,
    required this.id,
    required this.suggestions,
    required this.askedAs,
    this.checkedAt = 0,
  });

  /// The meta item's own `type` (`movie`, `series`), which is half the key
  /// because ids are only unique within one.
  final String type;

  /// The meta item's id -- the film that was asked about, not any of the
  /// films in the answer.
  final String id;

  /// What the model named, in the order it named them. Possibly empty; see
  /// [SimilarMemory.forItem].
  final List<SuggestedTitle> suggestions;

  /// Which question the server said these answer.
  ///
  /// Zero for a row written before there was a stamp, which is the
  /// film-only question, and for an answer that named no version.
  final int askedAs;

  /// When the server last gave this answer, in milliseconds since the epoch.
  /// Zero for a row written before this was kept, which is long ago.
  final int checkedAt;

  /// Whether this is the answer for the life of the install: an answer to
  /// the newest question this build knows of, or to a later one.
  bool get settled => askedAs >= similarQuestionVersion;

  /// Whether the server should be asked about this title again at [now]
  /// (milliseconds since the epoch): the answer is to an older question and
  /// it has been [similarRecheck] since the server last gave it.
  ///
  /// A [checkedAt] in the future, which a clock set back leaves behind, is
  /// due: waiting for the clock to catch up could be waiting for years.
  bool dueAt(int now) {
    if (settled) return false;
    final since = now - checkedAt;
    return since < 0 || since >= similarRecheck.inMilliseconds;
  }

  Map<String, Object> toJson() => {
    'type': type,
    'id': id,
    'asked': askedAs,
    'checked': checkedAt,
    'films': [for (final suggestion in suggestions) suggestion.toJson()],
  };

  /// One stored row, or null when it names no title or no id, since nothing
  /// could be looked up by such a row.
  ///
  /// A row with no `asked`, or one whose `asked` is not a number, is version 0,
  /// and one with no `checked` was last checked at 0. Such a row is not
  /// dropped: it is still something to show while the server is asked again.
  static SimilarAnswer? fromJson(Object? json) {
    if (json is! Map) return null;
    final type = json['type'];
    final id = json['id'];
    if (type is! String || id is! String) return null;
    final films = json['films'];
    final suggestions = <SuggestedTitle>[];
    if (films is List) {
      for (final film in films) {
        final suggestion = SuggestedTitle.fromJson(film);
        if (suggestion != null) suggestions.add(suggestion);
      }
    }
    final asked = json['asked'];
    final checked = json['checked'];
    return SimilarAnswer(
      type: type,
      id: id,
      suggestions: List.unmodifiable(suggestions),
      askedAs: asked is int ? asked : 0,
      checkedAt: checked is int ? checked : 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is SimilarAnswer &&
      other.type == type &&
      other.id == id &&
      other.askedAs == askedAs &&
      other.checkedAt == checkedAt &&
      listEquals(other.suggestions, suggestions);

  @override
  int get hashCode =>
      Object.hash(type, id, askedAs, checkedAt, Object.hashAll(suggestions));
}
