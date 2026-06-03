import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class MigrateSdActions {
  static const String migrateSdUrl =
      'https://raw.githubusercontent.com/Natrox/MiSTer_Utils_Natrox/main/scripts/migrate_sd.sh';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const MigrateSdActions({
    required this.connectionService,
    required this.scriptsService,
  });

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? localPath;

    try {
      onLogLine('Downloading migrate_sd...');
      localPath = await scriptsService.downloadFileToTemp(
        url: migrateSdUrl,
        filename: 'migrate_sd.sh',
      );

      onLogLine('Uploading migrate_sd...');
      final uploadResult = await connectionService.uploadFile(
        localPath: localPath,
        remotePath: '/media/fat/Scripts/migrate_sd.sh',
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload migrate_sd.sh: ${uploadResult.message}',
        );
      }

      onLogLine('Setting executable permission...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/migrate_sd.sh',
      );

      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permission on migrate_sd.sh: ${chmodResult.message}',
        );
      }

      onLogLine('migrate_sd installed successfully.');
      onLogLine('Run it from the MiSTer Scripts menu.');
      onLogLine('Or run it from the ZapScripts tab.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install migrate_sd: $e',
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
}