# qr_vector_graphics_maxicode

MaxiCode for [qr_vector_graphics](../): encodes MaxiCode symbols and draws
their hexagonal modules and bullseye with
[vector_graphics](https://pub.dev/packages/vector_graphics), straight into
its binary format. A separate package because its encoder and the
character set tables for every ECI are most of the code, and apps that
draw only square-module symbols do not need them.

```yaml
dependencies:
  qr_vector_graphics_maxicode:
    git:
      url: https://github.com/mebur/qr_vector_graphics
      path: maxicode
```

```dart
import 'package:qr_vector_graphics_maxicode/qr_vector_graphics_maxicode.dart';
```

`package:qr_vector_graphics_maxicode/qr_vector_graphics_maxicode_encoder.dart`
has the encoder and `encodeMaxiCode` alone, in pure Dart.


MaxiCode (ISO/IEC 16023) has 33 rows of hexagonal modules around a
bullseye, so it is not a `ModuleGrid`; it has its own symbol, encoder and
widget:

```dart
MaxiCodeVectorGraphic(MaxiCode.encode(utf8.encode('ID 2026-12-20 #42')), width: 240)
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
`MaxiCode.encodeText` takes a `String`. Text that ISO 8859-1 holds goes
in it with no ECI, which every decoder reads; other text goes in
whichever character set an ECI names takes the fewest codewords, from
all of them that hold it:

| ECI | Character set | For |
| --- | --- | --- |
| 4–13, 15–18 | ISO 8859-2 to -16 | Central European, Baltic, Cyrillic, Arabic, Greek, Hebrew, Turkish, Nordic, Thai, Celtic, Romanian |
| 21–24 | Windows-1250, -1251, -1252, -1256 | the same, with € – “ ” … ™ |
| 20 | Shift JIS | Japanese, with one-byte half-width katakana |
| 28 | Big5 | Traditional Chinese |
| 29 | GB2312 (read as GB18030) | Simplified Chinese |
| 30 | EUC-KR | Korean |
| 25 | UTF-16 | any text, two bytes a character, ASCII too |
| 26 | UTF-8 | any text |

The legacy two-byte sets are worth their tables: for a Simplified
Chinese address GB2312 takes 62 codewords where UTF-16 takes 72 and
UTF-8 does not fit, and for a Korean one EUC-KR takes 76 where UTF-16
takes 92. When several take as few codewords, Windows-1252, -1250 and
-1251 come first, then the order above, UTF-8 before UTF-16. The choice
follows the codewords, not the language: Japanese kana can go in EUC-KR,
which has them, and Polish in ISO 8859-13; every decoder that knows the
ECI reads them the same. `encodeTextSequence` does the same over several
symbols, never splitting a character, and `maxiCodeTextBytes` gives the
bytes and ECI for a structured carrier message:

```dart
MaxiCode.encode(utf8.encode('Malmö–Köpenhamn'), eci: 26)
MaxiCode.encodeText('Malmö–Köpenhamn') // Windows-1252, ECI 23
MaxiCode.encodeText('Привет – «мир» €') // Windows-1251, ECI 22
MaxiCode.encodeText('北京市朝阳区') // GB2312, ECI 29
```

The tables, in `lib/src/code_pages.g.dart`, are written by
`tool/generate_code_pages.py` from Python's codecs (148 KB of source).
Java's codecs agree on every byte of the single-byte sets and GB2312, and
on all but six of the 36,000 two-byte characters elsewhere.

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
Pointy-top hexagons have no horizontal sides: two vertical ones and four
slanted ones. The widget snaps what it can: like qr_vector_graphics'
square-module widgets (`snapToPixels`, on by default), it makes each module a whole number of
device pixels wide, rounded down, and starts the modules on a whole
device pixel of the screen, so the vertical sides fall between pixels.
The slanted sides and the bullseye stay antialiased. Rendered by Flutter
at 160, 240 and 300 logical pixels and a device pixel ratio of 2 or 3,
this left 15–31% fewer grey pixels, and each image still decoded.
Below 4 device pixels a module snapping gains nothing (a supersampled
count found as many grey pixels snapped as not), so the symbol then
fills its box unsnapped.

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

Every character of every table, about 37,000 in all, was encoded in its
character set, in structured append sequences, and decoded by zxing-cpp
back to the same character. That found four that Python's codecs map but
decoders read otherwise, which the tables leave out: Shift JIS 0x815F,
which zxing-cpp reads as a backslash rather than a fullwidth one, and
three Big5 characters that neither zxing-cpp nor Java has. Text from
`encodeText` in 21 scripts, from Greek, Hebrew, Arabic, Farsi and Thai to
Japanese, Chinese and Korean, emoji, and sequences of four to seven
symbols of Chinese, Japanese, Korean and UTF-16 with emoji, decoded to
the same text, each symbol on its own to whole characters.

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

## Tests

`test/maxicode_test.dart` pins twelve MaxiCode symbols: one in each of
modes 2 to 5 and one with numeric compaction, that ZXing decoded; one
with UTF-8 and ECI 26, one with Windows-1252 and ECI 23, one with
Windows-1250 and ECI 21, one with Windows-1251 and ECI 22, one in a
structured append sequence and one in
mode 6, that zxing-cpp decoded; and three that zint draws identically. It checks the codewords for
locks into sets C to E (and when a shift each is as short), shifts from
a locked set, the latch to set A before padding, and 2SHIFTA and
3SHIFTA, and reads 300 random mixes of every code set back with a small
decoder written from the standard; it checks which character set and ECI
`encodeText` picks and the bytes it writes, a character in each of the
24 character sets, the four left out, and where characters start in
UTF-8, UTF-16 and Shift JIS; the ECI designator codewords at each size
boundary, the structured append marker in each mode and its place before
an ECI, and that `encodeSequence` splits text into the fewest symbols,
joins back into the data, and never splits a UTF-8, UTF-16 or two-byte
character; checks the fixed orientation modules,
the capacity of each mode, and which postcodes give mode 2, mode 3 or an
error; checks, from the decoded drawing, that the winding number is
1 at the centre and near each corner of every dark hexagon and 0 for
every light one, and that the bullseye has light and dark rings of the
right widths, for encoded symbols, every byte and random modules; and
draws the widget and checks the pixel at every module's centre, and,
placed at a fractional position, that snapping puts the hexagons'
vertical sides on pixel edges and leaves fewer grey pixels.

```sh
flutter test
```
