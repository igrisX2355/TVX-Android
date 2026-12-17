import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

class DukaNode {
  DukaNode._();

  static const _channel = MethodChannel('tvx/dukascopy_node');
  static final _client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10);
  static Future<({int port, String token})>? _runtime;

  static Future<({int port, String token})> _start() => _runtime ??= _channel
      .invokeMapMethod<String, Object?>('start')
      .then((value) {
        if (value == null ||
            value['port'] is! int ||
            value['token'] is! String) {
          throw StateError('Embedded Dukascopy runtime did not start');
        }
        return (port: value['port']! as int, token: value['token']! as String);
      })
      .catchError((Object error) {
        _runtime = null;
        throw error;
      });

  static Future<Object?> _post(String path, Map<String, Object?> body) async {
    final runtime = await _start();
    final request = await _client
        .post('127.0.0.1', runtime.port, path)
        .timeout(const Duration(seconds: 15));
    request.headers.contentType = ContentType.json;
    request.headers.set(
      HttpHeaders.authorizationHeader,
      'Bearer ${runtime.token}',
    );
    request.write(jsonEncode(body));
    final response = await request.close().timeout(const Duration(minutes: 2));
    final text = await response.transform(utf8.decoder).join();
    final decoded = jsonDecode(text);
    if (response.statusCode != HttpStatus.ok) {
      final message = decoded is Map ? decoded['error'] : null;
      throw HttpException(
        'Dukascopy ${response.statusCode}: ${message ?? text}',
        uri: Uri(path: path),
      );
    }
    return decoded;
  }

  static Future<List<int>> archive(
    String symbol,
    String kind,
    int start,
    int end,
  ) async {
    final value = await _post('/history', {
      'instrument': symbol,
      'kind': kind,
      'from': start,
      'to': end == 0 ? DateTime.now().millisecondsSinceEpoch + 1 : end,
    });
    if (value is! Map<String, dynamic> || value['rows'] is! List) {
      throw const FormatException('Invalid embedded Dukascopy archive');
    }
    return utf8.encode(jsonEncode(value));
  }

  static Future<String> ticks(String symbol, int since) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final value = await _post('/ticks', {
      'instrument': symbol,
      'from': since > 0 ? since : now - 300000,
      'to': now + 1,
    });
    if (value is! List)
      throw const FormatException('Invalid embedded Dukascopy ticks');
    return jsonEncode(value);
  }
}
