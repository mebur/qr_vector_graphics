import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:vector_graphics/vector_graphics_compat.dart';

import 'maxicode.dart';
import 'maxicode_drawing.dart';

/// A [BytesLoader] for `VectorGraphic` that draws a [MaxiCode].
///
/// The symbol is encoded when the loader is created. Two loaders for the
/// same symbol, quiet zone and colours share one cache entry.
class MaxiCodeBytesLoader extends BytesLoader {
  MaxiCodeBytesLoader(
    MaxiCode symbol, {
    double quietZone = 1,
    Color darkColor = const Color(0xFF000000),
    Color? lightColor = const Color(0xFFFFFFFF),
  }) : bytes = encodeMaxiCode(
         symbol,
         quietZone: quietZone,
         darkColor: darkColor.toARGB32(),
         lightColor: lightColor?.toARGB32(),
       );

  /// The encoded drawing, as [encodeMaxiCode] returns it.
  final Uint8List bytes;

  late final _key = _MaxiCodeKey(bytes);

  @override
  Future<ByteData> loadBytes(BuildContext? context) =>
      SynchronousFuture(ByteData.sublistView(bytes));

  @override
  Object cacheKey(BuildContext? context) => _key;
}

@immutable
class _MaxiCodeKey {
  _MaxiCodeKey(this.bytes) : _hash = Object.hashAll(bytes);
  final Uint8List bytes;
  final int _hash;

  @override
  bool operator ==(Object other) =>
      other is _MaxiCodeKey &&
      other._hash == _hash &&
      listEquals(other.bytes, bytes);

  @override
  int get hashCode => _hash;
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
/// Unlike square modules, hexagons are not snapped to device pixels: their
/// slanted sides are antialiased whatever the size.
class MaxiCodeVectorGraphic extends StatefulWidget {
  const MaxiCodeVectorGraphic(
    this.symbol, {
    super.key,
    this.quietZone = 1,
    this.darkColor = const Color(0xFF000000),
    this.lightColor = const Color(0xFFFFFFFF),
    this.width,
    this.height,
    this.semanticsLabel,
    this.strategy = RenderingStrategy.picture,
  });

  final MaxiCode symbol;

  /// The light margin on each side, in module widths.
  final double quietZone;

  final Color darkColor;

  /// The background, or null for a transparent one.
  final Color? lightColor;

  final double? width;
  final double? height;
  final String? semanticsLabel;
  final RenderingStrategy strategy;

  @override
  State<MaxiCodeVectorGraphic> createState() => _MaxiCodeVectorGraphicState();
}

class _MaxiCodeVectorGraphicState extends State<MaxiCodeVectorGraphic> {
  late MaxiCodeBytesLoader _loader = _load();

  MaxiCodeBytesLoader _load() => MaxiCodeBytesLoader(
    widget.symbol,
    quietZone: widget.quietZone,
    darkColor: widget.darkColor,
    lightColor: widget.lightColor,
  );

  @override
  void didUpdateWidget(MaxiCodeVectorGraphic old) {
    super.didUpdateWidget(old);
    if (old.symbol != widget.symbol ||
        old.quietZone != widget.quietZone ||
        old.darkColor != widget.darkColor ||
        old.lightColor != widget.lightColor) {
      _loader = _load();
    }
  }

  @override
  Widget build(BuildContext context) {
    final columns = 30 + 2 * widget.quietZone;
    final rows = maxiCodeHeight + 2 * widget.quietZone;
    final width =
        widget.width ??
        (widget.height == null ? columns : widget.height! * columns / rows);
    final height = widget.height ?? width * rows / columns;
    return createCompatVectorGraphic(
      loader: _loader,
      width: width,
      height: height,
      semanticsLabel: widget.semanticsLabel,
      strategy: widget.strategy,
    );
  }
}
