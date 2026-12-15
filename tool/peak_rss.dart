// One encode per process, so that maxRss shows its peak:
//
//   dart compile exe tool/peak_rss.dart -o /tmp/peak_rss
//   /tmp/peak_rss <baseline|direct|svg> <characters>
//
// Prints the peak resident set size in bytes and the output length.
// tool/memory_test.dart runs it and compares.

import 'dart:io';

import 'package:qr_gen/qr_encoder.dart';
import 'package:qr_vector_graphics/qr_vector_graphics_encoder.dart';
import 'package:vector_graphics_compiler/vector_graphics_compiler.dart'
    show encodeSvg;

void main(List<String> args) {
  final mode = args[0];
  final qr = QrEncoder.encode('x' * int.parse(args[1]), ecLevel: QrEcLevel.low);
  final out = switch (mode) {
    'baseline' => const <int>[],
    'direct' => encodeQrVectorGraphics(qr),
    'svg' => encodeSvg(
      xml: qr.toSvg(moduleSize: 1),
      debugName: 'qr',
      enableMaskingOptimizer: false,
      enableClippingOptimizer: false,
      enableOverdrawOptimizer: false,
    ),
    _ => throw ArgumentError(mode),
  };
  stdout.writeln('${ProcessInfo.maxRss} ${out.length}');
}
