import 'package:flutter/widgets.dart';
import 'package:qr_vector_graphics_maxicode/qr_vector_graphics_maxicode.dart';

void main() {
  final symbol = MaxiCode.encodeText('ID 2026-12-20 #42');
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFFFFFFFF),
        child: Center(
          child: MaxiCodeVectorGraphic(
            symbol,
            width: 240,
            semanticsLabel: 'MaxiCode',
          ),
        ),
      ),
    ),
  );
}
