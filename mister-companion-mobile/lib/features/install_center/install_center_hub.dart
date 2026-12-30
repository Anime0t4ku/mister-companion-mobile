import 'dart:convert';

import 'install_center_models.dart';

typedef HubMap = Map<String, dynamic>;

HubMap hubMap(Object? value) {
  if (value is! Map) throw const FormatException('Expected an object.');
  return Map<String, dynamic>.from(value);
}

void hubRequire(bool condition, String message) {
  if (!condition) throw FormatException(message);
}

String hubString(Object? value) {
  hubRequire(value is String && value.isNotEmpty, 'Missing recipe string.');
  return value as String;
}

String hubUrl(Object? value) {
  final text = hubString(value);
  final url = Uri.tryParse(text);
  hubRequire(
    url != null &&
        url.scheme == 'https' &&
        url.host.isNotEmpty &&
        url.userInfo.isEmpty &&
        !url.hasFragment &&
        !RegExp(r'[\s\x00-\x1f]').hasMatch(text),
    'Invalid HTTPS source.',
  );
  return text;
}

String hubRelative(Object? value) {
  final path = hubString(value);
  hubRequire(
    !RegExp(r'[\\:\x00-\x1f\x7f]').hasMatch(path) &&
        path
            .split('/')
            .every((part) => part.isNotEmpty && part != '.' && part != '..'),
    'Unsafe relative path.',
  );
  return path;
}

String hubTarget(Object? value, {bool payload = false}) {
  final path = hubString(value);
  hubRequire(path.startsWith('/media/fat/'), 'Target outside MiSTer SD root.');
  hubRelative(path.substring('/media/fat/'.length));
  if (payload) {
    final lower = path.toLowerCase();
    hubRequire(
      !const {
            '/media/fat/mister.ini',
            '/media/fat/downloader.ini',
            '/media/fat/update_all.ini',
          }.contains(lower) &&
          !lower.startsWith(
            '/media/fat/scripts/.config/mister_companion/install_center/',
          ),
      'Protected configuration target.',
    );
  }
  return path;
}

String hubIniPath(Object? value) {
  final path = hubTarget(value);
  hubRequire(
    path == '/media/fat/MiSTer.ini' ||
        (path.startsWith('/media/fat/Scripts/.config/') &&
            path.toLowerCase().endsWith('.ini')),
    'Unsafe INI target.',
  );
  return path;
}

List<dynamic> hubList(Object? value) {
  hubRequire(value is List, 'Expected a list.');
  return value as List<dynamic>;
}

HubMap hubBackend(InstallCenterItem item) => hubMap(item.raw['backend']);

bool hubGeneric(InstallCenterItem item) =>
    hubBackend(item)['execution'] == 'declarative' &&
    hubBackend(item)['compatibility'] == null;

bool hubFileRecipe(InstallCenterItem item) =>
    hubGeneric(item) &&
    const {'file', 'script', 'archive'}.contains(hubBackend(item)['kind']);

List<HubMap> hubIniRules(InstallCenterItem item) => hubGeneric(item)
    ? hubList(hubBackend(item)['ini']).map(hubMap).toList()
    : [];

const _engines = {
  'downloader',
  'script',
  'file',
  'archive',
  'rom',
  'wallpaper_pack',
  'custom',
};
const _genericActions = {
  'install_update',
  'uninstall',
  'check_updates',
  'choose_install_folder',
  'open_wallpaper_folder',
  'install_wallpaper_169',
  'install_wallpaper_43',
};

void _source(Object? value) {
  final source = hubMap(value);
  if (source['kind'] == 'url') {
    hubUrl(source['url']);
    if (source['sha256'] != null) {
      hubRequire(
        RegExp(r'^[a-f0-9]{64}$').hasMatch(hubString(source['sha256'])),
        'Invalid checksum.',
      );
    }
  } else {
    hubRequire(
      source['kind'] == 'github_release' &&
          RegExp(r'^[\w.-]+/[\w.-]+$').hasMatch(hubString(source['repo'])),
      'Invalid release source.',
    );
    hubRelative(source['asset_suffix']);
    hubRequire(
      !hubString(source['asset_suffix']).contains('/'),
      'Invalid asset suffix.',
    );
  }
}

void _sectionValues(HubMap rule) {
  final section = hubString(rule['section']);
  hubRequire(
    !RegExp(r'[\[\]\x00-\x1f]').hasMatch(section),
    'Invalid INI section.',
  );
  final values = hubMap(rule['values']);
  hubRequire(values.isNotEmpty, 'Empty INI values.');
  for (final entry in values.entries) {
    hubRequire(
      RegExp(r'^[A-Za-z0-9_.-]+$').hasMatch(entry.key) &&
          entry.value is String &&
          !RegExp(r'[\x00\r\n]').hasMatch(entry.value as String),
      'Invalid INI key/value.',
    );
  }
}

/// Validate the complete catalog before replacing the last known good copy.
/// Desktop's minimum_app_version is not a mobile version; engine capabilities
/// and the schema version are the compatibility contract.
InstallCenterCatalog parseHubCatalog(
  String source,
  InstallCenterCatalog? bundled,
) {
  hubRequire(
    utf8.encode(source).length <= 4 * 1024 * 1024,
    'Catalog is too large.',
  );
  final json = hubMap(jsonDecode(source));
  hubRequire(json['schema_version'] == 2, 'Unsupported Install Center schema.');
  final categoryIds = <String>{};
  for (final raw in hubList(json['categories'])) {
    final c = hubMap(raw);
    final id = hubString(c['id']);
    hubRequire(
      RegExp(r'^[a-z0-9_]+$').hasMatch(id) && categoryIds.add(id),
      'Invalid category.',
    );
    hubString(c['name']);
  }
  final known = {
    for (final item in bundled?.items ?? <InstallCenterItem>[]) item.id: item,
  };
  final ids = <String>{};
  final databases = <String, String>{};
  final published = <HubMap>[];
  final rawItems = hubList(json['items']);
  hubRequire(
    rawItems.isNotEmpty && rawItems.length <= 2000,
    'Invalid catalog size.',
  );
  for (final raw in rawItems) {
    final item = hubMap(raw);
    final id = hubString(item['id']);
    hubRequire(
      RegExp(r'^[a-z0-9_]+$').hasMatch(id) && ids.add(id),
      'Invalid entry identity.',
    );
    if (item['visibility'] != 'public') continue;
    final b = hubMap(item['backend']);
    final requirements = hubList(b['requires']);
    hubRequire(requirements.every((r) => r is String), 'Invalid capabilities.');
    bool supportsCapability(Object? r) =>
        r == 'install-center.v2' ||
        r == 'ini.v1' ||
        _engines.any((engine) => r == '$engine.v1') ||
        (b['execution'] == 'builtin' &&
            r == 'builtin.${item['handler']}' &&
            (bundled == null || known[id]?.handler == item['handler']));
    if (!requirements.every(supportsCapability)) continue; // Needs a newer app.
    hubRequire(
      item['schema_version'] == 2 && categoryIds.contains(item['category']),
      'Invalid entry identity.',
    );
    hubString(item['name']);
    final kind = hubString(b['kind']);
    hubRequire(
      (item['type'] == 'rom') == (kind == 'rom') &&
          (item['type'] == 'wallpaper_pack') == (kind == 'wallpaper_pack') &&
          (item['category'] == 'roms') == (kind == 'rom') &&
          (item['category'] == 'wallpaper_packs') ==
              (kind == 'wallpaper_pack') &&
          const {
            'core',
            'extra',
            'script',
            'rom',
            'wallpaper_pack',
          }.contains(item['type']),
      'Entry category/type does not match recipe.',
    );
    final execution = b['execution'];
    hubRequire(
      _engines.contains(kind) &&
          const {'builtin', 'declarative'}.contains(execution) &&
          hubList(b['modes']).contains('online'),
      'Unsupported mobile recipe.',
    );
    final prior = known[id];
    final compatibility = b['compatibility'];
    final builtin = execution == 'builtin';
    // The bundled trusted snapshot establishes legacy adapter identities.
    if (bundled != null) {
      if (prior != null) {
        final old = hubBackend(prior);
        hubRequire(
          item['handler'] == prior.handler &&
              item['type'] == prior.type &&
              item['category'] == prior.category &&
              kind == old['kind'] &&
              execution == old['execution'],
          'Existing adapter changed.',
        );
        hubRequire(
          b['legacy_handler'] == old['legacy_handler'] &&
              (compatibility == null
                      ? null
                      : hubMap(compatibility)['adapter_id']) ==
                  (old['compatibility'] == null
                      ? null
                      : hubMap(old['compatibility'])['adapter_id']),
          'Existing adapter mismatch.',
        );
        if (old['compatibility'] != null) {
          hubRequire(
            hubList(
              b['actions'],
            ).every((a) => hubList(old['actions']).contains(a)),
            'Unsupported legacy action.',
          );
        }
      } else {
        hubRequire(
          !builtin &&
              compatibility == null &&
              b['legacy_handler'] == null &&
              item['handler'] == 'declarative' &&
              kind != 'custom',
          'Unknown built-in adapter.',
        );
      }
    }
    final generic = !builtin && compatibility == null;
    final req = hubList(b['requires']);
    hubRequire(
      req.contains('install-center.v2') &&
          req.contains('$kind.v1') &&
          req.every(
            (r) =>
                r == 'install-center.v2' ||
                r == 'ini.v1' ||
                _engines.any((e) => r == '$e.v1') ||
                (builtin && r == 'builtin.${item['handler']}'),
          ),
      'Unsupported recipe capability.',
    );
    final actions = hubList(b['actions']);
    if (generic) {
      hubRequire(
        actions.every(_genericActions.contains) &&
            actions.contains('install_update') &&
            actions.contains('uninstall'),
        'Unsupported recipe action.',
      );
    }
    if (b['database'] != null) {
      final db = hubMap(b['database']);
      final dbId = hubString(db['id']);
      hubRequire(
        RegExp(r'^[A-Za-z0-9][A-Za-z0-9_.\-/]*$').hasMatch(dbId) &&
            dbId.length <= 150 &&
            db['scope'] == 'named_only' &&
            db['registration'] == 'existing_or_main' &&
            db['batch'] is bool,
        'Invalid named Downloader database.',
      );
      hubRelative(dbId);
      hubUrl(db['url']);
      hubUrl(db['presence_url']);
      hubRequire(
        db['filter'] == null ||
            (db['filter'] is String &&
                !RegExp(r'[\r\n\x00]').hasMatch(db['filter'] as String)),
        'Invalid database filter.',
      );
      if (prior != null) {
        hubRequire(
          hubMap(hubBackend(prior)['database'])['id'] == dbId,
          'Existing database identity changed.',
        );
      }
      final previous = databases[dbId.toLowerCase()];
      hubRequire(
        previous == null ||
            (builtin &&
                (dbId == 'ZaparooProject/Zaparoo_MiSTer') &&
                const {'zaparoo', 'zaparoo_frontend'}.contains(id) &&
                const {'zaparoo', 'zaparoo_frontend'}.contains(previous)),
        'Duplicate database ID.',
      );
      databases[dbId.toLowerCase()] = id;
    }
    if (kind == 'downloader')
      hubRequire(b['database'] != null, 'Missing database.');
    final targetPaths = <String>{};
    for (final rawFile in hubList(b['files'] ?? [])) {
      final f = hubMap(rawFile);
      hubRequire(
        targetPaths.add(hubTarget(f['path'], payload: true)) &&
            f['executable'] is bool,
        'Invalid file recipe.',
      );
      _source(f['source']);
    }
    if (b['archive'] != null) {
      final a = hubMap(b['archive']);
      _source(a['source']);
      hubRequire(
        const {'zip', 'tar.gz'}.contains(a['format']),
        'Invalid archive format.',
      );
      final members = <String>{};
      for (final rawMember in hubList(a['members'])) {
        final f = hubMap(rawMember);
        hubRequire(
          members.add(hubRelative(f['member'])) &&
              targetPaths.add(hubTarget(f['path'], payload: true)) &&
              f['executable'] is bool,
          'Invalid archive member.',
        );
      }
      hubRequire(members.isNotEmpty, 'Empty archive recipe.');
    }
    final ini = hubList(b['ini']);
    hubRequire(
      ini.isEmpty || req.contains('ini.v1'),
      'Missing INI capability.',
    );
    final iniKeys = <String>{};
    for (final rawRule in ini) {
      final rule = hubMap(rawRule);
      final path = hubIniPath(rule['file']);
      _sectionValues(rule);
      final operations = hubList(rule['apply_on']);
      hubRequire(
        const {'upsert', 'if_absent'}.contains(rule['write']) &&
            const {'before_install', 'after_install'}.contains(rule['phase']) &&
            const {
              'keep',
              'remove_matching_keys',
              'remove_matching_section',
            }.contains(rule['uninstall']) &&
            (builtin || rule['uninstall'] != 'remove_matching_section') &&
            rule['required'] is bool &&
            rule['reboot'] is bool &&
            operations.isNotEmpty &&
            operations.every(
              (a) => const {'install', 'update', 'repair'}.contains(a),
            ) &&
            (rule['required'] != true || operations.contains('repair')),
        'Invalid INI rule.',
      );
      for (final k in hubMap(rule['values']).keys) {
        hubRequire(
          iniKeys.add(
            '$path:${hubString(rule['section']).toLowerCase()}:${k.toLowerCase()}',
          ),
          'Conflicting INI rules.',
        );
      }
      for (final old in hubList(rule['legacy_sections']).map(hubMap)) {
        _sectionValues(old);
        hubRequire(
          hubString(old['section']).toLowerCase() !=
              hubString(rule['section']).toLowerCase(),
          'Invalid legacy INI section.',
        );
      }
    }
    final detection = hubMap(b['detection']);
    final update = hubMap(b['update']);
    final uninstall = hubMap(b['uninstall']);
    hubRequire(
      update['enabled'] is bool &&
          (update['method'] != 'none') == update['enabled'],
      'Invalid update policy.',
    );
    final paths = hubList(detection['paths'] ?? []).map(hubTarget).toList();
    if (detection['method'] == 'file_exists' ||
        detection['marker_selection'] == 'explicit') {
      hubRequire(
        paths.isNotEmpty && const {'all', 'any'}.contains(detection['match']),
        'Missing detection markers.',
      );
    }
    if (update['method'] == 'script_version') {
      hubUrl(update['source_url']);
      hubTarget(update['version_path']);
    }
    if (generic) {
      if (kind == 'downloader') {
        hubRequire(
          detection['method'] == 'database_markers' &&
              const {
                'explicit',
                'legacy_top3_any',
              }.contains(detection['marker_selection']) &&
              detection['require_registration'] == true &&
              update['method'] == 'named_database' &&
              uninstall['method'] == 'named_database',
          'Invalid Downloader policy.',
        );
      } else if (const {'file', 'script', 'archive'}.contains(kind)) {
        hubRequire(
          targetPaths.isNotEmpty &&
              paths.isNotEmpty &&
              paths.every(targetPaths.contains) &&
              detection['method'] == 'file_exists' &&
              uninstall['method'] == 'tracked_files' &&
              const {
                'none',
                'manifest_version',
                'script_version',
              }.contains(update['method']),
          'Invalid file policy.',
        );
        if (update['method'] == 'manifest_version') hubString(item['version']);
      } else {
        hubRequire(ini.isEmpty, 'INI unsupported for this engine.');
      }
    }
    if (kind == 'rom') {
      hubRequire(
        item['type'] == 'rom' && item['category'] == 'roms',
        'Invalid ROM entry.',
      );
      final download = hubMap(item['download']);
      hubUrl(download['url']);
      hubRelative(
        hubString(
          item['default_install_path'],
        ).replaceFirst(RegExp(r'^/+'), ''),
      );
      if (download['filename'] != null) {
        hubRequire(
          !hubRelative(download['filename']).contains('/'),
          'Invalid ROM filename.',
        );
      }
    }
    if (kind == 'wallpaper_pack') {
      hubRequire(
        item['type'] == 'wallpaper_pack' &&
            item['category'] == 'wallpaper_packs',
        'Invalid wallpaper entry.',
      );
      final w = hubMap(b['wallpaper']);
      hubUrl(w['database_url']);
      hubUrl(w['raw_base']);
      hubRequire(
        w['target'] == '/media/fat/wallpapers',
        'Invalid wallpaper target.',
      );
      final variants = hubList(w['variants']);
      final tokens = hubList(w['variant_43_tokens']);
      hubRequire(
        (variants.isEmpty ||
                (variants.length == 2 &&
                    variants.contains('169') &&
                    variants.contains('43'))) &&
            (variants.isEmpty == tokens.isEmpty) &&
            tokens.every((t) => t is String && t.isNotEmpty),
        'Unsupported wallpaper variants.',
      );
    }
    for (final asset in [
      item['thumbnail'],
      item['resolved_thumbnail'],
      ...hubList(item['gallery'] ?? []),
    ]) {
      if (asset == null || asset == '') continue;
      if (asset is String && asset.startsWith('https://')) {
        hubUrl(asset);
      } else {
        hubRequire(
          hubRelative(asset).startsWith('assets/'),
          'Invalid artwork path.',
        );
      }
    }
    published.add(item);
  }
  hubRequire(published.isNotEmpty, 'No supported public entries.');
  return InstallCenterCatalog.fromJson({...json, 'items': published});
}
