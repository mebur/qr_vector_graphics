import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_vector_graphics/qr_vector_graphics.dart';
import 'package:qr_vector_graphics/src/maxicode_drawing.dart'
    show maxiCodeOutlines;
import 'package:qr_vector_graphics/src/maxicode_tables.dart';
import 'package:vector_graphics_codec/vector_graphics_codec.dart';

final double _long = 2 / sqrt(3);

/// The centre of the module in [row], [column], in drawing units without
/// the quiet zone.
(double, double) _centre(int row, int column) =>
    (column + 0.5 + (row & 1) * 0.5, _long / 2 + row * 0.75 * _long);

/// Records the polygons of every path in a drawing, with cubic curves
/// flattened into 32 segments.
class _Polygons extends VectorGraphicsCodecListener {
  final paths = <int, List<List<(double, double)>>>{};
  final drawn = <int>[];
  List<List<(double, double)>>? _path;
  double? width, height;

  @override
  void onSize(double width, double height) {
    this.width = width;
    this.height = height;
  }

  @override
  void onPathStart(int id, int fillType) => paths[id] = _path = [];

  @override
  void onPathMoveTo(double x, double y) => _path!.add([(x, y)]);

  @override
  void onPathLineTo(double x, double y) => _path!.last.add((x, y));

  @override
  void onPathCubicTo(
    double x1,
    double y1,
    double x2,
    double y2,
    double x3,
    double y3,
  ) {
    final (x0, y0) = _path!.last.last;
    for (var i = 1; i <= 32; i++) {
      final t = i / 32, u = 1 - t;
      _path!.last.add((
        u * u * u * x0 +
            3 * u * u * t * x1 +
            3 * u * t * t * x2 +
            t * t * t * x3,
        u * u * u * y0 +
            3 * u * u * t * y1 +
            3 * u * t * t * y2 +
            t * t * t * y3,
      ));
    }
  }

  @override
  void onPathClose() {}

  @override
  void onPathFinished() => _path = null;

  @override
  void onDrawPath(int pathId, int? paintId, int? patternId) =>
      drawn.add(pathId);

  @override
  void noSuchMethod(Invocation invocation) {}
}

/// The winding number of [polygons] around (x, y).
int _winding(List<List<(double, double)>> polygons, double x, double y) {
  var winding = 0;
  for (final polygon in polygons) {
    for (var i = 0; i < polygon.length; i++) {
      final (x0, y0) = polygon[i];
      final (x1, y1) = polygon[(i + 1) % polygon.length];
      if (y0 <= y &&
          y1 > y &&
          (x1 - x0) * (y - y0) - (x - x0) * (y1 - y0) > 0) {
        winding++;
      } else if (y1 <= y &&
          y0 > y &&
          (x1 - x0) * (y - y0) - (x - x0) * (y1 - y0) < 0) {
        winding--;
      }
    }
  }
  return winding;
}

/// Checks that the dark path of [bytes] covers exactly [symbol]'s dark
/// modules (at their centres and near each corner) and the bullseye rings.
void _expectDraws(Uint8List bytes, MaxiCode symbol, {double quietZone = 1}) {
  final drawing = _Polygons();
  const VectorGraphicsCodec().decode(ByteData.sublistView(bytes), drawing);
  expect(drawing.width, closeTo(30 + 2 * quietZone, 1e-5));
  expect(drawing.height, closeTo(maxiCodeHeight + 2 * quietZone, 1e-5));
  final dark = drawing.paths[drawing.drawn.last]!;
  for (var r = 0; r < MaxiCode.rows; r++) {
    for (var c = 0; c < MaxiCode.columns; c++) {
      if (maxiCodeBitNumbers[r * 30 + c] == noModule) continue;
      final (cx, cy) = _centre(r, c);
      final expected = symbol.isDark(r, c) ? 1 : 0;
      // The centre, and 0.45 of the way to each corner.
      for (final (dx, dy) in [
        (0.0, 0.0),
        (0.0, -_long / 2),
        (0.5, -_long / 4),
        (0.5, _long / 4),
        (0.0, _long / 2),
        (-0.5, _long / 4),
        (-0.5, -_long / 4),
      ]) {
        final x = quietZone + cx + 0.9 * dx, y = quietZone + cy + 0.9 * dy;
        if (_winding(dark, x, y) != expected) {
          fail('Row $r, column $c at ($dx, $dy): not $expected');
        }
      }
    }
  }
  // Along a ray from the bullseye centre: light, then dark and light
  // rings of equal width out to a diameter of 9.
  final (bx, by) = _centre(16, 14);
  final step = (9 - _long) / 5;
  for (var band = -1; band < 5; band++) {
    for (final (fraction, angle) in [(0.1, 0.3), (0.5, 1.9), (0.9, 3.5)]) {
      final radius = band < 0
          ? _long / 2 * fraction
          : (_long + (band + fraction) * step) / 2;
      final x = quietZone + bx + radius * cos(angle);
      final y = quietZone + by + radius * sin(angle);
      expect(_winding(dark, x, y), band.isEven ? 1 : 0, reason: 'band $band');
    }
  }
  // Just outside the bullseye: light.
  expect(_winding(dark, quietZone + bx + 4.6, quietZone + by), 0);
}

MaxiCode _pinned(List<String> rows) => MaxiCode([
  for (final row in rows)
    for (final module in row.split('')) module == '#' ? 1 : 0,
]);

final _key = GlobalKey();

void main() {
  test('symbols ZXing 3.5.3 decoded back to their data', () {
    // Drawn, and decoded by ZXing's MaxiCodeReader with PURE_BARCODE.
    expect(MaxiCode.encode('ID 2026-12-20 #42'.codeUnits), _pinned(_textMode4));
    expect(
      MaxiCode.encode([0, 1, 127, 128, 200, 255], mode: 5),
      _pinned(_binaryMode5),
    );
    // UTF-8 with ECI 26, decoded by zxing-cpp 3.2.2 (ZXing 3.5.3 ignores
    // MaxiCode ECI).
    expect(
      MaxiCode.encode(utf8.encode('Malmö–Köpenhamn 🚆 ¥€'), eci: 26),
      _pinned(_utf8Eci),
    );
    // Symbol 4 of 8 in a structured append sequence, decoded by zxing-cpp
    // to its text without the marker.
    expect(
      MaxiCode.encode(
        'PART 4 OF 8'.codeUnits,
        structuredAppend: (index: 4, count: 8),
      ),
      _pinned(_structuredAppend),
    );
    // Mode 6, reader initialisation: zxing-cpp read it with ReaderInit.
    expect(
      MaxiCode.encode('SET BEEP OFF'.codeUnits, mode: 6),
      _pinned(_readerInit),
    );
    // zint 2.x, through zxing-cpp 3.2.2's encoder, draws the same symbol:
    // a latch to lower case, a shift, numeric compaction.
    expect(
      MaxiCode.encode('Hello, World! 123456789 abc'.codeUnits),
      _pinned(_sameAsZint),
    );
    // Windows-1252 with ECI 23, decoded by zxing-cpp.
    expect(
      MaxiCode.encodeText('“Hello” — it’s 9€ … ok™'),
      _pinned(_windows1252),
    );
    // Windows-1251 with ECI 22: decoded by zxing-cpp, and drawn the same
    // by zint, locking into set D for the lower case.
    expect(MaxiCode.encodeText('Привет – «мир» €'), _pinned(_windows1251));
    // Windows-1250 with ECI 21: decoded by zxing-cpp, and drawn the same
    // by zint.
    expect(MaxiCode.encodeText('Łódź – Kraków €'), _pinned(_windows1250));
    // Two runs of nine digits, each in six codewords, and a 3SHIFTA from
    // set B.  Decoded by ZXing and zxing-cpp.
    expect(
      MaxiCode.encode('Order 123456789012 for abc 987654321xyz'.codeUnits),
      _pinned(_numeric),
    );
    // Decoded as "00123", GS, "840", GS, "001", GS, then the message.
    expect(
      MaxiCode.structuredCarrier(
        postcode: '00123',
        countryCode: 840,
        serviceClass: 1,
        message: 'ID 2026-12-20 #42'.codeUnits,
      ),
      _pinned(_carrierMode2),
    );
    // Decoded as "B1050 ", GS, "056", GS, "999", GS, "Hello".
    expect(
      MaxiCode.structuredCarrier(
        postcode: 'B1050',
        countryCode: 56,
        serviceClass: 999,
        message: 'Hello'.codeUnits,
      ),
      _pinned(_carrierMode3),
    );
  });

  test('structured carrier messages', () {
    int mode(MaxiCode symbol) {
      // The mode is the low 4 bits of codeword 0.
      var codeword = 0;
      for (var i = 0; i < 990; i++) {
        final bit = maxiCodeBitNumbers[i];
        if (bit >= 0 && bit < 6 && symbol.modules[i] != 0) {
          codeword |= 1 << (5 - bit);
        }
      }
      return codeword & 0x0F;
    }

    for (final (postcode, expected) in [
      ('0', 2),
      ('999999999', 2),
      ('1234567890', null),
      ('', 3),
      ('A', 3),
      ('ZZ 9-/', 3),
      ('ABCDEFG', null),
      ('ab1', null),
      ('A\u001DB', null),
    ]) {
      MaxiCode build() => MaxiCode.structuredCarrier(
        postcode: postcode,
        countryCode: 840,
        serviceClass: 1,
        message: List.filled(84, 65),
      );
      if (expected == null) {
        expect(build, throwsArgumentError, reason: postcode);
      } else {
        final symbol = build();
        expect(mode(symbol), expected, reason: postcode);
        _expectDraws(encodeMaxiCode(symbol), symbol);
      }
    }
    MaxiCode structured({int country = 0, int service = 0, int length = 0}) =>
        MaxiCode.structuredCarrier(
          postcode: '1',
          countryCode: country,
          serviceClass: service,
          message: List.filled(length, 65),
        );
    expect(() => structured(length: 85), throwsArgumentError);
    expect(() => structured(country: 1000), throwsRangeError);
    expect(() => structured(country: -1), throwsRangeError);
    expect(() => structured(service: 1000), throwsRangeError);
    expect(structured(country: 999, service: 999), isNot(structured()));
    expect(mode(MaxiCode.encode([65])), 4);
    expect(mode(MaxiCode.encode([65], mode: 5)), 5);
    expect(() => MaxiCode.encode([65], mode: 2), throwsArgumentError);
    expect(() => MaxiCode.encode([65], mode: 7), throwsArgumentError);
  });

  test('fixed modules and capacity', () {
    final random = Random(3);
    for (final mode in [4, 5]) {
      final capacity = mode == 4 ? 93 : 77;
      const upper = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 ';
      for (final length in [0, 1, 20, capacity]) {
        final data = [
          for (var i = 0; i < length; i++)
            upper.codeUnitAt(random.nextInt(upper.length)),
        ];
        final symbol = MaxiCode.encode(data, mode: mode);
        for (var i = 0; i < 990; i++) {
          final bit = maxiCodeBitNumbers[i];
          if (bit == fixedDark) expect(symbol.modules[i], 1);
          if (bit == fixedLight || bit == noModule) {
            expect(symbol.modules[i], 0);
          }
        }
        _expectDraws(encodeMaxiCode(symbol), symbol);
      }
      expect(
        () => MaxiCode.encode(List.filled(capacity + 1, 65), mode: mode),
        throwsArgumentError,
      );
    }
    // Nine digits take six codewords.
    MaxiCode.encode(List.filled(138, 0x37));
    expect(() => MaxiCode.encode(List.filled(139, 0x37)), throwsArgumentError);
    MaxiCode.encode(List.filled(113, 0x30), mode: 5);
    expect(
      () => MaxiCode.encode(List.filled(114, 0x30), mode: 5),
      throwsArgumentError,
    );
    // Lower case latches to set B, and 0xC8 locks into set C: one
    // codeword each after two.
    expect(() => MaxiCode.encode(List.filled(93, 97)), throwsArgumentError);
    MaxiCode.encode(List.filled(92, 97));
    MaxiCode.encode(List.filled(91, 200));
    expect(() => MaxiCode.encode(List.filled(92, 200)), throwsArgumentError);
  });

  test('ECI designators', () {
    List<int> codewords(MaxiCode symbol) {
      final codewords = List.filled(144, 0);
      for (var i = 0; i < 990; i++) {
        final bit = maxiCodeBitNumbers[i];
        if (bit >= 0 && symbol.modules[i] != 0) {
          codewords[bit ~/ 6] |= 1 << (5 - bit % 6);
        }
      }
      return codewords;
    }

    // ECI is codeword 27, then the number: 0xxxxx, 10xxxx xxxxxx,
    // 110xxx xxxxxx xxxxxx, 111xxx xxxxxx xxxxxx xxxxxx. 'A' is 1.
    for (final (eci, designator) in [
      (0, [0]),
      (26, [26]),
      (31, [31]),
      (32, [0x20, 32]),
      (1023, [0x2F, 63]),
      (1024, [0x30, 16, 0]),
      (32767, [0x37, 63, 63]),
      (32768, [0x38, 8, 0, 0]),
      (999999, [0x3B, 52, 8, 63]),
    ]) {
      expect(
        codewords(
          MaxiCode.encode([65], eci: eci),
        ).sublist(1, 4 + designator.length),
        [27, ...designator, 1, 33],
        reason: 'ECI $eci',
      );
    }
    // In mode 5 and after the primary message of mode 2.
    expect(codewords(MaxiCode.encode([65], mode: 5, eci: 26)).sublist(0, 4), [
      5,
      27,
      26,
      1,
    ]);
    expect(
      codewords(
        MaxiCode.structuredCarrier(
          postcode: '1',
          countryCode: 1,
          serviceClass: 1,
          message: [65],
          eci: 1024,
        ),
      ).sublist(20, 26),
      [27, 0x30, 16, 0, 1, 33],
    );
    // The designator counts towards the capacity.
    MaxiCode.encode(List.filled(91, 65), eci: 26);
    expect(
      () => MaxiCode.encode(List.filled(92, 65), eci: 26),
      throwsArgumentError,
    );
    expect(() => MaxiCode.encode([65], eci: -1), throwsRangeError);
    expect(() => MaxiCode.encode([65], eci: 1000000), throwsRangeError);
  });

  test('structured append', () {
    List<int> codewords(MaxiCode symbol) {
      final codewords = List.filled(144, 0);
      for (var i = 0; i < 990; i++) {
        final bit = maxiCodeBitNumbers[i];
        if (bit >= 0 && symbol.modules[i] != 0) {
          codewords[bit ~/ 6] |= 1 << (5 - bit % 6);
        }
      }
      return codewords;
    }

    // PAD, then (index - 1) << 3 | (count - 1), before an ECI.
    for (final (index, count) in [(1, 2), (2, 2), (3, 8), (8, 8)]) {
      expect(
        codewords(
          MaxiCode.encode(
            [65],
            eci: 26,
            structuredAppend: (index: index, count: count),
          ),
        ).sublist(0, 6),
        [4, 33, (index - 1) << 3 | (count - 1), 27, 26, 1],
      );
    }
    expect(
      codewords(
        MaxiCode.encode([65], mode: 5, structuredAppend: (index: 2, count: 3)),
      ).sublist(0, 4),
      [5, 33, 10, 1],
    );
    // In modes 2 and 3, at the start of the secondary message.
    expect(
      codewords(
        MaxiCode.structuredCarrier(
          postcode: '1',
          countryCode: 1,
          serviceClass: 1,
          message: [65],
          structuredAppend: (index: 3, count: 5),
        ),
      ).sublist(20, 23),
      [33, 20, 1],
    );
    MaxiCode.encode(
      List.filled(91, 65),
      structuredAppend: (index: 1, count: 2),
    );
    expect(
      () => MaxiCode.encode(
        List.filled(92, 65),
        structuredAppend: (index: 1, count: 2),
      ),
      throwsArgumentError,
    );
    for (final (index, count) in [(1, 1), (1, 9), (0, 2), (3, 2)]) {
      expect(
        () => MaxiCode.encode(
          [65],
          structuredAppend: (index: index, count: count),
        ),
        throwsRangeError,
      );
    }

    // encodeSequence: upper case and spaces are one set A codeword each,
    // so each symbol's text can be read back from its codewords.
    String text(MaxiCode symbol, int mode) {
      final all = codewords(symbol);
      final message = [
        ...all.sublist(1, 10),
        ...all.sublist(20, mode == 4 ? 104 : 88),
      ];
      final chars = <int>[];
      for (final codeword in message.skip(2)) {
        if (codeword == 33) break;
        chars.add(maxiCodeSets[0][codeword]);
      }
      return String.fromCharCodes(chars);
    }

    final random = Random(6);
    const letters = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ ';
    for (final (length, mode, symbols) in [
      (93, 4, 1),
      (94, 4, 2),
      (91 * 8, 4, 8),
      (300, 5, 4),
    ]) {
      final data = String.fromCharCodes([
        for (var i = 0; i < length; i++)
          letters.codeUnitAt(random.nextInt(letters.length)),
      ]);
      final sequence = MaxiCode.encodeSequence(data.codeUnits, mode: mode);
      expect(sequence, hasLength(symbols), reason: '$length');
      if (symbols == 1) {
        expect(sequence.single, MaxiCode.encode(data.codeUnits, mode: mode));
        continue;
      }
      final parts = [for (final symbol in sequence) text(symbol, mode)];
      expect(parts.join(), data);
      for (var i = 0; i < sequence.length; i++) {
        expect(codewords(sequence[i]).sublist(1, 3), [
          33,
          i << 3 | (symbols - 1),
        ]);
      }
    }
    expect(
      () => MaxiCode.encodeSequence(List.filled(91 * 8 + 1, 65)),
      throwsArgumentError,
    );
    expect(() => MaxiCode.encodeSequence([65], mode: 2), throwsArgumentError);
    // With UTF-8, no character is split. 'A' takes one codeword and 'ö'
    // (0xC3 0xB6) four, a shift and a codeword per byte, so 89 codewords
    // of room would end just after the 0xC3 of the 18th 'ö'. Each later
    // symbol must start, after its marker and ECI, with 'A' (1) or with
    // 0xC3 (a shift to set C, 60, and 3), never with 0xB6 (in set E).
    final utf8Sequence = MaxiCode.encodeSequence(
      utf8.encode('Aö' * 60),
      eci: 26,
    );
    expect(utf8Sequence.length, greaterThan(2));
    for (final symbol in utf8Sequence.skip(1)) {
      final start = codewords(symbol).sublist(5, 7);
      expect(
        start[0] == 1 || start[0] == 60 && start[1] == 3,
        isTrue,
        reason: '$start',
      );
    }
  });

  test('reader initialisation', () {
    int mode(MaxiCode symbol) {
      var codeword = 0;
      for (var i = 0; i < 990; i++) {
        final bit = maxiCodeBitNumbers[i];
        if (bit >= 0 && bit < 6 && symbol.modules[i] != 0) {
          codeword |= 1 << (5 - bit);
        }
      }
      return codeword;
    }

    expect(mode(MaxiCode.encode([65], mode: 6)), 6);
    // Laid out as mode 4: only the mode codeword and the check codewords
    // of the primary message differ.
    final four = MaxiCode.encode(List.filled(93, 65));
    final six = MaxiCode.encode(List.filled(93, 65), mode: 6);
    expect(
      () => MaxiCode.encode(List.filled(94, 65), mode: 6),
      throwsArgumentError,
    );
    for (var i = 0; i < 990; i++) {
      final bit = maxiCodeBitNumbers[i];
      if (bit >= 120) expect(six.modules[i], four.modules[i]);
    }
    final sequence = MaxiCode.encodeSequence(List.filled(200, 65), mode: 6);
    expect(sequence, hasLength(3));
    expect(sequence.map(mode), everyElement(6));
  });

  test('text in the most compact character set', () {
    for (final (text, bytes, eci) in [
      ('', <int>[], null),
      ('Malmö Ångström ÿ', latin1.encode('Malmö Ångström ÿ'), null),
      // Windows-1252 puts these in 0x80 to 0x9F.
      (
        '€‚ƒ„…†‡ˆ‰Š‹ŒŽ‘’“”•–—˜™š›œžŸ',
        [
          0x80, 0x82, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8A, 0x8B, //
          0x8C, 0x8E, 0x91, 0x92, 0x93, 0x94, 0x95, 0x96, 0x97, 0x98, 0x99,
          0x9A, 0x9B, 0x9C, 0x9E, 0x9F,
        ],
        23,
      ),
      (
        'Malmö–Köpenhamn',
        [...latin1.encode('Malmö'), 0x96, ...latin1.encode('Köpenhamn')],
        23,
      ),
      // Not in Windows-1252: Windows-1250.
      (
        'Łódź – 5 €',
        [0xA3, 0xF3, 0x64, 0x9F, 0x20, 0x96, 0x20, 0x35, 0x20, 0x80],
        21,
      ),
      ('Příliš', [0x50, 0xF8, 0xED, 0x6C, 0x69, 0x9A], 21),
      ('őű ˇ˙', [0xF5, 0xFB, 0x20, 0xA1, 0xFF], 21),
      // Not in those: Windows-1251.
      ('Привет', [0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2], 22),
      (
        'Київ – «Ґ» €',
        [
          0xCA,
          0xE8,
          0xBF,
          0xE2,
          0x20,
          0x96,
          0x20,
          0xAB,
          0xA5,
          0xBB,
          0x20,
          0x88,
        ],
        22,
      ),
      ('Ђорђе', [0x80, 0xEE, 0xF0, 0x90, 0xE5], 22),
      // In none: UTF-8.
      ('Ελλάδα', utf8.encode('Ελλάδα'), 26),
      ('€ 🚆', utf8.encode('€ 🚆'), 26),
      ('Ł ñ', utf8.encode('Ł ñ'), 26),
      ('Ł Œ', utf8.encode('Ł Œ'), 26),
      ('Ł Ж', utf8.encode('Ł Ж'), 26),
      ('Ж ä', utf8.encode('Ж ä'), 26),
    ]) {
      final (gotBytes, gotEci) = maxiCodeTextBytes(text);
      expect(gotBytes, bytes, reason: text);
      expect(gotEci, eci, reason: text);
      expect(
        MaxiCode.encodeText(text, mode: 5),
        MaxiCode.encode(bytes, mode: 5, eci: eci),
        reason: text,
      );
    }
    // Every Windows-1250 byte, after Ł, which only Windows-1250 holds.
    var assigned = 0;
    for (var byte = 0x80; byte < 0x100; byte++) {
      if ([0x81, 0x83, 0x88, 0x90, 0x98].contains(byte)) continue;
      final char = String.fromCharCode(_cp1250[byte - 0x80]);
      final (bytes, eci) = maxiCodeTextBytes('Ł$char');
      expect(bytes, [0xA3, byte], reason: char);
      expect(eci, 21, reason: char);
      assigned++;
    }
    expect(assigned, 123);
    // Every Windows-1251 byte, after Ж, which only Windows-1251 holds.
    assigned = 0;
    for (var byte = 0x80; byte < 0x100; byte++) {
      if (byte == 0x98) continue;
      final char = String.fromCharCode(_cp1251[byte - 0x80]);
      final (bytes, eci) = maxiCodeTextBytes('Ж$char');
      expect(bytes, [0xC6, byte], reason: char);
      expect(eci, 22, reason: char);
      assigned++;
    }
    expect(assigned, 127);
    final long = '“Göteborg” – Malmö – Köpenhamn … ' * 8;
    final (bytes, eci) = maxiCodeTextBytes(long);
    expect(eci, 23);
    expect(
      MaxiCode.encodeTextSequence(long),
      MaxiCode.encodeSequence(bytes, eci: 23),
    );
  });

  test('code set locks and multiple shifts', () {
    List<int> message(MaxiCode symbol) {
      final codewords = List.filled(144, 0);
      for (var i = 0; i < 990; i++) {
        final bit = maxiCodeBitNumbers[i];
        if (bit >= 0 && symbol.modules[i] != 0) {
          codewords[bit ~/ 6] |= 1 << (5 - bit % 6);
        }
      }
      return [...codewords.sublist(1, 10), ...codewords.sublist(20, 104)];
    }

    List<int> start(List<int> data, int length) =>
        message(MaxiCode.encode(data)).sublist(0, length);

    // Two characters of set D: a shift each, no lock.
    expect(start([0xE0, 0xE1, 0x41], 5), [61, 0, 61, 1, 1]);
    // Three before more data: a shift and LOCK (61 in set D), one each,
    // then LATCHA (58) back for 'A'; four codewords either way, so with
    // three a shift each is as short and is kept.
    expect(start([0xE0, 0xE1, 0xE2, 0x41], 7), [61, 0, 61, 1, 61, 2, 1]);
    expect(start([0xE0, 0xE1, 0xE2, 0xE3, 0x41], 8), [
      61, 61, 0, 1, 2, 3, 58, 1, //
    ]);
    // Locked in D, a set C character takes a shift (60), and a space
    // (59 in C to E) keeps the lock.
    expect(start([0xE0, 0xE1, 0xC0, 0x20, 0xE2, 0xE3], 8), [
      61, 61, 0, 1, 60, 0, 59, 2, //
    ]);
    // Locked from one of C to E into another.
    expect(start([...List.filled(4, 0xE0), ...List.filled(4, 0xC0)], 12), [
      61, 61, 0, 0, 0, 0, 60, 60, 0, 0, 0, 0, //
    ]);
    // Ending locked in D, the message latches to A (58) before the PAD
    // codewords (33), which set D lacks; filling the symbol, it does not.
    expect(message(MaxiCode.encode(List.filled(10, 0xE0))).sublist(10, 15), [
      0, 0, 58, 33, 33, //
    ]);
    expect(message(MaxiCode.encode(List.filled(91, 0xE0))).last, 0);
    // From set B, 2SHIFTA (56) and 3SHIFTA (57) take two or three set A
    // characters, and the decoder stays in B (space is 47 there).
    expect(start('abcAB def'.codeUnits, 10), [63, 1, 2, 3, 56, 1, 2, 47, 4, 5]);
    expect(start('abcABC def'.codeUnits, 11), [
      63, 1, 2, 3, 57, 1, 2, 3, 47, 4, 5, //
    ]);
    // A single one takes SHIFTA (59).
    expect(start('abcA def'.codeUnits, 9), [63, 1, 2, 3, 59, 1, 47, 4, 5]);
  });

  test('every byte', () {
    for (var start = 0; start < 256; start += 40) {
      final data = [for (var b = start; b < min(256, start + 40); b++) b];
      _expectDraws(
        encodeMaxiCode(MaxiCode.encode(data)),
        MaxiCode.encode(data),
      );
    }
  });

  test('random modules', () {
    final random = Random(4);
    for (var n = 0; n < 20; n++) {
      final fill = random.nextDouble();
      final symbol = MaxiCode([
        for (var i = 0; i < 990; i++)
          maxiCodeBitNumbers[i] != noModule && random.nextDouble() < fill
              ? 1
              : 0,
      ]);
      _expectDraws(
        encodeMaxiCode(symbol, quietZone: n % 3.0),
        symbol,
        quietZone: n % 3.0,
      );
    }
    final all = MaxiCode([
      for (var i = 0; i < 990; i++) maxiCodeBitNumbers[i] == noModule ? 0 : 1,
    ]);
    _expectDraws(encodeMaxiCode(all), all);
    // Every module dark: one outer outline and the bullseye hole.
    expect(maxiCodeOutlines(all), hasLength(2));
  });

  test('arguments', () {
    expect(() => MaxiCode.encode([1], mode: 3), throwsArgumentError);
    expect(() => MaxiCode.encode([256]), throwsArgumentError);
    expect(() => MaxiCode(List.filled(989, 0)), throwsArgumentError);
    // Row 1, column 29 does not exist.
    expect(
      () => MaxiCode([for (var i = 0; i < 990; i++) i == 59 ? 1 : 0]),
      throwsArgumentError,
    );
    expect(MaxiCode(List.filled(990, 0)).modules, everyElement(0));
    expect(() => MaxiCode.encode([65]).modules[0] = 1, throwsUnsupportedError);
    expect(
      () => encodeMaxiCode(_pinned(_textMode4), quietZone: -1),
      throwsRangeError,
    );
    expect(
      () => encodeMaxiCode(_pinned(_textMode4), darkColor: -1),
      throwsArgumentError,
    );
  });

  testWidgets('draws every module where it belongs', (tester) async {
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final symbol = MaxiCode.encode('Hello, MaxiCode! 0123456789'.codeUnits);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: _key,
            child: MaxiCodeVectorGraphic(symbol, width: 160),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(MaxiCodeVectorGraphic)).height,
      closeTo(160 * (maxiCodeHeight + 2) / 32, 1e-9),
    );
    final rgba = await tester.runAsync(() async {
      final boundary =
          _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 3);
      return (
        image.width,
        (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!,
      );
    });
    final (width, bytes) = rgba!;
    const scale = 480 / 32;
    for (var r = 0; r < MaxiCode.rows; r++) {
      for (var c = 0; c < MaxiCode.columns; c++) {
        if (maxiCodeBitNumbers[r * 30 + c] == noModule) continue;
        final (cx, cy) = _centre(r, c);
        final px = ((cx + 1) * scale).floor(), py = ((cy + 1) * scale).floor();
        final red = bytes.getUint8((py * width + px) * 4);
        expect(red, symbol.isDark(r, c) ? 0 : 255, reason: 'row $r, column $c');
      }
    }
  });

  testWidgets('redraws when the symbol changes', (tester) async {
    Future<List<int>> render(MaxiCode symbol) async {
      await tester.pumpWidget(
        Align(
          alignment: Alignment.topLeft,
          child: RepaintBoundary(
            key: _key,
            child: MaxiCodeVectorGraphic(symbol, width: 64),
          ),
        ),
      );
      return (await tester.runAsync(() async {
        final boundary =
            _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage();
        return (await image.toByteData())!.buffer.asUint8List().toList();
      }))!;
    }

    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final a = MaxiCode.encode([65]), b = MaxiCode.encode([66]);
    final first = await render(a);
    expect(await render(b), isNot(first));
    expect(await render(MaxiCode.encode([65])), first);
  });

  test('loaders and symbols compare by content', () {
    final a = MaxiCode.encode([65]), b = MaxiCode.encode([66]);
    expect(a, MaxiCode.encode([65]));
    expect(a.hashCode, MaxiCode.encode([65]).hashCode);
    expect(a, isNot(b));
    expect(
      MaxiCodeBytesLoader(a).cacheKey(null),
      MaxiCodeBytesLoader(MaxiCode.encode([65])).cacheKey(null),
    );
    expect(
      MaxiCodeBytesLoader(a).cacheKey(null),
      isNot(MaxiCodeBytesLoader(b).cacheKey(null)),
    );
    expect(
      MaxiCodeBytesLoader(a).cacheKey(null),
      isNot(MaxiCodeBytesLoader(a, quietZone: 2).cacheKey(null)),
    );
  });
}

const _textMode4 = [
  '##.#####.#.#####.#.#.#.#.#.###',
  '..##........#...............#.',
  '.##..#....##...##.#.#.#.#.#.##',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.##.',
  '............................##',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#.#.',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.###',
  '..............................',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#.##',
  '.#.#.#.##.##..##...###.#.#.#..',
  '.........####...#..##.......##',
  '#.#.#.#.#..........##.#.#.#...',
  '.#.#.#.###...........#.#.#.###',
  '.......#......................',
  '#.#.#..##...........#.#.#.#...',
  '.#.#.####...........#..#.#.#..',
  '........#...........#........#',
  '#.#.#.###...........###.#.#...',
  '.#.#.###...............#.#.#..',
  '......#.##........#.#.........',
  '#.#.#.............#.#.#.#.#.##',
  '.#.#.#.#.#.........#.#.#.#.#..',
  '.........##.....##...#......##',
  '#.#.#.#.###..###.#....#.#.#...',
  '.#.#.#.#.#.#.#.#.#.###.......#',
  '......................###.###.',
  '#.#.#.#.#.#.#.#.#.#...####.#.#',
  '.#.#.#.....#.##..#.#####....#.',
  '.#...#....#...###.##.#...##...',
  '....####....##..##.#.#..#..#..',
  '.#.#.##.###..#...#...#####....',
  '..#.#.#..##..#...###....#..##.',
  '...##.###.#.#.#.......##..#.##',
];

const _binaryMode5 = [
  '..##.#.#.#.#.#.#.#.#.#.#.#.###',
  '.####.......................#.',
  '..#...#.#.#.#.#.#.#.#.#.#.#.##',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.##.',
  '.............................#',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#.#.',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.#..',
  '..............................',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#..#',
  '.#.#.#.#..##...#..####.#.#.##.',
  '........#..#..#.#..#.........#',
  '#.#.#.#..#......#...###.#.#...',
  '.#.#.#.###........##...#.#.###',
  '.......###........##.#......#.',
  '#.#.#..#............#.#.#.#...',
  '.#.#.####..............#.#.#..',
  '......#.#...........#.......#.',
  '#.#.#...#...........###.#.#...',
  '.#.#.###............##.#.#.##.',
  '........#...........#.........',
  '#.#.#..#.#........###.#.#.#.##',
  '###.#.##.##......#..#....#.#..',
  '#..#....###.####.###.........#',
  '..#.#.##..#.##...#.#..##.##...',
  '##.#.......##..###..###.###...',
  '##.######.#..#.###..#..#.#.##.',
  '..######.#.##....#...##....#.#',
  '.#..##..#.###.##..#..######.#.',
  '...#.########.###.#.##.####...',
  '##.....#########.#########....',
  '#######....##..###.#.#..#####.',
  '##.#..#.....###..##.####.##.#.',
  '#.#....###.###.#....##.##..#..',
];

const _carrierMode2 = [
  '.....#########.#####.#####.###',
  '.##.........#.##....##......#.',
  '#......#...#.##.#..##..#......',
  '.#.#.#.#.#.#.#.#.#.#.#####.##.',
  '........................#...##',
  '#.#.#.#.#.#.#.#.#.#.#..#..##..',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.#.#',
  '..............................',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#...',
  '.#.#.#.#.###.......##..#.#.#..',
  '...........#........##........',
  '#.#.#.#.###......#.#.##.#.#.#.',
  '.#.#.#...............#.#.#.#.#',
  '.......#......................',
  '#.#.#..#............###.#.#.##',
  '.#.#.#.#...........###.#.#.##.',
  '........#...........#........#',
  '#.#.#.#.#..........##.#.#.#.#.',
  '.#.#.#.#.#.............#.#.##.',
  '.......###..................#.',
  '#.#.#..#.#...........##.#.#.#.',
  '.#.#.#.##........####..#.#.#..',
  '........###.#....###.#........',
  '#.#.#.#.#.#.##...##.#.#.#.#.#.',
  '.#.#.#.#.#.#.#.#.#.##.#.#..#.#',
  '......................#.##.#..',
  '#.#.#.#.#.#.#.#.#.#.##.....##.',
  '#.###...#.###.#....##...###.#.',
  '..##..#.###..#..#..###.......#',
  '.#....##...#..#.#.#.#.#..#.#..',
  '##.#..#..###........##..#..##.',
  '.######..###..##...##..#..#...',
  '#....#.......#...##..#.#.#..##',
];

const _carrierMode3 = [
  '..##.........#.#.#.#.#.#.#.###',
  '.####.######..................',
  '..###.....###.#.#.#.#.#.#.#..#',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.#..',
  '............................#.',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#...',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.###',
  '..............................',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#..#',
  '.#.#.#.#.####.....#..#.#.#.#..',
  '...........###.....#.#........',
  '#.#.#.#.#.......##.#..#.#.#.#.',
  '.#.#.#####........#....#.#.#.#',
  '........##.........##.......#.',
  '#.#.#.#..#.........####.#.#.##',
  '.#.#.#.##..............#.#.##.',
  '......#.#...........#.......##',
  '#.#.#.##............#.#.#.#.#.',
  '.#.#.#.#...........###.#.#.###',
  '......#.#..........###........',
  '#.#.#.####..........#.#.#.#..#',
  '.#.#.#.####........###.#.#.##.',
  '........###......####.........',
  '#.#.#.#.#.##.##..#...##.#.#.#.',
  '.#.#.#.#.#.#.#.#.#.#.##.#.#.##',
  '.....................##..#..#.',
  '#.#.#.#.#.#.#.#.#.#..#....#.##',
  '##..#..##..#...#...#..#.##.#..',
  '.##.####.##...#..###..###....#',
  '.##..#######...#...###..###.#.',
  '.######.#.##.##.....#..#...##.',
  '##..#....###.#..#......#.#..#.',
  '###....#.#.#..#.#.####..##....',
];

const _numeric = [
  '#.#####.########.#....#..#..##',
  '#.###.#..#......###.##..##....',
  '.#....#.#...#..###.###.####.#.',
  '.#.##.#.#.##.#.######..#....#.',
  '.....#.#.#....#.#..#####.....#',
  '#.#..##...#..#.###.#######.##.',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.###',
  '..............................',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#.#.',
  '.#.#.#.##.#####...#.#..#.#.##.',
  '..........####..#..##.......#.',
  '#.#.#.#..#........##..#.#.#...',
  '.#.#.###..#........###.#.#.#.#',
  '......#.#.........#..#........',
  '#.#.#..###............#.#.#...',
  '.#.#.#.#............##.#.#.##.',
  '......#.#...........#........#',
  '#.#.#.##............###.#.#...',
  '.#.#.#...#...........#.#.#.#..',
  '......####.........#..........',
  '#.#.#.#.###..........##.#.#..#',
  '.#.#.#.##........#####.#.#.##.',
  '........#.#...#.##..........#.',
  '#.#.#.#..#####...###..#.#.#.#.',
  '.#.#.#.#.#.#.#.#.#.###...#..#.',
  '....................##.#.####.',
  '#.#.#.#.#.#.#.#.#.#...##...##.',
  '..###...##..#..#.#####.#..###.',
  '.###....#.##..##....##........',
  '.##.#...##..#.####.#.##.#...#.',
  '####....#.###..##...##.#.#....',
  '.###..##.#..##...###.##.#..#..',
  '.....#.####.##....#####..###..',
];

const _utf8Eci = [
  '##.###..##########..##..##.###',
  '######..##..##.#.#.###..#####.',
  '.####..#....#...####..##.####.',
  '####.####.##.#............#.#.',
  '#.###.##..########...####...##',
  '#..#...#..#.##.##.#....##.....',
  '########..##.###..##.###.#.##.',
  '#####..#..##.###....#..#......',
  '.....###.#.##.#..#.#.#.##.#.#.',
  '.#.#.#.#..###.....#.#..#.#.##.',
  '.........#.#.####..#.#.......#',
  '#.#.#.#.##........#...#.#.#.#.',
  '.#.#.#....#.......#..#.#.#.#.#',
  '......##...........###......#.',
  '#.#.#...##.........##.#.#.#.##',
  '.#.#.###...............#.#.#..',
  '......#.#...........#........#',
  '#.#.#.##............#.#.#.#...',
  '.#.#.##.#..........#.#.#.#.##.',
  '......#...........##..........',
  '#.#.#..#...........##.#.#.#..#',
  '.#.#.#.#.#.......#.###.#.#.##.',
  '..........#.#.#.##.###........',
  '#.#.#.#.#.#..###.#.####.#.#...',
  '.#.#.#.#.#.#.#.#.#.#..#..###..',
  '......................###.###.',
  '#.#.#.#.#.#.#.#.#.#......#####',
  '..####.#..##..##.#####......#.',
  '..#..#..#.#.#.##...#.###.#.##.',
  '#...#.##.#......##.#.###....#.',
  '.#..#.##.##.#..#.#.#.#.#..#.#.',
  '###.##.###...#.#.#...#.#....#.',
  '.##...##...#..####.####.#..###',
];

const _structuredAppend = [
  '.....###.#.#.#.#.#.#.#.#.#.###',
  '###....#....................#.',
  '##.#....#.#.#.#.#.#.#.#.#.#...',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.##.',
  '.............................#',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#.#.',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.#..',
  '..............................',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#...',
  '.#.#.#.#..###.#.....##.#.#.#..',
  '...........####.#....#......##',
  '#.#.#.#.##............#.#.#...',
  '.#.#.#.#.##........#...#.#.#..',
  '......##......................',
  '#.#.#..#............###.#.#.#.',
  '.#.#.###...............#.#.#..',
  '......#.#...........#.......#.',
  '#.#.#.#.#...........###.#.#...',
  '.#.#.##.##.............#.#.##.',
  '......#..#..........#.........',
  '#.#.#..####........#.##.#.#.##',
  '.#.#.#.##..........##..#.#.##.',
  '........###..#.###.###........',
  '#.#.#.#.#.#......#.#.##.#.#.#.',
  '.#.#.#.#.#.#.#.#.#.##.#.###.#.',
  '.....................#..##.##.',
  '#.#.#.#.#.#.#.#.#.#.#.#....###',
  '.#..##....#..##.....##.######.',
  '...#..#..#.####....##.#.##.#.#',
  '...######.#.....#..#..##..#...',
  '##...##..#.###.....##.###..##.',
  '##..####.....#.##.###.....###.',
  '#..##....#####.#..###.##.##.##',
];

const _readerInit = [
  '.......#.#.#.#.#.#.#.#.#.#.###',
  '###.#.......................#.',
  '##.#.##.#.#.#.#.#.#.#.#.#.#..#',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.#..',
  '............................##',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#...',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.#..',
  '............................#.',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#..#',
  '.#.#.#.#####...........#.#.#..',
  '........#..##.#.#..##.........',
  '#.#.#.#...#......##.###.#.#.#.',
  '.#.#.##..#.........#.#.#.#.###',
  '......#............##.......#.',
  '#.#.#.##............#.#.#.#..#',
  '.#.#.#.#...............#.#.#..',
  '......#.#...........#........#',
  '#.#.#...............#.#.#.#.#.',
  '.#.#.#..##.............#.#.##.',
  '......##.#..........##......#.',
  '#.#.#.#.#.#..........##.#.#.##',
  '.#.#.#.#.........####..#.#.#..',
  '..........#.#..#####.#........',
  '#.#.#.#.#.#....#.#.#..#.#.#.#.',
  '.#.#.#.#.#.#.#.#.#.#.#..###...',
  '....................##..#..#..',
  '#.#.#.#.#.#.#.#.#.#.###.####..',
  '#..#...#.#..####......######..',
  '#..##.#######..#....##.###..#.',
  '.##...####....#...#.##..#..##.',
  '#.#.#.##..####.#.#.##.##.#.#..',
  '.#.##.##....#.#....#...###..#.',
  '####...#.##.#...##.###...#...#',
];

const _sameAsZint = [
  '#...#.....##.##...#.#####..###',
  '#.##..###.#.#####.#.###.#.##..',
  '####.#....#.######.#....#.###.',
  '.#.#.#.#.#.#.#.#.#.#.#......#.',
  '............................##',
  '#.#.#.#.#.#.#.#.#.#.#.##.##.#.',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.#.#',
  '............................#.',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#.##',
  '.#.#.#.#######.....###.#.#.#..',
  '........#.#######...##........',
  '#.#.#.#..##..........##.#.#.#.',
  '.#.#.#.####.........#..#.#.###',
  '.......#.#.........##.......#.',
  '#.#.#...##.........#.##.#.#...',
  '.#.#.###............##.#.#.##.',
  '........#...........#........#',
  '#.#.#.##............###.#.#...',
  '.#.#.#..##.........#...#.#.###',
  '.......###.........#........#.',
  '#.#.#.#.#.#..........##.#.#.##',
  '.#.#.#.##.#..........#.#.#.#..',
  '........###......##...........',
  '#.#.#.#..###.#...#.#.##.#.#...',
  '.#.#.#.#.#.#.#.#.#.#...#...#.#',
  '....................####.##...',
  '#.#.#.#.#.#.#.#.#.#....#..#.#.',
  '...####..#...#..#..#.#..##.#..',
  '#..#.#..####..##.##..######..#',
  '##.#.###...###.#..#...#.#..##.',
  '##.#.##.##..#...###.#.##...###',
  '...###..#.##.#.....#..#.###.#.',
  '..#.###.#......##.##..#.......',
];

const _windows1252 = [
  '..####.#####.#..#.#####..#####',
  '####.#####..##.##.###...##.##.',
  '###.#.##.#.####...#.##########',
  '.#.#.#####.....#####.#######..',
  '......#.##.######.####..##.##.',
  '#.#.#....########...##....#...',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.#..',
  '..............................',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#..#',
  '.#.#.#.######.##....##.#.#.##.',
  '........#.###.###..#.#......##',
  '#.#.#.#.#.#.......#...#.#.#.#.',
  '.#.#.#.#..#.......####.#.#.#..',
  '......####.........#..........',
  '#.#.#..#...........##.#.#.#..#',
  '.#.#.#.#...............#.#.##.',
  '........#...........#.......##',
  '#.#.#.##............#.#.#.#.#.',
  '.#.#.#.###.........###.#.#.###',
  '.......#....................#.',
  '#.#.#..##.#.......#.###.#.#...',
  '.#.#.#.####......####..#.#.#..',
  '.........##.#...#####.......##',
  '#.#.#.#.###..###.#.#.##.#.#.#.',
  '.#.#.#.#.#.#.#.#.#.##....#..##',
  '....................##..#...#.',
  '#.#.#.#.#.#.#.#.#.#.....######',
  '####..#.##...##.#.#..##...#...',
  '###.###.#...###.##..#...##..#.',
  '#.####......##....##..#.####..',
  '#.##.#.###.#....####.###...#..',
  '#.###...#.###.##.#.###..###...',
  '#.#.....#....###.#..#......##.',
];

/// Windows-1251 at 0x80 to 0xFF, as Python's cp1251 codec decodes it
/// (0 where unassigned); Java's windows-1251 agrees.
// dart format off
const _cp1251 = [
  0x0402, 0x0403, 0x201A, 0x0453, 0x201E, 0x2026, 0x2020, 0x2021,
  0x20AC, 0x2030, 0x0409, 0x2039, 0x040A, 0x040C, 0x040B, 0x040F,
  0x0452, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
  0x0000, 0x2122, 0x0459, 0x203A, 0x045A, 0x045C, 0x045B, 0x045F,
  0x00A0, 0x040E, 0x045E, 0x0408, 0x00A4, 0x0490, 0x00A6, 0x00A7,
  0x0401, 0x00A9, 0x0404, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x0407,
  0x00B0, 0x00B1, 0x0406, 0x0456, 0x0491, 0x00B5, 0x00B6, 0x00B7,
  0x0451, 0x2116, 0x0454, 0x00BB, 0x0458, 0x0405, 0x0455, 0x0457,
  0x0410, 0x0411, 0x0412, 0x0413, 0x0414, 0x0415, 0x0416, 0x0417,
  0x0418, 0x0419, 0x041A, 0x041B, 0x041C, 0x041D, 0x041E, 0x041F,
  0x0420, 0x0421, 0x0422, 0x0423, 0x0424, 0x0425, 0x0426, 0x0427,
  0x0428, 0x0429, 0x042A, 0x042B, 0x042C, 0x042D, 0x042E, 0x042F,
  0x0430, 0x0431, 0x0432, 0x0433, 0x0434, 0x0435, 0x0436, 0x0437,
  0x0438, 0x0439, 0x043A, 0x043B, 0x043C, 0x043D, 0x043E, 0x043F,
  0x0440, 0x0441, 0x0442, 0x0443, 0x0444, 0x0445, 0x0446, 0x0447,
  0x0448, 0x0449, 0x044A, 0x044B, 0x044C, 0x044D, 0x044E, 0x044F,
];

/// Windows-1250 at 0x80 to 0xFF, as Python's cp1250 codec decodes it
/// (0 where unassigned); Java's windows-1250 agrees.
const _cp1250 = [
  0x20AC, 0x0000, 0x201A, 0x0000, 0x201E, 0x2026, 0x2020, 0x2021,
  0x0000, 0x2030, 0x0160, 0x2039, 0x015A, 0x0164, 0x017D, 0x0179,
  0x0000, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
  0x0000, 0x2122, 0x0161, 0x203A, 0x015B, 0x0165, 0x017E, 0x017A,
  0x00A0, 0x02C7, 0x02D8, 0x0141, 0x00A4, 0x0104, 0x00A6, 0x00A7,
  0x00A8, 0x00A9, 0x015E, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x017B,
  0x00B0, 0x00B1, 0x02DB, 0x0142, 0x00B4, 0x00B5, 0x00B6, 0x00B7,
  0x00B8, 0x0105, 0x015F, 0x00BB, 0x013D, 0x02DD, 0x013E, 0x017C,
  0x0154, 0x00C1, 0x00C2, 0x0102, 0x00C4, 0x0139, 0x0106, 0x00C7,
  0x010C, 0x00C9, 0x0118, 0x00CB, 0x011A, 0x00CD, 0x00CE, 0x010E,
  0x0110, 0x0143, 0x0147, 0x00D3, 0x00D4, 0x0150, 0x00D6, 0x00D7,
  0x0158, 0x016E, 0x00DA, 0x0170, 0x00DC, 0x00DD, 0x0162, 0x00DF,
  0x0155, 0x00E1, 0x00E2, 0x0103, 0x00E4, 0x013A, 0x0107, 0x00E7,
  0x010D, 0x00E9, 0x0119, 0x00EB, 0x011B, 0x00ED, 0x00EE, 0x010F,
  0x0111, 0x0144, 0x0148, 0x00F3, 0x00F4, 0x0151, 0x00F6, 0x00F7,
  0x0159, 0x016F, 0x00FA, 0x0171, 0x00FC, 0x00FD, 0x0163, 0x02D9,
];
// dart format on

const _windows1250 = [
  '.#.#####.#..###.....###.#..###',
  '#...##.....###.....###..#.##..',
  '.....##...####.##.###.########',
  '.#.#.#.#.#.#.#.#.#.#.#.######.',
  '..........................##..',
  '#.#.#.#.#.#.#.#.#.#.#.#.......',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.#.#',
  '............................#.',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#..#',
  '.#.#.#.#.####.#...###..#.#.#..',
  '........#####...#...#........#',
  '#.#.#.#..##.......#####.#.#...',
  '.#.#.##.##........##...#.#.###',
  '......####........##..........',
  '#.#.#....#............#.#.#.##',
  '.#.#.#.##..............#.#.#..',
  '........#...........#........#',
  '#.#.#.#.#...........###.#.#...',
  '.#.#.###...............#.#.###',
  '......#.#.........##.#........',
  '#.#.#..#.##.......###.#.#.#.#.',
  '.#.#.#.##.#......##.##.#.#.##.',
  '........###.#.#.##..........#.',
  '#.#.#.#...##.#.#.#.####.#.#...',
  '.#.#.#.#.#.#.#.#.#.#...#..##.#',
  '....................##..#####.',
  '#.#.#.#.#.#.#.#.#.#.##..###..#',
  '###.#.##...#....#..#..###.....',
  '..###.#.##.#.##.###..##.#.#...',
  '####.###.##.#.#.###.###.##.##.',
  '##.#....#.####.#......#..#.#..',
  '........###..#.##.#########.#.',
  '####.#.##.#..##.#....#...##.##',
];

const _windows1251 = [
  '..#.########.#....#..#########',
  '#....###...##.##.#..##.###.#..',
  '#..###.##.####......#.##......',
  '.#.#.#.#.#.#.#.#.#.#.#.#.####.',
  '...........................##.',
  '#.#.#.#.#.#.#.#.#.#.#.#.#..#..',
  '.#.#.#.#.#.#.#.#.#.#.#.#.#.#..',
  '............................#.',
  '#.#.#.#.#.#.#.#.#.#.#.#.#.#...',
  '.#.#.#.######.##...#.#.#.#.##.',
  '.........#.##.###....#........',
  '#.#.#.#.#.#..........##.#.#...',
  '.#.#.###..#.......##...#.#.#..',
  '...................##.......#.',
  '#.#.#.##.#..........#.#.#.#.#.',
  '.#.#.#.##..............#.#.#..',
  '........#...........#.......##',
  '#.#.#..##...........#.#.#.#...',
  '.#.#.##.#..........#...#.#.##.',
  '........##........###.......#.',
  '#.#.#.##.#........###.#.#.#...',
  '.#.#.#.##.#......#..#..#.#.##.',
  '........#.#.#.#.######......##',
  '#.#.#.#.#.##.#...####.#.#.#.#.',
  '.#.#.#.#.#.#.#.#.#.##..#..##.#',
  '....................#..#.###..',
  '#.#.#.#.#.#.#.#.#.#.###.#.#...',
  '.####....########..#.#.###....',
  '###...##.#.#.#...#..#..##.#...',
  '.##..#.....#.####...#..#....#.',
  '.#####...#..##.....#.#..#..#..',
  '.#..#.###.....#.##.##..##..##.',
  '#.##.#.#.#.#.#..#.##.#..#.####',
];
