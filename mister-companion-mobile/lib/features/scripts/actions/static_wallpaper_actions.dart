import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class StaticWallpaperActions {
  static const String staticWallpaperUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/main/Scripts/static_wallpaper.sh';

  final ConnectionService connectionService;
  final ScriptsService? scriptsService;

  const StaticWallpaperActions({
    required this.connectionService,
    this.scriptsService,
  });

  Future<bool> hasSavedSelection() async {
    final result = await connectionService.runCommand(
      'test -f /media/fat/Scripts/.config/static_wallpaper/selected_wallpaper.txt && echo saved || echo missing',
    );

    return result.success && result.message.trim() == 'saved';
  }

  Future<bool> hasActiveWallpaper() async {
    final result = await connectionService.runCommand(
      'test -f /media/fat/menu.jpg -o -f /media/fat/menu.png && echo active || echo missing',
    );

    return result.success && result.message.trim() == 'active';
  }

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    if (scriptsService == null) {
      return const StreamedCommandResult(
        success: false,
        output: '',
        error: 'ScriptsService is required for install.',
      );
    }

    String? scriptPath;

    try {
      onLogLine('Downloading static_wallpaper.sh...');
      scriptPath = await scriptsService!.downloadFileToTemp(
        url: staticWallpaperUrl,
        filename: 'static_wallpaper.sh',
      );

      onLogLine('Uploading static_wallpaper.sh...');
      final uploadResult = await connectionService.uploadFile(
        localPath: scriptPath,
        remotePath: '/media/fat/Scripts/static_wallpaper.sh',
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to upload static_wallpaper.sh: ${uploadResult.message}',
        );
      }

      onLogLine('Setting executable permission...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/static_wallpaper.sh',
      );

      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permission on static_wallpaper.sh: ${chmodResult.message}',
        );
      }

      onLogLine('Preparing static_wallpaper config folder...');
      final mkdirResult = await connectionService.runCommand(
        'mkdir -p /media/fat/Scripts/.config/static_wallpaper',
      );

      if (!mkdirResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to create static_wallpaper config folder: ${mkdirResult.message}',
        );
      }

      onLogLine('static_wallpaper installed successfully.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install static_wallpaper: $e',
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

  Future<StreamedCommandResult> applyWallpaper({
    required String remoteWallpaperPath,
    required void Function(String line) onLogLine,
  }) async {
    final lower = remoteWallpaperPath.toLowerCase();
    final isJpg = lower.endsWith('.jpg') || lower.endsWith('.jpeg');
    final isPng = lower.endsWith('.png');

    if (!isJpg && !isPng) {
      return const StreamedCommandResult(
        success: false,
        output: '',
        error: 'Unsupported wallpaper format.',
      );
    }

    try {
      onLogLine('Preparing static wallpaper config folder...');
      final mkdirResult = await connectionService.runCommand(
        'mkdir -p /media/fat/Scripts/.config/static_wallpaper',
      );

      if (!mkdirResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to create static_wallpaper config folder: ${mkdirResult.message}',
        );
      }

      if (isJpg) {
        onLogLine('Applying JPG wallpaper...');
        final copyResult = await connectionService.runCommand(
          "cp '${_shellSingleQuote(remoteWallpaperPath)}' /media/fat/menu.jpg && rm -f /media/fat/menu.png",
        );

        if (!copyResult.success) {
          return StreamedCommandResult(
            success: false,
            output: '',
            error: 'Failed to apply JPG wallpaper: ${copyResult.message}',
          );
        }
      } else {
        onLogLine('Applying PNG wallpaper...');
        final copyResult = await connectionService.runCommand(
          "cp '${_shellSingleQuote(remoteWallpaperPath)}' /media/fat/menu.png && rm -f /media/fat/menu.jpg",
        );

        if (!copyResult.success) {
          return StreamedCommandResult(
            success: false,
            output: '',
            error: 'Failed to apply PNG wallpaper: ${copyResult.message}',
          );
        }
      }

      onLogLine('Saving selected wallpaper...');
      final saveResult = await connectionService.runCommand(
        "printf '%s\n' '${_shellSingleQuote(remoteWallpaperPath)}' > /media/fat/Scripts/.config/static_wallpaper/selected_wallpaper.txt",
      );

      if (!saveResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to save selected wallpaper path: ${saveResult.message}',
        );
      }

      onLogLine('Reloading MiSTer menu...');
      final reloadResult = await connectionService.runCommand(
        'echo "load_core /media/fat/menu.rbf" > /dev/MiSTer_cmd',
      );

      if (!reloadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to reload MiSTer menu: ${reloadResult.message}',
        );
      }

      onLogLine('Static wallpaper applied successfully.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to apply static wallpaper: $e',
      );
    }
  }

  Future<StreamedCommandResult> removeWallpaper(
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Removing active wallpaper...');
      final removeResult = await connectionService.runCommand(
        'rm -f /media/fat/menu.jpg /media/fat/menu.png',
      );

      if (!removeResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to remove active wallpaper files: ${removeResult.message}',
        );
      }

      onLogLine('Reloading MiSTer menu...');
      final reloadResult = await connectionService.runCommand(
        'echo "load_core /media/fat/menu.rbf" > /dev/MiSTer_cmd',
      );

      if (!reloadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to reload MiSTer menu: ${reloadResult.message}',
        );
      }

      onLogLine('Static wallpaper removed.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to remove static wallpaper: $e',
      );
    }
  }

  Future<StreamedCommandResult> uninstall(
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Removing static_wallpaper script...');
      onLogLine('Removing static_wallpaper config...');
      onLogLine('Removing active wallpaper files...');

      final result = await connectionService.runCommand(
        'rm -f /media/fat/Scripts/static_wallpaper.sh /media/fat/menu.jpg /media/fat/menu.png && rm -rf /media/fat/Scripts/.config/static_wallpaper',
      );

      if (!result.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to uninstall static_wallpaper: ${result.message}',
        );
      }

      onLogLine('static_wallpaper removed.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to uninstall static_wallpaper: $e',
      );
    }
  }

  String _shellSingleQuote(String value) {
    return value.replaceAll("'", "'\"'\"'");
  }
}