/// Encodes QR Codes from `package:qr_gen` in the binary format of
/// `package:vector_graphics`. Pure Dart: it never imports Flutter, so it
/// runs in isolates, on servers and in build tools.
library;

export 'src/encoder.dart' show encodeQrVectorGraphics;
