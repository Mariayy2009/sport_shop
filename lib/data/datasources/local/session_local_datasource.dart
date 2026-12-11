import 'package:shared_preferences/shared_preferences.dart';

/// Хранение сессии для «Запомнить меня»: id вошедшего пользователя
/// и, если вход был через сервер, токен входа (пароль не хранится).
abstract class SessionStorage {
  Future<int?> readUserId();

  Future<void> saveUserId(int userId);

  Future<String?> readToken();

  Future<void> saveToken(String? token);

  Future<void> clear();
}

/// Сессия в памяти устройства (сохраняется между запусками).
class SharedPreferencesSessionStorage implements SessionStorage {
  static const String _userIdKey = 'session_user_id';
  static const String _tokenKey = 'session_token';

  final SharedPreferencesAsync _preferences = SharedPreferencesAsync();

  @override
  Future<int?> readUserId() => _preferences.getInt(_userIdKey);

  @override
  Future<void> saveUserId(int userId) => _preferences.setInt(_userIdKey, userId);

  @override
  Future<String?> readToken() => _preferences.getString(_tokenKey);

  @override
  Future<void> saveToken(String? token) => token == null
      ? _preferences.remove(_tokenKey)
      : _preferences.setString(_tokenKey, token);

  @override
  Future<void> clear() async {
    await _preferences.remove(_userIdKey);
    await _preferences.remove(_tokenKey);
  }
}

/// Сессия только в оперативной памяти — для тестов.
class InMemorySessionStorage implements SessionStorage {
  int? _userId;
  String? _token;

  @override
  Future<int?> readUserId() async => _userId;

  @override
  Future<void> saveUserId(int userId) async => _userId = userId;

  @override
  Future<String?> readToken() async => _token;

  @override
  Future<void> saveToken(String? token) async => _token = token;

  @override
  Future<void> clear() async {
    _userId = null;
    _token = null;
  }
}
