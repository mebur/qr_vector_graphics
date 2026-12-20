import 'dart:math';
import 'dart:typed_data';

import 'package:vector_graphics_codec/vector_graphics_codec.dart';

import 'maxicode.dart';

/// The long diameter of a module, from point to point, in units of its
/// short diameter, from side to side: 2 / sqrt(3).
final double _long = 2 / sqrt(3);

/// The height of a MaxiCode symbol without its quiet zone, in units of a
/// module's short diameter: 32 rows three quarters of a long diameter
/// apart, plus the last row's full height.
final double maxiCodeHeight = 32 * 0.75 * _long + _long;

/// Encodes [symbol] in the binary format of `package:vector_graphics`.
///
/// The drawing is in units of a module's short diameter (the X dimension
/// of ISO/IEC 16023): 30 wide and [maxiCodeHeight], about 28.87, high,
/// plus [quietZone] (by default 1, as the standard asks) on each side.
/// Modules are hexagons with their points up and down; the dark ones are
/// drawn as the outlines of the dark areas, so neighbouring modules have no
/// edge between them. The bullseye is three dark rings, of the sizes zint
/// draws: a light centre of one long diameter, then rings and gaps of equal
/// width out to a diameter of 9.
///
/// Coordinates are not whole numbers, so they are stored in single
/// precision; hexagon and circle edges are antialiased wherever they fall.
Uint8List encodeMaxiCode(
  MaxiCode symbol, {
  double quietZone = 1,
  int darkColor = 0xFF000000,
  int? lightColor = 0xFFFFFFFF,
}) {
  if (!(quietZone >= 0 && quietZone <= 100)) {
    throw RangeError.range(quietZone, 0, 100, 'quietZone');
  }
  for (final (color, name) in [
    (darkColor, 'darkColor'),
    (lightColor, 'lightColor'),
  ]) {
    if (color != null && (color < 0 || color > 0xFFFFFFFF)) {
      throw ArgumentError.value(color, name, 'Not a 32-bit ARGB colour');
    }
  }
  final width = 30 + 2 * quietZone, height = maxiCodeHeight + 2 * quietZone;

  const codec = VectorGraphicsCodec();
  final buffer = VectorGraphicsBuffer();
  codec.writeSize(buffer, width, height);
  final darkPaint = codec.writeFill(buffer, darkColor, 3);
  final lightPaint = lightColor == null
      ? null
      : codec.writeFill(buffer, lightColor, 3);

  final types = <int>[];
  final points = <double>[];
  // Lattice units: x in half short diameters, y in quarter long diameters.
  for (final outline in maxiCodeOutlines(symbol)) {
    for (var i = 0; i < outline.length; i++) {
      final (x, y) = outline[i];
      types.add(i == 0 ? ControlPointTypes.moveTo : ControlPointTypes.lineTo);
      points
        ..add(quietZone + x / 2)
        ..add(quietZone + y * _long / 4);
    }
    types.add(ControlPointTypes.close);
  }
  // The bullseye: rings between these diameters, centred on the module
  // in row 16, column 14.
  final cx = quietZone + 14.5, cy = quietZone + maxiCodeHeight / 2;
  final step = (9 - _long) / 5;
  for (var ring = 0; ring < 3; ring++) {
    final inner = (_long + 2 * ring * step) / 2;
    final outer = inner + step / 2;
    _circle(types, points, cx, cy, outer, clockwise: true);
    _circle(types, points, cx, cy, inner, clockwise: false);
  }

  final background = lightPaint == null
      ? null
      : codec.writePath(
          buffer,
          Uint8List.fromList(const [0, 1, 1, 1, 3]),
          Float32List.fromList([0, 0, width, 0, width, height, 0, height]),
          0,
        );
  final dark = codec.writePath(
    buffer,
    Uint8List.fromList(types),
    Float32List.fromList(points),
    0,
  );
  if (background != null) {
    codec.writeDrawPath(buffer, background, lightPaint!, null);
  }
  codec.writeDrawPath(buffer, dark, darkPaint, null);
  final data = buffer.done();
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

/// A circle of four cubic Béziers, clockwise on screen (y down) or not.
void _circle(
  List<int> types,
  List<double> points,
  double cx,
  double cy,
  double r, {
  required bool clockwise,
}) {
  // The control point distance that best approximates a quarter circle.
  const k = 0.5522847498;
  final s = clockwise ? 1.0 : -1.0;
  // Start at the top and go to the right (clockwise) or left.
  final ends = [(0.0, -1.0), (s, 0.0), (0.0, 1.0), (-s, 0.0), (0.0, -1.0)];
  types.add(ControlPointTypes.moveTo);
  points
    ..add(cx)
    ..add(cy - r);
  for (var i = 0; i < 4; i++) {
    final (x0, y0) = ends[i];
    final (x1, y1) = ends[i + 1];
    types.add(ControlPointTypes.cubicTo);
    // Tangents: at a point (x, y) on the unit circle, moving clockwise on
    // screen, the direction is (-y, x); anticlockwise, (y, -x).
    points
      ..add(cx + r * (x0 - s * k * y0))
      ..add(cy + r * (y0 + s * k * x0))
      ..add(cx + r * (x1 + s * k * y1))
      ..add(cy + r * (y1 - s * k * x1))
      ..add(cx + r * x1)
      ..add(cy + r * y1);
  }
  types.add(ControlPointTypes.close);
}

/// The outlines of the dark areas of [symbol], as closed polygons on a
/// lattice where x counts half short diameters and y quarter long
/// diameters, so every hexagon corner is a whole number.
///
/// The module in row r, column c has its centre at x = 2c + 1 (2c + 2 in
/// odd rows) and y = 3r + 2, and corners at x ± 1, y ± 1 and x, y ± 2.
/// Each dark module's six edges run clockwise; edges between two dark
/// modules cancel. Three hexagons meet at every corner, so each corner on
/// an outline has exactly one edge in and one out, and the remaining edges
/// form closed loops: areas clockwise, holes anticlockwise.
List<List<(int, int)>> maxiCodeOutlines(MaxiCode symbol) {
  int point(int x, int y) => y * 1024 + x;
  // Every edge of every dark module, as from * 2^20 + to.
  final all = <int>{};
  for (var r = 0; r < MaxiCode.rows; r++) {
    for (var c = 0; c < MaxiCode.columns; c++) {
      if (!symbol.isDark(r, c)) continue;
      final x = 2 * c + 1 + (r & 1), y = 3 * r + 2;
      final corners = [
        point(x, y - 2),
        point(x + 1, y - 1),
        point(x + 1, y + 1),
        point(x, y + 2),
        point(x - 1, y + 1),
        point(x - 1, y - 1),
      ];
      for (var i = 0; i < 6; i++) {
        all.add(corners[i] << 20 | corners[(i + 1) % 6]);
      }
    }
  }
  // Keep the edges whose reverse, the neighbour's, is not there.
  final edges = <int, int>{};
  for (final edge in all) {
    final from = edge >> 20, to = edge & 0xFFFFF;
    if (all.contains(to << 20 | from)) continue;
    assert(!edges.containsKey(from), 'Two edges leave one corner');
    edges[from] = to;
  }
  final outlines = <List<(int, int)>>[];
  while (edges.isNotEmpty) {
    final start = edges.keys.first;
    final outline = <(int, int)>[];
    var at = start;
    do {
      outline.add((at % 1024, at ~/ 1024));
      at = edges.remove(at)!;
    } while (at != start);
    outlines.add(outline);
  }
  return outlines;
}
