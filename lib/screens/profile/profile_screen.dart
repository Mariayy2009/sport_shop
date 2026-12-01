import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../data/repositories/buyer_trust_repository.dart';
import '../../data/repositories/moderation_repository.dart';
import '../../services/demo_data_service.dart';
import '../../services/media_storage.dart';
import '../../state/product_state.dart';
import '../../state/data_source_state.dart';
import '../../widgets/bonus_sheet.dart';
import '../../widgets/photo_action_sheet.dart';
import '../../widgets/shop_server_sheet.dart';
import '../../widgets/user_avatar.dart';
import '../../core/constants/app_colors.dart';
import '../../core/constants/app_sizes.dart';
import '../../core/constants/app_strings.dart';
import '../../core/routes/app_routes.dart';
import '../../core/theme/app_text_styles.dart';
import '../../core/utils/app_messages.dart';
import '../../core/utils/formatters.dart';
import '../../models/user.dart';
import '../../models/user_sizes.dart';
import '../../state/auth_state.dart';
import '../legal/legal_screen.dart';
import '../../state/notification_state.dart';
import '../../state/seller_badge_state.dart';
import '../../state/profile_state.dart';
import '../../widgets/app_card.dart';

/// Профиль: аватар (можно сменить), имя, телефон,
/// параметры из user_sizes и меню действий.
class ProfileScreen extends StatelessWidget {
  const ProfileScreen({super.key, required this.onOpenAi});

  final VoidCallback onOpenAi;

  /// Демо-режим: одна кнопка наполняет приложение данными для показа.
  Future<void> _fillDemo(BuildContext context) async {
    final DemoDataService demo = context.read<DemoDataService>();
    final bool again = await demo.isFilled();
    if (!context.mounted) return;
    final bool ok = await AppMessages.showConfirmDialog(
      context,
      title: 'Демо-режим',
      message: again
          ? 'Демо-данные уже есть. Удалить их и создать заново — со всеми '
              'заказами, отзывами, жалобами, возвратом и апелляцией?'
          : 'Добавить демонстрационные магазины, товары, заказы, отзывы, '
              'возврат, жалобы, подозрительные товары и апелляцию?',
      confirmText: again ? 'Пересоздать' : 'Добавить',
    );
    if (!ok || !context.mounted) return;
    final ProductState catalog = context.read<ProductState>();
    try {
      final List<String> added = await demo.fill();
      unawaited(catalog.loadProducts());
      if (!context.mounted) return;
      AppMessages.showInfoDialog(
        context,
        title: 'Демо-данные готовы',
        message: [for (final String line in added) '• $line'].join('\n'),
      );
    } catch (error) {
      debugPrint('Демо-режим: $error');
      if (context.mounted) {
        AppMessages.showError(context, 'Не удалось создать демо-данные: $error');
      }
    }
  }

  Future<void> _showSellerRating(BuildContext context, int sellerId) async {
    final SellerRating r = await context.read<ModerationRepository>().sellerRating(sellerId);
    if (!context.mounted) return;
    AppMessages.showInfoDialog(
      context,
      title: 'Рейтинг магазина: ${r.label} из 5',
      message: '${r.breakdown}.\n\nРейтинг — это средняя оценка ваших товаров '
          'покупателями минус 0,3 за каждое предупреждение администратора и 0,15 '
          'за каждую жалобу покупателя на товар за последние полгода. Его видят '
          'покупатели на странице магазина.',
    );
  }

  Future<void> _showTrust(BuildContext context, int userId) async {
    final BuyerRating r = await context.read<BuyerTrust>().rating(userId);
    if (!context.mounted) return;
    AppMessages.showInfoDialog(
      context,
      title: 'Рейтинг покупателя: ${r.label} из 5',
      message: '${r.complaints == 0 ? 'Жалоб продавцов нет — спасибо!' : 'Жалоб продавцов: ${r.complaints}.'}\n\n'
          'Продавец может пожаловаться, если покупатель каждый раз сообщает о «браке», '
          'а товар в порядке, пишет ложные отзывы или не забирает заказы. Каждая '
          'жалоба снижает рейтинг на 0,5; при 3,0 и ниже заказы приостанавливаются. '
          'Несправедливую жалобу администратор отклоняет.'
          '${r.canOrder ? '' : '\n\nСейчас заказы приостановлены.'}',
    );
  }

  Future<void> _logout(BuildContext context) async {
    final bool confirmed = await AppMessages.showConfirmDialog(
      context,
      title: AppStrings.logoutTitle,
      message: AppStrings.logoutMessage,
      confirmText: AppStrings.logoutConfirm,
      isDestructive: true,
    );
    if (!confirmed || !context.mounted) return;
    await context.read<AuthState>().logout();
    if (!context.mounted) return;
    AppMessages.showInfo(context, AppStrings.logoutDone);
  }

  /// Аватар: новое фото из камеры или галереи либо удаление.
  Future<void> _changeAvatar(BuildContext context, User user) async {
    final ProfileState profile = context.read<ProfileState>();
    final AuthState auth = context.read<AuthState>();
    final PhotoAction? action = await PhotoActionSheet.show(
      context,
      title: 'Фото профиля',
      canDelete: user.avatarPath != null,
    );
    if (action == null) return;
    try {
      final User? updated = switch (action) {
        PhotoAction.camera => await profile.pickAvatar(user, PhotoSource.camera),
        PhotoAction.gallery => await profile.pickAvatar(user, PhotoSource.gallery),
        PhotoAction.delete => await profile.removeAvatar(user),
      };
      if (updated != null) auth.updateCurrentUser(updated);
    } on Exception catch (error) {
      debugPrint('Не удалось изменить аватар: $error');
      if (context.mounted) {
        AppMessages.showError(
          context,
          'Не удалось получить фото. Проверьте доступ к камере и галерее',
        );
      }
    }
  }

  /// У продавца вместо роста и размеров — данные продавца (ИИН/БИН,
  /// счёт, адрес): ему важны они, а не параметры для подбора одежды.
  void _openEdit(BuildContext context) => Navigator.of(context).pushNamed(
        context.read<AuthState>().currentUser?.isSeller ?? false
            ? AppRoutes.sellerVerification
            : AppRoutes.editProfile,
      );

  @override
  Widget build(BuildContext context) {
    final AuthState authState = context.watch<AuthState>();
    final User? user = authState.currentUser;
    final bool seller = user?.isSeller ?? false;
    final bool legalComplete = !seller || context.watch<SellerBadgeState>().legalComplete;
    final ProfileState profileState = context.watch<ProfileState>();
    if (user == null) return const SizedBox.shrink();
    final UserSizes? sizes = profileState.sizes;

    return RefreshIndicator(
      onRefresh: profileState.load,
      child: ListView(
        padding: const EdgeInsets.all(AppSizes.screenPadding),
        children: [
          const SizedBox(height: AppSizes.s),
          Center(
            child: Semantics(
              button: true,
              label: 'Изменить аватар',
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: () => _changeAvatar(context, user),
                child: Stack(
                  children: [
                    UserAvatar(
                      name: user.greetingName,
                      imagePath: user.avatarPath,
                      size: 112,
                      borderWidth: 3,
                    ),
                    Positioned(
                      right: 0,
                      bottom: 0,
                      child: Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: AppColors.black,
                          shape: BoxShape.circle,
                          border: Border.all(color: AppColors.background, width: 2),
                        ),
                        child: const Icon(
                          Icons.photo_camera_outlined,
                          color: AppColors.white,
                          size: 16,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppSizes.m),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Flexible(
                child: Text(
                  user.fullName,
                  textAlign: TextAlign.center,
                  style: AppTextStyles.sectionTitle.copyWith(fontSize: 20),
                ),
              ),
              IconButton(
                tooltip: 'Редактировать профиль',
                onPressed: () => _openEdit(context),
                icon: const Icon(Icons.edit_outlined, size: 20),
              ),
            ],
          ),
          Text(
            user.phone ?? 'Телефон не указан',
            textAlign: TextAlign.center,
            style: AppTextStyles.bodySecondary,
          ),
          Text(user.email, textAlign: TextAlign.center, style: AppTextStyles.caption),
          const SizedBox(height: AppSizes.l),
          if (seller) ...[
            _MenuItem(
              icon: Icons.badge_outlined,
              title: legalComplete
                  ? 'Данные продавца'
                  : 'Данные продавца — заполните, чтобы продавать',
              badge: legalComplete ? 0 : 1,
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.sellerVerification),
            ),
          ] else if (!authState.isAdmin) ...[
            if (profileState.isLoading && sizes == null)
              const Center(child: CircularProgressIndicator())
            else if (sizes == null || !sizes.isComplete)
              _FillProfileBanner(onTap: () => _openEdit(context)),
            if (sizes != null) ...[
              if (!sizes.isComplete) const SizedBox(height: AppSizes.m),
              _ParametersCard(sizes: sizes),
            ],
          ],
          const SizedBox(height: AppSizes.l),
          _MenuItem(
            icon: Icons.notifications_none,
            title: 'Уведомления',
            badge: context.watch<NotificationState>().unread,
            onTap: () => Navigator.of(context).pushNamed(AppRoutes.notifications),
          ),
          if (!seller && !authState.isAdmin)
            _MenuItem(
              icon: Icons.tune,
              title: 'Анкета для подбора',
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.preferences),
            ),
          // Администратор не покупает — покупательские разделы ему не нужны.
          if (!authState.isAdmin) ...[
            _MenuItem(
              icon: Icons.receipt_long_outlined,
              title: 'История заказов',
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.orderHistory),
            ),
            _MenuItem(
              icon: Icons.favorite_border,
              title: 'Избранное',
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.favorites),
            ),
            // Бонусы и рейтинг покупателя — для покупателей; у продавца
            // свой рейтинг — рейтинг магазина.
            if (!seller) ...[
              _MenuItem(
                icon: Icons.card_giftcard_outlined,
                title: 'Бонусы за отзывы',
                onTap: () => BonusSheet.show(context, authState.currentUser!.id!),
              ),
              _MenuItem(
                icon: Icons.verified_user_outlined,
                title: 'Мой рейтинг покупателя',
                onTap: () => _showTrust(context, authState.currentUser!.id!),
              ),
            ] else
              _MenuItem(
                icon: Icons.star_outline_rounded,
                title: 'Рейтинг магазина',
                onTap: () => _showSellerRating(context, authState.currentUser!.id!),
              ),
          ],
          // Покупательские разделы продавцу и администратору не нужны.
          if (!(authState.currentUser?.isSeller ?? false) && !authState.isAdmin) ...[
            _MenuItem(
              icon: Icons.auto_awesome_outlined,
              title: 'ИИ-помощник',
              onTap: onOpenAi,
            ),
            _MenuItem(
              icon: Icons.inventory_2_outlined,
              title: 'Мой комплект',
              onTap: () => Navigator.of(context)
                  .pushNamed(AppRoutes.kits, arguments: sizes?.sportId),
            ),
          ],
          _MenuItem(
            icon: Icons.emoji_events_outlined,
            title: 'Зал славы',
            onTap: () => Navigator.of(context).pushNamed(AppRoutes.hallOfFame),
          ),
          if (!authState.isAdmin)
            _MenuItem(
              icon: Icons.checkroom,
              title: 'Примерочная',
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.tryOn),
            ),
          _MenuItem(
            icon: Icons.edit_outlined,
            title: 'Редактировать профиль',
            onTap: () => _openEdit(context),
          ),
          // Откуда берётся каталог: с телефона или с сервера магазина.
          // Это настройка для администратора — покупателю и продавцу
          // она ничего не даёт, поэтому им не показывается.
          if (authState.isAdmin)
            _MenuItem(
              icon: Icons.storage_outlined,
              title: context.watch<DataSourceState>().usesServer
                  ? 'Данные: сервер PostgreSQL'
                  : 'Данные: на телефоне',
              onTap: () => ShopServerSheet.show(context),
            ),
          if (authState.currentUser?.isSeller ?? false)
            _MenuItem(
              icon: Icons.storefront_outlined,
              title: 'Кабинет продавца',
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.seller),
            ),
          // Покупатель может открыть свой магазин: заполнить данные
          // продавца и принять правила.
          if (!(authState.currentUser?.isSeller ?? false) && !authState.isAdmin)
            _MenuItem(
              icon: Icons.add_business_outlined,
              title: 'Стать продавцом',
              onTap: () => Navigator.of(context)
                  .pushNamed(AppRoutes.sellerVerification, arguments: true),
            ),
          _MenuItem(
            icon: Icons.gavel_outlined,
            title: 'Правила и документы',
            onTap: () => LegalScreen.showList(context),
          ),
          if (authState.isAdmin)
            _MenuItem(
              icon: Icons.admin_panel_settings_outlined,
              title: 'Панель администратора',
              onTap: () => Navigator.of(context).pushNamed(AppRoutes.admin),
            ),
          if (authState.isAdmin)
            _MenuItem(
              icon: Icons.slideshow_outlined,
              title: 'Демо-режим для защиты',
              onTap: () => _fillDemo(context),
            ),
          _MenuItem(
            icon: Icons.logout,
            title: AppStrings.logoutConfirm,
            isDestructive: true,
            onTap: () => _logout(context),
          ),
        ],
      ),
    );
  }
}

class _ParametersCard extends StatelessWidget {
  const _ParametersCard({required this.sizes});

  final UserSizes sizes;

  @override
  Widget build(BuildContext context) {
    String orDash(Object? value, [String suffix = '']) =>
        value == null ? '—' : '$value$suffix';
    final int? experience = sizes.experienceYears;

    return AppCard(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSizes.l,
        vertical: AppSizes.m,
      ),
      child: Column(
        children: [
          _ParamRow(label: 'Рост', value: orDash(sizes.height, ' см')),
          _ParamRow(label: 'Вес', value: orDash(sizes.weight, ' кг')),
          _ParamRow(label: 'Размер одежды', value: orDash(sizes.clothingSize)),
          _ParamRow(label: 'Размер обуви', value: orDash(sizes.shoeSize)),
          _ParamRow(label: 'Спорт', value: orDash(sizes.sportName)),
          _ParamRow(
            label: 'Опыт',
            value: experience == null ? '—' : Formatters.years(experience),
          ),
          _ParamRow(label: 'Уровень', value: sizes.level.label),
        ],
      ),
    );
  }
}

class _ParamRow extends StatelessWidget {
  const _ParamRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSizes.xxs + 1),
      child: Row(
        children: [
          const Text('•  ', style: AppTextStyles.body),
          Expanded(child: Text('$label:', style: AppTextStyles.body)),
          Text(
            value,
            style: AppTextStyles.body.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}

class _FillProfileBanner extends StatelessWidget {
  const _FillProfileBanner({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return AppCard(
      onTap: onTap,
      child: const Row(
        children: [
          Icon(Icons.straighten, color: AppColors.warning),
          SizedBox(width: AppSizes.m),
          Expanded(
            child: Text(
              'Заполните рост, вес, размеры и стаж — так подбор '
              'экипировки будет точнее',
              style: AppTextStyles.bodySecondary,
            ),
          ),
          Icon(Icons.chevron_right),
        ],
      ),
    );
  }
}

class _MenuItem extends StatelessWidget {
  const _MenuItem({
    required this.icon,
    required this.title,
    required this.onTap,
    this.isDestructive = false,
    this.badge = 0,
  });

  /// Красный кружок с числом новых — например, непрочитанных уведомлений.
  final int badge;
  final IconData icon;
  final String title;
  final VoidCallback onTap;
  final bool isDestructive;

  @override
  Widget build(BuildContext context) {
    final Color color = isDestructive ? AppColors.error : AppColors.textPrimary;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSizes.s),
      child: AppCard(
        onTap: onTap,
        child: Row(
          children: [
            Icon(icon, color: color),
            const SizedBox(width: AppSizes.m),
            Expanded(
              child: Text(title, style: AppTextStyles.body.copyWith(color: color)),
            ),
            if (badge > 0)
              Badge(
                backgroundColor: AppColors.logoRed,
                label: Text('$badge'),
              ),
            Icon(Icons.chevron_right, color: color),
          ],
        ),
      ),
    );
  }
}
