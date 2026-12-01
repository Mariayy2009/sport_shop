import 'package:flutter_test/flutter_test.dart';
import 'package:sport_shop/core/di/app_dependencies.dart';
import 'package:sport_shop/data/database/app_database.dart';
import 'package:sport_shop/data/datasources/local/session_local_datasource.dart';
import 'package:sport_shop/data/repositories/moderation_repository.dart';
import 'package:sport_shop/data/repositories/preferences_repository.dart';
import 'package:sport_shop/models/product.dart';
import 'package:sport_shop/models/product_filter.dart';
import 'package:sport_shop/services/assistant/ai_key_store.dart';
import 'package:sport_shop/services/demo_data_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  test('демо-режим многоразовый: все проверки видны, повтор пересоздаёт',
      () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final AppDependencies deps = AppDependencies.local(
      AppDatabase.withPath(inMemoryDatabasePath),
      sessionStorage: InMemorySessionStorage(),
      aiKeyStore: InMemoryAiKeyStore(),
      preferencesRepository: InMemoryPreferencesRepository(),
    );
    final DemoDataService demo = deps.demoDataService;
    final int maria = (await deps.authService.login(
            email: 'maria@mail.kz', password: 'Maria123', rememberMe: false))
        .id!;

    for (int run = 0; run < 2; run++) {
      expect(await demo.fill(), isNotEmpty);
      final List<Product> queue = await deps.moderationRepository.reviewQueue();
      Product q(String name) => queue.firstWhere((p) => p.name == name);
      expect(q(DemoDataService.suspiciousName).isPendingReview, isTrue);
      expect(q(DemoDataService.slangProtein).isPendingReview, isTrue);
      expect(q(DemoDataService.gainer).risk.map((r) => r.label),
          contains('Калорийность не сходится с БЖУ'));
      expect(q(DemoDataService.tee).risk.map((r) => r.label),
          contains('Жалобы покупателей'));
      expect(q(DemoDataService.bottle).isPendingReview, isTrue);
      expect(queue.where((p) => p.name == DemoDataService.whey), isEmpty,
          reason: 'нормальный протеин проходит проверку');
      expect(q(DemoDataService.suspiciousName).risk.map((r) => r.label),
          contains('Запрещённое вещество в БАД'));

      final List<SellerAppeal> appeals =
          await deps.moderationRepository.pendingAppeals();
      expect(appeals.where((a) => a.shopName == DemoDataService.badShop),
          hasLength(1));
      expect((await deps.afterSaleRepository.complaints()).length, 2);
      expect(await deps.bonusRepository.balance(maria), 150);
      final List<Product> catalog =
          await deps.productRepository.getProducts(const ProductFilter());
      expect(
          catalog.where((p) => p.name == DemoDataService.whey), hasLength(1));
      expect(catalog.firstWhere((p) => p.name == DemoDataService.shorts).price,
          7490);
    }
    expect(
      (await deps.moderationRepository.actionLog()).where((a) =>
          a.target == '«${DemoDataService.badShop}»' &&
          a.action == 'Заморозил магазин'),
      hasLength(1),
    );
  });

  test(
      'пересоздание стирает ручные действия с демо: снятие, чёрный список, жалобы',
      () async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    final AppDependencies deps = AppDependencies.local(
      AppDatabase.withPath(inMemoryDatabasePath),
      sessionStorage: InMemorySessionStorage(),
      aiKeyStore: InMemoryAiKeyStore(),
      preferencesRepository: InMemoryPreferencesRepository(),
    );
    final ModerationRepository moderation = deps.moderationRepository;
    await deps.demoDataService.fill();
    Future<Product> find(String name) async => (await deps.productRepository
            .getProducts(const ProductFilter(includeBlocked: true)))
        .firstWhere((p) => p.name == name);
    final Product burner = await find(DemoDataService.suspiciousName);
    await moderation.blockProduct(burner, WarningReason.forbidden);
    await moderation.blacklistSeller(burner.sellerId!, 'Сибутрамин');
    expect((await find(DemoDataService.suspiciousName)).isBlocked, isTrue);

    await deps.demoDataService.fill();
    final Product again = await find(DemoDataService.suspiciousName);
    expect(again.isBlocked, isFalse);
    expect(again.isPendingReview, isTrue);
    expect(again.decision, isNull);
    expect(await moderation.isBlacklisted(again.sellerId!), isFalse);
    expect((await moderation.actionLog()).map((a) => a.action),
        isNot(contains('Внёс в чёрный список')));
    expect(
        (await moderation.reviewedProducts())
            .where((p) => p.name == DemoDataService.suspiciousName),
        isEmpty);
    expect(await moderation.pendingAppeals(), hasLength(1));
  });
}
