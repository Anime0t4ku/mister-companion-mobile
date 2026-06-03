import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class FtpSaveSyncActions {
  static const String ftpSaveSyncScriptUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/refs/heads/main/Scripts/ftp_save_sync.sh';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const FtpSaveSyncActions({
    required this.connectionService,
    required this.scriptsService,
  });

  Future<bool> isConfigured() async {
    final result = await connectionService.runCommand(
      'test -f /media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync.ini && echo configured || echo missing',
    );

    return result.success && result.message.trim() == 'configured';
  }

  Future<bool> isServiceEnabled() async {
    final result = await connectionService.runCommand(
      "grep 'ftp_save_sync_daemon.sh' /media/fat/linux/user-startup.sh 2>/dev/null && echo enabled || echo disabled",
    );

    return result.success && result.message.trim().endsWith('enabled');
  }

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? scriptPath;

    try {
      onLogLine('Downloading ftp_save_sync.sh...');
      scriptPath = await scriptsService.downloadFileToTemp(
        url: ftpSaveSyncScriptUrl,
        filename: 'ftp_save_sync.sh',
      );

      onLogLine('Uploading ftp_save_sync.sh...');
      final uploadResult = await connectionService.uploadFile(
        localPath: scriptPath,
        remotePath: '/media/fat/Scripts/ftp_save_sync.sh',
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload ftp_save_sync.sh: ${uploadResult.message}',
        );
      }

      onLogLine('Setting executable permission...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/ftp_save_sync.sh',
      );

      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permission on ftp_save_sync.sh: ${chmodResult.message}',
        );
      }

      onLogLine('Bootstrapping ftp_save_sync support files...');
      final bootstrapResult = await connectionService.runCommand(
        '/media/fat/Scripts/ftp_save_sync.sh --bootstrap',
      );

      if (!bootstrapResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to bootstrap ftp_save_sync support files: ${bootstrapResult.message}',
        );
      }

      onLogLine('ftp_save_sync installed successfully.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install ftp_save_sync: $e',
      );
    } finally {
      if (scriptPath != null) {
        try {
          final file = File(scriptPath);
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

  Future<StreamedCommandResult> enableService(
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Checking user-startup.sh...');
      final readResult = await connectionService.runCommand(
        'cat /media/fat/linux/user-startup.sh 2>/dev/null',
      );

      final existing = readResult.success ? readResult.message : '';

      const block = '''
# ftp_save_sync START
(
    sleep 15
    /media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync_daemon.sh >/dev/null 2>&1
) &
# ftp_save_sync END
''';

      if (existing.contains('# ftp_save_sync START') ||
          existing.contains('ftp_save_sync_daemon.sh')) {
        onLogLine('ftp_save_sync startup entry already exists.');
        return const StreamedCommandResult(
          success: true,
          output: '',
          error: '',
        );
      }

      if (existing.trim().isEmpty) {
        onLogLine('Creating user-startup.sh...');
        final createResult = await connectionService.uploadText(
          text: '#!/bin/sh\n\n$block',
          remotePath: '/media/fat/linux/user-startup.sh',
        );

        if (!createResult.success) {
          return StreamedCommandResult(
            success: false,
            output: '',
            error:
                'Failed to create /media/fat/linux/user-startup.sh: ${createResult.message}',
          );
        }
      } else {
        onLogLine('Appending ftp_save_sync startup entry...');
        final appendResult = await connectionService.runCommand(
          r'''cat >> /media/fat/linux/user-startup.sh <<'EOF'

# ftp_save_sync START
(
    sleep 15
    /media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync_daemon.sh >/dev/null 2>&1
) &
# ftp_save_sync END
EOF''',
        );

        if (!appendResult.success) {
          return StreamedCommandResult(
            success: false,
            output: '',
            error:
                'Failed to append ftp_save_sync startup entry: ${appendResult.message}',
          );
        }
      }

      onLogLine('Setting executable permission on user-startup.sh...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/linux/user-startup.sh',
      );

      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permission on user-startup.sh: ${chmodResult.message}',
        );
      }

      onLogLine('ftp_save_sync service enabled.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to enable ftp_save_sync service: $e',
      );
    }
  }

  Future<StreamedCommandResult> disableService(
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Removing ftp_save_sync startup entry...');
      final result = await connectionService.runCommand(
        r"""python - <<'PY'
from pathlib import Path
path = Path('/media/fat/linux/user-startup.sh')
if not path.exists():
    print('missing')
    raise SystemExit(0)

text = path.read_text()
start = '# ftp_save_sync START'
end = '# ftp_save_sync END'

while start in text and end in text:
    s = text.find(start)
    e = text.find(end, s)
    if e == -1:
        break
    e += len(end)
    while e < len(text) and text[e] in '\r\n':
        e += 1
    text = text[:s].rstrip() + '\n\n' + text[e:].lstrip()

text = text.strip() + '\n'
path.write_text(text)
print('ok')
PY""",
      );

      if (!result.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to remove ftp_save_sync startup entry: ${result.message}',
        );
      }

      onLogLine('ftp_save_sync service disabled.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to disable ftp_save_sync service: $e',
      );
    }
  }

  Future<StreamedCommandResult> removeConfig(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing ftp_save_sync configuration...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync.ini',
    );

    if (!result.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error:
            'Failed to remove ftp_save_sync configuration: ${result.message}',
      );
    }

    onLogLine('ftp_save_sync configuration removed.');

    return const StreamedCommandResult(
      success: true,
      output: '',
      error: '',
    );
  }

  Future<StreamedCommandResult> uninstall(
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Disabling ftp_save_sync startup service...');
      final disableResult = await disableService(onLogLine);
      if (!disableResult.success) {
        return disableResult;
      }

      onLogLine('Removing ftp_save_sync files...');
      final result = await connectionService.runCommand(
        'rm -f /media/fat/Scripts/ftp_save_sync.sh && rm -rf /media/fat/Scripts/.config/ftp_save_sync',
      );

      if (!result.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to uninstall ftp_save_sync: ${result.message}',
        );
      }

      onLogLine('ftp_save_sync removed.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to uninstall ftp_save_sync: $e',
      );
    }
  }
}