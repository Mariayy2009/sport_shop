import 'dart:math' as math;

import 'package:sqflite/sqflite.dart';

import '../database/app_database.dart';
import '../database/database_schema.dart';
import 'moderation_repository.dart';
import 'notification_repository.dart';

/// За что продавец жалуется на покупателя.
enum BuyerComplaintReason {
  fakeDefect('Каждый раз «брак», а товар в порядке'),
  falseReview('Ложный или неадекватный отзыв'),
  noPickup('Не забирает заказы'),
  rude('Грубость или угрозы'),
  other('Другое');

  const BuyerComplaintReason(this.label);

  final String label;
}

/// Рейтинг покупателя: 5,0 минус 0,5 за каждую действующую жалобу.
/// От одного продавца считается не больше двух жалоб — один
/// недовольный магазин не может «утопить» покупателя. При рейтинге
/// [BuyerTrust.minToOrder] и ниже заказывать нельзя, пока
/// администратор не разберётся.
class BuyerRating {
  const BuyerRating({
    required this.rating,
    required this.complaints,
    required this.returns,
    required this.defectReturns,
  });

  final double rating;

  /// Действующие жалобы продавцов.
  final int complaints;

  /// Возвраты за последние 90 дней и сколько из них «брак».
  final int returns;
  final int defectReturns;

  bool get canOrder => rating > BuyerTrust.minToOrder;

  /// Много «брака» — повод продавцу присмотреться (на рейтинг само по
  /// себе не влияет: брак бывает и на самом деле).
  bool get suspiciousReturns => defectReturns >= 3;

  String get label => rating.toStringAsFixed(1).replaceAll('.', ',');
}

class BuyerComplaint {
  const BuyerComplaint({
    required this.id,
    required this.buyerId,
    required this.reason,
    this.text,
    required this.status,
    required this.createdAt,
    this.buyerName,
    this.shopName,
    this.orderId,
  });

  factory BuyerComplaint.fromMap(Map<String, Object?> map) => BuyerComplaint(
        id: map['id']! as int,
        buyerId: map['buyer_id']! as int,
        reason: map['reason']! as String,
        text: map['text'] as String?,
        status: map['status']! as String,
        createdAt: DateTime.parse(map['created_at']! as String),
        buyerName: map['buyer_name'] as String?,
        shopName: map['shop_name'] as String?,
        orderId: map['order_id'] as int?,
      );

  final int id;
  final int buyerId;
  final String reason;
  final String? text;

  /// active — действует, dismissed — администратор отклонил.
  final String status;
  final DateTime createdAt;
  final String? buyerName;
  final String? shopName;
  final int? orderId;

  bool get isActive => status == 'active';
}

abstract class BuyerTrust {
  static const double start = 5;
  static const double perComplaint = 0.5;
  static const int maxPerSeller = 2;

  /// При таком рейтинге и ниже заказы приостанавливаются.
  static const double minToOrder = 3;

  static Future<BuyerRating> ratingOf(DatabaseExecutor db, int buyerId) async {
    final List<Map<String, Object?>> perSeller = await db.rawQuery(
      'SELECT seller_id, COUNT(*) AS n FROM ${DatabaseSchema.buyerComplaints} '
      "WHERE buyer_id = ? AND status = 'active' GROUP BY seller_id",
      [buyerId],
    );
    final int counted = perSeller.fold(
        0, (sum, row) => sum + math.min(row['n']! as int, maxPerSeller));
    final String since =
        DateTime.now().subtract(const Duration(days: 90)).toIso8601String();
    final Map<String, Object?> returns = (await db.rawQuery(
      "SELECT COUNT(*) AS n, COALESCE(SUM(reason = 'Брак или повреждение'), 0) AS defect "
      'FROM ${DatabaseSchema.returns} WHERE user_id = ? AND created_at >= ?',
      [buyerId, since],
    ))
        .first;
    return BuyerRating(
      rating: math.max(1, start - perComplaint * counted),
      complaints: perSeller.fold(0, (sum, row) => sum + (row['n']! as int)),
      returns: returns['n']! as int,
      defectReturns: (returns['defect']! as num).toInt(),
    );
  }

  Future<BuyerRating> rating(int buyerId);

  /// Продавец уже жаловался на покупателя по этому заказу или отзыву.
  Future<bool> hasComplained(
      {required int sellerId,
      required int buyerId,
      int? orderId,
      int? reviewId});

  Future<void> complain({
    required int buyerId,
    required int sellerId,
    int? orderId,
    int? reviewId,
    required BuyerComplaintReason reason,
    String? text,
  });

  /// Все жалобы на покупателей — для администратора.
  Future<List<BuyerComplaint>> complaints();

  /// Жалоба несправедлива — рейтинг покупателя восстанавливается.
  Future<void> dismiss(int complaintId);
}

class LocalBuyerTrust extends BuyerTrust {
  LocalBuyerTrust(this._appDatabase, this._moderation);

  final AppDatabase _appDatabase;
  final ModerationRepository _moderation;

  static const String _name =
      "TRIM(COALESCE(u.first_name, '') || ' ' || COALESCE(u.last_name, ''))";

  @override
  Future<BuyerRating> rating(int buyerId) async =>
      BuyerTrust.ratingOf(await _appDatabase.database, buyerId);

  @override
  Future<bool> hasComplained({
    required int sellerId,
    required int buyerId,
    int? orderId,
    int? reviewId,
  }) async {
    final Database db = await _appDatabase.database;
    return (await db.query(
      DatabaseSchema.buyerComplaints,
      where: 'seller_id = ? AND buyer_id = ? AND '
          '(order_id IS ? AND review_id IS ?)',
      whereArgs: [sellerId, buyerId, orderId, reviewId],
    ))
        .isNotEmpty;
  }

  @override
  Future<void> complain({
    required int buyerId,
    required int sellerId,
    int? orderId,
    int? reviewId,
    required BuyerComplaintReason reason,
    String? text,
  }) async {
    final Database db = await _appDatabase.database;
    final BuyerRating before = await BuyerTrust.ratingOf(db, buyerId);
    await db.insert(DatabaseSchema.buyerComplaints, {
      'buyer_id': buyerId,
      'seller_id': sellerId,
      'order_id': orderId,
      'review_id': reviewId,
      'reason': reason.label,
      'text': text == null || text.trim().isEmpty ? null : text.trim(),
      'created_at': DateTime.now().toIso8601String(),
    });
    final BuyerRating after = await BuyerTrust.ratingOf(db, buyerId);
    // Покупатель узнаёт о жалобе и своём рейтинге — честно и прозрачно.
    await LocalNotificationRepository.push(
      db,
      userId: buyerId,
      title: 'Жалоба продавца · рейтинг ${after.label}',
      body: after.canOrder
          ? '${reason.label}. Если не согласны — напишите администратору, '
              'несправедливую жалобу он отклонит'
          : 'Заказы приостановлены, пока администратор не проверит жалобы',
      orderId: orderId,
    );
    if (before.canOrder && !after.canOrder) {
      for (final Map<String, Object?> admin in await db.query(
          DatabaseSchema.users,
          columns: ['id'],
          where: 'role = ?',
          whereArgs: ['admin'])) {
        await LocalNotificationRepository.push(
          db,
          userId: admin['id']! as int,
          title: 'Покупателю приостановлены заказы',
          body:
              'Рейтинг ${after.label}: ${after.complaints} жалоб продавцов. Проверьте '
              'во вкладке «Жалобы» — несправедливые можно отклонить',
        );
      }
    }
  }

  @override
  Future<List<BuyerComplaint>> complaints() async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT c.*, $_name AS buyer_name, s.shop_name '
      'FROM ${DatabaseSchema.buyerComplaints} c '
      'JOIN ${DatabaseSchema.users} u ON u.id = c.buyer_id '
      'LEFT JOIN ${DatabaseSchema.sellers} s ON s.user_id = c.seller_id '
      "ORDER BY c.status = 'active' DESC, c.created_at DESC, c.id DESC",
    );
    return rows.map(BuyerComplaint.fromMap).toList();
  }

  @override
  Future<void> dismiss(int complaintId) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT c.buyer_id, $_name AS buyer_name, s.shop_name FROM ${DatabaseSchema.buyerComplaints} c '
      'JOIN ${DatabaseSchema.users} u ON u.id = c.buyer_id '
      'LEFT JOIN ${DatabaseSchema.sellers} s ON s.user_id = c.seller_id WHERE c.id = ?',
      [complaintId],
    );
    if (rows.isEmpty) return;
    await db.update(DatabaseSchema.buyerComplaints, {'status': 'dismissed'},
        where: 'id = ?', whereArgs: [complaintId]);
    final int buyerId = rows.first['buyer_id']! as int;
    final BuyerRating after = await BuyerTrust.ratingOf(db, buyerId);
    await _moderation.logAction(
      'Отклонил жалобу на покупателя',
      rows.first['buyer_name']! as String,
      details: 'От «${rows.first['shop_name']}». Рейтинг теперь ${after.label}',
    );
    await LocalNotificationRepository.push(
      db,
      userId: buyerId,
      title: 'Жалоба продавца отклонена · рейтинг ${after.label}',
      body: after.canOrder ? 'Вы снова можете оформлять заказы' : null,
    );
  }
}
