import 'package:flutter_test/flutter_test.dart';
import 'package:sport_shop/core/di/app_dependencies.dart';
import 'package:sport_shop/data/database/app_database.dart';
import 'package:sport_shop/data/datasources/local/session_local_datasource.dart';
import 'package:sport_shop/data/repositories/after_sale_repository.dart';
import 'package:sport_shop/data/repositories/moderation_repository.dart';
import 'package:sport_shop/data/repositories/preferences_repository.dart';
import 'package:sport_shop/core/constants/kz_delivery.dart';
import 'package:sport_shop/data/repositories/bonus_repository.dart';
import 'package:sport_shop/models/app_notification.dart';
import 'package:sport_shop/models/cart_item.dart';
import 'package:sport_shop/state/order_state.dart';
import 'package:sport_shop/models/enums.dart';
import 'package:sport_shop/models/nutrition_facts.dart';
import 'package:sport_shop/models/order.dart';
import 'package:sport_shop/models/order_item.dart';
import 'package:sport_shop/models/product.dart';
import 'package:sport_shop/models/product_filter.dart';
import 'package:sport_shop/models/review.dart';
import 'package:sport_shop/models/user.dart';
import 'package:sport_shop/services/assistant/ai_key_store.dart';
import 'package:sport_shop/services/moderation/content_checker.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  late AppDependencies deps;

  setUp(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    deps = AppDependencies.local(
      AppDatabase.withPath(inMemoryDatabasePath),
      sessionStorage: InMemorySessionStorage(),
      aiKeyStore: InMemoryAiKeyStore(),
      preferencesRepository: InMemoryPreferencesRepository(),
    );
  });

  Future<User> login(String email, String password) => deps.authService
      .login(email: email, password: password, rememberMe: false);

  Future<Product> productNamed(String name) async =>
      (await deps.productRepository
              .getProducts(const ProductFilter(includeBlocked: true)))
          .firstWhere((p) => p.name == name);

  Future<List<String>> titles(int userId) async => [
        for (final AppNotification n
            in await deps.notificationRepository.forUser(userId))
          n.title,
      ];

  test('возврат: заявка у продавца, решение приходит покупателю', () async {
    final User seller = await login('sportlife@sport.kz', 'Seller123');
    final User buyer = await login('maria@mail.kz', 'Maria123');
    final Product whey = await productNamed('Протеин сывороточный 900 г');
    final Order order = await deps.orderRepository.createOrder(Order(
      userId: buyer.id!,
      status: OrderStatus.newOrder,
      totalPrice: whey.price,
      createdAt: DateTime.now(),
      items: [OrderItem(productId: whey.id!, quantity: 1, price: whey.price)],
    ));
    await deps.orderRepository.updateStatus(order.id!, OrderStatus.delivered);
    final AfterSaleRepository returns = deps.afterSaleRepository;
    await returns.requestReturn(
      orderId: order.id!,
      productId: whey.id!,
      userId: buyer.id!,
      exchange: false,
      reason: ReturnReason.defect,
      comment: 'Банка вскрыта',
    );
    expect(await titles(seller.id!),
        contains('Заявка на возврат · заказ №${order.id}'));
    expect(await returns.pendingReturnsCount(seller.id!), 1);
    final ReturnRequest request =
        (await returns.returnsForSeller(seller.id!)).first;
    expect(request.reason, ReturnReason.defect.label);
    expect(request.customerName, isNotNull);

    await returns.resolveReturn(request.id, approve: true);
    expect(await returns.pendingReturnsCount(seller.id!), 0);
    expect((await returns.returnsForOrder(order.id!))[whey.id]!.status,
        'approved');
    expect(await titles(buyer.id!),
        contains('Возврат одобрен · заказ №${order.id}'));
  });

  test('спортпит возвращается только при браке или пересорте', () {
    expect(
      [
        for (final r in ReturnReason.values)
          if (r.anyGoods) r
      ],
      [ReturnReason.defect, ReturnReason.wrongItem],
    );
  });

  test('жалобы: две — в очередь администратора, четыре — товар скрыт',
      () async {
    final Product shorts =
        (await deps.productRepository.getProducts(const ProductFilter()))
            .firstWhere((p) => p.sellerId != null && p.moderation == null);
    final List<String> buyers = ['maria@mail.kz'];
    // Демо-покупатель один — остальные жалобы от новых аккаунтов.
    final List<int> ids = [(await login(buyers.first, 'Maria123')).id!];
    for (int i = 0; i < 3; i++) {
      final User user = await deps.authService.register(
        firstName: 'Покупатель',
        lastName: 'Номер$i',
        email: 'buyer$i@mail.kz',
        password: 'Buyer123',
      );
      ids.add(user.id!);
    }
    final AfterSaleRepository repo = deps.afterSaleRepository;
    Future<Product> reload() async => (await deps.productRepository
            .getProducts(const ProductFilter(includeBlocked: true)))
        .firstWhere((p) => p.id == shorts.id);

    await repo.complain(
        productId: shorts.id!, userId: ids[0], reason: ComplaintReason.fake);
    expect((await reload()).moderation, isNull);
    expect(await repo.hasComplained(ids[0], shorts.id!), isTrue);
    await repo.complain(
        productId: shorts.id!,
        userId: ids[1],
        reason: ComplaintReason.description,
        text: 'Ткань другая');
    expect((await reload()).moderation, 'flagged');
    expect((await reload()).risk.map((r) => r.label),
        contains('Жалобы покупателей'));
    await repo.complain(
        productId: shorts.id!, userId: ids[2], reason: ComplaintReason.fake);
    await repo.complain(
        productId: shorts.id!, userId: ids[3], reason: ComplaintReason.fraud);
    expect((await reload()).moderation, 'pending');
    expect((await repo.complaints()).length, greaterThanOrEqualTo(4));
  });

  test(
      'журнал действий: кто снял товар, заморозил магазин, ответил на апелляцию',
      () async {
    final User admin = await login('admin@sport.kz', 'Admin123');
    final User seller = await login('sportlife@sport.kz', 'Seller123');
    final ModerationRepository moderation = deps.moderationRepository
      ..actorId = admin.id;
    final Product whey = await productNamed('Протеин сывороточный 900 г');
    await moderation.blockProduct(whey, WarningReason.forbidden,
        text: 'Проверка');
    await moderation.freezeSeller(seller.id!, 'Жалобы покупателей');
    await moderation.submitAppeal(seller.id!, 'Исправили');
    final SellerAppeal appeal = (await moderation.pendingAppeals()).first;
    await moderation.resolveAppeal(appeal.id,
        accept: false, reply: 'Пришлите сертификат');

    final List<AdminAction> log = await moderation.actionLog();
    final List<String> actions = log.map((a) => a.action).toList();
    expect(
        actions,
        containsAll([
          'Снял товар с продажи',
          'Заморозил магазин',
          'Отклонил апелляцию'
        ]));
    expect(log.firstWhere((a) => a.action == 'Снял товар с продажи').target,
        '«${whey.name}»');
    expect(log.every((a) => a.adminName != null), isTrue);
  });

  test('ответ продавца на отзыв виден под отзывом и приходит автору', () async {
    final User buyer = await login('maria@mail.kz', 'Maria123');
    final Product whey = await productNamed('Протеин сывороточный 900 г');
    await deps.feedbackRepository.saveReview(Review(
      userId: buyer.id!,
      productId: whey.id!,
      rating: 3,
      text: 'Плохо растворяется',
      createdAt: DateTime.now(),
    ));
    final Review review = (await deps.feedbackRepository.getReviews(whey.id!))
        .firstWhere((r) => r.userId == buyer.id);
    await deps.feedbackRepository
        .replyToReview(review.id!, 'Используйте шейкер с шариком');
    final Review answered = (await deps.feedbackRepository.getReviews(whey.id!))
        .firstWhere((r) => r.userId == buyer.id);
    expect(answered.sellerReply, 'Используйте шейкер с шариком');
    expect(await titles(buyer.id!), contains('Продавец ответил на ваш отзыв'));
  });

  test('«Снизилась цена» — уведомление тем, у кого товар в избранном',
      () async {
    final User buyer = await login('maria@mail.kz', 'Maria123');
    final Product drink = await productNamed('Изотоник порошок 500 г');
    await deps.favoritesRepository.add(buyer.id!, drink.id!);
    await deps.productRepository
        .updateProduct(drink.copyWith(price: drink.price + 1000));
    expect(
        await titles(buyer.id!), isNot(contains(startsWith('Снизилась цена'))));
    await deps.productRepository
        .updateProduct(drink.copyWith(price: drink.price * 0.8));
    final AppNotification note =
        (await deps.notificationRepository.forUser(buyer.id!))
            .firstWhere((n) => n.title.startsWith('Снизилась цена'));
    expect(note.body, contains(drink.name));
  });

  test('спортпит: БЖУ в карточке, калькулятор и проверка калорий', () async {
    final Product whey = await productNamed('Протеин сывороточный 900 г');
    expect(whey.nutrition, isNotNull);
    expect(whey.nutrition!.flavors, contains('Шоколад'));
    expect(whey.proteinPortion, (30, 24));
    expect(NutritionFacts.tryParse(whey.nutrition!.toJson())!.kcal, 120);

    RiskReport check(NutritionFacts facts) =>
        ContentChecker.check(name: 'Протеин', price: 10000, facts: facts);
    expect(
        check(const NutritionFacts(
                portion: 30, protein: 24, carbs: 3, fat: 1.5, kcal: 120))
            .reasons,
        isEmpty);
    expect(
        check(const NutritionFacts(portion: 30, protein: 50, kcal: 200))
            .reasons
            .first
            .label,
        'Пищевая ценность не сходится');
    expect(
        check(const NutritionFacts(
                portion: 30, protein: 24, carbs: 3, kcal: 20))
            .reasons
            .first
            .label,
        'Калорийность не сходится с БЖУ');
  });

  test('бонусы: за отзыв о купленном товаре один раз, списание в заказе', () async {
    final User buyer = await login('ivan@mail.kz', 'Ivan1234');
    final Product plant = await productNamed('Протеин растительный гороховый 750 г');
    // Без покупки бонусов нет.
    await deps.feedbackRepository.saveReview(Review(
        userId: buyer.id!, productId: plant.id!, rating: 5,
        text: 'Отличный протеин, вкус какао понравился', createdAt: DateTime.now()));
    expect(await deps.bonusRepository.balance(buyer.id!), 0);
    final Order order = await deps.orderRepository.createOrder(Order(
      userId: buyer.id!,
      status: OrderStatus.newOrder,
      totalPrice: plant.price,
      createdAt: DateTime.now(),
      items: [OrderItem(productId: plant.id!, quantity: 1, price: plant.price)],
    ));
    await deps.orderRepository.updateStatus(order.id!, OrderStatus.delivered);
    await deps.feedbackRepository.saveReview(Review(
        userId: buyer.id!, productId: plant.id!, rating: 5,
        text: 'Отличный протеин, вкус какао понравился', createdAt: DateTime.now(),
        photos: const ['assets/images/products/plant_protein.jpg']));
    expect(await deps.bonusRepository.balance(buyer.id!), 250);
    // Повторный отзыв на тот же товар бонусов не даёт.
    await deps.feedbackRepository.saveReview(Review(
        userId: buyer.id!, productId: plant.id!, rating: 4,
        text: 'Поменял оценку, но всё равно хороший', createdAt: DateTime.now()));
    expect(await deps.bonusRepository.balance(buyer.id!), 250);
    expect(BonusRepository.spendable(250, 500), 150);

    final Product drink = await productNamed('Изотоник порошок 500 г');
    final OrderState state = OrderState(deps.orderRepository);
    final CartItem item = CartItem(product: drink);
    final Order paid = await state.placeOrder(
      userId: buyer.id!,
      items: [item],
      customerName: 'Иван Петров',
      phone: '+7 700 000 00 00',
      deliveryMethod: DeliveryMethod.courier,
      address: 'г. Алматы, пр. Абая, 1',
      city: KzDelivery.byName('Алматы'),
      bonus: 100,
      addressToSave: 'пр. Абая, 1',
    );
    expect(paid.bonusUsed, 100);
    expect(await deps.bonusRepository.balance(buyer.id!), 150);
    expect(await deps.orderRepository.savedAddress(buyer.id!), ('Алматы', 'пр. Абая, 1'));
  });
}
