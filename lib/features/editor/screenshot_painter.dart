import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import 'annotation.dart';

class ScreenshotPainter extends CustomPainter {
  ScreenshotPainter(this.image, this.annotations, {this.grid = false});
  final ui.Image image;
  final List<Annotation> annotations;
  final bool grid;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / image.width, size.height / image.height);
    canvas.drawImage(
      image,
      Offset.zero,
      Paint()..filterQuality = FilterQuality.medium,
    );
    final unit = math.max(0.5, math.max(image.width, image.height) / 1000);
    for (final annotation in annotations) {
      annotation.paint(canvas, unit);
    }
    if (grid) _paintGrid(canvas, image, unit);
    canvas.restore();
  }

  @override
  bool shouldRepaint(ScreenshotPainter oldDelegate) => true;
}

void _paintGrid(Canvas canvas, ui.Image image, double unit) {
  final guide = Paint()
    ..color = const Color(0x99ffffff)
    ..strokeWidth = unit;
  final width = image.width.toDouble();
  final height = image.height.toDouble();
  for (final fraction in [1 / 3, 2 / 3]) {
    canvas.drawLine(
      Offset(width * fraction, 0),
      Offset(width * fraction, height),
      guide,
    );
    canvas.drawLine(
      Offset(0, height * fraction),
      Offset(width, height * fraction),
      guide,
    );
  }
}
