import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:qr_gen/qr_encoder.dart';
import 'package:vector_graphics/vector_graphics_compat.dart';

import 'encoder.dart';
import 'module_grid.dart';

/// A [BytesLoader] for `VectorGraphic` that draws a [ModuleGrid]: a QR
/// Code, an Aztec code, a Data Matrix.
///
/// The symbol is encoded once, when the loader is created; that takes about
/// a millisecond even for the largest symbols. Two loaders for the same
/// symbol, quiet zone and colours share one cache entry in
/// `package:vector_graphics`.
class BarcodeBytesLoader extends BytesLoader {
  BarcodeBytesLoader(
    ModuleGrid grid, {
    int? quietZone,
    Color darkColor = const Color(0xFF000000),
    Color? lightColor = const Color(0xFFFFFFFF),
  }) : bytes = encodeModuleGrid(
         grid,
         quietZone: quietZone,
         darkColor: darkColor.toARGB32(),
         lightColor: lightColor?.toARGB32(),
       );

  /// The encoded drawing, as [encodeModuleGrid] returns it.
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

/// Draws a two-dimensional barcode with `package:vector_graphics`.
///
/// ```dart
/// BarcodeVectorGraphic(ModuleGrid.aztec(ticketBytes), width: 240)
/// ```
///
/// Give [width] or [height], or both. With one, the other follows from the
/// symbol's proportions; with neither, the widget takes the size of the
/// drawing in modules, which is usually too small.
///
/// The widget takes the size it is given, but by default the symbol inside
/// it is snapped to whole device pixels ([snapToPixels]): each module is a
/// whole number of device pixels wide, rounded down, and the symbol is
/// centred on a whole device pixel, so module edges fall between pixels and
/// antialiasing leaves no grey edges. What the rounding takes off goes to
/// the margin around the symbol, which has the [lightColor]. Wherever an
/// ancestor places the widget, the symbol is moved by up to half a device
/// pixel when it is painted, so that it starts on a whole device pixel of
/// the screen. That needs the widget to be only moved, not scaled or
/// rotated, by its ancestors; a symbol in a layer that is moved without
/// being painted again (as scrolling moves a list item with its own repaint
/// boundary) keeps the position it was painted for. With less than one
/// device pixel per module, or with [snapToPixels] false, the symbol fills
/// the widget exactly instead.
///
/// By default it is drawn as a picture each frame, like a `CustomPainter`,
/// and keeps no bitmap. With [RenderingStrategy.raster], `VectorGraphic`
/// instead keeps a bitmap at the size it is shown (width x height x 4 bytes
/// in device pixels: about 2 MB at 240 logical pixels and a device pixel
/// ratio of 3), which is cheaper to draw again but rarely worth it for a
/// barcode.
class BarcodeVectorGraphic extends StatefulWidget {
  const BarcodeVectorGraphic(
    this.grid, {
    super.key,
    this.quietZone,
    this.darkColor = const Color(0xFF000000),
    this.lightColor = const Color(0xFFFFFFFF),
    this.width,
    this.height,
    this.semanticsLabel,
    this.strategy = RenderingStrategy.picture,
    this.snapToPixels = true,
  });

  /// The symbol, for example from [ModuleGrid.aztec].
  final ModuleGrid grid;

  /// Light modules around the symbol, or null for the grid's own
  /// [ModuleGrid.quietZone].
  final int? quietZone;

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
  State<BarcodeVectorGraphic> createState() => _BarcodeVectorGraphicState();
}

/// Draws a QR Code from `package:qr_gen`: a [BarcodeVectorGraphic] of
/// [ModuleGrid.qr], with a quiet zone of 4 modules unless given another.
///
/// ```dart
/// QrVectorGraphic(QrEncoder.encode('https://example.com/'), width: 200)
/// ```
class QrVectorGraphic extends BarcodeVectorGraphic {
  QrVectorGraphic(
    QrMatrix qr, {
    super.key,
    int super.quietZone = 4,
    super.darkColor,
    super.lightColor,
    super.width,
    super.height,
    super.semanticsLabel,
    super.strategy,
    super.snapToPixels,
  }) : super(ModuleGrid.qr(qr));
}

class _BarcodeVectorGraphicState extends State<BarcodeVectorGraphic> {
  late BarcodeBytesLoader _loader = _load();

  BarcodeBytesLoader _load() => BarcodeBytesLoader(
    widget.grid,
    quietZone: widget.quietZone,
    darkColor: widget.darkColor,
    lightColor: widget.lightColor,
  );

  @override
  void didUpdateWidget(BarcodeVectorGraphic old) {
    super.didUpdateWidget(old);
    if (old.grid != widget.grid ||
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

    final zone = widget.quietZone ?? widget.grid.quietZone;
    final columns = widget.grid.width + 2 * zone;
    final rows = widget.grid.height + 2 * zone;
    final boxWidth =
        widget.width ??
        (widget.height == null
            ? columns.toDouble()
            : widget.height! * columns / rows);
    final boxHeight = widget.height ?? boxWidth * rows / columns;
    final dpr =
        MediaQuery.maybeDevicePixelRatioOf(context) ??
        View.of(context).devicePixelRatio;
    final modulePx = min(
      boxWidth * dpr / columns,
      boxHeight * dpr / rows,
    ).floor();
    if (modulePx < 1) return _graphic(widget.width, widget.height);

    final symbolWidth = modulePx * columns, symbolHeight = modulePx * rows;
    final left = ((boxWidth * dpr - symbolWidth) / 2).floor() / dpr;
    final top = ((boxHeight * dpr - symbolHeight) / 2).floor() / dpr;
    final light = widget.lightColor;
    final box = SizedBox(
      width: boxWidth,
      height: boxHeight,
      child: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(left: left, top: top),
          child: _PixelSnap(
            devicePixelRatio: dpr,
            child: _graphic(symbolWidth / dpr, symbolHeight / dpr),
          ),
        ),
      ),
    );
    return light == null ? box : ColoredBox(color: light, child: box);
  }
}

/// Paints its child moved by up to half a device pixel, so that the child
/// starts on a whole device pixel of the screen.
class _PixelSnap extends SingleChildRenderObjectWidget {
  const _PixelSnap({required this.devicePixelRatio, super.child});

  final double devicePixelRatio;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderPixelSnap(devicePixelRatio);

  @override
  void updateRenderObject(BuildContext context, _RenderPixelSnap renderObject) {
    renderObject.devicePixelRatio = devicePixelRatio;
  }
}

class _RenderPixelSnap extends RenderProxyBox {
  _RenderPixelSnap(this._devicePixelRatio);

  double _devicePixelRatio;
  set devicePixelRatio(double value) {
    if (value == _devicePixelRatio) return;
    _devicePixelRatio = value;
    markNeedsPaint();
  }

  /// How far the child was last painted from where layout put it.
  Offset _shift = Offset.zero;

  @override
  void paint(PaintingContext context, Offset offset) {
    final child = this.child;
    if (child == null) return;
    _shift = _snap();
    context.paintChild(child, offset + _shift);
  }

  /// The move, in logical pixels, from this box's position on the screen
  /// to the nearest whole device pixel; zero if an ancestor scales, rotates
  /// or skews it, since its modules are then no whole number of pixels.
  Offset _snap() {
    // Local to global logical pixels.
    final m = getTransformTo(null).storage;
    const epsilon = 1e-9;
    if ((m[0] - 1).abs() > epsilon ||
        (m[5] - 1).abs() > epsilon ||
        m[1].abs() > epsilon ||
        m[4].abs() > epsilon ||
        m[3].abs() > epsilon ||
        m[7].abs() > epsilon ||
        (m[15] - 1).abs() > epsilon) {
      return Offset.zero;
    }
    final dpr = _devicePixelRatio;
    final x = m[12] * dpr, y = m[13] * dpr;
    return Offset((x.roundToDouble() - x) / dpr, (y.roundToDouble() - y) / dpr);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final child = this.child;
    if (child == null) return false;
    return result.addWithPaintOffset(
      offset: _shift,
      position: position,
      hitTest: (result, transformed) =>
          child.hitTest(result, position: transformed),
    );
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.translateByDouble(_shift.dx, _shift.dy, 0, 1);
  }
}
