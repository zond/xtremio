/// The whole of "More like this" behind the row: ask, guard, remember.
///
/// A row on a title asks this one question -- *what is like this?* -- and
/// everything that can go wrong with the answer is answered here with an
/// empty list. A server that is busy or unreachable, a title it does not
/// know, a catalogue that did not answer: all of them are a title with no
/// row under it, which is the same thing a film nothing resembles looks
/// like. **Nothing in this file throws.** The For you row does need to
/// tell a failure from an empty answer, so `suggestionsFor` answers a
/// failure with null.
///
/// The order is deliberate and it is the whole design:
///
/// 1. **What was answered before, if anything was.** The first answer is
///    the answer, for the life of the install (`SimilarMemory`) -- the
///    same model asked twice agrees with itself about half the time, and a
///    row that reshuffles on every visit is one nobody can point at. Only
///    an answer to the newest question this build knows of is that final
///    (`similarQuestionVersion`). An answer to an older one is shown, and
///    the server is asked once a day whether it has the newer.
/// 2. **The server, once per title per install.** It asks the model once
///    per title for everybody and keeps that answer, so this is the second
///    of two caches and usually a read. Only `movie` and `series` are
///    asked about -- the server takes nothing else, and a type it would
///    refuse is not worth a request to be told so.
/// 3. **The guard**, which is not optional and is documented where it
///    lives (`similar_resolver.dart`).
///
/// There is no way past any of it. A viewer who dislikes a row has no
/// "ask again": the server's answer is everybody's, and a re-ask anybody
/// could send would re-bill a title without end and replace the answer
/// for every other install.
///
/// What the row itself does with the result (how many it shows, what a reason
/// looks like on a television) is not here. This hands back catalogue items and
/// the model's sentence about each.
library;

import '../../core/core.dart';
import 'similar_resolver.dart';
import 'similar_titles.dart';
import 'xtremio_similar_titles.dart';

final class MoreLikeThis {
  MoreLikeThis({
    required this.prefs,
    SimilarTitlesProvider? provider,
    this.search = cinemetaSearch,
    this.now = _wallClock,
  }) : provider = provider ?? XtremioSimilarTitles();

  static DateTime _wallClock() => DateTime.now();

  /// Where the remembered answers live.
  final AppPrefs prefs;

  /// Where a title nobody on this device has asked about is asked. A test
  /// hands one that answers without a network; nothing else does.
  final SimilarTitlesProvider provider;

  /// How a suggestion is checked against a catalogue. Injected for the same
  /// reason and in the same shape as `PlaybackScope.dhtStatus`.
  final CatalogueSearch search;

  /// The time, for when a provisional answer was last checked. A parameter
  /// so a test can move it.
  final DateTime Function() now;

  /// The types the server answers for: Stremio's own `movie` and `series`.
  static const Set<String> _askable = {'movie', 'series'};

  /// Titles like the item [id] of [type] on screen.
  ///
  /// Empty is an ordinary answer, and every failure is one. A [type] other
  /// than `movie` or `series` is empty without asking anybody, and nothing
  /// is remembered about it.
  Future<List<SimilarTitle>> forItem({
    required String type,
    required String id,
  }) async {
    if (!_askable.contains(type)) return const [];
    // The suggestions are remembered across restarts and the *resolution*
    // is not: it is a handful of searches against whatever the catalogues
    // hold today, and a poster that changed is a poster that should change.
    final suggestions = await suggestionsFor(type: type, id: id) ?? const [];
    return resolveSuggestions(suggestions, subjectId: id, search: search);
  }

  /// What the model said about this title: off the preferences file when
  /// this device holds the answer, off the server when it does not, and null
  /// when the ask failed and nothing is held. An answer with nothing in it is
  /// an empty list. Unresolved: the For you row ranks these before it asks
  /// the catalogue about the best of them.
  ///
  /// A held answer to an older question is not the last word
  /// ([SimilarAnswer.dueAt]): the server is asked again, and what it gives
  /// replaces the row, stamped with the question it says it answers. If it
  /// cannot be asked, the held answer is still the row.
  Future<List<SuggestedTitle>?> suggestionsFor({
    required String type,
    required String id,
  }) async {
    final held = prefs.similarSuggestions.answerFor(type: type, id: id);
    if (held != null && !held.dueAt(now().millisecondsSinceEpoch)) {
      return held.suggestions;
    }
    final SimilarReply answered;
    try {
      answered = await provider.suggest(type: type, id: id);
    } on SimilarTitlesFailure catch (failure) {
      // Which failure it was, so that a row that never appears has an
      // explanation a week later.
      DiagnosticsLog.info(
        'similar',
        'no suggestions for $type $id: '
            '${failure.trouble.describe}${failure.detail == null ? '' : ' (${failure.detail})'}',
      );
      return held?.suggestions;
    } on Object catch (error) {
      // A provider that threw something else is still just a row that
      // does not appear.
      DiagnosticsLog.info(
        'similar',
        'no suggestions for $type $id: ${error.runtimeType}',
      );
      return held?.suggestions;
    }
    // Written down even when it is empty: an answer with nothing in it is
    // an answer, and the server would only say it again.
    await prefs.setSimilarSuggestions(
      prefs.similarSuggestions.remembering(
        type: type,
        id: id,
        suggestions: answered.titles,
        askedAs: answered.version,
        checkedAt: now().millisecondsSinceEpoch,
      ),
    );
    return answered.titles;
  }
}
