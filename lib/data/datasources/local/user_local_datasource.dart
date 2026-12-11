import 'package:sqflite/sqflite.dart';

import '../../../models/user.dart';
import '../../../models/user_sizes.dart';
import '../../database/app_database.dart';
import '../../database/database_schema.dart';

/// SQL-запросы к таблицам users и user_sizes.
class UserLocalDataSource {
  UserLocalDataSource(this._appDatabase);

  final AppDatabase _appDatabase;

  /// Пользователь вместе с магазином, если он продавец.
  static const String _select = 'SELECT u.*, s.shop_name '
      'FROM ${DatabaseSchema.users} u '
      'LEFT JOIN ${DatabaseSchema.sellers} s ON s.user_id = u.id';

  Future<User?> findByEmail(String email) async {
    final Database db = await _appDatabase.database;
    // Колонка email объявлена с COLLATE NOCASE — поиск без учёта регистра.
    final List<Map<String, Object?>> rows = await db.rawQuery(
      '$_select WHERE u.email = ? LIMIT 1',
      [email.trim()],
    );
    return rows.isEmpty ? null : User.fromMap(rows.first);
  }

  Future<User?> findById(int id) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      '$_select WHERE u.id = ? LIMIT 1',
      [id],
    );
    return rows.isEmpty ? null : User.fromMap(rows.first);
  }

  Future<List<User>> getAll() async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows =
        await db.rawQuery('$_select ORDER BY u.created_at DESC');
    return rows.map(User.fromMap).toList();
  }

  Future<User> insert(User user) async {
    final Database db = await _appDatabase.database;
    final int id =
        await db.insert(DatabaseSchema.users, user.toMap()..remove('id'));
    return user.copyWith(id: id);
  }

  Future<User> update(User user) async {
    final int? id = user.id;
    if (id == null) {
      throw ArgumentError('Нельзя обновить пользователя без id');
    }
    final Database db = await _appDatabase.database;
    await db.update(
      DatabaseSchema.users,
      user.toMap()..remove('id'),
      where: 'id = ?',
      whereArgs: [id],
    );
    return user;
  }

  /// Копия пользователя с сервера: та же строка по номеру. Фото,
  /// сохранённый адрес и прочие данные телефона не трогаются.
  Future<User> saveFromServer(User user) async {
    final int id = user.id!;
    final Database db = await _appDatabase.database;
    await db.transaction((Transaction txn) async {
      final Map<String, Object?> row = user.toMap()
        ..remove('id')
        ..remove('avatar_path');
      // Тот же email под другим номером — локальная запись, созданная без
      // сервера. Освобождаем email, чтобы аккаунт сервера занял своё место.
      await txn.rawUpdate(
        "UPDATE ${DatabaseSchema.users} SET email = 'local' || id || '.' || email "
        'WHERE email = ? AND id <> ?',
        [user.email, id],
      );
      final int updated = await txn.update(
        DatabaseSchema.users,
        row,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (updated == 0) {
        await txn.insert(DatabaseSchema.users, {...row, 'id': id});
      }
      final String? shop = user.shopName;
      if (shop != null) {
        await txn.rawInsert(
          'INSERT OR IGNORE INTO ${DatabaseSchema.sellers} '
          '(user_id, shop_name, created_at) VALUES (?, ?, ?)',
          [id, shop, user.createdAt.toIso8601String()],
        );
      }
    });
    return (await findById(id)) ?? user;
  }

  Future<UserSizes?> getSizes(int userId) async {
    final Database db = await _appDatabase.database;
    final List<Map<String, Object?>> rows = await db.rawQuery(
      'SELECT us.*, s.name AS sport_name '
      'FROM ${DatabaseSchema.userSizes} us '
      'LEFT JOIN ${DatabaseSchema.sports} s ON s.id = us.sport_id '
      'WHERE us.user_id = ? LIMIT 1',
      [userId],
    );
    return rows.isEmpty ? null : UserSizes.fromMap(rows.first);
  }

  /// Создаёт запись параметров или обновляет существующую (связь 1:1).
  Future<UserSizes> saveSizes(UserSizes sizes) async {
    final Database db = await _appDatabase.database;
    final Map<String, Object?> values = sizes.toMap()..remove('id');
    final List<Map<String, Object?>> existing = await db.query(
      DatabaseSchema.userSizes,
      columns: ['id'],
      where: 'user_id = ?',
      whereArgs: [sizes.userId],
      limit: 1,
    );

    if (existing.isEmpty) {
      final int id = await db.insert(DatabaseSchema.userSizes, values);
      return sizes.copyWith(id: id);
    }

    final int id = existing.first['id']! as int;
    await db.update(
      DatabaseSchema.userSizes,
      values,
      where: 'id = ?',
      whereArgs: [id],
    );
    return sizes.copyWith(id: id);
  }
}
