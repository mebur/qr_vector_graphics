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
at the size shown instead (see [Memory](#memory)). To use your own
`VectorGraphic`, pass it a `QrBytesLoader`:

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
| 20 characters | version 2, 25×25 | 2.5 KB | 6.3 KB, 0.4 ms | 2.6 KB, 0.3 ms |
| 900 characters | version 21, 101×101 | 37 KB | 96 KB, 3.7 ms | 52 KB, 1.2 ms |
| 2,900 characters | version 40, 177×177 | 118 KB | 293 KB, 14.6 ms | 162 KB, 4.1 ms |

(Low error correction; times from `flutter test` on an M-series Mac, after
warm-up.)

How the drawing is built:

* One unit per module. Each horizontal run of dark modules is a rectangle,
  and a rectangle grows downwards while the next row has a run with the
  same start and length, so solid areas such as the finder patterns take
  few rectangles.
* Coordinates are whole numbers below 2048, which half-precision floats
  store exactly, at half the size of the single precision an SVG gets.
* All dark modules are one path. Drawn as separate shapes, neighbouring
  rectangles show faint light seams at fractional scales, where the
  antialiased edges of both meet; as one path they do not.

If you compile `vector_graphics_compiler`'s `encodeSvg` into an app
yourself, turn off its three optimizers (`enableMaskingOptimizer`,
`enableClippingOptimizer`, `enableOverdrawOptimizer`): they need a native
PathOps library that only the build-time tool has, and throw "PathOps
library was not initialized" without it.

## Memory

Peak memory of one encode, in a compiled process, beyond one that only
builds the QR matrix (`tool/peak_rss.dart`; median of 7 runs, which agree
within 0.1 MB):

| Symbol | Direct | Compiled from qr_gen's SVG |
|---|---|---|
| version 2, 25×25 | +0.1 MB | +0.8 MB |
| version 21, 101×101 | +1.6 MB | +4.8 MB |
| version 40, 177×177 | +6.2 MB | +17.9 MB |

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
checks that it covers exactly the dark modules, each once, for every
version, error correction level and three masks, and for random grids from
empty to full. `test/widget_test.dart` draws the widget and checks every
module's pixels, and that there are no seams at a fractional scale.

```sh
flutter test
```
