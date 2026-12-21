import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:qr_vector_graphics/qr_vector_graphics.dart'
    show SymbolBytesLoader, SymbolVectorGraphic;

import 'maxicode.dart';
import 'maxicode_drawing.dart';

/// A [BytesLoader] for `VectorGraphic` that draws a [MaxiCode].
///
/// The symbol is encoded when the loader is created. Two loaders for the
/// same symbol, quiet zone and colours share one cache entry.
class MaxiCodeBytesLoader extends SymbolBytesLoader {
  MaxiCodeBytesLoader(
    MaxiCode symbol, {
    double quietZone = 1,
    Color darkColor = const Color(0xFF000000),
    Color? lightColor = const Color(0xFFFFFFFF),
  }) : super(
         encodeMaxiCode(
           symbol,
           quietZone: quietZone,
           darkColor: darkColor.toARGB32(),
           lightColor: lightColor?.toARGB32(),
         ),
       );
}

/// Draws a [MaxiCode] with `package:vector_graphics`: hexagonal modules
/// and the bullseye, as [encodeMaxiCode] describes.
///
/// ```dart
/// MaxiCodeVectorGraphic(MaxiCode.encode(utf8.encode('ABC-123')), width: 240)
/// ```
///
/// Give [width] or [height]; the other follows from the symbol's
/// proportions, 30 + 2 x [quietZone] wide to 28.87 + 2 x [quietZone] high.
///
/// Unless an ancestor scales or rotates it, or [snapToPixels] is false,
/// each module is a whole number of device pixels wide, rounded down, and
/// the modules start on a whole device pixel of the screen, so the
/// vertical sides of the hexagons fall between pixels: about a quarter
/// fewer grey pixels. Their slanted sides and the bullseye are
/// antialiased at any size. Below 4 device pixels a module, where that
/// gains nothing, the symbol fills the size it is given.
class MaxiCodeVectorGraphic extends SymbolVectorGraphic {
  const MaxiCodeVectorGraphic(
    this.symbol, {
    super.key,
    this.quietZone = 1,
    super.darkColor,
    super.lightColor,
    super.width,
    super.height,
    super.semanticsLabel,
    super.strategy,
    super.snapToPixels,
  });

  final MaxiCode symbol;

  /// The light margin on each side, in module widths.
  final double quietZone;

  @override
  Size get drawingSize =>
      Size(30 + 2 * quietZone, maxiCodeHeight + 2 * quietZone);

  @override
  double get moduleOrigin => quietZone;

  /// Below 4 device pixels a module, snapping leaves as many grey pixels
  /// as not snapping.
  @override
  int get minSnappedModulePixels => 4;

  @override
  Uint8List encode() => encodeMaxiCode(
    symbol,
    quietZone: quietZone,
    darkColor: darkColor.toARGB32(),
    lightColor: lightColor?.toARGB32(),
  );

  @override
  bool symbolChanged(MaxiCodeVectorGraphic old) =>
      old.symbol != symbol || old.quietZone != quietZone;
}
