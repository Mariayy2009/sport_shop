import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_sizes.dart';
import '../../core/constants/kz_delivery.dart';
import '../../data/repositories/game_repository.dart';
import '../../models/coupon.dart';
import '../../core/errors/app_exception.dart';
import '../../core/routes/app_routes.dart';
import '../../core/routes/main_tab.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_messages.dart';
import '../../core/utils/input_masks.dart';
import '../../core/utils/formatters.dart';
import '../../core/utils/validators.dart';
import '../../models/cart_item.dart';
import '../../models/item_options.dart';
import '../../models/enums.dart';
import '../../models/order.dart';
import '../../models/user.dart';
import '../../state/auth_state.dart';
import '../../state/cart_state.dart';
import '../../state/order_state.dart';
import '../../widgets/app_card.dart';
import '../../widgets/app_scaffold.dart';
import '../../widgets/app_text_field.dart';
import '../../widgets/custom_button.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/summary_row.dart';
import '../../services/location_service.dart';
import 'pickup_map_screen.dart';

/// Оформление заказа (фрейм Figma «заказ»).
class CheckoutScreen extends StatefulWidget {
  const CheckoutScreen({super.key});

  @override
  State<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends State<CheckoutScreen> {

  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  late final TextEditingController _name;
  late final TextEditingController _phone;
  late final TextEditingController _email;
  final TextEditingController _address = TextEditingController();

  DeliveryMethod _deliveryMethod = DeliveryMethod.courier;

  /// Город доставки и выбранный пункт самовывоза.
  KzCity _city = KzDelivery.astana;
  late PickupPoint _point = _city.points.first;
  bool _locating = false;

  void _setCity(KzCity city) => setState(() {
        _city = city;
        _point = city.points.first;
      });

  /// Город по геолокации: ближайший к телефону и ближайший пункт в нём.
  Future<void> _locate() async {
    setState(() => _locating = true);
    final (double, double)? here = await const LocationService()
        .current(onError: (m) => AppMessages.showWarning(context, m));
    if (!mounted) return;
    setState(() => _locating = false);
    if (here == null) return;
    final KzCity city = KzDelivery.nearestCity(here.$1, here.$2);
    setState(() {
      _city = city;
      _point = KzDelivery.nearestPoint(city, here.$1, here.$2);
    });
    AppMessages.showInfo(context, 'Ваш город: ${city.name}');
  }

  Future<void> _pickCity() async {
    final KzCity? city = await showModalBottomSheet<KzCity>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.7,
        builder: (context, controller) => ListView(
          controller: controller,
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(
                  AppSizes.screenPadding, 0, AppSizes.screenPadding, AppSizes.s),
              child: Text('Город доставки', style: AppTextStyles.sectionTitle),
            ),
            for (final KzCity c in KzDelivery.cities)
              ListTile(
                title: Text(c.name),
                subtitle: Text('Курьер ${Formatters.price(c.courierPrice)} · ${c.term} · '
                    '${Formatters.plural(c.points.length, 'пункт', 'пункта', 'пунктов')} самовывоза'),
                trailing: c == _city ? const Icon(Icons.check) : null,
                onTap: () => Navigator.of(context).pop(c),
              ),
          ],
        ),
      ),
    );
    if (city != null) _setCity(city);
  }

  Future<void> _openMap() async {
    final PickupPoint? point = await PickupMapScreen.open(context, _city, _point);
    if (point != null && mounted) setState(() => _point = point);
  }
  bool _wasSubmitted = false;

  /// Применённый промокод (например, за рекорд в игре с мячом).
  Coupon? _coupon;
  final TextEditingController _code = TextEditingController();

  Future<void> _applyCoupon() async {
    final String code = _code.text.trim();
    if (code.isEmpty) return;
    final int userId = context.read<AuthState>().currentUser!.id!;
    final List<CartItem> items = context.read<CartState>().selectedItems;
    final Coupon? coupon = await context.read<GameRepository>().findCoupon(userId, code);
    if (!mounted) return;
    if (coupon == null) {
      AppMessages.showError(context, 'Промокод не найден или уже использован');
      return;
    }
    if (OrderState.discountFor(items, coupon) == 0) {
      AppMessages.showWarning(
        context,
        'Промокод действует ${coupon.scopeLabel} — добавьте подходящий товар',
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _coupon = coupon);
    AppMessages.showSuccess(context, 'Промокод применён: −${coupon.percent}%');
  }

  @override
  void initState() {
    super.initState();
    final User? user = context.read<AuthState>().currentUser;
    _name = TextEditingController(text: user?.fullName ?? '');
    _phone = TextEditingController(text: user?.phone ?? '');
    _email = TextEditingController(text: user?.email ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _phone.dispose();
    _email.dispose();
    _address.dispose();
    _code.dispose();
    super.dispose();
  }

  String? _validateAddress(String? value) {
    if (_deliveryMethod != DeliveryMethod.courier) return null;
    final String text = value?.trim() ?? '';
    if (text.isEmpty) return 'Введите адрес доставки';
    if (text.length < 10) return 'Укажите улицу, дом и квартиру';
    return null;
  }

  Future<void> _confirm() async {
    FocusScope.of(context).unfocus();
    setState(() => _wasSubmitted = true);
    if (!(_formKey.currentState?.validate() ?? false)) {
      AppMessages.showError(context, 'Заполните данные для доставки');
      return;
    }

    final CartState cart = context.read<CartState>();
    final OrderState orders = context.read<OrderState>();
    final User user = context.read<AuthState>().currentUser!;
    final GameRepository games = context.read<GameRepository>();
    final Coupon? coupon = _coupon;
    final double total = cart.selectedTotal -
        OrderState.discountFor(cart.selectedItems, coupon) +
        OrderState.deliveryPrice(_deliveryMethod, _city);

    final bool confirmed = await AppMessages.showConfirmDialog(
      context,
      title: 'Подтвердите заказ',
      message: '${Formatters.itemsCount(cart.selectedQuantity)} на сумму '
          '${Formatters.price(total)}.\nОплата при получении.',
      confirmText: 'Подтвердить',
    );
    if (!confirmed || !mounted) return;

    try {
      final List<CartItem> bought = cart.selectedItems;
      final Order order = await orders.placeOrder(
        userId: user.id!,
        items: bought,
        customerName: _name.text,
        phone: _phone.text,
        deliveryMethod: _deliveryMethod,
        address: 'г. ${_city.name}, ${_address.text.trim()}',
        coupon: coupon,
        city: _city,
        pickupPoint: _point,
      );
      if (coupon != null) await games.useCoupon(coupon.id);
      // Убираем только купленное — неотмеченное остаётся в корзине.
      await cart.removeItems(bought);
      if (!mounted) return;
      Navigator.of(context).pushNamedAndRemoveUntil(
        AppRoutes.orderSuccess,
        (route) => false,
        arguments: order,
      );
    } on AppException catch (error) {
      if (!mounted) return;
      AppMessages.showError(context, error.message);
    } catch (error) {
      debugPrint('Ошибка оформления заказа: $error');
      if (!mounted) return;
      AppMessages.showError(context, 'Не удалось оформить заказ. Попробуйте ещё раз');
    }
  }

  @override
  Widget build(BuildContext context) {
    final CartState cart = context.watch<CartState>();
    final bool isPlacing = context.watch<OrderState>().isPlacing;
    final double delivery = OrderState.deliveryPrice(_deliveryMethod, _city);
    final double discount = OrderState.discountFor(cart.selectedItems, _coupon);

    if (cart.isEmpty) {
      return AppScaffold(
        title: 'Оформление заказа',
        navTab: MainTab.basket,
        body: EmptyState(
          icon: Icons.shopping_basket_outlined,
          title: 'Корзина пуста',
          message: 'Нечего оформлять — добавьте товары в корзину',
          actionText: 'В каталог',
          onAction: () => Navigator.of(context).pushNamedAndRemoveUntil(
            AppRoutes.main,
            (route) => false,
            arguments: MainTab.catalog,
          ),
        ),
      );
    }

    return AppScaffold(
      title: 'Оформление заказа',
      navTab: MainTab.basket,
      bottomAction: CustomButton(
        text: 'Подтвердить заказ',
        isLoading: isPlacing,
        onPressed: _confirm,
      ),
      body: Form(
        key: _formKey,
        autovalidateMode: _wasSubmitted
            ? AutovalidateMode.onUserInteraction
            : AutovalidateMode.disabled,
        child: ListView(
          padding: const EdgeInsets.all(AppSizes.screenPadding),
          children: [
            AppTextField(
              label: 'Имя',
              controller: _name,
              textCapitalization: TextCapitalization.words,
              maxLength: 60,
              validator: (value) =>
                  Validators.requiredField(value, 'Введите имя получателя'),
            ),
            const SizedBox(height: AppSizes.m),
            AppTextField(
              label: 'Телефон',
              hint: '+7 700 000 00 00',
              controller: _phone,
              keyboardType: TextInputType.phone,
              inputFormatters: [KzPhoneMask()],
              validator: Validators.phone,
            ),
            const SizedBox(height: AppSizes.m),
            AppTextField(label: 'Email', controller: _email, enabled: false),
            const SizedBox(height: AppSizes.l),
            const Text('Способ доставки', style: AppTextStyles.sectionTitle),
            const SizedBox(height: AppSizes.s),
            AppCard(
              onTap: _pickCity,
              child: Row(
                children: [
                  const Icon(Icons.location_city_outlined),
                  const SizedBox(width: AppSizes.m),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('г. ${_city.name}',
                            style: AppTextStyles.body.copyWith(fontWeight: FontWeight.w700)),
                        Text('Доставка ${_city.term} · нажмите, чтобы сменить город',
                            style: AppTextStyles.caption),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Определить мой город',
                    onPressed: _locating ? null : _locate,
                    icon: _locating
                        ? const SizedBox(
                            width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.my_location),
                  ),
                ],
              ),
            ),
            const SizedBox(height: AppSizes.s),
            Row(
              children: [
                for (final DeliveryMethod method in DeliveryMethod.values) ...[
                  Expanded(
                    child: _DeliveryOption(
                      method: method,
                      city: _city,
                      isSelected: method == _deliveryMethod,
                      onTap: () => setState(() => _deliveryMethod = method),
                    ),
                  ),
                  if (method != DeliveryMethod.values.last)
                    const SizedBox(width: AppSizes.s),
                ],
              ],
            ),
            const SizedBox(height: AppSizes.m),
            if (_deliveryMethod == DeliveryMethod.courier)
              AppTextField(
                label: 'Адрес доставки',
                hint: 'Улица, дом, квартира',
                controller: _address,
                maxLength: 150,
                validator: _validateAddress,
              )
            else
              AppCard(
                onTap: _openMap,
                child: Row(
                  children: [
                    const Icon(Icons.storefront_outlined),
                    const SizedBox(width: AppSizes.m),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_point.address, style: AppTextStyles.body),
                          Text('${_point.hours} · ${_city.term}',
                              style: AppTextStyles.caption),
                        ],
                      ),
                    ),
                    const Icon(Icons.map_outlined, color: AppColors.accent),
                  ],
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: _openMap,
                  icon: const Icon(Icons.map_outlined, size: 18),
                  label: Text('Пункты на карте (${_city.points.length})'),
                ),
              ),
            const SizedBox(height: AppSizes.l),
            // Кнопки приложения растягиваются на всю ширину, поэтому
            // поле и кнопка — друг под другом, а не в одной строке.
            AppTextField(
              label: 'Промокод',
              hint: 'Например, МЯЧ-1234-5',
              controller: _code,
              textCapitalization: TextCapitalization.characters,
              enabled: _coupon == null,
              onFieldSubmitted: (_) => _applyCoupon(),
            ),
            const SizedBox(height: AppSizes.s),
            if (_coupon == null)
              OutlinedButton(
                onPressed: _applyCoupon,
                child: const Text('Применить промокод'),
              )
            else
              OutlinedButton(
                onPressed: () => setState(() {
                  _coupon = null;
                  _code.clear();
                }),
                child: Text('Убрать промокод ${_coupon!.code}'),
              ),
            const SizedBox(height: AppSizes.l),
            AppCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Ваш заказ', style: AppTextStyles.sectionTitle),
                  const SizedBox(height: AppSizes.s),
                  for (final CartItem item in cart.selectedItems)
                    SummaryRow(
                      label: '${item.product.name}'
                          '${item.selectedSize == null ? '' : ', ${ItemOptions.decode(item.selectedSize).label}'}'
                          ' × ${item.quantity}',
                      value: Formatters.price(item.total),
                    ),
                  const Divider(),
                  SummaryRow(
                    label: 'Товары',
                    value: Formatters.price(cart.selectedTotal),
                  ),
                  if (discount > 0)
                    SummaryRow(
                      label: 'Скидка по промокоду ${_coupon!.code}',
                      value: '−${Formatters.price(discount)}',
                    ),
                  SummaryRow(
                    label: 'Доставка',
                    value: delivery == 0 ? 'Бесплатно' : Formatters.price(delivery),
                  ),
                  SummaryRow(
                    label: 'Итого',
                    value: Formatters.price(cart.selectedTotal - discount + delivery),
                    isTotal: true,
                  ),
                  const SizedBox(height: AppSizes.xs),
                  const Text(
                    'Оплата наличными или картой при получении',
                    style: AppTextStyles.caption,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DeliveryOption extends StatelessWidget {
  const _DeliveryOption({
    required this.method,
    required this.city,
    required this.isSelected,
    required this.onTap,
  });

  final DeliveryMethod method;
  final KzCity city;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final double price = OrderState.deliveryPrice(method, city);
    final Color foreground =
        isSelected ? AppColors.textOnDark : AppColors.textPrimary;
    return Material(
      color: isSelected ? AppColors.black : AppColors.surface,
      borderRadius: BorderRadius.circular(AppSizes.radiusM),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSizes.radiusM),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppSizes.m),
          child: Column(
            children: [
              Icon(
                method == DeliveryMethod.courier
                    ? Icons.local_shipping_outlined
                    : Icons.storefront_outlined,
                color: foreground,
              ),
              const SizedBox(height: AppSizes.xs),
              Text(method.label, style: AppTextStyles.body.copyWith(color: foreground)),
              Text(
                price == 0 ? 'Бесплатно' : Formatters.price(price),
                style: AppTextStyles.caption.copyWith(color: foreground),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
