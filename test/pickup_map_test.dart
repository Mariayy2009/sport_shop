import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sport_shop/core/constants/kz_delivery.dart';
import 'package:sport_shop/screens/cart/city_map_screen.dart';
import 'package:sport_shop/screens/cart/pickup_map_screen.dart';

void main() {
  testWidgets('карта самовывоза: метки пунктов и выбор', (tester) async {
    final KzCity city = KzDelivery.astana;
    await tester.pumpWidget(MaterialApp(home: PickupMapScreen(city: city)));
    await tester.pump();
    expect(find.byIcon(Icons.location_on), findsNWidgets(city.points.length));
    expect(find.text(city.points.first.address), findsOneWidget);
    await tester.tap(find.byIcon(Icons.location_on).last, warnIfMissed: false);
    await tester.pump();
    expect(find.text('Забрать здесь'), findsOneWidget);
  });

  testWidgets('карта Казахстана: город выбирается касанием метки', (tester) async {
    KzCity? picked;
    await tester.pumpWidget(MaterialApp(
      home: Builder(
        builder: (context) => TextButton(
          onPressed: () async => picked = await CityMapScreen.open(context, KzDelivery.astana),
          child: const Text('open'),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('Алматы'), findsOneWidget);
    await tester.tap(find.text('Алматы'), warnIfMissed: false);
    await tester.pump();
    expect(find.text('г. Алматы'), findsOneWidget);
    await tester.tap(find.text('Доставить сюда'));
    await tester.pumpAndSettle();
    expect(picked?.name, 'Алматы');
  });
}
