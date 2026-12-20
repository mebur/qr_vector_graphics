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
* `MaxiCode`, a MaxiCode symbol of hexagonal modules, with an encoder
  for modes 4 and 5 (`MaxiCode.encode`) and for the structured carrier
  messages of modes 2 and 3 (`MaxiCode.structuredCarrier`) and for reader
  initialisation (mode 6), in the fewest codewords (shifts, latches,
  locks into code sets C to E, 2SHIFTA and 3SHIFTA, numeric compaction
  of nine-digit runs), with an optional ECI (`eci: 26` for
  UTF-8; `MaxiCode.encodeText` writes a `String` in ISO 8859-1, or in
  whichever character set an ECI names takes the fewest codewords: ISO
  8859-2 to -16, Windows-1250 to -1256, Shift JIS, Big5, GB2312, EUC-KR,
  UTF-16 or UTF-8) and structured append, with `MaxiCode.encodeSequence` splitting
  data over up to 8 symbols; `encodeMaxiCode` draws it as
  hexagon outlines and a bullseye, and `MaxiCodeVectorGraphic`, which
  snaps the hexagons' vertical sides to device pixels, and
  `MaxiCodeBytesLoader` show it.
* `BarcodeVectorGraphic`, a widget for any `ModuleGrid`, `QrVectorGraphic`
  for a `QrMatrix`, and `BarcodeBytesLoader`, a `BytesLoader` for
  `VectorGraphic`. The widget draws a picture each frame by default and
  keeps no bitmap; `strategy: RenderingStrategy.raster` keeps one.
  Modules are snapped to whole device pixels for crisp edges, with the rest
  of the widget's size as a margin in the light colour, and the symbol is
  painted on whole device pixels of the screen wherever it is placed; `snapToPixels:
  false` fills the widget exactly.
