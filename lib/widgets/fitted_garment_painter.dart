import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../models/try_on.dart';
import '../services/try_on/body_pose.dart';
import '../services/try_on/garment_cutout.dart';

/// Живая примерка «по фигуре»: фото товара (с надписями, номером,
/// поясом) режется на части и натягивается на тело:
///
/// * корпус — между плечами и бёдрами: сужается в талии и расширяется
///   в плечах вместе с человеком, поворачивается с корпусом;
/// * рукава — вдоль рук (короткие — до локтя, длинные — до запястья);
/// * шорты и штаны — от пояса вдоль ног.
///
/// Под вещью своя одежда закрывается цветом кожи (взятым с лица): у майки
/// и футболки — руки, у шорт — ноги. Это не стирание нейросетью, а
/// заливка по силуэту, но лонгслив под майкой больше не торчит.
class FittedGarmentPainter {
  FittedGarmentPainter._();

  /// Плечо вещи выступает за сустав плеча на эту долю ширины плеч.
  static const double shoulderOverhang = 0.2;

  /// Ширина бёдер по телу — во столько раз шире суставов бёдер.
  static const double hipOutline = 1.7;

  /// Сетка корпуса: чем гуще, тем плавнее изгиб.
  static const int columns = 8;
  static const int rows = 36;

  static bool paint(
    Canvas canvas,
    Size size,
    BodyPose pose,
    GarmentCutout cutout, {
    required GarmentShape shape,
    double sizeScale = 1,
    ui.Image? shading,
    Color? skin,
  }) {
    final _Body? body = _Body.of(pose, size);
    if (body == null) return false;
    final bool bottom =
        shape == GarmentShape.shorts || shape == GarmentShape.pants;
    if (bottom && body.hipsLeft == null) return false;

    final Rect frame = Offset.zero & size;
    final List<_Strip> strips =
        bottom ? _bottom(body, cutout, sizeScale) : _top(body, cutout, sizeScale);

    // Своя одежда кожей больше не закрашивается: это было медленно и
    // выглядело неестественно. Покупателю советуем примерять в майке и
    // шортах — как в настоящей примерочной.

    // 2. Вещь; поверх — свет и складки кадра (только на вещи).
    // Вещь рисуется полосами: каждая полоса фото — со своим поворотом
    // и шириной. Это обычное рисование картинки, оно надёжно работает
    // на любом телефоне (текстурированные треугольники на части Android
    // с Impeller приводили к вылету).
    final Paint garment = Paint()..filterQuality = FilterQuality.medium;
    void drawGarment() {
      for (final _Strip strip in strips) {
        canvas.save();
        canvas.translate(strip.center.dx, strip.center.dy);
        canvas.rotate(strip.angle);
        canvas.drawImageRect(
          cutout.image,
          strip.source,
          Rect.fromCenter(center: Offset.zero, width: strip.width, height: strip.height),
          garment,
        );
        canvas.restore();
      }
    }

    if (shading == null) {
      drawGarment();
      return true;
    }
    final Rect source =
        Rect.fromLTWH(0, 0, shading.width.toDouble(), shading.height.toDouble());
    canvas.saveLayer(frame, Paint());
    drawGarment();
    canvas.saveLayer(frame, Paint()..blendMode = BlendMode.srcATop);
    drawGarment();
    canvas.drawImageRect(
      shading,
      source,
      frame,
      Paint()
        ..filterQuality = FilterQuality.medium
        ..blendMode = BlendMode.hardLight,
    );
    canvas.restore();
    // Шорты и штаны по силуэту не обрезаем: широкая вещь должна
    // оставаться широкой, как на фото, а силуэт ног камера видит
    // неуверенно — низ вещи становился полупрозрачным.
    if (!bottom) {
      // По фигуре: вещь обрезается по силуэту человека. Силуэт для этого
      // чуть растянут от центра корпуса — у свободных размеров вещь
      // отходит от тела, у маленьких сидит в обтяжку.
      final double loose = math.max(sizeScale, 1) + 0.08;
      final Offset center = bottom ? body.hipMid : (body.shoulderMid + body.hipMid) / 2;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.scale(loose, 1 + (loose - 1) * 0.5);
      canvas.translate(-center.dx, -center.dy);
      canvas.drawImageRect(
        shading,
        source,
        frame,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..blendMode = BlendMode.dstIn,
      );
      canvas.restore();
    }
    canvas.restore();
    return true;
  }

  /// Пояс кимоно: полоса на талии вдоль линии бёдер, узел и два конца.
  static void paintBelt(Canvas canvas, Size size, BodyPose pose, Color color) {
    final _Body? body = _Body.of(pose, size);
    if (body == null) return;
    final Offset across = _unit(body.hipAcross);
    final Offset down = body._down;
    final double width = math.max(body.hipDistance * hipOutline * 1.05,
        body.shoulderDistance * 1.2);
    final double thick = body.shoulderDistance * 0.14;
    final Offset center = body.hipMid - down * (body.hipDistance * 0.3);
    final Paint fill = Paint()..color = color;
    final Paint edge = Paint()
      ..color = Color.lerp(color, const Color(0xFF000000), 0.35)!
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1, thick * 0.08);
    Path band(Offset a, Offset b, double half) {
      final Offset d = _unit(b - a);
      final Offset n = Offset(-d.dy, d.dx) * half;
      return Path()..addPolygon([a + n, b + n, b - n, a - n], true);
    }

    final Path belt = band(
      center - across * (width / 2),
      center + across * (width / 2),
      thick / 2,
    );
    // Узел чуть сбоку и два свисающих конца.
    final Offset knot = center + across * (thick * 0.4);
    final double tail = body.shoulderDistance * 0.42;
    final Path tails = band(knot, knot + down * tail + across * (thick * 0.9), thick * 0.42)
      ..addPath(band(knot, knot + down * tail - across * (thick * 0.5), thick * 0.42),
          Offset.zero);
    final Path knotPath = Path()
      ..addOval(Rect.fromCenter(center: knot, width: thick * 1.3, height: thick * 1.1));
    for (final Path path in [belt, tails, knotPath]) {
      canvas.drawPath(path, fill);
      canvas.drawPath(path, edge);
    }
  }

  // ---------------------------------------------------------------------------
  // Верх: вещь целиком, по линии плеч и бёдер

  /// Каждая строка фото ложится на своё место между плечами и бёдрами:
  /// строка плеч — на плечи, строка бёдер — на бёдра. Ширина строки
  /// растёт или уменьшается вместе с телом (плечи шире, талия уже),
  /// вещь поворачивается с корпусом.
  static List<_Strip> _top(_Body body, GarmentCutout cutout, double sizeScale) {
    final double shoulderRow = cutout.topSpanY;
    final double hipRow = math.max(cutout.hipRow, shoulderRow + 1);
    // Размер меньше — вещь чуть уже и заметно короче; больше — шире
    // и длиннее.
    final double wide = 1 + (sizeScale - 1) * (sizeScale > 1 ? 1 : 0.4);
    final double length = 1 + (sizeScale - 1) * 0.8;
    // Пиксели фото → пиксели тела на линии плеч и на линии бёдер.
    final double atShoulders =
        body.shoulderDistance * (1 + 2 * shoulderOverhang) * wide / cutout.topSpan;
    final double atHips = math.max(
          body.hipDistance * hipOutline,
          body.shoulderDistance * 1.15,
        ) *
        wide /
        cutout.hipSpan;

    Offset map(double px, double py) {
      final double t = (py - shoulderRow) / (hipRow - shoulderRow) * length;
      final double k = ui.lerpDouble(atShoulders, atHips, t.clamp(0.0, 1.0))!;
      final Offset center = Offset.lerp(body.shoulderMid, body.hipMid, t)!;
      final Offset across = _unit(
        Offset.lerp(body.shoulderAcross, body.hipAcross, t.clamp(0.0, 1.0))!,
      );
      return center + across * ((px - cutout.centerX) * k);
    }

    return _grid(cutout.bounds, map);
  }

  // ---------------------------------------------------------------------------
  // Шорты и штаны

  static List<_Strip> _bottom(_Body body, GarmentCutout cutout, double sizeScale) {
    final double waist = body.hipDistance * hipOutline * sizeScale;
    final double scale = waist / cutout.topSpan;
    final double length = 1 + (sizeScale - 1) * 0.8;
    final Offset across = _unit(body.hipAcross);
    final Offset down = Offset(-across.dy, across.dx).dy < 0
        ? -Offset(-across.dy, across.dx)
        : Offset(-across.dy, across.dx);
    // Пояс — выше суставов бёдер.
    final Offset waistCenter = body.hipMid - down * (body.hipDistance * 0.35);
    Offset map(double px, double py) =>
        waistCenter +
        across * ((px - cutout.centerX) * scale) +
        down * ((py - cutout.topSpanY) * scale * length);

    final Rect b = cutout.bounds;
    final double crotch = cutout.crotchRow.clamp(b.top, b.bottom);
    final List<Offset>? left = body.leg(true), right = body.leg(false);
    // Штанины не видны на фото или ног нет в кадре — одной картинкой.
    if (crotch >= b.bottom - 4 || left == null || right == null) {
      return _grid(b, map);
    }
    // Выше развилки — пояс и бёдра одной полосой…
    final List<_Strip> strips = _grid(Rect.fromLTRB(b.left, b.top, b.right, crotch), map);
    // …ниже — каждая штанина вдоль своей ноги: бедро → колено → щиколотка.
    final Offset crotchPoint = map(cutout.centerX, crotch);
    for (final (List<Offset> leg, double x0, double x1) in [
      (left, b.left, cutout.centerX),
      (right, cutout.centerX, b.right),
    ]) {
      // Откуда по ноге начинается штанина — от уровня развилки.
      final double start = math.max(0, (crotchPoint - leg.first).dx * down.dx +
          (crotchPoint - leg.first).dy * down.dy);
      const int r = rows;
      final double rowHeight = (b.bottom - crotch) / r;
      for (int j = 0; j < r; j++) {
        final double y0 = crotch + rowHeight * j;
        final double mid = (j + 0.5) * rowHeight * scale * length;
        final (Offset at, Offset dir) = _along(leg, start + mid);
        strips.add(_Strip(
          source: Rect.fromLTRB(x0, y0, x1, y0 + rowHeight),
          center: at,
          angle: math.atan2(dir.dy, dir.dx) - math.pi / 2,
          width: (x1 - x0) * scale,
          height: rowHeight * scale * length + 1,
        ));
      }
    }
    return strips;
  }

  /// Точка на ломаной ноги на расстоянии [distance] от бедра и
  /// направление ноги в ней; дальше щиколотки — продолжение голени.
  static (Offset, Offset) _along(List<Offset> chain, double distance) {
    double left = distance;
    for (int i = 1; i < chain.length; i++) {
      final Offset seg = chain[i] - chain[i - 1];
      final double len = seg.distance;
      if (len == 0) continue;
      if (left <= len || i == chain.length - 1) {
        final Offset dir = seg / len;
        return (chain[i - 1] + dir * left, dir);
      }
      left -= len;
    }
    return (chain.first, const Offset(0, 1));
  }

  // ---------------------------------------------------------------------------
  // Геометрия

  /// Фото [area] режется на горизонтальные полосы; для каждой полосы
  /// функция [map] (точка фото → точка тела) даёт центр, ширину, высоту
  /// и наклон на теле.
  static List<_Strip> _grid(Rect area, Offset Function(double, double) map) {
    const int r = rows;
    final List<_Strip> strips = [];
    for (int j = 0; j < r; j++) {
      final double y0 = area.top + area.height * j / r;
      final double y1 = area.top + area.height * (j + 1) / r;
      final double ym = (y0 + y1) / 2;
      final Offset left = map(area.left, ym);
      final Offset right = map(area.right, ym);
      final Offset across = right - left;
      final double height = (map(area.center.dx, y1) - map(area.center.dx, y0)).distance;
      if (across.distance < 1 || height <= 0) continue;
      strips.add(_Strip(
        source: Rect.fromLTRB(area.left, y0, area.right, y1),
        center: (left + right) / 2,
        angle: math.atan2(across.dy, across.dx),
        width: across.distance,
        // Полосы чуть внахлёст — без щелей между ними.
        height: height + 1,
      ));
    }
    return strips;
  }

  static Offset _unit(Offset v) {
    final double d = v.distance;
    return d == 0 ? const Offset(1, 0) : v / d;
  }
}

/// Полоса фото вещи и где она на теле.
class _Strip {
  const _Strip({
    required this.source,
    required this.center,
    required this.angle,
    required this.width,
    required this.height,
  });

  final Rect source;
  final Offset center;
  final double angle;
  final double width;
  final double height;
}

/// Тело в кадре: суставы слева и справа по экрану (с зеркалом фронтальной
/// камеры левое плечо человека оказывается справа).
class _Body {
  _Body({
    required this.shoulderLeft,
    required this.shoulderRight,
    this.hipsLeft,
    this.hipsRight,
    required this.joints,
    required this.leftIsLeft,
  });

  final Offset shoulderLeft, shoulderRight;
  final Offset? hipsLeft, hipsRight;
  final Map<BodyJoint, Offset> joints;

  /// Левый по экрану — это левый сустав человека (не зеркало).
  final bool leftIsLeft;

  static _Body? of(BodyPose pose, Size size) {
    final Map<BodyJoint, Offset> joints = {
      for (final BodyJoint joint in BodyJoint.values)
        if (pose[joint] case final BodyPoint p)
          joint: Offset(p.x * size.width, p.y * size.height),
    };
    final Offset? ls = joints[BodyJoint.leftShoulder];
    final Offset? rs = joints[BodyJoint.rightShoulder];
    if (ls == null || rs == null || (ls - rs).distance < 8) return null;
    final bool leftIsLeft = ls.dx <= rs.dx;
    final Offset? lh = joints[BodyJoint.leftHip];
    final Offset? rh = joints[BodyJoint.rightHip];
    return _Body(
      shoulderLeft: leftIsLeft ? ls : rs,
      shoulderRight: leftIsLeft ? rs : ls,
      hipsLeft: lh == null || rh == null ? null : (leftIsLeft ? lh : rh),
      hipsRight: lh == null || rh == null ? null : (leftIsLeft ? rh : lh),
      joints: joints,
      leftIsLeft: leftIsLeft,
    );
  }

  double get shoulderDistance => (shoulderRight - shoulderLeft).distance;
  Offset get shoulderMid => (shoulderLeft + shoulderRight) / 2;
  Offset get shoulderAcross => shoulderRight - shoulderLeft;

  Offset get _down {
    final Offset a = FittedGarmentPainter._unit(shoulderAcross);
    final Offset n = Offset(-a.dy, a.dx);
    return n.dy < 0 ? -n : n;
  }

  /// Без видимых бёдер — оцениваем их ниже плеч.
  Offset get hipMid => hipsLeft != null && hipsRight != null
      ? (hipsLeft! + hipsRight!) / 2
      : shoulderMid + _down * (shoulderDistance * 1.5);
  Offset get hipAcross => hipsLeft != null && hipsRight != null
      ? hipsRight! - hipsLeft!
      : shoulderAcross * 0.75;
  double get hipDistance => hipAcross.distance;

  BodyJoint _side(BodyJoint left, BodyJoint right, bool screenLeft) =>
      screenLeft == leftIsLeft ? left : right;

  /// Рука по экрану слева или справа: плечо → локоть → запястье.
  List<Offset>? arm(bool screenLeft) {
    final Offset shoulder = screenLeft ? shoulderLeft : shoulderRight;
    final Offset? elbow = joints[_side(BodyJoint.leftElbow, BodyJoint.rightElbow, screenLeft)];
    if (elbow == null) return null;
    final Offset? wrist = joints[_side(BodyJoint.leftWrist, BodyJoint.rightWrist, screenLeft)];
    return [shoulder, elbow, if (wrist != null) wrist];
  }

  /// Нога по экрану: бедро → колено → щиколотка. Чего камера не видит
  /// уверенно, достраивается вниз по пропорциям корпуса.
  List<Offset>? leg(bool screenLeft) {
    final Offset? hip = screenLeft ? hipsLeft : hipsRight;
    if (hip == null) return null;
    final double part = (hipMid - shoulderMid).distance * 0.95;
    final Offset knee = joints[_side(BodyJoint.leftKnee, BodyJoint.rightKnee, screenLeft)] ??
        hip + _down * part;
    final Offset dir = FittedGarmentPainter._unit(knee - hip);
    final Offset ankle = joints[_side(BodyJoint.leftAnkle, BodyJoint.rightAnkle, screenLeft)] ??
        knee + dir * part;
    return [hip, knee, ankle];
  }

  /// Обе руки — «колбасками» по суставам: здесь своя одежда
  /// закрывается кожей.
  Path arms() => _capsules([arm(true), arm(false)], shoulderDistance * 0.2);

  Path legs() => _capsules([leg(true), leg(false)], hipDistance * 0.4);

  static Path _capsules(List<List<Offset>?> chains, double radius) {
    final Path path = Path();
    for (final List<Offset>? chain in chains) {
      if (chain == null) continue;
      for (int i = 1; i < chain.length; i++) {
        final Offset a = chain[i - 1], b = chain[i];
        final Offset d = FittedGarmentPainter._unit(b - a);
        final Offset n = Offset(-d.dy, d.dx) * radius;
        path.addPolygon([a + n, b + n, b - n, a - n], true);
        path.addOval(Rect.fromCircle(center: b, radius: radius));
      }
      path.addOval(Rect.fromCircle(center: chain.first, radius: radius));
    }
    return path;
  }
}
