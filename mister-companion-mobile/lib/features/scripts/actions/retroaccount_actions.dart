import 'dart:convert';
import 'dart:io';

import '../../../services/connection_service.dart';

class RetroAccountStatusResult {
  final bool loggedIn;
  final String deviceId;

  const RetroAccountStatusResult({
    required this.loggedIn,
    required this.deviceId,
  });
}

class RetroAccountStartResult {
  final String userCode;
  final String deviceCode;
  final String url;

  const RetroAccountStartResult({
    required this.userCode,
    required this.deviceCode,
    required this.url,
  });
}

class RetroAccountPollResult {
  final String status;
  final String deviceId;

  const RetroAccountPollResult({
    required this.status,
    this.deviceId = '',
  });

  bool get isPending => status == 'pending';
  bool get isLoggedIn => status == 'logged_in';
}

class RetroAccountActions {
  static const String _baseUrl = 'https://retroaccount.com';
  static const String _clientId = 'mister-companion';

  static const String _configDir = '/media/fat/Scripts/.config/retroaccount';
  static const String _userJsonPath = '$_configDir/user.json';
  static const String _deviceIdPath = '$_configDir/device.id';

  final ConnectionService connectionService;

  const RetroAccountActions({
    required this.connectionService,
  });

  String _shellSingleQuote(String value) {
    return value.replaceAll("'", "'\"'\"'");
  }

  Future<List<int>> _postJson(
    String path,
    Map<String, dynamic> payload,
  ) async {
    final client = HttpClient();

    try {
      final request = await client
          .postUrl(Uri.parse('$_baseUrl$path'))
          .timeout(const Duration(seconds: 20));

      request.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      request.add(utf8.encode(json.encode(payload)));

      final response = await request.close().timeout(const Duration(seconds: 20));
      final bytes = <int>[];

      await for (final chunk in response) {
        bytes.addAll(chunk);
      }

      if (response.statusCode == 200 || response.statusCode == 428) {
        return <int>[
          response.statusCode,
          ...bytes,
        ];
      }

      final body = utf8.decode(bytes, allowMalformed: true).trim();
      if (body.isNotEmpty) {
        throw Exception(
          'RetroAccount request failed with status ${response.statusCode}.\n$body',
        );
      }

      throw Exception(
        'RetroAccount request failed with status ${response.statusCode}.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _ensureRemoteDir() async {
    final result = await connectionService.runCommand(
      'mkdir -p "$_configDir"',
    );

    if (!result.success) {
      throw Exception('Failed to prepare RetroAccount config directory.');
    }
  }

  Future<bool> _remoteExists(String path) async {
    final escaped = _shellSingleQuote(path);
    final result = await connectionService.runCommand(
      "test -f '$escaped' && echo exists || echo missing",
    );

    if (!result.success) {
      throw Exception('Failed to check remote file: $path');
    }

    return result.message.trim() == 'exists';
  }

  Future<String> _readRemoteText(String path) async {
    final escaped = _shellSingleQuote(path);
    final result = await connectionService.runCommand(
      "if [ -f '$escaped' ]; then cat '$escaped'; fi",
    );

    if (!result.success) {
      throw Exception('Failed to read remote file: $path');
    }

    return result.message;
  }

  Future<void> _writeRemoteText(String path, String text) async {
    await _ensureRemoteDir();

    final result = await connectionService.uploadText(
      text: text,
      remotePath: path,
    );

    if (!result.success) {
      throw Exception('Failed to write $path: ${result.message}');
    }
  }

  Future<RetroAccountStatusResult> getStatus() async {
    if (!connectionService.isConnected) {
      throw Exception('Not connected');
    }

    final userExists = await _remoteExists(_userJsonPath);
    final deviceIdExists = await _remoteExists(_deviceIdPath);

    if (!userExists || !deviceIdExists) {
      return const RetroAccountStatusResult(
        loggedIn: false,
        deviceId: '',
      );
    }

    final deviceId = (await _readRemoteText(_deviceIdPath)).trim();

    return RetroAccountStatusResult(
      loggedIn: true,
      deviceId: deviceId,
    );
  }

  Future<RetroAccountStartResult> startLogin() async {
    if (!connectionService.isConnected) {
      throw Exception('Not connected');
    }

    final payload = <String, dynamic>{
      'client_id': _clientId,
    };

    final hasDeviceId = await _remoteExists(_deviceIdPath);
    if (hasDeviceId) {
      final existingDeviceId = (await _readRemoteText(_deviceIdPath)).trim();
      if (existingDeviceId.isNotEmpty) {
        payload['device_id'] = existingDeviceId;
      }
    }

    final responseBytes = await _postJson('/api/auth/device/code', payload);
    final statusCode = responseBytes.first;
    final bodyBytes = responseBytes.sublist(1);

    if (statusCode != 200) {
      throw Exception('Unexpected RetroAccount response: $statusCode');
    }

    final decoded = json.decode(
      utf8.decode(bodyBytes, allowMalformed: true),
    );

    if (decoded is! Map<String, dynamic>) {
      throw Exception('RetroAccount returned an invalid response.');
    }

    final userCode = decoded['user_code']?.toString() ?? '';
    if (userCode.isEmpty) {
      throw Exception('RetroAccount response did not include user_code.');
    }

    final deviceCode = decoded['device_code']?.toString() ?? '';
    if (deviceCode.isEmpty) {
      throw Exception('RetroAccount response did not include device_code.');
    }

    final url = '$_baseUrl/code?c=$userCode&from=$_clientId';

    return RetroAccountStartResult(
      userCode: userCode,
      deviceCode: deviceCode,
      url: url,
    );
  }

  Future<RetroAccountPollResult> pollLogin(String deviceCode) async {
    if (!connectionService.isConnected) {
      throw Exception('Not connected');
    }

    final responseBytes = await _postJson(
      '/api/auth/token',
      {
        'device_code': deviceCode,
        'client_id': _clientId,
      },
    );

    final statusCode = responseBytes.first;
    final bodyBytes = responseBytes.sublist(1);

    if (statusCode == 428) {
      return const RetroAccountPollResult(status: 'pending');
    }

    if (statusCode != 200) {
      throw Exception('Unexpected RetroAccount response: $statusCode');
    }

    final decoded = json.decode(
      utf8.decode(bodyBytes, allowMalformed: true),
    );

    if (decoded is! Map<String, dynamic>) {
      throw Exception('RetroAccount returned an invalid response.');
    }

    final credentials = decoded['credentials'];
    if (credentials is! Map<String, dynamic>) {
      throw Exception(
        'RetroAccount response did not include a credentials object.',
      );
    }

    final deviceId = credentials['device_id']?.toString() ?? '';
    if (deviceId.isEmpty) {
      throw Exception('RetroAccount credentials did not include device_id.');
    }

    final prettyCredentials = const JsonEncoder.withIndent(
      '  ',
    ).convert(credentials);

    await _writeRemoteText(_userJsonPath, prettyCredentials);
    await _writeRemoteText(_deviceIdPath, deviceId.trim());

    return RetroAccountPollResult(
      status: 'logged_in',
      deviceId: deviceId.trim(),
    );
  }
}