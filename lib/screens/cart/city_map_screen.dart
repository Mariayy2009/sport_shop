import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_sizes.dart';
import '../../core/constants/kz_delivery.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_messages.dart';
import '../../core/utils/formatters.dart';
import '../../widgets/custom_button.dart';

/// Карта Казахстана: покупатель сам выбирает город доставки — касанием
/// метки или любого места на карте (берётся ближайший город). Так можно
/// заказать посылку в другой город, а не туда, где находится телефон.
class CityMapScreen extends StatefulWidget {
  const CityMapScreen({super.key, required this.selected});

  final KzCity selected;

  static Future<KzCity?> open(BuildContext context, KzCity selected) =>
      Navigator.of(context).push<KzCity>(MaterialPageRoute(
        builder: (context) => CityMapScreen(selected: selected),
      ));

  @override
  State<CityMapScreen> createState() => _CityMapScreenState();
}

class _CityMapScreenState extends State<CityMapScreen> {
  late KzCity _city = widget.selected;

  /// Дальше этого от города касание не считается выбором.
  static const double _maxKm = 200;

  void _tapMap(LatLng at) {
    final KzCity nearest = KzDelivery.nearestCity(at.latitude, at.longitude);
    final double km = KzDelivery.distanceKm(
        at.latitude, at.longitude, nearest.lat, nearest.lng);
    if (km > _maxKm) {
      AppMessages.showInfo(context,
          'Здесь пока нет доставки. Ближайший город — ${nearest.name}, ${km.round()} км');
    }
    setState(() => _city = nearest);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Город доставки')),
      body: Column(
        children: [
          Expanded(
            child: FlutterMap(
              options: MapOptions(
                initialCameraFit: CameraFit.coordinates(
                  coordinates: [
                    for (final KzCity c in KzDelivery.cities)
                      LatLng(c.lat, c.lng),
                  ],
                  padding: const EdgeInsets.all(32),
                ),
                onTap: (_, at) => _tapMap(at),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'kz.astanait.sport_shop',
                ),
                MarkerLayer(
                  markers: [
                    for (final KzCity c in KzDelivery.cities)
                      Marker(
                        point: LatLng(c.lat, c.lng),
                        width: 110,
                        height: 64,
                        alignment: Alignment.topCenter,
                        child: GestureDetector(
                          onTap: () => setState(() => _city = c),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 4, vertical: 1),
                                color: c == _city
                                    ? AppColors.black
                                    : AppColors.white,
                                child: Text(
                                  c.name,
                                  style: AppTextStyles.caption.copyWith(
                                    color: c == _city
                                        ? AppColors.white
                                        : AppColors.black,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.location_on,
                                size: 26,
                                color: c == _city
                                    ? AppColors.logoRed
                                    : AppColors.black,
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
                const RichAttributionWidget(
                  attributions: [
                    TextSourceAttribution('© участники OpenStreetMap')
                  ],
                ),
              ],
            ),
          ),
          Material(
            color: AppColors.surface,
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(AppSizes.screenPadding),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text('г. ${_city.name}',
                        style: AppTextStyles.body
                            .copyWith(fontWeight: FontWeight.w700)),
                    Text(
                      'Курьер ${Formatters.price(_city.courierPrice)}, ${_city.term} · '
                      'самовывоз бесплатно (${_city.points.length})',
                      style: AppTextStyles.caption,
                    ),
                    const SizedBox(height: AppSizes.s),
                    CustomButton(
                      text: 'Доставить сюда',
                      onPressed: () => Navigator.of(context).pop(_city),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
