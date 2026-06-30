import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class CifsMountActions {
  static const String cifsMountUrl =
      'https://raw.githubusercontent.com/MiSTer-devel/Scripts_MiSTer/master/cifs_mount.sh';
  static const String cifsUmountUrl =
      'https://raw.githubusercontent.com/MiSTer-devel/Scripts_MiSTer/master/cifs_umount.sh';
  static const String cifsCommonUrl =
      'https://raw.githubusercontent.com/MiSTer-devel/Scripts_MiSTer/master/cifs_common.sh';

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

  Future<bool> isUmountInstalled() async {
    final result = await connectionService.runCommand(
      'test -f /media/fat/Scripts/cifs_umount.sh && echo installed || echo missing',
    );
    return result.success && result.message.trim() == 'installed';
  }

  Future<bool> installedMountNeedsCommon() async {
    final result = await connectionService.runCommand(
      "grep -F 'cifs_common.sh' /media/fat/Scripts/cifs_mount.sh >/dev/null 2>&1 && echo yes || echo no",
    );
    return result.success && result.message.trim() == 'yes';
  }

  Future<bool> isCommonInstalled() async {
    final result = await connectionService.runCommand(
      'test -f /media/fat/Scripts/cifs_common.sh && echo installed || echo missing',
    );
    return result.success && result.message.trim() == 'installed';
  }

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? mountPath;
    String? umountPath;
    String? commonPath;

    try {
      onLogLine('Downloading cifs_mount.sh...');
      mountPath = await scriptsService.downloadFileToTemp(
        url: cifsMountUrl,
        filename: 'cifs_mount.sh',
      );

      final mountText = await File(mountPath).readAsString();
      final needsCommon = mountText.contains('cifs_common.sh');

      onLogLine('Downloading cifs_umount.sh...');
      umountPath = await scriptsService.downloadFileToTemp(
        url: cifsUmountUrl,
        filename: 'cifs_umount.sh',
      );

      if (needsCommon) {
        onLogLine('Downloading cifs_common.sh...');
        commonPath = await scriptsService.downloadFileToTemp(
          url: cifsCommonUrl,
          filename: 'cifs_common.sh',
        );
      }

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

      if (needsCommon && commonPath != null) {
        onLogLine('Uploading cifs_common.sh...');
        final uploadCommon = await connectionService.uploadFile(
          localPath: commonPath,
          remotePath: '/media/fat/Scripts/cifs_common.sh',
        );
        if (!uploadCommon.success) {
          return StreamedCommandResult(
            success: false,
            output: '',
            error: 'Failed to upload cifs_common.sh: ${uploadCommon.message}',
          );
        }
      }

      onLogLine('Setting executable permissions...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/cifs_mount.sh /media/fat/Scripts/cifs_umount.sh /media/fat/Scripts/cifs_common.sh 2>/dev/null || true',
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
      for (final path in [mountPath, umountPath, commonPath]) {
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
