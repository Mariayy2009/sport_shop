import '../../data/database/app_database.dart';
import '../../data/datasources/local/cart_local_datasource.dart';
import '../../data/datasources/local/favorites_local_datasource.dart';
import '../../data/datasources/local/order_local_datasource.dart';
import '../../data/datasources/local/product_local_datasource.dart';
import '../../data/datasources/local/recommendation_local_datasource.dart';
import '../../data/datasources/local/session_local_datasource.dart';
import '../../data/datasources/local/user_local_datasource.dart';
import '../../data/repositories/after_sale_repository.dart';
import '../../data/repositories/bonus_repository.dart';
import '../../data/repositories/buyer_trust_repository.dart';
import '../../data/repositories/cart_repository.dart';
import '../../data/repositories/exhibit_repository.dart';
import '../../data/repositories/favorites_repository.dart';
import '../../data/repositories/feedback_repository.dart';
import '../../data/repositories/local_cart_repository.dart';
import '../../data/repositories/local_favorites_repository.dart';
import '../../data/repositories/local_feedback_repository.dart';
import '../../data/repositories/local_order_repository.dart';
import '../../data/repositories/local_product_repository.dart';
import '../../data/repositories/local_recommendation_repository.dart';
import '../../data/repositories/local_user_repository.dart';
import '../../data/repositories/game_repository.dart';
import '../../data/repositories/moderation_repository.dart';
import '../../data/repositories/notification_repository.dart';
import '../../services/moderation/photo_text_scanner.dart';
import '../../data/repositories/order_repository.dart';
import '../../data/repositories/preferences_repository.dart';
import '../../data/datasources/local/shop_server_storage.dart';
import '../../data/repositories/switchable_product_repository.dart';
import '../../data/repositories/try_on_repository.dart';
import '../../data/repositories/try_on_scan_repository.dart';
import '../../data/repositories/recommendation_repository.dart';
import '../../data/repositories/user_repository.dart';
import '../../services/assistant/ai_key_store.dart';
import '../../services/assistant/assistant_service.dart';
import '../../services/assistant/claude_assistant_engine.dart';
import '../../services/assistant/configurable_assistant_engine.dart';
import '../../services/assistant/local_assistant_engine.dart';
import '../../services/auth_service.dart';
import '../../services/demo_data_service.dart';
import '../../services/kit_service.dart';
import '../../services/media_storage.dart';
import '../../services/try_on/photo_try_on_service.dart';
import '../../services/recommendation_service.dart';

/// Сборка всех зависимостей приложения в одном месте.
///
/// Сейчас: AppDependencies.local — репозитории работают с SQLite.
/// В дипломе появится AppDependencies.api с Api*Repository
/// (REST API → PostgreSQL). Экраны и состояния менять не придётся:
/// они знают только абстрактные UserRepository, ProductRepository и т. д.
class AppDependencies {
  const AppDependencies._({
    required this.userRepository,
    required this.productRepository,
    required this.shopServerStorage,
    required this.orderRepository,
    required this.cartRepository,
    required this.recommendationRepository,
    required this.favoritesRepository,
    required this.feedbackRepository,
    required this.exhibitRepository,
    required this.tryOnRepository,
    required this.preferencesRepository,
    required this.moderationRepository,
    required this.afterSaleRepository,
    required this.demoDataService,
    required this.bonusRepository,
    required this.buyerTrust,
    required this.notificationRepository,
    required this.gameRepository,
    this.photoTextScanner = const NoPhotoTextScanner(),
    required this.tryOnScanRepository,
    required this.mediaStorage,
    required this.photoTryOnService,
    required this.authService,
    required this.recommendationService,
    required this.kitService,
    required this.assistantService,
    required this.assistantEngine,
  });

  factory AppDependencies.local(
    AppDatabase database, {
    SessionStorage? sessionStorage,
    AssistantAiConfig aiConfig = const AssistantAiConfig(),
    MediaStorage? mediaStorage,
    AiKeyStore? aiKeyStore,
    TryOnRepository? tryOnRepository,
    PhotoTryOnService? photoTryOnService,
    ShopServerStorage? shopServerStorage,
    PreferencesRepository? preferencesRepository,
    TryOnScanRepository? tryOnScanRepository,
  }) {
    final UserRepository userRepository =
        LocalUserRepository(UserLocalDataSource(database));
    final RecommendationRepository recommendationRepository =
        LocalRecommendationRepository(RecommendationLocalDataSource(database));

    // Каталог: SQLite на телефоне или сервер магазина (PostgreSQL).
    final PreferencesRepository preferences =
        preferencesRepository ?? LocalPreferencesRepository();
    final SwitchableProductRepository productRepository =
        SwitchableProductRepository(
      LocalProductRepository(ProductLocalDataSource(database)),
    );

    // Помощник: локальные правила работают всегда; если пользователь
    // ввёл ключ Gemini (или ключ задан при сборке), отвечает языковая
    // модель, а локальный движок остаётся запасным.
    final ConfigurableAssistantEngine assistantEngine =
        ConfigurableAssistantEngine(
      local: LocalAssistantEngine(recommendationRepository),
      keyStore: aiKeyStore ?? SharedPreferencesAiKeyStore(),
      claudeConfig: aiConfig,
    );

    final OrderRepository orderRepository =
        LocalOrderRepository(OrderLocalDataSource(database));
    final FavoritesRepository favoritesRepository =
        LocalFavoritesRepository(FavoritesLocalDataSource(database));
    final FeedbackRepository feedbackRepository = LocalFeedbackRepository(database);
    final AfterSaleRepository afterSaleRepository = LocalAfterSaleRepository(database);
    final ModerationRepository moderationRepository = LocalModerationRepository(database);
    final BuyerTrust buyerTrust = LocalBuyerTrust(database, moderationRepository);

    return AppDependencies._(
      userRepository: userRepository,
      productRepository: productRepository,
      shopServerStorage:
          shopServerStorage ?? SharedPreferencesShopServerStorage(),
      orderRepository: orderRepository,
      cartRepository: LocalCartRepository(CartLocalDataSource(database)),
      recommendationRepository: recommendationRepository,
      favoritesRepository: favoritesRepository,
      feedbackRepository: feedbackRepository,
      exhibitRepository: LocalExhibitRepository(database),
      tryOnRepository: tryOnRepository ?? LocalTryOnRepository(),
      preferencesRepository: preferences,
      moderationRepository: moderationRepository,
      afterSaleRepository: afterSaleRepository,
      bonusRepository: LocalBonusRepository(database),
      buyerTrust: buyerTrust,
      demoDataService: DemoDataService(
        database: database,
        products: productRepository,
        orders: orderRepository,
        feedback: feedbackRepository,
        afterSale: afterSaleRepository,
        moderation: moderationRepository,
        favorites: favoritesRepository,
        buyerTrust: buyerTrust,
      ),
      notificationRepository: LocalNotificationRepository(database),
      gameRepository: LocalGameRepository(database),
      photoTextScanner: MlKitPhotoTextScanner.isSupported
          ? MlKitPhotoTextScanner()
          : const NoPhotoTextScanner(),
      tryOnScanRepository: tryOnScanRepository ?? LocalTryOnScanRepository(database),
      mediaStorage: mediaStorage ?? DeviceMediaStorage(),
      photoTryOnService: photoTryOnService ?? PhotoTryOnService(),
      authService: AuthService(
        userRepository: userRepository,
        sessionStorage: sessionStorage ?? SharedPreferencesSessionStorage(),
        serverApi: () => productRepository.serverApi,
      ),
      recommendationService: RecommendationService(
        LocalRecommendationEngine(recommendationRepository),
      ),
      kitService: KitService(recommendationRepository),
      assistantService:
          AssistantService(assistantEngine, productRepository, preferences),
      assistantEngine: assistantEngine,
    );
  }

  final UserRepository userRepository;
  final SwitchableProductRepository productRepository;

  /// Адрес сервера магазина, если пользователь его подключил.
  final ShopServerStorage shopServerStorage;
  final OrderRepository orderRepository;
  final CartRepository cartRepository;
  final RecommendationRepository recommendationRepository;
  final FavoritesRepository favoritesRepository;
  final FeedbackRepository feedbackRepository;
  final ExhibitRepository exhibitRepository;
  final TryOnRepository tryOnRepository;

  /// Анкета покупателя: цвета, позиция, материалы.
  final PreferencesRepository preferencesRepository;

  /// Модерация: снятие товаров с продажи, предупреждения продавцам.
  final ModerationRepository moderationRepository;

  /// Возвраты, обмены и жалобы покупателей.
  final AfterSaleRepository afterSaleRepository;

  /// «Демо-режим» администратора для защиты проекта.
  final DemoDataService demoDataService;

  /// Бонусы за отзывы.
  final BonusRepository bonusRepository;

  /// Рейтинг покупателя по жалобам продавцов.
  final BuyerTrust buyerTrust;
  final NotificationRepository notificationRepository;
  final GameRepository gameRepository;

  /// Текст на фото товара — для автопроверки.
  final PhotoTextScanner photoTextScanner;

  /// Примерки, отсканированные продавцами.
  final TryOnScanRepository tryOnScanRepository;
  final MediaStorage mediaStorage;
  final PhotoTryOnService photoTryOnService;
  final AuthService authService;
  final RecommendationService recommendationService;
  final KitService kitService;
  final AssistantService assistantService;

  /// Настройки ИИ: какая модель отвечает, ключ Gemini.
  final ConfigurableAssistantEngine assistantEngine;
}
