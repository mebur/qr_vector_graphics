import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qr_vector_graphics/qr_vector_graphics.dart' show PixelSnap;
import 'package:qr_vector_graphics_maxicode/qr_vector_graphics_maxicode.dart';
import 'package:qr_vector_graphics_maxicode/src/maxicode_drawing.dart'
    show maxiCodeOutlines;
import 'package:qr_vector_graphics_maxicode/src/eci_charsets.dart';
import 'package:qr_vector_graphics_maxicode/src/maxicode_tables.dart';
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

  test('text in the character set with the fewest codewords', () {
    for (final (text, bytes, eci) in [
      ('', <int>[], null),
      // Latin-1 with no ECI, which every decoder reads.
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
      // Windows-1252 and -1250 take the same codewords: -1252 first.
      (
        'Malmö–Köpenhamn',
        [...latin1.encode('Malmö'), 0x96, ...latin1.encode('Köpenhamn')],
        23,
      ),
      (
        'Łódź – 5 €',
        [0xA3, 0xF3, 0x64, 0x9F, 0x20, 0x96, 0x20, 0x35, 0x20, 0x80],
        21,
      ),
      ('Příliš', [0x50, 0xF8, 0xED, 0x6C, 0x69, 0x9A], 21),
      ('Привет', [0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2], 22),
      ('Ђорђе', [0x80, 0xEE, 0xF0, 0x90, 0xE5], 22),
      // ISO 8859-7, -8 and -11.
      ('Ελλάδα', [0xC5, 0xEB, 0xEB, 0xDC, 0xE4, 0xE1], 9),
      ('שלום', [0xF9, 0xEC, 0xE5, 0xED], 10),
      ('สวัสดี', [0xCA, 0xC7, 0xD1, 0xCA, 0xB4, 0xD5], 13),
      // Shift JIS half-width katakana, one byte each; GB2312 and EUC-KR
      // two bytes a character.
      ('ｶﾀｶﾅ', [0xB6, 0xC0, 0xB6, 0xC5], 20),
      (
        '北京市朝阳区',
        [
          0xB1, 0xB1, 0xBE, 0xA9, 0xCA, 0xD0, 0xB3, 0xAF, 0xD1, 0xF4, 0xC7, //
          0xF8,
        ],
        29,
      ),
      // UTF-16, two bytes even for ASCII, takes fewer codewords here.
      (
        '東京都港区',
        [
          0x67, 0x71, 0x4E, 0xAC, 0x90, 0xFD, 0x6E, 0x2F, 0x53, 0x3A, //
        ],
        25,
      ),
      // In no single character set: UTF-8.
      ('€ 🚆', utf8.encode('€ 🚆'), 26),
      ('Ł ñ', utf8.encode('Ł ñ'), 26),
      ('Ж ä', utf8.encode('Ж ä'), 26),
      ('你好 Привет', utf8.encode('你好 Привет'), 26),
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
    // A character from each character set, in it.
    for (final (eci, text, bytes) in [
      (4, 'Ł', [0xA3]),
      (5, 'Ħ', [0xA1]),
      (6, 'ĸ', [0xA2]),
      (7, 'Ж', [0xB6]),
      (8, 'ع', [0xD9]),
      (9, 'Ω', [0xD9]),
      (10, 'א', [0xE0]),
      (11, 'ğ', [0xF0]),
      (12, 'Ŋ', [0xAF]),
      (13, 'ก', [0xA1]),
      (15, 'ž', [0xFE]),
      (16, 'Ŵ', [0xD0]),
      (17, '€', [0xA4]),
      (18, 'Ș', [0xAA]),
      (21, '–', [0x96]),
      (22, 'Ж', [0xC6]),
      (23, '€', [0x80]),
      (24, 'پ', [0x81]),
      (20, 'A東ｶ', [0x41, 0x93, 0x8C, 0xB6]),
      (28, 'A中', [0x41, 0xA4, 0xA4]),
      (29, 'A中', [0x41, 0xD6, 0xD0]),
      (30, 'A한', [0x41, 0xC7, 0xD1]),
      (25, 'A🚆', [0x00, 0x41, 0xD8, 0x3D, 0xDE, 0x86]),
      (26, 'A🚆', [0x41, 0xF0, 0x9F, 0x9A, 0x86]),
    ]) {
      final charset = eciCharsets.singleWhere((c) => c.eci == eci);
      expect(charset.encode(text), bytes, reason: '$eci');
    }
    expect(
      [for (final c in eciCharsets) c.eci],
      [
        23, 21, 22, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 15, 16, 17, 18, 24, 20, //
        28, 29, 30, 26, 25,
      ],
    );
    // Characters the decoders read otherwise are left out: Shift JIS
    // 0x815F reads as a backslash, and these three are not in Big5 for
    // Java and zxing-cpp.
    expect(eciCharsets.singleWhere((c) => c.eci == 20).encode('＼'), isNull);
    for (final char in ['╴', '￣', 'ˍ']) {
      expect(eciCharsets.singleWhere((c) => c.eci == 28).encode(char), isNull);
    }
    // Where characters start, so that a sequence splits none.
    expect(characterStarts(utf8.encode('aö🚆'), 26), [
      true, true, false, true, false, false, false, true, //
    ]);
    expect(
      characterStarts([0x00, 0x41, 0xD8, 0x3D, 0xDE, 0x86, 0x4E, 0x2D], 25),
      [
        true, false, true, false, false, false, true, false, true, //
      ],
    );
    expect(characterStarts([0x41, 0x93, 0x8C, 0xB6, 0x93], 20), [
      true, true, false, true, true, true, //
    ]);
    expect(characterStarts([0xE0, 0xE1], 23), [true, true, true]);
    for (final (text, eci) in [
      ('“Göteborg” – Malmö – Köpenhamn … ' * 8, 23),
      ('北京市朝阳区建国门外大街一号 中国邮政 ' * 8, 29),
      ('東京都港区芝公園四丁目 日本郵便 こんにちは ' * 6, 20),
    ]) {
      final (bytes, chosen) = maxiCodeTextBytes(text);
      expect(chosen, eci);
      final sequence = MaxiCode.encodeTextSequence(text);
      expect(sequence.length, greaterThan(2));
      expect(sequence, MaxiCode.encodeSequence(bytes, eci: eci));
    }
    // A UTF-16 sequence with emoji splits between characters only: each
    // symbol's text, read back from its codewords, starts a character.
    final utf16 = eciCharsets.singleWhere((c) => c.eci == 25);
    final bytes = utf16.encode('🚆A東' * 40)!;
    final sequence = MaxiCode.encodeSequence(bytes, eci: 25);
    expect(sequence.length, greaterThan(2));
    final starts = characterStarts(bytes, 25);
    var offset = 0;
    for (final symbol in sequence) {
      expect(starts[offset], isTrue);
      offset += _decodedBytes(symbol).length;
    }
    expect(offset, bytes.length);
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
    // Runs from every set, read back as the standard defines the codes.
    final random = Random(16023);
    final pools = [
      [for (var b = 0x41; b <= 0x5A; b++) b, 0x20, 0x30, 0x31],
      [for (var b = 0x61; b <= 0x7A; b++) b],
      [for (var b = 0xC0; b <= 0xDF; b++) b],
      [for (var b = 0xE0; b <= 0xFF; b++) b],
      [for (var b = 0x80; b <= 0xBF; b++) b, 0x00, 0x7F],
      [for (var b = 0x30; b <= 0x39; b++) b],
    ];
    var checked = 0;
    while (checked < 300) {
      final data = <int>[];
      for (var run = random.nextInt(8); run >= 0; run--) {
        final pool = pools[random.nextInt(pools.length)];
        for (var k = random.nextInt(12); k >= 0; k--) {
          data.add(pool[random.nextInt(pool.length)]);
        }
      }
      final MaxiCode symbol;
      try {
        symbol = MaxiCode.encode(data);
      } on ArgumentError {
        continue;
      }
      expect(_decodedBytes(symbol), data, reason: '$data');
      checked++;
    }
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

  testWidgets('snaps the modules to device pixels', (tester) async {
    // At 157 logical pixels and 2 device pixels each, a module is 9.8
    // device pixels: snapped, 9, starting on a whole pixel although the
    // widget sits 10.3 logical pixels in.
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = const Size(400, 400);
    addTearDown(tester.view.reset);
    final symbol = MaxiCode.encode('Hello, MaxiCode! 0123456789'.codeUnits);
    late ByteData last;
    Future<int> greys({required bool snap, double width = 157}) async {
      await tester.pumpWidget(
        RepaintBoundary(
          key: _key,
          child: Align(
            alignment: Alignment.topLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 10.3, top: 5.7),
              child: MaxiCodeVectorGraphic(
                symbol,
                width: width,
                snapToPixels: snap,
              ),
            ),
          ),
        ),
      );
      expect(
        find.byType(PixelSnap),
        snap && width > 100 ? findsOne : findsNothing,
      );
      final bytes = (await tester.runAsync(() async {
        final boundary =
            _key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        return (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
      }))!;
      last = bytes;
      var count = 0;
      for (var i = 0; i < bytes.lengthInBytes; i += 4) {
        final red = bytes.getUint8(i);
        if (red > 8 && red < 247) count++;
      }
      return count;
    }

    final unsnapped = await greys(snap: false);
    final snapped = await greys(snap: true);
    expect(snapped, lessThan(unsnapped * 0.9), reason: '$snapped, $unsnapped');
    // On even rows (odd rows are half of 9 pixels across), the left side
    // of each dark hexagon with a light one to its left is a pixel edge:
    // a dark pixel in, a light one out, for some whole-pixel origin.
    final edges = [
      for (var r = 0; r < MaxiCode.rows; r += 2)
        for (var c = 0; c < MaxiCode.columns; c++)
          if (symbol.isDark(r, c) &&
              (c == 0 || !symbol.isDark(r, c - 1)) &&
              ((c - 14.5).abs() > 5 || (r - 16).abs() > 6))
            (r, c),
    ];
    expect(edges.length, greaterThan(40));
    int red(int x, int y) => last.getUint8((y * 400 + x) * 4);
    bool crispAt(int x0, int y0) => edges.every((e) {
      final (r, c) = e;
      final (_, cy) = _centre(r, c);
      final x = x0 + (1 + c) * 9, y = y0 + ((1 + cy) * 9).floor();
      return red(x, y) == 0 && red(x - 1, y) == 255;
    });
    // The sides span a few pixel rows, so only the x origin is unique:
    // 10.3 logical pixels are 20.6 device pixels, plus 13 to centre the
    // smaller symbol, snapped to 34.
    expect(
      {
        for (var x0 = 0; x0 < 40; x0++)
          for (var y0 = 0; y0 < 40; y0++)
            if (crispAt(x0, y0)) x0,
      },
      {34},
    );
    // The box keeps its size; the symbol inside is 9 x 32 device pixels.
    expect(
      tester.getSize(find.byType(MaxiCodeVectorGraphic)).width,
      closeTo(157, 1e-5),
    );
    await greys(snap: true);
    expect(
      tester.getSize(find.byType(PixelSnap)).width,
      closeTo(9 * 32 / 2, 1e-5),
    );
    // Below 4 device pixels a module, it fills the box unsnapped.
    await greys(snap: true, width: 60);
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

/// The bytes a decoder reads from a mode 4 or 6 symbol, after any
/// structured append marker and ECI, up to the first PAD: shifts,
/// 2SHIFTA and 3SHIFTA, latches, locks and numeric compaction as ISO/IEC
/// 16023 defines them, from the set tables.
List<int> _decodedBytes(MaxiCode symbol) {
  final codewords = List.filled(144, 0);
  for (var i = 0; i < 990; i++) {
    final bit = maxiCodeBitNumbers[i];
    if (bit >= 0 && symbol.modules[i] != 0) {
      codewords[bit ~/ 6] |= 1 << (5 - bit % 6);
    }
  }
  final message = [...codewords.sublist(1, 10), ...codewords.sublist(20, 104)];
  final out = <int>[];
  var i = message[0] == 33 ? 2 : 0;
  var set = 0, back = 0, shifted = 0;
  while (i < message.length) {
    final symbolValue = maxiCodeSets[set][message[i++]];
    if (symbolValue < 0xFFF0) {
      out.add(symbolValue);
    } else if (symbolValue <= 0xFFF4) {
      (back, set, shifted) = (set, symbolValue - 0xFFF0, 1);
      continue;
    } else if (symbolValue == 0xFFF5 || symbolValue == 0xFFF6) {
      (back, set, shifted) = (set, 0, symbolValue == 0xFFF5 ? 2 : 3);
      continue;
    } else if (symbolValue == 0xFFF7 || symbolValue == 0xFFF8) {
      (set, shifted) = (symbolValue - 0xFFF7, 0);
      continue;
    } else if (symbolValue == 0xFFF9) {
      shifted = 0;
      continue;
    } else if (symbolValue == 0xFFFA) {
      final lead = message[i];
      i += lead < 32
          ? 1
          : lead < 48
          ? 2
          : lead < 56
          ? 3
          : 4;
      continue;
    } else if (symbolValue == 0xFFFB) {
      var value = 0;
      for (var k = 0; k < 5; k++) {
        value = value << 6 | message[i++];
      }
      out.addAll(value.toString().padLeft(9, '0').codeUnits);
    } else {
      return out;
    }
    if (shifted > 0 && --shifted == 0) set = back;
  }
  return out;
}
