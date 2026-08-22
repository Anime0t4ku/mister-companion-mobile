import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class MisterHiFiService {
  MisterHiFiService({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  Uri _uri(String host, String path, [Map<String, String>? query]) =>
      Uri.http('$host:8182', path, query);

  Future<List<Map<String, dynamic>>> sources(String host) async {
    final value = await _getJson(_uri(host, '/api/sources'));
    return value is List
        ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const [];
  }

  Future<Map<String, dynamic>> browse(
    String host, {
    required String source,
    String path = '',
  }) async {
    final value = await _getJson(
      _uri(host, '/api/browse', {'source': source, 'path': path}),
    );
    return value is Map ? Map<String, dynamic>.from(value) : const {};
  }

  Future<void> play(String host, {required String source, required String path}) =>
      _post(host, '/api/play', {'source': source, 'path': path});

  Future<void> control(String host, String action) =>
      _post(host, '/api/control', {'action': action});

  Future<void> seek(String host, double position) =>
      _post(host, '/api/seek', {'position': position});

  Future<Uint8List?> artwork(String host, String key) async {
    if (key.isEmpty) return null;
    try {
      final response = await _client
          .get(_uri(host, '/api/art', {'k': key}))
          .timeout(const Duration(seconds: 4));
      return response.statusCode == 200 && response.bodyBytes.isNotEmpty
          ? response.bodyBytes
          : null;
    } catch (_) {
      return null;
    }
  }

  Future<WebSocket> connect(String host) =>
      WebSocket.connect('ws://$host:8182/ws').timeout(const Duration(seconds: 4));

  Future<dynamic> _getJson(Uri uri) async {
    final response = await _client.get(uri).timeout(const Duration(seconds: 4));
    if (response.statusCode >= 400) throw StateError('MiSTer Hi-Fi returned HTTP ${response.statusCode}.');
    return jsonDecode(response.body);
  }

  Future<void> _post(String host, String path, Map<String, dynamic> body) async {
    final response = await _client
        .post(
          _uri(host, path),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 4));
    if (response.statusCode >= 400) throw StateError('MiSTer Hi-Fi returned HTTP ${response.statusCode}.');
  }
}
