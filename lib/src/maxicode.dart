import 'dart:math';
import 'dart:typed_data';

import 'eci_charsets.dart';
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
  /// Mode 6 is reader initialisation (reader programming): laid out like
  /// mode 4, it tells a scanner that the data is meant for the scanner
  /// itself, to configure it, and not for the application behind it.
  ///
  /// Text takes a codeword per character for upper-case letters, digits
  /// and most punctuation, and lower-case letters after a latch; other
  /// bytes take two. Each run of nine digits takes six codewords (numeric
  /// compaction), so mode 4 holds 138 digits. For modes 2 and 3, see
  /// [MaxiCode.structuredCarrier].
  ///
  /// Decoders read the bytes as ISO 8859-1 unless an [eci] (Extended
  /// Channel Interpretation, 0 to 999999) says otherwise: with `eci: 26`,
  /// for example, they read them as UTF-8, so
  /// `MaxiCode.encode(utf8.encode('Malmö–Köpenhamn'), eci: 26)` carries text
  /// beyond Latin-1. The designator goes first and takes two to five
  /// codewords.
  ///
  /// With [structuredAppend], the symbol is one of a sequence of 2 to 8
  /// that readers put back together; the marker goes before everything
  /// else and takes two codewords. [MaxiCode.encodeSequence] splits data
  /// that does not fit in one symbol.
  ///
  /// Throws an [ArgumentError] if [data] does not fit.
  factory MaxiCode.encode(
    List<int> data, {
    int mode = 4,
    int? eci,
    StructuredAppend? structuredAppend,
  }) {
    if (mode < 4 || mode > 6) {
      throw ArgumentError.value(
        mode,
        'mode',
        'Modes 4 to 6; for 2 and 3, use MaxiCode.structuredCarrier',
      );
    }
    final message = _padded(
      data,
      mode == 5 ? 77 : 93,
      'mode $mode',
      eci,
      structuredAppend,
    );
    return _symbol(mode, [mode, ...message.take(9)], message.sublist(9));
  }

  /// Encodes [text] like [MaxiCode.encode]: in ISO 8859-1 (Latin-1) with
  /// no ECI, which every decoder reads, if it holds the text; otherwise in
  /// whichever character set an ECI names takes the fewest codewords:
  /// ISO 8859-2 to -16 (ECI 4 to 18); Windows-1250, -1251, -1252 and -1256
  /// (ECI 21 to 24); Shift JIS (20), Big5 (28), GB2312 (29, read as
  /// GB18030) and EUC-KR (30); UTF-16 (25) or UTF-8 (26). When several
  /// take as few, it prefers Windows-1252, -1250 and -1251, then that
  /// order.
  ///
  /// zint tries Windows-1250 before Windows-1252, so for text both hold,
  /// such as "Malmö–Köpenhamn", it writes ECI 21 where this writes ECI 23.
  /// Both take the same codewords and read the same.
  factory MaxiCode.encodeText(
    String text, {
    int mode = 4,
    StructuredAppend? structuredAppend,
  }) {
    final (bytes, eci) = maxiCodeTextBytes(text);
    return MaxiCode.encode(
      bytes,
      mode: mode,
      eci: eci,
      structuredAppend: structuredAppend,
    );
  }

  /// Encodes [text] like [MaxiCode.encodeText], in as few symbols as it
  /// fits in, like [MaxiCode.encodeSequence].
  static List<MaxiCode> encodeTextSequence(String text, {int mode = 4}) {
    final (bytes, eci) = maxiCodeTextBytes(text);
    return encodeSequence(bytes, mode: mode, eci: eci);
  }

  /// Encodes [data] in as few symbols as it fits in, up to 8, like
  /// [MaxiCode.encode]: one symbol if it fits, or else a structured append
  /// sequence, each symbol holding as much as fits after its two-codeword
  /// marker. An [eci] goes in every symbol, so each reads right on its
  /// own; with UTF-8, UTF-16 or a two-byte character set, no character is
  /// split between symbols.
  ///
  /// Throws an [ArgumentError] if [data] needs more than 8 symbols.
  static List<MaxiCode> encodeSequence(
    List<int> data, {
    int mode = 4,
    int? eci,
  }) {
    if (mode < 4 || mode > 6) {
      throw ArgumentError.value(mode, 'mode', 'Modes 4 to 6');
    }
    final capacity = mode == 5 ? 77 : 93;
    final designator = eci == null ? 0 : _eciDesignator(eci).length;
    if (designator + _encodeText(data).codewords.length <= capacity) {
      return [MaxiCode.encode(data, mode: mode, eci: eci)];
    }
    final room = capacity - designator - 2;
    final starts = characterStarts(data, eci);
    final parts = <List<int>>[];
    var start = 0;
    while (start < data.length) {
      if (parts.length == 8) {
        throw ArgumentError.value(
          data.length,
          'data',
          'Needs more than 8 symbols',
        );
      }
      // The encoded length does not grow steadily with the length of the
      // data (nine digits take fewer codewords than eight), so try from
      // the longest that could fit down.
      var end = min(data.length, start + 2 * room);
      while (end > start &&
          (!starts[end] ||
              _encodeText(data.sublist(start, end)).codewords.length > room)) {
        end--;
      }
      if (end == start) {
        throw ArgumentError.value(data, 'data', 'A character does not fit');
      }
      parts.add(data.sublist(start, end));
      start = end;
    }
    return [
      for (var i = 0; i < parts.length; i++)
        MaxiCode.encode(
          parts[i],
          mode: mode,
          eci: eci,
          structuredAppend: (index: i + 1, count: parts.length),
        ),
    ];
  }

  /// Encodes a structured carrier message, as parcel carriers use: a
  /// [postcode], a [countryCode] and a [serviceClass] in the primary
  /// message, and [message], up to 84 codewords, in the secondary one,
  /// with standard error correction.
  ///
  /// A postcode of 1 to 9 digits makes a mode 2 symbol; any other postcode
  /// of up to 6 characters of code set A (upper-case letters, digits, space
  /// and the punctuation `"#$%&'()*+,-./:`) makes a mode 3 symbol, padded
  /// with spaces to 6. [countryCode] (ISO 3166 numeric) and
  /// [serviceClass] are 0 to 999.
  ///
  /// Decoders put the primary message in front of the secondary one, as
  /// postcode, country code and service class with a group separator
  /// (0x1D) after each; if [message] starts with the ANSI MH10.8.3 header
  /// `[)>`, RS, `01`, GS and a two-digit year, as UPS's do, they go after
  /// the year instead.
  ///
  /// An [eci] applies to [message], as in [MaxiCode.encode], and goes at
  /// its start, after the marker of a [structuredAppend] sequence.
  ///
  /// Throws an [ArgumentError] if [message] does not fit or the other
  /// values are out of range.
  factory MaxiCode.structuredCarrier({
    required String postcode,
    required int countryCode,
    required int serviceClass,
    List<int> message = const [],
    int? eci,
    StructuredAppend? structuredAppend,
  }) {
    RangeError.checkValueInInterval(countryCode, 0, 999, 'countryCode');
    RangeError.checkValueInInterval(serviceClass, 0, 999, 'serviceClass');
    final numeric =
        postcode.isNotEmpty &&
        postcode.length <= 9 &&
        postcode.codeUnits.every((c) => c >= 0x30 && c <= 0x39);
    final mode = numeric ? 2 : 3;
    final bits = Uint8List(61); // Numbered from 1, as in ISO/IEC 16023.
    void put(int value, List<int> where) {
      for (var i = 0; i < where.length; i++) {
        bits[where[i]] = (value >> (where.length - 1 - i)) & 1;
      }
    }

    put(mode, const [3, 4, 5, 6]);
    if (numeric) {
      put(postcode.length, _postcode2Length);
      put(int.parse(postcode), _postcode2);
    } else {
      if (postcode.length > 6) {
        throw ArgumentError.value(postcode, 'postcode', 'Up to 6 characters');
      }
      final padded = postcode.padRight(6);
      for (var i = 0; i < 6; i++) {
        final codeword = maxiCodeSets[0].indexOf(padded.codeUnitAt(i));
        final char = codeword < 0 ? 0 : maxiCodeSets[0][codeword];
        // Not CR, the separators FS, GS and RS, or a control symbol.
        if (char < 32 || char >= _control) {
          throw ArgumentError.value(
            postcode,
            'postcode',
            'Not in code set A: "${padded[i]}"',
          );
        }
        put(codeword, _postcode3[i]);
      }
    }
    put(countryCode, _country);
    put(serviceClass, _serviceClass);
    final primary = [
      for (var c = 0; c < 10; c++)
        [
          for (var b = 1; b <= 6; b++) bits[c * 6 + b],
        ].fold(0, (v, b) => v * 2 + b),
    ];
    return _symbol(
      mode,
      primary,
      _padded(message, 84, 'the secondary message', eci, structuredAppend),
    );
  }

  /// A symbol of the 10 [primary] codewords and the [secondary] ones, 84
  /// with standard error correction or 68 with enhanced.
  static MaxiCode _symbol(int mode, List<int> primary, List<int> secondary) {
    final codewords = Uint8List(144);
    codewords.setRange(0, 10, primary);
    codewords.setRange(10, 20, _reedSolomon(primary, 10));
    final ecc = secondary.length == 84 ? 40 : 56;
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

  /// [data] as codewords, padded to [capacity].
  static List<int> _padded(
    List<int> data,
    int capacity,
    String what,
    int? eci,
    StructuredAppend? append,
  ) {
    final text = _encodeText(data);
    final message = [
      if (append != null) ..._structuredAppend(append),
      if (eci != null) ..._eciDesignator(eci),
      ...text.codewords,
    ];
    if (message.length > capacity) {
      throw ArgumentError.value(
        data.length,
        'data',
        'Needs ${message.length} codewords; $what holds $capacity',
      );
    }
    // PAD is codeword 33 in both A and B, but not in C or D: from those,
    // latch to A first.
    if (message.length < capacity && text.set > _setB) {
      message.add(_code(text.set, _latchA)!);
    }
    while (message.length < capacity) {
      message.add(_pad);
    }
    return message;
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

// Where the fields of a structured carrier message go: bit numbers of
// the primary message, from 1, most significant bit first (ISO/IEC 16023,
// as ZXing 3.5.3's DecodedBitStreamParser reads them).
const List<int> _postcode2Length = [39, 40, 41, 42, 31, 32];
const List<int> _postcode2 = [
  33, 34, 35, 36, 25, 26, 27, 28, 29, 30, 19, 20, 21, 22, 23, //
  24, 13, 14, 15, 16, 17, 18, 7, 8, 9, 10, 11, 12, 1, 2,
];
const List<List<int>> _postcode3 = [
  [39, 40, 41, 42, 31, 32],
  [33, 34, 35, 36, 25, 26],
  [27, 28, 29, 30, 19, 20],
  [21, 22, 23, 24, 13, 14],
  [15, 16, 17, 18, 7, 8],
  [9, 10, 11, 12, 1, 2],
];
const List<int> _country = [53, 54, 43, 44, 45, 46, 47, 48, 37, 38];
const List<int> _serviceClass = [55, 56, 57, 58, 59, 60, 49, 50, 51, 52];

/// A symbol's place in a structured append sequence: [index] from 1 to
/// [count], and [count] from 2 to 8.
typedef StructuredAppend = ({int index, int count});

const int _setA = 0, _setB = 1, _numericShift = 31;

bool _isDigit(int byte) => byte >= 0x30 && byte <= 0x39;

/// PAD at the start of the message, then the symbol's place in its
/// sequence: (index - 1) << 3 | (count - 1).
List<int> _structuredAppend(StructuredAppend append) {
  final (:index, :count) = append;
  RangeError.checkValueInInterval(count, 2, 8, 'count');
  RangeError.checkValueInInterval(index, 1, count, 'index');
  return [_pad, (index - 1) << 3 | (count - 1)];
}

/// The ECI codeword (27 in every code set) and the number after it in one
/// to four codewords: 0xxxxx up to 31, 10xxxx xxxxxx up to 1023, 110xxx
/// and two more up to 32767, 111xxx and three more up to 999999.
List<int> _eciDesignator(int eci) {
  RangeError.checkValueInInterval(eci, 0, 999999, 'eci');
  final (lead, more) = eci < 32
      ? (0, 0)
      : eci < 1024
      ? (0x20, 1)
      : eci < 32768
      ? (0x30, 2)
      : (0x38, 3);
  return [
    27,
    lead | eci >> (6 * more),
    for (var i = more - 1; i >= 0; i--) eci >> (6 * i) & 63,
  ];
}

const int _pad = 33;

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

/// Encodes [data] in the fewest codewords, and says which set the last of
/// them leaves the decoder in (0 to 4 for A to E). Each character is
/// written in the set the decoder is in; after a shift to another set for
/// one character; after a 2SHIFTA or 3SHIFTA from B for two or three set
/// A characters; after a latch to A or B; or after a lock into C, D or E
/// (a shift to the set, then its LOCK codeword). Each run of nine digits
/// can take six codewords, NS and a 30-bit number, in any set.
({List<int> codewords, int set}) _encodeText(List<int> data) {
  for (final byte in data) {
    if (byte < 0 || byte > 255) {
      throw ArgumentError.value(byte, 'data', 'Not a byte');
    }
  }
  final n = data.length;
  // cost[i][set] and steps[i][set]: the length and first step of the
  // shortest way to write data[i..] with the decoder in set, worked out
  // from the end.
  final cost = List.generate(n + 1, (_) => List.filled(5, 0));
  final steps = List.generate(n + 1, (_) => List<_Step?>.filled(5, null));
  for (var i = n - 1; i >= 0; i--) {
    for (var set = 0; set < 5; set++) {
      _Step? best;
      var bestCost = 0;
      void consider(List<int> codewords, int length, int next) {
        final total = codewords.length + cost[i + length][next];
        if (best == null || total < bestCost) {
          best = (codewords: codewords, length: length, next: next);
          bestCost = total;
        }
      }

      if (i + 9 <= n && data.sublist(i, i + 9).every(_isDigit)) {
        final value = int.parse(String.fromCharCodes(data.sublist(i, i + 9)));
        consider(
          [
            _numericShift,
            for (var shift = 24; shift >= 0; shift -= 6) (value >> shift) & 63,
          ],
          9,
          set,
        );
      }
      final byte = data[i];
      if (_in(set, byte) case final here?) consider([here], 1, set);
      for (var to = 0; to < 5; to++) {
        final there = _in(to, byte);
        if (to == set || there == null) continue;
        if (_code(set, _shiftA + to) case final shift?) {
          consider([shift, there], 1, set);
        }
        if (to < 2) {
          if (_code(set, to == _setA ? _latchA : _latchB) case final latch?) {
            consider([latch, there], 1, to);
          }
        } else if (_code(set, _shiftA + to) case final shift?) {
          consider([shift, _code(to, _lock)!, there], 1, to);
        }
      }
      if (set == _setB) {
        for (final (count, symbol) in [(2, _twoShiftA), (3, _threeShiftA)]) {
          if (i + count > n) break;
          final run = [
            for (var k = i; k < i + count; k++) ?_in(_setA, data[k]),
          ];
          if (run.length == count) {
            consider([_code(_setB, symbol)!, ...run], count, set);
          }
        }
      }
      cost[i][set] = bestCost;
      steps[i][set] = best;
    }
  }
  final out = <int>[];
  var set = _setA;
  for (var i = 0; i < n;) {
    final step = steps[i][set]!;
    out.addAll(step.codewords);
    i += step.length;
    set = step.next;
  }
  return (codewords: out, set: set);
}

/// A step of [_encodeText]: [codewords] write [length] bytes and leave the
/// decoder in set [next].
typedef _Step = ({List<int> codewords, int length, int next});

/// The codeword in [set] for control [symbol], or null.
int? _code(int set, int symbol) {
  final codeword = maxiCodeSets[set].indexOf(symbol);
  return codeword < 0 ? null : codeword;
}

const int _shiftA = 0xFFF0, _twoShiftA = 0xFFF5, _threeShiftA = 0xFFF6;
const int _latchA = 0xFFF7, _latchB = 0xFFF8, _lock = 0xFFF9;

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

/// [text] as bytes and the ECI that says how to read them, as
/// [MaxiCode.encodeText] chooses: ISO 8859-1 and no ECI if it holds the
/// text; otherwise whichever character set takes the fewest codewords,
/// ECI designator included. Useful for the message of
/// [MaxiCode.structuredCarrier].
(List<int>, int?) maxiCodeTextBytes(String text) {
  final runes = text.runes.toList();
  if (runes.every((r) => r < 256)) return (runes, null);
  late List<int> bestBytes;
  late int bestEci;
  int? bestCost;
  for (final charset in eciCharsets) {
    final bytes = charset.encode(text);
    if (bytes == null) continue;
    final cost =
        _eciDesignator(charset.eci).length +
        _encodeText(bytes).codewords.length;
    if (bestCost == null || cost < bestCost) {
      (bestBytes, bestEci, bestCost) = (bytes, charset.eci, cost);
    }
  }
  return (bestBytes, bestEci);
}
