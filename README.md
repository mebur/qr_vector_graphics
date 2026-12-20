# qr_vector_graphics

Draws two-dimensional barcodes with
[vector_graphics](https://pub.dev/packages/vector_graphics): QR Codes from
[qr_gen](https://pub.dev/packages/qr_gen), Aztec codes and Data Matrix
symbols from [barcode](https://pub.dev/packages/barcode), and any other grid
of square modules. The module grid goes straight into vector_graphics'
binary format, without building and parsing an SVG first.

```dart
import 'package:qr_vector_graphics/qr_vector_graphics.dart';

QrVectorGraphic(
  QrEncoder.encode('https://example.com/'),
  width: 240,
  semanticsLabel: 'QR code for https://example.com/',
)
```

Other symbols go through a `ModuleGrid` and `BarcodeVectorGraphic`:

```dart
BarcodeVectorGraphic(ModuleGrid.aztec(ticketBytes), width: 240)
BarcodeVectorGraphic(ModuleGrid.dataMatrix(utf8.encode('ABC-123')), width: 120)
BarcodeVectorGraphic(ModuleGrid(width, height, modules), width: 300)
```

A `ModuleGrid` is a width, a height, the modules row after row (non-zero is
dark) and the quiet zone its symbology asks for: 4 modules for
`ModuleGrid.qr`, none for `ModuleGrid.aztec` (its finder is in the centre),
1 for `ModuleGrid.dataMatrix`. `QrVectorGraphic(qr)` is
`BarcodeVectorGraphic(ModuleGrid.qr(qr))`. Grids compare by content, so a
widget given an equal grid in a rebuild does not encode it again.
`ModuleGrid.aztec` takes bytes and, like `package:barcode`, uses at least
33% error correction unless given `minEccPercent`.

`package:barcode`'s Aztec encoder is slow: on an M-series Mac it takes
3 ms for 100 bytes, 13 ms for 300 and 45 ms for 900, compiled ahead of time
or not, and a phone is slower. Drawing the grid afterwards takes under
3 ms. To keep frames from dropping, build the grid in an isolate; a
`ModuleGrid` is plain data and crosses isolates as it is:

```dart
final grid = await Isolate.run(() => ModuleGrid.aztec(ticketBytes));
// then, in build:
BarcodeVectorGraphic(grid, width: 240)
```

The Aztec and Data Matrix encoders are not part of `package:barcode`'s
public API, which only offers drawing operations; this package imports two
of its source files and pins it to 2.2.x. `ModuleGrid.dataMatrix` refuses
data that needs the largest Data Matrix size, 144×144 (from about 1,300
ASCII characters or 650 other bytes): ZXing read every smaller size from
`package:barcode` 2.2.9, but no 144×144 symbol.

Checked with ZXing 3.5.3's decoder, drawn by the widget at device pixel
ratios 1, 2, 2.625 and 3 and 240 logical pixels: Aztec codes of 1 to
1,500 bytes, compact and full, at 23% and 33% error correction, and Data
Matrix symbols of 1 to 600 bytes, all decoded back to their data. The one
exception was a 120×120 Data Matrix at ratio 1, where 240 pixels leave a
single pixel per module. Before the widget snapped to its position on the
screen, padding that put it half a device pixel off the pixel grid turned
every module edge grey, and ZXing no longer found Aztec codes of 67
modules or more; snapped, the same symbols have no grey pixels and all
decode.

The widgets take a quiet zone (by default the grid's own), a dark colour
and a light colour; with `lightColor: null` the background is transparent.
Give a width or a height, or both; with one, the other follows from the
symbol's proportions. It draws the symbol as a picture each
frame and keeps no bitmap; `strategy: RenderingStrategy.raster` keeps one
at the size shown instead (see [Memory](#memory)).

The symbol is crisp: each module is a whole number of device pixels,
rounded down from the size you give, and the symbol is centred on a whole
device pixel inside the widget, so every module edge falls between two
pixels and nothing is left for antialiasing to blur. The widget keeps the
size you give it; what the rounding takes off becomes a margin in the light
colour. At 240 logical pixels, a version 21 symbol scaled to fit exactly
would leave 11–33% of its pixels grey (device pixel ratio 3 to 1), and a
version 40 symbol 20–58%; snapped, none are. Pass `snapToPixels: false` to
fill the widget exactly instead, which also happens when there is less than
one device pixel per module. Wherever an ancestor places the widget, for
example centred in a box of odd size or behind padding of 20 logical pixels
at a device pixel ratio of 2.625 (52.5 device pixels), the symbol is moved
by up to half a device pixel when it is painted, so that it starts on a
whole device pixel of the screen. That needs the widget to be only moved,
not scaled or rotated, by its ancestors. A symbol in a layer that the
compositor moves without painting it again, as scrolling moves a list item
with its own repaint boundary, keeps the position it was painted for.

To use your own `VectorGraphic`, pass it a `BarcodeBytesLoader` (it then
fills the size you give it exactly, with no pixel snapping):

```dart
VectorGraphic(loader: BarcodeBytesLoader(ModuleGrid.qr(qr)), width: 240)
```

`VectorGraphic`'s own constructor always uses the raster strategy;
`createCompatVectorGraphic` from `package:vector_graphics/vector_graphics_compat.dart`
takes a `strategy`.

The encoder alone is pure Dart and never imports Flutter, so it also runs in
isolates, on servers and in build tools. It returns the bytes of a `.vec`
drawing:

```dart
import 'package:qr_vector_graphics/qr_vector_graphics_encoder.dart';

final Uint8List bytes = encodeQrVectorGraphics(qr, darkColor: 0xFF000000);
final Uint8List aztec = encodeModuleGrid(ModuleGrid.aztec(ticketBytes));
```

## Why not go through SVG?

qr_gen can write an SVG, and `vector_graphics_compiler` can compile any SVG
to the same format; flutter_svg's `SvgStringLoader` does that at runtime.
For a QR Code, encoding the grid directly gives about half the size and is
faster:

| Data | Symbol | qr_gen SVG | Compiled from SVG | Direct |
|---|---|---|---|---|
| 20 characters | version 2, 25×25 | 2.5 KB | 6.2 KB, 0.5 ms | 1.9 KB, 0.1 ms |
| 900 characters | version 21, 101×101 | 36 KB | 94 KB, 4.2 ms | 44 KB, 1.0 ms |
| 2,900 characters | version 40, 177×177 | 115 KB | 287 KB, 15.8 ms | 141 KB, 3.4 ms |

(Low error correction; times from `flutter test` on an M-series Mac, after
warm-up.)

How the drawing is built:

* One unit per module. Each connected dark area is one outline that keeps
  only the points where it turns; a hole in an area is an outline of its
  own, running the other way, so either fill rule leaves it light. Modules
  that touch only at a corner stay separate outlines. Neighbouring shapes
  share no corners, which makes the path 11–19% smaller than covering the
  same modules with rectangles (one per horizontal run, grown downwards
  over identical runs), and about as fast to build.
* Coordinates are whole numbers below 2048, which half-precision floats
  store exactly, at half the size of the single precision an SVG gets.
* All outlines are one path, and there are no edges between neighbouring
  dark modules. Drawn as separate shapes, neighbouring modules show faint
  light seams at fractional scales, where the antialiased edges of both
  meet.

If you compile `vector_graphics_compiler`'s `encodeSvg` into an app
yourself, turn off its three optimizers (`enableMaskingOptimizer`,
`enableClippingOptimizer`, `enableOverdrawOptimizer`): they need a native
PathOps library that only the build-time tool has, and throw "PathOps
library was not initialized" without it.

## Compared with qr_gen's QrImageView

Both widgets snap modules to whole device pixels the same way. Given the
same `QrMatrix` and shown at 240 logical pixels on a screen with 3 device
pixels per logical pixel, they draw identical pixels (0 of 518,400 differ
for each symbol below), and both show the symbol on the first frame. They
differ in when they do the work (`tool/widget_compare_test.dart`; medians
from `flutter test`, a debug VM with a software renderer, so compare the
two rather than read them as device times):

| Symbol | Build + first paint, QrVectorGraphic | Build + first paint, QrImageView | Repaint, QrVectorGraphic | Repaint, QrImageView |
|---|---|---|---|---|
| version 2 | 2.8 ms | 1.7 ms | 0.67 ms | 0.67 ms |
| version 21 | 4.9 ms | 2.1 ms | 0.54 ms | 1.31 ms |
| version 40 | 11.8 ms | 3.8 ms | 0.42 ms | 2.87 ms |

* A new `QrVectorGraphic` encodes the matrix and vector_graphics decodes
  the bytes into a picture, so building costs more.
* A repaint draws that picture again, the same cost at any size, while
  `QrImageView` builds its path again on every repaint. This matters when
  something above the symbol repaints often, such as an animation without
  a repaint boundary.
* Neither keeps a bitmap (see [Memory](#memory)). `QrVectorGraphic` also
  keeps the encoded bytes and the decoded picture.
* The times cover the Dart side of painting only; drawing the path on the
  GPU is not measured here, and the two paths are about the same size.
* `QrImageView` offers more: module shapes other than squares, eye styles,
  an embedded image and an error builder. `QrVectorGraphic` draws square
  modules, with colours, a quiet zone and a rendering strategy.

## Compared with barcode_widget for Aztec codes

[barcode_widget](https://pub.dev/packages/barcode_widget) 2.0.5 draws
`package:barcode` symbols too, so for the same data both widgets show the
same Aztec code; they differ in how and when they draw it
(`tool/aztec_compare_test.dart`; random data at 240 logical pixels behind
20 logical pixels of padding; medians from `flutter test`, a debug VM with
a software renderer, so compare the two rather than read them as device
times):

| Data, pixel ratio | Widget | Grey pixels | New symbol | Repaint | ZXing 3.5.3 |
|---|---|---|---|---|---|
| 300 bytes, 3 | BarcodeVectorGraphic | 0 | 13 ms (3.1 ms with the grid built elsewhere) | 0.54 ms | decodes |
| | BarcodeWidget | 56,798 | 12 ms | 11.1 ms | decodes |
| 900 bytes, 3 | BarcodeVectorGraphic | 0 | 48 ms (5.2 ms with the grid built elsewhere) | 0.51 ms | decodes |
| | BarcodeWidget | 95,086 | 45 ms | 45.2 ms | not found |
| 300 bytes, 2.625 | BarcodeVectorGraphic | 0 | 16 ms (3.5 ms) | 0.68 ms | decodes |
| | BarcodeWidget | 49,719 | 13 ms | 12.3 ms | decodes |
| 900 bytes, 2.625 | BarcodeVectorGraphic | 0 | 41 ms (5.5 ms) | 0.62 ms | decodes |
| | BarcodeWidget | 83,884 | 38 ms | 37.3 ms | not found |

* `BarcodeWidget` encodes the symbol in `paint`, so every repaint costs as
  much as a new symbol: anything that repaints it, such as an animation in
  the same layer, runs the Aztec encoder again. `BarcodeVectorGraphic`
  draws its picture again.
* Encoding dominates a new symbol for both. Only `BarcodeVectorGraphic`
  takes a grid built in an isolate, leaving 3–6 ms on the UI thread.
* `BarcodeWidget` draws rectangles at the fractional module size that
  fits its box (6.6 device pixels for 900 bytes at a ratio of 3), so
  modules are alternately 6 and 7 pixels wide; it turns antialiasing off,
  but in `flutter test` its edges still came out grey. Whether a phone's
  renderer honours that was not checked.
* ZXing read the screen images directly, a stricter test than a camera
  pointed at a phone, but it could not find either 900-byte symbol from
  `BarcodeWidget`.

## Memory

Peak memory of one encode, in a compiled process, beyond one that only
builds the QR matrix (`tool/peak_rss.dart`; median of 7 runs, which agree
within 0.1 MB):

| Symbol | Direct | Compiled from qr_gen's SVG |
|---|---|---|
| version 2, 25×25 | +0.1 MB | +0.8 MB |
| version 21, 101×101 | +1.6 MB | +4.9 MB |
| version 40, 177×177 | +5.1 MB | +17.9 MB |

Much of both comes from vector_graphics_codec, which collects the output in
a growable `List<int>`: a smaller output also needs less memory while it
is written.

While shown at 240 logical pixels with a device pixel ratio of 3, for
every symbol size (`tool/display_memory_test.dart`, which follows
`ui.Image` and `ui.Picture` through their `onCreate` and `onDispose`
hooks):

| Widget | Bitmaps kept | Pictures kept |
|---|---|---|
| `QrVectorGraphic` (picture, the default) | none | 2 |
| `QrVectorGraphic`, `RenderingStrategy.raster` | 2,025 KB | 3 |
| flutter_svg `SvgPicture.string` of qr_gen's SVG | none | 2 |
| qr_gen's `QrImageView` | none | 1 |

The raster bitmap is width × height × 4 bytes in device pixels, whatever
the symbol: more than everything else together, which is why the picture
strategy is the default. One of the pictures is the frame's own; the
other holds the decoded drawing, whose path data `ui.Picture` does not
report.

## Tests

`test/encoder_test.dart` decodes the output with vector_graphics_codec and
checks that the winding number is 1 at every dark module and 0 everywhere
else: for every QR Code version, error correction level and three masks;
for random square and rectangular grids from empty to full; for Aztec
codes from 1 to 1,500 bytes, compact and full, after checking each one's
bullseye and orientation marks; for Data Matrix symbols, after checking
their finder edges; and for holes and modules that touch only at a corner.
`test/widget_test.dart` draws the widget with both rendering strategies and
checks every module's pixels; that at fractional sizes and device pixel
ratios every pixel is exactly dark or light, with each module a whole
number of device pixels and the symbol centred, for QR, Aztec and
rectangular grids given a width, a height or both, and on whole device
pixels of the screen when the widget is placed at a fraction of one (but
not when it is scaled); and that, unsnapped,
there are no seams at a fractional scale.

No Dart package decodes Aztec codes or Data Matrix symbols, so the tests
check their structure, and pin four small symbols, module by module, that
ZXing 3.5.3 decoded back to their data. Scanning larger symbols drawn by the
widget was checked once with ZXing, outside the test suite (see above).

```sh
flutter test
```
