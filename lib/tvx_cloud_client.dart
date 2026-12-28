import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:cryptography/dart.dart' show DartSha256;

import 'package:flutter/services.dart';

/// Cloud API adapter for the Android app; independent of Flutter and local replay.
/// Saved tokens use the platform session store. Supply an HTTPS origin.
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
  bool _requiresLogout = false;
  bool _sessionLoaded = false;
  bool _authenticating = false;
  bool _logoutInProgress = false;
  bool _cleanupRequired = false;
  bool get requiresLogout =>
      _requiresLogout || _logoutInProgress || _cleanupRequired;
  String? get sessionMessage => _sessionMessage;
  String? _sessionMessage;

  Future<void> restoreSession() async {
    if (_authenticating || _logoutInProgress || _cleanupRequired) return;
    final generation = ++_sessionGeneration;
    _token = null;
    _user = null;
    _sessionMessage = null;
    _requiresLogout = true;
    try {
      final saved = Map<String, String>.from(
        await _sessionChannel.invokeMapMethod<String, String>('readSession') ??
            const {},
      );
      if (_closed || generation != _sessionGeneration) return;
      _sessionLoaded = true;
      final tokenToRestore = saved['token'];
      final activeId = saved['id'];
      if (tokenToRestore == null || tokenToRestore.isEmpty) {
        _requiresLogout = false;
        return;
      }
      _token = tokenToRestore;
      final restoredUser = await me();
      if (_closed || generation != _sessionGeneration) return;
      _validateUser(restoredUser, expectedId: activeId);
      if (activeId == null) {
        final id = restoredUser['id'] as String;
        await _sessionChannel.invokeMethod<void>('writeSession', {
          'id': id,
          'token': tokenToRestore,
        });
        if (_closed || generation != _sessionGeneration) return;
      }
      _user = restoredUser;
    } catch (_) {
      if (_closed || generation != _sessionGeneration) return;
      _token = null;
      _user = null;
      _sessionMessage =
          'Could not restore your account. Check your connection '
          'and retry, or log out before signing in again. Saved workspace data remains on this device.';
    }
  }

  final Uri origin;
  final Duration timeout;
  final int maxResponseBytes;
  final Set<HttpClient> _requests = {};
  late final HttpClient Function() _httpClientFactory;
  String? _token;
  int _sessionGeneration = 0;
  int resetGeneration = 0;
  bool _closed = false;

  bool get signedIn => _token != null && _user != null;
  WebSocket? _updates;
  Timer? _retryUpdates;
  int _connection = 0;

  void disconnectUpdates() {
    _connection++;
    _retryUpdates?.cancel();
    unawaited(_updates?.close());
    _updates = null;
  }

  void Function(String)? paperEvent;

  void connectUpdates(void Function() refresh) {
    disconnectUpdates();
    final connection = _connection;
    final generation = _sessionGeneration;
    var delay = 1;
    bool current() => !_closed && signedIn && generation == _sessionGeneration &&
        connection == _connection;
    Future<void> connect() async {
      if (!current()) return;
      try {
        final uri = origin.replace(
          scheme: origin.scheme == 'https' ? 'wss' : 'ws',
          path: '/api/sync/ws',
        );
        final socket = await WebSocket.connect(uri.toString(), headers: {
          HttpHeaders.authorizationHeader: 'Bearer $_token',
        });
        if (!current()) {
          await socket.close();
          return;
        }
        _updates = socket;
        socket.pingInterval = const Duration(seconds: 15);
        await for (final event in socket) {
          if (!current()) break;
          if (event == 'paper' || event == 'control') paperEvent?.call(event as String);
          if (event == 'refresh') {
            delay = 1;
            refresh();
          }
        }
      } catch (_) {
        if (!current()) return;
      }
      if (current()) {
        _updates = null;
        _retryUpdates = Timer(Duration(seconds: delay), connect);
        delay = (delay * 2).clamp(1, 30);
      }
    }
    unawaited(connect());
  }
  int get sessionGeneration => _sessionGeneration;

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
    if (_closed || _authenticating || requiresLogout) {
      throw StateError('Log out before signing in again');
    }
    _authenticating = true;
    try {
      final generation = ++_sessionGeneration;
      if (!_sessionLoaded) {
        _requiresLogout = true;
        Map<String, String>? saved;
        try {
          saved = await _sessionChannel.invokeMapMethod<String, String>(
            'readSession',
          );
        } catch (_) {
          _sessionMessage =
              'Could not read the saved session. Retry the session or log out before signing in.';
          rethrow;
        }
        if (_closed || generation != _sessionGeneration) {
          throw StateError('Authentication superseded');
        }
        _sessionLoaded = true;
        _requiresLogout = saved?['token']?.isNotEmpty == true;
      }
      if (requiresLogout) throw StateError('Log out before signing in again');
      _sessionMessage = null;
      _token = null;
      _user = null;
      final result = _object(
        await _request(
          'POST',
          '/api/auth/$operation',
          body: body,
          public: true,
        ),
      );
      final token = result['token'];
      final user = _object(result['user']);
      _validateUser(user);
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
      _requiresLogout = true;
      try {
        await _sessionChannel.invokeMethod<void>('writeSession', {
          'id': user['id'],
          'token': token,
          'name': user['name'],
          'email': user['email'],
        });
      } catch (_) {
        _cleanupRequired = true;
        _sessionMessage =
            'Could not save the session. Retry logout before signing in. Saved workspace data remains on this device.';
        rethrow;
      }
      if (_closed || generation != _sessionGeneration) {
        throw StateError('Authentication superseded');
      }
      _token = token;
      _user = user;
      return user;
    } finally {
      _authenticating = false;
    }
  }

  Future<Map<String, dynamic>> me() async =>
      _object(await _request('GET', '/api/auth/me'));

  static void _validateUser(Map<String, dynamic> user, {String? expectedId}) {
    if (user['id'] is! String ||
        (user['id'] as String).isEmpty ||
        user['email'] is! String ||
        user['name'] is! String ||
        (expectedId != null && user['id'] != expectedId)) {
      throw const FormatException('Invalid account identity');
    }
  }

  /// Always clears local credentials, including when server revocation fails.
  Future<void> logout() async {
    if (_logoutInProgress) throw StateError('Logout is already in progress');
    _logoutInProgress = true;
    disconnectUpdates();
    final token = _token;
    _token = null;
    _user = null;
    _sessionGeneration++;
    _requiresLogout = true;
    try {
      try {
        await _sessionChannel.invokeMethod<void>('clearSession');
      } catch (_) {
        _cleanupRequired = true;
        _sessionMessage =
            'Could not remove the saved session. Retry logout before signing in. Saved workspace data remains on this device.';
        throw StateError(_sessionMessage!);
      }
      _requiresLogout = false;
      _cleanupRequired = false;
      _sessionLoaded = true;
      _sessionMessage = null;
      if (token != null) {
        try {
          await _request('POST', '/api/auth/logout', explicitToken: token);
        } catch (_) {
          _sessionMessage =
              'Signed out on this device. Server revocation could not be confirmed.';
        }
      }
    } finally {
      _logoutInProgress = false;
    }
  }

  Future<List<Map<String, dynamic>>> alerts() async =>
      _list(await _request('GET', '/api/alerts'));

  Future<Map<String, dynamic>> createAlert({
    required String instrument,
    required String position,
    required double price,
    String? symbol,
    String? note,
  }) async {
    if (!const ['above', 'below'].contains(position) ||
        !price.isFinite ||
        price <= 0 ||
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

  Future<void> clearAlerts() async {
    await _request('DELETE', '/api/alerts');
  }

  Future<Map<String, dynamic>> resetAccount(String password, String confirmation) async {
    if (confirmation != 'RESET' || password.isEmpty) {
      throw const FormatException('Reset not confirmed');
    }
    return _object(await _request('POST', '/api/account/reset', body: {
      'password': password,
      'confirmation': confirmation,
    }));
  }

  Future<Map<String, dynamic>> paper(String method, String suffix, {Map<String, dynamic>? body}) async =>
      _object(await _request(method, '/api/paper$suffix', body: body));

  Future<Map<String, dynamic>> workspace({Map<String, dynamic>? cached}) async {
    final response = _object(await _request('GET', '/api/workspace',
        digest: cached == null ? null : workspaceDigest(cached)));
    if (cached != null && response['unchanged'] == true) {
      return {...response, 'payload': cached};
    }
    return response;
  }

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
    String? digest,
  }) async {
    if (_closed) throw StateError('Client is closed');
    final requestGeneration = _sessionGeneration;
    final reset = resetGeneration;
    final scoped = path == '/api/workspace' || path.startsWith('/api/paper') || path.startsWith('/api/alerts') ||
        path == '/api/account/reset';
    final token = explicitToken ?? _token;
    if (!public && token == null) throw StateError('Sign in first');
    final client = _httpClientFactory()..connectionTimeout = timeout;
    _requests.add(client);
    try {
      // One total deadline covers connect, headers and the complete response.
      return await (() async {
        final request = await client.openUrl(method, origin.resolve(path));
        request.followRedirects = false;
        if (scoped) request.headers.set('x-tvx-reset-generation', '$reset');
        if (digest != null) request.headers.set('x-tvx-workspace-sha256', digest);
        request.headers.set(HttpHeaders.acceptHeader, 'application/json');
        if (!public) {
          request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
        }
        if (body != null) {
          request.headers.contentType = ContentType.json;
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        if (response.statusCode == 401 &&
            !public &&
            requestGeneration == _sessionGeneration &&
            _token == token) {
          _token = null;
          _user = null;
          disconnectUpdates();
          _sessionGeneration++;
          _sessionMessage =
              'Your session has expired. Sign in again. '
              'Saved workspace data remains on this device.';
          _requiresLogout = true;
          final revokedGeneration = _sessionGeneration;
          try {
            await _sessionChannel.invokeMethod<void>('clearSession');
          } catch (_) {
            _cleanupRequired = true;
            _sessionMessage =
                'Your session has expired. Sign in again after retrying logout to remove the saved session. Saved workspace data remains on this device.';
            rethrow;
          }
          if (revokedGeneration == _sessionGeneration) _requiresLogout = false;
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > maxResponseBytes) {
            throw const FormatException('Cloud response exceeds size limit');
          }
          bytes.addAll(chunk);
        }
        if (scoped && (requestGeneration != _sessionGeneration ||
            (path != '/api/account/reset' && reset != resetGeneration))) {
          throw TvxCloudException(412);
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
    disconnectUpdates();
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

String workspaceDigest(Map<String, dynamic> payload) {
  final output = StringBuffer();
  void encode(Object? value) {
    if (value is Map) {
      output.write('{');
      final keys = value.keys.cast<String>().toList()..sort((left, right) {
        final first = left.runes.iterator, second = right.runes.iterator;
        while (first.moveNext()) {
          if (!second.moveNext()) return 1;
          final order = first.current.compareTo(second.current);
          if (order != 0) return order;
        }
        return second.moveNext() ? -1 : 0;
      });
      for (final key in keys) {
        encode(key);
        encode(value[key]);
      }
      output.write('}');
    } else if (value is List) {
      output.write('[');
      value.forEach(encode);
      output.write(']');
    } else if (value is String) {
      output.write('${utf8.encode(value).length}:$value');
    } else if (value is int) {
      output.write('i$value;');
    } else if (value is double && value.isFinite) {
      final bytes = ByteData(8)..setFloat64(0, value);
      output.write('d');
      for (final byte in bytes.buffer.asUint8List()) {
        output.write(byte.toRadixString(16).padLeft(2, '0'));
      }
    } else if (value == null || value is bool) {
      output.write(value == null ? 'n' : value == true ? 't' : 'f');
    } else {
      throw const FormatException('Invalid workspace data');
    }
  }
  encode(payload);
  return const DartSha256().hashSync(utf8.encode(output.toString())).bytes
      .map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

class TvxCloudException implements Exception {
  const TvxCloudException(this.statusCode);
  final int statusCode;
  @override
  String toString() => 'Cloud request failed (HTTP $statusCode)';
}
