// What stays in memory while a QR Code is on screen, for each way of
// drawing one: bitmaps (ui.Image) and pictures (ui.Picture) still alive
// after the widget has loaded and painted, minus an empty screen.
//
//   flutter test tool/display_memory_test.dart
//
// Not part of the test suite: it measures, and asserts nothing.

// ignore_for_file: avoid_print

import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_gen/qr_gen.dart' show QrImageView;
import 'package:qr_vector_graphics/qr_vector_graphics.dart';

const _side = 240.0;
const _pixelRatio = 3.0;

final _images = <ui.Image, int>{}; // alive bitmaps -> bytes
final _pictures = <ui.Picture>{};

String _kb(int bytes) => '${(bytes / 1024).round()} KB';

Future<(int, int)> _measure(WidgetTester tester, Widget child) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pumpAndSettle();
  _images.clear();
  _pictures.clear();
  await tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: Center(
        child: SizedBox.square(dimension: _side, child: child),
      ),
    ),
  );
  // Loaders decode asynchronously; give them real time, then paint.
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
  }
  final bitmapBytes = _images.values.fold(0, (a, b) => a + b);
  return (bitmapBytes, _pictures.length);
}

void main() {
  testWidgets('display memory', (tester) async {
    tester.view
      ..devicePixelRatio = _pixelRatio
      ..physicalSize = const Size(
        _side * 2 * _pixelRatio,
        _side * 2 * _pixelRatio,
      );
    addTearDown(tester.view.reset);
    ui.Image.onCreate = (image) =>
        _images[image] = image.width * image.height * 4;
    ui.Image.onDispose = (image) => _images.remove(image);
    ui.Picture.onCreate = _pictures.add;
    ui.Picture.onDispose = _pictures.remove;
    addTearDown(() {
      ui.Image.onCreate = null;
      ui.Image.onDispose = null;
      ui.Picture.onCreate = null;
      ui.Picture.onDispose = null;
    });

    final (baseImages, basePictures) = await _measure(tester, const SizedBox());
    print(
      'Shown at ${_side.round()} logical px, device pixel ratio '
      '${_pixelRatio.round()}. Alive after painting, beyond an empty '
      'screen ($basePictures pictures, ${_kb(baseImages)} of bitmaps):\n',
    );

    for (final data in ['https://example.com/', 'x' * 900, 'x' * 2900]) {
      final qr = QrEncoder.encode(data, ecLevel: QrEcLevel.low);
      final routes = <String, Widget>{
        'QrVectorGraphic, picture (new default)': QrVectorGraphic(
          qr,
          width: _side,
        ),
        'QrVectorGraphic, raster (before)': QrVectorGraphic(
          qr,
          width: _side,
          strategy: RenderingStrategy.raster,
        ),
        "flutter_svg SvgPicture.string of qr_gen's SVG": SvgPicture.string(
          qr.toSvg(moduleSize: 1),
          width: _side,
        ),
        "qr_gen's QrImageView (CustomPainter)": QrImageView(
          data: data,
          errorCorrectionLevel: QrEcLevel.low,
          size: _side,
        ),
      };
      print(
        '${data.length} characters, version ${qr.version} (${qr.size}x${qr.size}):',
      );
      for (final MapEntry(key: name, value: widget) in routes.entries) {
        final (bitmaps, pictures) = await _measure(tester, widget);
        print(
          '  ${name.padRight(48)} bitmaps ${_kb(bitmaps - baseImages).padLeft(8)}, '
          'pictures ${pictures - basePictures}',
        );
      }
      print('');
      svg.cache.clear();
    }
  });
}
