import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import '../database/database_schema.dart';
import '../datasources/local/product_screening.dart';
import 'notification_repository.dart';

/// Причина возврата или обмена.
enum ReturnReason {
  defect('Брак или повреждение', anyGoods: true),
  wrongItem('Привезли не тот товар', anyGoods: true),
  size('Не подошёл размер'),
  look('Не подошёл цвет или фасон'),
  changedMind('Передумал');

  const ReturnReason(this.label, {this.anyGoods = false});

  final String label;

  /// Подходит и для спортпита. Продукты питания надлежащего качества
  /// по закону не возвращаются — только брак или пересорт.
  final bool anyGoods;

  static ReturnReason? fromLabel(String? label) {
    for (final ReturnReason r in values) {
      if (r.label == label) return r;
    }
    return null;
  }
}

/// Заявка на возврат или обмен одного товара из заказа.
class ReturnRequest {
  const ReturnRequest({
    required this.id,
    required this.orderId,
    required this.productId,
    required this.userId,
    this.sellerId,
    required this.exchange,
    required this.reason,
    this.comment,
    required this.status,
    this.reply,
    required this.createdAt,
    this.productName,
    this.customerName,
  });

  factory ReturnRequest.fromMap(Map<String, Object?> map) => ReturnRequest(
        id: map['id']! as int,
        orderId: map['order_id']! as int,
        productId: map['product_id']! as int,
        userId: map['user_id']! as int,
        sellerId: map['seller_id'] as int?,
        exchange: map['kind'] == 'exchange',
        reason: map['reason']! as String,
        comment: map['comment'] as String?,
        status: map['status']! as String,
        reply: map['reply'] as String?,
        createdAt: DateTime.parse(map['created_at']! as String),
        productName: map['product_name'] as String?,
        customerName: map['customer_name'] as String?,
      );

  final int id;
  final int orderId;
  final int productId;
  final int userId;
  final int? sellerId;

  /// true — обмен (другой размер, замена брака), false — возврат денег.
  final bool exchange;
  final String reason;
  final String? comment;

  /// pending, approved, rejected.
  final String status;
  final String? reply;
  final DateTime createdAt;
  final String? productName;
  final String? customerName;

  bool get isPending => status == 'pending';

  String get kindLabel => exchange ? 'Обмен' : 'Возврат';

  String get statusLabel => switch (status) {
        'approved' => exchange ? 'Обмен одобрен' : 'Возврат одобрен',
        'rejected' => 'Отклонено',
        _ => 'На рассмотрении у продавца',
      };
}

/// Причина жалобы на товар.
enum ComplaintReason {
  fake('Подделка или не тот бренд'),
  prohibited('Запрещённый или опасный товар'),
  fraud('Продавец обманул'),
  description('Не соответствует описанию'),
  other('Другое');

  const ComplaintReason(this.label);

  final String label;
}

class Complaint {
  const Complaint({
    required this.id,
    required this.productId,
    required this.userId,
    required this.reason,
    this.text,
    required this.createdAt,
    this.productName,
    this.authorName,
  });

  factory Complaint.fromMap(Map<String, Object?> map) => Complaint(
        id: map['id']! as int,
        productId: map['product_id']! as int,
        userId: map['user_id']! as int,
        reason: map['reason']! as String,
        text: map['text'] as String?,
        createdAt: DateTime.parse(map['created_at']! as String),
        productName: map['product_name'] as String?,
        authorName: map['author_name'] as String?,
      );

  final int id;
  final int productId;
  final int userId;
  final String reason;
  final String? text;
  final DateTime createdAt;
  final String? productName;
  final String? authorName;
}

/// После покупки: возвраты и обмены, жалобы покупателей.
abstract class AfterSaleRepository {
  /// Сколько дней после доставки можно вернуть товар надлежащего
  /// качества (Закон РК «О защите прав потребителей», ст. 30).
  static const int returnDays = 14;

  /// Жалоб достаточно, чтобы поставить товар в очередь администратора.
  static const int complaintsToFlag = 2;

  /// Жалоб достаточно, чтобы скрыть товар продавца до проверки.
  static const int complaintsToHold = 4;

  Future<void> requestReturn({
    required int orderId,
    required int productId,
    required int userId,
    required bool exchange,
    required ReturnReason reason,
    String? comment,
  });

  /// Заявки покупателя по заказу: product_id → заявка.
  Future<Map<int, ReturnRequest>> returnsForOrder(int orderId);

  /// Заявки на товары продавца (null — товары магазина SPORT).
  Future<List<ReturnRequest>> returnsForSeller(int? sellerId);

  Future<int> pendingReturnsCount(int sellerId);

  Future<void> resolveReturn(int returnId,
      {required bool approve, String? reply});

  /// Покупатель уже жаловался на этот товар.
  Future<bool> hasComplained(int userId, int productId);

  Future<void> complain({
    required int productId,
    required int userId,
    required ComplaintReason reason,
    String? text,
  });

  /// Все жалобы — для администратора.
  Future<List<Complaint>> complaints();
}

class LocalAfterSaleRepository implements AfterSaleRepository {
  LocalAfterSaleRepository(this._appDatabase);

  final AppDatabase _appDatabase;

  /// Имя и фамилия пользователя u.
  static const String fullName =
      "TRIM(COALESCE(u.first_name, '') || ' ' || COALESCE(u.last_name, ''))";

  static const String _selectReturns =
      'SELECT r.*, p.name AS product_name, $fullName AS customer_name '
      'FROM ${DatabaseSchema.returns} r '
      'JOIN ${DatabaseSchema.products} p ON p.id = r.product_id '
      'JOIN ${DatabaseSchema.users} u ON u.id = r.user_id';

  @override
  Future<void> requestReturn({
    required int orderId,
    required int productId,
    required int userId,
    required bool exchange,
    required ReturnReason reason,
    String? comment,
  }) async {
    final Database db = await _appDatabase.database;
    await db.transaction((txn) async {
      final List<Map<String, Object?>> product = await txn.query(
        DatabaseSchema.products,
        columns: ['name', 'seller_id'],
        where: 'id = ?',
        whereArgs: [productId],
      );
      if (product.isEmpty) return;
      final int? sellerId = product.first['seller_id'] as int?;
      await txn.insert(DatabaseSchema.returns, {
        'order_id': orderId,
        'product_id': productId,
        'user_id': userId,
        'seller_id': sellerId,
        'kind': exchange ? 'exchange' : 'return',
        'reason': reason.label,
        'comment':
            comment == null || comment.trim().isEmpty ? null : comment.trim(),
        'created_at': DateTime.now().toIso8601String(),
      });
      final String title =
          'Заявка на ${exchange ? 'обмен' : 'возврат'} · заказ №$orderId';
      final String body = '«${product.first['name']}»: ${reason.label}';
      if (sellerId != null) {
        await LocalNotificationRepository.push(txn,
            userId: sellerId, title: title, body: body, productId: productId);
      } else {
        // Товары SPORT принимает продавец SPORT (sport@sport.kz) или,
        // если его нет, администраторы.
        for (final Map<String, Object?> admin in await txn.query(
          DatabaseSchema.users,
          columns: ['id'],
          where: 'role = ?',
          whereArgs: ['admin'],
        )) {
          await LocalNotificationRepository.push(txn,
              userId: admin['id']! as int,
              title: title,
              body: body,
              productId: productId);
        }
      }
    });
  }

  @override
  Future<Map<int, ReturnRequest>> returnsForOrder(int orderId) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      '$_selectReturns WHERE r.order_id = ? ORDER BY r.id',
      [orderId],
    );
    return {
      for (final row in rows)
        row['product_id']! as int: ReturnRequest.fromMap(row)
    };
  }

  @override
  Future<List<ReturnRequest>> returnsForSeller(int? sellerId) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      '$_selectReturns WHERE ${sellerId == null ? 'r.seller_id IS NULL' : 'r.seller_id = ?'} '
      "ORDER BY r.status = 'pending' DESC, r.created_at DESC, r.id DESC",
      [if (sellerId != null) sellerId],
    );
    return rows.map(ReturnRequest.fromMap).toList();
  }

  @override
  Future<int> pendingReturnsCount(int sellerId) async {
    final Database db = await _appDatabase.database;
    return Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM ${DatabaseSchema.returns} '
          "WHERE seller_id = ? AND status = 'pending'",
          [sellerId],
        )) ??
        0;
  }

  @override
  Future<void> resolveReturn(int returnId,
      {required bool approve, String? reply}) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows =
        await db.rawQuery('$_selectReturns WHERE r.id = ?', [returnId]);
    if (rows.isEmpty) return;
    final ReturnRequest request = ReturnRequest.fromMap(rows.first);
    final String? note =
        reply == null || reply.trim().isEmpty ? null : reply.trim();
    await db.update(
      DatabaseSchema.returns,
      {
        'status': approve ? 'approved' : 'rejected',
        'reply': note,
        'resolved_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [returnId],
    );
    // Товар без брака возвращается на склад — его можно продать снова.
    if (approve && !request.exchange && request.reason != ReturnReason.defect.label) {
      await db.rawUpdate(
        'UPDATE ${DatabaseSchema.products} SET stock = stock + '
        '(SELECT COALESCE(SUM(quantity), 0) FROM ${DatabaseSchema.orderItems} '
        ' WHERE order_id = ? AND product_id = ?) WHERE id = ?',
        [request.orderId, request.productId, request.productId],
      );
    }
    await LocalNotificationRepository.push(
      db,
      userId: request.userId,
      title: approve
          ? '${request.kindLabel} одобрен · заказ №${request.orderId}'
          : '${request.kindLabel} отклонён · заказ №${request.orderId}',
      body: note ??
          (approve
              ? request.exchange
                  ? 'Курьер заберёт «${request.productName}» и привезёт замену'
                  : 'Курьер заберёт «${request.productName}», деньги вернутся на карту'
              : 'Продавец не принял заявку на «${request.productName}»'),
      productId: request.productId,
    );
  }

  @override
  Future<bool> hasComplained(int userId, int productId) async {
    final Database db = await _appDatabase.database;
    return (Sqflite.firstIntValue(await db.rawQuery(
              'SELECT COUNT(*) FROM ${DatabaseSchema.complaints} '
              'WHERE user_id = ? AND product_id = ?',
              [userId, productId],
            )) ??
            0) >
        0;
  }

  @override
  Future<void> complain({
    required int productId,
    required int userId,
    required ComplaintReason reason,
    String? text,
  }) async {
    final Database db = await _appDatabase.database;
    await db.insert(DatabaseSchema.complaints, {
      'product_id': productId,
      'user_id': userId,
      'reason': reason.label,
      'text': text == null || text.trim().isEmpty ? null : text.trim(),
      'created_at': DateTime.now().toIso8601String(),
    });
    // Автопроверка учитывает число жалоб и их текст.
    await ProductScreening.run(db, productId);
  }

  @override
  Future<List<Complaint>> complaints() async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT c.*, p.name AS product_name, $fullName AS author_name '
      'FROM ${DatabaseSchema.complaints} c '
      'JOIN ${DatabaseSchema.products} p ON p.id = c.product_id '
      'JOIN ${DatabaseSchema.users} u ON u.id = c.user_id '
      'ORDER BY c.created_at DESC, c.id DESC',
    );
    return rows.map(Complaint.fromMap).toList();
  }
}
