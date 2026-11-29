import 'dart:async';

import '../core/di/app_dependencies.dart';
import 'assistant_state.dart';
import 'auth_state.dart';
import 'data_source_state.dart';
import 'cart_state.dart';
import 'compare_state.dart';
import 'favorites_state.dart';
import 'try_on_controller.dart';
import 'order_state.dart';
import 'product_state.dart';
import 'profile_state.dart';
import 'recommendation_state.dart';
import 'notification_state.dart';
import 'seller_badge_state.dart';

/// Все состояния приложения и их связь между собой:
/// при входе / выходе пользователя корзина, профиль и заказы
/// автоматически переключаются на нового пользователя.
class AppStates {
  AppStates._({
    required this.auth,
    required this.products,
    required this.cart,
    required this.profile,
    required this.orders,
    required this.recommendation,
    required this.favorites,
    required this.compare,
    required this.assistant,
    required this.tryOn,
    required this.dataSource,
    required this.sellerBadges,
    required this.notifications,
  });

  factory AppStates.create(AppDependencies deps) {
    final ProductState products = ProductState(deps.productRepository);
    final AppStates states = AppStates._(
      auth: AuthState(deps.authService),
      products: products,
      cart: CartState(deps.cartRepository),
      profile: ProfileState(deps.userRepository, deps.mediaStorage),
      orders: OrderState(deps.orderRepository),
      recommendation: RecommendationState(deps.recommendationService),
      favorites: FavoritesState(deps.favoritesRepository),
      compare: CompareState(),
      assistant: AssistantState(deps.assistantService),
      tryOn: TryOnController(
        deps.tryOnRepository,
        deps.photoTryOnService,
        deps.mediaStorage,
      ),
      dataSource: DataSourceState(
        products: deps.productRepository,
        storage: deps.shopServerStorage,
        catalog: products,
      ),
      sellerBadges: SellerBadgeState(
        deps.moderationRepository,
        deps.feedbackRepository,
        deps.afterSaleRepository,
      ),
      notifications: NotificationState(deps.notificationRepository),
    );
    states.auth.addListener(states._onAuthChanged);
    // Журнал действий: записи администратора подписываются его именем.
    states.auth.addListener(() {
      final user = states.auth.currentUser;
      deps.moderationRepository.actorId =
          (user?.isAdmin ?? false) ? user!.id : null;
    });
    return states;
  }

  final AuthState auth;
  final ProductState products;
  final CartState cart;
  final ProfileState profile;
  final OrderState orders;
  final RecommendationState recommendation;
  final FavoritesState favorites;
  final CompareState compare;
  final AssistantState assistant;
  final TryOnController tryOn;
  final DataSourceState dataSource;
  final SellerBadgeState sellerBadges;
  final NotificationState notifications;

  /// Загрузка при старте: сессия «Запомнить меня» и каталог.
  Future<void> init() async {
    await auth.restoreSession();
    // Сначала выбираем источник каталога (телефон или сервер), потом грузим.
    await dataSource.restore();
    await products.init();
  }

  void _onAuthChanged() {
    final int? userId = auth.currentUser?.id;
    unawaited(cart.setUser(userId));
    unawaited(profile.setUser(userId));
    unawaited(orders.setUser(userId));
    unawaited(favorites.setUser(userId));
    assistant.setUser(userId);
    unawaited(tryOn.setUser(userId));
    final bool seller = auth.currentUser?.isSeller ?? false;
    unawaited(sellerBadges.setSeller(seller ? userId : null));
    unawaited(notifications.setUser(userId));
  }
}
