## 0.1.1

* A shorter package description (under 180 characters), as pub.dev
  asks.

## 0.1.0

* `ModuleGrid`: a grid of square modules, from a qr_gen `QrMatrix`
  (`ModuleGrid.qr`), an Aztec code, a Data Matrix or a PDF417
  symbol encoded with `package:barcode` (`ModuleGrid.aztec`,
  `ModuleGrid.dataMatrix`, `ModuleGrid.pdf417`), or any
  modules of your own. Data Matrix stops at 132×132: `package:barcode`
  encodes 144×144 symbols wrongly. `ModuleGrid.pdf417` repeats each PDF417
  row `rowHeight` times and corrects the left row indicators
  `package:barcode` writes wrongly.
* `encodeModuleGrid` encodes a `ModuleGrid` in the binary format of
  vector_graphics, with no SVG in between; `encodeQrVectorGraphics` does
  the same for a `QrMatrix`. Each dark area is drawn
  as its outline. Pure Dart, also
  available alone as `package:qr_vector_graphics/qr_vector_graphics_encoder.dart`.
* For add-ons such as `qr_vector_graphics_maxicode`, which draw symbols
  of their own: `encodeFilledPath`, which encodes a background and one
  filled path (what `encodeModuleGrid` writes once it has the outline),
  and `checkArgbColor`; `SymbolVectorGraphic`, the widget base that sizes
  and shows a drawing and snaps its modules to device pixels (a subclass
  gives the drawing's size in modules, where its modules start and how it
  is encoded), which `BarcodeVectorGraphic` extends;
  `SymbolBytesLoader`, which `BarcodeBytesLoader` extends; and
  `PixelSnap`, which moves a child by up to half a device pixel onto whole
  pixels.
* `BarcodeVectorGraphic`, a widget for any `ModuleGrid`, `QrVectorGraphic`
  for a `QrMatrix`, and `BarcodeBytesLoader`, a `BytesLoader` for
  `VectorGraphic`. The widget draws a picture each frame by default and
  keeps no bitmap; `strategy: RenderingStrategy.raster` keeps one.
  Modules are snapped to whole device pixels for crisp edges, with the rest
  of the widget's size as a margin in the light colour, and the symbol is
  painted on whole device pixels of the screen wherever it is placed; `snapToPixels:
  false` fills the widget exactly.
