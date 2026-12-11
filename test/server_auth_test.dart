import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sport_shop/core/errors/app_exception.dart';
import 'package:sport_shop/data/database/app_database.dart';
import 'package:sport_shop/data/datasources/local/session_local_datasource.dart';
import 'package:sport_shop/data/datasources/local/user_local_datasource.dart';
import 'package:sport_shop/data/datasources/remote/shop_api_client.dart';
import 'package:sport_shop/data/repositories/local_user_repository.dart';
import 'package:sport_shop/models/enums.dart';
import 'package:sport_shop/services/auth_service.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

http.Response json(Object? body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status,
        headers: {'content-type': 'application/json'});

/// Сервер-заглушка: один новый пользователь №40 и продавец №4.
MockClient fakeAuthServer({bool down = false, List<http.Request>? log}) {
  const Map<String, Object?> anna = {
    'id': 40, 'email': 'anna@mail.kz', 'role': 'customer',
    'first_name': 'Анна', 'last_name': 'С.', 'phone': null,
    'created_at': '2026-12-01T10:00:00+00:00', 'shop_name': null,
  };
  return MockClient((request) async {
    log?.add(request);
    if (down) throw const SocketException('нет сети');
    final Map<String, Object?> body = request.body.isEmpty
        ? const {}
        : jsonDecode(request.body) as Map<String, Object?>;
    switch (request.url.path) {
      case '/auth/login':
        if (body['email'] == 'anna@mail.kz' && body['password'] == 'Anna1234') {
          return json({'token': 'tok-40', 'user': anna});
        }
        if (body['email'] == 'budo@sport.kz') {
          return json({
            'token': 'tok-4',
            'user': {
              'id': 4, 'email': 'budo@sport.kz', 'role': 'customer',
              'first_name': 'Даурен', 'last_name': null, 'phone': null,
              'created_at': '2026-11-25T00:00:00+00:00', 'shop_name': 'Budo Pro',
            },
          });
        }
        return json({'detail': {'message': 'Неверный пароль', 'field': 'password'}}, 401);
      case '/auth/me':
        return request.headers['Authorization'] == 'Bearer tok-40'
            ? json(anna)
            : json({'detail': {'message': 'Сессия истекла', 'field': null}}, 401);
    }
    return json({'detail': 'Not Found'}, 404);
  });
}

void main() {
  late AppDatabase database;
  late LocalUserRepository users;
  late InMemorySessionStorage session;

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  setUp(() async {
    database = AppDatabase.withPath(inMemoryDatabasePath);
    await database.database;
    users = LocalUserRepository(UserLocalDataSource(database));
    session = InMemorySessionStorage();
  });

  tearDown(() => database.close());

  AuthService service(http.Client client) => AuthService(
        userRepository: users,
        sessionStorage: session,
        serverApi: () => ShopApiClient('http://server:8080', client),
      );

  test('вход через сервер: токен сохранён, копия пользователя на телефоне', () async {
    final AuthService auth = service(fakeAuthServer());
    final user = await auth.login(
        email: 'Anna@mail.kz', password: 'Anna1234', rememberMe: true);
    expect(user.id, 40); // номер как на сервере
    expect(auth.token, 'tok-40');
    expect(await session.readToken(), 'tok-40');
    expect((await users.findById(40))?.firstName, 'Анна');
  });

  test('ошибка сервера подсвечивает поле формы', () async {
    final AuthService auth = service(fakeAuthServer());
    expect(
      () => auth.login(email: 'anna@mail.kz', password: 'xxx', rememberMe: false),
      throwsA(isA<AppException>().having((e) => e.field, 'field', 'password')),
    );
  });

  test('продавец с сервера остаётся продавцом', () async {
    final user = await service(fakeAuthServer())
        .login(email: 'budo@sport.kz', password: 'Seller123', rememberMe: false);
    expect(user.role, UserRole.seller);
    expect(user.shopName, 'Budo Pro');
  });

  test('без сети после входа: копия на телефоне пускает по паролю', () async {
    await service(fakeAuthServer())
        .login(email: 'anna@mail.kz', password: 'Anna1234', rememberMe: true);
    final AuthService offline = service(fakeAuthServer(down: true));
    final user = await offline.login(
        email: 'anna@mail.kz', password: 'Anna1234', rememberMe: false);
    expect(user.id, 40);
    expect(offline.token, isNull);
    // Сессия восстанавливается без сети по копии, токен сохраняется.
    await session.saveUserId(40);
    await session.saveToken('tok-40');
    expect((await offline.restoreSession())?.email, 'anna@mail.kz');
    expect(offline.token, 'tok-40');
  });

  test('недействительный токен — сессия сбрасывается', () async {
    await service(fakeAuthServer())
        .login(email: 'anna@mail.kz', password: 'Anna1234', rememberMe: true);
    await session.saveToken('tok-fake');
    expect(await service(fakeAuthServer()).restoreSession(), isNull);
    expect(await session.readUserId(), isNull);
  });

  test('без сервера вход как раньше — по локальной базе', () async {
    final AuthService auth = AuthService(userRepository: users, sessionStorage: session);
    final user = await auth.login(
        email: 'maria@mail.kz', password: 'Maria123', rememberMe: false);
    expect(user.firstName, 'Мария');
    expect(auth.token, isNull);
  });
}
