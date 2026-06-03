import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class UpdateAllActions {
  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const UpdateAllActions({
    required this.connectionService,
    required this.scriptsService,
  });

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? localPath;

    try {
      onLogLine('Looking up latest update_all release...');
      final downloadUrl = await scriptsService.fetchLatestUpdateAllScriptUrl();

      onLogLine('Found release asset.');
      onLogLine('Downloading update_all...');
      localPath = await scriptsService.downloadFileToTemp(
        url: downloadUrl,
        filename: 'update_all.sh',
      );

      onLogLine('Uploading update_all...');
      final uploadResult = await connectionService.uploadFile(
        localPath: localPath,
        remotePath: '/media/fat/Scripts/update_all.sh',
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload update_all.sh: ${uploadResult.message}',
        );
      }

      onLogLine('Setting executable permission...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/update_all.sh',
      );

      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permission on update_all.sh: ${chmodResult.message}',
        );
      }

      onLogLine('Preparing update_all configuration files...');
      try {
        await scriptsService.ensureUpdateAllBootstrap();
      } catch (e) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to prepare update_all bootstrap files: $e',
        );
      }

      onLogLine('update_all installed successfully.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install update_all: $e',
      );
    } finally {
      if (localPath != null) {
        try {
          final file = File(localPath);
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

  Future<StreamedCommandResult> run(
    void Function(String line) onLogLine,
  ) {
    return connectionService.runCommandStream(
      command: '/media/fat/Scripts/update_all.sh',
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
  }

  Future<void> ensureBootstrap() {
    return scriptsService.ensureUpdateAllBootstrap();
  }
}