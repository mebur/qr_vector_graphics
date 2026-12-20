/// Encodes QR Codes from `package:qr_gen`, and Aztec codes, Data Matrix,
/// PDF417, MaxiCode and other module grids, in the binary format of
/// `package:vector_graphics`. Pure Dart: it never imports Flutter, so it
/// runs in isolates, on servers and in build tools.
library;

export 'src/encoder.dart' show encodeModuleGrid, encodeQrVectorGraphics;
export 'src/maxicode.dart';
export 'src/maxicode_drawing.dart' show encodeMaxiCode, maxiCodeHeight;
export 'src/module_grid.dart';
