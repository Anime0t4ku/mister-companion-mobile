import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'connection_service.dart';
import 'remote_service.dart';

Map<String, dynamic> bbMap(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : <String, dynamic>{};
List<Map<String, dynamic>> bbList(dynamic value) =>
    value is List ? value.map(bbMap).toList() : [];

class BlueBridgeService {
  BlueBridgeService(this.connection, {http.Client? client})
    : _client = client ?? http.Client(),
      host = connection.connectedHost;
  final ConnectionService connection;
  final http.Client _client;
  final String? host;
  String adapter = '';
  Future<Map<String, dynamic>> api(
    String path, {
    Map<String, dynamic>? payload,
    Uint8List? bytes,
  }) async {
    final host = this.host;
    if (!connection.isConnected ||
        host == null ||
        host != connection.connectedHost)
      throw StateError('Connect to MiSTer first.');
    final q = path.indexOf('?');
    final uri = Uri(
      scheme: 'http',
      host: host,
      port: remoteDaemonPort,
      path: '/api/bluebridge/${q < 0 ? path : path.substring(0, q)}',
      query: q < 0 ? null : path.substring(q + 1),
    );
    final headers = {
      'X-BlueBridge-Adapter': adapter,
      'Content-Type': bytes == null
          ? 'application/json'
          : 'application/octet-stream',
    };
    final response =
        await (payload != null || bytes != null
                ? _client.post(
                    uri,
                    headers: headers,
                    body: bytes ?? jsonEncode(payload),
                  )
                : _client.get(uri, headers: headers))
            .timeout(
              Duration(seconds: path.startsWith('firmware/') ? 150 : 25),
            );
    if (host != connection.connectedHost || !connection.isConnected)
      throw StateError('MiSTer connection changed. Refresh BlueBridge.');
    Map<String, dynamic> result;
    try {
      result = bbMap(jsonDecode(response.body));
    } catch (_) {
      throw StateError(
        'Companion Remote did not return a BlueBridge response. Install or update the daemon in the Remote tab.',
      );
    }
    if (response.statusCode < 200 ||
        response.statusCode >= 300 ||
        result['ok'] == false)
      throw StateError(
        '${result['message'] ?? result['error'] ?? 'BlueBridge request failed (${response.statusCode})'}',
      );
    return result;
  }

  void close() => _client.close();
}
