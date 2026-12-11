import '../core/errors/app_exception.dart';
import '../core/utils/password_hasher.dart';
import '../data/datasources/local/session_local_datasource.dart';
import '../data/datasources/remote/shop_api_client.dart';
import '../data/repositories/user_repository.dart';
import '../models/enums.dart';
import '../models/user.dart';

/// Вход, регистрация и выход.
///
/// Если подключён сервер магазина — пароль проверяет сервер (bcrypt),
/// приложение получает токен входа и сохраняет копию пользователя на
/// телефоне под тем же номером. Без сервера пароль проверяется локально
/// по хешу из SQLite. Экраны в обоих случаях одинаковые.
class AuthService {
  AuthService({
    required UserRepository userRepository,
    required SessionStorage sessionStorage,
    ShopApiClient? Function()? serverApi,
  })  : _userRepository = userRepository,
        _sessionStorage = sessionStorage,
        _serverApi = serverApi ?? _noServer;

  final UserRepository _userRepository;
  final SessionStorage _sessionStorage;
  final ShopApiClient? Function() _serverApi;

  static ShopApiClient? _noServer() => null;

  String? _token;

  /// Токен входа на сервер (null — вход был без сервера).
  /// Им подписываются запросы к серверу от имени пользователя.
  String? get token => _token;

  Future<User> login({
    required String email,
    required String password,
    required bool rememberMe,
  }) async {
    final ShopApiClient? api = _serverApi();
    if (api != null) {
      Map<String, Object?>? body;
      try {
        body = await api.login(email.trim().toLowerCase(), password);
      } on ServerException {
        rethrow; // неверный пароль, нет такого email
      } on AppException {
        // Связь с сервером пропала — входим по копии на телефоне.
        body = null;
      }
      if (body != null) {
        final User user = await _saveServerUser(body, password);
        if (rememberMe) {
          await _sessionStorage.saveUserId(user.id!);
          await _sessionStorage.saveToken(_token);
        } else {
          await _sessionStorage.clear();
        }
        return user;
      }
    }
    _token = null;
    final User? user = await _userRepository.findByEmail(email.trim());
    if (user == null) {
      throw const AppException(
        'Пользователь с таким email не найден',
        field: 'email',
      );
    }
    if (!PasswordHasher.verify(password, user.passwordHash)) {
      throw const AppException('Неверный пароль', field: 'password');
    }

    if (rememberMe) {
      await _sessionStorage.saveUserId(user.id!);
    } else {
      await _sessionStorage.clear();
    }
    return user;
  }

  Future<User> register({
    required String firstName,
    required String lastName,
    required String email,
    required String password,
  }) async {
    final String normalizedEmail = email.trim().toLowerCase();
    final ShopApiClient? api = _serverApi();
    if (api != null) {
      final Map<String, Object?> body = await api.register(
        email: normalizedEmail,
        password: password,
        firstName: firstName.trim(),
        lastName: lastName.trim(),
      );
      final User user = await _saveServerUser(body, password);
      await _sessionStorage.saveUserId(user.id!);
      await _sessionStorage.saveToken(_token);
      return user;
    }
    final User? existing = await _userRepository.findByEmail(normalizedEmail);
    if (existing != null) {
      throw const AppException(
        'Пользователь с таким email уже зарегистрирован',
        field: 'email',
      );
    }

    final User user = await _userRepository.create(
      User(
        email: normalizedEmail,
        passwordHash: PasswordHasher.hash(password),
        role: UserRole.customer,
        firstName: firstName.trim(),
        lastName: lastName.trim(),
        createdAt: DateTime.now(),
      ),
    );
    // После регистрации пользователь сразу входит в аккаунт.
    await _sessionStorage.saveUserId(user.id!);
    return user;
  }

  /// Пользователь из сохранённой сессии («Запомнить меня») или null.
  Future<User?> restoreSession() async {
    final int? userId = await _sessionStorage.readUserId();
    if (userId == null) return null;

    final String? token = await _sessionStorage.readToken();
    final ShopApiClient? api = _serverApi();
    if (token != null && api != null) {
      try {
        final User server = User.fromMap(await api.me(token));
        _token = token;
        // Имя или магазин могли измениться на сервере — обновляем копию.
        final User? local = await _userRepository.findById(server.id!);
        return await _userRepository.saveFromServer(
          server.copyWith(passwordHash: local?.passwordHash ?? ''),
        );
      } on ServerException catch (error) {
        if (error.unauthorized) {
          // Токен истёк или подделан — нужно войти заново.
          await _sessionStorage.clear();
          return null;
        }
      } on AppException {
        // Нет связи — работаем с копией на телефоне, токен сохраняем.
        _token = token;
      }
    }

    final User? user = await _userRepository.findById(userId);
    if (user == null) await _sessionStorage.clear();
    return user;
  }

  Future<void> logout() async {
    _token = null;
    await _sessionStorage.clear();
  }

  /// Пользователь из ответа сервера → копия на телефоне. Локальный хеш
  /// пароля сохраняется, чтобы войти можно было и без сети.
  Future<User> _saveServerUser(Map<String, Object?> body, String password) {
    _token = body['token'] as String?;
    final User user = User.fromMap(body['user'] as Map<String, Object?>);
    return _userRepository.saveFromServer(
      user.copyWith(passwordHash: PasswordHasher.hash(password)),
    );
  }
}
