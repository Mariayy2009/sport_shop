import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Пунктирный контур человека в полный рост: «встаньте сюда». Голова —
/// сверху кадра, ступни — снизу; так камера видит и плечи, и ноги.
class BodyFramePainter extends CustomPainter {
  const BodyFramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final double h = size.height * 0.72, top = size.height * 0.13;
    final double cx = size.width / 2, u = h / 8; // 8 «голов» в росте
    final Path body = Path()
      ..addOval(Rect.fromCenter(center: Offset(cx, top + u * 0.5), width: u * 0.8, height: u))
      // плечи и корпус
      ..moveTo(cx - u * 0.25, top + u * 1.05)
      ..lineTo(cx - u * 1.05, top + u * 1.3)
      ..lineTo(cx - u * 1.25, top + u * 3.6) // рука
      ..moveTo(cx - u * 0.9, top + u * 1.6)
      ..lineTo(cx - u * 0.75, top + u * 4.0) // бок
      ..lineTo(cx - u * 0.6, top + u * 8.0) // нога снаружи
      ..moveTo(cx - u * 0.1, top + u * 4.4)
      ..lineTo(cx - u * 0.15, top + u * 8.0) // нога внутри
      ..moveTo(cx + u * 0.25, top + u * 1.05)
      ..lineTo(cx + u * 1.05, top + u * 1.3)
      ..lineTo(cx + u * 1.25, top + u * 3.6)
      ..moveTo(cx + u * 0.9, top + u * 1.6)
      ..lineTo(cx + u * 0.75, top + u * 4.0)
      ..lineTo(cx + u * 0.6, top + u * 8.0)
      ..moveTo(cx + u * 0.1, top + u * 4.4)
      ..lineTo(cx + u * 0.15, top + u * 8.0)
      ..moveTo(cx - u * 0.1, top + u * 4.4)
      ..lineTo(cx + u * 0.1, top + u * 4.4);
    final Paint paint = Paint()
      ..color = const Color(0xCCFFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    // Пунктир: рисуем отрезки по 12 px через 8 px.
    for (final ui.PathMetric metric in body.computeMetrics()) {
      double d = 0;
      while (d < metric.length) {
        canvas.drawPath(metric.extractPath(d, d + 12), paint);
        d += 20;
      }
    }
  }

  @override
  bool shouldRepaint(BodyFramePainter oldDelegate) => false;
}
