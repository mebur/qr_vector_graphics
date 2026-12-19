## 0.1.0

* `encodeQrVectorGraphics` encodes a `QrMatrix` from qr_gen in the binary
  format of vector_graphics, with no SVG in between. Each dark area is drawn
  as its outline. Pure Dart, also
  available alone as `package:qr_vector_graphics/qr_vector_graphics_encoder.dart`.
* `QrVectorGraphic`, a widget, and `QrBytesLoader`, a `BytesLoader` for
  `VectorGraphic`. The widget draws a picture each frame by default and
  keeps no bitmap; `strategy: RenderingStrategy.raster` keeps one.
  Modules are snapped to whole device pixels for crisp edges, with the rest
  of the widget's size as a margin in the light colour; `snapToPixels:
  false` fills the widget exactly.
