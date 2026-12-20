import 'dart:isolate';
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
/// a [width] x [height] grid: the vertical edges each centre's rightward ray
/// crosses, downward ones counting +1 and upward ones -1.
List<int> _winding(List<List<(int, int)>> polygons, int width, int height) {
  // Each vertical edge at x adds its sign to the squares left of it in its
  // rows: mark the change at x, then sum each row from the right.
  final stride = width + 1;
  final change = List.filled(height * stride, 0);
  for (final polygon in polygons) {
    for (var i = 0; i < polygon.length; i++) {
      final (x0, y0) = polygon[i];
      final (x1, y1) = polygon[(i + 1) % polygon.length];
      if (x0 != x1) continue;
      if (x0 < 0 || x0 > width || min(y0, y1) < 0 || max(y0, y1) > height) {
        fail('Edge from ($x0, $y0) to ($x1, $y1) leaves the drawing');
      }
      for (var y = min(y0, y1); y < max(y0, y1); y++) {
        change[y * stride + x0] += y1 > y0 ? 1 : -1;
      }
    }
  }
  final winding = List.filled(width * height, 0);
  for (var y = 0; y < height; y++) {
    var sum = change[y * stride + width];
    for (var x = width - 1; x >= 0; x--) {
      winding[y * width + x] = sum;
      sum += change[y * stride + x];
    }
  }
  return winding;
}

/// Checks that [bytes] draw exactly the dark modules of [grid] inside a
/// quiet zone of [quietZone] modules (by default the grid's own): winding
/// number 1 at each dark module and 0 everywhere else, so that both fill
/// rules give the same picture.
void _expectDraws(
  Uint8List bytes,
  ModuleGrid grid, {
  int? quietZone,
  int dark = 0xFF000000,
  int? light = 0xFFFFFFFF,
}) {
  final zone = quietZone ?? grid.quietZone;
  final drawing = _decode(bytes);
  final width = grid.width + 2 * zone, height = grid.height + 2 * zone;
  expect([drawing.width, drawing.height], [width, height]);

  if (light == null) {
    expect(drawing.draws, hasLength(1));
  } else {
    expect(drawing.draws, hasLength(2));
    final (background, paint) = drawing.draws.first;
    expect(drawing.paints[paint], light);
    expect(drawing.paths[background], [
      [(0, 0), (width, 0), (width, height), (0, height)],
    ]);
  }
  final (modules, paint) = drawing.draws.last;
  expect(drawing.paints[paint], dark);
  expect(drawing.fillTypes[modules], 0, reason: 'non-zero');

  final winding = _winding(drawing.paths[modules]!, width, height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final r = y - zone, c = x - zone;
      final isDark =
          r >= 0 &&
          c >= 0 &&
          r < grid.height &&
          c < grid.width &&
          grid.isDark(r, c);
      if (winding[y * width + x] != (isDark ? 1 : 0)) {
        fail(
          'Module ($r, $c) of $grid: winding number '
          '${winding[y * width + x]}, expected ${isDark ? 1 : 0}',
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
          _expectDraws(encodeQrVectorGraphics(qr), ModuleGrid.qr(qr));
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
        ModuleGrid.qr(qr),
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
    _expectDraws(
      encodeQrVectorGraphics(qr, quietZone: 0),
      ModuleGrid.qr(qr),
      quietZone: 0,
    );
    expect(outlinesOf(qr), [
      [(7, 0), (7, 7), (0, 7), (0, 0)], // clockwise
      [(1, 6), (6, 6), (6, 1), (1, 1)], // anticlockwise
    ]);
  });

  test('modules touching at a corner stay separate outlines', () {
    final qr = _grid(1, (r, c) => (r + c).isEven);
    _expectDraws(
      encodeQrVectorGraphics(qr, quietZone: 0),
      ModuleGrid.qr(qr),
      quietZone: 0,
    );
    final outlines = outlinesOf(qr);
    expect(outlines, hasLength(221)); // one per dark module
    expect(outlines.every((o) => o.length == 4), isTrue);
  });

  test('random grids of any width and height', () {
    final random = Random(2);
    for (var i = 0; i < 300; i++) {
      final width = 1 + random.nextInt(80), height = 1 + random.nextInt(80);
      final density = [0.0, 1.0, random.nextDouble()][i % 3];
      final grid = ModuleGrid(width, height, [
        for (var j = 0; j < width * height; j++)
          random.nextDouble() < density ? 1 : 0,
      ], quietZone: random.nextInt(6));
      _expectDraws(encodeModuleGrid(grid), grid);
    }
  });

  test('Aztec codes, compact and full', () {
    final random = Random(3);
    final sizes = <int>{};
    var fullSymbols = 0;
    for (final length in [1, 5, 13, 30, 60, 100, 300, 600, 900, 1500]) {
      final data = [for (var i = 0; i < length; i++) random.nextInt(256)];
      final grid = ModuleGrid.aztec(data);
      expect(grid.width, grid.height);
      expect(grid.quietZone, 0);
      sizes.add(grid.width);
      // The bullseye: rings around the centre module, dark at even
      // distances, out to 4 modules in a compact symbol and 6 in a full
      // one, whose ring at 6 is all dark.
      final m = grid.width ~/ 2;
      bool ringDark(int d) => [
        for (var i = -d; i <= d; i++) ...[
          grid.isDark(m - d, m + i),
          grid.isDark(m + d, m + i),
          grid.isDark(m + i, m - d),
          grid.isDark(m + i, m + d),
        ],
      ].every((dark) => dark);
      final full = ringDark(6);
      final bullseye = full ? 6 : 4;
      for (var r = m - bullseye; r <= m + bullseye; r++) {
        for (var c = m - bullseye; c <= m + bullseye; c++) {
          final distance = max((r - m).abs(), (c - m).abs());
          expect(
            grid.isDark(r, c),
            distance.isEven,
            reason: '$length bytes, module ($r, $c)',
          );
        }
      }
      // The orientation marks at the corners of the next ring, which only
      // read right way round: three dark modules at the top left, two at
      // the top right, one at the bottom right, none at the bottom left.
      final d = bullseye + 1;
      for (final (r, c, dark) in [
        (-d, -d, true), (-d, -d + 1, true), (-d + 1, -d, true), //
        (-d, d, true), (-d + 1, d, true), (-d, d - 1, false),
        (d - 1, d, true), (d, d, false), (d, d - 1, false),
        (d, -d, false), (d - 1, -d, false), (d, -d + 1, false),
      ]) {
        expect(
          grid.isDark(m + r, m + c),
          dark,
          reason: '$length bytes, orientation mark ($r, $c)',
        );
      }
      if (full) fullSymbols++;
      _expectDraws(encodeModuleGrid(grid), grid);
    }
    expect(sizes.first, 15, reason: 'one byte fits the smallest, compact');
    expect(sizes.last, greaterThan(100), reason: '1500 bytes need many layers');
    expect(fullSymbols, inInclusiveRange(1, 9), reason: 'compact and full');
  });

  test('Data Matrix symbols', () {
    final random = Random(4);
    for (final length in [1, 10, 50, 300, 600]) {
      final data = [for (var i = 0; i < length; i++) random.nextInt(256)];
      final grid = ModuleGrid.dataMatrix(data);
      expect(grid.quietZone, 1);
      // The finder: solid left and bottom edges, alternating top and right.
      final w = grid.width, h = grid.height;
      for (var r = 0; r < h; r++) {
        expect(grid.isDark(r, 0), isTrue, reason: 'left, row $r');
        expect(grid.isDark(r, w - 1), (h - 1 - r).isEven, reason: 'right $r');
      }
      for (var c = 0; c < w; c++) {
        expect(grid.isDark(h - 1, c), isTrue, reason: 'bottom, column $c');
        expect(grid.isDark(0, c), c.isEven, reason: 'top, column $c');
      }
      _expectDraws(encodeModuleGrid(grid), grid);
    }
  });

  test('PDF417 symbols', () {
    final random = Random(13);
    const start = '11111111010101000', stop = '111111101000101001';
    for (final length in [1, 10, 100, 300, 600, 900]) {
      for (final (level, rowHeight) in [(2, 3), (5, 2), (4, 4)]) {
        final data = [for (var i = 0; i < length; i++) random.nextInt(256)];
        final grid = ModuleGrid.pdf417(
          data,
          errorCorrectionLevel: level,
          rowHeight: rowHeight,
        );
        expect(grid.quietZone, 2);
        expect(grid.height % rowHeight, 0);
        // 17 modules per codeword: start, left indicator, data, right
        // indicator, and a stop pattern of 18.
        expect((grid.width - 1) % 17, 0);
        String row(int r) => [
          for (var c = 0; c < grid.width; c++) grid.isDark(r, c) ? '1' : '0',
        ].join();
        for (var r = 0; r < grid.height; r++) {
          final modules = row(r);
          expect(modules, startsWith(start), reason: '$length bytes, row $r');
          expect(modules, endsWith(stop), reason: '$length bytes, row $r');
          if (r % rowHeight != 0) {
            expect(modules, row(r - r % rowHeight), reason: 'repeated row');
          }
        }
        _expectDraws(encodeModuleGrid(grid), grid);
      }
    }
  });

  // Symbols that ZXing 3.5.3 decoded back to their data, kept to catch any
  // change in what package:barcode or this package produce.
  test('known Aztec, Data Matrix and PDF417 symbols', () {
    final text = 'UL 2026-12-20 #42'.codeUnits;
    const binary = [0, 1, 127, 128, 200, 255];
    for (final (grid, rows) in [
      (ModuleGrid.aztec(text), _aztecText),
      (ModuleGrid.aztec(binary), _aztecBinary),
      (ModuleGrid.dataMatrix(text), _dataMatrixText),
      (ModuleGrid.dataMatrix(binary), _dataMatrixBinary),
      // 7 and 8 rows: not multiples of 3, so the left row indicators
      // package:barcode gets wrong are rewritten. One line per row.
      (ModuleGrid.pdf417(text, errorCorrectionLevel: 1), _pdf417Text),
      (ModuleGrid.pdf417(binary), _pdf417Binary),
    ]) {
      final rowHeight = rows == _pdf417Text || rows == _pdf417Binary ? 3 : 1;
      expect([
        for (var r = 0; r < grid.height; r += rowHeight)
          [
            for (var c = 0; c < grid.width; c++) grid.isDark(r, c) ? '#' : '.',
          ].join(),
      ], rows);
    }
  });

  test('Aztec, Data Matrix and PDF417 arguments', () {
    expect(() => ModuleGrid.aztec([256]), throwsArgumentError);
    expect(() => ModuleGrid.aztec([-1]), throwsArgumentError);
    expect(() => ModuleGrid.dataMatrix([300]), throwsArgumentError);
    expect(() => ModuleGrid.aztec([1], minEccPercent: 101), throwsRangeError);
    expect(() => ModuleGrid.aztec([1], layers: -1), throwsRangeError);
    // 1,300 characters fit 132 x 132; more need 144 x 144.
    expect(ModuleGrid.dataMatrix(List.filled(1300, 65)).width, 132);
    expect(
      () => ModuleGrid.dataMatrix(List.filled(1500, 65)),
      throwsArgumentError,
    );
    expect(() => ModuleGrid.pdf417([256]), throwsArgumentError);
    expect(
      () => ModuleGrid.pdf417([1], errorCorrectionLevel: 9),
      throwsRangeError,
    );
    expect(() => ModuleGrid.pdf417([1], rowHeight: 0), throwsRangeError);
    expect(
      () => ModuleGrid.pdf417([1], preferredRatio: 0),
      throwsArgumentError,
    );
  });

  test('module grids', () {
    final grid = ModuleGrid(3, 2, [1, 0, 0, 0, 2, 0], quietZone: 1);
    expect(grid.isDark(0, 0), isTrue);
    expect(grid.isDark(1, 1), isTrue, reason: 'any non-zero value is dark');
    expect(grid.isDark(1, 2), isFalse);
    expect(grid.modules, [1, 0, 0, 0, 1, 0]);
    expect(() => grid.modules[0] = 0, throwsUnsupportedError);
    expect(() => grid.isDark(2, 0), throwsRangeError);
    expect(() => grid.isDark(0, 3), throwsRangeError);

    expect(grid, ModuleGrid(3, 2, [1, 0, 0, 0, 1, 0], quietZone: 1));
    expect(
      grid.hashCode,
      ModuleGrid(3, 2, [1, 0, 0, 0, 1, 0], quietZone: 1).hashCode,
    );
    expect(grid, isNot(ModuleGrid(3, 2, [1, 0, 0, 0, 1, 1], quietZone: 1)));
    expect(grid, isNot(ModuleGrid(3, 2, [1, 0, 0, 0, 1, 0])));
    expect(grid, isNot(ModuleGrid(2, 3, [1, 0, 0, 0, 1, 0], quietZone: 1)));

    expect(() => ModuleGrid(0, 1, []), throwsRangeError);
    expect(() => ModuleGrid(1, 0, []), throwsRangeError);
    expect(() => ModuleGrid(2, 2, [1, 0, 1]), throwsArgumentError);
    expect(() => ModuleGrid(1, 1, [1], quietZone: -1), throwsRangeError);

    final qr = QrEncoder.encode('grid');
    expect(ModuleGrid.qr(qr).quietZone, 4);
    expect(identical(ModuleGrid.qr(qr), ModuleGrid.qr(qr)), isTrue);
    expect(ModuleGrid.qr(qr), ModuleGrid.qr(QrEncoder.encode('grid')));
  });

  test('a grid built in another isolate', () async {
    final data = List.generate(300, (i) => i * 7 % 256);
    final grid = await Isolate.run(() => ModuleGrid.aztec(data));
    expect(grid, ModuleGrid.aztec(data));
    _expectDraws(encodeModuleGrid(grid), grid);
  });

  test('the longer side limits the quiet zone', () {
    final grid = ModuleGrid(2000, 1, List.filled(2000, 1));
    expect(encodeModuleGrid(grid, quietZone: 24), isNotEmpty);
    expect(() => encodeModuleGrid(grid, quietZone: 25), throwsRangeError);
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
      ModuleGrid.qr(qr),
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

const _aztecText = [
  '#.##..###.####.####',
  '###....#...#..#....',
  '....#...#.#.##..#.#',
  '##..#####.#...#..##',
  '.#####.#..###.#.#.#',
  '###.############..#',
  '##...#.......#.#...',
  '..##.#.#####.###.#.',
  '..####.#...#.#.....',
  '#.##.#.#.#.#.#.#.#.',
  '#.##.#.#...#.###..#',
  '...#.#.#####.###.#.',
  '.#####.......#..#..',
  '..#..###########..#',
  '#.#...###.......#..',
  '.######...#.#..##..',
  '....#.#.#.....#.#.#',
  '..#...##....#...#..',
  '....#.#....#..#....',
];

const _aztecBinary = [
  '....########.##',
  '##..#..#..####.',
  '####....#.#.#..',
  '#.###########.#',
  '...#.......#..#',
  '####.#####.#...',
  '...#.#...#.#..#',
  '..##.#.#.#.##.#',
  '..##.#...#.#.##',
  '.###.#####.####',
  '..##.......##.#',
  '...############',
  '.#...#..#.#..##',
  '...##.#....#...',
  '..######...#..#',
];

const _dataMatrixText = [
  '#.#.#.#.#.#.#.#.',
  '#.#..#.#..#.####',
  '#..##.##........',
  '##.#.###..#.#..#',
  '#...#..#.#.#..#.',
  '#.#.#..#......##',
  '#.##.#...####.#.',
  '#.#..#....######',
  '##.#..###.##.##.',
  '##...###....##.#',
  '#.#...##....#.#.',
  '###.#..........#',
  '#.###.##.#..##..',
  '#......#..#.##.#',
  '###..#..#..##.#.',
  '################',
];

const _dataMatrixBinary = [
  '#.#.#.#.#.#.#.#.',
  '#.....#.###.#.##',
  '#......##...###.',
  '#.#....#.#.##.##',
  '#.##..#.#.#.##..',
  '###.###.###.#..#',
  '##.######...#...',
  '#.##..##.####..#',
  '#.#....##.#.#...',
  '##...#####..##.#',
  '#...#.#####..#..',
  '#...#.##....#.##',
  '##...#.##.......',
  '######...##..#.#',
  '##.#....##..#.#.',
  '################',
];

const _pdf417Text = [
  '########.#.#.#...#####.#.#.#####..##.#.#.....##....#....#.###.###...####.#.#.####....#######.#...#.#..#',
  '########.#.#.#...#####.#.#..##....##.....#.###.#...##.#.#####...###.####.#.#..#......#######.#...#.#..#',
  '########.#.#.#...###.#.#.######...#.#..##...#####..#...##.##.####...##.#.#..#####....#######.#...#.#..#',
  '########.#.#.#...##.#.####..#####.####.#...#..####.#.#..###.###.....#.#.####..####...#######.#...#.#..#',
  '########.#.#.#...##.#.###...#.....#.####..#...####.#####.#...#.##...####.#.###..###..#######.#...#.#..#',
  '########.#.#.#...####.#.####.#....##..#####..#..#..#.#.###...######.####.#.####..#...#######.#...#.#..#',
  '########.#.#.#...###.#..###.#####.#.##....##....#..####.##..#...###.##.#..###.####...#######.#...#.#..#',
];

const _pdf417Binary = [
  '########.#.#.#...#####.#.#.#####..##.#.#....##.....##...###...##.#..####.#.#.####....#######.#...#.#..#',
  '########.#.#.#...######.#.#...###.#####.#.#.##.....####.#.#....#....####.#.#..#......#######.#...#.#..#',
  '########.#.#.#...###.#.#.######...###.#####...#.##.##...#.######.#..###.#.#...######.#######.#...#.#..#',
  '########.#.#.#...##.#.####..#####.###.##...#....##.#....##...##..#..#.#.####..####...#######.#...#.#..#',
  '########.#.#.#...###.#.###....##..###...#.##....#..##.##.####.....#.####.#.###..###..#######.#...#.#..#',
  '########.#.#.#...####.#.####.#....#....#.##..#####.#...####...#...#.###.#.#####.#....#######.#...#.#..#',
  '########.#.#.#...###.#..###.#####.#...#.###.###....#...###..###.#...##.#..###.####...#######.#...#.#..#',
  '########.#.#.#...#####.#..#.##....###..#.##.#......###.##.###....#..#.#.######.###...#######.#...#.#..#',
];
