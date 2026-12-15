import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qr_gen/qr_encoder.dart';
import 'package:qr_vector_graphics/qr_vector_graphics_encoder.dart';
import 'package:vector_graphics_codec/vector_graphics_codec.dart';
import 'package:vector_graphics_compiler/vector_graphics_compiler.dart'
    show encodeSvg;

/// What a decoded drawing contains: its size, its paints and the
/// rectangles of each path, checked to be axis-aligned with whole-number
/// corners.
class _Drawing implements VectorGraphicsCodecListener {
  double? width, height;
  final paints = <int, int>{}; // id -> colour
  final paths = <int, List<Rectangle<int>>>{};
  final draws = <(int, int?)>[]; // (path, paint)

  late int _path;
  final _points = <(double, double)>[];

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
  }

  @override
  void onPathMoveTo(double x, double y) {
    expect(_points, isEmpty, reason: 'a subpath is closed before the next');
    _points.add((x, y));
  }

  @override
  void onPathLineTo(double x, double y) => _points.add((x, y));

  @override
  void onPathClose() {
    expect(_points, hasLength(4));
    for (final (x, y) in _points) {
      expect(x, x.roundToDouble());
      expect(y, y.roundToDouble());
    }
    final [(x0, y0), (x1, y1), (x2, y2), (x3, y3)] = _points;
    // Clockwise from the top-left corner.
    expect([y1, x2, y3, x3], [y0, x1, y2, x0]);
    expect(x1 > x0 && y2 > y1, isTrue);
    paths[_path]!.add(
      Rectangle(x0.toInt(), y0.toInt(), (x1 - x0).toInt(), (y2 - y1).toInt()),
    );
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

/// Checks that [bytes] draw exactly the dark modules of [qr], each once.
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
    expect(drawing.paths[background], [Rectangle(0, 0, side, side)]);
  }
  final (modules, paint) = drawing.draws.last;
  expect(drawing.paints[paint], dark);

  final covered = Uint8List(qr.size * qr.size);
  for (final rect in drawing.paths[modules]!) {
    for (var y = rect.top; y < rect.top + rect.height; y++) {
      for (var x = rect.left; x < rect.left + rect.width; x++) {
        final r = y - quietZone, c = x - quietZone;
        expect(
          r >= 0 && c >= 0 && r < qr.size && c < qr.size,
          isTrue,
          reason: '$rect reaches into the quiet zone',
        );
        covered[r * qr.size + c]++;
      }
    }
  }
  for (var r = 0; r < qr.size; r++) {
    for (var c = 0; c < qr.size; c++) {
      expect(
        covered[r * qr.size + c],
        qr.isDark(r, c) ? 1 : 0,
        reason: 'module ($r, $c), version ${qr.version}',
      );
    }
  }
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

  test('columns become one rectangle', () {
    // Version 1: a 21 x 21 grid with the left half dark.
    final modules = Uint8List.fromList([
      for (var r = 0; r < 21; r++)
        for (var c = 0; c < 21; c++) c < 10 ? 1 : 0,
    ]);
    final qr = QrMatrix.fromModules(
      modules,
      version: 1,
      ecLevel: QrEcLevel.low,
      mask: 0,
    );
    final drawing = _decode(encodeQrVectorGraphics(qr, quietZone: 0));
    expect(drawing.paths[drawing.draws.last.$1], [
      const Rectangle(0, 0, 10, 21),
    ]);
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
