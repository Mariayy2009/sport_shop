import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sport_shop/core/di/app_dependencies.dart';
import 'package:sport_shop/core/errors/app_exception.dart';
import 'package:sport_shop/data/database/app_database.dart';
import 'package:sport_shop/data/datasources/local/session_local_datasource.dart';
import 'package:sport_shop/data/repositories/try_on_repository.dart';
import 'package:sport_shop/models/product.dart';
import 'package:sport_shop/models/try_on.dart';
import 'package:sport_shop/services/assistant/ai_key_store.dart';
import 'package:sport_shop/services/media_storage.dart';
import 'package:sport_shop/services/try_on/body_pose.dart';
import 'package:sport_shop/services/try_on/body_shading.dart';
import 'package:sport_shop/services/try_on/garment_color.dart';
import 'package:sport_shop/services/try_on/garment_mesh.dart';
import 'package:sport_shop/services/try_on/photo_try_on_service.dart';
import 'package:sport_shop/state/try_on_controller.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Минимальный «JPEG»: подпись формата и нужный размер файла.
Uint8List fakeJpeg([int size = 4096]) =>
    Uint8List(size)..setAll(0, const [0xFF, 0xD8, 0xFF, 0xE0]);

/// Хранилище фото, которое кладёт настоящий файл во временную папку.
class TempMediaStorage implements MediaStorage {
  TempMediaStorage(this.folder, {this.bytes});

  final Directory folder;
  final Uint8List? bytes;
  final List<String> deleted = [];
  int _counter = 0;

  @override
  Future<String?> pickAndSave({
    required int userId,
    required PhotoKind kind,
    required PhotoSource source,
  }) async {
    final File file = File('${folder.path}/${kind.name}_${++_counter}.jpg');
    await file.writeAsBytes(bytes ?? fakeJpeg());
    return file.path;
  }

  @override
  Future<void> delete(String? path) async {
    if (path == null) return;
    deleted.add(path);
    final File file = File(path);
    if (file.existsSync()) await file.delete();
  }
}

/// Поза человека в кадре: плечи на 0.3, бёдра на 0.55, колени на 0.74.
BodyPose standing({double shift = 0}) => BodyPose({
      BodyJoint.leftShoulder: BodyPoint(0.39 + shift, 0.30),
      BodyJoint.rightShoulder: BodyPoint(0.61 + shift, 0.30),
      BodyJoint.leftElbow: BodyPoint(0.34 + shift, 0.43),
      BodyJoint.rightElbow: BodyPoint(0.66 + shift, 0.43),
      BodyJoint.leftWrist: BodyPoint(0.33 + shift, 0.55),
      BodyJoint.rightWrist: BodyPoint(0.67 + shift, 0.55),
      BodyJoint.leftHip: BodyPoint(0.43 + shift, 0.55),
      BodyJoint.rightHip: BodyPoint(0.57 + shift, 0.55),
      BodyJoint.leftKnee: BodyPoint(0.42 + shift, 0.74),
      BodyJoint.rightKnee: BodyPoint(0.58 + shift, 0.74),
      BodyJoint.leftAnkle: BodyPoint(0.42 + shift, 0.92),
      BodyJoint.rightAnkle: BodyPoint(0.58 + shift, 0.92),
    });

void main() {
  // Фото товаров читаются из ресурсов приложения.
  TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase database;
  late AppDependencies deps;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    database = AppDatabase.withPath(inMemoryDatabasePath);
    deps = AppDependencies.local(
      database,
      sessionStorage: InMemorySessionStorage(),
      aiKeyStore: InMemoryAiKeyStore(),
      tryOnRepository: InMemoryTryOnRepository(),
    );
    await database.database;
  });

  tearDown(() => database.close());

  Future<Product> product(String name) async {
    final List<Product> all = await deps.productRepository.getProducts();
    return all.firstWhere((item) => item.name == name);
  }

  group('Какие товары можно примерить', () {
    test('одежда: категория для фото и 3D-модель для камеры', () async {
      final TryOnSupport tee = TryOnSupport.of(await product('Беговая футболка'));
      expect(tee.category, TryOnCategory.tops);
      expect(tee.shape, GarmentShape.tshirt);

      // Игровая форма с номерами и надписями не примеряется.
      for (final String name in ['Волейбольная форма', 'Баскетбольная форма']) {
        final TryOnSupport uniform = TryOnSupport.of(await product(name));
        expect(uniform.any, isFalse, reason: name);
        expect(uniform.reason, contains('форму'));
      }

      expect(TryOnSupport.of(await product('Шорты волейбольные')).shape,
          GarmentShape.shorts);
      expect(TryOnSupport.of(await product('Штаны Adidas')).category,
          TryOnCategory.bottoms);
      expect(TryOnSupport.of(await product('Тайтсы беговые')).shape,
          GarmentShape.pants);
    });

    test('обувь, инвентарь и аксессуары — с понятным объяснением', () async {
      for (final String name in const [
        'Кроссовки для бега',
        'Гиря 8 кг',
        'Бутылка для тренировок',
        'Наколенники волейбольные',
      ]) {
        final TryOnSupport support = TryOnSupport.of(await product(name));
        expect(support.any, isFalse, reason: name);
        expect(support.reason, isNotEmpty, reason: name);
      }
      expect(TryOnSupport.of(await product('Кроссовки для бега')).reason,
          contains('Обувь'));
    });

    test('купальник — только по фотографии', () async {
      final TryOnSupport swimsuit =
          TryOnSupport.of(await product('Спортивный купальник'));
      expect(swimsuit.photo, isTrue);
      expect(swimsuit.live, isFalse);
      expect(swimsuit.category, TryOnCategory.onePieces);
    });
  });

  group('3D-модели одежды', () {
    test('все модели читаются и лёгкие для телефона', () {
      for (final GarmentShape shape in GarmentShape.values) {
        final GarmentMesh mesh =
            GarmentMesh.fromGlb(File(shape.assetPath).readAsBytesSync());
        expect(mesh.parts, isNotEmpty, reason: shape.name);
        expect(mesh.triangleCount, lessThan(1000), reason: shape.name);
        for (final GarmentPart part in mesh.parts) {
          expect(part.normals.length, part.positions.length);
          expect(part.indices.every((index) => index < part.vertexCount), isTrue);
        }
      }
      final GarmentMesh pants =
          GarmentMesh.fromGlb(File(GarmentShape.pants.assetPath).readAsBytesSync());
      expect(pants.parts.map((part) => part.name),
          containsAll(['waist', 'leg_l', 'leg_r', 'shin_l', 'shin_r']));
    });

    test('не GLB — понятная ошибка', () {
      expect(() => GarmentMesh.fromGlb(Uint8List(40)), throwsFormatException);
    });
  });

  group('Посадка по позе', () {
    test('торс садится от плеч к бёдрам и следует за человеком', () {
      final Map<String, BoneFrame> frames = BodyRig.frames(standing(), 1000, 1000);
      final BoneFrame torso = frames['torso']!;
      // Начало — середина плеч, ось y ведёт к середине бёдер.
      expect(torso.origin.x, closeTo(500, 0.5));
      expect(torso.origin.y, closeTo(300, 0.5));
      final Vec3 hips = torso.apply(0, -1, 0);
      expect(hips.x, closeTo(500, 0.5));
      expect(hips.y, closeTo(550, 0.5));
      // Ширина одежды чуть больше расстояния между суставами плеч.
      expect(torso.ax.length, greaterThan(220));

      final BoneFrame moved = BodyRig.frames(standing(shift: 0.1), 1000, 1000)['torso']!;
      expect(moved.origin.x, closeTo(600, 0.5));
    });

    test('рукава и штанины привязаны к своим суставам', () {
      final Map<String, BoneFrame> frames = BodyRig.frames(standing(), 1000, 1000);
      expect(frames.keys, containsAll([
        'sleeve_l', 'sleeve_r', 'forearm_l', 'forearm_r',
        'leg_l', 'leg_r', 'shin_l', 'shin_r', 'waist',
      ]));
      final BoneFrame sleeve = frames['sleeve_l']!;
      // Левый рукав: от левого плеча (390, 300) к левому локтю (340, 430).
      expect(sleeve.origin.x, closeTo(390, 0.5));
      final Vec3 elbow = sleeve.apply(0, 1, 0);
      expect(elbow.x, closeTo(340, 0.5));
      expect(elbow.y, closeTo(430, 0.5));
    });

    test('зеркальное изображение не выворачивает одежду', () {
      final BodyPose mirrored = BodyPose({
        for (final MapEntry<BodyJoint, BodyPoint> entry in standing().joints.entries)
          entry.key: BodyPoint(1 - entry.value.x, entry.value.y),
      });
      final Map<String, BoneFrame> frames = BodyRig.frames(mirrored, 1000, 1000);
      expect(frames['torso']!.ax.x, greaterThan(0));
      // «Левый» рукав одежды — тот, что левее на экране.
      expect(frames['sleeve_l']!.origin.x, lessThan(frames['sleeve_r']!.origin.x));
    });

    test('без плеч одежда не рисуется; без бёдер нет торса', () {
      expect(BodyRig.frames(const BodyPose({}), 100, 100), isEmpty);
      final BodyPose noHips = BodyPose({
        BodyJoint.leftShoulder: const BodyPoint(0.4, 0.3),
        BodyJoint.rightShoulder: const BodyPoint(0.6, 0.3),
        BodyJoint.leftHip: const BodyPoint(0.45, 0.55, 0, 0.1),
      });
      expect(BodyRig.frames(noHips, 100, 100).containsKey('torso'), isFalse);
      expect(noHips.hasTorso, isFalse);
    });

    test('сглаживание убирает дрожание между кадрами', () {
      final BodyPose smooth =
          standing(shift: 0.1).smoothedFrom(standing(), 0.5);
      expect(smooth[BodyJoint.leftShoulder]!.x, closeTo(0.44, 1e-9));
    });
  });

  test('цвет вещи по фото: тёмный фон не делает вещь коричневой', () {
    // Жёлтая майка в центре, вокруг чёрный фон (как на фото товара).
    const int side = 20;
    final Uint8List rgba = Uint8List(side * side * 4);
    for (int y = 0; y < side; y++) {
      for (int x = 0; x < side; x++) {
        final bool shirt = x > 4 && x < 15 && y > 3 && y < 17;
        rgba.setAll((y * side + x) * 4,
            shirt ? const [235, 180, 30, 255] : const [25, 25, 28, 255]);
      }
    }
    final color = GarmentColor.dominant(rgba, side, side);
    expect((color.r * 255).round(), 235);
    expect((color.g * 255).round(), 180);
  });

  test('цвет вещи по фото: белая вещь на тёмном фоне остаётся белой', () {
    const int side = 20;
    final Uint8List rgba = Uint8List(side * side * 4);
    for (int y = 0; y < side; y++) {
      for (int x = 0; x < side; x++) {
        final bool belt = y == 10 && x > 5 && x < 14;
        final bool kimono = x > 3 && x < 16 && y > 2 && y < 18;
        rgba.setAll((y * side + x) * 4, belt
            ? const [230, 110, 20, 255]
            : kimono ? const [240, 240, 236, 255] : const [40, 40, 45, 255]);
      }
    }
    final color = GarmentColor.dominant(rgba, side, side);
    expect((color.r * 255).round(), greaterThan(220));
    expect((color.b * 255).round(), greaterThan(220));
  });

  test('свет кадра: поворот датчика и зеркало фронтальной камеры', () {
    // Кадр датчика 40×20 (горизонтальный), поворот 270°, как у фронтальной
    // камеры Android. Яркое пятно в точке датчика (x=35, y=5).
    const int w = 40, h = 20;
    final Uint8List luma = Uint8List(w * h)..fillRange(0, w * h, 60);
    for (int y = 3; y < 8; y++) {
      for (int x = 33; x < 38; x++) {
        luma[y * w + x] = 240;
      }
    }
    // 270°: точка датчика (x, y) → вертикальный кадр (y, W − 1 − x) = (5, 4),
    // то есть слева сверху; с зеркалом — справа сверху.
    final BodyShading shading = BodyShading.fromFrame(
      luma: luma, frameWidth: w, frameHeight: h, bytesPerRow: w,
      rotation: 270, mirror: true,
    );
    int brightest = 0, at = 0;
    for (int i = 0; i < shading.width * shading.height; i++) {
      if (shading.rgba[i * 4] > brightest) {
        brightest = shading.rgba[i * 4];
        at = i;
      }
    }
    final double fx = (at % shading.width) / shading.width;
    final double fy = (at ~/ shading.width) / shading.height;
    expect(fx, greaterThan(0.6));
    expect(fy, lessThan(0.25));
    expect(BodyShading.sensorPoint(5, 4, 270, w, h), (35, 5));
    expect(BodyShading.sensorPoint(5, 4, 90, w, h), (4, 14));
  });

  test('предупреждения сервера о медленной работе', () {
    final TryOnJobStatus job = TryOnJobStatus.fromJson({
      'state': 'running',
      'step': 1,
      'total_steps': 4,
      'warnings': ['мало памяти', 7],
    });
    expect(job.warnings, ['мало памяти']);
    expect(TryOnServerStatus.fromJson({'model_ready': true}).warnings, isEmpty);
  });

  test('цвет кожи с лица: кадр NV21 переводится в RGB', () {
    // Кадр 40×20 NV21: яркость 150, цветность U=110, V=160 везде.
    const int w = 40, h = 20;
    final Uint8List frame = Uint8List(w * h * 3 ~/ 2)..fillRange(0, w * h, 150);
    for (int i = w * h; i < frame.length; i += 2) {
      frame[i] = 160; // V
      frame[i + 1] = 110; // U
    }
    final Color? skin = BodyShading.skinColor(
      planes: [frame],
      bytesPerRow: const [w],
      bytesPerPixel: const [1],
      frameWidth: w,
      frameHeight: h,
      rotation: 270,
      mirror: true,
      bgra: false,
      noseX: 0.5,
      noseY: 0.3,
    );
    expect((skin!.r * 255).round(), closeTo(195, 1));
    expect((skin.g * 255).round(), closeTo(133, 1));
    expect((skin.b * 255).round(), closeTo(118, 1));
  });

  group('Сервис примерки по фото', () {
    test('адрес сервера', () {
      expect(PhotoTryOnService.normalizeUrl('192.168.1.5'), 'http://192.168.1.5:8000');
      expect(PhotoTryOnService.normalizeUrl(' 10.0.2.2:9000 '), 'http://10.0.2.2:9000');
      expect(PhotoTryOnService.normalizeUrl('http://laptop.local:8000/'),
          'http://laptop.local:8000');
      expect(PhotoTryOnService.normalizeUrl(''), isNull);
      expect(PhotoTryOnService.normalizeUrl('ftp://x'), isNull);
    });

    test('проверка изображений', () {
      expect(PhotoTryOnService.validateImage(fakeJpeg()), isNull);
      expect(PhotoTryOnService.validateImage(Uint8List(10)), contains('маленький'));
      expect(PhotoTryOnService.validateImage(Uint8List(5000)), contains('JPG'));
      expect(PhotoTryOnService.validateImage(fakeJpeg(16 * 1024 * 1024)),
          contains('15 МБ'));
    });

    test('состояние сервера', () async {
      final PhotoTryOnService ready = PhotoTryOnService(MockClient((request) async {
        expect(request.url.path, '/health');
        return http.Response(
          jsonEncode({'model_ready': true, 'device': 'cpu', 'seconds_per_step': 21.5}),
          200,
        );
      }));
      final TryOnServerStatus status = await ready.health('http://x:8000');
      expect(status.reachable && status.modelReady, isTrue);
      expect(status.secondsPerStep, 21.5);

      final PhotoTryOnService offline = PhotoTryOnService(
        MockClient((request) async => throw const SocketException('нет сети')),
      );
      final TryOnServerStatus down = await offline.health('http://x:8000');
      expect(down.reachable, isFalse);
      expect(down.message, contains('Wi-Fi'));
    });

    test('ошибка сервера показывается текстом из ответа', () async {
      final PhotoTryOnService service = PhotoTryOnService(MockClient((request) async =>
          http.Response.bytes(utf8.encode(jsonEncode({'detail': 'Фото человека: файл пустой'})), 400)));
      await expectLater(
        service.submit('http://x:8000',
            person: fakeJpeg(), garment: fakeJpeg(), category: TryOnCategory.tops),
        throwsA(isA<AppException>().having((e) => e.message, 'message', 'Фото человека: файл пустой')),
      );
    });
  });

  group('Примерка по фото: полный сценарий', () {
    late Directory temp;

    setUp(() => temp = Directory.systemTemp.createTempSync('try_on_test'));
    tearDown(() => temp.deleteSync(recursive: true));

    /// Сервер-заглушка: принимает задание, два раза отвечает «идёт»,
    /// затем «готово» и отдаёт картинку.
    MockClient fakeServer(List<String> calls) {
      int polls = 0;
      return MockClient((request) async {
        calls.add('${request.method} ${request.url.path}');
        final String path = request.url.path;
        if (path == '/health') {
          return http.Response(jsonEncode({'model_ready': true, 'device': 'cpu'}), 200);
        }
        if (path == '/tryon') {
          final String body = latin1.decode(request.bodyBytes);
          expect(body, contains('name="category"'));
          expect(body, contains('tops'));
          expect(body, contains('name="person"'));
          expect(body, contains('name="garment"'));
          return http.Response(jsonEncode({'job_id': 'job1', 'total_steps': 20}), 200);
        }
        if (path == '/jobs/job1' && request.method == 'GET') {
          polls++;
          return http.Response(
            jsonEncode(polls < 3
                ? {'state': 'running', 'step': polls * 5, 'total_steps': 20}
                : {'state': 'done', 'step': 20, 'total_steps': 20}),
            200,
          );
        }
        if (path == '/jobs/job1/result') {
          return http.Response.bytes(fakeJpeg(8000), 200);
        }
        if (path == '/jobs/job1' && request.method == 'DELETE') {
          return http.Response('{"deleted":true}', 200);
        }
        return http.Response('{}', 404);
      });
    }

    test('фото → генерация → результат → сохранение → удаление', () async {
      final InMemoryTryOnRepository repository = InMemoryTryOnRepository();
      final List<String> calls = [];
      final TempMediaStorage storage = TempMediaStorage(temp);
      final TryOnController controller = TryOnController(
        repository,
        PhotoTryOnService(fakeServer(calls)),
        storage,
      );
      await controller.setUser(2);
      controller.selectProduct(await product('Беговая футболка'));

      expect(await controller.setServerUrl('192.168.1.5'), isNull);
      expect(controller.serverReady, isTrue);
      expect(repository.serverUrl, 'http://192.168.1.5:8000');

      await controller.pickPerson(PhotoSource.gallery);
      expect(controller.personPhoto, isNotNull);

      await controller.generate();
      expect(controller.error, isNull);
      expect(controller.phase, TryOnPhase.done);
      expect(controller.result!.length, 8000);
      // Результат забран — задание удалено с сервера.
      await Future<void>.delayed(Duration.zero);
      expect(calls, contains('DELETE /jobs/job1'));

      await controller.saveResult();
      expect(controller.saved.single.productId,
          (await product('Беговая футболка')).id);

      // Смена товара сбрасывает результат, но не фото.
      controller.selectProduct(await product('Штаны Adidas'));
      expect(controller.result, isNull);
      expect(controller.personPhoto, isNotNull);

      await controller.deleteAllPhotos();
      expect(controller.personPhoto, isNull);
      expect(controller.saved, isEmpty);
      expect(repository.personPhotos, isEmpty);
    }, timeout: const Timeout(Duration(seconds: 30)));

    test('отмена и новая примерка: старый опрос не мешает новому', () async {
      // Задание job1 «застряло» на первом шаге, job2 стоит в очереди и
      // потом готово. После отмены job1 экран должен показывать только job2.
      int submits = 0;
      int job2Polls = 0;
      final List<String> calls = [];
      final MockClient server = MockClient((request) async {
        final String path = request.url.path;
        calls.add('${request.method} $path');
        if (path == '/health') {
          return http.Response(jsonEncode({'model_ready': true}), 200);
        }
        if (path == '/tryon') {
          submits++;
          return http.Response(jsonEncode({'job_id': 'job$submits'}), 200);
        }
        if (request.method == 'DELETE') return http.Response('{}', 200);
        if (path == '/jobs/job1') {
          return http.Response(
              jsonEncode({'state': 'running', 'step': 1, 'total_steps': 6}), 200);
        }
        if (path == '/jobs/job2') {
          job2Polls++;
          return http.Response(
            jsonEncode(job2Polls < 3
                ? {'state': 'queued', 'total_steps': 6}
                : {'state': 'done', 'step': 6, 'total_steps': 6}),
            200,
          );
        }
        if (path == '/jobs/job2/result') {
          return http.Response.bytes(fakeJpeg(8000), 200);
        }
        return http.Response('{}', 404);
      });
      final TryOnController controller = TryOnController(
        InMemoryTryOnRepository(), PhotoTryOnService(server), TempMediaStorage(temp),
      );
      await controller.setUser(2);
      controller.selectProduct(await product('Беговая футболка'));
      await controller.setServerUrl('192.168.1.5');
      await controller.pickPerson(PhotoSource.gallery);

      final Future<void> first = controller.generate();
      // Ждём, пока job1 покажет «Шаг 1», и отменяем.
      while (controller.job?.step != 1) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
      await controller.cancel();
      expect(calls, contains('DELETE /jobs/job1'));

      final List<int> stepsSeen = [];
      controller.addListener(() {
        if (controller.job != null) stepsSeen.add(controller.job!.step);
      });
      await controller.generate();
      await first;
      expect(controller.phase, TryOnPhase.done);
      expect(controller.error, isNull);
      // Ни разу не мелькнул «Шаг 1» от отменённого job1.
      expect(stepsSeen, isNot(contains(1)));
    }, timeout: const Timeout(Duration(seconds: 40)));

    test('без сервера, фото или с обувью — понятная ошибка', () async {
      final TryOnController controller = TryOnController(
        InMemoryTryOnRepository(),
        PhotoTryOnService(fakeServer([])),
        TempMediaStorage(temp),
      );
      await controller.setUser(2);
      controller.selectProduct(await product('Кроссовки для бега'));
      await controller.generate();
      expect(controller.error, contains('нельзя примерить'));

      controller.selectProduct(await product('Беговая футболка'));
      await controller.generate();
      expect(controller.error, contains('адрес сервера'));

      await controller.setServerUrl('10.0.2.2');
      await controller.generate();
      expect(controller.error, contains('фотографию'));
    });

    test('не картинка — фото не принимается и удаляется', () async {
      final TempMediaStorage storage =
          TempMediaStorage(temp, bytes: Uint8List(5000));
      final TryOnController controller = TryOnController(
        InMemoryTryOnRepository(),
        PhotoTryOnService(fakeServer([])),
        storage,
      );
      await controller.setUser(2);
      await expectLater(
        controller.pickPerson(PhotoSource.camera),
        throwsA(isA<AppException>()),
      );
      expect(controller.personPhoto, isNull);
      expect(storage.deleted, hasLength(1));
    });
  });

  test('файлы примерок на устройстве: сохранение и удаление', () async {
    final Directory temp = Directory.systemTemp.createTempSync('try_on_repo');
    addTearDown(() => temp.deleteSync(recursive: true));
    final LocalTryOnRepository repository =
        LocalTryOnRepository(rootDirectory: () async => temp);
    final TryOnResult first = await repository.saveResult(5, 11, fakeJpeg());
    await Future<void>.delayed(const Duration(milliseconds: 5));
    await repository.saveResult(5, 12, fakeJpeg());
    final List<TryOnResult> saved = await repository.results(5);
    expect(saved.map((item) => item.productId), [12, 11]);
    expect(await repository.results(6), isEmpty);

    await repository.deleteResult(first);
    expect((await repository.results(5)).single.productId, 12);
  });
}
