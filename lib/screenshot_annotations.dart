part of 'screenshot_editor.dart';

void _paintShape(
  Canvas canvas,
  _Tool tool,
  Offset start,
  Offset end,
  Paint brush,
) {
  final bounds = Rect.fromPoints(start, end);
  switch (tool) {
    case _Tool.rectangle:
      canvas.drawRect(bounds, brush..style = PaintingStyle.stroke);
    case _Tool.ellipse:
      canvas.drawOval(bounds, brush..style = PaintingStyle.stroke);
    case _Tool.highlight:
      canvas.drawRect(
        bounds,
        brush..color = brush.color.withValues(alpha: .30),
      );
    case _Tool.arrow:
      canvas.drawLine(start, end, brush);
      final delta = end - start;
      if (delta.distance == 0) return;
      final tip = math.min(delta.distance * .4, brush.strokeWidth * 5);
      for (final angle in [-.48, .48]) {
        final direction = delta.direction + angle;
        canvas.drawLine(
          end,
          end - Offset(math.cos(direction), math.sin(direction)) * tip,
          brush,
        );
      }
    case _Tool.line:
      canvas.drawLine(start, end, brush);
    case _Tool.pen:
      break;
  }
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
