import 'dart:math';
import 'dart:typed_data';

import 'package:qr_gen/qr_encoder.dart';
import 'package:vector_graphics_codec/vector_graphics_codec.dart';

import 'module_grid.dart';

/// The largest drawing side, in modules, that half-precision floats hold
/// exactly: every whole number up to 2048 is representable.
const int _maxSide = 2048;

/// `BlendMode.srcOver.index`, without importing Flutter.
const int _srcOver = 3;

/// `PathFillType.nonZero.index`.
const int _nonZero = 0;

/// Encodes [grid] in the binary format of `package:vector_graphics`, with
/// no SVG in between.
///
/// The drawing is one unit per module and includes [quietZone] light
/// modules on each side, by default the grid's own [ModuleGrid.quietZone],
/// so it is `grid.width + 2 * quietZone` units wide and
/// `grid.height + 2 * quietZone` high; `VectorGraphic` scales it to the
/// size it is given.
///
/// [darkColor] and [lightColor] are 32-bit ARGB values such as
/// `0xFF000000`. With [lightColor] null the background is transparent.
///
/// Each connected dark area is drawn as its outline, with holes as
/// outlines of their own (see [moduleOutlines]), so there are no edges
/// between neighbouring dark modules and no seams where antialiasing at a
/// fractional scale would meet. All outlines are one path. Coordinates are
/// whole numbers, stored exactly in half precision.
///
/// Uses only pure-Dart code, so it runs in isolates, on servers and in
/// build tools.
Uint8List encodeModuleGrid(
  ModuleGrid grid, {
  int? quietZone,
  int darkColor = 0xFF000000,
  int? lightColor = 0xFFFFFFFF,
}) {
  final zone = quietZone ?? grid.quietZone;
  final longer = max(grid.width, grid.height);
  if (zone < 0 || longer + 2 * zone > _maxSide) {
    throw RangeError.range(zone, 0, (_maxSide - longer) ~/ 2, 'quietZone');
  }
  final width = grid.width + 2 * zone, height = grid.height + 2 * zone;
  _checkColor(darkColor, 'darkColor');
  if (lightColor != null) _checkColor(lightColor, 'lightColor');

  const codec = VectorGraphicsCodec();
  final buffer = VectorGraphicsBuffer();
  codec.writeSize(buffer, width.toDouble(), height.toDouble());

  final darkPaint = codec.writeFill(buffer, darkColor, _srcOver);
  final lightPaint = lightColor == null
      ? null
      : codec.writeFill(buffer, lightColor, _srcOver);

  final outlines = moduleOutlines(grid);
  var corners = 0;
  for (final outline in outlines) {
    corners += outline.length;
  }
  // Per outline: a move, a line to each further corner, a close.
  final types = Uint8List(corners + outlines.length);
  final points = Float32List(corners * 2);
  var t = 0, p = 0;
  for (final outline in outlines) {
    for (var i = 0; i < outline.length; i++) {
      final (x, y) = outline[i];
      types[t++] = i == 0 ? ControlPointTypes.moveTo : ControlPointTypes.lineTo;
      points[p++] = (x + zone).toDouble();
      points[p++] = (y + zone).toDouble();
    }
    types[t++] = ControlPointTypes.close;
  }

  final w = width.toDouble(), h = height.toDouble();
  final background = lightPaint == null
      ? null
      : codec.writePath(
          buffer,
          Uint8List.fromList(_rectangleTypes),
          Float32List.fromList([0, 0, w, 0, w, h, 0, h]),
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

/// Encodes [qr] like [encodeModuleGrid], with a quiet zone of 4 modules
/// unless given another.
Uint8List encodeQrVectorGraphics(
  QrMatrix qr, {
  int quietZone = 4,
  int darkColor = 0xFF000000,
  int? lightColor = 0xFFFFFFFF,
}) => encodeModuleGrid(
  ModuleGrid.qr(qr),
  quietZone: quietZone,
  darkColor: darkColor,
  lightColor: lightColor,
);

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

/// The outlines of the dark areas of [grid], as closed polygons of corner
/// points in module coordinates without the quiet zone.
///
/// Every edge between a dark module and a light one (or the edge of the
/// symbol) runs clockwise around its dark module: east along the top, south
/// down the right, west along the bottom, north up the left. Edges between
/// two dark modules cancel out. The remaining edges form closed loops, with
/// the dark side always on the right, so the outline of an area runs
/// clockwise and the outline of a hole in it anticlockwise: with either fill
/// rule, a point inside a dark area has winding number 1, a point in a hole
/// or outside 0. Where two dark modules touch only at a corner, the loop
/// turns towards the module it came along, so diagonal neighbours stay
/// separate loops. Only the points where a loop turns are kept.
List<List<(int, int)>> moduleOutlines(ModuleGrid grid) {
  final width = grid.width, height = grid.height, modules = grid.modules;
  bool dark(int r, int c) =>
      r >= 0 &&
      c >= 0 &&
      r < height &&
      c < width &&
      modules[r * width + c] != 0;

  // Outgoing edges at each grid point, one bit per direction.
  final stride = width + 1;
  final out = Uint8List(stride * (height + 1));
  for (var r = 0; r < height; r++) {
    for (var c = 0; c < width; c++) {
      if (modules[r * width + c] == 0) continue;
      if (!dark(r - 1, c)) out[r * stride + c] |= 1 << _east;
      if (!dark(r, c + 1)) out[r * stride + c + 1] |= 1 << _south;
      if (!dark(r + 1, c)) out[(r + 1) * stride + c + 1] |= 1 << _west;
      if (!dark(r, c - 1)) out[(r + 1) * stride + c] |= 1 << _north;
    }
  }

  final outlines = <List<(int, int)>>[];
  for (var start = 0; start < out.length; start++) {
    while (out[start] != 0) {
      // Follow one loop, taking each edge out of the set as it is used.
      final points = <(int, int)>[];
      var at = start;
      var direction = _lowestBit(out[start]);
      int? first;
      while (true) {
        final x = at % stride, y = at ~/ stride;
        final edges = out[at];
        // Turn right (towards the dark stride) if possible, else go straight,
        // else turn left.
        final next = edges & (1 << ((direction + 1) % 4)) != 0
            ? (direction + 1) % 4
            : edges & (1 << direction) != 0
            ? direction
            : (direction + 3) % 4;
        if (first == null) {
          first = next;
        } else if (next != direction) {
          points.add((x, y));
        }
        assert(edges & (1 << next) != 0, 'A loop cannot end mid-way');
        out[at] &= ~(1 << next);
        direction = next;
        at += _step(next, stride);
        if (at == start) {
          // Closed. (Any closed walk will do: every grid point has as many
          // edges in as out, so what is left still splits into loops.) The
          // start is a corner if the loop arrives in another direction than
          // it left.
          if (direction != first) points.add((start % stride, start ~/ stride));
          break;
        }
      }
      outlines.add(points);
    }
  }
  return outlines;
}

const int _east = 0, _south = 1, _west = 2, _north = 3;

int _step(int direction, int stride) => switch (direction) {
  _east => 1,
  _south => stride,
  _west => -1,
  _ => -stride,
};

int _lowestBit(int bits) {
  var i = 0;
  while (bits & (1 << i) == 0) {
    i++;
  }
  return i;
}
