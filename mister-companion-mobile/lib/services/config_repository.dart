import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/mister_device.dart';

class AppConfig {
  final List<MiSTerDevice> devices;
  final String? lastConnected;

  const AppConfig({
    required this.devices,
    required this.lastConnected,
  });

  Map<String, dynamic> toJson() {
    return {
      'devices': devices.map((device) => device.toJson()).toList(),
      'last_connected': lastConnected,
    };
  }

  factory AppConfig.fromJson(Map<String, dynamic> json) {
    final rawDevices = json['devices'] as List<dynamic>? ?? [];

    return AppConfig(
      devices: rawDevices
          .map((item) => MiSTerDevice.fromJson(Map<String, dynamic>.from(item)))
          .toList(),
      lastConnected: json['last_connected'] as String?,
    );
  }

  factory AppConfig.empty() {
    return const AppConfig(
      devices: [],
      lastConnected: null,
    );
  }
}

class ConfigRepository {
  static const String _configKey = 'mister_companion_config';
  static const String _lastSuccessfulConnectionKey =
      'mister_companion_last_successful_connection';

  Future<AppConfig> loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_configKey);

    if (raw == null || raw.isEmpty) {
      return AppConfig.empty();
    }

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return AppConfig.fromJson(decoded);
    } catch (_) {
      return AppConfig.empty();
    }
  }

  Future<MiSTerDevice?> loadLastSuccessfulConnection() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_lastSuccessfulConnectionKey);

    if (raw == null || raw.isEmpty) {
      return null;
    }

    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      final device = MiSTerDevice.fromJson(decoded);
      if (device.ip.isEmpty || device.username.isEmpty) {
        return null;
      }
      return device;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLastSuccessfulConnection(MiSTerDevice device) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _lastSuccessfulConnectionKey,
      jsonEncode(device.toJson()),
    );
  }

  Future<void> clearLastSuccessfulConnection() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_lastSuccessfulConnectionKey);
  }

  Future<void> saveConfig(AppConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(config.toJson());
    await prefs.setString(_configKey, raw);
  }
}