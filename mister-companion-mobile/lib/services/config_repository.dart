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

  Future<void> saveConfig(AppConfig config) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = jsonEncode(config.toJson());
    await prefs.setString(_configKey, raw);
  }
}