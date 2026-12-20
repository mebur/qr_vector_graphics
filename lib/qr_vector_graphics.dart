/// Draws QR Codes from `package:qr_gen`, and Aztec codes, Data Matrix,
/// PDF417, MaxiCode and other module grids, with `package:vector_graphics`.
library;

export 'package:qr_gen/qr_encoder.dart';

export 'src/encoder.dart' show encodeModuleGrid, encodeQrVectorGraphics;
export 'src/maxicode.dart';
export 'src/maxicode_drawing.dart' show encodeMaxiCode, maxiCodeHeight;
export 'src/module_grid.dart';
export 'package:vector_graphics/vector_graphics_compat.dart'
    show RenderingStrategy;

export 'src/maxicode_widget.dart';
export 'src/widget.dart';
