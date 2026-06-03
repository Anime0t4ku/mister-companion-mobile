import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class DavBrowserActions {
  static const String davBrowserUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/main/Scripts/dav_browser.sh';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const DavBrowserActions({
    required this.connectionService,
    required this.scriptsService,
  });

  Future<bool> isConfigured() async {
    final result = await connectionService.runCommand(
      'test -f /media/fat/Scripts/.config/dav_browser/dav_browser.ini && echo configured || echo missing',
    );

    return result.success && result.message.trim() == 'configured';
  }

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? scriptPath;

    try {
      onLogLine('Downloading dav_browser.sh...');
      scriptPath = await scriptsService.downloadFileToTemp(
        url: davBrowserUrl,
        filename: 'dav_browser.sh',
      );

      onLogLine('Uploading dav_browser.sh...');
      final uploadResult = await connectionService.uploadFile(
        localPath: scriptPath,
        remotePath: '/media/fat/Scripts/dav_browser.sh',
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload dav_browser.sh: ${uploadResult.message}',
        );
      }

      onLogLine('Setting executable permission...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/dav_browser.sh',
      );

      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permission on dav_browser.sh: ${chmodResult.message}',
        );
      }

      onLogLine('dav_browser installed successfully.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install dav_browser: $e',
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

  Future<StreamedCommandResult> removeConfig(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing dav_browser configuration...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/.config/dav_browser/dav_browser.ini',
    );

    if (!result.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error:
            'Failed to remove dav_browser configuration: ${result.message}',
      );
    }

    onLogLine('dav_browser configuration removed.');

    return const StreamedCommandResult(
      success: true,
      output: '',
      error: '',
    );
  }

  Future<StreamedCommandResult> uninstall(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing dav_browser script and config...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/dav_browser.sh && rm -rf /media/fat/Scripts/.config/dav_browser',
    );

    if (!result.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to remove dav_browser: ${result.message}',
      );
    }

    onLogLine('dav_browser removed.');

    return const StreamedCommandResult(
      success: true,
      output: '',
      error: '',
    );
  }
}