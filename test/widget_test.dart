import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_vector_graphics/qr_vector_graphics.dart';

/// Shows [child] in a repaint boundary and returns its pixels as RGBA, with
/// the image width.
///
/// The key stays the same, so that showing another [QrVectorGraphic]
/// updates the one already shown instead of replacing it.
final _key = GlobalKey();

Future<(ByteData, int)> _render(
  WidgetTester tester,
  Widget child, {
  double pixelRatio = 1,
}) async {
  final key = _key;
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFFFF0000),
        child: Center(
          child: RepaintBoundary(key: key, child: child),
        ),
      ),
    ),
  );
  // VectorGraphic decodes asynchronously, then paints.
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pump();
  final boundary =
      key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    final width = image.width;
    image.dispose();
    return (data!, width);
  }))!;
}

/// The RGBA colour at pixel [x], [y].
int _pixel(ByteData rgba, int width, int x, int y) =>
    rgba.getUint32((y * width + x) * 4);

void main() {
  final qr = QrEncoder.encode('https://example.com/qr_vector_graphics');
  final side = qr.size + 8;

  for (final strategy in RenderingStrategy.values) {
    testWidgets('every module, at 4 pixels per module, ${strategy.name}', (
      tester,
    ) async {
      final (rgba, width) = await _render(
        tester,
        QrVectorGraphic(qr, width: side * 4.0, strategy: strategy),
      );
      expect(width, side * 4);
      for (var r = 0; r < side; r++) {
        for (var c = 0; c < side; c++) {
          final inside = r >= 4 && c >= 4 && r < qr.size + 4 && c < qr.size + 4;
          final dark = inside && qr.isDark(r - 4, c - 4);
          for (final (dy, dx) in [(0, 0), (0, 3), (3, 0), (3, 3), (1, 2)]) {
            expect(
              _pixel(rgba, width, c * 4 + dx, r * 4 + dy),
              dark ? 0x000000FF : 0xFFFFFFFF,
              reason: 'module ($r, $c)',
            );
          }
        }
      }
    });

    testWidgets(
      'no seams between modules at a fractional scale, ${strategy.name}',
      (tester) async {
        const scale = 3.3;
        final (rgba, width) = await _render(
          tester,
          QrVectorGraphic(
            qr,
            width: side * scale,
            strategy: strategy,
            snapToPixels: false,
          ),
        );
        // Unsnapped, module edges fall inside pixels; where a dark module
        // touches the dark module below it, the edge must still be dark.
        var edges = 0;
        for (var r = 0; r + 1 < qr.size; r++) {
          for (var c = 0; c < qr.size; c++) {
            if (!qr.isDark(r, c) || !qr.isDark(r + 1, c)) continue;
            final x = ((c + 4 + 0.5) * scale).floor();
            final y = ((r + 5) * scale).floor();
            for (final py in [y - 1, y, y + 1]) {
              final red = _pixel(rgba, width, x, py) >> 24;
              expect(red, lessThan(16), reason: 'edge below module ($r, $c)');
            }
            edges++;
          }
        }
        expect(edges, greaterThan(100));
      },
    );

    for (final (dpr, width, height) in [
      (1.0, 240.0, null),
      (2.625, 240.0, null),
      (3.0, 201.3, null),
      (2.0, 300.0, 180.0),
    ]) {
      testWidgets(
        'whole device pixels per module at ${width}x${height ?? width}, '
        'pixel ratio $dpr, ${strategy.name}',
        (tester) async {
          tester.view.devicePixelRatio = dpr;
          addTearDown(tester.view.reset);
          final (rgba, imageWidth) = await _render(
            tester,
            QrVectorGraphic(
              qr,
              width: width,
              height: height,
              strategy: strategy,
            ),
            pixelRatio: dpr,
          );
          final boxWidth = width, boxHeight = height ?? width;
          // The widget keeps the size it was given.
          expect(imageWidth, (boxWidth * dpr).ceil());
          expect(
            tester.getSize(find.byType(QrVectorGraphic)),
            Size(boxWidth, boxHeight),
          );

          final module = (min(boxWidth, boxHeight) * dpr / side).floor();
          final symbol = module * side;
          final left = ((boxWidth * dpr - symbol) / 2).floor();
          final top = ((boxHeight * dpr - symbol) / 2).floor();
          // A box that is not a whole number of device pixels covers its last
          // column and row only partly; check the whole pixels.
          for (var y = 0; y < (boxHeight * dpr).floor(); y++) {
            for (var x = 0; x < (boxWidth * dpr).floor(); x++) {
              final c = (x - left) ~/ module, r = (y - top) ~/ module;
              final inSymbol = x >= left && y >= top && c < side && r < side;
              final dark =
                  inSymbol &&
                  r >= 4 &&
                  c >= 4 &&
                  r < qr.size + 4 &&
                  c < qr.size + 4 &&
                  qr.isDark(r - 4, c - 4);
              final expected = !inSymbol
                  ? 0xFFFFFFFF // the margin has the light colour
                  : dark
                  ? 0x000000FF
                  : 0xFFFFFFFF;
              final actual = _pixel(rgba, imageWidth, x, y);
              if (actual != expected) {
                fail(
                  'Pixel ($x, $y), module ($r, $c): '
                  '${actual.toRadixString(16)}, expected '
                  '${expected.toRadixString(16)}',
                );
              }
            }
          }
        },
      );
    }
  }

  testWidgets('a transparent background shows what is behind', (tester) async {
    final (rgba, width) = await _render(
      tester,
      QrVectorGraphic(
        qr,
        width: side * 2.0,
        darkColor: const Color(0xFF0000FF),
        lightColor: null,
      ),
    );
    expect(_pixel(rgba, width, 1, 1) & 0xFF, 0, reason: 'transparent');
    // The top-left module of the symbol is dark (a finder pattern).
    expect(_pixel(rgba, width, 9, 9), 0x0000FFFF);
  });

  testWidgets('a new symbol or colour redraws', (tester) async {
    final (before, width) = await _render(
      tester,
      QrVectorGraphic(qr, width: side * 2.0),
    );
    final (after, _) = await _render(
      tester,
      QrVectorGraphic(
        qr,
        width: side * 2.0,
        darkColor: const Color(0xFF00FF00),
      ),
    );
    expect(_pixel(before, width, 9, 9), 0x000000FF);
    expect(_pixel(after, width, 9, 9), 0x00FF00FF);
  });

  testWidgets('below one device pixel per module, the symbol fills the box', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (rgba, width) = await _render(
      tester,
      QrVectorGraphic(qr, width: side * 0.8),
    );
    expect(width, (side * 0.8).ceil());
    // White quiet zone at the corners, with no transparent margin.
    expect(_pixel(rgba, width, 1, 1), 0xFFFFFFFF);
    expect(_pixel(rgba, width, width - 2, width - 2), 0xFFFFFFFF);
  });

  testWidgets('without snapping, the symbol fills the box', (tester) async {
    final (rgba, width) = await _render(
      tester,
      QrVectorGraphic(qr, width: side * 3.5, snapToPixels: false),
    );
    expect(_pixel(rgba, width, 1, 1), 0xFFFFFFFF);
    expect(_pixel(rgba, width, width - 2, width - 2), 0xFFFFFFFF);
  });

  test('loaders for the same symbol share a cache key', () {
    final a = QrBytesLoader(qr);
    final b = QrBytesLoader(
      QrEncoder.encode('https://example.com/qr_vector_graphics'),
    );
    final c = QrBytesLoader(qr, darkColor: const Color(0xFF00FF00));
    expect(a.cacheKey(null), b.cacheKey(null));
    expect(a.cacheKey(null).hashCode, b.cacheKey(null).hashCode);
    expect(a.cacheKey(null), isNot(c.cacheKey(null)));
  });
}
