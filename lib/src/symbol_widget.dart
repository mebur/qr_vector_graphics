import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:vector_graphics/vector_graphics_compat.dart';

import 'pixel_snap.dart';

/// A [BytesLoader] for `VectorGraphic` that hands over a drawing already
/// encoded in vector_graphics' binary format, for example by
/// `encodeModuleGrid` or `encodeFilledPath`.
///
/// Two loaders with the same bytes share one cache entry in
/// `package:vector_graphics`.
class SymbolBytesLoader extends BytesLoader {
  SymbolBytesLoader(this.bytes);

  /// The encoded drawing.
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

/// The base of the widgets that draw a symbol with `package:vector_graphics`
/// and snap its modules to device pixels: `BarcodeVectorGraphic` here, and
/// add-ons such as `MaxiCodeVectorGraphic`.
///
/// A subclass says how big its drawing is in modules ([drawingSize]),
/// where its modules start ([moduleOrigin]), how it is encoded ([encode])
/// and when that changes ([symbolChanged]); this class sizes, snaps and
/// shows it.
///
/// Give [width] or [height], or both. With one, the other follows from the
/// drawing's proportions; with neither, the widget takes the size of the
/// drawing in modules, which is usually too small.
///
/// With [snapToPixels], each module is a whole number of device pixels
/// wide, rounded down, and the modules start on a whole device pixel of
/// the screen; what the rounding takes off goes to the margin, which has
/// the [lightColor]. That needs the widget to be only moved, not scaled or
/// rotated, by its ancestors. Below [minSnappedModulePixels] device pixels
/// a module, or with [snapToPixels] false, the drawing fills the widget
/// exactly instead.
///
/// By default the drawing is a picture drawn each frame and no bitmap is
/// kept; [RenderingStrategy.raster] keeps a bitmap at the size shown.
abstract class SymbolVectorGraphic extends StatefulWidget {
  const SymbolVectorGraphic({
    super.key,
    this.darkColor = const Color(0xFF000000),
    this.lightColor = const Color(0xFFFFFFFF),
    this.width,
    this.height,
    this.semanticsLabel,
    this.strategy = RenderingStrategy.picture,
    this.snapToPixels = true,
  });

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

  /// The size of the drawing [encode] returns, in modules, quiet zone
  /// included.
  Size get drawingSize;

  /// How far from the drawing's top left corner, in modules, the modules
  /// start: the quiet zone. The widget puts this point on a whole device
  /// pixel.
  double get moduleOrigin;

  /// The fewest device pixels a module is snapped to.
  int get minSnappedModulePixels => 1;

  /// Encodes the drawing, with [darkColor] and [lightColor].
  Uint8List encode();

  /// Whether the drawing differs from [old]'s, apart from the colours,
  /// which this class compares.
  bool symbolChanged(covariant SymbolVectorGraphic old);

  @override
  State<SymbolVectorGraphic> createState() => _SymbolVectorGraphicState();
}

class _SymbolVectorGraphicState extends State<SymbolVectorGraphic> {
  late SymbolBytesLoader _loader = SymbolBytesLoader(widget.encode());

  @override
  void didUpdateWidget(SymbolVectorGraphic old) {
    super.didUpdateWidget(old);
    if (old.runtimeType != widget.runtimeType ||
        widget.symbolChanged(old) ||
        old.darkColor != widget.darkColor ||
        old.lightColor != widget.lightColor) {
      _loader = SymbolBytesLoader(widget.encode());
    }
  }

  Widget _graphic(double width, double height) => createCompatVectorGraphic(
    loader: _loader,
    width: width,
    height: height,
    semanticsLabel: widget.semanticsLabel,
    strategy: widget.strategy,
  );

  @override
  Widget build(BuildContext context) {
    final drawing = widget.drawingSize;
    final columns = drawing.width, rows = drawing.height;
    final width =
        widget.width ??
        (widget.height == null ? columns : widget.height! * columns / rows);
    final height = widget.height ?? width * rows / columns;
    if (!widget.snapToPixels) return _graphic(width, height);

    final dpr =
        MediaQuery.maybeDevicePixelRatioOf(context) ??
        View.of(context).devicePixelRatio;
    final modulePx = min(width * dpr / columns, height * dpr / rows).floor();
    if (modulePx < max(1, widget.minSnappedModulePixels)) {
      return _graphic(width, height);
    }

    // In device pixels. Place the drawing so that the point where its
    // modules start falls on a whole pixel.
    final origin = widget.moduleOrigin * modulePx;
    final symbolWidth = modulePx * columns, symbolHeight = modulePx * rows;
    final left = ((width * dpr - symbolWidth) / 2 + origin).floor() - origin;
    final top = ((height * dpr - symbolHeight) / 2 + origin).floor() - origin;
    // With a fractional quiet zone and no room to spare, the whole pixel
    // can fall just outside the box.
    if (left < 0 || top < 0) return _graphic(width, height);
    final box = SizedBox(
      width: width,
      height: height,
      child: Align(
        alignment: Alignment.topLeft,
        child: Padding(
          padding: EdgeInsets.only(left: left / dpr, top: top / dpr),
          child: PixelSnap(
            devicePixelRatio: dpr,
            child: _graphic(symbolWidth / dpr, symbolHeight / dpr),
          ),
        ),
      ),
    );
    final light = widget.lightColor;
    return light == null ? box : ColoredBox(color: light, child: box);
  }
}
