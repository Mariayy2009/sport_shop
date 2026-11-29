import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import '../database/database_schema.dart';
import 'notification_repository.dart';

/// Операция с бонусами: начисление за отзыв или списание в заказе.
class BonusEntry {
  const BonusEntry({
    required this.amount,
    required this.reason,
    required this.createdAt,
    this.productName,
  });

  factory BonusEntry.fromMap(Map<String, Object?> map) => BonusEntry(
        amount: map['amount']! as int,
        reason: map['reason']! as String,
        createdAt: DateTime.parse(map['created_at']! as String),
        productName: map['product_name'] as String?,
      );

  final int amount;
  final String reason;
  final DateTime createdAt;
  final String? productName;
}

/// Бонусы за отзывы: отзывы помогают покупателям выбирать, а магазинам —
/// расти, поэтому за них платим бонусами. 1 бонус = 1 ₸, ими можно
/// оплатить часть следующего заказа (например, доставку).
abstract class BonusRepository {
  /// За отзыв с текстом о купленном товаре.
  static const int reviewBonus = 150;

  /// Ещё столько, если к отзыву приложено фото.
  static const int photoBonus = 100;

  /// Минимальная длина текста отзыва для бонуса.
  static const int minReviewLength = 20;

  /// Бонусами оплачивается не больше этой доли заказа.
  static const double maxShare = 0.3;

  /// Сколько бонусов можно списать в заказе на [total] ₸.
  static int spendable(int balance, double total) =>
      balance.clamp(0, (total * maxShare).floor());

  Future<int> balance(int userId);

  Future<List<BonusEntry>> history(int userId);

  /// Начислить за отзыв (один раз на товар). Возвращает начисленное.
  static Future<int> awardForReview(
    DatabaseExecutor db, {
    required int userId,
    required int productId,
    required String? text,
    required bool hasPhotos,
    required bool verified,
  }) async {
    if (!verified || (text?.trim().length ?? 0) < minReviewLength) return 0;
    final bool already = (await db.query(
      DatabaseSchema.bonuses,
      columns: ['id'],
      where: 'user_id = ? AND product_id = ? AND amount > 0',
      whereArgs: [userId, productId],
    ))
        .isNotEmpty;
    if (already) return 0;
    final int amount = reviewBonus + (hasPhotos ? photoBonus : 0);
    await db.insert(DatabaseSchema.bonuses, {
      'user_id': userId,
      'amount': amount,
      'reason': hasPhotos ? 'Отзыв с фото' : 'Отзыв',
      'product_id': productId,
      'created_at': DateTime.now().toIso8601String(),
    });
    await LocalNotificationRepository.push(
      db,
      userId: userId,
      title: '+$amount бонусов за отзыв',
      body: 'Спасибо! Бонусами можно оплатить до 30% следующего заказа, '
          'например доставку',
      productId: productId,
    );
    return amount;
  }

  /// Списать в заказе (внутри транзакции создания заказа).
  static Future<void> spend(
    DatabaseExecutor db, {
    required int userId,
    required int amount,
    required int orderId,
  }) async {
    if (amount <= 0) return;
    await db.insert(DatabaseSchema.bonuses, {
      'user_id': userId,
      'amount': -amount,
      'reason': 'Оплата заказа №$orderId',
      'order_id': orderId,
      'created_at': DateTime.now().toIso8601String(),
    });
  }
}

class LocalBonusRepository implements BonusRepository {
  LocalBonusRepository(this._appDatabase);

  final AppDatabase _appDatabase;

  @override
  Future<int> balance(int userId) async {
    final Database db = await _appDatabase.database;
    return Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COALESCE(SUM(amount), 0) FROM ${DatabaseSchema.bonuses} WHERE user_id = ?',
          [userId],
        )) ??
        0;
  }

  @override
  Future<List<BonusEntry>> history(int userId) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT b.*, p.name AS product_name FROM ${DatabaseSchema.bonuses} b '
      'LEFT JOIN ${DatabaseSchema.products} p ON p.id = b.product_id '
      'WHERE b.user_id = ? ORDER BY b.created_at DESC, b.id DESC',
      [userId],
    );
    return rows.map(BonusEntry.fromMap).toList();
  }
}
