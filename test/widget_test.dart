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

Future<(ByteData, int)> _render(WidgetTester tester, Widget child) async {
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
    final image = await boundary.toImage();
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
      'no seams between rectangles at a fractional scale, ${strategy.name}',
      (tester) async {
        const scale = 3.3;
        final (rgba, width) = await _render(
          tester,
          QrVectorGraphic(qr, width: side * scale, strategy: strategy),
        );
        // Where a dark module touches the dark module below it, the two may be
        // in different rectangles; the edge between them must still be dark.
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
