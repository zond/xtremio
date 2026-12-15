import 'package:material_ui/material_ui.dart';

/// TMDB's logo, as TMDB supplies it, beside the words that credit it.
///
/// TMDB's terms ask an app that shows its data to carry the logo, unaltered
/// and less prominent than the app's own marks. So it is small, it keeps its
/// own colours on any theme, and it only ever sits next to a line of text.
///
/// The picture is `assets/tmdb/tmdb.png`, drawn once from TMDB's own
/// `assets/tmdb/tmdb.svg` (kept beside it, not bundled). The app has no SVG
/// renderer, and one picture is not a reason to add one.
class TmdbLogo extends StatelessWidget {
  const TmdbLogo({super.key, this.height = 16});

  /// The bundled picture.
  static const String asset = 'assets/tmdb/tmdb.png';

  /// The logo is 570 by 244: a little over twice as wide as it is tall.
  static const double aspect = 570 / 244;

  /// How tall to draw it. The width follows from [aspect].
  final double height;

  @override
  Widget build(BuildContext context) => Image.asset(
    asset,
    height: height,
    width: height * aspect,
    fit: BoxFit.contain,
    filterQuality: FilterQuality.medium,
    semanticLabel: 'TMDB',
  );
}
