import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class CifsMountActions {
  static const String cifsMountUrl =
      'https://raw.githubusercontent.com/MiSTer-devel/Scripts_MiSTer/master/cifs_mount.sh';
  static const String cifsUmountUrl =
      'https://raw.githubusercontent.com/MiSTer-devel/Scripts_MiSTer/master/cifs_umount.sh';
  static const String cifsMountPath = '/media/fat/Scripts/cifs_mount.sh';
  static const String cifsUmountPath = '/media/fat/Scripts/cifs_umount.sh';
  static const String cifsConfigPath = '/media/fat/Scripts/cifs_mount.ini';

  static const Map<String, String> _configDefaults = {
    'SERVER': '',
    'SHARE': 'MiSTer',
    'SHARE_DIRECTORY': '',
    'USERNAME': '',
    'PASSWORD': '',
    'DOMAIN': '',
    'LOCAL_DIR': 'cifs',
    'ADDITIONAL_MOUNT_OPTIONS': '',
    'WAIT_FOR_SERVER': 'false',
    'MOUNT_AT_BOOT': 'false',
    'BASE_PATH': '/media/fat',
    'SINGLE_CIFS_CONNECTION': 'true',
    'SPECIAL_DIRECTORIES': 'config|linux|System Volume Information',
  };

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const CifsMountActions({
    required this.connectionService,
    required this.scriptsService,
  });

  Future<bool> isConfigured() async {
    final result = await connectionService.runCommand(
      'test -f $cifsConfigPath && echo configured || echo missing',
    );

    return result.success && result.message.trim() == 'configured';
  }

  Future<String> _readRemoteText(String path) async {
    final result = await connectionService.runCommand("cat '$path' 2>/dev/null");
    return result.success ? result.message : '';
  }

  static String extractVersion(String text) {
    final match = RegExp(
      r'''^\s*(?:readonly\s+)?(?:SCRIPT_)?VERSION\s*=\s*["']?([^"'\s#]+)''',
      multiLine: true,
    ).firstMatch(text);
    return match?.group(1)?.trim() ?? '';
  }

  Future<CifsInstalledState> installedState() async {
    final result = await connectionService.runCommand(
      "cat '$cifsMountPath' 2>/dev/null; printf '\\n__MC_CIFS_SPLIT__\\n'; cat '$cifsUmountPath' 2>/dev/null",
    );
    final parts = result.message.split('__MC_CIFS_SPLIT__');
    final mountText = parts.isNotEmpty ? parts.first : '';
    final umountText = parts.length > 1 ? parts.sublist(1).join('__MC_CIFS_SPLIT__') : '';
    return CifsInstalledState(
      mountText: mountText,
      umountText: umountText,
      mountVersion: extractVersion(mountText),
      umountVersion: extractVersion(umountText),
    );
  }

  static Map<String, String> _parseEmbeddedConfig(String text) {
    final values = <String, String>{};
    final assignment = RegExp(
      r'''^\s*([A-Z][A-Z0-9_]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^#\r\n]*))\s*(?:#.*)?$''',
    );
    for (final rawLine in text.split(RegExp(r'[\r\n]+'))) {
      if (rawLine.toUpperCase().contains('CODE STARTS HERE')) break;
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final match = assignment.firstMatch(rawLine);
      if (match == null) continue;
      final key = match.group(1)!;
      if (!_configDefaults.containsKey(key) || values.containsKey(key)) continue;
      final rawValue = match.group(2) ?? match.group(3) ?? match.group(4) ?? '';
      values[key] = match.group(4) != null ? rawValue.trim() : rawValue;
    }
    return values;
  }

  static bool _hasCustomEmbeddedConfig(Map<String, String> values) {
    return _configDefaults.entries.any(
      (entry) => (values[entry.key] ?? entry.value) != entry.value,
    );
  }

  Future<CifsMigrationInfo> migrationInfo({String? mountText}) async {
    if (await isConfigured()) {
      return const CifsMigrationInfo(available: false, values: {});
    }
    final text = mountText ?? await _readRemoteText(cifsMountPath);
    final values = _parseEmbeddedConfig(text);
    return CifsMigrationInfo(
      available: _hasCustomEmbeddedConfig(values),
      values: values,
    );
  }

  static String _escapeIniValue(String value) => value.replaceAll('"', r'\"');

  static String _buildMigrationIni(Map<String, String> embedded) {
    final values = <String, String>{..._configDefaults, ...embedded};
    return values.entries
            .map((entry) => '${entry.key}="${_escapeIniValue(entry.value)}"')
            .join('\n') +
        '\n';
  }

  Future<bool> migrateEmbeddedConfiguration() async {
    final info = await migrationInfo();
    if (!info.available) return false;

    String? localPath;
    const remoteTempPath = '$cifsConfigPath.mister_companion_tmp';
    try {
      final tempDir = await Directory.systemTemp.createTemp('mc_cifs_migration_');
      final file = File('${tempDir.path}/cifs_mount.ini');
      localPath = file.path;
      await file.writeAsString(_buildMigrationIni(info.values));
      await connectionService.runCommand('mkdir -p /media/fat/Scripts');
      final upload = await connectionService.uploadFile(
        localPath: localPath,
        remotePath: remoteTempPath,
      );
      if (!upload.success) {
        throw Exception('Could not upload migrated cifs_mount.ini: ${upload.message}');
      }
      final move = await connectionService.runCommand(
        "mv -f '$remoteTempPath' '$cifsConfigPath'",
      );
      if (!move.success) {
        throw Exception('Could not activate migrated cifs_mount.ini: ${move.message}');
      }
      return true;
    } finally {
      await connectionService.runCommand("rm -f '$remoteTempPath'");
      if (localPath != null) {
        try {
          final file = File(localPath);
          if (await file.exists()) await file.delete();
          if (await file.parent.exists()) await file.parent.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? mountPath;
    String? umountPath;

    try {
      onLogLine('Downloading cifs_mount.sh...');
      mountPath = await scriptsService.downloadFileToTemp(
        url: cifsMountUrl,
        filename: 'cifs_mount.sh',
      );

      onLogLine('Downloading cifs_umount.sh...');
      umountPath = await scriptsService.downloadFileToTemp(
        url: cifsUmountUrl,
        filename: 'cifs_umount.sh',
      );

      onLogLine('Uploading cifs_mount.sh...');
      final uploadMount = await connectionService.uploadFile(
        localPath: mountPath,
        remotePath: cifsMountPath,
      );
      if (!uploadMount.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload cifs_mount.sh: ${uploadMount.message}',
        );
      }

      onLogLine('Uploading cifs_umount.sh...');
      final uploadUmount = await connectionService.uploadFile(
        localPath: umountPath,
        remotePath: cifsUmountPath,
      );
      if (!uploadUmount.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload cifs_umount.sh: ${uploadUmount.message}',
        );
      }

      onLogLine('Setting executable permissions...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x $cifsMountPath $cifsUmountPath',
      );
      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permissions on CIFS scripts: ${chmodResult.message}',
        );
      }

      onLogLine('cifs_mount installed successfully.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install cifs_mount: $e',
      );
    } finally {
      for (final path in [mountPath, umountPath]) {
        if (path != null) {
          try {
            final file = File(path);
            if (await file.exists()) {
              await file.delete();
            }
            final dir = file.parent;
            if (await dir.exists()) {
              await dir.delete(recursive: true);
            }
          } catch (_) {}
        }
      }
    }
  }

  Future<StreamedCommandResult> mount(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Running cifs_mount.sh...');
    return connectionService.runCommandStream(
      command: cifsMountPath,
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
  }

  Future<StreamedCommandResult> unmount(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Running cifs_umount.sh...');
    return connectionService.runCommandStream(
      command: cifsUmountPath,
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
  }

  Future<StreamedCommandResult> removeConfig(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing cifs_mount.ini...');
    final result = await connectionService.runCommand(
      'rm -f $cifsConfigPath',
    );

    if (!result.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to remove cifs_mount.ini: ${result.message}',
      );
    }

    onLogLine('cifs_mount.ini removed.');

    return const StreamedCommandResult(
      success: true,
      output: '',
      error: '',
    );
  }

  Future<StreamedCommandResult> uninstall(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing cifs_mount scripts...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/cifs_mount.sh /media/fat/Scripts/cifs_umount.sh /media/fat/Scripts/cifs_common.sh',
    );

    if (!result.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to remove cifs_mount scripts: ${result.message}',
      );
    }

    onLogLine('cifs_mount scripts removed.');

    return const StreamedCommandResult(
      success: true,
      output: '',
      error: '',
    );
  }
}

class CifsInstalledState {
  final String mountText;
  final String umountText;
  final String mountVersion;
  final String umountVersion;

  const CifsInstalledState({
    required this.mountText,
    required this.umountText,
    required this.mountVersion,
    required this.umountVersion,
  });
}

class CifsMigrationInfo {
  final bool available;
  final Map<String, String> values;

  const CifsMigrationInfo({
    required this.available,
    required this.values,
  });
}
