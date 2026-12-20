// Compares BarcodeVectorGraphic with barcode_widget's BarcodeWidget for
// Aztec codes, Data Matrix, PDF417 symbols and QR Codes of ticket sizes, shown 240
// logical pixels wide: how many pixels are neither dark nor light, how long a
// new symbol and a repaint take, and (for Aztec) how wide the bullseye's
// modules come out.
//
//   flutter test tool/barcode_widget_compare_test.dart
//
// With QVG_IMAGES set to a folder, it also writes each image as a PGM and
// the data as a .bin file, for checking with a decoder such as ZXing.
//
// Times come from flutter test (a debug VM with a software renderer):
// compare them with each other, not with a device. Not part of the test
// suite: it measures, and asserts nothing.

// ignore_for_file: avoid_print

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_vector_graphics/qr_vector_graphics.dart';

final _boundary = GlobalKey();

/// Shows [child] on white, 20 logical pixels in, under a box whose colour
/// [tint] sets, so that changing the tint repaints the child too.
Widget _frame(Widget child, {int tint = 0}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Align(
    alignment: Alignment.topLeft,
    child: RepaintBoundary(
      key: _boundary,
      child: ColoredBox(
        color: Color(0xFFFFFFFF - tint),
        child: Padding(padding: const EdgeInsets.all(20), child: child),
      ),
    ),
  ),
);

Future<(Uint8List, int, int)> _grey(WidgetTester tester, double dpr) async {
  final boundary =
      _boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  return (await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: dpr);
    final rgba = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
    final w = image.width, h = image.height;
    image.dispose();
    // Premultiplied RGBA on white.
    final grey = Uint8List(w * h);
    for (var i = 0; i < w * h; i++) {
      grey[i] = min(255, rgba.getUint8(i * 4) + 255 - rgba.getUint8(i * 4 + 3));
    }
    return (grey, w, h);
  }))!;
}

/// The widths, in device pixels, of the runs of dark and light pixels along
/// the middle row of the bullseye, where each ring is one module wide.
List<int> _bullseyeRuns(Uint8List grey, int w, int h) {
  final y = h ~/ 2;
  final runs = <int>[];
  var x = w ~/ 2;
  // Walk left to the start of the outermost dark ring (6 rings out).
  bool dark(int x) => grey[y * w + x] < 128;
  var changes = 0;
  while (x > 0 && changes < 12) {
    if (dark(x) != dark(x - 1)) changes++;
    x--;
  }
  var run = 1;
  for (var i = x + 1; i < w && runs.length < 11; i++) {
    if (dark(i) == dark(i - 1)) {
      run++;
    } else {
      runs.add(run);
      run = 1;
    }
  }
  return runs;
}

double _median(List<int> micros) {
  micros.sort();
  return micros[micros.length ~/ 2] / 1000;
}

/// One symbol to compare: its name, its data, and how each widget shows it.
typedef _Case = ({
  String name,
  List<int> data,
  ModuleGrid Function() grid,
  Widget Function() barcodeWidget,
});

/// The height of a box 240 wide with [grid]'s proportions, quiet zone
/// included, as BarcodeVectorGraphic takes it.
double _height(ModuleGrid grid) =>
    240 *
    (grid.height + 2 * grid.quietZone) /
    (grid.width + 2 * grid.quietZone);

void main() {
  testWidgets('BarcodeVectorGraphic vs BarcodeWidget', (tester) async {
    final images = Platform.environment['QVG_IMAGES'];
    addTearDown(tester.view.reset);
    final random = Random(11);
    Uint8List binary(int n) =>
        Uint8List.fromList([for (var i = 0; i < n; i++) random.nextInt(256)]);
    // Printable ASCII, which BarcodeWidget's String constructor encodes
    // through DataMatrixEncoder.
    String ascii(int n) => String.fromCharCodes([
      for (var i = 0; i < n; i++) 32 + random.nextInt(95),
    ]);

    for (final dpr in [2.625, 3.0]) {
      tester.view
        ..devicePixelRatio = dpr
        ..physicalSize = Size(1000 * dpr, 1000 * dpr);
      final cases = <_Case>[
        for (final n in [300, 900])
          () {
            final data = binary(n);
            return (
              name: 'Aztec, $n bytes',
              data: data,
              grid: () => ModuleGrid.aztec(data),
              barcodeWidget: () => BarcodeWidget.fromBytes(
                data: data,
                barcode: Barcode.aztec(),
                width: 240,
                height: 240,
                drawText: false,
                backgroundColor: const Color(0xFFFFFFFF),
              ),
            );
          }(),
        for (final n in [300, 900])
          () {
            final text = ascii(n);
            return (
              name: 'Data Matrix, $n ASCII characters',
              data: text.codeUnits,
              grid: () => ModuleGrid.dataMatrix(text.codeUnits),
              barcodeWidget: () => BarcodeWidget(
                data: text,
                barcode: Barcode.dataMatrix(),
                width: 240,
                height: 240,
                drawText: false,
                backgroundColor: const Color(0xFFFFFFFF),
              ),
            );
          }(),
        for (final n in [300, 900])
          () {
            final data = binary(n);
            final grid = ModuleGrid.pdf417(data);
            return (
              name:
                  'PDF417, $n bytes, ${grid.width} x ${grid.height ~/ 3} '
                  'rows of 3',
              data: data,
              grid: () => ModuleGrid.pdf417(data),
              barcodeWidget: () => BarcodeWidget.fromBytes(
                data: data,
                barcode: Barcode.pdf417(moduleHeight: 3),
                width: 240,
                height: _height(grid),
                drawText: false,
                backgroundColor: const Color(0xFFFFFFFF),
              ),
            );
          }(),
        // QR Codes: ours from qr_gen, BarcodeWidget's from package:qr, both
        // at error correction level M and in byte mode for printable ASCII.
        for (final n in [300, 900])
          () {
            final text = ascii(n);
            final qr = QrEncoder.encode(text, ecLevel: QrEcLevel.medium);
            return (
              name:
                  'QR Code, $n ASCII characters, qr_gen version ${qr.version}',
              data: text.codeUnits,
              // Encoded afresh each time, as BarcodeWidget does.
              grid: () => ModuleGrid.qr(
                QrEncoder.encode(text, ecLevel: QrEcLevel.medium),
              ),
              barcodeWidget: () => BarcodeWidget(
                data: text,
                barcode: Barcode.qrCode(
                  errorCorrectLevel: BarcodeQRCorrectionLevel.medium,
                ),
                width: 240,
                height: 240,
                drawText: false,
                backgroundColor: const Color(0xFFFFFFFF),
              ),
            );
          }(),
        // BarcodeWidget.fromBytes hands the bytes to the Data Matrix encoder
        // as codewords, without encoding them first.
        () {
          final text = ascii(300);
          return (
            name: 'Data Matrix, 300 ASCII characters as bytes',
            data: text.codeUnits,
            grid: () => ModuleGrid.dataMatrix(text.codeUnits),
            barcodeWidget: () => BarcodeWidget.fromBytes(
              data: Uint8List.fromList(text.codeUnits),
              barcode: Barcode.dataMatrix(),
              width: 240,
              height: 240,
              drawText: false,
              backgroundColor: const Color(0xFFFFFFFF),
            ),
          );
        }(),
      ];
      for (final c in cases) {
        print('${c.name}, pixel ratio $dpr, 240 logical px wide:');
        final widgets = <String, Widget Function(ModuleGrid?)>{
          'BarcodeVectorGraphic': (grid) =>
              BarcodeVectorGraphic(grid ?? c.grid(), width: 240),
          'BarcodeWidget': (_) => c.barcodeWidget(),
        };
        final aztec = c.name.startsWith('Aztec');
        final file = c.name.replaceAll(RegExp('[^A-Za-z0-9]+'), '_');
        for (final MapEntry(key: name, value: make) in widgets.entries) {
          await tester.pumpWidget(_frame(make(null)));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          final (grey, w, h) = await _grey(tester, dpr);
          final greyPixels = grey.where((v) => v > 2 && v < 253).length;
          final runs = aztec
              ? (_bullseyeRuns(grey, w, h).toSet().toList()..sort())
              : null;
          if (images != null) {
            final path = '$images/${name}_${file}_dpr$dpr';
            File(
              '$path.pgm',
            ).writeAsBytesSync([...'P5\n$w $h\n255\n'.codeUnits, ...grey]);
            File('$path.bin').writeAsBytesSync(c.data);
          }

          // A new symbol, everything on the UI thread: encode and draw it.
          // Median of 9.
          final fresh = <int>[];
          for (var i = 0; i < 9; i++) {
            await tester.pumpWidget(_frame(const SizedBox()));
            final sw = Stopwatch()..start();
            await tester.pumpWidget(_frame(make(null)));
            fresh.add(sw.elapsedMicroseconds);
          }
          // A new symbol whose grid was built elsewhere (an isolate); only
          // BarcodeVectorGraphic can take one.
          final prebuilt = <int>[];
          if (name == 'BarcodeVectorGraphic') {
            for (var i = 0; i < 9; i++) {
              final grid = c.grid();
              await tester.pumpWidget(_frame(const SizedBox()));
              final sw = Stopwatch()..start();
              await tester.pumpWidget(_frame(make(grid)));
              prebuilt.add(sw.elapsedMicroseconds);
            }
          }
          // Repaint: the box behind changes colour every frame.
          final child = make(c.grid());
          await tester.pumpWidget(_frame(child));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)),
          );
          await tester.pump();
          final repaint = <int>[];
          for (var i = 1; i <= 21; i++) {
            final sw = Stopwatch()..start();
            await tester.pumpWidget(_frame(child, tint: i % 2));
            repaint.add(sw.elapsedMicroseconds);
          }
          print(
            '  ${name.padRight(21)} grey pixels $greyPixels, '
            '${runs == null ? '' : 'bullseye module widths $runs px, '}'
            'new symbol ${_median(fresh).toStringAsFixed(1)} ms'
            '${prebuilt.isEmpty ? '' : ' (grid built elsewhere: ${_median(prebuilt).toStringAsFixed(1)} ms)'}, '
            'repaint ${_median(repaint).toStringAsFixed(2)} ms',
          );
        }
      }
    }
  });
}
