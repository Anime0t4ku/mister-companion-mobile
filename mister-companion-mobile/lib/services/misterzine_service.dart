import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

class MiSTerZineRefreshResult {
  const MiSTerZineRefreshResult({
    required this.entries,
    required this.meta,
    required this.fromCache,
    required this.changed,
    this.error,
  });

  final List<Map<String, dynamic>> entries;
  final Map<String, dynamic> meta;
  final bool fromCache;
  final bool changed;
  final String? error;
}

class MiSTerZineService {
  MiSTerZineService({http.Client? client}) : _client = client ?? http.Client();

  static const String baseUrl = 'https://misterzine.fyi';
  static const String metaUrl = '$baseUrl/releases/meta.json';
  static const String dataUrl = '$baseUrl/releases/data.json';
  static const Duration _checkInterval = Duration(hours: 1);

  final http.Client _client;

  Future<Directory> _cacheDirectory() async {
    final root = await getApplicationSupportDirectory();
    final directory = Directory('${root.path}/MiSTerZine');
    if (!await directory.exists()) await directory.create(recursive: true);
    return directory;
  }

  Future<File> _cacheFile(String name) async => File('${(await _cacheDirectory()).path}/$name');

  Future<List<Map<String, dynamic>>> cachedCatalog() async {
    try {
      final file = await _cacheFile('data.json');
      if (!await file.exists()) return const [];
      return _decodeCatalog(await file.readAsString());
    } catch (_) {
      return const [];
    }
  }

  Future<Map<String, dynamic>> cachedMeta() async {
    try {
      final file = await _cacheFile('meta.json');
      if (!await file.exists()) return const {};
      final decoded = jsonDecode(await file.readAsString());
      return decoded is Map ? Map<String, dynamic>.from(decoded) : const {};
    } catch (_) {
      return const {};
    }
  }

  Future<MiSTerZineRefreshResult> refreshCatalog({bool force = false}) async {
    var cachedEntries = await cachedCatalog();
    var oldMeta = await cachedMeta();

    if (cachedEntries.isNotEmpty && !force) {
      DateTime? checkedAt;
      try {
        final checkFile = await _cacheFile('check.json');
        if (await checkFile.exists()) {
          final check = jsonDecode(await checkFile.readAsString());
          if (check is Map) checkedAt = DateTime.tryParse((check['checked_at'] ?? '').toString());
        }
      } catch (_) {}
      if (checkedAt != null && DateTime.now().toUtc().difference(checkedAt.toUtc()) < _checkInterval) {
        return MiSTerZineRefreshResult(
          entries: cachedEntries,
          meta: oldMeta,
          fromCache: true,
          changed: false,
        );
      }
    }

    try {
      final metaResponse = await _client
          .get(Uri.parse(metaUrl), headers: const {'User-Agent': 'MiSTer Companion MiSTerZine integration'})
          .timeout(const Duration(seconds: 12));
      if (metaResponse.statusCode != 200) {
        throw HttpException('MiSTerZine meta request failed (${metaResponse.statusCode}).');
      }
      final decodedMeta = jsonDecode(metaResponse.body);
      if (decodedMeta is! Map) {
        throw const FormatException('MiSTerZine meta.json did not contain an object.');
      }
      final liveMeta = Map<String, dynamic>.from(decodedMeta);
      await (await _cacheFile('check.json')).writeAsString(jsonEncode({'checked_at': DateTime.now().toUtc().toIso8601String()}), flush: true);

      final liveHash = (liveMeta['hash'] ?? '').toString().trim();
      final oldHash = (oldMeta['hash'] ?? '').toString().trim();
      final needsData = force || cachedEntries.isEmpty || liveHash.isEmpty || liveHash != oldHash;

      if (needsData) {
        final dataResponse = await _client
            .get(Uri.parse(dataUrl), headers: const {'User-Agent': 'MiSTer Companion MiSTerZine integration'})
            .timeout(const Duration(seconds: 12));
        if (dataResponse.statusCode != 200) {
          throw HttpException('MiSTerZine data request failed (${dataResponse.statusCode}).');
        }
        cachedEntries = _decodeCatalog(dataResponse.body);
        await (await _cacheFile('data.json')).writeAsString(dataResponse.body, flush: true);
      }

      await (await _cacheFile('meta.json')).writeAsString(jsonEncode(liveMeta), flush: true);
      oldMeta = liveMeta;
      return MiSTerZineRefreshResult(
        entries: cachedEntries,
        meta: oldMeta,
        fromCache: false,
        changed: needsData,
      );
    } catch (e) {
      if (cachedEntries.isNotEmpty) {
        return MiSTerZineRefreshResult(
          entries: cachedEntries,
          meta: oldMeta,
          fromCache: true,
          changed: false,
          error: e.toString(),
        );
      }
      rethrow;
    }
  }

  static List<Map<String, dynamic>> _decodeCatalog(String raw) {
    final decoded = jsonDecode(raw);
    if (decoded is! List) {
      throw const FormatException('MiSTerZine data.json did not contain a list.');
    }
    return [
      for (final item in decoded)
        if (item is Map) Map<String, dynamic>.from(item),
    ];
  }

  static String value(Map<String, dynamic> entry, String key) {
    if (key == '_type') return entryTypeText(entry);
    return (entry[key] ?? '').toString().trim();
  }

  static String entryDeepLink(Map<String, dynamic> entry) {
    final key = (entry['k'] ?? '').toString().trim();
    if (key.isEmpty) return '$baseUrl/releases/';
    return '$baseUrl/releases/#${Uri.encodeComponent(key)}';
  }

  static String entryRepoLink(Map<String, dynamic> entry) {
    final repo = (entry['repo'] ?? '').toString().trim();
    if (repo.isEmpty) return '';
    if (repo.startsWith('http://') || repo.startsWith('https://')) return repo;
    return 'https://github.com/$repo';
  }

  static String entryZaparooCommand(Map<String, dynamic> entry) {
    var mra = (entry['mra'] ?? '').toString().trim();
    if (mra.isNotEmpty) {
      if (!mra.startsWith('/')) {
        mra = '/media/fat/${mra.replaceFirst(RegExp(r'^/+'), '')}';
      }
      return '**launch:$mra';
    }

    final system = (entry['system'] ?? entry['core'] ?? '').toString().trim();
    if (system.isNotEmpty) return '**launch.system:$system';
    return '';
  }

  static String entryTypeText(Map<String, dynamic> entry) {
    final base = (entry['base'] ?? '').toString().trim();
    final genre = (entry['genre'] ?? '').toString().trim();
    if (base.toLowerCase() == 'arcade') {
      return genre.isEmpty ? 'Arcade' : 'Arcade, $genre';
    }
    return base.isEmpty ? '' : '$base core';
  }

  static List<String> entryImageSlots(Map<String, dynamic> entry) {
    final rawSlots = entry['img_slots'];
    if (rawSlots is List) {
      final slots = rawSlots.map((e) => e.toString().trim().toLowerCase()).where((e) => e.isNotEmpty).toList();
      if (slots.isNotEmpty) return slots;
    }
    if ((entry['img'] ?? '').toString().isNotEmpty || (entry['sn'] ?? '').toString().isNotEmpty) {
      return (entry['base'] ?? '').toString().toLowerCase() == 'arcade'
          ? const ['title', 'snap', 'ingame']
          : const ['system'];
    }
    return const [];
  }

  static String preferredImageSlot(Map<String, dynamic> entry) {
    final slots = entryImageSlots(entry);
    for (final candidate in const ['title', 'snap', 'ingame', 'system']) {
      if (slots.contains(candidate)) return candidate;
    }
    return slots.isEmpty ? '' : slots.first;
  }

  static List<String> imageUrlCandidates(Map<String, dynamic> entry, String slot) {
    final key = (entry['img'] ?? entry['sn'] ?? '').toString().trim();
    if (key.isEmpty || slot.trim().isEmpty) return const [];
    final encoded = Uri.encodeComponent(key);
    final directory = slot == 'system' ? 'systems' : slot;
    return [
      '$baseUrl/images/$directory/$encoded.png',
      '$baseUrl/images/$directory/$encoded.jpg',
      '$baseUrl/images/$directory/$encoded.webp',
    ];
  }
}

class MiSTerZineZaparooClient {
  const MiSTerZineZaparooClient();

  Future<void> run({required String host, required String command}) async {
    final cleanHost = host.trim();
    if (cleanHost.isEmpty) throw StateError('No MiSTer IP is available.');
    if (command.trim().isEmpty) throw StateError('This entry does not contain a launch target.');

    WebSocket? socket;
    try {
      socket = await WebSocket.connect('ws://$cleanHost:7497/api/v0.1').timeout(const Duration(seconds: 5));
      socket.add(jsonEncode({
        'jsonrpc': '2.0',
        'method': 'run',
        'params': command,
        'id': 1,
      }));
      final raw = await socket.first.timeout(const Duration(seconds: 5));
      final text = raw is String ? raw : utf8.decode(raw as List<int>);
      final decoded = jsonDecode(text);
      if (decoded is Map && decoded['error'] != null) {
        final error = decoded['error'];
        final message = error is Map ? (error['message'] ?? error).toString() : error.toString();
        throw StateError(message);
      }
    } finally {
      try {
        await socket?.close();
      } catch (_) {}
    }
  }
}
