# qr_vector_graphics

Two-dimensional barcodes drawn with
[vector_graphics](https://pub.dev/packages/vector_graphics), encoded
straight into its binary format with no SVG in between. Two packages:

| Package | | |
| --- | --- | --- |
| [qr_vector_graphics](packages/qr_vector_graphics) | [![pub](https://img.shields.io/pub/v/qr_vector_graphics.svg)](https://pub.dev/packages/qr_vector_graphics) | QR Codes, Aztec codes, Data Matrix, PDF417 and any grid of square modules |
| [qr_vector_graphics_maxicode](packages/qr_vector_graphics_maxicode) | [![pub](https://img.shields.io/pub/v/qr_vector_graphics_maxicode.svg)](https://pub.dev/packages/qr_vector_graphics_maxicode) | MaxiCode, with hexagonal modules and every ECI character set |

MaxiCode is separate because its encoder and character set tables are
most of the code. It builds on what qr_vector_graphics exports for
add-ons: `encodeFilledPath` and the `SymbolVectorGraphic` widget base.

## Development

Each package is tested in its own folder:

```sh
cd packages/qr_vector_graphics && flutter test
cd packages/qr_vector_graphics_maxicode && flutter test
```

The add-on uses the core package from this repository through its
`pubspec_overrides.yaml`.

Releases are published to pub.dev by `.github/workflows/publish.yaml` when
a tag is pushed: `v1.2.3` for qr_vector_graphics, `maxicode-v1.2.3` for
the add-on.
