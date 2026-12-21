import 'dart:convert';

import 'code_pages.g.dart';

/// A character set that an ECI (Extended Channel Interpretation) names:
/// ASCII as one byte, as all but UTF-16 have it, and its own bytes for
/// other characters.
final class EciCharset {
  EciCharset._(this.eci, this._bytes, {bool ascii = true}) : _ascii = ascii;

  /// The ECI number.
  final int eci;

  final List<int>? Function(int rune) _bytes;

  /// Whether characters below 0x80 are their own byte.
  final bool _ascii;

  /// [text] in this character set, or null if it lacks a character.
  List<int>? encode(String text) {
    final out = <int>[];
    for (final rune in text.runes) {
      if (rune < 0x80 && _ascii) {
        out.add(rune);
        continue;
      }
      final bytes = _bytes(rune);
      if (bytes == null) return null;
      out.addAll(bytes);
    }
    return out;
  }
}

/// Every character set an ECI names that this package writes, in the
/// order [MaxiCode.encodeText] prefers them when two take the same
/// codewords: Windows-1252, -1250 and -1251; ISO 8859-2 to -16;
/// Windows-1256; Shift JIS, Big5, GB2312 (ECI 29, GB18030) and EUC-KR;
/// then UTF-8 and UTF-16.
final List<EciCharset> eciCharsets = [
  for (final eci in [23, 21, 22, ...List.generate(15, (i) => 4 + i), 24])
    if (eci != 14) _singleByte(eci),
  for (final eci in [20, 28, 29, 30]) _doubleByte(eci),
  EciCharset._(26, (rune) => utf8.encode(String.fromCharCode(rune))),
  EciCharset._(25, (rune) {
    final units = String.fromCharCode(rune).codeUnits;
    return [
      for (final unit in units) ...[unit >> 8, unit & 0xFF],
    ];
  }, ascii: false),
];

const int _missing = 0xFFFD;

EciCharset _singleByte(int eci) {
  final chars = singleByteCodePages[eci]!;
  final bytes = <int, int>{};
  for (var i = 0; i < 128; i++) {
    final char = chars.codeUnitAt(i);
    if (char != _missing) bytes.putIfAbsent(char, () => 0x80 + i);
  }
  return EciCharset._(eci, (rune) {
    final byte = bytes[rune];
    return byte == null ? null : [byte];
  });
}

EciCharset _doubleByte(int eci) {
  final page = doubleByteCodePages[eci]!;
  // Built when first needed: the tables hold thousands of characters.
  Map<int, List<int>>? bytes;
  Map<int, List<int>> build() {
    final map = <int, List<int>>{};
    final trails = page.lastTrail - page.firstTrail + 1;
    var i = 0;
    for (final (first, last) in page.leads) {
      for (var lead = first; lead <= last; lead++) {
        for (var t = 0; t < trails; t++, i++) {
          final char = page.chars.codeUnitAt(i);
          if (char != _missing) {
            map.putIfAbsent(char, () => [lead, page.firstTrail + t]);
          }
        }
      }
    }
    if (eci == 20) {
      for (var b = 0; b < shiftJisKatakana.length; b++) {
        map.putIfAbsent(shiftJisKatakana.codeUnitAt(b), () => [0xA1 + b]);
      }
    }
    return map;
  }

  return EciCharset._(eci, (rune) => (bytes ??= build())[rune]);
}

/// Whether a character starts at each index of [data], read in the
/// character set of [eci], and at its end: false inside a UTF-8, UTF-16 or
/// two-byte character, so that a sequence of symbols never splits one.
List<bool> characterStarts(List<int> data, int? eci) {
  final starts = List.filled(data.length + 1, true);
  if (eci == 26) {
    for (var i = 0; i < data.length; i++) {
      starts[i] = data[i] & 0xC0 != 0x80;
    }
  } else if (eci == 25) {
    for (var i = 0; i < data.length; i++) {
      // Between the bytes of a code unit, or after a high surrogate.
      starts[i] =
          i.isEven && !(i >= 2 && data[i - 2] >= 0xD8 && data[i - 2] < 0xDC);
    }
  } else if (doubleByteCodePages[eci] case final page?) {
    for (var i = 0; i < data.length; i++) {
      final byte = data[i];
      if (page.leads.any((r) => byte >= r.$1 && byte <= r.$2)) {
        if (i + 1 < data.length) starts[i + 1] = false;
        i++;
      }
    }
  }
  return starts;
}
