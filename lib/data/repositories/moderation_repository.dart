import 'package:sqflite/sqflite.dart';

import '../../core/errors/app_exception.dart';
import '../../core/utils/taxpayer_id.dart';
import '../../models/product.dart';
import '../../services/moderation/content_checker.dart';
import '../database/app_database.dart';
import '../datasources/local/product_screening.dart';
import '../database/database_schema.dart';
import 'notification_repository.dart';

/// Причины для предупреждения продавцу.
enum WarningReason {
  forbidden('Запрещённый товар'),
  fraud('Подозрение на мошенничество'),
  misleading('Неверное описание или фото'),
  price('Завышенная или ложная цена'),
  other('Другое');

  const WarningReason(this.label);

  final String label;

  static WarningReason fromLabel(String? label) => WarningReason.values
      .firstWhere((reason) => reason.label == label, orElse: () => other);
}

/// Предупреждение продавцу от администратора.
class SellerWarning {
  const SellerWarning({
    this.id,
    required this.sellerId,
    this.productId,
    this.productName,
    required this.reason,
    this.text,
    required this.createdAt,
    this.isRead = false,
  });

  final int? id;
  final int sellerId;
  final int? productId;

  /// Название товара — через JOIN (товар могли удалить).
  final String? productName;
  final WarningReason reason;

  /// Пояснение администратора.
  final String? text;
  final DateTime createdAt;
  final bool isRead;

  factory SellerWarning.fromMap(Map<String, Object?> map) => SellerWarning(
        id: map['id'] as int?,
        sellerId: map['seller_id'] as int,
        productId: map['product_id'] as int?,
        productName: map['product_name'] as String?,
        reason: WarningReason.fromLabel(map['reason'] as String?),
        text: map['text'] as String?,
        createdAt: DateTime.parse(map['created_at'] as String),
        isRead: map['is_read'] == 1,
      );
}

/// Состояние магазина продавца.
enum SellerStatus {
  active('active', 'Работает'),
  frozen('frozen', 'Заморожен'),
  deleted('deleted', 'Удалён');

  const SellerStatus(this.value, this.label);

  final String value;
  final String label;

  static SellerStatus fromValue(String? value) => SellerStatus.values
      .firstWhere((status) => status.value == value, orElse: () => active);
}

/// Апелляция продавца: просит объяснить заморозку или вернуть магазин.
class SellerAppeal {
  const SellerAppeal({
    required this.id,
    required this.sellerId,
    this.shopName,
    required this.text,
    required this.createdAt,
    required this.status,
    this.reply,
  });

  final int id;
  final int sellerId;
  final String? shopName;
  final String text;
  final DateTime createdAt;

  /// pending — ждёт решения, accepted — магазин восстановлен,
  /// rejected — отказано (с ответом администратора).
  final String status;
  final String? reply;

  bool get isPending => status == 'pending';

  String get statusLabel => switch (status) {
        'accepted' => 'Принята — магазин восстановлен',
        'rejected' => 'Отклонена',
        _ => 'На рассмотрении',
      };

  factory SellerAppeal.fromMap(Map<String, Object?> map) => SellerAppeal(
        id: map['id']! as int,
        sellerId: map['seller_id']! as int,
        shopName: map['shop_name'] as String?,
        text: map['text']! as String,
        createdAt: DateTime.parse(map['created_at']! as String),
        status: map['status']! as String,
        reply: map['reply'] as String?,
      );
}

/// Данные продавца, обязательные для торговли (как у ИП/ТОО на
/// маркетплейсах), и согласие с правилами.
class SellerLegal {
  const SellerLegal({
    this.legalForm,
    this.iin,
    this.legalName,
    this.phone,
    this.address,
    this.agreedAt,
    this.rulesVersion,
    this.bankAccount,
    this.taxRegime,
    this.directorName,
    this.directorIin,
  });

  /// Расчётный счёт для выплат (IBAN Казахстана).
  final String? bankAccount;
  final String? taxRegime;

  /// У ТОО — руководитель и его ИИН.
  final String? directorName;
  final String? directorIin;

  static const List<String> taxRegimes = [
    'Специальный режим для самозанятых',
    'Упрощённая декларация',
    'Общеустановленный режим',
    'Другой специальный режим',
  ];

  /// «ИП», «ТОО» или «Самозанятый».
  final String? legalForm;

  /// ИИН (ИП, самозанятый) или БИН (ТОО).
  final String? iin;

  /// ФИО предпринимателя или название организации.
  final String? legalName;
  final String? phone;
  final String? address;
  final DateTime? agreedAt;
  final String? rulesVersion;

  static const List<String> forms = ['ИП', 'ТОО', 'Самозанятый'];

  bool get isBin => legalForm == 'ТОО';

  /// Можно торговать: всё заполнено и правила приняты.
  bool get complete =>
      [legalForm, iin, legalName, phone, address, bankAccount, taxRegime]
          .every((v) => v != null && v.isNotEmpty) &&
      (!isBin || [directorName, directorIin].every((v) => v != null && v.isNotEmpty)) &&
      agreedAt != null;

  factory SellerLegal.fromMap(Map<String, Object?> map) => SellerLegal(
        legalForm: map['legal_form'] as String?,
        iin: map['iin'] as String?,
        legalName: map['legal_name'] as String?,
        phone: map['legal_phone'] as String?,
        address: map['legal_address'] as String?,
        agreedAt: DateTime.tryParse((map['agreed_at'] as String?) ?? ''),
        rulesVersion: map['rules_version'] as String?,
        bankAccount: map['bank_account'] as String?,
        taxRegime: map['tax_regime'] as String?,
        directorName: map['director_name'] as String?,
        directorIin: map['director_iin'] as String?,
      );

  Map<String, Object?> toMap() => {
        'legal_form': legalForm,
        'iin': iin,
        'legal_name': legalName,
        'legal_phone': phone,
        'legal_address': address,
        'agreed_at': agreedAt?.toIso8601String(),
        'rules_version': rulesVersion,
        'bank_account': bankAccount,
        'tax_regime': taxRegime,
        'director_name': directorName,
        'director_iin': directorIin,
      };
}

/// Магазин продавца для администратора: сколько товаров и нарушений.
/// Запись журнала действий администратора.
class AdminAction {
  const AdminAction({
    required this.id,
    this.adminName,
    required this.action,
    required this.target,
    this.details,
    required this.createdAt,
  });

  factory AdminAction.fromMap(Map<String, Object?> map) => AdminAction(
        id: map['id']! as int,
        adminName: (map['admin_name'] as String?)?.trim().isEmpty ?? true
            ? null
            : map['admin_name']! as String,
        action: map['action']! as String,
        target: map['target']! as String,
        details: map['details'] as String?,
        createdAt: DateTime.parse(map['created_at']! as String),
      );

  final int id;

  /// Кто сделал; null — система (автозаморозка, автопроверка).
  final String? adminName;

  /// «Снял товар с продажи», «Заморозил магазин»…
  final String action;

  /// Над чем: название товара или магазина.
  final String target;
  final String? details;
  final DateTime createdAt;
}

/// Рейтинг продавца: средняя оценка его товаров покупателями минус
/// нарушения — 0,3 за предупреждение администратора и 0,15 за жалобу
/// покупателя на товар (за последние 180 дней). От 1,0 до 5,0.
class SellerRating {
  const SellerRating({
    required this.rating,
    this.reviewsAverage,
    this.reviews = 0,
    this.warnings = 0,
    this.complaints = 0,
  });

  static const double perWarning = 0.3;
  static const double perComplaint = 0.15;

  final double rating;

  /// Средняя оценка товаров; null — отзывов пока нет (считаем 5,0).
  final double? reviewsAverage;
  final int reviews;
  final int warnings;
  final int complaints;

  String get label => rating.toStringAsFixed(1).replaceAll('.', ',');

  /// Короткое объяснение: из чего сложился рейтинг.
  String get breakdown => [
        reviewsAverage == null
            ? 'отзывов пока нет'
            : 'оценка товаров ${reviewsAverage!.toStringAsFixed(1).replaceAll('.', ',')} ($reviews)',
        if (warnings > 0) 'предупреждений: $warnings',
        if (complaints > 0) 'жалоб покупателей: $complaints',
      ].join(' · ');
}

class SellerSummary {
  const SellerSummary({
    required this.userId,
    required this.shopName,
    required this.email,
    required this.products,
    required this.blocked,
    required this.warnings,
    this.status = SellerStatus.active,
    this.statusReason,
    this.pendingAppeals = 0,
    this.since,
    this.blacklisted = false,
    this.rating,
  });

  final SellerRating? rating;

  /// В чёрном списке: закрыт навсегда, апелляция невозможна.
  final bool blacklisted;

  /// Магазин открыт.
  final DateTime? since;

  final SellerStatus status;
  final String? statusReason;
  final int pendingAppeals;

  final int userId;
  final String shopName;
  final String email;
  final int products;
  final int blocked;
  final int warnings;
}

/// Модерация: администратор снимает товары с продажи и предупреждает
/// продавцов, продавец читает свои предупреждения.
abstract class ModerationRepository {
  /// Снять товар с продажи: покупатели его больше не видят. Продавцу
  /// приходит предупреждение с причиной.
  Future<void> blockProduct(Product product, WarningReason reason, {String? text});

  /// Вернуть товар в продажу.
  Future<void> unblockProduct(int productId);

  Future<void> warnSeller({
    required int sellerId,
    int? productId,
    required WarningReason reason,
    String? text,
  });

  Future<List<SellerWarning>> warningsFor(int sellerId);

  Future<int> unreadCount(int sellerId);

  Future<void> markRead(int sellerId);

  /// Все продавцы — для вкладки администратора «Продавцы».
  Future<List<SellerSummary>> sellers();

  /// Столько предупреждений подряд — и магазин замораживается сам.
  /// Начало причины у магазина из чёрного списка.
  static const String blacklistPrefix = 'Чёрный список';

  static const int autoFreezeWarnings = 3;

  Future<(SellerStatus, String?)> statusOf(int sellerId);

  /// Заморозить: товары скрыты из каталога, выставлять новые нельзя.
  Future<void> freezeSeller(int sellerId, String reason, {bool automatic = false});

  /// Удалить магазин (крайняя мера). Данные не стираются: по апелляции
  /// администратор может магазин восстановить.
  Future<void> deleteSeller(int sellerId, String reason);

  /// Разморозить или восстановить магазин.
  Future<void> restoreSeller(int sellerId, {String? note});

  Future<void> submitAppeal(int sellerId, String text);

  Future<List<SellerAppeal>> appealsFor(int sellerId);

  /// Апелляции, ждущие решения, — для администратора.
  Future<List<SellerAppeal>> pendingAppeals();

  /// Решение по апелляции: принять (магазин снова работает) или отказать.
  Future<void> resolveAppeal(int appealId, {required bool accept, String? reply});

  /// Очередь автопроверки: сначала скрытые, потом сомнительные.
  Future<List<Product>> reviewQueue();

  /// Администратор посмотрел — всё в порядке, товар в каталоге.
  Future<void> approveProduct(Product product);

  Future<SellerLegal> legalOf(int sellerId);

  /// Сохранить данные продавца и согласие с правилами.
  Future<void> saveLegal(int sellerId, SellerLegal legal);

  /// Покупатель открывает магазин: проверенные данные и название.
  Future<void> openShop(int userId, String shopName, SellerLegal legal);

  /// Материалы для правоохранительных органов: продавец, его данные,
  /// подозрительные товары с находками, заказы, предупреждения.
  Future<String> buildLawReport({required int sellerId, int? productId});

  /// Записать в журнал, что материалы подготовлены (кто и когда).
  Future<void> saveLawReport({
    required int sellerId,
    int? productId,
    int? adminId,
    required String text,
  });

  Future<int> lawReportsCount(int sellerId);

  /// Перепроверить весь каталог (например, после пополнения списка слов).
  /// Возвращает, сколько товаров попало в очередь.
  Future<int> rescanCatalog();

  /// Товары, по которым администратор уже принял решение («Всё в
  /// порядке», «Снят с продажи») — с именем администратора и датой.
  Future<List<Product>> reviewedProducts({int limit = 50});

  /// Чёрный список: явная запрещёнка — без заморозки и апелляций.
  /// Все товары снимаются, магазин закрывается, новый магазин с тем же
  /// email или ИИН/БИН открыть нельзя.
  Future<void> blacklistSeller(int sellerId, String reason);

  Future<bool> isBlacklisted(int sellerId);

  /// Ошибся — убрать из чёрного списка (магазин остаётся удалённым,
  /// дальше — обычное восстановление).
  Future<void> removeFromBlacklist(int sellerId);

  /// Рейтинг продавца — для кабинета, страницы магазина и администратора.
  Future<SellerRating> sellerRating(int sellerId);

  /// Кто сейчас работает в админке — пишется в журнал действий.
  int? actorId;

  /// Журнал: кто и когда снял товар, заморозил магазин, ответил на
  /// апелляцию. Новые записи сверху.
  Future<List<AdminAction>> actionLog({int limit = 200});

  /// Записать действие в журнал (используют и другие репозитории).
  Future<void> logAction(String action, String target, {String? details});
}

class LocalModerationRepository implements ModerationRepository {
  LocalModerationRepository(this._appDatabase);

  final AppDatabase _appDatabase;

  @override
  int? actorId;

  /// Записать в журнал внутри транзакции или вне её.
  static Future<void> log(
    DatabaseExecutor db, {
    int? adminId,
    required String action,
    required String target,
    String? details,
  }) =>
      db.insert(DatabaseSchema.adminActions, {
        'admin_id': adminId,
        'action': action,
        'target': target,
        'details': details == null || details.trim().isEmpty ? null : details.trim(),
        'created_at': DateTime.now().toIso8601String(),
      });

  @override
  Future<void> logAction(String action, String target, {String? details}) async {
    final Database db = await _appDatabase.database;
    await log(db, adminId: actorId, action: action, target: target, details: details);
  }

  @override
  Future<List<AdminAction>> actionLog({int limit = 200}) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      "SELECT a.*, TRIM(COALESCE(u.first_name, '') || ' ' || COALESCE(u.last_name, '')) AS admin_name FROM "
      ' ${DatabaseSchema.adminActions} a '
      'LEFT JOIN ${DatabaseSchema.users} u ON u.id = a.admin_id '
      'ORDER BY a.created_at DESC, a.id DESC LIMIT ?',
      [limit],
    );
    return rows.map(AdminAction.fromMap).toList();
  }

  /// Отметить решение модератора по товару: кто и когда.
  Future<void> _decide(DatabaseExecutor db, int? productId, String decision) async {
    if (productId == null) return;
    await db.update(
      DatabaseSchema.products,
      {
        'decision': decision,
        'decided_at': DateTime.now().toIso8601String(),
        'decided_by': actorId,
      },
      where: 'id = ?',
      whereArgs: [productId],
    );
  }

  @override
  Future<List<Product>> reviewedProducts({int limit = 50}) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT p.*, c.name AS category_name, s.name AS sport_name, '
      'sl.shop_name AS seller_name, sl.status AS seller_status, '
      "TRIM(COALESCE(u.first_name, '') || ' ' || COALESCE(u.last_name, '')) AS decided_by_name "
      'FROM ${DatabaseSchema.products} p '
      'JOIN ${DatabaseSchema.categories} c ON c.id = p.category_id '
      'JOIN ${DatabaseSchema.sports} s ON s.id = p.sport_id '
      'LEFT JOIN ${DatabaseSchema.sellers} sl ON sl.user_id = p.seller_id '
      'LEFT JOIN ${DatabaseSchema.users} u ON u.id = p.decided_by '
      'WHERE p.decision IS NOT NULL ORDER BY p.decided_at DESC LIMIT ?',
      [limit],
    );
    return rows.map(Product.fromMap).toList();
  }

  @override
  Future<SellerRating> sellerRating(int sellerId) async =>
      ratingOf(await _appDatabase.database, sellerId);

  static Future<SellerRating> ratingOf(DatabaseExecutor db, int sellerId) async {
    final String since =
        DateTime.now().subtract(const Duration(days: 180)).toIso8601String();
    final Map<String, Object?> reviews = (await db.rawQuery(
      'SELECT AVG(r.rating) AS avg, COUNT(*) AS n FROM ${DatabaseSchema.reviews} r '
      'JOIN ${DatabaseSchema.products} p ON p.id = r.product_id WHERE p.seller_id = ?',
      [sellerId],
    ))
        .first;
    final int warnings = Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM ${DatabaseSchema.sellerWarnings} '
          'WHERE seller_id = ? AND created_at >= ?',
          [sellerId, since],
        )) ??
        0;
    final int complaints = Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM ${DatabaseSchema.complaints} c '
          'JOIN ${DatabaseSchema.products} p ON p.id = c.product_id '
          'WHERE p.seller_id = ? AND c.created_at >= ?',
          [sellerId, since],
        )) ??
        0;
    final double? average = (reviews['avg'] as num?)?.toDouble();
    final double score = (average ?? 5) -
        SellerRating.perWarning * warnings -
        SellerRating.perComplaint * complaints;
    return SellerRating(
      rating: score.clamp(1, 5).toDouble(),
      reviewsAverage: average,
      reviews: reviews['n']! as int,
      warnings: warnings,
      complaints: complaints,
    );
  }

  @override
  Future<bool> isBlacklisted(int sellerId) async {
    final Database db = await _appDatabase.database;
    return (await db.query(DatabaseSchema.sellerBlacklist,
            where: 'user_id = ?', whereArgs: [sellerId]))
        .isNotEmpty;
  }

  @override
  Future<void> blacklistSeller(int sellerId, String reason) async {
    final Database db = await _appDatabase.database;
    await db.transaction((txn) async {
      final List<Map<String, Object?>> rows = await txn.rawQuery(
        'SELECT u.email, s.iin, s.shop_name FROM ${DatabaseSchema.sellers} s '
        'JOIN ${DatabaseSchema.users} u ON u.id = s.user_id WHERE s.user_id = ?',
        [sellerId],
      );
      if (rows.isEmpty) return;
      final Map<String, Object?> seller = rows.first;
      await txn.insert(DatabaseSchema.sellerBlacklist, {
        'user_id': sellerId,
        'email': seller['email'],
        'iin': seller['iin'],
        'shop_name': seller['shop_name'],
        'reason': reason,
        'admin_id': actorId,
        'created_at': DateTime.now().toIso8601String(),
      });
      // Все товары сразу сняты с продажи.
      final List<Map<String, Object?>> goods = await txn.query(DatabaseSchema.products,
          columns: ['id'], where: "seller_id = ? AND status = 'active'", whereArgs: [sellerId]);
      for (final Map<String, Object?> g in goods) {
        await txn.update(
          DatabaseSchema.products,
          {'status': 'blocked', 'block_reason': 'Продавец в чёрном списке'},
          where: 'id = ?',
          whereArgs: [g['id']],
        );
        await _decide(txn, g['id']! as int, 'blocked');
      }
      await _setStatus(
          txn, sellerId, SellerStatus.deleted, '${ModerationRepository.blacklistPrefix}: $reason');
      // Апелляции больше не рассматриваются.
      await txn.update(DatabaseSchema.sellerAppeals,
          {'status': 'rejected', 'reply': 'Магазин в чёрном списке', 'resolved_at': DateTime.now().toIso8601String()},
          where: "seller_id = ? AND status = 'pending'", whereArgs: [sellerId]);
      await log(txn,
          adminId: actorId,
          action: 'Внёс в чёрный список',
          target: '«${seller['shop_name']}»',
          details: '$reason. Снято товаров: ${goods.length}');
      await LocalNotificationRepository.push(
        txn,
        userId: sellerId,
        title: 'Магазин закрыт навсегда',
        body: '$reason. Продажа запрещённых товаров нарушает правила площадки — '
            'апелляция невозможна',
      );
    });
  }

  @override
  Future<void> removeFromBlacklist(int sellerId) async {
    final Database db = await _appDatabase.database;
    await db.delete(DatabaseSchema.sellerBlacklist, where: 'user_id = ?', whereArgs: [sellerId]);
    // Магазин остаётся удалённым, но апелляция снова возможна.
    await db.update(DatabaseSchema.sellers,
        {'status_reason': 'Удалён администратором, чёрный список снят'},
        where: 'user_id = ?', whereArgs: [sellerId]);
    await log(db,
        adminId: actorId, action: 'Убрал из чёрного списка', target: await _shop(db, sellerId));
  }

  Future<String> _shop(DatabaseExecutor db, int sellerId) async {
    final List<Map<String, Object?>> rows = await db.query(
      DatabaseSchema.sellers,
      columns: ['shop_name'],
      where: 'user_id = ?',
      whereArgs: [sellerId],
    );
    return rows.isEmpty ? 'продавец #$sellerId' : '«${rows.first['shop_name']}»';
  }

  Future<String> _productName(DatabaseExecutor db, int productId) async {
    final List<Map<String, Object?>> rows = await db.query(
      DatabaseSchema.products,
      columns: ['name'],
      where: 'id = ?',
      whereArgs: [productId],
    );
    return rows.isEmpty ? 'товар #$productId' : '«${rows.first['name']}»';
  }

  @override
  Future<void> blockProduct(Product product, WarningReason reason, {String? text}) async {
    final Database db = await _appDatabase.database;
    await _decide(db, product.id, 'blocked');
    await log(db,
        adminId: actorId,
        action: 'Снял товар с продажи',
        target: '«${product.name}»',
        details: [reason.label, if (text != null && text.isNotEmpty) text].join('. '));
    await db.update(
      DatabaseSchema.products,
      {'status': 'blocked', 'block_reason': reason.label},
      where: 'id = ?',
      whereArgs: [product.id],
    );
    // Покупатели, у которых товар в корзине, узнают сразу.
    final List<Map<String, Object?>> carts = await db.rawQuery(
      'SELECT DISTINCT user_id FROM ${DatabaseSchema.cartItems} WHERE product_id = ?',
      [product.id],
    );
    for (final Map<String, Object?> row in carts) {
      await LocalNotificationRepository.push(
        db,
        userId: row['user_id']! as int,
        title: 'Товар из корзины сняли с продажи',
        body: '«${product.name}» больше нельзя купить — уберите его из корзины',
        productId: product.id,
      );
    }
    if (product.sellerId != null) {
      await warnSeller(
        sellerId: product.sellerId!,
        productId: product.id,
        reason: reason,
        text: 'Товар снят с продажи.${text == null || text.isEmpty ? '' : ' $text'}',
      );
    }
  }

  @override
  Future<SellerLegal> legalOf(int sellerId) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.query(
      DatabaseSchema.sellers,
      where: 'user_id = ?',
      whereArgs: [sellerId],
    );
    return rows.isEmpty ? const SellerLegal() : SellerLegal.fromMap(rows.first);
  }

  @override
  Future<void> saveLegal(int sellerId, SellerLegal legal) async {
    final Database db = await _appDatabase.database;
    await db.update(
      DatabaseSchema.sellers,
      legal.toMap(),
      where: 'user_id = ?',
      whereArgs: [sellerId],
    );
  }

  @override
  Future<void> openShop(int userId, String shopName, SellerLegal legal) async {
    final Database db = await _appDatabase.database;
    // NOCASE в SQLite не понимает кириллицу — сравниваем сами.
    final List<Map<String, Object?>> shops = await db.query(
      DatabaseSchema.sellers,
      columns: ['user_id', 'shop_name'],
    );
    if (shops.any((row) => row['user_id'] == userId)) {
      throw const AppException('У вас уже есть магазин');
    }
    // Чёрный список: тот же email или ИИН/БИН — новый магазин не открыть.
    final List<Map<String, Object?>> me = await db.query(DatabaseSchema.users,
        columns: ['email'], where: 'id = ?', whereArgs: [userId]);
    final List<Map<String, Object?>> banned = await db.query(
      DatabaseSchema.sellerBlacklist,
      where: 'email = ? OR (iin IS NOT NULL AND iin = ?)',
      whereArgs: [me.isEmpty ? '' : me.first['email'], legal.iin ?? ''],
    );
    if (banned.isNotEmpty) {
      throw const AppException(
          'Открыть магазин нельзя: продавец с этими данными в чёрном списке площадки');
    }
    final String wanted = shopName.trim().toLowerCase();
    if (shops.any((row) => (row['shop_name']! as String).toLowerCase() == wanted)) {
      throw const AppException('Магазин с таким названием уже есть — выберите другое');
    }
    await db.insert(DatabaseSchema.sellers, {
      'user_id': userId,
      'shop_name': shopName.trim(),
      'created_at': DateTime.now().toIso8601String(),
      ...legal.toMap(),
    });
  }

  @override
  Future<String> buildLawReport({required int sellerId, int? productId}) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> seller = await db.rawQuery(
      'SELECT s.*, u.email, u.created_at AS user_created '
      'FROM ${DatabaseSchema.sellers} s JOIN ${DatabaseSchema.users} u ON u.id = s.user_id '
      'WHERE s.user_id = ?',
      [sellerId],
    );
    if (seller.isEmpty) throw const AppException('Продавец не найден');
    final Map<String, Object?> s = seller.first;
    final SellerLegal legal = SellerLegal.fromMap(s);
    String v(Object? value) =>
        value is String && value.isNotEmpty ? value : 'не указано';
    final List<Map<String, Object?>> products = await db.query(
      DatabaseSchema.products,
      where: productId == null
          ? "seller_id = ? AND (risk IS NOT NULL OR status = 'blocked')"
          : 'id = ?',
      whereArgs: [productId ?? sellerId],
    );
    final StringBuffer out = StringBuffer()
      ..writeln('МАТЕРИАЛЫ О ВОЗМОЖНОМ НАРУШЕНИИ НА ПЛОЩАДКЕ SPORT SHOP')
      ..writeln('Дата подготовки: ${DateTime.now().toIso8601String().substring(0, 16).replaceFirst('T', ' ')}')
      ..writeln()
      ..writeln('1. Продавец')
      ..writeln('Магазин: ${s['shop_name']}')
      ..writeln('Форма: ${v(legal.legalForm)}; ${legal.isBin ? 'БИН' : 'ИИН'}: ${v(legal.iin)}')
      ..writeln('ФИО / наименование: ${v(legal.legalName)}')
      ..writeln('Телефон: ${v(legal.phone)}; email: ${s['email']}')
      ..writeln('Юридический адрес: ${v(legal.address)}')
      ..writeln('Расчётный счёт: ${v(legal.bankAccount)}; налоговый режим: ${v(legal.taxRegime)}')
      ..writeln(legal.isBin
          ? 'Руководитель: ${v(legal.directorName)}, ИИН ${v(legal.directorIin)}'
          : 'Данные из ИИН: ${TaxpayerId.describe(legal.iin ?? '', bin: false)}')
      ..writeln('Аккаунт создан: ${v(s['user_created'])}; правила приняты: '
          '${legal.agreedAt?.toIso8601String().substring(0, 10) ?? 'нет'} (редакция ${v(legal.rulesVersion)})')
      ..writeln('Статус магазина: ${v(s['status'])} ${s['status_reason'] == null ? '' : '(${s['status_reason']})'}')
      ..writeln()
      ..writeln('2. Товары и находки автоматической проверки');
    if (products.isEmpty) out.writeln('Подозрительных товаров нет.');
    for (final Map<String, Object?> p in products) {
      final int orders = Sqflite.firstIntValue(await db.rawQuery(
            'SELECT COUNT(DISTINCT order_id) FROM ${DatabaseSchema.orderItems} WHERE product_id = ?',
            [p['id']],
          )) ??
          0;
      out
        ..writeln('— «${p['name']}» (№${p['id']}), цена ${(p['price']! as num).round()} ₸, заказов: $orders, '
            'статус: ${p['status']}${p['block_reason'] == null ? '' : ' — ${p['block_reason']}'}')
        ..writeln('  Описание: ${v(p['description'])}')
        ..writeln('  Состав: ${v(p['composition'])}; материал: ${v(p['material'])}');
      if ((p['photo_text'] as String?)?.isNotEmpty ?? false) {
        out.writeln('  Текст на фото: ${p['photo_text']}');
      }
      final Product product = Product.fromMap(p);
      for (final RiskReason r in product.risk) {
        out.writeln('  Находка: ${r.label}: ${r.fragment}');
      }
    }
    final List<Map<String, Object?>> warnings = await db.query(
      DatabaseSchema.sellerWarnings,
      where: 'seller_id = ?',
      whereArgs: [sellerId],
      orderBy: 'created_at',
    );
    out
      ..writeln()
      ..writeln('3. Предупреждения продавцу: ${warnings.length}');
    for (final Map<String, Object?> w in warnings) {
      out.writeln('— ${(w['created_at']! as String).substring(0, 10)}: ${w['reason']}${w['text'] == null ? '' : '. ${w['text']}'}');
    }
    out
      ..writeln()
      ..writeln('Материалы подготовлены администрацией площадки для передачи в правоохранительные '
          'органы в порядке, установленном законодательством Республики Казахстан. Продавец '
          'принял Правила для продавцов, предусматривающие такую передачу.');
    return out.toString();
  }

  @override
  Future<void> saveLawReport({
    required int sellerId,
    int? productId,
    int? adminId,
    required String text,
  }) async {
    final Database db = await _appDatabase.database;
    await db.insert(DatabaseSchema.lawReports, {
      'seller_id': sellerId,
      'product_id': productId,
      'admin_id': adminId,
      'text': text,
      'created_at': DateTime.now().toIso8601String(),
    });
    await log(db,
        adminId: adminId ?? actorId,
        action: 'Подготовил материалы для полиции',
        target: productId == null ? await _shop(db, sellerId) : await _productName(db, productId),
        details: productId == null ? null : await _shop(db, sellerId));
  }

  @override
  Future<int> lawReportsCount(int sellerId) async {
    final Database db = await _appDatabase.database;
    return Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM ${DatabaseSchema.lawReports} WHERE seller_id = ?',
          [sellerId],
        )) ??
        0;
  }

  @override
  Future<List<Product>> reviewQueue() async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT p.*, c.name AS category_name, s.name AS sport_name, '
      'sl.shop_name AS seller_name, sl.status AS seller_status '
      'FROM ${DatabaseSchema.products} p '
      'JOIN ${DatabaseSchema.categories} c ON c.id = p.category_id '
      'JOIN ${DatabaseSchema.sports} s ON s.id = p.sport_id '
      'LEFT JOIN ${DatabaseSchema.sellers} sl ON sl.user_id = p.seller_id '
      "WHERE p.moderation IN ('pending', 'flagged') AND p.status = 'active' "
      "ORDER BY p.moderation = 'pending' DESC, p.id DESC",
    );
    return rows.map(Product.fromMap).toList();
  }

  @override
  Future<void> approveProduct(Product product) async {
    final Database db = await _appDatabase.database;
    await db.update(
      DatabaseSchema.products,
      {'moderation': 'approved'},
      where: 'id = ?',
      whereArgs: [product.id],
    );
    await _decide(db, product.id, 'approved');
    await log(db,
        adminId: actorId,
        action: 'Разрешил товар после проверки',
        target: '«${product.name}»',
        details: product.risk.map((r) => r.label).join(', '));
    if (product.sellerId != null && product.isPendingReview) {
      await LocalNotificationRepository.push(
        db,
        userId: product.sellerId!,
        title: 'Товар прошёл проверку',
        body: '«${product.name}» теперь в каталоге',
        productId: product.id,
      );
    }
  }

  @override
  Future<int> rescanCatalog() async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> ids = await db.query(
      DatabaseSchema.products,
      columns: ['id'],
      where: "status = 'active'",
    );
    int queued = 0;
    for (final Map<String, Object?> row in ids) {
      final RiskReport report =
          await ProductScreening.run(db, row['id']! as int);
      if (report.flag) queued++;
    }
    return queued;
  }

  @override
  Future<void> unblockProduct(int productId) async {
    final Database db = await _appDatabase.database;
    await db.update(
      DatabaseSchema.products,
      {'status': 'active', 'block_reason': null},
      where: 'id = ?',
      whereArgs: [productId],
    );
    await _decide(db, productId, 'unblocked');
    await log(db,
        adminId: actorId,
        action: 'Вернул товар в продажу',
        target: await _productName(db, productId));
  }

  @override
  Future<void> warnSeller({
    required int sellerId,
    int? productId,
    required WarningReason reason,
    String? text,
  }) async {
    final Database db = await _appDatabase.database;
    await db.insert(DatabaseSchema.sellerWarnings, {
      'seller_id': sellerId,
      'product_id': productId,
      'reason': reason.label,
      'text': text,
      'created_at': DateTime.now().toIso8601String(),
    });
    await log(db,
        adminId: actorId,
        action: 'Предупредил продавца',
        target: await _shop(db, sellerId),
        details: [reason.label, if (text != null && text.isNotEmpty) text].join('. '));
    // Много нарушений подряд — магазин замораживается автоматически.
    // Считаются предупреждения после последней разморозки.
    final List<Map<String, Object?>> seller = await db.query(
      DatabaseSchema.sellers,
      columns: ['status', 'status_at'],
      where: 'user_id = ?',
      whereArgs: [sellerId],
    );
    if (seller.isEmpty || seller.first['status'] != SellerStatus.active.value) return;
    final int count = Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM ${DatabaseSchema.sellerWarnings} '
          'WHERE seller_id = ? AND created_at > ?',
          [sellerId, (seller.first['status_at'] as String?) ?? ''],
        )) ??
        0;
    if (count >= ModerationRepository.autoFreezeWarnings) {
      await freezeSeller(
        sellerId,
        automatic: true,
        'Автоматически: ${ModerationRepository.autoFreezeWarnings} предупреждения '
        'подряд. Исправьте нарушения и подайте апелляцию',
      );
    }
  }

  Future<void> _setStatus(
    DatabaseExecutor db,
    int sellerId,
    SellerStatus status,
    String? reason,
  ) =>
      db.update(
        DatabaseSchema.sellers,
        {
          'status': status.value,
          'status_reason': reason,
          'status_at': DateTime.now().toIso8601String(),
        },
        where: 'user_id = ?',
        whereArgs: [sellerId],
      );

  @override
  Future<(SellerStatus, String?)> statusOf(int sellerId) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.query(
      DatabaseSchema.sellers,
      columns: ['status', 'status_reason'],
      where: 'user_id = ?',
      whereArgs: [sellerId],
    );
    if (rows.isEmpty) return (SellerStatus.active, null);
    return (
      SellerStatus.fromValue(rows.first['status'] as String?),
      rows.first['status_reason'] as String?,
    );
  }

  @override
  Future<void> freezeSeller(int sellerId, String reason, {bool automatic = false}) async {
    final Database db = await _appDatabase.database;
    await db.transaction((txn) async {
      await _setStatus(txn, sellerId, SellerStatus.frozen, reason);
      await log(txn,
          adminId: automatic ? null : actorId,
          action: 'Заморозил магазин',
          target: await _shop(txn, sellerId),
          details: reason);
      await LocalNotificationRepository.push(
        txn,
        userId: sellerId,
        title: 'Магазин заморожен',
        body: '$reason. Товары скрыты из каталога. Если не согласны — '
            'подайте апелляцию в кабинете',
      );
    });
  }

  @override
  Future<void> deleteSeller(int sellerId, String reason) async {
    final Database db = await _appDatabase.database;
    await db.transaction((txn) async {
      await _setStatus(txn, sellerId, SellerStatus.deleted, reason);
      await log(txn,
          adminId: actorId,
          action: 'Удалил магазин',
          target: await _shop(txn, sellerId),
          details: reason);
      await LocalNotificationRepository.push(
        txn,
        userId: sellerId,
        title: 'Магазин удалён администратором',
        body: '$reason. Восстановить магазин можно только через апелляцию',
      );
    });
  }

  @override
  Future<void> restoreSeller(int sellerId, {String? note}) async {
    final Database db = await _appDatabase.database;
    await db.transaction((txn) async {
      await _setStatus(txn, sellerId, SellerStatus.active, null);
      await log(txn,
          adminId: actorId,
          action: 'Восстановил магазин',
          target: await _shop(txn, sellerId),
          details: note);
      await LocalNotificationRepository.push(
        txn,
        userId: sellerId,
        title: 'Магазин снова работает',
        body: note ?? 'Администратор восстановил ваш магазин, товары снова в каталоге',
      );
    });
  }

  @override
  Future<void> submitAppeal(int sellerId, String text) async {
    if (await isBlacklisted(sellerId)) {
      throw const AppException('Магазин в чёрном списке — апелляция невозможна');
    }
    final Database db = await _appDatabase.database;
    await db.transaction((txn) async {
      await txn.insert(DatabaseSchema.sellerAppeals, {
        'seller_id': sellerId,
        'text': text,
        'created_at': DateTime.now().toIso8601String(),
      });
      // Администраторы узнают об апелляции сразу.
      final List<Map<String, Object?>> shop = await txn.query(
        DatabaseSchema.sellers,
        columns: ['shop_name'],
        where: 'user_id = ?',
        whereArgs: [sellerId],
      );
      final List<Map<String, Object?>> admins = await txn.query(
        DatabaseSchema.users,
        columns: ['id'],
        where: 'role = ?',
        whereArgs: ['admin'],
      );
      for (final Map<String, Object?> admin in admins) {
        await LocalNotificationRepository.push(
          txn,
          userId: admin['id']! as int,
          title: 'Апелляция от «${shop.isEmpty ? 'продавца' : shop.first['shop_name']}»',
          body: text,
        );
      }
    });
  }

  static const String _selectAppeals =
      'SELECT a.*, s.shop_name FROM ${DatabaseSchema.sellerAppeals} a '
      'LEFT JOIN ${DatabaseSchema.sellers} s ON s.user_id = a.seller_id';

  @override
  Future<List<SellerAppeal>> appealsFor(int sellerId) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      '$_selectAppeals WHERE a.seller_id = ? ORDER BY a.created_at DESC, a.id DESC',
      [sellerId],
    );
    return rows.map(SellerAppeal.fromMap).toList();
  }

  @override
  Future<List<SellerAppeal>> pendingAppeals() async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      "$_selectAppeals WHERE a.status = 'pending' ORDER BY a.created_at",
    );
    return rows.map(SellerAppeal.fromMap).toList();
  }

  @override
  Future<void> resolveAppeal(int appealId, {required bool accept, String? reply}) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.query(
      DatabaseSchema.sellerAppeals,
      columns: ['seller_id'],
      where: 'id = ?',
      whereArgs: [appealId],
    );
    if (rows.isEmpty) return;
    final int sellerId = rows.first['seller_id']! as int;
    await db.update(
      DatabaseSchema.sellerAppeals,
      {
        'status': accept ? 'accepted' : 'rejected',
        'reply': reply,
        'resolved_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [appealId],
    );
    await log(db,
        adminId: actorId,
        action: accept ? 'Принял апелляцию' : 'Отклонил апелляцию',
        target: await _shop(db, sellerId),
        details: reply);
    if (accept) {
      await restoreSeller(
        sellerId,
        note: 'Апелляция принята${reply == null || reply.isEmpty ? '' : ': $reply'}. '
            'Магазин снова работает',
      );
    } else {
      await LocalNotificationRepository.push(
        db,
        userId: sellerId,
        title: 'Апелляция отклонена',
        body: reply ?? 'Администратор не нашёл оснований снять ограничение',
      );
    }
  }

  @override
  Future<List<SellerWarning>> warningsFor(int sellerId) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT w.*, p.name AS product_name '
      'FROM ${DatabaseSchema.sellerWarnings} w '
      'LEFT JOIN ${DatabaseSchema.products} p ON p.id = w.product_id '
      'WHERE w.seller_id = ? ORDER BY w.created_at DESC, w.id DESC',
      [sellerId],
    );
    return rows.map(SellerWarning.fromMap).toList();
  }

  @override
  Future<int> unreadCount(int sellerId) async {
    final Database db = await _appDatabase.database;
    return Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM ${DatabaseSchema.sellerWarnings} '
          'WHERE seller_id = ? AND is_read = 0',
          [sellerId],
        )) ??
        0;
  }

  @override
  Future<void> markRead(int sellerId) async {
    final Database db = await _appDatabase.database;
    await db.update(
      DatabaseSchema.sellerWarnings,
      {'is_read': 1},
      where: 'seller_id = ?',
      whereArgs: [sellerId],
    );
  }

  @override
  Future<List<SellerSummary>> sellers() async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT s.user_id, s.shop_name, u.email, '
      '(SELECT COUNT(*) FROM ${DatabaseSchema.products} p WHERE p.seller_id = s.user_id) AS products, '
      "(SELECT COUNT(*) FROM ${DatabaseSchema.products} p WHERE p.seller_id = s.user_id AND p.status = 'blocked') AS blocked, "
      '(SELECT COUNT(*) FROM ${DatabaseSchema.sellerWarnings} w WHERE w.seller_id = s.user_id) AS warnings, '
      "(SELECT COUNT(*) FROM ${DatabaseSchema.sellerAppeals} a WHERE a.seller_id = s.user_id AND a.status = 'pending') AS appeals, "
      's.status, s.status_reason, s.created_at, '
      '(SELECT COUNT(*) FROM ${DatabaseSchema.sellerBlacklist} b WHERE b.user_id = s.user_id) AS banned '
      'FROM ${DatabaseSchema.sellers} s JOIN ${DatabaseSchema.users} u ON u.id = s.user_id '
      'ORDER BY s.shop_name',
    );
    return [
      for (final Map<String, Object?> row in rows)
        SellerSummary(
          userId: row['user_id']! as int,
          shopName: row['shop_name']! as String,
          email: row['email']! as String,
          products: row['products']! as int,
          blocked: row['blocked']! as int,
          warnings: row['warnings']! as int,
          status: SellerStatus.fromValue(row['status'] as String?),
          statusReason: row['status_reason'] as String?,
          pendingAppeals: row['appeals']! as int,
          since: DateTime.tryParse((row['created_at'] as String?) ?? ''),
          blacklisted: (row['banned']! as int) > 0,
          rating: await ratingOf(db, row['user_id']! as int),
        ),
    ];
  }
}
