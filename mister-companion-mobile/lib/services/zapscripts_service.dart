import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart' as ffi;

import 'connection_service.dart';
import 'zaparoo_service.dart';

class ZapScriptsState {
  const ZapScriptsState({required this.installed, required this.serviceEnabled});
  final bool installed;
  final bool serviceEnabled;
}

class ZapScriptsService {
  ZapScriptsService({ConnectionService? connection, ZaparooService? zaparoo})
      : connection = connection ?? ConnectionService.instance,
        zaparoo = zaparoo ?? ZaparooService();

  static const remoteDatabase = '/media/fat/zaparoo/media.db';
  final ConnectionService connection;
  final ZaparooService zaparoo;
  static bool _desktopDatabaseInitialized = false;

  void _ensureDatabaseFactory() {
    if (!(Platform.isWindows || Platform.isLinux || Platform.isMacOS) ||
        _desktopDatabaseInitialized) {
      return;
    }
    ffi.sqfliteFfiInit();
    databaseFactory = ffi.databaseFactoryFfi;
    _desktopDatabaseInitialized = true;
  }

  Future<File> _cacheFile(String host) async {
    final String basePath;
    if (Platform.isIOS) {
      basePath = await getDatabasesPath();
    } else {
      basePath = (await getApplicationSupportDirectory()).path;
    }
    final folder = Directory('$basePath/zapscripts');
    await folder.create(recursive: true);
    final key = base64Url.encode(utf8.encode(host.trim().toLowerCase())).replaceAll('=', '');
    return File('${folder.path}/${key}_media.db');
  }

  Future<ZapScriptsState> state() async {
    final result = await connection.runCommand(
      "test -f /media/fat/Scripts/zaparoo.sh && echo INSTALLED; "
      "grep -q 'mrext/zaparoo' /media/fat/linux/user-startup.sh 2>/dev/null && echo ENABLED",
    );
    final output = result.success ? result.message : '';
    return ZapScriptsState(
      installed: output.contains('INSTALLED'),
      serviceEnabled: output.contains('ENABLED'),
    );
  }

  Future<bool> remoteDatabaseExists() async {
    final result = await connection.runCommand('test -f "$remoteDatabase" && echo EXISTS');
    return result.success && result.message.contains('EXISTS');
  }

  Future<DateTime?> lastScan(String host) async {
    final file = await _cacheFile(host);
    return await file.exists() ? (await file.stat()).modified : null;
  }

  Future<List<Map<String, dynamic>>> cachedEntries(String host) async {
    final file = await _cacheFile(host);
    return await file.exists() ? _readDatabase(file) : const [];
  }

  Future<List<Map<String, dynamic>>> scan(
    String host, {
    void Function(int count)? onProgress,
    bool Function()? isCancelled,
  }) async {
    final file = await _cacheFile(host);
    final temporary = File('${file.path}.tmp');
    final bytes = await connection.readRemoteBytes(remoteDatabase);
    if (bytes == null || bytes.isEmpty) {
      throw StateError('Could not download Zaparoo media database.');
    }
    if (isCancelled?.call() == true) {
      throw StateError('__SCAN_ABORTED__');
    }
    await temporary.writeAsBytes(bytes, flush: true);

    try {
      final entries = await _readDatabase(
        temporary,
        onProgress: onProgress,
        isCancelled: isCancelled,
      );
      if (isCancelled?.call() == true) throw StateError('__SCAN_ABORTED__');
      final backup = File('${file.path}.bak');
      if (await backup.exists()) await backup.delete();
      if (await file.exists()) await file.rename(backup.path);
      try {
        await temporary.rename(file.path);
        if (await backup.exists()) await backup.delete();
      } catch (_) {
        if (await backup.exists() && !await file.exists()) await backup.rename(file.path);
        rethrow;
      }
      return entries;
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<List<Map<String, dynamic>>> _readDatabase(
    File file, {
    void Function(int count)? onProgress,
    bool Function()? isCancelled,
  }) async {
    _ensureDatabaseFactory();
    Database? database;
    try {
      database = await openDatabase(
        file.path,
        readOnly: !Platform.isIOS,
        singleInstance: false,
      );
      final mediaInfo = await database.rawQuery('PRAGMA table_info("Media")');
      final mediaColumns = mediaInfo.map((row) => row['name'].toString()).toSet();
      final missingExpression = mediaColumns.contains('IsMissing')
          ? 'm.IsMissing AS IsMissing'
          : '0 AS IsMissing';
      final missingFilter = mediaColumns.contains('IsMissing')
          ? 'WHERE COALESCE(m.IsMissing, 0) = 0'
          : '';
      final rows = await database.rawQuery('''
        SELECT m.DBID AS MediaDBID, hex(m.Path) AS FullPathHex,
               hex(m.ParentDir) AS ParentDirHex, $missingExpression,
               hex(mt.Name) AS TitleNameHex, hex(s.SystemID) AS SystemIDHex,
               hex(s.Name) AS SystemNameHex
        FROM Media m
        LEFT JOIN MediaTitles mt ON mt.DBID = m.MediaTitleDBID
        LEFT JOIN Systems s ON s.DBID = m.SystemDBID
        $missingFilter
        ORDER BY s.SystemID, mt.Name, m.Path
      ''');
      final cues = <String, List<String>>{};
      for (final row in rows) {
        final path = _decodeHexText(row['FullPathHex']);
        if (path.toLowerCase().endsWith('.cue')) {
          cues.putIfAbsent(_decodeHexText(row['ParentDirHex']), () => []).add(path);
        }
      }
      final entries = <Map<String, dynamic>>[];
      var scanned = 0;
      for (final row in rows) {
        if (isCancelled?.call() == true) throw StateError('__SCAN_ABORTED__');
        scanned++;
        final path = _decodeHexText(row['FullPathHex']);
        final parent = _decodeHexText(row['ParentDirHex']);
        if (!_hideBin(path, parent, cues)) {
          final filename = _filename(path, parent);
          final title = _decodeHexText(row['TitleNameHex']);
          final decodedSystemId = _decodeHexText(row['SystemIDHex']);
          final systemId = decodedSystemId.isEmpty ? 'Unknown' : decodedSystemId;
          final decodedSystemName = _decodeHexText(row['SystemNameHex']);
          final systemName = decodedSystemName.isEmpty ? systemId : decodedSystemName;
          entries.add({
            'name': filename.isNotEmpty ? filename : (title.isNotEmpty ? title : path),
            'filename': filename,
            'title_name': title,
            'path': path,
            'parent_dir': parent,
            'directory': parent,
            'type': 'game',
            'system': systemName,
            'system_id': systemId,
            'system_name': systemName,
            'is_missing': row['IsMissing'] == 1,
            'media_dbid': row['MediaDBID'],
          });
        }
        if (scanned % 500 == 0 || scanned == rows.length) onProgress?.call(scanned);
      }
      return entries;
    } catch (e) {
      throw StateError('Could not read media.db: $e');
    } finally {
      await database?.close();
    }
  }

  String _decodeHexText(Object? value) {
    final hex = (value ?? '').toString();
    if (hex.isEmpty) return '';
    final bytes = <int>[];
    for (var index = 0; index + 1 < hex.length; index += 2) {
      final byte = int.tryParse(hex.substring(index, index + 2), radix: 16);
      if (byte != null) bytes.add(byte);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<List<Map<String, dynamic>>> scripts() async {
    final result = await connection.runCommand(
      r'find /media/fat/Scripts -maxdepth 1 -type f -name "*.sh" | sort',
    );
    if (!result.success) return const [];
    return result.message
        .split('\n')
        .map((line) => line.trim())
        .where((line) => line.isNotEmpty)
        .map((path) {
          final name = path.split('/').last;
          return <String, dynamic>{
            'name': name,
            'filename': name,
            'path': path,
            'system': 'Scripts',
            'type': 'script',
          };
        })
        .toList();
  }

  Future<void> launch(String host, Map<String, dynamic> item) async {
    final type = (item['type'] ?? '').toString().toLowerCase();
    if (type == 'script') {
      var name = (item['filename'] ?? item['name'] ?? '').toString();
      if (name.endsWith('.sh')) name = name.substring(0, name.length - 3);
      await zaparoo.runCommand(host, '**mister.script:$name.sh');
      return;
    }
    final path = (item['path'] ?? '').toString();
    if (path.isEmpty) throw StateError('Selected item does not contain launchable data.');
    await zaparoo.runCommand(host, path);
  }

  String _filename(String path, String parent) {
    if (parent.isNotEmpty && path.startsWith(parent)) {
      final relative = path.substring(parent.length).replaceFirst(RegExp(r'^/+'), '');
      if (relative.isNotEmpty) return relative;
    }
    return path.replaceAll('\\', '/').split('/').last;
  }

  bool _hideBin(String path, String parent, Map<String, List<String>> cues) {
    if (!path.toLowerCase().endsWith('.bin')) return false;
    final bin = _cdName(path);
    for (final cue in cues[parent] ?? const <String>[]) {
      final cueName = _cdName(cue);
      if (cueName == bin || bin.startsWith(cueName) || cueName.startsWith(bin)) return true;
    }
    return RegExp(r'[\s._-]*\(?track[\s._-]*\d+\)?', caseSensitive: false)
        .hasMatch(path.split('/').last.replaceFirst(RegExp(r'\.bin$', caseSensitive: false), ''));
  }

  String _cdName(String path) => path
      .replaceAll('\\', '/')
      .split('/')
      .last
      .replaceFirst(RegExp(r'\.[^.]+$'), '')
      .replaceAll(RegExp(r'[\s._-]*\(?track[\s._-]*\d+\)?', caseSensitive: false), '')
      .trim()
      .toLowerCase();
}
