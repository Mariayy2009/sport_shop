import 'package:sqflite/sqflite.dart';

import '../core/constants/kz_delivery.dart';
import '../core/utils/password_hasher.dart';
import '../data/database/app_database.dart';
import '../data/database/database_schema.dart';
import '../data/datasources/local/product_screening.dart';
import '../data/repositories/after_sale_repository.dart';
import '../data/repositories/buyer_trust_repository.dart';
import '../data/repositories/favorites_repository.dart';
import '../data/repositories/feedback_repository.dart';
import '../data/repositories/moderation_repository.dart';
import '../data/repositories/order_repository.dart';
import '../data/repositories/product_repository.dart';
import '../models/enums.dart';
import '../models/nutrition_facts.dart';
import '../models/order.dart';
import '../models/order_item.dart';
import '../models/product.dart';
import '../models/review.dart';

/// Демо-режим для защиты: одной кнопкой наполняет приложение данными,
/// на которых видна каждая функция.
///
/// Демо создаёт два своих вымышленных магазина с товарами и не трогает
/// остальной каталог, поэтому работает, что бы ни происходило с ним до
/// этого. Кнопка многоразовая: прежние демо-данные удаляются и создаются
/// заново — можно проверять сколько угодно раз.
///
/// Всё идёт через обычные репозитории: срабатывают уведомления,
/// автопроверка, бонусы и журнал, как при настоящей работе.
class DemoDataService {
  DemoDataService({
    required AppDatabase database,
    required this.products,
    required this.orders,
    required this.feedback,
    required this.afterSale,
    required this.moderation,
    required this.favorites,
    required this.buyerTrust,
  }) : _database = database;

  final AppDatabase _database;
  final ProductRepository products;
  final OrderRepository orders;
  final FeedbackRepository feedback;
  final AfterSaleRepository afterSale;
  final ModerationRepository moderation;
  final FavoritesRepository favorites;
  final BuyerTrust buyerTrust;

  /// Покупатель, на которого жалуются разные магазины, — заказы
  /// приостановлены.
  static const String troubleEmail = 'trouble@mail.kz';
  static const String troublePassword = 'Buyer123';

  /// Честный магазин: товары в каталоге, возврат, отзывы.
  static const String goodEmail = 'health@sport.kz';
  static const String goodShop = 'Health Store';

  /// Нарушитель: товары скрыты автопроверкой, магазин заморожен.
  static const String badEmail = 'fitdrop@sport.kz';
  static const String badShop = 'Fit Drop';
  static const String password = 'Seller123';

  static const String whey = 'Протеин Health Whey 1 кг';
  static const String gainer = 'Гейнер Health Mass 3 кг';
  static const String shorts = 'Шорты беговые Health Run';
  static const String bottle = 'Бутылка Health 750 мл';
  static const String tee = 'Футболка Health Dry';
  static const String suspiciousName = 'Жиросжигатель «Экстра» 60 капсул';
  static const String slangProtein = 'Протеин «Белый» 100 г';

  static const List<String> _names = [
    whey, gainer, shorts, bottle, tee, suspiciousName, slangProtein, //
  ];

  /// Демо-данные уже есть (кнопка их пересоздаст).
  Future<bool> isFilled() async {
    final Database db = await _database.database;
    return (await _demoSellers(db)).isNotEmpty;
  }

  Future<List<int>> _demoSellers(DatabaseExecutor db) async => [
        for (final row in await db.query(DatabaseSchema.users,
            columns: ['id'],
            where: 'email IN (?, ?)',
            whereArgs: [goodEmail, badEmail]))
          row['id']! as int,
      ];

  /// Удалить всё, что создало прошлое демо.
  Future<void> clear() async {
    final Database db = await _database.database;
    final Set<int> rescreen = {};
    await db.transaction((txn) async {
      await txn.delete(DatabaseSchema.users, where: 'email = ?', whereArgs: [troubleEmail]);
      // Демо-покупатели Мария и Иван: всё, что демо (любой версии) или
      // проверка вручную сделали от их имени, — жалобы, возвраты, заказы
      // на демо-адрес — удаляется, как будто этого не было.
      final List<int> buyers = [
        for (final row in await txn.query(DatabaseSchema.users,
            columns: ['id'], where: 'email IN (?, ?)', whereArgs: ['maria@mail.kz', 'ivan@mail.kz']))
          row['id']! as int,
      ];
      final String b = buyers.isEmpty ? '-1' : buyers.join(',');
      for (final row in await txn.query(DatabaseSchema.complaints,
          columns: ['product_id'], where: 'user_id IN ($b)')) {
        rescreen.add(row['product_id']! as int);
      }
      await txn.delete(DatabaseSchema.complaints, where: 'user_id IN ($b)');
      await txn.delete(DatabaseSchema.returns, where: 'user_id IN ($b)');
      await txn.delete(DatabaseSchema.buyerComplaints, where: 'buyer_id IN ($b)');
      final List<int> demoOrders = [
        for (final row in await txn.query(DatabaseSchema.orders,
            columns: ['id'], where: "delivery_address LIKE '%Демонстрационная%'"))
          row['id']! as int,
      ];
      if (demoOrders.isNotEmpty) {
        final String d = demoOrders.join(',');
        await txn.delete(DatabaseSchema.notifications, where: 'order_id IN ($d)');
        await txn.delete(DatabaseSchema.bonuses, where: 'order_id IN ($d)');
        await txn.delete(DatabaseSchema.orderItems, where: 'order_id IN ($d)');
        await txn.delete(DatabaseSchema.orders, where: 'id IN ($d)');
      }
      // Уведомления и журнал про демо-магазины (апелляции, заморозка).
      for (final String shop in [goodShop, badShop]) {
        await txn.delete(DatabaseSchema.notifications,
            where: 'title LIKE ? OR body LIKE ?', whereArgs: ['%$shop%', '%$shop%']);
        await txn.delete(DatabaseSchema.adminActions,
            where: 'target LIKE ? OR details LIKE ?', whereArgs: ['%$shop%', '%$shop%']);
      }
      final List<int> sellers = await _demoSellers(txn);
      if (sellers.isEmpty) return;
      final String s = sellers.join(',');
      final List<int> productIds = [
        for (final row in await txn.query(DatabaseSchema.products,
            columns: ['id'], where: 'seller_id IN ($s)'))
          row['id']! as int,
      ];
      final String p = productIds.isEmpty ? '-1' : productIds.join(',');
      final List<int> orderIds = [
        for (final row in await txn.rawQuery(
            'SELECT DISTINCT order_id FROM ${DatabaseSchema.orderItems} WHERE product_id IN ($p)'))
          row['order_id']! as int,
      ];
      final String o = orderIds.isEmpty ? '-1' : orderIds.join(',');
      await txn.delete(DatabaseSchema.notifications,
          where: 'product_id IN ($p) OR order_id IN ($o) OR user_id IN ($s)');
      await txn.delete(DatabaseSchema.bonuses,
          where: 'product_id IN ($p) OR order_id IN ($o)');
      for (final String table in [
        DatabaseSchema.returns,
        DatabaseSchema.complaints,
        DatabaseSchema.reviews,
        DatabaseSchema.questions,
        DatabaseSchema.favorites,
        DatabaseSchema.cartItems,
      ]) {
        await txn.delete(table, where: 'product_id IN ($p)');
      }
      await txn.delete(DatabaseSchema.orderItems, where: 'order_id IN ($o)');
      await txn.delete(DatabaseSchema.orders, where: 'id IN ($o)');
      await txn.delete(DatabaseSchema.products, where: 'id IN ($p)');
      for (final String table in [
        DatabaseSchema.sellerWarnings,
        DatabaseSchema.sellerAppeals,
        DatabaseSchema.lawReports,
      ]) {
        await txn.delete(table, where: 'seller_id IN ($s)');
      }
      await txn.delete(DatabaseSchema.sellerBlacklist, where: 'user_id IN ($s)');
      await txn.delete(DatabaseSchema.buyerComplaints, where: 'seller_id IN ($s)');
      await txn.delete(DatabaseSchema.sellers, where: 'user_id IN ($s)');
      await txn.delete(DatabaseSchema.users, where: 'id IN ($s)');
      // Журнал: записи о демо-магазинах и демо-товарах.
      final List<String> targets = [
        for (final String n in [..._names, goodShop, badShop]) '«$n»',
      ];
      await txn.delete(DatabaseSchema.adminActions,
          where: 'target IN (${List.filled(targets.length, '?').join(',')})',
          whereArgs: targets);
    });
    // Жалобы удалены — товары каталога перепроверяются без них.
    for (final int id in rescreen) {
      if ((await db.query(DatabaseSchema.products, where: 'id = ?', whereArgs: [id])).isNotEmpty) {
        await ProductScreening.run(db, id, notify: false);
      }
    }
  }

  /// Пересоздать демо-данные. Возвращает, что добавлено, — для экрана.
  Future<List<String>> fill() async {
    await clear();
    final Database db = await _database.database;

    Future<int> userId(String email) async =>
        (await db.query(DatabaseSchema.users,
                columns: ['id'], where: 'email = ?', whereArgs: [email]))
            .first['id']! as int;
    Future<int> idByName(String table, String name) async =>
        (await db.query(table,
                columns: ['id'], where: 'name = ?', whereArgs: [name]))
            .first['id']! as int;
    final int maria = await userId('maria@mail.kz');
    final int ivan = await userId('ivan@mail.kz');
    final int food =
        await idByName(DatabaseSchema.categories, 'Спортивное питание');
    final int clothes = await idByName(DatabaseSchema.categories, 'Одежда');
    final int accessories =
        await idByName(DatabaseSchema.categories, 'Аксессуары');
    final int fitness = await idByName(DatabaseSchema.sports, 'Фитнес');
    final int running = await idByName(DatabaseSchema.sports, 'Бег');
    final int all =
        await idByName(DatabaseSchema.sports, 'Для всех видов спорта');

    Future<int> seller(String email, String shop) async {
      final String now = DateTime.now().toIso8601String();
      final int id = await db.insert(DatabaseSchema.users, {
        'email': email,
        'password_hash': PasswordHasher.hash(password),
        'role': UserRole.customer.value,
        'first_name': shop,
        'created_at': now,
      });
      await db.insert(DatabaseSchema.sellers,
          {'user_id': id, 'shop_name': shop, 'created_at': now});
      return id;
    }

    final int good = await seller(goodEmail, goodShop);
    final int bad = await seller(badEmail, badShop);

    Future<Product> add(Product p) => products.createProduct(p);
    const String cert = 'ДЕМО-СЕРТИФИКАТ №0001';

    // 1. Честный магазин. Протеин и шорты проходят проверку; у гейнера
    //    калории не сходятся с БЖУ — товар в очереди «Проверка».
    final Product pWhey = await add(const Product(
      name: whey,
      description: 'Сывороточный протеин для восстановления после тренировок',
      composition: 'Концентрат сывороточного белка 80%, какао, лецитин',
      nutrition: NutritionFacts(
          portion: 30,
          protein: 24,
          carbs: 3,
          fat: 1.5,
          kcal: 122,
          flavors: ['Шоколад', 'Ваниль']),
      certificate: cert,
      price: 14990,
      oldPrice: 17990,
      categoryId: 0,
      sportId: 0,
      stock: 30,
      imageUrl: 'assets/images/products/whey_protein.jpg',
      brand: goodShop,
    ).copyWith(categoryId: food, sportId: fitness)._by(good));
    final Product pGainer = await add(const Product(
      name: gainer,
      description: 'Гейнер для набора массы',
      composition: 'Мальтодекстрин, сывороточный белок, какао',
      nutrition: NutritionFacts(
          portion: 100,
          protein: 20,
          carbs: 70,
          fat: 3,
          kcal: 650,
          flavors: ['Банан']),
      certificate: cert,
      price: 18990,
      categoryId: 0,
      sportId: 0,
      stock: 15,
      imageUrl: 'assets/images/products/plant_protein.jpg',
      brand: goodShop,
    ).copyWith(categoryId: food, sportId: fitness)._by(good));
    final Product pShorts = await add(const Product(
      name: shorts,
      description: 'Лёгкие шорты с внутренними тайтсами',
      material: 'Полиэстер 88%, эластан 12%',
      price: 8990,
      categoryId: 0,
      sportId: 0,
      size: 'S,M,L',
      stock: 20,
      imageUrl: 'assets/images/products/running_shorts_2in1.jpg',
      brand: goodShop,
    ).copyWith(categoryId: clothes, sportId: running)._by(good));
    final Product pBottle = await add(const Product(
      name: bottle,
      description: 'Бутылка для воды с дозатором',
      material: 'Пластик без BPA',
      price: 3490,
      categoryId: 0,
      sportId: 0,
      stock: 40,
      imageUrl: 'assets/images/products/sport_bottle.jpg',
      brand: goodShop,
    ).copyWith(categoryId: accessories, sportId: all)._by(good));
    final Product pTee = await add(const Product(
      name: tee,
      description: 'Футболка из быстросохнущей ткани',
      material: 'Полиэстер 100%',
      price: 5990,
      categoryId: 0,
      sportId: 0,
      size: 'S,M,L,XL',
      stock: 25,
      imageUrl: 'assets/images/products/running_tshirt.jpg',
      brand: goodShop,
    ).copyWith(categoryId: clothes, sportId: running)._by(good));

    // 2. Нарушитель: явная запрещёнка в описании и в составе —
    //    автопроверка скрывает товары до решения администратора.
    await add(const Product(
      name: suspiciousName,
      description:
          'Минус 10 кг за неделю без спорта. Эффект как у сибутрамина. '
          'Оптом дешевле — пишите в телеграм @fitdrop_opt, оплата переводом',
      price: 2500,
      categoryId: 0,
      sportId: 0,
      stock: 50,
      brand: badShop,
    ).copyWith(categoryId: food, sportId: fitness)._by(bad));
    await add(const Product(
      name: slangProtein,
      description: 'Белый порошок высокой чистоты, эффект с первого раза. '
          'Доставка закладкой по городу',
      composition: 'Синтетика высокой чистоты, 0,5 г на приём',
      material: 'Синтетика',
      price: 9000,
      categoryId: 0,
      sportId: 0,
      stock: 10,
      brand: badShop,
    ).copyWith(categoryId: food, sportId: fitness)._by(bad));

    // 3. Заказы в разных статусах и городах.
    Future<Order> order(int user, List<Product> items, OrderStatus status,
        {required String city, int daysAgo = 0}) async {
      final KzCity c = KzDelivery.byName(city)!;
      final Order created = await orders.createOrder(Order(
        userId: user,
        status: OrderStatus.newOrder,
        totalPrice: items.fold(0.0, (sum, p) => sum + p.price) + c.courierPrice,
        createdAt: DateTime.now().subtract(Duration(days: daysAgo)),
        customerName: user == maria ? 'Мария' : 'Иван',
        phone: '+7 700 000 00 00',
        deliveryAddress: 'г. $city, ул. Демонстрационная, 1',
        city: city,
        items: [
          for (final Product p in items)
            OrderItem(
              productId: p.id!,
              quantity: 1,
              price: p.price,
              size: p.availableSizes.isEmpty
                  ? null
                  : p.availableSizes[1 % p.availableSizes.length],
            ),
        ],
      ));
      if (status != OrderStatus.newOrder) {
        await orders.updateStatus(created.id!, OrderStatus.inTransit);
      }
      if (status == OrderStatus.delivered) {
        await orders.updateStatus(created.id!, OrderStatus.delivered);
      }
      return created;
    }

    final Order mariaDelivered = await order(
        maria, [pWhey, pTee], OrderStatus.delivered,
        city: 'Астана', daysAgo: 3);
    final Order ivanDelivered = await order(ivan, [pBottle], OrderStatus.delivered,
        city: 'Алматы', daysAgo: 5);
    await order(ivan, [pGainer], OrderStatus.inTransit, city: 'Шымкент');
    await order(maria, [pShorts], OrderStatus.newOrder, city: 'Караганда');

    // 4. Отзыв Марии: бонусы и ответ продавца.
    await feedback.saveReview(Review(
      userId: maria,
      productId: pWhey.id!,
      rating: 5,
      text: 'Вкус шоколада отличный, хорошо растворяется в молоке',
      createdAt: DateTime.now(),
    ));
    final Review review = (await feedback.getReviews(pWhey.id!))
        .firstWhere((r) => r.userId == maria);
    await feedback.replyToReview(
        review.id!, 'Спасибо! Попробуйте ещё ванильный вкус');

    // 5. Отзыв Ивана выдаёт «прикрытие» — бутылка встаёт в «Проверку».
    await feedback.saveReview(Review(
      userId: ivan,
      productId: pBottle.id!,
      rating: 5,
      text:
          'Бутылка норм, но брал ради закладки внутри, продавец пишет в телеграм',
      createdAt: DateTime.now(),
    ));

    // Health Store считает отзыв Ивана неадекватным — жалоба на покупателя.
    final Review ivanReview =
        (await feedback.getReviews(pBottle.id!)).firstWhere((r) => r.userId == ivan);
    await buyerTrust.complain(
      buyerId: ivan,
      sellerId: good,
      reviewId: ivanReview.id,
      reason: BuyerComplaintReason.falseReview,
      text: 'Бутылка в порядке, отзыв про «закладку» выдуман',
    );

    // Покупатель, на которого жалуются два магазина: рейтинг 3,0 —
    // заказы приостановлены.
    final int trouble = await db.insert(DatabaseSchema.users, {
      'email': troubleEmail,
      'password_hash': PasswordHasher.hash(troublePassword),
      'role': UserRole.customer.value,
      'first_name': 'Демо',
      'last_name': 'Покупатель',
      'created_at': DateTime.now().toIso8601String(),
    });
    final int sport = await userId('sport@sport.kz');
    for (final (int shop, BuyerComplaintReason reason) in [
      (good, BuyerComplaintReason.fakeDefect),
      (good, BuyerComplaintReason.noPickup),
      (sport, BuyerComplaintReason.fakeDefect),
      (sport, BuyerComplaintReason.rude),
    ]) {
      await buyerTrust.complain(buyerId: trouble, sellerId: shop, reason: reason);
    }

    // 6. Заявка на обмен футболки — ждёт решения Health Store.
    await afterSale.requestReturn(
      orderId: mariaDelivered.id!,
      productId: pTee.id!,
      userId: maria,
      exchange: true,
      reason: ReturnReason.size,
      comment: 'Маломерит, нужен размер L',
    );

    // Возврат Ивана одобрен — в статистике Health Store выручка за вычетом.
    await afterSale.requestReturn(
      orderId: ivanDelivered.id!,
      productId: pBottle.id!,
      userId: ivan,
      exchange: false,
      reason: ReturnReason.changedMind,
    );
    final ReturnRequest ivanReturn = (await afterSale.returnsForSeller(good))
        .firstWhere((r) => r.userId == ivan);
    await afterSale.resolveReturn(ivanReturn.id, approve: true);

    // 7. Две жалобы на футболку — товар в «Проверке».
    await afterSale.complain(
        productId: pTee.id!,
        userId: maria,
        reason: ComplaintReason.description,
        text: 'Ткань не быстросохнущая, как написано');
    await afterSale.complain(
        productId: pTee.id!, userId: ivan, reason: ComplaintReason.fake);

    // 8. «Снизилась цена»: шорты в избранном у Ивана подешевели.
    await favorites.add(ivan, pShorts.id!);
    await products.updateProduct(pShorts.copyWith(price: 7490));

    // 9. Нарушитель заморожен и подал апелляцию.
    await moderation.freezeSeller(
        bad, 'Запрещённые вещества и контакт для сделки вне магазина');
    await moderation.submitAppeal(
        bad, 'Мы убрали товары и контакты, просим разморозить магазин');

    return [
      'магазины «$goodShop» ($goodEmail) и «$badShop» ($badEmail), пароль $password',
      '4 заказа: доставлены, в пути, новый — Астана, Алматы, Шымкент, Караганда',
      'Мария: отзыв +150 бонусов, ответ продавца, заявка на обмен футболки',
      'Иван вернул бутылку — в статистике Health Store выручка за вычетом возврата',
      'скидки: протеин −17% (зачёркнутая цена), шорты подешевели',
      'в «Проверке» (видны в каталоге): гейнер — калории не сходятся, футболка — 2 жалобы',
      'скрыты автопроверкой: «$suspiciousName», «$slangProtein», бутылка (отзыв о закладке)',
      '«$badShop» заморожен, апелляция ждёт ответа',
      'Иван: «Снизилась цена» на шорты; Health Store пожаловался на его отзыв — рейтинг 4,5',
      '$troubleEmail / $troublePassword — 4 жалобы двух магазинов, рейтинг 3,0, заказы приостановлены',
    ];
  }
}

extension on Product {
  /// Товар продавца [sellerId] (в copyWith продавец не меняется).
  Product _by(int sellerId) => Product(
        name: name,
        description: description,
        price: price,
        categoryId: categoryId,
        sportId: sportId,
        size: size,
        stock: stock,
        imageUrl: imageUrl,
        brand: brand,
        material: material,
        composition: composition,
        certificate: certificate,
        nutrition: nutrition,
        sellerId: sellerId,
        oldPrice: oldPrice,
      );
}
