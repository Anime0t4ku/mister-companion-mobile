import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';

import 'app_settings_service.dart';

@pragma('vm:entry-point')
void foregroundConnectionCallback() {
  FlutterForegroundTask.setTaskHandler(_ForegroundConnectionTaskHandler());
}

class _ForegroundConnectionTaskHandler extends TaskHandler {
  SSHClient? _client;
  String? _host;
  bool _connecting = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {}

  @override
  void onRepeatEvent(DateTime timestamp) {
    unawaited(_checkConnection());
  }

  @override
  void onReceiveData(Object data) {
    if (data is! Map) return;

    final action = data['action']?.toString();
    if (action == 'connect') {
      final host = data['host']?.toString();
      final name = data['name']?.toString();
      final username = data['username']?.toString();
      final password = data['password']?.toString();

      if (host == null ||
          name == null ||
          username == null ||
          password == null) {
        return;
      }

      unawaited(_connect(
        host: host,
        name: name,
        username: username,
        password: password,
      ));
    } else if (action == 'disconnect') {
      unawaited(_disconnect());
    }
  }

  Future<void> _connect({
    required String host,
    required String name,
    required String username,
    required String password,
  }) async {
    if (_connecting) return;
    _connecting = true;

    await _disconnect(updateNotification: false);

    try {
      final socket = await SSHSocket.connect(
        host,
        22,
        timeout: const Duration(seconds: 5),
      );

      final client = SSHClient(
        socket,
        username: username,
        onPasswordRequest: () => password,
        keepAliveInterval: const Duration(seconds: 10),
      );

      final result = await client
          .run('echo connected')
          .timeout(const Duration(seconds: 5));
      utf8.decode(result);

      _client = client;
      _host = host;

      await FlutterForegroundTask.updateService(
        notificationTitle: 'MiSTer Companion',
        notificationText: 'Connected to $name',
      );

      FlutterForegroundTask.sendDataToMain({
        'type': 'foreground_connection',
        'connected': true,
        'host': host,
      });
    } catch (_) {
      await _disconnect(updateNotification: false);
      await FlutterForegroundTask.updateService(
        notificationTitle: 'MiSTer Companion',
        notificationText: 'MiSTer connection unavailable',
      );

      FlutterForegroundTask.sendDataToMain({
        'type': 'foreground_connection',
        'connected': false,
        'host': host,
      });
    } finally {
      _connecting = false;
    }
  }

  Future<void> _checkConnection() async {
    final client = _client;
    if (client == null || client.isClosed) return;

    try {
      await client.run('true').timeout(const Duration(seconds: 5));
    } catch (_) {
      await _disconnect(updateNotification: false);
      await FlutterForegroundTask.updateService(
        notificationTitle: 'MiSTer Companion',
        notificationText: 'MiSTer connection lost',
      );

      FlutterForegroundTask.sendDataToMain({
        'type': 'foreground_connection',
        'connected': false,
        'host': _host,
      });
    }
  }

  Future<void> _disconnect({bool updateNotification = true}) async {
    final client = _client;
    _client = null;
    _host = null;

    try {
      client?.close();
    } catch (_) {}

    try {
      await client?.done.timeout(const Duration(milliseconds: 500));
    } catch (_) {}

    if (updateNotification) {
      await FlutterForegroundTask.updateService(
        notificationTitle: 'MiSTer Companion',
        notificationText: 'Not connected to a MiSTer',
      );
    }
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    await _disconnect(updateNotification: false);
  }
}

class ForegroundConnectionService {
  static final ForegroundConnectionService instance =
      ForegroundConnectionService._internal();

  ForegroundConnectionService._internal();

  bool _initialized = false;

  Future<void> initialize() async {
    if (_initialized || !(Platform.isAndroid || Platform.isIOS)) return;

    FlutterForegroundTask.init(
      androidNotificationOptions: AndroidNotificationOptions(
        channelId: 'mister_connection_service',
        channelName: 'MiSTer connection',
        channelDescription:
            'Keeps the active MiSTer SSH connection available in the background.',
        onlyAlertOnce: true,
      ),
      iosNotificationOptions: const IOSNotificationOptions(
        showNotification: false,
        playSound: false,
      ),
      foregroundTaskOptions: ForegroundTaskOptions(
        eventAction: ForegroundTaskEventAction.repeat(15000),
        autoRunOnBoot: false,
        autoRunOnMyPackageReplaced: false,
        allowWakeLock: true,
        allowWifiLock: true,
      ),
    );

    _initialized = true;
  }

  Future<bool> requestNotificationPermission() async {
    if (Platform.isIOS) return true;
    if (!Platform.isAndroid) return false;

    final current = await FlutterForegroundTask.checkNotificationPermission();
    if (current == NotificationPermission.granted) return true;

    final requested =
        await FlutterForegroundTask.requestNotificationPermission();
    return requested == NotificationPermission.granted;
  }

  Future<void> syncConnectedSession({
    required String host,
    required String name,
    required String username,
    required String password,
  }) async {
    if (!Platform.isAndroid && !Platform.isIOS) return;

    final enabled =
        await AppSettingsService.instance.getKeepConnectionActive();
    if (!enabled) return;

    await initialize();

    if (!await FlutterForegroundTask.isRunningService) {
      await FlutterForegroundTask.startService(
        serviceId: 45210,
        serviceTypes: Platform.isAndroid
            ? const [ForegroundServiceTypes.connectedDevice]
            : null,
        notificationTitle: 'MiSTer Companion',
        notificationText: 'Connecting to $name',
        callback: foregroundConnectionCallback,
      );
    }

    FlutterForegroundTask.sendDataToTask({
      'action': 'connect',
      'host': host,
      'name': name,
      'username': username,
      'password': password,
    });
  }

  Future<void> showTaskStatus(String status) async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    if (!await FlutterForegroundTask.isRunningService) return;

    await FlutterForegroundTask.updateService(
      notificationTitle: 'MiSTer Companion',
      notificationText: status,
    );
  }

  Future<void> restoreConnectedStatus({required String name}) async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    if (!await FlutterForegroundTask.isRunningService) return;

    await FlutterForegroundTask.updateService(
      notificationTitle: 'MiSTer Companion',
      notificationText: 'Connected to $name',
    );
  }

  Future<void> stop() async {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    if (!await FlutterForegroundTask.isRunningService) return;

    FlutterForegroundTask.sendDataToTask({'action': 'disconnect'});
    await FlutterForegroundTask.stopService();
  }
}
