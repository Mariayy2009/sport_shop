import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../../core/errors/app_exception.dart';

/// Состояние сервера магазина.
class ShopServerStatus {
  const ShopServerStatus({
    required this.reachable,
    this.database,
    this.products,
    this.message,
  });

  final bool reachable;

  /// Версия базы, например «PostgreSQL 16.4».
  final String? database;
  final int? products;
  final String? message;
}

/// HTTP-клиент сервера магазина (FastAPI + PostgreSQL, папка backend/).
///
/// Ошибки сети и сервера превращаются в AppException с понятным текстом.
class ShopApiClient {
  ShopApiClient(this.baseUrl, [http.Client? client])
      : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  static const int defaultPort = 8080;
  static const Duration _timeout = Duration(seconds: 10);

  /// Приводит введённый адрес к виду http://192.168.1.5:8080.
  static String? normalizeUrl(String input) {
    String text = input.trim();
    if (text.isEmpty || text.contains(' ')) return null;
    if (!text.contains('://')) text = 'http://$text';
    final Uri? uri = Uri.tryParse(text);
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.scheme != 'http' && uri.scheme != 'https') return null;
    return '${uri.scheme}://${uri.host}:${uri.hasPort ? uri.port : defaultPort}';
  }

  Future<ShopServerStatus> health() async {
    try {
      final Map<String, Object?> body =
          await getJson('/health') as Map<String, Object?>;
      return ShopServerStatus(
        reachable: true,
        database: body['database'] as String?,
        products: (body['products'] as num?)?.toInt(),
      );
    } on AppException catch (error) {
      return ShopServerStatus(reachable: false, message: error.message);
    }
  }

  /// GET-запрос; возвращает разобранный JSON. null — 404 (не найдено).
  /// [token] — токен входа: запрос от имени пользователя.
  Future<Object?> getJson(
    String path, [
    Map<String, String> query = const {},
    String? token,
  ]) async {
    final Uri uri = Uri.parse('$baseUrl$path').replace(
      queryParameters: query.isEmpty ? null : query,
    );
    final http.Response response =
        await _send(() => _client.get(uri, headers: _headers(token)));
    if (response.statusCode == 404 && !_hasDetail(response)) return null;
    return _decode(response);
  }

  /// POST-запрос с JSON-телом.
  Future<Object?> postJson(
    String path,
    Map<String, Object?> body, {
    String? token,
  }) async {
    final Uri uri = Uri.parse('$baseUrl$path');
    final http.Response response = await _send(
      () => _client.post(
        uri,
        headers: {..._headers(token), 'Content-Type': 'application/json'},
        body: jsonEncode(body),
      ),
    );
    return _decode(response);
  }

  // ---------- Вход (этап 2) ----------

  /// Вход: {token, user}. Ошибки — AppException с полем формы.
  Future<Map<String, Object?>> login(String email, String password) async =>
      await postJson('/auth/login', {'email': email, 'password': password})
          as Map<String, Object?>;

  Future<Map<String, Object?>> register({
    required String email,
    required String password,
    required String firstName,
    required String lastName,
  }) async =>
      await postJson('/auth/register', {
        'email': email,
        'password': password,
        'first_name': firstName,
        'last_name': lastName,
      }) as Map<String, Object?>;

  /// Пользователь по токену. AppException с [unauthorized] — токен
  /// недействителен (истёк или подделан).
  Future<Map<String, Object?>> me(String token) async =>
      await getJson('/auth/me', const {}, token) as Map<String, Object?>;

  static Map<String, String> _headers(String? token) =>
      token == null ? const {} : {'Authorization': 'Bearer $token'};

  static Future<http.Response> _send(
    Future<http.Response> Function() request,
  ) async {
    try {
      return await request().timeout(_timeout);
    } on TimeoutException {
      throw const AppException(
        'Сервер магазина не отвечает. Проверьте, что он запущен, '
        'а телефон и компьютер в одной сети Wi-Fi',
      );
    } on SocketException {
      throw const AppException('Нет связи с сервером магазина');
    } on http.ClientException {
      throw const AppException('Нет связи с сервером магазина');
    }
  }

  static bool _hasDetail(http.Response response) {
    try {
      final Object? body = jsonDecode(utf8.decode(response.bodyBytes));
      return body is Map<String, Object?> && body['detail'] is Map;
    } on FormatException {
      return false;
    }
  }

  static Object? _decode(http.Response response) {
    Object? body;
    try {
      body = response.bodyBytes.isEmpty
          ? null
          : jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      body = null;
    }
    if (response.statusCode >= 200 && response.statusCode < 300) return body;
    final Object? detail = body is Map<String, Object?> ? body['detail'] : null;
    if (detail is Map<String, Object?>) {
      // Ответ сервера вида {"message": "...", "field": "email"}.
      throw ServerException(
        detail['message'] as String? ?? 'Ошибка сервера',
        field: detail['field'] as String?,
        statusCode: response.statusCode,
      );
    }
    throw ServerException(
      detail is String
          ? detail
          : 'Сервер магазина вернул ошибку ${response.statusCode}',
      statusCode: response.statusCode,
    );
  }
}

/// Ошибка, которую вернул сам сервер (а не обрыв связи).
class ServerException extends AppException {
  const ServerException(super.message, {super.field, required this.statusCode});

  final int statusCode;

  /// Вход больше недействителен — нужно войти заново.
  bool get unauthorized => statusCode == 401 && field == null;
}
