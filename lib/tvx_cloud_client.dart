import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

/// Cloud API adapter for the Android app; independent of Flutter and local replay.
/// Tokens stay in memory. Supply an HTTPS origin, without an /api suffix.
class TvxCloudClient {
  TvxCloudClient(
    this.origin, {
    bool allowLoopbackHttp = false,
    this.timeout = const Duration(seconds: 20),
    this.maxResponseBytes = 1024 * 1024,
    HttpClient Function()? httpClientFactory,
  }) {
    final loopback = const [
      '127.0.0.1',
      'localhost',
      '::1',
    ].contains(origin.host);
    if (!origin.hasAuthority ||
        origin.userInfo.isNotEmpty ||
        origin.hasQuery ||
        origin.hasFragment ||
        (origin.path.isNotEmpty && origin.path != '/') ||
        !(origin.scheme == 'https' ||
            (allowLoopbackHttp && loopback && origin.scheme == 'http'))) {
      throw ArgumentError('An HTTPS origin is required');
    }
    if (timeout <= Duration.zero || maxResponseBytes < 1) {
      throw ArgumentError('Timeout and response limit must be positive');
    }
    _httpClientFactory = httpClientFactory ?? HttpClient.new;
  }

  static const _sessionChannel = MethodChannel('tvx/session');
  Map<String, dynamic>? _user;
  Map<String, dynamic>? get user => _user;

  Future<void> restoreSession() async {
    final generation = _sessionGeneration;
    final saved = await _sessionChannel.invokeMethod<String>('readToken');
    if (_closed ||
        generation != _sessionGeneration ||
        saved == null ||
        saved.isEmpty)
      return;
    _token = saved;
    try {
      _user = await me();
    } catch (_) {
      if (_token == saved) {
        _token = null;
        _user = null;
        await _sessionChannel.invokeMethod<void>('clearToken');
      }
    }
  }

  final Uri origin;
  final Duration timeout;
  final int maxResponseBytes;
  final Set<HttpClient> _requests = {};
  late final HttpClient Function() _httpClientFactory;
  String? _token;
  int _sessionGeneration = 0;
  bool _closed = false;

  bool get signedIn => _token != null;

  Future<Map<String, dynamic>> register({
    required String email,
    required String password,
    required String name,
  }) => _authenticate('register', {
    'email': email,
    'password': password,
    'name': name,
  });

  Future<Map<String, dynamic>> login({
    required String email,
    required String password,
  }) => _authenticate('login', {'email': email, 'password': password});

  Future<Map<String, dynamic>> _authenticate(
    String operation,
    Map<String, Object?> body,
  ) async {
    final generation = ++_sessionGeneration;
    _token = null;
    _user = null;
    await _sessionChannel.invokeMethod<void>('clearToken');
    final result = _object(
      await _request('POST', '/api/auth/$operation', body: body, public: true),
    );
    final token = result['token'];
    final user = _object(result['user']);
    if (token is! String ||
        token.isEmpty ||
        token.contains(RegExp(r'[\r\n]')) ||
        user['id'] is! String ||
        user['email'] is! String ||
        user['name'] is! String) {
      throw const FormatException('Invalid authentication response');
    }
    if (_closed || generation != _sessionGeneration) {
      throw StateError('Authentication superseded');
    }
    _token = token;
    _user = user;
    await _sessionChannel.invokeMethod<void>('writeToken', token);
    return user;
  }

  Future<Map<String, dynamic>> me() async =>
      _object(await _request('GET', '/api/auth/me'));

  /// Always clears local credentials, including when server revocation fails.
  Future<void> logout() async {
    final token = _token;
    _token = null;
    _user = null;
    _sessionGeneration++;
    await _sessionChannel.invokeMethod<void>('clearToken');
    if (token != null) {
      await _request('POST', '/api/auth/logout', explicitToken: token);
    }
  }

  Future<List<Map<String, dynamic>>> alerts() async =>
      _list(await _request('GET', '/api/alerts'));

  Future<Map<String, dynamic>> createAlert({
    required String instrument,
    required String position,
    required double price,
    int decimals = 8,
    String? symbol,
    String? note,
  }) async {
    if (!const ['above', 'below'].contains(position) ||
        !price.isFinite ||
        price <= 0 ||
        decimals < 0 ||
        decimals > 10 ||
        instrument.trim().isEmpty) {
      throw ArgumentError('Invalid alert rule');
    }
    return _object(
      await _request(
        'POST',
        '/api/alerts',
        body: {
          'instrument': instrument,
          'position': position,
          'price': price,
          'price_decimals': decimals,
          if (symbol != null && symbol.trim().isNotEmpty) 'symbol': symbol,
          if (note != null) 'note': note,
        },
      ),
    );
  }

  Future<void> deleteAlert(String id) async {
    if (id.isEmpty) throw ArgumentError('Alert id is required');
    await _request('DELETE', '/api/alerts/${Uri.encodeComponent(id)}');
  }

  Future<Map<String, dynamic>> workspace() async =>
      _object(await _request('GET', '/api/workspace'));

  Future<Map<String, dynamic>> saveWorkspace({
    required int revision,
    required Map<String, Object?> payload,
  }) async => _object(
    await _request(
      'PUT',
      '/api/workspace',
      body: {'revision': revision, 'payload': payload},
    ),
  );

  Future<Map<String, dynamic>> createBotLinkCode() async =>
      _object(await _request('POST', '/api/bot/link-code', body: const {}));

  Future<Map<String, dynamic>> botStatus() async =>
      _object(await _request('GET', '/api/bot/status'));

  Future<void> unlinkBot() async => await _request('DELETE', '/api/bot/link');

  Future<Object?> _request(
    String method,
    String path, {
    Map<String, Object?>? body,
    bool public = false,
    String? explicitToken,
  }) async {
    if (_closed) throw StateError('Client is closed');
    final token = explicitToken ?? _token;
    if (!public && token == null) throw StateError('Sign in first');
    final client = _httpClientFactory()..connectionTimeout = timeout;
    _requests.add(client);
    try {
      // One total deadline covers connect, headers and the complete response.
      return await (() async {
        final request = await client.openUrl(method, origin.resolve(path));
        request.followRedirects = false;
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        if (!public) {
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        }
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        if (response.statusCode == 401 && !public && _token == token) {
          _token = null;
          _user = null;
          _sessionGeneration++;
          unawaited(_sessionChannel.invokeMethod<void>('clearToken'));
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > maxResponseBytes) {
            throw const FormatException('Cloud response exceeds size limit');
          }
          bytes.addAll(chunk);
        }
        if (response.statusCode < 200 || response.statusCode >= 300) {
          // Do not surface bodies that may contain credentials or proxy pages.
          throw TvxCloudException(response.statusCode);
        }
        return bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes));
      })().timeout(timeout);
    } finally {
      client.close(force: true);
      _requests.remove(client);
    }
  }

  /// Cancels active requests and forgets the session; call logout first to revoke.
  void close() {
    _closed = true;
    _token = null;
    _user = null;
    _sessionGeneration++;
    for (final request in _requests) {
      request.close(force: true);
    }
    _requests.clear();
  }

  static Map<String, dynamic> _object(Object? value) {
    if (value is! Map<String, dynamic>) {
      throw const FormatException('Expected a cloud JSON object');
    }
    return value;
  }

  static List<Map<String, dynamic>> _list(Object? value) {
    if (value is! List) {
      throw const FormatException('Expected a cloud JSON array');
    }
    return value.map(_object).toList(growable: false);
  }
}

class TvxCloudException implements Exception {
  const TvxCloudException(this.statusCode);
  final int statusCode;
  @override
  String toString() => 'Cloud request failed (HTTP $statusCode)';
}
