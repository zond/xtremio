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
import '../../widgets/focusable_tile.dart';
import '../../widgets/poster_tile.dart';
import '../../widgets/tv_ladder.dart';
import '../details/meta_details_screen.dart';
import '../discover/catalog_rows.dart';
import '../search/search_screen.dart';
import 'title_credits.dart';
import 'tmdb_logo.dart';
import 'xtremio_credits.dart';

class PersonScreen extends StatefulWidget {
  const PersonScreen({
    super.key,
    required this.id,
    required this.name,
    this.now = DateTime.now,
  });

  /// What the date is, for telling a title that is out from one still to
  /// come ([PersonSection.inViewingOrder]). A parameter so a test says.
  final DateTime Function() now;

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
          : _Waiting(name: widget.name, showName: isTv);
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
    final thisYear = widget.now().year;
    final sections = [
      for (final section in person.sections)
        (section, section.inViewingOrder(thisYear: thisYear)),
    ];
    // Nothing to stand on below the header: the search the page offers
    // takes the remote, and the header is only passed through.
    final stuck = person.sections.isEmpty && !person.partial;
    return PosterRows(
      key: const Key('person-titles'),
      subject: person.id,
      // Every poster here is fetched for the first time as the page opens.
      namesWhilePending: true,
      // Posters with room under them for what the person did.
      roomy: true,
      rows: [
        for (final (section, titles) in sections)
          PosterRow(
            // The heading alone, with no count beside it. A row is told
            // from the others by its heading, and a count that grew as a
            // long list filled in made it another row: every tile was
            // built again, and the remote lost its place.
            title: section.label,
            items: [
              for (final title in titles)
                MetaItemPreview({
                  'id': title.id,
                  'type': title.type,
                  'name': title.name,
                  'poster': title.poster,
                }),
            ],
            // The year on a line of its own, and what they did under it.
            // A row with no title that says more than its heading has no
            // second line at all.
            details: {
              for (final title in titles)
                if (title.year case final year?) title.id: '$year',
            },
            notes: {
              for (final title in titles) title.id: ?section.roleOf(title),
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
                // A television's page opens with the remote here, so it
                // opens showing who this is. The first poster had it once,
                // and coming to rest there scrolled the name off the top
                // of a page that had no way back up to it.
                takesRemote: isTv,
                startsHere: !stuck,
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
    this.takesRemote = false,
    this.startsHere = false,
  });

  final Person person;

  /// The portrait is a stop for a remote, on the rung over the rows of
  /// titles ([PosterRows.aboveTheRows]): up from the first row comes here
  /// and brings the whole header back on screen, and down or select goes
  /// to the titles.
  ///
  /// The portrait and not the header's whole width. A row of posters
  /// takes a remote that arrives from above on the poster under where it
  /// came from, and under the middle of the header is the middle of the
  /// row. Under the portrait is the first poster.
  final bool takesRemote;

  /// The remote starts on the portrait when the page is built.
  final bool startsHere;

  /// A phone has the name in its app bar. A television has no bar.
  final bool showName;

  /// Whether the lines about them are drawn whole. A phone starts with
  /// the few that fit beside the portrait and a tap opens the rest
  /// ([_Biography]). A television has nothing to tap with that the rows
  /// do not want, so it draws them whole.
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
    final biography = person.biographyShown;
    final onBiography = this.onBiography;
    final about = biography == null
        ? null
        : onBiography == null
        ? Text(
            biography,
            maxLines: 12,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall,
          )
        : _Biography(text: biography, open: biographyOpen, onTap: onBiography);
    // The box is the portrait's before it arrives and when there is none.
    final portrait = SizedBox(
      width: portraitWidth,
      height: portraitHeight,
      child: PosterImage(url: person.photo, fallbackIcon: Icons.person_outline),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 16,
        children: [
          takesRemote
              ? TvLadderRow(
                  level: PosterRows.aboveTheRows,
                  // Select has nothing of its own to do on a picture, so
                  // it does what down does: on to the titles.
                  advanceOnSelect: true,
                  child: FocusableTile(
                    onTap: () {},
                    defaultFocus: startsHere,
                    child: Semantics(
                      label: person.name,
                      image: true,
                      child: portrait,
                    ),
                  ),
                )
              : portrait,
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
                ?about,
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The lines about a person on a phone: the first few, and a word under
/// them that opens the rest.
///
/// **Shut, it ends at a word, and says there is more.** It was three
/// lines cut where the third ran out, mid-word, behind an ellipsis: nothing
/// said the rest was a tap away, and the room beside the portrait was
/// half empty. Shut is [shutLines] lines, which with the word under them
/// is the portrait's height, cut back to the last whole word that fits.
/// A text that fits whole has no word under it and takes no tap.
class _Biography extends StatelessWidget {
  const _Biography({
    required this.text,
    required this.open,
    required this.onTap,
  });

  final String text;
  final bool open;
  final VoidCallback onTap;

  static const int shutLines = 5;

  /// The word under the lines, shut and open.
  static const String more = 'More';
  static const String less = 'Less';

  /// [text] cut to the last whole word that leaves it, with the mark that
  /// it goes on, within [shutLines] lines of [width]. Null when it fits
  /// whole.
  static String? _shut(
    String text,
    TextStyle style,
    double width,
    TextScaler scaler,
    TextDirection direction,
  ) {
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: direction,
      textScaler: scaler,
      maxLines: shutLines,
    )..layout(maxWidth: width);
    try {
      if (!painter.didExceedMaxLines) return null;
      // The last letter the lines hold, then back a word at a time until
      // the words and the mark after them fit.
      var end = painter
          .getPositionForOffset(Offset(width, painter.height - 1))
          .offset
          .clamp(0, text.length);
      while (end > 0) {
        end = text.lastIndexOf(' ', end - 1);
        if (end <= 0) break;
        final cut = '${text.substring(0, end).trimRight()} …';
        painter
          ..text = TextSpan(text: cut, style: style)
          ..layout(maxWidth: width);
        if (!painter.didExceedMaxLines) return cut;
      }
      // One word longer than five lines: the lines' own cut will do.
      return text;
    } finally {
      painter.dispose();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = DefaultTextStyle.of(context).style
        .merge(theme.textTheme.bodySmall);
    return LayoutBuilder(
      builder: (context, constraints) {
        final shut = _shut(
          text,
          style,
          constraints.maxWidth,
          MediaQuery.textScalerOf(context),
          Directionality.of(context),
        );
        if (shut == null) return Text(text, style: style);
        return Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            onTap: onTap,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  open ? text : shut,
                  maxLines: open ? null : shutLines,
                  overflow: open ? null : TextOverflow.ellipsis,
                  style: style,
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Text(
                    open ? less : more,
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// The page before the server has answered: who it will be about, and
/// that it is on its way.
class _Waiting extends StatelessWidget {
  const _Waiting({required this.name, required this.showName});

  final String name;

  /// As [_PersonHeader.showName]: a phone has the name in its app bar.
  final bool showName;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (showName)
        Padding(
          // Where the header will draw it.
          padding: const EdgeInsets.fromLTRB(
            16 + _PersonHeader.portraitWidth + 16,
            8,
            16,
            8,
          ),
          child: Text(
            name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.titleLarge,
          ),
        ),
      const Expanded(child: Center(child: CircularProgressIndicator())),
    ],
  );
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
