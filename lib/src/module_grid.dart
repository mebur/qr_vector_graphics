import 'dart:typed_data';

// package:barcode exports only drawing operations, not the module matrices
// these encoders return; pubspec.yaml pins it to 2.2.x for that reason, and
// the tests decode what these imports produce.
// ignore_for_file: implementation_imports
import 'package:barcode/barcode.dart' show DataMatrixEncoder;
import 'package:barcode/src/aztec.dart' show BarcodeAztec;
import 'package:barcode/src/barcode_2d.dart' show Barcode2DMatrix;
import 'package:barcode/src/datamatrix.dart' show BarcodeDataMatrix;
import 'package:qr_gen/qr_encoder.dart';

/// A two-dimensional barcode as a grid of square modules, each dark or
/// light: a QR Code, an Aztec code, a Data Matrix, or any other grid.
///
/// Two grids are equal when they have the same size, modules and quiet
/// zone, so a widget given an equal grid does not encode it again.
final class ModuleGrid {
  /// A grid of [width] x [height] modules, row after row, where a non-zero
  /// value in [modules] is dark.
  ///
  /// [quietZone] is the margin of light modules that the symbology asks
  /// for, used unless the encoder or widget is given another.
  ModuleGrid(this.width, this.height, List<int> modules, {this.quietZone = 0})
    : _modules = Uint8List(width * height) {
    if (width < 1) throw RangeError.range(width, 1, null, 'width');
    if (height < 1) throw RangeError.range(height, 1, null, 'height');
    if (modules.length != width * height) {
      throw ArgumentError.value(
        modules.length,
        'modules',
        'Expected width x height = ${width * height} modules',
      );
    }
    if (quietZone < 0) throw RangeError.range(quietZone, 0, null, 'quietZone');
    for (var i = 0; i < modules.length; i++) {
      if (modules[i] != 0) _modules[i] = 1;
    }
  }

  /// A QR Code from `package:qr_gen`, with the quiet zone of 4 modules
  /// that the standard asks for.
  ///
  /// The grid is kept with [qr], so asking again for the same [QrMatrix]
  /// (for example in every build of a widget) returns the same grid.
  factory ModuleGrid.qr(QrMatrix qr) =>
      _qrGrids[qr] ??= ModuleGrid(qr.size, qr.size, [
        for (var r = 0; r < qr.size; r++)
          for (var c = 0; c < qr.size; c++) qr.isDark(r, c) ? 1 : 0,
      ], quietZone: 4);

  static final _qrGrids = Expando<ModuleGrid>('ModuleGrid.qr');

  /// An Aztec code holding [data], bytes from 0 to 255, encoded with
  /// `package:barcode`.
  ///
  /// At least [minEccPercent] of the symbol is error correction (ISO/IEC
  /// 24778 recommends 23% plus 3 codewords; `package:barcode` defaults to
  /// 33%). [layers] forces a number of layers, 0 for the fewest that fit.
  /// Aztec codes need no quiet zone: the finder is in the centre.
  ///
  /// Throws a `BarcodeException` if [data] does not fit.
  factory ModuleGrid.aztec(
    List<int> data, {
    int minEccPercent = BarcodeAztec.defaultEcPercent,
    int layers = BarcodeAztec.defaultLayers,
  }) {
    RangeError.checkValueInInterval(minEccPercent, 0, 100, 'minEccPercent');
    if (layers < 0) throw RangeError.range(layers, 0, null, 'layers');
    return ModuleGrid._fromBarcode(
      BarcodeAztec(minEccPercent, layers).convert(_bytes(data)),
    );
  }

  /// A Data Matrix holding [data], bytes from 0 to 255, encoded with
  /// `package:barcode` in ASCII mode, with the quiet zone of 1 module that
  /// the standard asks for.
  ///
  /// Throws an [ArgumentError] if [data] needs the largest size, 144 x 144
  /// (from about 1,300 ASCII characters or 650 other bytes), which
  /// `package:barcode` encodes wrongly, and a `BarcodeException` if it does
  /// not fit at all.
  factory ModuleGrid.dataMatrix(List<int> data) {
    // convert() takes codewords, not data: ASCII encoding stores a byte as
    // its value plus one, pairs of digits as one codeword, and bytes above
    // 127 behind an upper shift.
    final codewords =
        (DataMatrixEncoder()..ascii(String.fromCharCodes(_bytes(data))))
            .toBytes();
    final matrix = const BarcodeDataMatrix().convert(codewords);
    if (matrix.width == 144) {
      // ZXing reads every size up to 132 x 132 from package:barcode 2.2.9,
      // but none of the 144 x 144 symbols, whose error correction blocks
      // are interleaved unevenly.
      throw ArgumentError.value(
        data.length,
        'data',
        'Needs a 144 x 144 Data Matrix, which package:barcode encodes wrongly',
      );
    }
    return ModuleGrid._fromBarcode(matrix, quietZone: 1);
  }

  /// The modules of a two-dimensional symbol from `package:barcode`.
  ///
  /// Only symbols with square modules fit a module grid.
  factory ModuleGrid._fromBarcode(Barcode2DMatrix matrix, {int quietZone = 0}) {
    if (matrix.ratio != 1) {
      throw ArgumentError.value(
        matrix.ratio,
        'matrix.ratio',
        'Modules are not square',
      );
    }
    return ModuleGrid(matrix.width, matrix.height, [
      for (final dark in matrix.pixels) dark ? 1 : 0,
    ], quietZone: quietZone);
  }

  static Uint8List _bytes(List<int> data) {
    for (final byte in data) {
      if (byte < 0 || byte > 255) {
        throw ArgumentError.value(byte, 'data', 'Not a byte');
      }
    }
    return Uint8List.fromList(data);
  }

  /// Modules across and down, without the quiet zone.
  final int width, height;

  /// The light margin, in modules, that the symbology asks for.
  final int quietZone;

  final Uint8List _modules;

  /// The modules, row after row: 1 for dark, 0 for light. Read-only.
  late final Uint8List modules = _modules.asUnmodifiableView();

  late final int _hash = Object.hash(
    width,
    height,
    quietZone,
    Object.hashAll(_modules),
  );

  /// Whether the module in [row] and [column] is dark.
  bool isDark(int row, int column) {
    RangeError.checkValueInInterval(row, 0, height - 1, 'row');
    RangeError.checkValueInInterval(column, 0, width - 1, 'column');
    return _modules[row * width + column] != 0;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! ModuleGrid ||
        other.width != width ||
        other.height != height ||
        other.quietZone != quietZone ||
        other._hash != _hash) {
      return false;
    }
    for (var i = 0; i < _modules.length; i++) {
      if (other._modules[i] != _modules[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => _hash;

  @override
  String toString() => 'ModuleGrid($width x $height, quiet zone $quietZone)';
}
