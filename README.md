# qr_vector_graphics

Draws two-dimensional barcodes with
[vector_graphics](https://pub.dev/packages/vector_graphics): QR Codes from
[qr_gen](https://pub.dev/packages/qr_gen), Aztec codes, Data Matrix and
PDF417 symbols from [barcode](https://pub.dev/packages/barcode), any other
grid of square modules, and MaxiCode symbols, with hexagonal modules,
from its own encoder. The module grid goes straight into vector_graphics'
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
BarcodeVectorGraphic(ModuleGrid.pdf417(ticketBytes), width: 400)
BarcodeVectorGraphic(ModuleGrid(width, height, modules), width: 300)
```

A `ModuleGrid` is a width, a height, the modules row after row (non-zero is
dark) and the quiet zone its symbology asks for: 4 modules for
`ModuleGrid.qr`, none for `ModuleGrid.aztec` (its finder is in the centre),
1 for `ModuleGrid.dataMatrix`, 2 for `ModuleGrid.pdf417`. `QrVectorGraphic(qr)` is
`BarcodeVectorGraphic(ModuleGrid.qr(qr))`. Grids compare by content, so a
widget given an equal grid in a rebuild does not encode it again.
`ModuleGrid.aztec` takes bytes and, like `package:barcode`, uses at least
33% error correction unless given `minEccPercent`.

PDF417 rows are taller than its modules are wide, so `ModuleGrid.pdf417`
repeats each row `rowHeight` times (3 by default, the least the standard
allows); the outlines cover the repeated rows at once, so the drawing does
not grow. Its error correction level defaults to `package:barcode`'s 2;
ISO/IEC 15438 recommends at least 3 above 40 data codewords, 4 above 160
and 5 above 320. PDF417 symbols are wide (375 modules for 900 bytes), so
give them room: at 240 logical pixels and a device pixel ratio of 3, a
375-module symbol gets 1.9 device pixels a module, which snapping rounds
down to 1, drawing it 375 of the 720 pixels wide. It still decoded, but a
scanner's camera will do better with more.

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

The Aztec, Data Matrix and PDF417 encoders are not part of
`package:barcode`'s public API, which only offers drawing operations; this
package imports their source files and pins it to 2.2.x. `ModuleGrid.dataMatrix` refuses
data that needs the largest Data Matrix size, 144×144 (from about 1,300
ASCII characters or 650 other bytes): ZXing read every smaller size from
`package:barcode` 2.2.9, but no 144×144 symbol. `package:barcode` 2.2.9
also writes a wrong left row indicator into every third PDF417 row, as
`(rows - 3) ~/ 3` where the standard (and its own right row indicators)
say `(rows - 1) ~/ 3`: unless the row count is a multiple of 3, the two
disagree and ZXing fails the error correction check. `ModuleGrid.pdf417`
writes the right codeword over it; with that, PDF417 symbols of 3 to 60
rows, of text and binary data, at error correction levels 2 to 5 and row
heights 3 and 4, all decoded.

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

## MaxiCode

MaxiCode (ISO/IEC 16023) has 33 rows of hexagonal modules around a
bullseye, so it is not a `ModuleGrid`; it has its own symbol, encoder and
widget:

```dart
MaxiCodeVectorGraphic(MaxiCode.encode(utf8.encode('UL 2026-12-20 #42')), width: 240)
```

`MaxiCode.encode` writes mode 4 (standard error correction, up to 93
codewords: 93 upper-case letters and common punctuation, 138 digits, 92
lower-case letters, 91 accented letters or other bytes from one of code
sets C to E, 46 bytes that each need a set of their own) or `mode: 5` (enhanced error correction, up to 77
codewords, 113 digits), or `mode: 6`, reader initialisation: laid out like
mode 4, it tells a scanner that the data is for the scanner itself, to
configure it, and not for the application behind it.

The encoder finds the fewest codewords for the data: it writes each
character in the code set the decoder is in, shifts to another set for
one character, takes two or three set A characters from set B with
2SHIFTA or 3SHIFTA, latches between sets A and B, and locks into set C,
D or E for a run of characters from it; each run of nine digits can take
six codewords (numeric compaction). On 300 random mixes of every set, it
never needed more codewords than zint, needed fewer for 9, and drew the
same symbol as zint for 173; zxing-cpp decoded all 300, and ZXing 3.5.3
40 more without an ECI.

 Decoders read the bytes as ISO 8859-1 unless an
ECI (Extended Channel Interpretation) says otherwise: `eci: 26` marks them
as UTF-8, and `structuredCarrier` takes one for its message.
`MaxiCode.encodeText` takes a `String` and picks the most compact
character set that holds it: ISO 8859-1 with no ECI; else Windows-1252
with ECI 23, which adds € – — ‘ ’ “ ” • … ™ Š š Ž ž Œ œ Ÿ and a few more in
one byte each; else Windows-1250 with ECI 21, for Central European text
such as Polish, Czech and Hungarian (Ł ą ę ő ű č ř ů); else Windows-1251
with ECI 22, for Cyrillic text such as Russian, Ukrainian, Bulgarian and
Serbian; else UTF-8 with ECI 26. `encodeTextSequence` does the same
over several symbols, and `maxiCodeTextBytes` gives the bytes and ECI for
a structured carrier message:

```dart
MaxiCode.encode(utf8.encode('Malmö–Köpenhamn'), eci: 26)
MaxiCode.encodeText('Malmö–Köpenhamn') // Windows-1252, ECI 23
MaxiCode.encodeText('Łódź – Kraków €') // Windows-1250, ECI 21
MaxiCode.encodeText('Привет – «мир» €') // Windows-1251, ECI 22
```

Data too long for one symbol can go in a structured append sequence of 2
to 8 symbols that readers join back together. `MaxiCode.encodeSequence`
splits it, filling each symbol, and returns a single symbol when the data
fits in one; `structuredAppend: (index: 2, count: 3)` marks a symbol by
hand, in any mode. The marker takes two codewords per symbol. An ECI goes
in every symbol, so each reads right on its own, and with `eci: 26` no
UTF-8 character is split between two symbols:

```dart
final symbols = MaxiCode.encodeSequence(utf8.encode(longText), eci: 26);
```
`MaxiCode.structuredCarrier` writes modes 2 and 3, the structured carrier
messages parcel carriers use: a postcode, an ISO 3166 country code and a
service class in the primary message, and up to 84 codewords in the
secondary one. A postcode of 1 to 9 digits gives mode 2, leading zeros
kept; anything else of up to 6 characters of code set A (upper case,
digits, space and some punctuation) gives mode 3, padded with spaces:

```dart
MaxiCode.structuredCarrier(
  postcode: '152382802',
  countryCode: 840,
  serviceClass: 1,
  message: utf8.encode('[)>\u001e01\u001d96 ...'),
)
```

Decoders put the postcode, country code and service class, each followed
by a group separator (0x1D), in front of the message, or after the year if
the message starts with the ANSI MH10.8.3 header (`[)>`, RS, `01`, GS and
a two-digit year) as UPS labels do. `MaxiCode(modules)` takes symbols encoded elsewhere, 33 rows of
30 modules. `package:barcode` has no MaxiCode encoder, so neither has
barcode_widget, and there is nothing of theirs to compare with.

`encodeMaxiCode` draws the dark hexagons as the outlines of the dark areas,
like the square modules, so neighbouring hexagons have no edge between
them, and the bullseye as three rings. Sizes follow zint: hexagons 1
module wide and 2/√3 high, with their points up, rows ¾ of that apart, odd
rows shifted half a module right; the bullseye is 9 modules across, a
light centre of 2/√3 and five rings of equal width outside it; the quiet
zone is 1 module. A symbol is 32 × 30.87 modules with its quiet zone.
Hexagons have slanted sides, so the widget does not snap them to device
pixels: their edges are antialiased at any size.

The placement of the 864 data bits and the five character sets come from
ZXing 3.5.3's MaxiCode decoder (Apache License 2.0), so the encoder writes
what that decoder reads. ZXing's MaxiCode reader, which takes the image to
hold the symbol alone (`PURE_BARCODE`), decoded every symbol back to its
data: 48 encoded symbols in modes 4 and 5, from empty to full and covering
every byte from 0 to 255; 32 in modes 2 and 3, with postcodes from `0` and
`00123` to `999999999`, `B1050`, `EC1A1B` and a single space, a full
secondary message and a UPS-style one with the header; and 15 with
numeric compaction, from nine zeros to 138 digits, after lower case and
shifted bytes, and in a structured carrier message; and 24 drawn by the widget, 120 and 240 logical
pixels wide at device pixel ratios 1, 2, 2.625 and 3, placed at a
fractional offset. No real scanner was tried.

zxing-cpp's own encoder, which draws MaxiCode with zint, wrote the same
symbols as `MaxiCode.encode`, module for module, for plain text, mixed
case with a latch and a shift, numeric compaction, 93 characters and ECI
899, and for "Łódź – Kraków €" from `encodeText`, in Windows-1250 with
ECI 21. For "Malmö–Köpenhamn" zint also chose Windows-1250, which comes
first in its search; `encodeText` chooses Windows-1252 (ECI 23), so that
Western European text keeps one ECI. Both take the same codewords and
read the same. It ignores reader
initialisation for MaxiCode, so mode 6 was checked by reading:
zxing-cpp read mode 6 symbols (short, full, with ECI 26, with structured
append, and a sequence of three) back to their data and reported them as
reader initialisation; ZXing 3.5.3 rejects mode 6.

Structured append was checked the same way. zxing-cpp recognised the
marker in 16 symbols (every place in sequences of 2, 3 and 8, mode 5,
with an ECI and in a structured carrier message) and decoded each to its
own text; the symbols of three sequences from `encodeSequence` (400
characters of text in 6, 300 bytes of UTF-8 in 6, 400 digits in mode 5 in
4) joined back into their data, and each UTF-8 symbol read as whole
characters alone. Its Python binding does not report the index and
count, so those were read from ZXing 3.5.3, which takes the marker for
two characters: for every symbol where those are not control codewords in
ZXing's table (4 of 8 and 8 of 8 are), they are PAD and
`(index - 1) << 3 | (count - 1)`, the layout zint writes and zxing-cpp
reads.

Text from `encodeText` decoded in zxing-cpp to the same text, with the
ECI it chose: Latin-1 with none, Windows-1252 with ECI 23 (all 27 of its
characters outside Latin-1 in one symbol, curly quotes, dashes, € and ™,
in modes 4 and 5, and a sequence of four), Windows-1250 with ECI 21
(Polish, Czech and Hungarian sentences, all of its characters that
Windows-1252 lacks or puts elsewhere over two symbols, mode 5 and a
sequence of five), Windows-1251 with ECI 22 (Russian, Ukrainian,
Bulgarian and Serbian sentences, the whole Cyrillic alphabet, all of its
other characters, mode 5 and a sequence of six), and UTF-8 with ECI 26 for
Greek, an emoji and text mixing Cyrillic with Polish or German. Its
Windows-1252, Windows-1250 and Windows-1251 tables were generated from
Java's and Python's, which agree on every byte.

zint draws "Привет – «мир» €" in Windows-1251 the same as `encodeText`,
locking into set D for the lower-case letters.

ZXing 3.5.3 ignores MaxiCode ECIs: it reads the ECI codeword and the
number after it as characters. zxing-cpp 3.2.2 reads them, and decoded 16
symbols with ECIs back to their text: UTF-8 (with an emoji) in modes 4 and
5, ISO 8859-1, ISO 8859-5 (Cyrillic) and Shift_JIS, digits compacted
after a designator, ECI 899 (binary) and a structured carrier message.
For ECIs it has no character set for (1023, 1024, 32767, 32768, 999999),
it returned the right bytes, so it read the designator's length right,
but it does not report the number, so the 3- and 4-codeword numbers are
checked only against the standard's bit layout. zxing-cpp also read every
symbol above that ZXing did, apart from those with no data at all, which
it reports as not found.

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

## Compared with barcode_widget

[barcode_widget](https://pub.dev/packages/barcode_widget) 2.0.5 draws
`package:barcode` symbols too, so for the same data both widgets show the
same Aztec code, Data Matrix or PDF417 symbol (apart from the PDF417 row
indicators this package corrects). For QR Codes, `package:barcode` uses
`package:qr` and this package qr_gen; at error correction level M both
chose versions 13 and 24 for the 300 and 900 characters here. They differ in how and when they draw
it (`tool/barcode_widget_compare_test.dart`; random data 240 logical
pixels wide behind 20 logical pixels of padding; medians from `flutter test`, a
debug VM with a software renderer, so compare the two rather than read
them as device times; "built elsewhere" is the time on the UI thread with
the grid built in an isolate):

| Symbol, pixel ratio | Widget | Grey pixels | New symbol | Repaint | ZXing 3.5.3 |
|---|---|---|---|---|---|
| Aztec, 300 bytes, 3 | BarcodeVectorGraphic | 0 | 11.8 ms (built elsewhere 2.9 ms) | 0.44 ms | decodes |
| | BarcodeWidget | 57,302 | 10.0 ms | 9.5 ms | decodes |
| Aztec, 900 bytes, 3 | BarcodeVectorGraphic | 0 | 42.2 ms (5.1 ms) | 0.47 ms | decodes |
| | BarcodeWidget | 95,277 | 42.0 ms | 40.5 ms | not found |
| Aztec, 300 bytes, 2.625 | BarcodeVectorGraphic | 0 | 15.9 ms (3.4 ms) | 0.71 ms | decodes |
| | BarcodeWidget | 49,719 | 12.7 ms | 11.8 ms | decodes |
| Aztec, 900 bytes, 2.625 | BarcodeVectorGraphic | 0 | 36.3 ms (5.4 ms) | 0.58 ms | decodes |
| | BarcodeWidget | 83,884 | 35.4 ms | 36.4 ms | not found |
| Data Matrix 72×72, 300 ASCII characters, 3 | BarcodeVectorGraphic | 0 | 4.3 ms (3.1 ms) | 0.39 ms | decodes |
| | BarcodeWidget | 0 | 3.0 ms | 2.6 ms | decodes |
| Data Matrix 120×120, 900 ASCII characters, 3 | BarcodeVectorGraphic | 0 | 10.9 ms (5.3 ms) | 0.40 ms | decodes |
| | BarcodeWidget | 0 | 8.5 ms | 8.4 ms | decodes |
| Data Matrix 72×72, 300 ASCII characters, 2.625 | BarcodeVectorGraphic | 0 | 4.9 ms (3.4 ms) | 0.59 ms | decodes |
| | BarcodeWidget | 44,688 | 3.1 ms | 2.5 ms | decodes |
| Data Matrix 120×120, 900 ASCII characters, 2.625 | BarcodeVectorGraphic | 0 | 11.4 ms (5.1 ms) | 0.47 ms | decodes |
| | BarcodeWidget | 72,367 | 9.7 ms | 8.5 ms | decodes |
| PDF417 239×27 rows, 300 bytes, 3 | BarcodeVectorGraphic | 0 | 3.9 ms (2.9 ms) | 0.26 ms | decodes |
| | BarcodeWidget | 38,798 | 2.4 ms | 2.2 ms | decodes |
| PDF417 375×43 rows, 900 bytes, 3 | BarcodeVectorGraphic | 0 | 7.2 ms (4.9 ms) | 0.14 ms | decodes |
| | BarcodeWidget | 59,576 | 5.6 ms | 5.2 ms | checksum error |
| PDF417 239×27 rows, 300 bytes, 2.625 | BarcodeVectorGraphic | 0 | 4.7 ms (3.1 ms) | 0.51 ms | decodes |
| | BarcodeWidget | 33,704 | 2.6 ms | 2.3 ms | decodes |
| PDF417 375×43 rows, 900 bytes, 2.625 | BarcodeVectorGraphic | 0 | 8.2 ms (5.3 ms) | 0.48 ms | decodes |
| | BarcodeWidget | 52,910 | 5.7 ms | 5.0 ms | checksum error |
| QR Code version 13, 300 ASCII characters, 3 | BarcodeVectorGraphic | 0 | 5.4 ms (2.4 ms) | 0.30 ms | decodes |
| | BarcodeWidget | 57,854 | 11.6 ms | 11.1 ms | decodes |
| QR Code version 24, 900 ASCII characters, 3 | BarcodeVectorGraphic | 0 | 12.8 ms (4.4 ms) | 0.28 ms | decodes |
| | BarcodeWidget | 95,238 | 31.3 ms | 31.0 ms | decodes |
| QR Code version 13, 300 ASCII characters, 2.625 | BarcodeVectorGraphic | 0 | 6.2 ms (2.5 ms) | 0.44 ms | decodes |
| | BarcodeWidget | 53,674 | 9.7 ms | 11.1 ms | decodes |
| QR Code version 24, 900 ASCII characters, 2.625 | BarcodeVectorGraphic | 0 | 13.0 ms (4.4 ms) | 0.37 ms | decodes |
| | BarcodeWidget | 83,733 | 31.7 ms | 31.2 ms | format error |

* `BarcodeWidget` encodes the symbol in `paint`, so every repaint costs as
  much as a new symbol: anything that repaints it, such as an animation in
  the same layer, runs the encoder again. `BarcodeVectorGraphic` draws its
  picture again, in about half a millisecond whatever the symbol.
* For a new symbol on the UI thread, `BarcodeWidget` is 1–3 ms faster
  for Aztec, Data Matrix and PDF417: `BarcodeVectorGraphic` also encodes
  the picture and has vector_graphics decode it. For QR Codes it is the
  other way round: qr_gen encodes faster than `package:qr`, so `BarcodeVectorGraphic` takes about half
  the time for 300 characters and 40% for 900, including the QR encoding. Only `BarcodeVectorGraphic` takes a grid built in an isolate,
  which matters for Aztec, whose encoder takes most of the time.
* `BarcodeWidget` fills its box with the symbol, with no quiet zone, at the
  fractional module size that fits: 6.6 device pixels for the 900-byte
  Aztec code at a ratio of 3, so modules are alternately 6 and 7 pixels
  wide. It turns antialiasing off, but in `flutter test` those edges still
  came out grey. Its Data Matrix symbols had no grey pixels at a ratio of
  3 only because 72 and 120 modules divide its 720 pixels exactly; at
  2.625 they come to 8.75 and 5.25 pixels. Whether a phone's renderer
  honours the antialiasing setting was not checked.
* `BarcodeWidget.fromBytes` gives `package:barcode`'s Data Matrix encoder
  the bytes as codewords, without encoding them first, so ZXing read
  300 ASCII characters given that way as 300 wrong ones, each one lower.
  Its `String` constructor encodes them first and decodes correctly.
* `BarcodeWidget`'s PDF417 symbols carry `package:barcode`'s wrong left row
  indicators: the 300-byte one has 27 rows, a multiple of 3, and decodes;
  ZXing found the 43-row one and failed its error correction check. Both
  widgets draw rows 3 modules high here; `BarcodeWidget` otherwise uses
  `package:barcode`'s default of 2.
* ZXing read the screen images directly, a stricter test than a camera
  pointed at a phone, but it could not find either 900-byte Aztec code
  from `BarcodeWidget`. It found `BarcodeWidget`'s version 24 QR Code at
  2.625, at 6.4 device pixels a module half of them edged in grey, but
  could not correct its errors (a format error); at 3 it decoded.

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
their finder edges; for PDF417 symbols, after checking each row's start
and stop patterns and its repetition; and for holes and modules that touch only at a corner.
`test/widget_test.dart` draws the widget with both rendering strategies and
checks every module's pixels; that at fractional sizes and device pixel
ratios every pixel is exactly dark or light, with each module a whole
number of device pixels and the symbol centred, for QR, Aztec and
rectangular grids given a width, a height or both, and on whole device
pixels of the screen when the widget is placed at a fraction of one (but
not when it is scaled); and that, unsnapped,
there are no seams at a fractional scale.

The tests do not decode Aztec codes, Data Matrix or PDF417 symbols. Pure
Dart ports of ZXing exist, such as
[zxing_lib](https://pub.dev/packages/zxing_lib), but this package does not
depend on one. Instead the tests check the symbols' structure and pin six
small symbols, module by module, that ZXing 3.5.3 (Java) decoded back to
their data (the two PDF417 ones have 7 and 8 rows, so their row indicators
are rewritten). Larger symbols drawn by the widget were decoded once with
ZXing, outside the test suite (see above).

`test/maxicode_test.dart` pins twelve MaxiCode symbols: one in each of
modes 2 to 5 and one with numeric compaction, that ZXing decoded; one
with UTF-8 and ECI 26, one with Windows-1252 and ECI 23, one with
Windows-1250 and ECI 21, one with Windows-1251 and ECI 22, one in a
structured append sequence and one in
mode 6, that zxing-cpp decoded; and three that zint draws identically. It checks the codewords for
locks into sets C to E (and when a shift each is as short), shifts from
a locked set, the latch to set A before padding, and 2SHIFTA and
3SHIFTA; it checks which character set and ECI `encodeText` picks and the bytes
it writes, for every Windows-1250 and Windows-1251 character, the ECI designator codewords at each size
boundary, the structured append marker in each mode and its place before
an ECI, and that `encodeSequence` splits text into the fewest symbols,
joins back into the data, and never splits a UTF-8 character; checks the fixed orientation modules,
the capacity of each mode, and which postcodes give mode 2, mode 3 or an
error; checks, from the decoded drawing, that the winding number is
1 at the centre and near each corner of every dark hexagon and 0 for
every light one, and that the bullseye has light and dark rings of the
right widths, for encoded symbols, every byte and random modules; and
draws the widget and checks the pixel at every module's centre.

```sh
flutter test
```
