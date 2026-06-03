import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class AutoTimeActions {
  static const String autoTimeUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/main/Scripts/auto_time.sh';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const AutoTimeActions({
    required this.connectionService,
    required this.scriptsService,
  });

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? scriptPath;

    try {
      onLogLine('Downloading auto_time.sh...');
      scriptPath = await scriptsService.downloadFileToTemp(
        url: autoTimeUrl,
        filename: 'auto_time.sh',
      );

      onLogLine('Uploading auto_time.sh...');
      final uploadResult = await connectionService.uploadFile(
        localPath: scriptPath,
        remotePath: '/media/fat/Scripts/auto_time.sh',
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload auto_time.sh: ${uploadResult.message}',
        );
      }

      onLogLine('Setting executable permission...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/auto_time.sh',
      );

      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permission on auto_time.sh: ${chmodResult.message}',
        );
      }

      onLogLine('auto_time installed successfully.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install auto_time: $e',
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

  Future<StreamedCommandResult> uninstall(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing auto_time.sh...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/auto_time.sh',
    );

    if (!result.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to remove auto_time.sh: ${result.message}',
      );
    }

    onLogLine('auto_time removed.');

    return const StreamedCommandResult(
      success: true,
      output: '',
      error: '',
    );
  }
}