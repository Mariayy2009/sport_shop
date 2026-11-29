import 'dart:isolate';
import 'dart:typed_data';

import 'body_shading.dart';
import 'garment_scan.dart';

/// Кадр камеры → картинка RGBA в том виде, как её видит покупатель
/// (вертикально, у фронтальной камеры — зеркально). Из неё и слоя
/// одежды собирается фото примерки — без кнопок, размеров и товаров.
class TryOnPhoto {
  TryOnPhoto._();

  /// Возвращает пиксели и размер. Считается в отдельном потоке.
  static Future<(Uint8List, int, int)> frameToRgba(ScanFrame frame, {int maxWidth = 720}) =>
      Isolate.run(() => convert(frame, maxWidth: maxWidth));

  static (Uint8List, int, int) convert(ScanFrame frame, {int maxWidth = 720}) {
    final bool sideways = frame.rotation == 90 || frame.rotation == 270;
    final int uw = sideways ? frame.height : frame.width;
    final int uh = sideways ? frame.width : frame.height;
    final int w = uw < maxWidth ? uw : maxWidth;
    final int h = (uh * w / uw).round();
    final Uint8List rgba = Uint8List(w * h * 4);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final double fx = (x + 0.5) / w;
        final double ux = (frame.mirror ? 1 - fx : fx) * uw;
        final double uy = (y + 0.5) / h * uh;
        final (int sx, int sy) =
            BodyShading.sensorPoint(ux, uy, frame.rotation, frame.width, frame.height);
        final List<int>? rgb = BodyShading.rgbAt(
          frame.planes, frame.bytesPerRow, frame.bytesPerPixel,
          frame.width, frame.height, sx, sy, frame.bgra,
        );
        final int i = (y * w + x) * 4;
        if (rgb != null) {
          rgba[i] = rgb[0];
          rgba[i + 1] = rgb[1];
          rgba[i + 2] = rgb[2];
        }
        rgba[i + 3] = 255;
      }
    }
    return (rgba, w, h);
  }
}
