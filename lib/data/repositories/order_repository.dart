import '../../models/enums.dart';
import '../../models/order.dart';

/// Контракт работы с заказами.
abstract class OrderRepository {
  /// Сохраняет заказ с позициями и возвращает его с присвоенным номером.
  Future<Order> createOrder(Order order);

  Future<List<Order>> getOrdersByUser(int userId);

  Future<Order?> getOrderById(int orderId);

  // Для будущей административной части
  Future<List<Order>> getAllOrders();

  Future<void> updateStatus(int orderId, OrderStatus status);

  /// Заказы с товарами продавца — для кабинета продавца.
  Future<List<Order>> getOrdersForSeller(int sellerId);

  /// «Где товар» — пишет продавец или магазин. null — убрать.
  Future<void> updateTracking(int orderId, String? note);

  /// Продажи товаров продавца: штуки, выручка, самый популярный товар.
  Future<SellerStats> sellerStats(int sellerId);

  /// Адрес с прошлого заказа: (город, улица и дом) — не вводить заново.
  Future<(String?, String?)> savedAddress(int userId);

  Future<void> saveAddress(int userId, String? city, String? address);
}

/// Статистика продавца для вкладки «Статистика».
/// Продажи продавца за один месяц (чистые — за вычетом возвратов).
class MonthStats {
  const MonthStats({
    required this.month,
    this.orders = 0,
    this.sold = 0,
    this.revenue = 0,
    this.refunded = 0,
  });

  /// Первое число месяца.
  final DateTime month;
  final int orders;
  final int sold;
  final double revenue;
  final double refunded;
}

class SellerStats {
  const SellerStats({
    required this.orders,
    required this.sold,
    required this.revenue,
    required this.monthSold,
    required this.monthRevenue,
    this.topProduct,
    this.topSold = 0,
    this.top = const [],
    this.returned = 0,
    this.refunded = 0,
    this.monthRefunded = 0,
    this.exchanged = 0,
    this.pendingReturns = 0,
    this.months = const [],
  });

  /// Последние 12 месяцев, новые сверху.
  final List<MonthStats> months;

  /// Возвраты с возвратом денег (одобренные): штук и сумма.
  /// Уже вычтены из [revenue] и [monthRevenue] — это чистая выручка.
  final int returned;
  final double refunded;
  final double monthRefunded;

  /// Одобренные обмены — выручку не меняют.
  final int exchanged;

  /// Заявки, которые продавец ещё не рассмотрел.
  final int pendingReturns;

  /// Выручка до возвратов.
  double get grossRevenue => revenue + refunded;

  /// Заказов, в которых есть товары продавца.
  final int orders;
  final int sold;
  final double revenue;

  /// За текущий месяц.
  final int monthSold;
  final double monthRevenue;
  final String? topProduct;
  final int topSold;

  /// Лучшие товары: название → продано штук.
  final List<(String, int, double)> top;
}
