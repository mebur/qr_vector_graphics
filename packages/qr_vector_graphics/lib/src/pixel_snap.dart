import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Paints its child moved by up to half a device pixel, so that the child
/// starts on a whole device pixel of the screen, unless an ancestor
/// scales, rotates or skews it. `BarcodeVectorGraphic` uses it, and so
/// does `qr_vector_graphics_maxicode`; lay the child out so that what
/// should be crisp falls on whole device pixels from its top left.
class PixelSnap extends SingleChildRenderObjectWidget {
  const PixelSnap({super.key, required this.devicePixelRatio, super.child});

  final double devicePixelRatio;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      RenderPixelSnap(devicePixelRatio);

  @override
  void updateRenderObject(BuildContext context, RenderPixelSnap renderObject) {
    renderObject.devicePixelRatio = devicePixelRatio;
  }
}

/// The render object of [PixelSnap].
class RenderPixelSnap extends RenderProxyBox {
  RenderPixelSnap(this._devicePixelRatio);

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
