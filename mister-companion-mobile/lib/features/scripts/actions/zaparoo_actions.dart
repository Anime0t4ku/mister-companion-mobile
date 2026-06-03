import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class ZaparooActions {
  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const ZaparooActions({
    required this.connectionService,
    required this.scriptsService,
  });

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? zipPath;
    String? scriptPath;

    try {
      onLogLine('Looking up latest Zaparoo release...');
      final downloadUrl = await scriptsService.fetchLatestZaparooZipUrl();

      onLogLine('Downloading Zaparoo MiSTer package...');
      zipPath = await scriptsService.downloadFileToTemp(
        url: downloadUrl,
        filename: 'zaparoo-mister_arm.zip',
      );

      onLogLine('Extracting zaparoo.sh...');
      scriptPath = await scriptsService.extractZaparooScriptFromZip(zipPath);

      onLogLine('Uploading zaparoo.sh...');
      final uploadResult = await connectionService.uploadFile(
        localPath: scriptPath,
        remotePath: '/media/fat/Scripts/zaparoo.sh',
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload zaparoo.sh: ${uploadResult.message}',
        );
      }

      onLogLine('Setting executable permission...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/zaparoo.sh',
      );

      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permission on zaparoo.sh: ${chmodResult.message}',
        );
      }

      onLogLine('Zaparoo installed successfully.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install Zaparoo: $e',
      );
    } finally {
      for (final path in [zipPath, scriptPath]) {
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

  Future<StreamedCommandResult> enableService(
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Checking user-startup.sh...');
      final readResult = await connectionService.runCommand(
        'cat /media/fat/linux/user-startup.sh 2>/dev/null',
      );

      final existing = readResult.success ? readResult.message : '';

      if (existing.contains('mrext/zaparoo')) {
        onLogLine('Zaparoo startup entry already exists.');
        return const StreamedCommandResult(
          success: true,
          output: '',
          error: '',
        );
      }

      if (existing.trim().isEmpty) {
        onLogLine('Creating user-startup.sh...');
        final createResult = await connectionService.uploadText(
          text: '#!/bin/sh\n\n${ScriptsService.zaparooStartupBlock}',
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
        onLogLine('Appending Zaparoo startup entry...');
        final appendResult = await connectionService.runCommand(
          r'printf "\n# mrext/zaparoo\n[[ -e /media/fat/Scripts/zaparoo.sh ]] && /media/fat/Scripts/zaparoo.sh -service $1\n" >> /media/fat/linux/user-startup.sh',
        );

        if (!appendResult.success) {
          return StreamedCommandResult(
            success: false,
            output: '',
            error:
                'Failed to append Zaparoo startup entry: ${appendResult.message}',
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

      onLogLine('Zaparoo service enabled.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to enable Zaparoo service: $e',
      );
    }
  }
}