import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:sport_shop/core/di/app_dependencies.dart';
import 'package:sport_shop/data/database/app_database.dart';
import 'package:sport_shop/data/datasources/local/session_local_datasource.dart';
import 'package:sport_shop/data/repositories/preferences_repository.dart';
import 'package:sport_shop/data/repositories/try_on_scan_repository.dart';
import 'package:sport_shop/services/assistant/ai_key_store.dart';
import 'package:sport_shop/services/try_on/body_pose.dart';
import 'package:sport_shop/services/try_on/garment_scan.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Человек в кадре: [width] — ширина плеч (доля кадра), [face] — видно ли лицо.
BodyPose person({double width = 0.2, bool face = true, double? nose}) {
  BodyPoint p(double x, double y, [double c = 1]) => BodyPoint(x, y, 0, c);
  return BodyPose({
    BodyJoint.nose: p(0.5, 0.2, nose ?? (face ? 0.99 : 0.1)),
    BodyJoint.leftShoulder: p(0.5 + width / 2, 0.3),
    BodyJoint.rightShoulder: p(0.5 - width / 2, 0.3),
    BodyJoint.leftHip: p(0.5 + width / 3, 0.55),
    BodyJoint.rightHip: p(0.5 - width / 3, 0.55),
  });
}

void main() {
  // Человек держит позу [seconds] секунд: кадры каждые 0,1 с.
  ScanView? hold(GarmentScan scan, BodyPose pose, DateTime from, double seconds) {
    ScanView? view;
    for (int i = 0; i <= seconds * 10; i++) {
      view = scan.addPose(pose, now: from.add(Duration(milliseconds: i * 100)));
    }
    return view;
  }

  test('поворот на 360°: перед, бок, спина, бок — каждая сторона держится секунду', () {
    final GarmentScan scan = GarmentScan(isBottom: false);
    final DateTime t = DateTime(2026);
    // Бок до переда не считается — человек должен начать лицом к камере.
    hold(scan, person(width: 0.06), t, 1.5);
    expect(scan.seen, isEmpty);
    expect(hold(scan, person(), t.add(const Duration(seconds: 2)), 1.2), ScanView.front);
    expect(hold(scan, person(width: 0.06), t.add(const Duration(seconds: 4)), 1.2), ScanView.sideA);
    expect(hold(scan, person(face: false), t.add(const Duration(seconds: 7)), 1.2), ScanView.back);
    expect(hold(scan, person(width: 0.06, face: false), t.add(const Duration(seconds: 10)), 1.2),
        ScanView.sideB);
    expect(scan.progress, 1);
    expect(scan.isComplete, isFalse); // кадра спереди ещё нет
  });

  test('быстрый поворот не засчитывается: стороны мелькают по одному кадру', () {
    final GarmentScan scan = GarmentScan(isBottom: false);
    final DateTime t = DateTime(2026);
    hold(scan, person(), t, 1.2);
    expect(scan.seen, {ScanView.front});
    // Бок, спина, бок — по 0,3 с: человек не успел замереть.
    hold(scan, person(width: 0.06), t.add(const Duration(seconds: 2)), 0.3);
    hold(scan, person(face: false), t.add(const Duration(milliseconds: 2400)), 0.3);
    hold(scan, person(width: 0.06, face: false), t.add(const Duration(milliseconds: 2800)), 0.3);
    expect(scan.seen, {ScanView.front});
    // Спина не засчитывается раньше бока — только по порядку.
    expect(scan.next, ScanView.sideA);
  });

  test('спиной камера «додумывает» лицо — после бока это всё равно спина', () {
    final GarmentScan scan = GarmentScan(isBottom: true);
    final DateTime t = DateTime(2026);
    hold(scan, person(), t, 1.2);
    hold(scan, person(width: 0.06), t.add(const Duration(seconds: 2)), 1.2);
    // Затылок: модель уверена в «носе» на 0,85, плечи уже, чем спереди.
    expect(hold(scan, person(width: 0.14, nose: 0.85), t.add(const Duration(seconds: 5)), 1.2),
        ScanView.back);
    expect(hold(scan, person(width: 0.06, nose: 0.85), t.add(const Duration(seconds: 8)), 1.2),
        ScanView.sideB);
    expect(scan.progress, 1);
  });

  test('спиной плечи меняются местами на экране — это спина, даже если «лицо» видно', () {
    final GarmentScan scan = GarmentScan(isBottom: false);
    final DateTime t = DateTime(2026);
    hold(scan, person(), t, 1.2);
    hold(scan, person(width: 0.06), t.add(const Duration(seconds: 2)), 1.2);
    // Отрицательная ширина — левое плечо оказалось с другой стороны.
    expect(hold(scan, person(width: -0.18, nose: 0.99), t.add(const Duration(seconds: 5)), 1.2),
        ScanView.back);
    expect(scan.seen, contains(ScanView.back));
  });

  test('кнопка «Снять спину»: широкий кадр в ближайшие секунды — спина', () {
    final GarmentScan scan = GarmentScan(isBottom: false);
    final DateTime t = DateTime(2026);
    hold(scan, person(), t, 1.2);
    scan.expectBack(now: t.add(const Duration(seconds: 2)));
    hold(scan, person(nose: 0.99), t.add(const Duration(seconds: 2)), 1.0);
    expect(scan.seen, containsAll([ScanView.sideA, ScanView.back]));
  });

  test('шорты: голые ноги ниже края вещи убираются, остаются только шорты', () {
    const int w = 40, h = 80;
    final Uint8List bgra = Uint8List(w * h * 4);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        // До 70% высоты — синие шорты, ниже — ноги цвета кожи (BGRA).
        bgra.setAll((y * w + x) * 4,
            y < h * 0.7 ? const [160, 60, 30, 255] : const [140, 172, 224, 255]);
      }
    }
    final GarmentScan scan = GarmentScan(isBottom: true)
      ..skin = GarmentScan.ycc(224, 172, 140);
    final ScanShot shot = scan.cut(
      ScanFrame(
        planes: [bgra],
        bytesPerRow: const [w * 4],
        bytesPerPixel: const [4],
        width: w,
        height: h,
        rotation: 0,
        mirror: false,
        bgra: true,
        mask: List<double>.filled(64, 1),
        maskWidth: 8,
        maskHeight: 8,
      ),
      person(width: 0.4),
      outWidth: 60,
    )!;
    int alphaAtFraction(double f) {
      final int y = (shot.height * f).round().clamp(0, shot.height - 1);
      return shot.rgba[(y * shot.width + shot.width ~/ 2) * 4 + 3];
    }
    // Верх снимка (шорты) — непрозрачный, низ (ноги) — прозрачный.
    expect(alphaAtFraction(0.2), 255);
    expect(alphaAtFraction(0.95), 0);
  });

  test('вещь вырезается из кадра по маске человека, без зеркала', () {
    // Кадр 40×80 (BGRA, без поворота): слева красное, справа синее.
    const int w = 40, h = 80;
    final Uint8List bgra = Uint8List(w * h * 4);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        bgra.setAll((y * w + x) * 4,
            x < w / 2 ? const [0, 0, 255, 255] : const [255, 0, 0, 255]);
      }
    }
    final GarmentScan scan = GarmentScan(isBottom: false);
    final ScanShot shot = scan.cut(
      ScanFrame(
        planes: [bgra],
        bytesPerRow: const [w * 4],
        bytesPerPixel: const [4],
        width: w,
        height: h,
        rotation: 0,
        mirror: true,
        bgra: true,
        // Человек — всё, кроме правой четверти кадра.
        mask: [for (int y = 0; y < 8; y++) for (int x = 0; x < 8; x++) x < 6 ? 1.0 : 0.0],
        maskWidth: 8,
        maskHeight: 8,
      ),
      person(width: 0.4),
      outWidth: 60,
    )!;
    expect(shot.width, 60);
    expect(shot.anchors.centerX, closeTo(30, 0.5));
    expect(shot.anchors.hipY, greaterThan(shot.anchors.shoulderY));
    // Снимок не зеркальный: красная половина кадра — слева.
    final int row = shot.anchors.shoulderY.round() * shot.width * 4;
    expect(shot.rgba[row + 5 * 4], 255); // красный слева
    expect(shot.rgba[row + 5 * 4 + 3], 255); // непрозрачно (человек)
  });

  test('отсканированная примерка сохраняется и находится по товару', () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final Directory temp = Directory.systemTemp.createTempSync('scan_test');
    addTearDown(() => temp.deleteSync(recursive: true));
    final AppDatabase database = AppDatabase.withPath(inMemoryDatabasePath);
    final TryOnScanRepository scans =
        LocalTryOnScanRepository(database, root: () async => temp);
    // Товары есть в базе.
    final AppDependencies deps = AppDependencies.local(
      database,
      sessionStorage: InMemorySessionStorage(),
      aiKeyStore: InMemoryAiKeyStore(),
      preferencesRepository: InMemoryPreferencesRepository(),
    );
    final int productId = (await deps.productRepository.getProducts()).first.id!;
    expect(await scans.forProduct(productId), isNull);
    const ScanAnchors anchors =
        ScanAnchors(shoulderY: 20, hipY: 90, centerX: 50, span: 70, hipSpan: 60);
    await scans.save(
      productId,
      frontPng: Uint8List.fromList([1, 2, 3]),
      front: anchors,
      backPng: Uint8List.fromList([4, 5, 6]),
      back: anchors,
    );
    final ScanRecord record = (await scans.forProduct(productId))!;
    expect(File(record.frontPath).existsSync(), isTrue);
    expect(record.backPath, isNotNull);
    expect(record.front.span, 70);
  });
}
