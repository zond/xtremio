import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xtremio/features/credits/tmdb_logo.dart';

/// The picture [TmdbLogo] draws is in the build, is TMDB's logo in its own
/// colours, and has the shape the widget lays it out to.
void main() {
  Future<ui.Image> bundled(WidgetTester tester) async {
    final image = await tester.runAsync(() async {
      final data = await rootBundle.load(TmdbLogo.asset);
      final codec = await ui.instantiateImageCodec(data.buffer.asUint8List());
      return (await codec.getNextFrame()).image;
    });
    return image!;
  }

  testWidgets('the logo is bundled, and as wide for its height as the '
      'widget says', (tester) async {
    final image = await bundled(tester);
    expect(image.width / image.height, closeTo(TmdbLogo.aspect, 0.01));
    // Enough pixels for the largest it is drawn (20 tall) on a 3x screen.
    expect(image.height, greaterThanOrEqualTo(60));
  });

  testWidgets('it is TMDB\'s own colours on nothing: green at the left, '
      'blue at the right, clear between the shapes', (tester) async {
    final image = await bundled(tester);
    final bytes = (await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawStraightRgba),
    ))!;
    List<int> at(double fx, double fy) {
      final x = (fx * (image.width - 1)).round();
      final y = (fy * (image.height - 1)).round();
      final i = (y * image.width + x) * 4;
      return [for (var k = 0; k < 4; k++) bytes.getUint8(i + k)];
    }

    // The lower pill, near its left end: TMDB's #90cea1 end of the sweep.
    final left = at(0.08, 0.78);
    expect(left[3], 255);
    expect(left[0], closeTo(0x8a, 24));
    expect(left[1], closeTo(0xcd, 16));
    expect(left[2], closeTo(0xa4, 24));
    // The upper pill, near its right end: the #00b3e5 end.
    final right = at(0.95, 0.22);
    expect(right[3], 255);
    expect(right[0], lessThan(0x30));
    expect(right[2], greaterThan(0xd0));
    // Between the two rows of shapes there is nothing, so the page shows
    // through: the logo is not on a plate of its own.
    expect(at(0.5, 0.5)[3], 0);
  });

  testWidgets('drawn at a height, it takes the width that goes with it', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Center(child: TmdbLogo(height: 20))),
    );
    final size = tester.getSize(find.byType(TmdbLogo));
    expect(size.height, 20);
    expect(size.width, closeTo(20 * TmdbLogo.aspect, 0.01));
    expect(tester.widget<Image>(find.byType(Image)).semanticLabel, 'TMDB');
  });

  // Not a check: a picture to look at. Set CC_SHOTS to a directory and the
  // logo is drawn beside its line on the app's dark theme and saved there.
  testWidgets('a picture of the logo beside its line', (tester) async {
    final dir = Platform.environment['CC_SHOTS'];
    if (dir == null) return;
    final key = GlobalKey();
    await tester.runAsync(() async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Center(
              child: RepaintBoundary(
                key: key,
                child: Container(
                  color: const Color(0xFF121212),
                  padding: const EdgeInsets.all(16),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TmdbLogo(height: 14),
                      SizedBox(width: 10),
                      Text('Details and pictures from TMDB.'),
                      SizedBox(width: 40),
                      TmdbLogo(height: 20),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await precacheImage(
        const AssetImage(TmdbLogo.asset),
        tester.element(find.byType(TmdbLogo).first),
      );
      await tester.pump();
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      File('$dir/logo-in-app.png').writeAsBytesSync(png!.buffer.asUint8List());
    });
  });
}
