import 'package:shared_preferences/shared_preferences.dart';

class AppSettingsService {
  static const String _keepConnectionActiveKey =
      'keep_mister_connection_active';

  static final AppSettingsService instance = AppSettingsService._internal();

  AppSettingsService._internal();

  Future<bool> getKeepConnectionActive() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_keepConnectionActiveKey) ?? false;
  }

  Future<void> setKeepConnectionActive(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keepConnectionActiveKey, enabled);
  }
}
