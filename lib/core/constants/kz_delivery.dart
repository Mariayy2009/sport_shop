import 'dart:math' as math;

/// Пункт самовывоза магазина в городе.
class PickupPoint {
  const PickupPoint(this.address, this.lat, this.lng,
      {this.hours = 'ежедневно 10:00–22:00'});

  final String address;
  final double lat;
  final double lng;
  final String hours;
}

/// Город доставки: координаты центра и пункты самовывоза.
class KzCity {
  const KzCity(this.name, this.lat, this.lng, this.points);

  final String name;
  final double lat;
  final double lng;
  final List<PickupPoint> points;

  /// Расстояние от склада в Астане, км.
  double get distanceKm => KzDelivery.distanceKm(
      KzDelivery.warehouse.lat, KzDelivery.warehouse.lng, lat, lng);

  bool get isLocal => distanceKm < 30;

  /// Курьер: по Астане — как раньше, в другие города — по расстоянию.
  double get courierPrice => isLocal
      ? KzDelivery.localCourierPrice
      : 1000 + (distanceKm / 500).ceil() * 500;

  /// Самовывоз из пункта магазина — бесплатно в любом городе.
  double get pickupPrice => 0;

  /// Срок в днях: по Астане завтра, дальше — день на каждые 600 км.
  int get days => isLocal ? 1 : 1 + (distanceKm / 600).ceil();

  String get term => days == 1 ? 'завтра' : '$days–${days + 1} дня';
}

/// Доставка по городам Казахстана. Склад — в Астане, цена и срок
/// считаются по расстоянию; пункты самовывоза — демо-точки магазина.
class KzDelivery {
  KzDelivery._();

  static const double localCourierPrice = 300;

  static const KzCity warehouse = astana;

  static const KzCity astana = KzCity('Астана', 51.1694, 71.4491, [
    PickupPoint('пр. Мангилик Ел, 55, ТРЦ «Sport City»', 51.0890, 71.4160),
    PickupPoint('ул. Кенесары, 40', 51.1660, 71.4300),
    PickupPoint('пр. Республики, 24', 51.1770, 71.4410,
        hours: 'пн–сб 09:00–20:00'),
  ]);

  static const List<KzCity> cities = [
    astana,
    KzCity('Алматы', 43.2389, 76.8897, [
      PickupPoint('пр. Абая, 109', 43.2390, 76.8890),
      PickupPoint('ул. Толе би, 180', 43.2500, 76.8650),
      PickupPoint('пр. Аль-Фараби, 77', 43.2180, 76.9280),
    ]),
    KzCity('Шымкент', 42.3417, 69.5901, [
      PickupPoint('пр. Тауке хана, 35', 42.3200, 69.5950),
      PickupPoint('ул. Байтурсынова, 12', 42.3450, 69.6100),
    ]),
    KzCity('Караганда', 49.8047, 73.1094, [
      PickupPoint('пр. Бухар-Жырау, 59', 49.8030, 73.0890),
      PickupPoint('ул. Ерубаева, 33', 49.8040, 73.1050),
    ]),
    KzCity('Актобе', 50.2839, 57.1670,
        [PickupPoint('пр. Абилкайыр хана, 52', 50.2850, 57.1650)]),
    KzCity('Тараз', 42.9000, 71.3667,
        [PickupPoint('ул. Толе би, 50', 42.8990, 71.3700)]),
    KzCity('Павлодар', 52.2873, 76.9674,
        [PickupPoint('ул. Сатпаева, 60', 52.2850, 76.9600)]),
    KzCity('Усть-Каменогорск', 49.9483, 82.6275,
        [PickupPoint('ул. Казахстан, 70', 49.9480, 82.6250)]),
    KzCity('Семей', 50.4111, 80.2275,
        [PickupPoint('ул. Абая, 98', 50.4100, 80.2300)]),
    KzCity('Атырау', 47.1167, 51.8833,
        [PickupPoint('пр. Сатпаева, 15', 47.1100, 51.9000)]),
    KzCity('Костанай', 53.2144, 63.6246,
        [PickupPoint('ул. Алтынсарина, 117', 53.2150, 63.6250)]),
    KzCity('Кызылорда', 44.8488, 65.4823,
        [PickupPoint('ул. Желтоксан, 20', 44.8480, 65.4900)]),
    KzCity('Уральск', 51.2333, 51.3667,
        [PickupPoint('пр. Достык, 180', 51.2300, 51.3700)]),
    KzCity('Петропавловск', 54.8667, 69.1500,
        [PickupPoint('ул. Конституции, 25', 54.8700, 69.1450)]),
    KzCity('Актау', 43.6500, 51.1500,
        [PickupPoint('мкр. 14, здание 1', 43.6550, 51.1600)]),
    KzCity('Туркестан', 43.3000, 68.2500,
        [PickupPoint('пр. Тауке хана, 1', 43.2970, 68.2700)]),
    KzCity('Кокшетау', 53.2833, 69.4000,
        [PickupPoint('ул. Абая, 96', 53.2850, 69.3900)]),
    KzCity('Талдыкорган', 45.0167, 78.3667,
        [PickupPoint('ул. Тауелсиздик, 75', 45.0150, 78.3750)]),
  ];

  static KzCity? byName(String? name) {
    for (final KzCity city in cities) {
      if (city.name == name) return city;
    }
    return null;
  }

  /// Ближайший город к точке (по геолокации телефона).
  static KzCity nearestCity(double lat, double lng) => cities.reduce((a, b) =>
      distanceKm(lat, lng, a.lat, a.lng) <= distanceKm(lat, lng, b.lat, b.lng)
          ? a
          : b);

  /// Ближайший пункт самовывоза в городе.
  static PickupPoint nearestPoint(KzCity city, double lat, double lng) =>
      city.points.reduce((a, b) => distanceKm(lat, lng, a.lat, a.lng) <=
              distanceKm(lat, lng, b.lat, b.lng)
          ? a
          : b);

  /// Расстояние по поверхности Земли (формула гаверсинусов), км.
  static double distanceKm(double lat1, double lng1, double lat2, double lng2) {
    const double r = 6371;
    double rad(double d) => d * math.pi / 180;
    final double dLat = rad(lat2 - lat1);
    final double dLng = rad(lng2 - lng1);
    final double a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(rad(lat1)) *
            math.cos(rad(lat2)) *
            math.pow(math.sin(dLng / 2), 2);
    return 2 * r * math.asin(math.sqrt(a));
  }
}
