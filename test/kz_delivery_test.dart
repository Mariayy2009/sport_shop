import 'package:flutter_test/flutter_test.dart';
import 'package:sport_shop/core/constants/kz_delivery.dart';
import 'package:sport_shop/models/enums.dart';
import 'package:sport_shop/state/order_state.dart';

void main() {
  test(
      'доставка по Казахстану: Астана — завтра за 300 ₸, дальше — по расстоянию',
      () {
    final KzCity astana = KzDelivery.astana;
    final KzCity almaty = KzDelivery.byName('Алматы')!;
    expect(astana.courierPrice, 300);
    expect(astana.term, 'завтра');
    expect(almaty.distanceKm, inInclusiveRange(900, 1050));
    expect(almaty.courierPrice, 2000);
    expect(almaty.days, greaterThan(2));
    expect(OrderState.deliveryPrice(DeliveryMethod.pickup, almaty), 0);
    expect(OrderState.deliveryPrice(DeliveryMethod.courier, almaty), 2000);
    for (final KzCity city in KzDelivery.cities) {
      expect(city.points, isNotEmpty, reason: city.name);
    }
  });

  test('геолокация: ближайший город и ближайший пункт самовывоза', () {
    // Медеу под Алматы.
    expect(KzDelivery.nearestCity(43.157, 77.059).name, 'Алматы');
    // Левый берег Астаны — пункт в ТРЦ на Мангилик Ел.
    final PickupPoint point =
        KzDelivery.nearestPoint(KzDelivery.astana, 51.09, 71.42);
    expect(point.address, contains('Мангилик Ел'));
  });
}
