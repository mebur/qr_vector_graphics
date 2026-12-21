import 'package:flutter/widgets.dart';
import 'package:qr_vector_graphics/qr_vector_graphics.dart';

void main() {
  final qr = QrEncoder.encode('https://example.com/');
  runApp(
    Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFFFFFFFF),
        child: Center(
          child: QrVectorGraphic(
            qr,
            width: 240,
            semanticsLabel: 'QR code for https://example.com/',
          ),
        ),
      ),
    ),
  );
}
