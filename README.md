# qr_vector_graphics

Draws QR Codes from [qr_gen](https://pub.dev/packages/qr_gen) with
[vector_graphics](https://pub.dev/packages/vector_graphics). The module grid
goes straight into vector_graphics' binary format, without building and
parsing an SVG first.

```dart
import 'package:qr_vector_graphics/qr_vector_graphics.dart';

QrVectorGraphic(
  QrEncoder.encode('https://example.com/'),
  width: 240,
  semanticsLabel: 'QR code for https://example.com/',
)
```

`QrVectorGraphic` takes a quiet zone (default 4 modules, the minimum the
standard asks for), a dark colour and a light colour; with `lightColor:
null` the background is transparent. It draws the symbol as a picture each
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
one device pixel per module. Snapping assumes the widget starts on a whole
device pixel, as it does unless an ancestor places it at a fraction of one.

To use your own
`VectorGraphic`, pass it a `QrBytesLoader` (it then fills the size you
give it exactly, with no pixel snapping):

```dart
VectorGraphic(loader: QrBytesLoader(qr), width: 240)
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
else, for every version, error correction level and three masks, for
random grids from empty to full, and for holes and modules that touch only
at a corner. `test/widget_test.dart` draws the widget with both rendering
strategies and checks every module's pixels; that at fractional sizes and
device pixel ratios every pixel is exactly dark or light, with each module a
whole number of device pixels and the symbol centred; and that, unsnapped,
there are no seams at a fractional scale.

```sh
flutter test
```
