import 'dart:typed_data';

import 'package:vector_graphics_codec/vector_graphics_codec.dart';

/// `BlendMode.srcOver.index`, without importing Flutter.
const int _srcOver = 3;

/// `PathFillType.nonZero.index`.
const int _nonZero = 0;

/// Encodes a drawing of [width] by [height] units in the binary format of
/// `package:vector_graphics`: a background of [lightColor] (none if it is
/// null) and one path, filled with [darkColor] by the non-zero rule.
///
/// This is what `encodeModuleGrid` and add-ons such as
/// `qr_vector_graphics_maxicode` write once they have their symbol's
/// outline: [types] holds `ControlPointTypes` from
/// `package:vector_graphics_codec` (move, line, cubic, close) and [points]
/// their x, y coordinates, two for each move or line and six for each
/// cubic. With [half] the coordinates are stored in half precision, which
/// holds every whole number up to 2048 exactly; otherwise in single
/// precision.
///
/// [darkColor] and [lightColor] are 32-bit ARGB values such as
/// `0xFF000000`.
Uint8List encodeFilledPath({
  required double width,
  required double height,
  required Uint8List types,
  required Float32List points,
  int darkColor = 0xFF000000,
  int? lightColor = 0xFFFFFFFF,
  bool half = false,
}) {
  checkArgbColor(darkColor, 'darkColor');
  if (lightColor != null) checkArgbColor(lightColor, 'lightColor');

  const codec = VectorGraphicsCodec();
  final buffer = VectorGraphicsBuffer();
  codec.writeSize(buffer, width, height);
  final darkPaint = codec.writeFill(buffer, darkColor, _srcOver);
  final lightPaint = lightColor == null
      ? null
      : codec.writeFill(buffer, lightColor, _srcOver);

  final background = lightPaint == null
      ? null
      : codec.writePath(
          buffer,
          Uint8List.fromList(_rectangleTypes),
          Float32List.fromList([0, 0, width, 0, width, height, 0, height]),
          _nonZero,
          half: half,
        );
  final dark = codec.writePath(buffer, types, points, _nonZero, half: half);

  if (background != null) {
    codec.writeDrawPath(buffer, background, lightPaint!, null);
  }
  codec.writeDrawPath(buffer, dark, darkPaint, null);
  final data = buffer.done();
  return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
}

/// Throws an [ArgumentError] naming [name] unless [color] is a 32-bit ARGB
/// value.
void checkArgbColor(int color, String name) {
  if (color < 0 || color > 0xFFFFFFFF) {
    throw ArgumentError.value(color, name, 'Not a 32-bit ARGB colour');
  }
}

const List<int> _rectangleTypes = [
  ControlPointTypes.moveTo,
  ControlPointTypes.lineTo,
  ControlPointTypes.lineTo,
  ControlPointTypes.lineTo,
  ControlPointTypes.close,
];
