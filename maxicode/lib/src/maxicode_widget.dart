import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:qr_vector_graphics/qr_vector_graphics.dart' show PixelSnap;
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
///
/// Unless an ancestor scales or rotates it, or [snapToPixels] is false,
/// each module is a whole number of device pixels wide, rounded down, and
/// the modules start on a whole device pixel of the screen, so the
/// vertical sides of the hexagons fall between pixels: about a quarter
/// fewer grey pixels. Their slanted sides and the bullseye are
/// antialiased at any size. Below 4 device pixels a module, where that
/// gains nothing, the symbol fills the size it is given.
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
    this.snapToPixels = true,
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

  /// Whether to make each module a whole number of device pixels wide and
  /// start the modules on a whole device pixel.
  final bool snapToPixels;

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
    Widget graphic(double width, double height) => createCompatVectorGraphic(
      loader: _loader,
      width: width,
      height: height,
      semanticsLabel: widget.semanticsLabel,
      strategy: widget.strategy,
    );
    if (!widget.snapToPixels) return graphic(width, height);

    final dpr =
        MediaQuery.maybeDevicePixelRatioOf(context) ??
        View.of(context).devicePixelRatio;
    final modulePx = min(width * dpr / columns, height * dpr / rows).floor();
    if (modulePx < _minSnappedModule) return graphic(width, height);

    // In device pixels. The modules start a quiet zone in, so place the
    // graphic where that falls on a whole pixel.
    final zone = widget.quietZone * modulePx;
    final symbolWidth = modulePx * columns, symbolHeight = modulePx * rows;
    final left = ((width * dpr - symbolWidth) / 2 + zone).floor() - zone;
    final top = ((height * dpr - symbolHeight) / 2 + zone).floor() - zone;
    // With a fractional quiet zone and no room to spare, the whole pixel
    // can fall just outside the box.
    if (left < 0 || top < 0) return graphic(width, height);
    final box = SizedBox(
      width: width,
      height: height,
      child: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(left: left / dpr, top: top / dpr),
          child: PixelSnap(
            devicePixelRatio: dpr,
            child: graphic(symbolWidth / dpr, symbolHeight / dpr),
          ),
        ),
      ),
    );
    final light = widget.lightColor;
    return light == null ? box : ColoredBox(color: light, child: box);
  }
}

/// The fewest device pixels a module is snapped to: below this, snapping
/// leaves as many grey pixels as not snapping.
const int _minSnappedModule = 4;
