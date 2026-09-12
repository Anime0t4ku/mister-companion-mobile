import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/update_all_extra_source.dart';

class UpdateAllSourcesRepository {
  static const String preferenceKey = 'update_all_extra_sources';

  Future<List<UpdateAllExtraSource>> load() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(preferenceKey);
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw) as List<dynamic>;
      return decoded
          .whereType<Map>()
          .map((value) => UpdateAllExtraSource.fromJson(Map<String, dynamic>.from(value)))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> save(List<UpdateAllExtraSource> sources) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setString(
      preferenceKey,
      jsonEncode(sources.map((source) => source.toJson()).toList()),
    );
  }
}
