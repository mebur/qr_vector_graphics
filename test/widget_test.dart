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

/// Shows [grid] in a [BarcodeVectorGraphic] at pixel ratio [dpr] and checks
/// that the widget has the size asked for (with one of [width] and
/// [height], the other follows the symbol's proportions) and that every
/// whole device pixel in it is exactly dark or light: each module a whole
/// number of device pixels, the symbol centred on a whole device pixel, the
/// margin light.
Future<void> _expectCrisp(
  WidgetTester tester,
  ModuleGrid grid, {
  required double dpr,
  double? width,
  double? height,
  RenderingStrategy strategy = RenderingStrategy.picture,
}) async {
  tester.view.devicePixelRatio = dpr;
  addTearDown(tester.view.reset);
  final (rgba, imageWidth) = await _render(
    tester,
    BarcodeVectorGraphic(
      grid,
      width: width,
      height: height,
      strategy: strategy,
    ),
    pixelRatio: dpr,
  );
  final zone = grid.quietZone;
  final columns = grid.width + 2 * zone, rows = grid.height + 2 * zone;
  final boxWidth = width ?? height! * columns / rows;
  final boxHeight = height ?? width! * rows / columns;
  expect(imageWidth, (boxWidth * dpr).ceil());
  expect(
    tester.getSize(find.byType(BarcodeVectorGraphic)),
    Size(boxWidth, boxHeight),
  );

  final module = min(boxWidth * dpr / columns, boxHeight * dpr / rows).floor();
  expect(module, greaterThanOrEqualTo(1));
  final left = ((boxWidth * dpr - module * columns) / 2).floor();
  final top = ((boxHeight * dpr - module * rows) / 2).floor();
  // A box that is not a whole number of device pixels covers its last
  // column and row only partly; check the whole pixels.
  for (var y = 0; y < (boxHeight * dpr).floor(); y++) {
    for (var x = 0; x < (boxWidth * dpr).floor(); x++) {
      final c = (x - left) ~/ module - zone, r = (y - top) ~/ module - zone;
      final dark =
          x >= left &&
          y >= top &&
          r >= 0 &&
          c >= 0 &&
          r < grid.height &&
          c < grid.width &&
          grid.isDark(r, c);
      // Light: the quiet zone, the margin and light modules.
      final expected = dark ? 0x000000FF : 0xFFFFFFFF;
      final actual = _pixel(rgba, imageWidth, x, y);
      if (actual != expected) {
        fail(
          'Pixel ($x, $y), module ($r, $c) of $grid: '
          '${actual.toRadixString(16)}, expected '
          '${expected.toRadixString(16)}',
        );
      }
    }
  }
}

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
          await _expectCrisp(
            tester,
            ModuleGrid.qr(qr),
            dpr: dpr,
            width: width,
            height: height,
            strategy: strategy,
          );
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

  testWidgets('an Aztec code, crisp at pixel ratio 2.625', (tester) async {
    final random = Random(5);
    final grid = ModuleGrid.aztec([
      for (var i = 0; i < 300; i++) random.nextInt(256),
    ]);
    await _expectCrisp(tester, grid, dpr: 2.625, width: 240);
  });

  final random = Random(6);
  final wide = ModuleGrid(37, 11, [
    for (var i = 0; i < 37 * 11; i++) random.nextInt(2),
  ], quietZone: 2);
  testWidgets('a wide grid given only a width', (tester) async {
    await _expectCrisp(tester, wide, dpr: 3, width: 250.5);
  });
  testWidgets('a wide grid given only a height', (tester) async {
    await _expectCrisp(tester, wide, dpr: 2, height: 77.7);
  });
  testWidgets('a wide grid in a tall box', (tester) async {
    await _expectCrisp(tester, wide, dpr: 1, width: 200, height: 300);
  });

  test('loaders for the same symbol share a cache key', () {
    final a = BarcodeBytesLoader(ModuleGrid.qr(qr));
    final b = BarcodeBytesLoader(
      ModuleGrid.qr(QrEncoder.encode('https://example.com/qr_vector_graphics')),
    );
    final c = BarcodeBytesLoader(
      ModuleGrid.qr(qr),
      darkColor: const Color(0xFF00FF00),
    );
    expect(a.cacheKey(null), b.cacheKey(null));
    expect(a.cacheKey(null).hashCode, b.cacheKey(null).hashCode);
    expect(a.cacheKey(null), isNot(c.cacheKey(null)));
  });
}
