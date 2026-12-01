import 'package:flutter_test/flutter_test.dart';
import 'package:sport_shop/core/di/app_dependencies.dart';
import 'package:sport_shop/core/errors/app_exception.dart';
import 'package:sport_shop/data/database/app_database.dart';
import 'package:sport_shop/data/datasources/local/session_local_datasource.dart';
import 'package:sport_shop/data/repositories/buyer_trust_repository.dart';
import 'package:sport_shop/data/repositories/moderation_repository.dart';
import 'package:sport_shop/models/enums.dart';
import 'package:sport_shop/models/order.dart';
import 'package:sport_shop/models/order_item.dart';
import 'package:sport_shop/data/repositories/order_repository.dart';
import 'package:sport_shop/data/repositories/preferences_repository.dart';
import 'package:sport_shop/models/product.dart';
import 'package:sport_shop/models/product_filter.dart';
import 'package:sport_shop/models/user.dart';
import 'package:sport_shop/services/assistant/ai_key_store.dart';
import 'package:sport_shop/services/demo_data_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDependencies deps;

  setUp(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    deps = AppDependencies.local(
      AppDatabase.withPath(inMemoryDatabasePath),
      sessionStorage: InMemorySessionStorage(),
      aiKeyStore: InMemoryAiKeyStore(),
      preferencesRepository: InMemoryPreferencesRepository(),
    );
    await deps.demoDataService.fill();
  });

  Future<int> idOf(String email) async => (await deps.authService
          .login(email: email, password: 'Seller123', rememberMe: false))
      .id!;

  Future<Product> product(String name) async => (await deps.productRepository
          .getProducts(const ProductFilter(includeBlocked: true)))
      .firstWhere((p) => p.name == name);

  test('возврат в статистике продавца: чистая выручка и возвращённое',
      () async {
    final SellerStats stats = await deps.orderRepository
        .sellerStats(await idOf(DemoDataService.goodEmail));
    expect(stats.returned, 1);
    expect(stats.refunded, 3490);
    expect(stats.grossRevenue - stats.revenue, 3490);
    expect(stats.pendingReturns, 1, reason: 'обмен футболки ждёт решения');
  });

  test('скидка: зачёркнутая цена и процент; снижение цены ставит её само',
      () async {
    final Product whey = await product(DemoDataService.whey);
    expect(whey.oldPrice, 17990);
    expect(whey.discountPercent, 17);
    final Product shorts = await product(DemoDataService.shorts);
    expect(shorts.oldPrice, 8990);
    expect(shorts.hasDiscount, isTrue);
    await deps.productRepository.updateProduct(shorts.copyWith(price: 9500));
    expect((await product(DemoDataService.shorts)).oldPrice, isNull);
  });

  test('решение модератора видно в «Проверено»: что, кто, когда', () async {
    final User admin = await deps.authService.login(
        email: 'admin@sport.kz', password: 'Admin123', rememberMe: false);
    final ModerationRepository moderation = deps.moderationRepository
      ..actorId = admin.id;
    final Product gainer = await product(DemoDataService.gainer);
    await moderation.approveProduct(gainer);
    final List<Product> done = await moderation.reviewedProducts();
    final Product decided = done.firstWhere((p) => p.id == gainer.id);
    expect(decided.decision, 'approved');
    expect(decided.decidedBy, isNotEmpty);
    expect(decided.decidedAt, isNotNull);
    expect((await moderation.reviewQueue()).where((p) => p.id == gainer.id),
        isEmpty);
  });

  test('чёрный список: товары сняты, без апелляции, новый магазин не открыть',
      () async {
    final ModerationRepository moderation = deps.moderationRepository;
    final int bad = await idOf(DemoDataService.badEmail);
    await moderation.blacklistSeller(bad, 'Сибутрамин под видом БАДа');
    expect(await moderation.isBlacklisted(bad), isTrue);
    final (SellerStatus status, String? reason) =
        await moderation.statusOf(bad);
    expect(status, SellerStatus.deleted);
    expect(reason, startsWith(ModerationRepository.blacklistPrefix));
    expect((await product(DemoDataService.suspiciousName)).isBlocked, isTrue);
    expect(await moderation.pendingAppeals(), isEmpty);
    expect(() => moderation.submitAppeal(bad, 'Простите'),
        throwsA(isA<AppException>()));
    final SellerSummary summary =
        (await moderation.sellers()).firstWhere((s) => s.userId == bad);
    expect(summary.blacklisted, isTrue);
  });

  test(
      'рейтинг покупателя: жалобы продавцов, лимит от одного магазина, блок заказов',
      () async {
    final User trouble = await deps.authService.login(
        email: DemoDataService.troubleEmail,
        password: DemoDataService.troublePassword,
        rememberMe: false);
    final BuyerRating r = await deps.buyerTrust.rating(trouble.id!);
    expect(r.rating, 3);
    expect(r.canOrder, isFalse);
    final Product whey = await product(DemoDataService.whey);
    expect(
      () => deps.orderRepository.createOrder(Order(
        userId: trouble.id!,
        status: OrderStatus.newOrder,
        totalPrice: whey.price,
        createdAt: DateTime.now(),
        items: [OrderItem(productId: whey.id!, quantity: 1, price: whey.price)],
      )),
      throwsA(isA<AppException>()),
    );
    // Администратор отклонил одну жалобу — заказывать снова можно.
    final BuyerComplaint one = (await deps.buyerTrust.complaints())
        .firstWhere((c) => c.buyerId == trouble.id && c.isActive);
    await deps.buyerTrust.dismiss(one.id);
    expect((await deps.buyerTrust.rating(trouble.id!)).canOrder, isTrue);

    // От одного магазина считается не больше двух жалоб.
    final int ivan = (await deps.authService.login(
            email: 'ivan@mail.kz', password: 'Ivan1234', rememberMe: false))
        .id!;
    expect((await deps.buyerTrust.rating(ivan)).rating, 4.5);
    final int good = await idOf(DemoDataService.goodEmail);
    for (int i = 0; i < 3; i++) {
      await deps.buyerTrust.complain(
          buyerId: ivan, sellerId: good, reason: BuyerComplaintReason.other);
    }
    expect((await deps.buyerTrust.rating(ivan)).rating, 4);
  });

  test('статистика по месяцам; у подтверждённых отзывов есть заказы', () async {
    final SellerStats stats =
        await deps.orderRepository.sellerStats(await idOf('budo@sport.kz'));
    expect(stats.months, hasLength(12));
    expect(stats.sold, greaterThan(0),
        reason: 'у Budo Pro есть подтверждённые отзывы');
    final double sum = stats.months.fold(0.0, (a, m) => a + m.revenue);
    expect(sum, lessThanOrEqualTo(stats.revenue + 0.01));
    final SellerStats health = await deps.orderRepository
        .sellerStats(await idOf(DemoDataService.goodEmail));
    expect(health.months.first.revenue, health.monthRevenue);
    expect(health.months.first.refunded, 3490);
  });

  test('рейтинг продавца: оценки товаров минус предупреждения и жалобы',
      () async {
    final ModerationRepository moderation = deps.moderationRepository;
    final int good = await idOf(DemoDataService.goodEmail);
    final SellerRating r = await moderation.sellerRating(good);
    // Отзывы 5 и 5, жалоб на футболку 2: 5 − 2 × 0,15 = 4,7.
    expect(r.reviewsAverage, 5);
    expect(r.complaints, 2);
    expect(r.rating, closeTo(4.7, 0.001));
    await moderation.warnSeller(
        sellerId: good, reason: WarningReason.values.first);
    expect((await moderation.sellerRating(good)).rating, closeTo(4.4, 0.001));
    expect(
        (await moderation.sellers()).firstWhere((s) => s.userId == good).rating,
        isNotNull);
  });
}
