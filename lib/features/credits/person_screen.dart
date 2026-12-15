/// Somebody who worked on a title: who they are, and their titles by what
/// they did on each.
///
/// Pushed over the details screen a name was chosen on, so Back returns to
/// that title. Everything on it comes from the xtremio-xervice server
/// (`xtremio_credits.dart`), which lists the titles in sections: what the
/// person is known for first, and appearances as themselves last. A tile
/// opens the ordinary details screen.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../core/core.dart';
import '../../shell/device_profile.dart';
import '../../shell/tv_density.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/poster_tile.dart';
import '../details/meta_details_screen.dart';
import '../discover/catalog_rows.dart';
import '../search/search_screen.dart';
import 'title_credits.dart';
import 'tmdb_logo.dart';
import 'xtremio_credits.dart';

class PersonScreen extends StatefulWidget {
  const PersonScreen({super.key, required this.id, required this.name});

  /// The person id a credit carried ([personIdOf]).
  final int id;

  /// Their name as the credit had it: the heading until the server has
  /// answered, and what to search for when it cannot.
  final String name;

  /// What the foot of the page says about where it came from. TMDB's
  /// terms ask for the credit wherever its data is shown.
  static const String sourceLine = 'Details and pictures from TMDB.';

  /// Shown while the server is still finding the rest of a long list.
  static const String fillingLine = 'Finding more of their titles…';

  /// Shown when the server lists nothing the app can open.
  static const String nothingLine = 'None of their titles can be opened here.';

  /// Shown when the server could not be asked.
  static const String failedLine = 'Their titles could not be loaded.';

  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen> {
  StreamSubscription<Person>? _filling;

  /// The latest answer. Null until the first one.
  Person? _person;

  /// The first ask failed. A later one failing leaves [_person] as it is.
  bool _failed = false;

  bool _biographyOpen = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_filling == null && !_failed) _ask();
  }

  /// Asks again after a failure.
  void _retry() {
    setState(() => _failed = false);
    _ask();
  }

  void _ask() {
    unawaited(_filling?.cancel());
    _filling = personFilling(CreditsScope.of(context), widget.id).listen(
      (person) {
        if (!mounted) return;
        setState(() => _person = person);
      },
      onError: (Object error) {
        DiagnosticsLog.info(
          'credits',
          'no person ${widget.id}: '
              '${error is CreditsFailure ? error : error.runtimeType}',
        );
        if (mounted) setState(() => _failed = true);
      },
    );
  }

  @override
  void dispose() {
    unawaited(_filling?.cancel());
    super.dispose();
  }

  void _openTitle(MetaItemPreview item) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MetaDetailsScreen(type: item.type, id: item.id),
      ),
    );
  }

  /// The text search a name opened before there was this screen: what is
  /// left when the server has nothing.
  void _search() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'search'),
        builder: (_) => SearchScreen(query: widget.name),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTv = DeviceScope.isTv(context);
    final person = _person;
    final Widget body;
    if (person == null) {
      body = _failed
          ? _Stuck(
              line: PersonScreen.failedLine,
              name: widget.name,
              onRetry: _retry,
              onSearch: _search,
            )
          : const Center(child: CircularProgressIndicator());
    } else {
      body = _titles(context, person, isTv: isTv);
    }
    if (isTv) {
      // A pushed screen has no shell around it to keep it off the panel's
      // edges.
      return TvSafeArea(child: Scaffold(body: body));
    }
    return Scaffold(
      appBar: AppBar(title: Text(person?.name ?? widget.name)),
      body: body,
    );
  }

  Widget _titles(BuildContext context, Person person, {required bool isTv}) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return PosterRows(
      key: const Key('person-titles'),
      subject: person.id,
      // A television's screen arrives with nothing on it to stand on, and
      // its rows a moment later: the first poster takes the remote. Once
      // only, so a later answer adds titles under a remote the viewer has
      // already moved.
      defaultFocus: true,
      rows: [
        for (final section in person.sections)
          PosterRow(
            // The heading alone, with no count beside it. A row is told
            // from the others by its heading, and a count that grew as a
            // long list filled in made it another row: every tile was
            // built again, and the remote lost its place.
            title: section.label,
            items: [
              for (final title in section.titles)
                MetaItemPreview({
                  'id': title.id,
                  'type': title.type,
                  'name': title.name,
                  'poster': title.poster,
                }),
            ],
            details: {
              for (final title in section.titles) title.id: ?title.caption,
            },
          ),
      ],
      onOpen: _openTitle,
      before: [
        // One sliver whatever is in it. A line that came and went as a
        // sliver of its own would shift the rows' sliver along, which
        // rebuilds every row and loses the remote its place.
        SliverToBoxAdapter(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              _PersonHeader(
                person: person,
                showName: isTv,
                biographyOpen: _biographyOpen || isTv,
                onBiography: isTv
                    ? null
                    : () => setState(() => _biographyOpen = !_biographyOpen),
              ),
              if (person.partial)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: Text(PersonScreen.fillingLine, style: quiet),
                ),
              if (person.sections.isEmpty && !person.partial)
                _Stuck(
                  line: PersonScreen.nothingLine,
                  name: person.name,
                  onSearch: _search,
                ),
            ],
          ),
        ),
      ],
      after: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(
              children: [
                const TmdbLogo(height: 14),
                const SizedBox(width: 10),
                Expanded(child: Text(PersonScreen.sourceLine, style: quiet)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Who the person is: the portrait, and beside it the name, the years, the
/// birthplace and a few lines about them.
class _PersonHeader extends StatelessWidget {
  const _PersonHeader({
    required this.person,
    required this.showName,
    required this.biographyOpen,
    required this.onBiography,
  });

  final Person person;

  /// A phone has the name in its app bar. A television has no bar.
  final bool showName;

  /// Whether the lines about them are drawn whole. A phone starts with
  /// three and a tap opens the rest. A television has nothing to tap with
  /// that the rows do not want, so it draws them whole.
  final bool biographyOpen;
  final VoidCallback? onBiography;

  static const double portraitWidth = 96;
  static const double portraitHeight = 144;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final facts = [?person.years, ?person.birthplace].join(' · ');
    final biography = person.biography;
    final about = biography == null
        ? null
        : Text(
            biography,
            maxLines: biographyOpen ? 12 : 3,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          // The box is the portrait's before it arrives and when there is
          // none.
          SizedBox(
            width: portraitWidth,
            height: portraitHeight,
            child: PosterImage(
              url: person.photo,
              fallbackIcon: Icons.person_outline,
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              spacing: 4,
              children: [
                if (showName)
                  Text(
                    person.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleLarge,
                  ),
                if (facts.isNotEmpty) Text(facts, style: quiet),
                if (about != null)
                  onBiography == null
                      ? about
                      : Semantics(
                          button: true,
                          expanded: biographyOpen,
                          child: InkWell(onTap: onBiography, child: about),
                        ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The page with no titles on it: why, and what the viewer can do instead.
class _Stuck extends StatelessWidget {
  const _Stuck({
    required this.line,
    required this.name,
    required this.onSearch,
    this.onRetry,
  });

  final String line;
  final String name;
  final VoidCallback onSearch;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        EmptyState(icon: Icons.person_search_outlined, title: line),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (onRetry case final onRetry?)
              FilledButton(
                // The one thing to press on a television's screen.
                autofocus: DeviceScope.isTv(context),
                onPressed: onRetry,
                child: const Text('Try again'),
              ),
            OutlinedButton(
              autofocus: onRetry == null && DeviceScope.isTv(context),
              onPressed: onSearch,
              child: Text('Search for $name'),
            ),
          ],
        ),
      ],
    ),
  );
}
