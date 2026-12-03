import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'connection_service.dart';
import 'bluebridge_capabilities.dart';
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
    final selectedAdapter = adapter;
    final route = path.split('?').first;
    final host = this.host;
    if (!connection.isConnected ||
        host == null ||
        host != connection.connectedHost)
      throw StateError('Connect to MiSTer first.');
    if (route.startsWith('firmware/') && route != 'firmware/cancel') {
      if (selectedAdapter.isEmpty)
        throw StateError('Select a BlueBridge adapter first.');
      final current = await api('status');
      if (selectedAdapter != adapter)
        throw StateError('Adapter selection changed.');
      if (!BlueBridgeCapabilities.canUpdate(
        bbMap(current['status']),
        current['version'],
      )) {
        throw StateError(
          'Connect a supported adapter and update Companion Remote to v4.5.0 before installing firmware.',
        );
      }
    }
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
    if (adapter != selectedAdapter) {
      throw StateError(
        'BlueBridge adapter selection changed. Refresh and retry.',
      );
    }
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
    if (route == 'status' && result['status'] is Map) {
      final status = bbMap(result['status']);
      status['remote_daemon_version'] = result['version'];
      result['status'] = status;
    }
    return result;
  }

  void close() => _client.close();
}
