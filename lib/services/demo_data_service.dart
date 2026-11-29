import 'package:sqflite/sqflite.dart';

import '../core/constants/kz_delivery.dart';
import '../core/utils/password_hasher.dart';
import '../data/database/app_database.dart';
import '../data/database/database_schema.dart';
import '../data/repositories/after_sale_repository.dart';
import '../data/repositories/favorites_repository.dart';
import '../data/repositories/feedback_repository.dart';
import '../data/repositories/moderation_repository.dart';
import '../data/repositories/order_repository.dart';
import '../data/repositories/product_repository.dart';
import '../models/enums.dart';
import '../models/order.dart';
import '../models/order_item.dart';
import '../models/product.dart';
import '../models/product_filter.dart';
import '../models/review.dart';

/// Демо-режим для защиты: одной кнопкой наполняет приложение живыми
/// данными — заказы в разных статусах, отзывы с ответом продавца,
/// заявка на возврат, жалобы, подозрительный товар в очереди проверки,
/// замороженный магазин с апелляцией, «Снизилась цена».
///
/// Всё создаётся через обычные репозитории, поэтому срабатывают те же
/// уведомления, автопроверка и журнал, что и при реальной работе.
/// Демо-магазин «Fit Drop» — вымышленный, юридических данных у него нет.
class DemoDataService {
  DemoDataService({
    required AppDatabase database,
    required this.products,
    required this.orders,
    required this.feedback,
    required this.afterSale,
    required this.moderation,
    required this.favorites,
  }) : _database = database;

  final AppDatabase _database;
  final ProductRepository products;
  final OrderRepository orders;
  final FeedbackRepository feedback;
  final AfterSaleRepository afterSale;
  final ModerationRepository moderation;
  final FavoritesRepository favorites;

  static const String demoSellerEmail = 'fitdrop@sport.kz';
  static const String demoShop = 'Fit Drop';
  static const String suspiciousName = 'Жиросжигатель «Экстра» 60 капсул';

  /// Демо-данные уже добавлены.
  Future<bool> isFilled() async {
    final Database db = await _database.database;
    return (await db.query(DatabaseSchema.users,
            where: 'email = ?', whereArgs: [demoSellerEmail]))
        .isNotEmpty;
  }

  /// Наполнить. Возвращает, что добавлено, — для сообщения на экране.
  Future<List<String>> fill() async {
    if (await isFilled()) return const [];
    final Database db = await _database.database;

    Future<int> userId(String email) async =>
        (await db.query(DatabaseSchema.users,
                columns: ['id'], where: 'email = ?', whereArgs: [email]))
            .first['id']! as int;
    final int maria = await userId('maria@mail.kz');
    final int ivan = await userId('ivan@mail.kz');

    final List<Product> catalog =
        await products.getProducts(const ProductFilter());
    Product named(String name) => catalog.firstWhere((p) => p.name == name,
        orElse: () =>
            catalog.firstWhere((p) => p.name.contains(name.split(' ').first)));
    final Product whey = named('Протеин сывороточный 900 г');
    final Product kimono = catalog.firstWhere((p) => p.name.contains('Кимоно'));
    final List<Product> sport = catalog
        .where((p) => p.sellerName == 'SPORT' && p.isAvailable && !p.isFood)
        .take(3)
        .toList();

    Future<Order> order(int user, List<Product> items, OrderStatus status,
        {String city = 'Астана', int daysAgo = 0, String? note}) async {
      final KzCity c = KzDelivery.byName(city)!;
      final double sum = items.fold(0.0, (s, p) => s + p.price);
      final Order created = await orders.createOrder(Order(
        userId: user,
        status: OrderStatus.newOrder,
        totalPrice: sum + c.courierPrice,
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
              size: p.availableSizes.isEmpty ? null : p.availableSizes.first,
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

    // 1. Заказы в разных статусах и городах.
    final Order delivered = await order(
        maria, [whey, if (sport.isNotEmpty) sport.first], OrderStatus.delivered,
        daysAgo: 3);
    await order(
        ivan, [if (sport.length > 1) sport[1] else whey], OrderStatus.inTransit,
        city: 'Алматы');
    await order(maria, [kimono], OrderStatus.newOrder, city: 'Караганда');

    // 2. Отзывы: один с ответом продавца.
    await feedback.saveReview(Review(
      userId: maria,
      productId: whey.id!,
      rating: 4,
      text: 'Вкус шоколада отличный, но в холодной воде растворяется хуже',
      createdAt: DateTime.now(),
    ));
    final Review review = (await feedback.getReviews(whey.id!))
        .firstWhere((r) => r.userId == maria);
    await feedback.replyToReview(
        review.id!, 'Спасибо! Используйте шейкер с шариком — комков не будет');

    // 3. Заявка на возврат — ждёт решения продавца SPORT.
    if (sport.isNotEmpty) {
      await afterSale.requestReturn(
        orderId: delivered.id!,
        productId: sport.first.id!,
        userId: maria,
        exchange: true,
        reason: ReturnReason.size,
        comment: 'Маломерит, нужен размер больше',
      );
    }

    // 4. Две жалобы — товар встаёт в очередь «Проверка».
    await afterSale.complain(
        productId: kimono.id!,
        userId: maria,
        reason: ComplaintReason.description,
        text: 'Плотность ткани меньше, чем указано');
    await afterSale.complain(
        productId: kimono.id!, userId: ivan, reason: ComplaintReason.fake);

    // 5. «Снизилась цена»: товар в избранном у Ивана подешевел на 10%.
    final Product drop = sport.length > 2 ? sport[2] : whey;
    await favorites.add(ivan, drop.id!);
    await products.updateProduct(
        drop.copyWith(price: (drop.price * 0.9).roundToDouble()));

    // 6. Вымышленный магазин: подозрительный товар скрыт автопроверкой,
    //    магазин заморожен, продавец подал апелляцию.
    final int seller = await db.insert(DatabaseSchema.users, {
      'email': demoSellerEmail,
      'password_hash': PasswordHasher.hash('Seller123'),
      'role': UserRole.customer.value,
      'first_name': 'Демо',
      'last_name': 'Продавец',
      'created_at': DateTime.now().toIso8601String(),
    });
    await db.insert(DatabaseSchema.sellers, {
      'user_id': seller,
      'shop_name': demoShop,
      'created_at': DateTime.now().toIso8601String(),
    });
    await products.createProduct(Product(
      name: suspiciousName,
      description:
          'Минус 10 кг за неделю без спорта. Эффект как у сибутрамина. '
          'Оптом дешевле — пишите в телеграм @fitdrop_opt, оплата переводом',
      price: 2500,
      categoryId: whey.categoryId,
      sportId: whey.sportId,
      stock: 50,
      brand: demoShop,
      sellerId: seller,
    ));
    await moderation.freezeSeller(seller,
        'Товар с запрещённым веществом и контакт для сделки вне магазина');
    await moderation.submitAppeal(
        seller, 'Мы убрали товар и контакты, просим разморозить магазин');

    return [
      '3 заказа: доставлен, в пути, новый (Астана, Алматы, Караганда)',
      'отзыв с ответом продавца',
      'заявка на обмен у продавца SPORT',
      '2 жалобы на «${kimono.name}» — товар в «Проверке»',
      '«Снизилась цена» у Ивана',
      'подозрительный товар «$suspiciousName» скрыт автопроверкой',
      'магазин «$demoShop» заморожен, апелляция ждёт ответа',
    ];
  }
}
