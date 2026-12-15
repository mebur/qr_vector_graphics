import 'dart:typed_data';

import 'package:qr_gen/qr_encoder.dart';
import 'package:vector_graphics_codec/vector_graphics_codec.dart';

/// The largest drawing side, in modules, that half-precision floats hold
/// exactly: every whole number up to 2048 is representable.
const int _maxSide = 2048;

/// `BlendMode.srcOver.index`, without importing Flutter.
const int _srcOver = 3;

/// `PathFillType.nonZero.index`.
const int _nonZero = 0;

/// Encodes [qr] in the binary format of `package:vector_graphics`, with no
/// SVG in between.
///
/// The drawing is one unit per module and includes [quietZone] light
/// modules on each side (the standard asks for at least 4), so it is
/// `qr.size + 2 * quietZone` units square; `VectorGraphic` scales it to
/// the size it is given.
///
/// [darkColor] and [lightColor] are 32-bit ARGB values such as
/// `0xFF000000`. With [lightColor] null the background is transparent.
///
/// All dark modules are one path, so antialiasing at a fractional scale
/// leaves no seams between neighbouring modules. Horizontal runs of dark
/// modules become rectangles, and a rectangle grows downwards while the
/// next row has a run with the same start and length. Coordinates are
/// whole numbers, stored exactly in half precision.
///
/// Uses only pure-Dart code, so it runs in isolates, on servers and in
/// build tools.
Uint8List encodeQrVectorGraphics(
  QrMatrix qr, {
  int quietZone = 4,
  int darkColor = 0xFF000000,
  int? lightColor = 0xFFFFFFFF,
}) {
  final side = qr.size + 2 * quietZone;
  if (quietZone < 0 || side > _maxSide) {
    throw RangeError.range(
      quietZone,
      0,
      (_maxSide - qr.size) ~/ 2,
      'quietZone',
    );
  }
  _checkColor(darkColor, 'darkColor');
  if (lightColor != null) _checkColor(lightColor, 'lightColor');

  const codec = VectorGraphicsCodec();
  final buffer = VectorGraphicsBuffer();
  codec.writeSize(buffer, side.toDouble(), side.toDouble());

  final darkPaint = codec.writeFill(buffer, darkColor, _srcOver);
  final lightPaint = lightColor == null
      ? null
      : codec.writeFill(buffer, lightColor, _srcOver);

  final rects = moduleRectangles(qr);
  final types = Uint8List(rects.length * 5);
  final points = Float32List(rects.length * 8);
  for (var i = 0; i < rects.length; i++) {
    final rect = rects[i];
    final x = (rect.col + quietZone).toDouble();
    final y = (rect.row + quietZone).toDouble();
    final x2 = x + rect.width;
    final y2 = y + rect.height;
    types.setAll(i * 5, _rectangleTypes);
    points.setAll(i * 8, [x, y, x2, y, x2, y2, x, y2]);
  }

  final s = side.toDouble();
  final background = lightPaint == null
      ? null
      : codec.writePath(
          buffer,
          Uint8List.fromList(_rectangleTypes),
          Float32List.fromList([0, 0, s, 0, s, s, 0, s]),
          _nonZero,
          half: true,
        );
  final modules = codec.writePath(buffer, types, points, _nonZero, half: true);

  if (background != null) {
    codec.writeDrawPath(buffer, background, lightPaint!, null);
  }
  codec.writeDrawPath(buffer, modules, darkPaint, null);
  final data = buffer.done();
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

const List<int> _rectangleTypes = [
  ControlPointTypes.moveTo,
  ControlPointTypes.lineTo,
  ControlPointTypes.lineTo,
  ControlPointTypes.lineTo,
  ControlPointTypes.close,
];

void _checkColor(int color, String name) {
  if (color < 0 || color > 0xFFFFFFFF) {
    throw ArgumentError.value(color, name, 'Not a 32-bit ARGB colour');
  }
}

/// A rectangle of dark modules, in module coordinates without the quiet
/// zone.
final class ModuleRectangle {
  const ModuleRectangle(this.col, this.row, this.width, this.height);
  final int col;
  final int row;
  final int width;
  final int height;

  @override
  bool operator ==(Object other) =>
      other is ModuleRectangle &&
      other.col == col &&
      other.row == row &&
      other.width == width &&
      other.height == height;

  @override
  int get hashCode => Object.hash(col, row, width, height);

  @override
  String toString() => 'ModuleRectangle($col, $row, $width x $height)';
}

/// Covers the dark modules of [qr] with rectangles that do not overlap.
///
/// Each maximal horizontal run of dark modules is part of exactly one
/// rectangle; a rectangle spans the consecutive rows that have a run with
/// the same start and length.
List<ModuleRectangle> moduleRectangles(QrMatrix qr) {
  final rows = qr.toRows();
  final size = qr.size;
  final done = <ModuleRectangle>[];
  // Rectangles still growing, by (start, length) of their run.
  var open = <(int, int), (int, int)>{}; // run -> (first row, height)
  for (var r = 0; r <= size; r++) {
    final next = <(int, int), (int, int)>{};
    if (r < size) {
      final row = rows[r];
      var c = 0;
      while (c < size) {
        if (!row[c]) {
          c++;
          continue;
        }
        final start = c;
        while (c < size && row[c]) {
          c++;
        }
        final run = (start, c - start);
        final growing = open.remove(run);
        next[run] = growing == null ? (r, 1) : (growing.$1, growing.$2 + 1);
      }
    }
    for (final MapEntry(key: (start, length), value: (first, height))
        in open.entries) {
      done.add(ModuleRectangle(start, first, length, height));
    }
    open = next;
  }
  return done;
}
