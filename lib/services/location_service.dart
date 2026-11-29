import 'package:geolocator/geolocator.dart';

/// Где сейчас покупатель — для выбора города и ближайшего пункта
/// самовывоза. Координаты не сохраняются и никуда не отправляются.
class LocationService {
  const LocationService();

  /// (широта, долгота) или текст, почему не получилось.
  Future<(double, double)?> current(
      {void Function(String message)? onError}) async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        onError?.call('Включите геолокацию в настройках телефона');
        return null;
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        onError?.call('Нет доступа к геолокации — выберите город вручную');
        return null;
      }
      final Position position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 10),
        ),
      );
      return (position.latitude, position.longitude);
    } on Exception {
      onError?.call('Не удалось определить местоположение');
      return null;
    }
  }
}
