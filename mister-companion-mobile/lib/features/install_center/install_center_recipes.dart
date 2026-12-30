import 'dart:convert';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

import '../../services/connection_service.dart';
import 'install_center_hub.dart';
import 'install_center_models.dart';

const _manifestPath =
    '/media/fat/Scripts/.config/mister_companion/install_center/installed_recipes.json';
const _maxConfig = 4 * 1024 * 1024;
const _maxPayload = 128 * 1024 * 1024; // Mobile memory budget.
String _quote(String path) => "'${path.replaceAll("'", "'\"'\"'")}'";

Future<String> _digest(List<int> data) async => (await Sha256().hash(
  data,
)).bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

bool _same(List<int>? a, List<int>? b) {
  if (a == null || b == null) return a == b;
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// Line-oriented INI editing, retaining unrelated values, comments, BOM,
/// newline style and literal wildcard section names.
class RecipeIniText {
  RecipeIniText(List<int>? bytes) {
    final raw = bytes ?? const <int>[];
    _bom = raw.length >= 3 && raw[0] == 239 && raw[1] == 187 && raw[2] == 191;
    final text = utf8.decode(_bom ? raw.sublist(3) : raw);
    _newline = text.contains('\r\n') ? '\r\n' : '\n';
    _lines = RegExp(r'[^\r\n]*(?:\r\n|\n|\r|$)')
        .allMatches(text)
        .map((m) => m.group(0)!)
        .where((s) => s.isNotEmpty)
        .toList();
  }
  late final bool _bom;
  late final String _newline;
  late final List<String> _lines;
  bool changed = false;
  static final _section = RegExp(r'^\s*\[([^\[\]\r\n]+)\]\s*(?:[;#].*)?$');
  static final _key = RegExp(r'^(\s*)([A-Za-z0-9_.-]+)(\s*=\s*)(.*)$');
  static final _comment = RegExp(r'(\s+[;#].*)$');
  String _body(String line) => line.replaceFirst(RegExp(r'[\r\n]+$'), '');
  (int, int)? _bounds(String section) {
    final hits = <int>[];
    for (var i = 0; i < _lines.length; i++) {
      if (_section.firstMatch(_body(_lines[i]))?.group(1)?.toLowerCase() ==
          section.toLowerCase())
        hits.add(i);
    }
    hubRequire(hits.length <= 1, 'Duplicate INI section [$section].');
    if (hits.isEmpty) return null;
    final start = hits.single;
    var end = start + 1;
    while (end < _lines.length && !_section.hasMatch(_body(_lines[end]))) {
      end++;
    }
    return (start, end);
  }

  (int, RegExpMatch, String, String)? _find(String section, String key) {
    final bounds = _bounds(section);
    if (bounds == null) return null;
    final found = <(int, RegExpMatch, String, String)>[];
    for (var i = bounds.$1 + 1; i < bounds.$2; i++) {
      final match = _key.firstMatch(_body(_lines[i]));
      if (match == null || match.group(2)!.toLowerCase() != key.toLowerCase())
        continue;
      final value = match.group(4)!;
      final comment = _comment.firstMatch(value);
      found.add((
        i,
        match,
        (comment == null ? value : value.substring(0, comment.start)).trim(),
        comment?.group(0) ?? '',
      ));
    }
    hubRequire(found.length <= 1, 'Duplicate INI key [$section] $key.');
    return found.firstOrNull;
  }

  String? get(String section, String key) => _find(section, key)?.$3;
  void _lineEnd(int index) {
    if (index >= 0 &&
        !_lines[index].endsWith('\n') &&
        !_lines[index].endsWith('\r')) {
      _lines[index] += _newline;
    }
  }

  bool ensure(
    String section,
    String key,
    String value, {
    bool ifAbsent = false,
  }) {
    final found = _find(section, key);
    if (found != null) {
      if (found.$3 == value || ifAbsent) return false;
      final body = _body(_lines[found.$1]);
      final ending = _lines[found.$1].substring(body.length);
      final match = found.$2;
      _lines[found.$1] =
          '${match.group(1)}${match.group(2)}${match.group(3)}$value${found.$4}$ending';
    } else {
      final bounds = _bounds(section);
      int end;
      if (bounds == null) {
        _lineEnd(_lines.length - 1);
        if (_lines.isNotEmpty && _lines.last.trim().isNotEmpty)
          _lines.add(_newline);
        _lines.add('[$section]$_newline');
        end = _lines.length;
      } else {
        end = bounds.$2;
        _lineEnd(end - 1);
      }
      _lines.insert(end, '$key=$value$_newline');
    }
    changed = true;
    return true;
  }

  void removeMatching(String section, String key, String value) {
    final found = _find(section, key);
    if (found != null && found.$3 == value) {
      _lines.removeAt(found.$1);
      changed = true;
    }
  }

  List<int> bytes() => [
    if (_bom) ...[239, 187, 191],
    ...utf8.encode(_lines.join()),
  ];
}

/// Uses only literal, validated SD-root paths. No commands are fetched from the hub.
class RecipeDeviceFiles {
  final ConnectionService connection;
  RecipeDeviceFiles(this.connection);

  Future<void> _command(String command) async {
    // ConnectionService.runCommand reports transport success, not shell status.
    final result = await connection.runCommand(
      "($command) && printf '\nMC_RECIPE_OK'",
    );
    if (!result.success || !result.message.endsWith('MC_RECIPE_OK')) {
      throw StateError('Remote file operation failed: ${result.message}');
    }
  }

  String _noLinks(String path) {
    hubTarget(path);
    var prefix = '/media/fat';
    final tests = <String>[];
    for (final part in path.substring('/media/fat/'.length).split('/')) {
      prefix += '/$part';
      tests.add('[ ! -L ${_quote(prefix)} ]');
    }
    return tests.join(' && ');
  }

  Future<bool> exists(String path) async {
    final safe = _noLinks(path);
    final result = await connection.runCommand(
      "$safe && if [ -f ${_quote(path)} ]; then printf present; elif [ ! -e ${_quote(path)} ]; then printf absent; else exit 1; fi",
    );
    if (!result.success) throw StateError('Unable to access $path safely.');
    if (result.message.trim() == 'present') return true;
    if (result.message.trim() == 'absent') return false;
    throw StateError('Unknown file state: $path');
  }

  Future<List<int>?> read(String path, {int limit = _maxConfig}) async {
    if (!await exists(path)) return null;
    final result = await connection.runCommand('wc -c < ${_quote(path)}');
    final length = int.tryParse(result.message.trim());
    if (!result.success || length == null || length > limit) {
      throw StateError('Unable to read or oversized file: $path');
    }
    final bytes = await connection.readRemoteBytes(path);
    if (bytes == null || bytes.length > limit)
      throw StateError('Unable to read $path.');
    return bytes;
  }

  Future<void> write(
    String path,
    List<int> data, {
    bool executable = false,
  }) async {
    final safe = _noLinks(path);
    final directory = path.substring(0, path.lastIndexOf('/'));
    final random = Random.secure();
    final temp =
        '$path.mc-${DateTime.now().microsecondsSinceEpoch}-${random.nextInt(1 << 30)}.tmp';
    await _command(
      '$safe && mkdir -p ${_quote(directory)} && '
      '[ ! -e ${_quote(temp)} ] && [ ! -L ${_quote(temp)} ] && '
      '( [ ! -e ${_quote(path)} ] || [ -f ${_quote(path)} ] )',
    );
    try {
      final result = await connection.uploadBytes(
        bytes: data,
        remotePath: temp,
        createDirectories: false,
      );
      if (!result.success) throw StateError(result.message);
      await _command(
        '$safe && [ ! -L ${_quote(temp)} ] && '
        '${executable ? 'chmod +x ${_quote(temp)} && ' : ''}'
        'mv -f ${_quote(temp)} ${_quote(path)}',
      );
    } finally {
      await connection.runCommand('rm -f ${_quote(temp)}');
    }
  }

  Future<void> remove(String path) async {
    final safe = _noLinks(path);
    await _command(
      '$safe && ( [ ! -e ${_quote(path)} ] || [ -f ${_quote(path)} ] ) && rm -f ${_quote(path)}',
    );
  }
}

class RecipeTransaction {
  final RecipeDeviceFiles io;
  final InstallCenterItem item;
  final void Function(String) log;
  final HubMap manifest;
  final HubMap record;
  final Map<String, (List<int>?, List<int>)> _snapshots = {};
  RecipeTransaction(this.io, this.item, this.log, this.manifest, this.record);

  List<HubMap> get _ownership {
    final entries = hubList(record['ini'] ?? []).map(hubMap).toList();
    record['ini'] = entries;
    return entries;
  }

  Future<void> _change(
    String path,
    List<int>? before,
    List<int> after, {
    bool executable = false,
  }) async {
    if (_same(before, after) && !executable) return;
    final original = _snapshots.containsKey(path)
        ? _snapshots[path]!.$1
        : before;
    await io.write(path, after, executable: executable);
    _snapshots[path] = (original, after);
  }

  Future<void> apply(String operation, {String? phase}) async {
    final ownership = _ownership;
    for (final rule in hubIniRules(item)) {
      if (!hubList(rule['apply_on']).contains(operation) ||
          (phase != null && rule['phase'] != phase))
        continue;
      final path = hubIniPath(rule['file']);
      final before = await io.read(path);
      final doc = RecipeIniText(before);
      final section = hubString(rule['section']);
      for (final entry in hubMap(rule['values']).entries) {
        final value = entry.value as String;
        final previous = doc.get(section, entry.key);
        if (doc.ensure(
          section,
          entry.key,
          value,
          ifAbsent: rule['write'] == 'if_absent',
        )) {
          final old = ownership
              .where(
                (r) =>
                    r['file'] == path &&
                    hubString(r['section']).toLowerCase() ==
                        section.toLowerCase() &&
                    hubString(r['key']).toLowerCase() ==
                        entry.key.toLowerCase(),
              )
              .firstOrNull;
          if (old == null) {
            ownership.add({
              'file': path,
              'section': section,
              'key': entry.key,
              'value': value,
              'previous': previous,
              'uninstall': rule['uninstall'],
            });
          } else {
            if (previous != old['value']) old['previous'] = previous;
            old['value'] = value;
            old['uninstall'] = rule['uninstall'];
          }
        }
      }
      for (final old in hubList(rule['legacy_sections']).map(hubMap)) {
        final oldSection = hubString(old['section']);
        final values = hubMap(old['values']);
        if (values.entries.every(
          (e) => doc.get(oldSection, e.key) == e.value,
        )) {
          for (final entry in values.entries) {
            doc.removeMatching(oldSection, entry.key, entry.value as String);
          }
        }
      }
      if (doc.changed) {
        await _change(path, before, doc.bytes());
        log('Updated [$section] in $path.');
      }
    }
  }

  Future<void> removeOwnedIni() async {
    for (final owned in _ownership) {
      final path = hubIniPath(owned['file']);
      if (owned['uninstall'] == 'keep') continue;
      final before = await io.read(path);
      if (before == null) continue;
      final doc = RecipeIniText(before);
      final section = hubString(owned['section']);
      final key = hubString(owned['key']);
      final value = owned['value'] as String;
      if (doc.get(section, key) != value) continue;
      final previous = owned['previous'];
      if (previous == null) {
        doc.removeMatching(section, key, value);
      } else {
        doc.ensure(section, key, previous as String);
      }
      if (doc.changed) await _change(path, before, doc.bytes());
    }
  }

  Future<void> commit({bool removeRecord = false}) async {
    final items = hubMap(manifest['items']);
    if (removeRecord) {
      items.remove(item.id);
    } else {
      items[item.id] = record;
    }
    manifest['items'] = items;
    await io.write(_manifestPath, utf8.encode('${jsonEncode(manifest)}\n'));
  }

  Future<void> rollback() async {
    for (final entry in _snapshots.entries.toList().reversed) {
      try {
        if (!_same(
          await io.read(entry.key, limit: _maxPayload),
          entry.value.$2,
        ))
          continue;
        final previous = entry.value.$1;
        if (previous == null) {
          await io.remove(entry.key);
        } else {
          await io.write(entry.key, previous);
        }
      } catch (e) {
        log('Could not restore ${entry.key}: $e');
      }
    }
  }
}

class InstallCenterRecipes {
  final RecipeDeviceFiles io;
  InstallCenterRecipes(
    ConnectionService connection, {
    RecipeDeviceFiles? deviceFiles,
  }) : io = deviceFiles ?? RecipeDeviceFiles(connection);

  Future<HubMap> _manifest() async {
    final raw = await io.read(_manifestPath);
    if (raw == null) return {'schema_version': 1, 'items': <String, dynamic>{}};
    final manifest = hubMap(jsonDecode(utf8.decode(raw)));
    hubRequire(
      manifest['schema_version'] == 1 && manifest['items'] is Map,
      'Invalid installation manifest.',
    );
    return manifest;
  }

  Future<RecipeTransaction> transaction(
    InstallCenterItem item,
    void Function(String) log,
  ) async {
    final manifest = await _manifest();
    final raw = hubMap(manifest['items'])[item.id];
    return RecipeTransaction(
      io,
      item,
      log,
      manifest,
      raw == null ? <String, dynamic>{} : hubMap(raw),
    );
  }

  Future<(bool, bool)> iniState(InstallCenterItem item) async {
    var missing = false;
    var legacy = false;
    final docs = <String, RecipeIniText>{};
    for (final rule in hubIniRules(item)) {
      final path = hubIniPath(rule['file']);
      final doc = docs[path] ??= RecipeIniText(await io.read(path));
      for (final entry in hubMap(rule['values']).entries) {
        final current = doc.get(hubString(rule['section']), entry.key);
        if (rule['required'] == true &&
            (current == null ||
                (rule['write'] == 'upsert' && current != entry.value)))
          missing = true;
      }
      for (final old in hubList(rule['legacy_sections']).map(hubMap)) {
        if (hubMap(old['values']).entries.every(
          (e) => doc.get(hubString(old['section']), e.key) == e.value,
        ))
          legacy = true;
      }
    }
    return (missing, legacy);
  }

  Future<List<int>> _download(String url, {int limit = _maxPayload}) async {
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse(hubUrl(url)));
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200 || (response.contentLength ?? 0) > limit) {
        throw StateError('Download failed or exceeds mobile limit.');
      }
      final bytes = <int>[];
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 60),
      )) {
        if (bytes.length + chunk.length > limit)
          throw StateError('Download exceeds mobile limit.');
        bytes.addAll(chunk);
      }
      return bytes;
    } finally {
      client.close();
    }
  }

  Future<List<int>> _source(HubMap source) async {
    String url;
    if (source['kind'] == 'url') {
      url = hubUrl(source['url']);
    } else {
      final response = hubMap(
        jsonDecode(
          utf8.decode(
            await _download(
              'https://api.github.com/repos/${source['repo']}/releases/latest',
              limit: _maxConfig,
            ),
          ),
        ),
      );
      final asset = hubList(response['assets'])
          .map(hubMap)
          .where(
            (a) => hubString(
              a['name'],
            ).endsWith(hubString(source['asset_suffix'])),
          )
          .firstOrNull;
      if (asset == null) throw StateError('Release asset not found.');
      url = hubUrl(asset['browser_download_url']);
    }
    final bytes = await _download(url);
    if (source['sha256'] != null && await _digest(bytes) != source['sha256']) {
      throw StateError('Download checksum mismatch.');
    }
    return bytes;
  }

  Future<List<(String, List<int>, bool)>> _payloads(HubMap backend) async {
    final result = <(String, List<int>, bool)>[];
    for (final file in hubList(backend['files'] ?? []).map(hubMap)) {
      result.add((
        hubTarget(file['path'], payload: true),
        await _source(hubMap(file['source'])),
        file['executable'] == true,
      ));
    }
    if (backend['archive'] != null) {
      final recipe = hubMap(backend['archive']);
      final data = await _source(hubMap(recipe['source']));
      final archive = recipe['format'] == 'zip'
          ? ZipDecoder().decodeBytes(data)
          : TarDecoder().decodeBytes(GZipDecoder().decodeBytes(data));
      final wanted = {
        for (final member in hubList(recipe['members']).map(hubMap))
          hubRelative(member['member']): member,
      };
      final found = <String>{};
      var total = 0;
      for (final file in archive.files) {
        final name = file.name.replaceFirst(RegExp(r'/+$'), '');
        hubRelative(name);
        hubRequire(!file.isSymbolicLink, 'Archive contains a symbolic link.');
        if (!wanted.containsKey(file.name)) continue;
        hubRequire(
          file.isFile && found.add(file.name),
          'Invalid archive member.',
        );
        total += file.size;
        hubRequire(total <= _maxPayload, 'Archive exceeds mobile limit.');
        final member = wanted[file.name]!;
        result.add((
          hubTarget(member['path'], payload: true),
          List<int>.from(file.content as List<int>),
          member['executable'] == true,
        ));
      }
      hubRequire(
        found.length == wanted.length,
        'Archive missing required members.',
      );
    }
    hubRequire(
      result.fold<int>(0, (n, p) => n + p.$2.length) <= _maxPayload,
      'Recipe exceeds mobile limit.',
    );
    return result;
  }

  String _scriptVersion(String text) =>
      RegExp(
        r'^\s*(?:#\s*)?(?:SCRIPT_VERSION|VERSION|version)\s*[:=]\s*["\x27]?v?(\d+(?:\.\d+)+)',
        multiLine: true,
      ).firstMatch(text)?.group(1) ??
      '';
  bool _older(String installed, String latest) {
    final a = installed.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    final b = latest.split('.').map((x) => int.tryParse(x) ?? 0).toList();
    for (var i = 0; i < max(a.length, b.length); i++) {
      final x = i < a.length ? a[i] : 0;
      final y = i < b.length ? b[i] : 0;
      if (x != y) return x < y;
    }
    return false;
  }

  Future<InstallCenterStatus> status(
    InstallCenterItem item, {
    required bool checkLatest,
  }) async {
    final backend = hubBackend(item);
    final detection = hubMap(backend['detection']);
    final tests = await Future.wait(
      hubList(detection['paths']).map((p) => io.exists(hubTarget(p))),
    );
    final installed = detection['match'] == 'all'
        ? tests.every((x) => x)
        : tests.any((x) => x);
    final record = hubMap((await _manifest())['items'])[item.id];
    final manual = installed && record == null;
    final ini = installed && !manual ? await iniState(item) : (false, false);
    final update = hubMap(backend['update']);
    var old = '';
    var latest = '';
    var error = '';
    var newer = manual || ini.$2;
    if (installed && update['method'] == 'manifest_version') {
      old = record == null ? '' : '${hubMap(record)['version'] ?? ''}';
      latest = item.version;
      newer = newer || (checkLatest && latest.isNotEmpty && old != latest);
    } else if (installed && update['method'] == 'script_version') {
      old = _scriptVersion(
        utf8.decode(
          await io.read(hubTarget(update['version_path'])) ?? [],
          allowMalformed: true,
        ),
      );
      if (checkLatest) {
        try {
          latest = _scriptVersion(
            utf8.decode(
              await _download(hubUrl(update['source_url']), limit: _maxConfig),
              allowMalformed: true,
            ),
          );
          newer =
              newer ||
              old.isEmpty ||
              (latest.isNotEmpty && _older(old, latest));
        } catch (e) {
          error = '$e';
        }
      }
    }
    final repair = ini.$1 && !ini.$2;
    return InstallCenterStatus(
      kind: newer && !repair
          ? InstallCenterStatusKind.updateAvailable
          : installed
          ? InstallCenterStatusKind.installed
          : InstallCenterStatusKind.notInstalled,
      installed: installed,
      updateAvailable: newer && !repair,
      installEnabled: !installed || newer || repair,
      uninstallEnabled: record != null,
      statusText: manual
          ? 'Manual install found'
          : repair
          ? 'MiSTer.ini entry missing'
          : newer
          ? 'Update available'
          : installed
          ? 'Installed'
          : 'Not installed',
      installedVersion: old,
      latestVersion: latest,
      latestError: error,
      extra: {
        'manual_install': manual,
        'repair_action': repair,
        'install_label': manual
            ? 'Migrate / Update'
            : repair
            ? 'Add INI Entry'
            : newer
            ? 'Update'
            : installed
            ? 'Installed'
            : 'Install',
      },
    );
  }

  Future<StreamedCommandResult> install(
    InstallCenterItem item,
    void Function(String) log,
  ) async {
    final statusBefore = await status(item, checkLatest: false);
    final operation = statusBefore.extra['repair_action'] == true
        ? 'repair'
        : statusBefore.installed
        ? 'update'
        : 'install';
    final transaction = await this.transaction(item, log);
    try {
      if (operation == 'repair') {
        await transaction.apply('repair');
      } else {
        final payloads = await _payloads(hubBackend(item));
        await transaction.apply(operation, phase: 'before_install');
        final files = hubMap(transaction.record['files'] ?? {});
        for (final payload in payloads) {
          final before = await io.read(payload.$1, limit: _maxPayload);
          await transaction._change(
            payload.$1,
            before,
            payload.$2,
            executable: payload.$3,
          );
          // The same bytes must still be executable when repaired.
          files[payload.$1] = await _digest(payload.$2);
          log('Installed ${payload.$1}');
        }
        transaction.record['files'] = files;
        transaction.record['version'] = item.version;
        await transaction.apply(operation, phase: 'after_install');
      }
      await transaction.commit();
      return const StreamedCommandResult(success: true, output: '', error: '');
    } catch (e) {
      await transaction.rollback();
      return StreamedCommandResult(success: false, output: '', error: '$e');
    }
  }

  Future<StreamedCommandResult> uninstall(
    InstallCenterItem item,
    void Function(String) log,
  ) async {
    final transaction = await this.transaction(item, log);
    try {
      hubRequire(
        hubMap(transaction.manifest['items']).containsKey(item.id),
        'No tracked installation found.',
      );
      for (final file in hubMap(transaction.record['files'] ?? {}).entries) {
        final path = hubTarget(file.key, payload: true);
        final data = await io.read(path, limit: _maxPayload);
        if (data == null) continue;
        if (await _digest(data) == file.value) {
          await io.remove(path);
        } else {
          log('Preserved modified file $path');
        }
      }
      await transaction.removeOwnedIni();
      await transaction.commit(removeRecord: true);
      return const StreamedCommandResult(success: true, output: '', error: '');
    } catch (e) {
      await transaction.rollback();
      return StreamedCommandResult(success: false, output: '', error: '$e');
    }
  }
}
