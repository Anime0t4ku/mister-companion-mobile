import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class CifsMountActions {
  static const String cifsMountUrl =
      'https://raw.githubusercontent.com/MiSTer-devel/Scripts_MiSTer/master/cifs_mount.sh';
  static const String cifsUmountUrl =
      'https://raw.githubusercontent.com/MiSTer-devel/Scripts_MiSTer/master/cifs_umount.sh';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const CifsMountActions({
    required this.connectionService,
    required this.scriptsService,
  });

  Future<bool> isConfigured() async {
    final result = await connectionService.runCommand(
      'test -f /media/fat/Scripts/cifs_mount.ini && echo configured || echo missing',
    );

    return result.success && result.message.trim() == 'configured';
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
        remotePath: '/media/fat/Scripts/cifs_mount.sh',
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
        remotePath: '/media/fat/Scripts/cifs_umount.sh',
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
        'chmod +x /media/fat/Scripts/cifs_mount.sh /media/fat/Scripts/cifs_umount.sh',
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
      command: '/media/fat/Scripts/cifs_mount.sh',
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
  }

  Future<StreamedCommandResult> unmount(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Running cifs_umount.sh...');
    return connectionService.runCommandStream(
      command: '/media/fat/Scripts/cifs_umount.sh',
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
  }

  Future<StreamedCommandResult> removeConfig(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing cifs_mount.ini...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/cifs_mount.ini',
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
      'rm -f /media/fat/Scripts/cifs_mount.sh /media/fat/Scripts/cifs_umount.sh',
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