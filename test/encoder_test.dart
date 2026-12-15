import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qr_gen/qr_encoder.dart';
import 'package:qr_vector_graphics/qr_vector_graphics_encoder.dart';
import 'package:vector_graphics_codec/vector_graphics_codec.dart';
import 'package:vector_graphics_compiler/vector_graphics_compiler.dart'
    show encodeSvg;

/// What a decoded drawing contains: its size, its paints and the closed
/// polygons of each path, checked to have only whole-number corners and
/// horizontal or vertical edges.
class _Drawing implements VectorGraphicsCodecListener {
  double? width, height;
  final paints = <int, int>{}; // id -> colour
  final paths = <int, List<List<(int, int)>>>{};
  final fillTypes = <int, int>{};
  final draws = <(int, int?)>[]; // (path, paint)

  late int _path;
  final _points = <(int, int)>[];

  @override
  void onSize(double width, double height) {
    this.width = width;
    this.height = height;
  }

  @override
  void onPaintObject({
    required int color,
    required int? strokeCap,
    required int? strokeJoin,
    required int blendMode,
    required double? strokeMiterLimit,
    required double? strokeWidth,
    required int paintStyle,
    required int id,
    required int? shaderId,
  }) {
    expect(paintStyle, 0, reason: 'fill');
    expect(blendMode, 3, reason: 'srcOver');
    expect(shaderId, isNull);
    paints[id] = color;
  }

  @override
  void onPathStart(int id, int fillType) {
    _path = id;
    paths[id] = [];
    fillTypes[id] = fillType;
  }

  void _add(double x, double y) {
    if (x != x.roundToDouble() || y != y.roundToDouble()) {
      fail('Corner ($x, $y) is not on the grid');
    }
    _points.add((x.toInt(), y.toInt()));
  }

  @override
  void onPathMoveTo(double x, double y) {
    expect(_points, isEmpty, reason: 'a subpath is closed before the next');
    _add(x, y);
  }

  @override
  void onPathLineTo(double x, double y) {
    expect(_points, isNotEmpty, reason: 'a line starts after a move');
    _add(x, y);
  }

  @override
  void onPathClose() {
    expect(_points.length, greaterThanOrEqualTo(4));
    for (var i = 0; i < _points.length; i++) {
      final (x0, y0) = _points[i];
      final (x1, y1) = _points[(i + 1) % _points.length];
      if ((x0 != x1) == (y0 != y1)) {
        fail('Edge $i of $_points is diagonal or empty');
      }
    }
    paths[_path]!.add(List.of(_points));
    _points.clear();
  }

  @override
  void onPathFinished() => expect(_points, isEmpty);

  @override
  void onDrawPath(int pathId, int? paintId, int? patternId) {
    expect(patternId, isNull);
    draws.add((pathId, paintId));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      fail('Unexpected ${invocation.memberName}');
}

_Drawing _decode(Uint8List bytes) {
  final drawing = _Drawing();
  final response = const VectorGraphicsCodec().decode(
    ByteData.sublistView(bytes),
    drawing,
  );
  expect(response.complete, isTrue);
  return drawing;
}

/// The winding number of [polygons] at the centre of every unit square of
/// a [side] x [side] grid: the vertical edges each centre's rightward ray
/// crosses, downward ones counting +1 and upward ones -1.
List<int> _winding(List<List<(int, int)>> polygons, int side) {
  // Each vertical edge at x adds its sign to the squares left of it in its
  // rows: mark the change at x, then sum each row from the right.
  final change = List.filled(side * (side + 1), 0);
  for (final polygon in polygons) {
    for (var i = 0; i < polygon.length; i++) {
      final (x0, y0) = polygon[i];
      final (x1, y1) = polygon[(i + 1) % polygon.length];
      if (x0 != x1) continue;
      if (x0 < 0 || x0 > side || min(y0, y1) < 0 || max(y0, y1) > side) {
        fail('Edge from ($x0, $y0) to ($x1, $y1) leaves the drawing');
      }
      for (var y = min(y0, y1); y < max(y0, y1); y++) {
        change[y * (side + 1) + x0] += y1 > y0 ? 1 : -1;
      }
    }
  }
  final winding = List.filled(side * side, 0);
  for (var y = 0; y < side; y++) {
    var sum = change[y * (side + 1) + side];
    for (var x = side - 1; x >= 0; x--) {
      winding[y * side + x] = sum;
      sum += change[y * (side + 1) + x];
    }
  }
  return winding;
}

/// Checks that [bytes] draw exactly the dark modules of [qr]: winding
/// number 1 at each dark module and 0 everywhere else, so that both fill
/// rules give the same picture.
void _expectDraws(
  Uint8List bytes,
  QrMatrix qr, {
  int quietZone = 4,
  int dark = 0xFF000000,
  int? light = 0xFFFFFFFF,
}) {
  final drawing = _decode(bytes);
  final side = qr.size + 2 * quietZone;
  expect([drawing.width, drawing.height], [side, side]);

  if (light == null) {
    expect(drawing.draws, hasLength(1));
  } else {
    expect(drawing.draws, hasLength(2));
    final (background, paint) = drawing.draws.first;
    expect(drawing.paints[paint], light);
    expect(drawing.paths[background], [
      [(0, 0), (side, 0), (side, side), (0, side)],
    ]);
  }
  final (modules, paint) = drawing.draws.last;
  expect(drawing.paints[paint], dark);
  expect(drawing.fillTypes[modules], 0, reason: 'non-zero');

  final winding = _winding(drawing.paths[modules]!, side);
  for (var y = 0; y < side; y++) {
    for (var x = 0; x < side; x++) {
      final r = y - quietZone, c = x - quietZone;
      final isDark =
          r >= 0 && c >= 0 && r < qr.size && c < qr.size && qr.isDark(r, c);
      if (winding[y * side + x] != (isDark ? 1 : 0)) {
        fail(
          'Module ($r, $c) of version ${qr.version}: winding number '
          '${winding[y * side + x]}, expected ${isDark ? 1 : 0}',
        );
      }
    }
  }
}

QrMatrix _grid(int version, bool Function(int row, int col) dark) {
  final size = version * 4 + 17;
  return QrMatrix.fromModules(
    Uint8List.fromList([
      for (var r = 0; r < size; r++)
        for (var c = 0; c < size; c++) dark(r, c) ? 1 : 0,
    ]),
    version: version,
    ecLevel: QrEcLevel.low,
    mask: 0,
  );
}

void main() {
  test('every version, error correction level and mask', () {
    for (var version = 1; version <= 40; version++) {
      for (final ecLevel in QrEcLevel.values) {
        for (final mask in [0, 3, 7]) {
          final qr = QrEncoder.encode(
            '$version',
            version: version,
            ecLevel: ecLevel,
            mask: mask,
          );
          _expectDraws(encodeQrVectorGraphics(qr), qr);
        }
      }
    }
  });

  test('random grids, from empty to full', () {
    final random = Random(1);
    for (var i = 0; i < 300; i++) {
      final version = 1 + random.nextInt(40);
      final size = version * 4 + 17;
      final density = [0.0, 1.0, random.nextDouble()][i % 3];
      final modules = Uint8List.fromList([
        for (var j = 0; j < size * size; j++)
          random.nextDouble() < density ? 1 : 0,
      ]);
      final qr = QrMatrix.fromModules(
        modules,
        version: version,
        ecLevel: QrEcLevel.low,
        mask: 0,
      );
      final quietZone = random.nextInt(10);
      _expectDraws(
        encodeQrVectorGraphics(qr, quietZone: quietZone),
        qr,
        quietZone: quietZone,
      );
    }
  });

  List<List<(int, int)>> outlinesOf(QrMatrix qr) {
    final drawing = _decode(encodeQrVectorGraphics(qr, quietZone: 0));
    return drawing.paths[drawing.draws.last.$1]!;
  }

  test('a solid block is one outline of four corners', () {
    final qr = _grid(1, (r, c) => c < 10);
    expect(outlinesOf(qr), [
      [(10, 0), (10, 21), (0, 21), (0, 0)],
    ]);
  });

  test('a hole is an outline of its own, anticlockwise', () {
    // A 7 x 7 ring like a finder pattern's outer square.
    final qr = _grid(
      1,
      (r, c) => r < 7 && c < 7 && (r == 0 || r == 6 || c == 0 || c == 6),
    );
    _expectDraws(encodeQrVectorGraphics(qr, quietZone: 0), qr, quietZone: 0);
    expect(outlinesOf(qr), [
      [(7, 0), (7, 7), (0, 7), (0, 0)], // clockwise
      [(1, 6), (6, 6), (6, 1), (1, 1)], // anticlockwise
    ]);
  });

  test('modules touching at a corner stay separate outlines', () {
    final qr = _grid(1, (r, c) => (r + c).isEven);
    _expectDraws(encodeQrVectorGraphics(qr, quietZone: 0), qr, quietZone: 0);
    final outlines = outlinesOf(qr);
    expect(outlines, hasLength(221)); // one per dark module
    expect(outlines.every((o) => o.length == 4), isTrue);
  });

  test('colours, a transparent background and no quiet zone', () {
    final qr = QrEncoder.encode('colours');
    _expectDraws(
      encodeQrVectorGraphics(
        qr,
        quietZone: 0,
        darkColor: 0x80123456,
        lightColor: null,
      ),
      qr,
      quietZone: 0,
      dark: 0x80123456,
      light: null,
    );
  });

  test('invalid arguments', () {
    final qr = QrEncoder.encode('x', version: 40);
    expect(() => encodeQrVectorGraphics(qr, quietZone: -1), throwsRangeError);
    // The largest side that half precision holds exactly is 2048.
    expect(
      encodeQrVectorGraphics(qr, quietZone: (2048 - 177) ~/ 2),
      isNotEmpty,
    );
    expect(
      () => encodeQrVectorGraphics(qr, quietZone: (2048 - 177) ~/ 2 + 1),
      throwsRangeError,
    );
    expect(
      () => encodeQrVectorGraphics(qr, darkColor: -1),
      throwsArgumentError,
    );
    expect(
      () => encodeQrVectorGraphics(qr, lightColor: 0x100000000),
      throwsArgumentError,
    );
  });

  test('smaller than compiling the SVG of the same symbol', () {
    for (final data in ['https://example.com/', 'x' * 900, 'x' * 2900]) {
      final qr = QrEncoder.encode(data, ecLevel: QrEcLevel.low);
      final direct = encodeQrVectorGraphics(qr);
      final viaSvg = encodeSvg(
        xml: qr.toSvg(moduleSize: 1),
        debugName: 'qr',
        enableMaskingOptimizer: false,
        enableClippingOptimizer: false,
        enableOverdrawOptimizer: false,
      );
      expect(
        direct.length,
        lessThan(viaSvg.length * 0.6),
        reason: 'version ${qr.version}',
      );
    }
  });
}
