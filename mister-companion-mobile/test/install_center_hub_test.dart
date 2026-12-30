import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mister_companion_mobile/features/install_center/install_center_hub.dart';
import 'package:mister_companion_mobile/features/install_center/install_center_recipes.dart';
import 'package:mister_companion_mobile/features/install_center/install_center_service.dart';
import 'package:mister_companion_mobile/services/connection_service.dart';
import 'package:mister_companion_mobile/services/scripts_service.dart';
import 'package:mister_companion_mobile/services/wallpapers_service.dart';

class FakeConnection implements ConnectionService {
  String configuration = '';
  final commands = <String>[];
  bool installed = false;
  @override
  bool get isConnected => true;

  @override
  Future<ConnectionResult> runCommand(String command) async {
    commands.add(command);
    if (command.contains('MCDB')) {
      return ConnectionResult(
        success: true,
        message: 'MCDB\t0\t${installed ? 1 : 0}',
      );
    }
    if (command.contains('FILENAME')) {
      return ConnectionResult(
        success: true,
        message: configuration.isEmpty ? '' : '/media/fat/downloader.ini',
      );
    }
    if (command.contains('__MC_INI_PRESENT__')) {
      return ConnectionResult(
        success: true,
        message: configuration.isEmpty
            ? '__MC_INI_MISSING__'
            : '__MC_INI_PRESENT__\n${base64Encode(utf8.encode(configuration))}',
      );
    }
    throw StateError('Unexpected command: $command');
  }

  @override
  Future<ConnectionResult> uploadText({
    required String text,
    required String remotePath,
    bool createDirectories = true,
  }) async {
    expect(remotePath, '/media/fat/downloader.ini');
    configuration = text;
    return const ConnectionResult(success: true, message: '');
  }

  @override
  Future<StreamedCommandResult> runCommandStream({
    required String command,
    void Function(String)? onStdoutLine,
    void Function(String)? onStderrLine,
    void Function(String)? onStdoutChunk,
    void Function(String)? onStderrChunk,
  }) async {
    commands.add(command);
    installed = true;
    return const StreamedCommandResult(success: true, output: '', error: '');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemoryDevice extends RecipeDeviceFiles {
  MemoryDevice(super.connection);
  final files = <String, List<int>>{};
  @override
  Future<bool> exists(String path) async => files.containsKey(path);
  @override
  Future<List<int>?> read(String path, {int limit = 4 * 1024 * 1024}) async =>
      files[path];
  @override
  Future<void> write(
    String path,
    List<int> data, {
    bool executable = false,
  }) async {
    files[path] = List.of(data);
  }

  @override
  Future<void> remove(String path) async {
    files.remove(path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final source = File(
    'assets/install_center/catalog_full.json',
  ).readAsStringSync();
  final bundled = parseHubCatalog(source, null);
  const target = '/media/fat/MiSTer.ini';

  InstallCenterService service(FakeConnection connection) =>
      InstallCenterService(
        connectionService: connection,
        scriptsService: ScriptsService(connection),
        wallpapersService: WallpapersService(connectionService: connection),
      );

  Map<String, dynamic> newDatabaseCatalog({bool ini = false}) {
    final raw = hubMap(jsonDecode(source));
    final items = hubList(raw['items']);
    final model = hubMap(items.firstWhere((i) => i['id'] == 'mistervision'));
    final backend = hubMap(jsonDecode(jsonEncode(model['backend'])));
    final database = hubMap(backend['database']);
    backend['database'] = {...database, 'id': 'Example/new-item'};
    if (ini) {
      backend['ini'] = [
        {
          'file': target,
          'section': 'EXAMPLE-*',
          'values': {'main': 'Example'},
          'write': 'upsert',
          'required': true,
          'apply_on': ['install', 'update', 'repair'],
          'phase': 'before_install',
          'uninstall': 'remove_matching_keys',
          'legacy_sections': [],
          'reboot': false,
        },
      ];
      backend['requires'] = [...hubList(backend['requires']), 'ini.v1'];
    }
    items.add({
      ...model,
      'id': 'example_new',
      'name': 'Example New',
      'backend': backend,
    });
    return raw;
  }

  test(
    'bundled catalog contains every shipped entry, including MiSTerVision',
    () {
      expect(bundled.items.length, 39);
      expect(
        bundled.items.map((i) => i.id),
        containsAll([
          'mistervision',
          'physical_disc_cores',
          'sonic_mania_mister',
          'mister_hifi',
          'ranny_snice_wallpapers',
          '8bit_table_tennis',
          'update_all',
        ]),
      );
      expect(
        parseHubCatalog(source, bundled).items.length,
        bundled.items.length,
      );
    },
  );

  test(
    'new named databases need no mobile code change and can specify INI rules',
    () {
      for (final ini in [false, true]) {
        final catalog = parseHubCatalog(
          jsonEncode(newDatabaseCatalog(ini: ini)),
          bundled,
        );
        final item = catalog.items.singleWhere((i) => i.id == 'example_new');
        expect(hubGeneric(item), isTrue);
        expect(hubIniRules(item).length, ini ? 1 : 0);
      }
    },
  );

  test(
    'reject traversal, unscoped database execution and unknown builtin handlers',
    () {
      for (final change in [
        (Map item) => item['backend']['database']['scope'] = 'all',
        (Map item) => item['backend']['detection']['paths'] = [
          '/media/fat/../etc/passwd',
        ],
        (Map item) => item['handler'] = 'unreviewed',
      ]) {
        final raw = newDatabaseCatalog();
        change(hubList(raw['items']).last as Map);
        expect(
          () => parseHubCatalog(jsonEncode(raw), bundled),
          throwsFormatException,
        );
      }
    },
  );

  test(
    'future capability entries are hidden without invalidating existing catalog',
    () {
      final raw = newDatabaseCatalog();
      final last = hubMap(hubList(raw['items']).last);
      last['backend']['requires'].add('future.engine.v1');
      expect(
        parseHubCatalog(jsonEncode(raw), bundled).items.length,
        bundled.items.length,
      );
    },
  );

  test(
    'invalid remote response and corrupt cache fall back to bundled catalog',
    () async {
      SharedPreferences.setMockInitialValues({
        'install_center_catalog_json_v2': '{bad',
      });
      final result = await http.runWithClient(
        () => service(FakeConnection()).loadCatalog(),
        () =>
            MockClient((_) async => http.Response('{"schema_version":1}', 200)),
      );
      expect(result.items.length, 39);
    },
  );

  test('valid remote catalog cached and reused offline', () async {
    SharedPreferences.setMockInitialValues({});
    final remote = jsonEncode(newDatabaseCatalog());
    final first = await http.runWithClient(
      () => service(FakeConnection()).loadCatalog(),
      () => MockClient((request) async {
        expect(request.url.toString(), InstallCenterService.catalogUrl);
        return http.Response.bytes(
          utf8.encode(remote),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    expect(first.items.length, 40);
    final offline = await http.runWithClient(
      () => service(FakeConnection()).loadCatalog(),
      () => MockClient((_) async => http.Response('unavailable', 503)),
    );
    expect(offline.items.length, 40);
  });

  test(
    'MiSTerVision explicit markers and isolated database installation',
    () async {
      final conn = FakeConnection();
      final installer = service(conn);
      final item = bundled.items.singleWhere((i) => i.id == 'mistervision');
      final before = await installer.checkStatus(item);
      expect(before.installed, isFalse);
      expect(before.installEnabled, isTrue);
      final result = await installer.installOrUpdate(item, (_) {});
      expect(result.success, isTrue);
      expect(conn.configuration, contains('[MultiDatabases/mister-vision]'));
      expect(
        conn.commands.any(
          (command) =>
              command.contains("'--run-only' 'MultiDatabases/mister-vision'"),
        ),
        isTrue,
      );
      expect(
        conn.commands.any(
          (command) =>
              command.contains('MiSTerVision.sh') &&
              command.contains(' && ') &&
              command.contains('mistervision/mistervision'),
        ),
        isTrue,
      );
      final after = await installer.checkStatus(item);
      expect(after.installed, isTrue);
      expect(after.uninstallEnabled, isTrue);
    },
  );

  test(
    'INI repair preserves formatting, user settings and literal wildcard sections',
    () {
      final bytes = Uint8List.fromList([
        239,
        187,
        191,
        ...utf8.encode(
          '[Other]\r\nmain=keep\r\n[EXAMPLE-*]\r\nmain=old ; comment\r\ncustom=yes\r\n',
        ),
      ]);
      final ini = RecipeIniText(bytes);
      expect(ini.ensure('EXAMPLE-*', 'main', 'Example'), isTrue);
      expect(ini.ensure('EXAMPLE-*', 'custom', 'no', ifAbsent: true), isFalse);
      expect(ini.get('Other', 'main'), 'keep');
      expect(ini.get('EXAMPLE-*', 'custom'), 'yes');
      expect(ini.bytes().take(3), [239, 187, 191]);
      expect(utf8.decode(ini.bytes()), contains('main=Example ; comment\r\n'));
      expect(
        () => RecipeIniText(utf8.encode('[A]\nx=1\n[A]\nx=2\n')).get('A', 'x'),
        throwsFormatException,
      );
    },
  );

  test('recipe uninstall restores only owned, unchanged INI keys', () async {
    final item = parseHubCatalog(
      jsonEncode(newDatabaseCatalog(ini: true)),
      bundled,
    ).items.singleWhere((i) => i.id == 'example_new');
    final device = MemoryDevice(FakeConnection());
    device.files[target] = utf8.encode(
      '[EXAMPLE-*]\nmain=user-original\ncustom=yes\n',
    );
    final transaction = RecipeTransaction(device, item, (_) {}, {
      'schema_version': 1,
      'items': {},
    }, {});
    await transaction.apply('install', phase: 'before_install');
    expect(
      RecipeIniText(device.files[target]).get('EXAMPLE-*', 'main'),
      'Example',
    );
    await transaction.removeOwnedIni();
    expect(
      RecipeIniText(device.files[target]).get('EXAMPLE-*', 'main'),
      'user-original',
    );
    expect(
      RecipeIniText(device.files[target]).get('EXAMPLE-*', 'custom'),
      'yes',
    );

    await transaction.apply('update', phase: 'before_install');
    device.files[target] = utf8.encode(
      '[EXAMPLE-*]\nmain=user-edited\ncustom=yes\n',
    );
    await transaction.removeOwnedIni();
    expect(
      RecipeIniText(device.files[target]).get('EXAMPLE-*', 'main'),
      'user-edited',
    );
  });
  test(
    'generic file and archive recipes are installed, checked and safely removed',
    () async {
      for (final archiveRecipe in [false, true]) {
        final raw = newDatabaseCatalog();
        final entry = hubList(raw['items']).last as Map;
        const path = '/media/fat/Scripts/example-test.sh';
        const url = 'https://example.com/download';
        final kind = archiveRecipe ? 'archive' : 'script';
        entry['type'] = 'script';
        entry['category'] = 'scripts';
        entry['version'] = '1.0';
        entry['backend'] = {
          'kind': kind,
          'execution': 'declarative',
          'modes': ['online'],
          'actions': ['install_update', 'uninstall', 'check_updates'],
          'requires': ['install-center.v2', '$kind.v1'],
          'ini': [],
          if (archiveRecipe)
            'archive': {
              'source': {'kind': 'url', 'url': url},
              'format': 'zip',
              'members': [
                {
                  'member': 'folder/example.sh',
                  'path': path,
                  'executable': true,
                },
              ],
            }
          else
            'files': [
              {
                'source': {'kind': 'url', 'url': url},
                'path': path,
                'executable': true,
              },
            ],
          'detection': {
            'method': 'file_exists',
            'paths': [path],
            'match': 'all',
          },
          'update': {'method': 'manifest_version', 'enabled': true},
          'uninstall': {'method': 'tracked_files'},
        };
        final item = parseHubCatalog(
          jsonEncode(raw),
          bundled,
        ).items.singleWhere((i) => i.id == 'example_new');
        final conn = FakeConnection();
        final device = MemoryDevice(conn);
        final recipes = InstallCenterRecipes(conn, deviceFiles: device);
        final payload = utf8.encode('#!/bin/sh\necho example\n');
        final data = archiveRecipe
            ? ZipEncoder().encode(
                Archive()..addFile(
                  ArchiveFile('folder/example.sh', payload.length, payload),
                ),
              )
            : payload;
        expect(
          (await recipes.status(item, checkLatest: false)).installed,
          isFalse,
        );
        final result = await http.runWithClient(
          () => recipes.install(item, (_) {}),
          () => MockClient((request) async => http.Response.bytes(data, 200)),
        );
        expect(result.success, isTrue, reason: result.error);
        expect(device.files[path], payload);
        expect(
          (await recipes.status(item, checkLatest: true)).installed,
          isTrue,
        );
        device.files[path] = utf8.encode('user-modified');
        expect((await recipes.uninstall(item, (_) {})).success, isTrue);
        expect(utf8.decode(device.files[path]!), 'user-modified');
      }
    },
  );
}
