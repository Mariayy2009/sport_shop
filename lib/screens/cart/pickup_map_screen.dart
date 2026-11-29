import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_sizes.dart';
import '../../core/constants/kz_delivery.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_messages.dart';
import '../../services/location_service.dart';
import '../../widgets/custom_button.dart';

/// Карта пунктов самовывоза в городе (OpenStreetMap, без ключей и
/// платных сервисов). Возвращает выбранный пункт.
class PickupMapScreen extends StatefulWidget {
  const PickupMapScreen({super.key, required this.city, this.selected});

  final KzCity city;
  final PickupPoint? selected;

  static Future<PickupPoint?> open(
          BuildContext context, KzCity city, PickupPoint? selected) =>
      Navigator.of(context).push<PickupPoint>(MaterialPageRoute(
        builder: (context) => PickupMapScreen(city: city, selected: selected),
      ));

  @override
  State<PickupMapScreen> createState() => _PickupMapScreenState();
}

class _PickupMapScreenState extends State<PickupMapScreen> {
  final MapController _map = MapController();
  late PickupPoint _selected = widget.selected ?? widget.city.points.first;
  LatLng? _me;
  bool _locating = false;

  Future<void> _locate() async {
    setState(() => _locating = true);
    final (double, double)? here = await const LocationService()
        .current(onError: (m) => AppMessages.showWarning(context, m));
    if (!mounted) return;
    setState(() => _locating = false);
    if (here == null) return;
    final PickupPoint nearest =
        KzDelivery.nearestPoint(widget.city, here.$1, here.$2);
    final double km =
        KzDelivery.distanceKm(here.$1, here.$2, nearest.lat, nearest.lng);
    setState(() {
      _me = LatLng(here.$1, here.$2);
      _selected = nearest;
    });
    _map.move(LatLng(nearest.lat, nearest.lng), 13);
    AppMessages.showInfo(
      context,
      km > 100
          ? 'Вы далеко от г. ${widget.city.name} — выбран центральный пункт'
          : 'Ближайший пункт — ${km < 1 ? '${(km * 1000).round()} м' : '${km.toStringAsFixed(1)} км'} от вас',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('Самовывоз · ${widget.city.name}')),
      body: Column(
        children: [
          Expanded(
            child: FlutterMap(
              mapController: _map,
              options: MapOptions(
                initialCenter: LatLng(_selected.lat, _selected.lng),
                initialZoom: 12,
                // Все пункты города сразу видны на экране.
                initialCameraFit: widget.city.points.length < 2
                    ? null
                    : CameraFit.coordinates(
                        coordinates: [
                          for (final PickupPoint p in widget.city.points)
                            LatLng(p.lat, p.lng),
                        ],
                        padding: const EdgeInsets.all(56),
                        maxZoom: 14,
                      ),
              ),
              children: [
                TileLayer(
                  urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                  userAgentPackageName: 'kz.astanait.sport_shop',
                ),
                MarkerLayer(
                  markers: [
                    for (final PickupPoint point in widget.city.points)
                      Marker(
                        point: LatLng(point.lat, point.lng),
                        width: 44,
                        height: 44,
                        alignment: Alignment.topCenter,
                        child: GestureDetector(
                          onTap: () => setState(() => _selected = point),
                          child: Icon(
                            Icons.location_on,
                            size: 44,
                            color: point == _selected
                                ? AppColors.logoRed
                                : AppColors.black,
                          ),
                        ),
                      ),
                    if (_me case final LatLng me)
                      Marker(
                        point: me,
                        width: 22,
                        height: 22,
                        child: Container(
                          decoration: BoxDecoration(
                            color: AppColors.accent,
                            shape: BoxShape.circle,
                            border:
                                Border.all(color: AppColors.white, width: 3),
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
                    Text(_selected.address,
                        style: AppTextStyles.body
                            .copyWith(fontWeight: FontWeight.w700)),
                    Text('${_selected.hours} · бесплатно · ${widget.city.term}',
                        style: AppTextStyles.caption),
                    const SizedBox(height: AppSizes.s),
                    OutlinedButton.icon(
                      onPressed: _locating ? null : _locate,
                      icon: _locating
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.my_location),
                      label: const Text('Ближайший ко мне'),
                    ),
                    const SizedBox(height: AppSizes.s),
                    CustomButton(
                      text: 'Забрать здесь',
                      onPressed: () => Navigator.of(context).pop(_selected),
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
