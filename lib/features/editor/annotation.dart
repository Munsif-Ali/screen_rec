import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

enum AnnotationTool {
  pen('Freehand', Icons.edit_outlined),
  line('Line', Icons.horizontal_rule),
  arrow('Arrow', Icons.north_east),
  rectangle('Rectangle', Icons.crop_square),
  ellipse('Ellipse', Icons.circle_outlined),
  highlight('Highlight', Icons.highlight);

  const AnnotationTool(this.label, this.icon);
  final String label;
  final IconData icon;
}

sealed class Annotation {
  void paint(Canvas canvas, double unit);
}

class StrokeAnnotation extends Annotation {
  StrokeAnnotation(this.points, this.color, this.tool, this.width);
  final List<Offset> points;
  final Color color;
  final AnnotationTool tool;
  final double width;

  void extend(Offset point) {
    if (tool == AnnotationTool.pen || points.length == 1) {
      points.add(point);
    } else {
      points[1] = point;
    }
  }

  @override
  void paint(Canvas canvas, double unit) {
    final brush = Paint()
      ..color = color
      ..strokeWidth = width * unit
      ..strokeCap = StrokeCap.round
      ..isAntiAlias = true;
    if (tool != AnnotationTool.pen) {
      _paintShape(canvas, tool, points.first, points.last, brush);
      return;
    }
    canvas.drawCircle(points.first, brush.strokeWidth / 2, brush);
    for (var i = 1; i < points.length; i++) {
      canvas.drawLine(points[i - 1], points[i], brush);
    }
  }
}

class TextAnnotation extends Annotation {
  TextAnnotation(this.position, this.text, this.color, this.fontSize);
  final Offset position;
  final String text;
  final Color color;
  final double fontSize;

  @override
  void paint(Canvas canvas, double unit) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          backgroundColor: color.computeLuminance() < 0.25
              ? const Color(0xddffffff)
              : const Color(0xdc181322),
          fontSize: fontSize * unit,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    painter.paint(canvas, position);
    painter.dispose();
  }
}

void _paintShape(
  Canvas canvas,
  AnnotationTool tool,
  Offset start,
  Offset end,
  Paint brush,
) {
  final bounds = Rect.fromPoints(start, end);
  switch (tool) {
    case AnnotationTool.rectangle:
      canvas.drawRect(bounds, brush..style = PaintingStyle.stroke);
    case AnnotationTool.ellipse:
      canvas.drawOval(bounds, brush..style = PaintingStyle.stroke);
    case AnnotationTool.highlight:
      canvas.drawRect(
        bounds,
        brush..color = brush.color.withValues(alpha: .30),
      );
    case AnnotationTool.arrow:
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
    case AnnotationTool.line:
      canvas.drawLine(start, end, brush);
    case AnnotationTool.pen:
      break;
  }
}
