import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:qr_gen/qr_encoder.dart';
import 'package:vector_graphics/vector_graphics_compat.dart';

import 'encoder.dart';

/// A [BytesLoader] for `VectorGraphic` that draws a QR Code.
///
/// The symbol is encoded once, when the loader is created; that takes about
/// a millisecond even for the largest symbols. Two loaders for the same
/// symbol, quiet zone and colours share one cache entry in
/// `package:vector_graphics`.
class QrBytesLoader extends BytesLoader {
  QrBytesLoader(
    QrMatrix qr, {
    int quietZone = 4,
    Color darkColor = const Color(0xFF000000),
    Color? lightColor = const Color(0xFFFFFFFF),
  }) : bytes = encodeQrVectorGraphics(
         qr,
         quietZone: quietZone,
         darkColor: darkColor.toARGB32(),
         lightColor: lightColor?.toARGB32(),
       );

  /// The encoded drawing, as [encodeQrVectorGraphics] returns it.
  final Uint8List bytes;

  late final _key = _BytesKey(bytes);

  @override
  Future<ByteData> loadBytes(BuildContext? context) =>
      SynchronousFuture(ByteData.sublistView(bytes));

  @override
  Object cacheKey(BuildContext? context) => _key;
}

/// Compares encoded drawings by content, so that equal symbols share a
/// cache entry.
@immutable
class _BytesKey {
  _BytesKey(this.bytes) : _hash = Object.hashAll(bytes);
  final Uint8List bytes;
  final int _hash;

  @override
  bool operator ==(Object other) =>
      other is _BytesKey &&
      other._hash == _hash &&
      listEquals(other.bytes, bytes);

  @override
  int get hashCode => _hash;
}

/// Draws a QR Code with `package:vector_graphics`.
///
/// ```dart
/// QrVectorGraphic(QrEncoder.encode('https://example.com/'), width: 200)
/// ```
///
/// The symbol is square; give [width] or [height], or both. With neither, it
/// takes the size of the drawing in modules, which is usually too small.
///
/// The widget takes the size it is given, but by default the symbol inside
/// it is snapped to whole device pixels ([snapToPixels]): each module is a
/// whole number of device pixels wide, rounded down, and the symbol is
/// centred on a whole device pixel, so module edges fall between pixels and
/// antialiasing leaves no grey edges. What the rounding takes off goes to
/// the margin around the symbol, which has the [lightColor]. This assumes the widget itself starts on a
/// whole device pixel, as it does unless an ancestor places it at a
/// fraction of one. With less than one device pixel per module, or with
/// [snapToPixels] false, the symbol fills the widget exactly instead.
///
/// By default it is drawn as a picture each frame, like a `CustomPainter`,
/// and keeps no bitmap. With [RenderingStrategy.raster], `VectorGraphic`
/// instead keeps a bitmap at the size it is shown (width x height x 4 bytes
/// in device pixels: about 2 MB at 240 logical pixels and a device pixel
/// ratio of 3), which is cheaper to draw again but rarely worth it for a QR
/// Code.
class QrVectorGraphic extends StatefulWidget {
  const QrVectorGraphic(
    this.qr, {
    super.key,
    this.quietZone = 4,
    this.darkColor = const Color(0xFF000000),
    this.lightColor = const Color(0xFFFFFFFF),
    this.width,
    this.height,
    this.semanticsLabel,
    this.strategy = RenderingStrategy.picture,
    this.snapToPixels = true,
  });

  /// The symbol, for example from `QrEncoder.encode`.
  final QrMatrix qr;

  /// Light modules around the symbol; the standard asks for at least 4.
  final int quietZone;

  final Color darkColor;

  /// The background, or null for a transparent one.
  final Color? lightColor;

  final double? width;
  final double? height;
  final String? semanticsLabel;

  /// Whether to draw a picture each frame (the default) or keep a bitmap.
  final RenderingStrategy strategy;

  /// Whether to make each module a whole number of device pixels, for
  /// crisp edges, rather than fill the widget exactly.
  final bool snapToPixels;

  @override
  State<QrVectorGraphic> createState() => _QrVectorGraphicState();
}

class _QrVectorGraphicState extends State<QrVectorGraphic> {
  late QrBytesLoader _loader = _load();

  QrBytesLoader _load() => QrBytesLoader(
    widget.qr,
    quietZone: widget.quietZone,
    darkColor: widget.darkColor,
    lightColor: widget.lightColor,
  );

  @override
  void didUpdateWidget(QrVectorGraphic old) {
    super.didUpdateWidget(old);
    if (!identical(old.qr, widget.qr) ||
        old.quietZone != widget.quietZone ||
        old.darkColor != widget.darkColor ||
        old.lightColor != widget.lightColor) {
      _loader = _load();
    }
  }

  Widget _graphic(double? width, double? height) => createCompatVectorGraphic(
    loader: _loader,
    width: width,
    height: height,
    semanticsLabel: widget.semanticsLabel,
    strategy: widget.strategy,
  );

  @override
  Widget build(BuildContext context) {
    if (!widget.snapToPixels) return _graphic(widget.width, widget.height);

    final modules = widget.qr.size + 2 * widget.quietZone;
    final boxWidth = widget.width ?? widget.height ?? modules.toDouble();
    final boxHeight = widget.height ?? boxWidth;
    final dpr =
        MediaQuery.maybeDevicePixelRatioOf(context) ??
        View.of(context).devicePixelRatio;
    final modulePx = (min(boxWidth, boxHeight) * dpr / modules).floor();
    if (modulePx < 1) return _graphic(widget.width, widget.height);

    final symbolPx = modulePx * modules;
    final left = ((boxWidth * dpr - symbolPx) / 2).floor() / dpr;
    final top = ((boxHeight * dpr - symbolPx) / 2).floor() / dpr;
    final light = widget.lightColor;
    final box = SizedBox(
      width: boxWidth,
      height: boxHeight,
      child: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(left: left, top: top),
          child: _graphic(symbolPx / dpr, symbolPx / dpr),
        ),
      ),
    );
    return light == null ? box : ColoredBox(color: light, child: box);
  }
}
