import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Branded startup screen shown while the session is restored and the first
/// chats load. Mirrors the native Android splash (teal background with the
/// white Loop Chat mark) so the hand-off between the two is seamless.
class SplashScreen extends StatelessWidget {
  const SplashScreen({super.key});

  static const _brand = Color(0xFF147D70);

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
    value: SystemUiOverlayStyle.light,
    child: const Scaffold(
      backgroundColor: _brand,
      body: Center(
        child: SizedBox(
          width: 160,
          height: 80,
          child: CustomPaint(painter: _LoopPainter(Colors.white)),
        ),
      ),
    ),
  );
}

/// Draws the same Loop Chat mark as the launcher icon and the Android splash
/// vector, so the logo does not change shape while the app starts.
class _LoopPainter extends CustomPainter {
  const _LoopPainter(this.color);

  final Color color;

  // Arc bounds of the artwork (path plus half the stroke width).
  static const _artLeft = 116.0;
  static const _artTop = 316.0;
  static const _artWidth = 792.0;
  static const _artHeight = 392.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final scale = size.width / _artWidth;
    canvas.save();
    canvas.translate(0, (size.height - _artHeight * scale) / 2);
    canvas.scale(scale);
    canvas.translate(-_artLeft, -_artTop);
    final loop = Path()
      ..moveTo(512, 512)
      ..cubicTo(420, 400, 360, 350, 290, 350)
      ..cubicTo(150, 350, 150, 674, 290, 674)
      ..cubicTo(360, 674, 420, 624, 512, 512)
      ..cubicTo(604, 400, 664, 350, 734, 350)
      ..cubicTo(874, 350, 874, 674, 734, 674)
      ..cubicTo(664, 674, 604, 624, 512, 512);
    canvas.drawPath(
      loop,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 68
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_LoopPainter oldDelegate) => oldDelegate.color != color;
}
