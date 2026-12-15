/// Draws QR Codes from `package:qr_gen` with `package:vector_graphics`.
library;

export 'package:qr_gen/qr_encoder.dart';

export 'src/encoder.dart' show encodeQrVectorGraphics;
export 'package:vector_graphics/vector_graphics_compat.dart'
    show RenderingStrategy;

export 'src/widget.dart';
