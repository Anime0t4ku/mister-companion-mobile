import 'dart:io';

import 'package:archive/archive.dart';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class SyncthingActions {
  static const String syncthingScriptUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/main/Scripts/syncthing.sh';
  static const String syncthingVersion = 'v2.0.16';
  static const String syncthingArchiveName =
      'syncthing-linux-arm-$syncthingVersion.tar.gz';
  static const String syncthingDownloadUrl =
      'https://github.com/syncthing/syncthing/releases/download/$syncthingVersion/$syncthingArchiveName';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const SyncthingActions({
    required this.connectionService,
    required this.scriptsService,
  });

  String _quote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  Future<bool> isStartOnBootEnabled() async {
    final result = await connectionService.runCommand(
      "grep -F '/media/fat/Scripts/.config/syncthing/syncthing_service.sh' /media/fat/linux/user-startup.sh 2>/dev/null && echo enabled || echo disabled",
    );
    return result.success && result.message.trim().endsWith('enabled');
  }

  Future<bool> isRunning() async {
    final result = await connectionService.runCommand(
      'pgrep -f /media/fat/Scripts/.config/syncthing/bin/syncthing >/dev/null 2>&1 && echo running || echo stopped',
    );
    return result.success && result.message.trim() == 'running';
  }

  Future<String> _extractBinary(String archivePath) async {
    final bytes = await File(archivePath).readAsBytes();
    final gz = GZipDecoder().decodeBytes(bytes);
    final archive = TarDecoder().decodeBytes(gz);

    for (final file in archive.files) {
      final name = file.name.replaceAll('\\', '/');
      if (name.endsWith('/syncthing') && file.isFile) {
        final tempDir = await Directory.systemTemp.createTemp(
          'mister_companion_syncthing_',
        );
        final outPath = '${tempDir.path}${Platform.pathSeparator}syncthing';
        final content = file.content;
        if (content is List<int>) {
          await File(outPath).writeAsBytes(content);
          return outPath;
        }
      }
    }

    throw Exception('Could not find Syncthing binary in archive.');
  }

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? scriptPath;
    String? archivePath;
    String? binaryPath;

    try {
      onLogLine('Preparing Syncthing folders...');
      final mkdirResult = await connectionService.runCommand(
        'mkdir -p /media/fat/Scripts /media/fat/Scripts/.config/syncthing/bin /media/fat/Scripts/.config/syncthing/home /media/fat/Scripts/.config/syncthing/tmp',
      );
      if (!mkdirResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to create Syncthing folders: ${mkdirResult.message}',
        );
      }

      onLogLine('Downloading syncthing.sh...');
      scriptPath = await scriptsService.downloadFileToTemp(
        url: syncthingScriptUrl,
        filename: 'syncthing.sh',
      );

      onLogLine('Uploading syncthing.sh...');
      final scriptUpload = await connectionService.uploadFile(
        localPath: scriptPath,
        remotePath: '/media/fat/Scripts/syncthing.sh',
      );
      if (!scriptUpload.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload syncthing.sh: ${scriptUpload.message}',
        );
      }

      onLogLine('Downloading Syncthing $syncthingVersion binary...');
      archivePath = await scriptsService.downloadFileToTemp(
        url: syncthingDownloadUrl,
        filename: syncthingArchiveName,
      );
      binaryPath = await _extractBinary(archivePath);

      onLogLine('Uploading Syncthing binary...');
      final binaryUpload = await connectionService.uploadFile(
        localPath: binaryPath,
        remotePath: '/media/fat/Scripts/.config/syncthing/bin/syncthing',
      );
      if (!binaryUpload.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload Syncthing binary: ${binaryUpload.message}',
        );
      }

      onLogLine('Writing Syncthing service script...');
      final serviceScript = '''#!/bin/sh
BASE="/media/fat/Scripts/.config/syncthing"
BIN="/media/fat/Scripts/.config/syncthing/bin/syncthing"
HOME_DIR="/media/fat/Scripts/.config/syncthing/home"
LOG="/media/fat/Scripts/.config/syncthing/syncthing.log"
PID="/media/fat/Scripts/.config/syncthing/syncthing.pid"
mkdir -p "\$BASE" "\$HOME_DIR"
case "\$1" in
  start)
    pgrep -f "\$BIN" >/dev/null 2>&1 && exit 0
    "\$BIN" --home "\$HOME_DIR" --gui-address="0.0.0.0:8384" >> "\$LOG" 2>&1 &
    echo \$! > "\$PID"
    ;;
  stop)
    pkill -f "\$BIN" 2>/dev/null || true
    rm -f "\$PID"
    ;;
  restart)
    "\$0" stop
    "\$0" start
    ;;
esac
''';
      final serviceUpload = await connectionService.uploadText(
        text: serviceScript,
        remotePath: '/media/fat/Scripts/.config/syncthing/syncthing_service.sh',
      );
      if (!serviceUpload.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload Syncthing service script: ${serviceUpload.message}',
        );
      }

      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/syncthing.sh /media/fat/Scripts/.config/syncthing/bin/syncthing /media/fat/Scripts/.config/syncthing/syncthing_service.sh',
      );
      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to set Syncthing permissions: ${chmodResult.message}',
        );
      }

      onLogLine('Syncthing installed successfully.');
      return const StreamedCommandResult(success: true, output: '', error: '');
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install Syncthing: $e',
      );
    } finally {
      for (final path in [scriptPath, archivePath, binaryPath]) {
        if (path == null) continue;
        try {
          final file = File(path);
          if (await file.exists()) await file.delete();
          final dir = file.parent;
          if (await dir.exists()) await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<StreamedCommandResult> enableStartOnBoot(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Enabling Syncthing start on boot...');
    final command = '''mkdir -p /media/fat/linux
if [ ! -f /media/fat/linux/user-startup.sh ]; then
  printf '#!/bin/sh\n' > /media/fat/linux/user-startup.sh
fi
grep -F '/media/fat/Scripts/.config/syncthing/syncthing_service.sh' /media/fat/linux/user-startup.sh >/dev/null 2>&1 || {
  printf '\n# Start Syncthing\n/media/fat/Scripts/.config/syncthing/syncthing_service.sh start &\n' >> /media/fat/linux/user-startup.sh
}
chmod +x /media/fat/linux/user-startup.sh
''';
    final result = await connectionService.runCommand(command);
    return StreamedCommandResult(
      success: result.success,
      output: '',
      error: result.success ? '' : result.message,
    );
  }

  Future<StreamedCommandResult> disableStartOnBoot(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Disabling Syncthing start on boot...');
    final command = '''if [ -f /media/fat/linux/user-startup.sh ]; then
  sed -i '/# Start Syncthing/d;/\/media\/fat\/Scripts\/.config\/syncthing\/syncthing_service.sh start &/d' /media/fat/linux/user-startup.sh
fi
''';
    final result = await connectionService.runCommand(command);
    return StreamedCommandResult(
      success: result.success,
      output: '',
      error: result.success ? '' : result.message,
    );
  }

  Future<StreamedCommandResult> uninstall(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Stopping Syncthing...');
    await connectionService.runCommand(
      '/media/fat/Scripts/.config/syncthing/syncthing_service.sh stop >/dev/null 2>&1 || true',
    );
    await disableStartOnBoot(onLogLine);

    onLogLine('Removing Syncthing files...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/syncthing.sh && rm -rf /media/fat/Scripts/.config/syncthing',
    );

    return StreamedCommandResult(
      success: result.success,
      output: '',
      error: result.success ? '' : result.message,
    );
  }
}
