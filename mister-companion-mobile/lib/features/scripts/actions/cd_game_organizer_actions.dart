import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class CdGameOrganizerActions {
  static const String cdGameOrganizerUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/main/Scripts/cd_game_organizer.sh';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const CdGameOrganizerActions({
    required this.connectionService,
    required this.scriptsService,
  });

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? localPath;

    try {
      onLogLine('Downloading cd_game_organizer...');
      localPath = await scriptsService.downloadFileToTemp(
        url: cdGameOrganizerUrl,
        filename: 'cd_game_organizer.sh',
      );

      onLogLine('Uploading cd_game_organizer...');
      final uploadResult = await connectionService.uploadFile(
        localPath: localPath,
        remotePath: '/media/fat/Scripts/cd_game_organizer.sh',
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload cd_game_organizer.sh: ${uploadResult.message}',
        );
      }

      onLogLine('Setting executable permission...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/cd_game_organizer.sh',
      );

      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permission on cd_game_organizer.sh: ${chmodResult.message}',
        );
      }

      onLogLine('cd_game_organizer installed successfully.');
      onLogLine('Run it from the MiSTer Scripts menu.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install cd_game_organizer: $e',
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

  Future<StreamedCommandResult> uninstall(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing cd_game_organizer...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/cd_game_organizer.sh',
    );

    if (!result.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to remove cd_game_organizer: ${result.message}',
      );
    }

    return const StreamedCommandResult(
      success: true,
      output: '',
      error: '',
    );
  }
}
