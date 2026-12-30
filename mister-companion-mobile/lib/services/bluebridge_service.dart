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
          'Connect a supported adapter and update Companion Remote to v${BlueBridgeCapabilities.updateDaemonMinimum(bbMap(current['status']))} before installing firmware.',
        );
      }
    }
    if ((route == 'output' || route == 'controllers/output') &&
        payload?['mode'] == 8) {
      if (selectedAdapter.isEmpty) {
        throw StateError('Select a BlueBridge adapter first.');
      }
      final current = await api('status');
      final status = bbMap(current['status']);
      if (selectedAdapter != adapter || !connection.isConnected ||
          host != connection.connectedHost) {
        throw StateError('Connection or adapter selection changed.');
      }
      if (!BlueBridgeCapabilities.canUsePs3Output(status, current['version'])) {
        throw StateError('PS3 output requires BlueBridge Full firmware v2.3.0 and Companion Remote v4.7.0 or later.');
      }
    }
    if (route == 'controllers/model') {
      if (payload == null ||
          payload['index'] is! int ||
          (payload['index'] as int) < 0 ||
          (payload['index'] as int) > 7 ||
          payload['id'] is! int ||
          (payload['id'] as int) < 0 ||
          (payload['id'] as int) > 4294967295 ||
          payload['model'] is! int ||
          !const [0, 1].contains(payload['model'])) {
        throw ArgumentError('Invalid controller preset settings.');
      }
      final current = await api('status');
      if (selectedAdapter != adapter ||
          !connection.isConnected ||
          host != connection.connectedHost) {
        throw StateError('Connection or adapter selection changed.');
      }
      if (!BlueBridgeCapabilities.supports(
            bbMap(current['status']),
            'controller_model_override',
          ) ||
          !BlueBridgeCapabilities.atLeast(current['version'], '4.6.0')) {
        throw StateError(
          'Controller presets require firmware v2.1.1 and Companion Remote v4.6.0 or later.',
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
      'X-BlueBridge-Adapter': selectedAdapter,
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
