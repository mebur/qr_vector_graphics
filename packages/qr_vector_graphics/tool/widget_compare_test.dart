// Compares QrVectorGraphic with qr_gen's own QrImageView, given the same
// QrMatrix and shown at 240 logical pixels on a screen with 3 device
// pixels per logical pixel: whether they draw the same pixels,
// whether the symbol is there on the first frame, and how long building
// and repainting take.
//
//   flutter test tool/widget_compare_test.dart
//
// Times come from flutter test (a debug VM with a software renderer):
// compare them with each other, not with a device. Not part of the test
// suite: it measures, and asserts nothing.

// ignore_for_file: avoid_print

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_gen/qr_gen.dart' show QrImageView;
import 'package:qr_vector_graphics/qr_vector_graphics.dart';

final _boundary = GlobalKey();

/// Shows [child] under a box whose colour [tint] sets, so that changing
/// the tint repaints the child too (there is no repaint boundary between).
Widget _frame(Widget child, {int tint = 0}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(
    child: RepaintBoundary(
      key: _boundary,
      child: ColoredBox(color: Color(0xFFFF0000 + tint), child: child),
    ),
  ),
);

Future<ByteData> _pixels(WidgetTester tester) async {
  final boundary =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(
      pixelRatio: tester.view.devicePixelRatio,
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    image.dispose();
    return data!;
  }))!;
}

double _median(List<int> micros) {
  micros.sort();
  return micros[micros.length ~/ 2] / 1000;
}

void main() {
  testWidgets('QrVectorGraphic vs QrImageView', (tester) async {
    tester.view
      ..devicePixelRatio = 3
      ..physicalSize = const Size(3600, 3600);
    addTearDown(tester.view.reset);

    for (final data in ['https://example.com/', 'x' * 900, 'x' * 2900]) {
      final qr = QrEncoder.encode(data, ecLevel: QrEcLevel.low);
      // Both snap modules to whole device pixels.
      const px = 240.0;
      final widgets = <String, Widget Function()>{
        'QrVectorGraphic': () => QrVectorGraphic(qr, width: px),
        "qr_gen's QrImageView": () =>
            QrImageView.withMatrix(matrix: qr, size: px),
      };
      print(
        '${data.length} characters, version ${qr.version} '
        '(${qr.size}x${qr.size}), shown at ${px.round()} logical px:',
      );

      final images = <String, ByteData>{};
      for (final MapEntry(key: name, value: make) in widgets.entries) {
        // First frame: is the symbol there after one pump?
        await tester.pumpWidget(_frame(const SizedBox()));
        await tester.pumpWidget(_frame(make()));
        final first = await _pixels(tester);
        final w = (px * 3).toInt();
        final centre = ((w ~/ 2) * w + w ~/ 2) * 4;
        final blank =
            first.lengthInBytes <= centre ||
            first.getUint32(centre) == 0xFF0000FF; // only the red box
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        images[name] = await _pixels(tester);

        // Build and first paint of a new widget, median of 15.
        final build = <int>[];
        for (var i = 0; i < 15; i++) {
          await tester.pumpWidget(_frame(const SizedBox()));
          final sw = Stopwatch()..start();
          await tester.pumpWidget(_frame(make()));
          build.add(sw.elapsedMicroseconds);
        }

        // Repaint: the box above changes colour every frame.
        await tester.pumpWidget(_frame(make()));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pump();
        final repaint = <int>[];
        final child = make();
        for (var i = 1; i <= 60; i++) {
          final sw = Stopwatch()..start();
          await tester.pumpWidget(_frame(child, tint: i % 2));
          repaint.add(sw.elapsedMicroseconds);
        }
        print(
          '  ${name.padRight(22)} on first frame: ${blank ? 'no ' : 'yes'}, '
          'build + paint ${_median(build).toStringAsFixed(2)} ms, '
          'repaint ${_median(repaint).toStringAsFixed(2)} ms',
        );
      }

      // Same pixels?
      final a = images.values.first, b = images.values.last;
      var different = 0;
      for (var i = 0; i < a.lengthInBytes; i += 4) {
        if (a.getUint32(i) != b.getUint32(i)) different++;
      }
      print('  pixels that differ: $different of ${a.lengthInBytes ~/ 4}\n');
    }
  });
}
