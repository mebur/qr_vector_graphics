import 'dart:typed_data';

import 'maxicode_tables.dart';

/// A MaxiCode symbol (ISO/IEC 16023): 33 rows of hexagonal modules, 30 in
/// each even row and 29 in each odd row, which is shifted right by half a
/// module, around a bullseye of three dark rings.
///
/// Build one with [MaxiCode.encode], or from modules encoded elsewhere with
/// [MaxiCode.new]. Draw it with `MaxiCodeVectorGraphic` or
/// `encodeMaxiCode`.
final class MaxiCode {
  /// A symbol from its modules, 33 rows of 30, row after row, non-zero for
  /// dark. The bullseye area and the 30th cell of each odd row hold no
  /// module and must be 0.
  MaxiCode(List<int> modules) : _modules = Uint8List(rows * columns) {
    if (modules.length != rows * columns) {
      throw ArgumentError.value(
        modules.length,
        'modules',
        'Must hold $rows x $columns entries',
      );
    }
    for (var i = 0; i < modules.length; i++) {
      if (modules[i] == 0) continue;
      if (maxiCodeBitNumbers[i] == noModule) {
        throw ArgumentError.value(
          modules,
          'modules',
          'Row ${i ~/ columns}, column ${i % columns} holds no module',
        );
      }
      _modules[i] = 1;
    }
  }

  MaxiCode._(this._modules);

  /// Encodes [data], bytes from 0 to 255, in MaxiCode mode 4 (standard
  /// error correction, up to 93 codewords of data) or mode 5 (enhanced
  /// error correction, up to 77).
  ///
  /// Text takes a codeword per character for upper-case letters, digits
  /// and most punctuation, and lower-case letters after a latch; other
  /// bytes take two. Modes 2 and 3 (structured carrier messages with a
  /// postcode, country and service class) and numeric compaction are not
  /// supported.
  ///
  /// Throws an [ArgumentError] if [data] does not fit.
  factory MaxiCode.encode(List<int> data, {int mode = 4}) {
    if (mode != 4 && mode != 5) {
      throw ArgumentError.value(mode, 'mode', 'Only modes 4 and 5');
    }
    final message = _encodeText(data);
    final capacity = mode == 4 ? 93 : 77;
    if (message.length > capacity) {
      throw ArgumentError.value(
        data.length,
        'data',
        'Needs ${message.length} codewords; mode $mode holds $capacity',
      );
    }
    // Pad in whichever set the message ends in: PAD is codeword 33 in
    // both A and B.
    while (message.length < capacity) {
      message.add(_pad);
    }

    final codewords = Uint8List(144);
    codewords[0] = mode;
    codewords.setRange(1, 10, message);
    codewords.setRange(10, 20, _reedSolomon(codewords.sublist(0, 10), 10));
    final secondary = message.sublist(9);
    final ecc = mode == 4 ? 40 : 56;
    codewords.setRange(20, 20 + secondary.length, secondary);
    for (final parity in [0, 1]) {
      final half = [
        for (var i = parity; i < secondary.length; i += 2) secondary[i],
      ];
      final check = _reedSolomon(half, ecc ~/ 2);
      for (var i = 0; i < check.length; i++) {
        codewords[20 + secondary.length + 2 * i + parity] = check[i];
      }
    }

    final modules = Uint8List(rows * columns);
    for (var i = 0; i < modules.length; i++) {
      final bit = maxiCodeBitNumbers[i];
      if (bit >= 0) {
        modules[i] = (codewords[bit ~/ 6] >> (5 - bit % 6)) & 1;
      } else if (bit == fixedDark) {
        modules[i] = 1;
      }
    }
    return MaxiCode._(modules);
  }

  static const int rows = 33, columns = 30;

  final Uint8List _modules;

  /// The modules, row after row, 1 for dark; read-only.
  late final Uint8List modules = _modules.asUnmodifiableView();

  late final int _hash = Object.hashAll(_modules);

  /// Whether the module in [row], [column] is dark. Odd rows have modules
  /// in columns 0 to 28 only.
  bool isDark(int row, int column) {
    RangeError.checkValueInInterval(row, 0, rows - 1, 'row');
    RangeError.checkValueInInterval(column, 0, columns - 1, 'column');
    return _modules[row * columns + column] != 0;
  }

  @override
  bool operator ==(Object other) =>
      other is MaxiCode &&
      other._hash == _hash &&
      _same(other._modules, _modules);

  @override
  int get hashCode => _hash;

  @override
  String toString() => 'MaxiCode';
}

bool _same(Uint8List a, Uint8List b) {
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

const int _setA = 0, _setB = 1;
const int _pad = 33, _shiftBFromA = 59, _latchBFromA = 63;
const int _shiftAFromB = 59, _latchAFromB = 63;

/// The first 0xFFF0 and above in [maxiCodeSets] are control symbols.
const int _control = 0xFFF0;

/// Where each byte is in sets A to E: `set * 64 + codeword`, preferring
/// A, then B, then C, D, E.
final List<List<int>> _places = () {
  final places = List.generate(256, (_) => <int>[]);
  for (var set = 0; set < 5; set++) {
    for (var codeword = 0; codeword < 64; codeword++) {
      final char = maxiCodeSets[set][codeword];
      if (char < _control) places[char].add(set * 64 + codeword);
    }
  }
  return places;
}();

/// The codeword in [set] that holds [byte], or null.
int? _in(int set, int byte) {
  for (final place in _places[byte]) {
    if (place ~/ 64 == set) return place % 64;
  }
  return null;
}

/// Encodes [data] as codewords of sets A and B, shifting to C, D or E for
/// one character at a time, and to the other of A and B for a single
/// character.
List<int> _encodeText(List<int> data) {
  for (final byte in data) {
    if (byte < 0 || byte > 255) {
      throw ArgumentError.value(byte, 'data', 'Not a byte');
    }
  }
  final out = <int>[];
  var set = _setA;
  for (var i = 0; i < data.length; i++) {
    final byte = data[i];
    final here = _in(set, byte);
    if (here != null) {
      out.add(here);
      continue;
    }
    final other = set == _setA ? _setB : _setA;
    final there = _in(other, byte);
    if (there != null) {
      final next = i + 1 < data.length ? data[i + 1] : null;
      final stay = next != null && _in(other, next) != null;
      if (stay) {
        out.add(set == _setA ? _latchBFromA : _latchAFromB);
        set = other;
      } else {
        out.add(set == _setA ? _shiftBFromA : _shiftAFromB);
      }
      out.add(there);
      continue;
    }
    // Only in C, D or E: shift for one character. In A and B the shifts
    // to C, D and E are codewords 60, 61 and 62.
    final place = _places[byte].first;
    out
      ..add(60 + place ~/ 64 - 2)
      ..add(place % 64);
  }
  return out;
}

/// Powers of a in GF(64) with the polynomial x^6 + x + 1, and their
/// logarithms.
final (Uint8List, Uint8List) _field = () {
  final exp = Uint8List(63), log = Uint8List(64);
  var x = 1;
  for (var i = 0; i < 63; i++) {
    exp[i] = x;
    log[x] = i;
    x <<= 1;
    if (x >= 64) x ^= 0x43;
  }
  return (exp, log);
}();
final Uint8List _exp = _field.$1, _log = _field.$2;

int _multiply(int a, int b) =>
    a == 0 || b == 0 ? 0 : _exp[(_log[a] + _log[b]) % 63];

/// The [count] Reed-Solomon check codewords of [data] over GF(64) with the
/// polynomial x^6 + x + 1 and generator roots a^1 to a^count.
List<int> _reedSolomon(List<int> data, int count) {
  // The generator, highest power first, leading 1 left out.
  var generator = [1];
  for (var d = 1; d <= count; d++) {
    final root = _exp[d % 63];
    final next = List.filled(generator.length + 1, 0);
    for (var i = 0; i < generator.length; i++) {
      next[i] ^= generator[i];
      next[i + 1] ^= _multiply(generator[i], root);
    }
    generator = next;
  }
  final remainder = List.filled(count, 0);
  for (final codeword in data) {
    final factor = codeword ^ remainder[0];
    for (var i = 0; i < count - 1; i++) {
      remainder[i] = remainder[i + 1] ^ _multiply(factor, generator[i + 1]);
    }
    remainder[count - 1] = _multiply(factor, generator[count]);
  }
  return remainder;
}
