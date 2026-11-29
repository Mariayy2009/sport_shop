import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sport_shop/core/utils/input_masks.dart';
import 'package:sport_shop/core/utils/validators.dart';
import 'package:sport_shop/services/try_on/garment_scan.dart';
import 'package:sport_shop/services/try_on/try_on_photo.dart';

String type(TextInputFormatter mask, String text) =>
    mask.formatEditUpdate(TextEditingValue.empty, TextEditingValue(text: text)).text;

void main() {
  test('телефон: только 11 цифр, сразу в формате +7 700 123 45 67', () {
    expect(type(KzPhoneMask(), '87001234567'), '+7 700 123 45 67');
    expect(type(KzPhoneMask(), '+7 700 123 45 67 89 0'), '+7 700 123 45 67');
    expect(type(KzPhoneMask(), '8700'), '+7 700');
    expect(Validators.phone(type(KzPhoneMask(), '87001234567')), isNull);
  });

  test('IBAN: заглавные, только буквы и цифры, не больше 20, группами по 4', () {
    expect(type(KzIbanMask(), 'kz69-9990-0000-0000-0001-999'), 'KZ69 9990 0000 0000 0001');
    expect(Validators.kzIban(type(KzIbanMask(), 'kz699990000000000001')), isNull);
  });

  test('ФИО полностью: фамилия и имя обязательны, только буквы', () {
    expect(Validators.fullName('Габдулина Мария Антониевна'), isNull);
    expect(Validators.fullName('Нұрланұлы Әлихан'), isNull);
    expect(Validators.fullName('Мария'), contains('полностью'));
    expect(Validators.fullName('Иванов 123'), contains('буквы'));
    expect(Validators.fullName(''), isNotNull);
  });

  test('фото примерки: кадр фронтальной камеры — зеркально, как на экране', () {
    // Кадр 4×2 BGRA без поворота: слева красный, справа синий.
    const int w = 4, h = 2;
    final Uint8List bgra = Uint8List(w * h * 4);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        bgra.setAll((y * w + x) * 4, x < 2 ? const [0, 0, 255, 255] : const [255, 0, 0, 255]);
      }
    }
    final (Uint8List rgba, int ow, int oh) = TryOnPhoto.convert(ScanFrame(
      planes: [bgra], bytesPerRow: const [w * 4], bytesPerPixel: const [4],
      width: w, height: h, rotation: 0, mirror: true, bgra: true,
    ));
    expect((ow, oh), (4, 2));
    // Зеркало: синий оказался слева.
    expect(rgba.sublist(0, 4), [0, 0, 255, 255]);
    expect(rgba.sublist(12, 16), [255, 0, 0, 255]);
  });
}
