## 0.1.0

* `ModuleGrid`: a grid of square modules, from a qr_gen `QrMatrix`
  (`ModuleGrid.qr`), an Aztec code or a Data Matrix encoded with
  `package:barcode` (`ModuleGrid.aztec`, `ModuleGrid.dataMatrix`), or any
  modules of your own. Data Matrix stops at 132×132: `package:barcode`
  encodes 144×144 symbols wrongly.
* `encodeModuleGrid` encodes a `ModuleGrid` in the binary format of
  vector_graphics, with no SVG in between; `encodeQrVectorGraphics` does
  the same for a `QrMatrix`. Each dark area is drawn
  as its outline. Pure Dart, also
  available alone as `package:qr_vector_graphics/qr_vector_graphics_encoder.dart`.
* `BarcodeVectorGraphic`, a widget for any `ModuleGrid`, `QrVectorGraphic`
  for a `QrMatrix`, and `BarcodeBytesLoader`, a `BytesLoader` for
  `VectorGraphic`. The widget draws a picture each frame by default and
  keeps no bitmap; `strategy: RenderingStrategy.raster` keeps one.
  Modules are snapped to whole device pixels for crisp edges, with the rest
  of the widget's size as a margin in the light colour, and the symbol is
  painted on whole device pixels of the screen wherever it is placed; `snapToPixels:
  false` fills the widget exactly.
