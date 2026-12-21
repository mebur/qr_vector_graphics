/// Draws QR Codes from `package:qr_gen`, and Aztec codes, Data Matrix,
/// PDF417 and other module grids, with `package:vector_graphics`. MaxiCode
/// is in the `qr_vector_graphics_maxicode` add-on.
library;

export 'package:qr_gen/qr_encoder.dart';

export 'src/drawing.dart' show checkArgbColor, encodeFilledPath;
export 'src/encoder.dart' show encodeModuleGrid, encodeQrVectorGraphics;
export 'src/module_grid.dart';
export 'package:vector_graphics/vector_graphics_compat.dart'
    show RenderingStrategy;

export 'src/pixel_snap.dart' show PixelSnap;
export 'src/symbol_widget.dart';
export 'src/widget.dart';
