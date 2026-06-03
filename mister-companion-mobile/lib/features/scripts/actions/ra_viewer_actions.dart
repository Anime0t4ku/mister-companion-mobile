import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class RaViewerConfig {
  final String username;
  final String apiKey;

  const RaViewerConfig({
    required this.username,
    required this.apiKey,
  });
}

class RaViewerActions {
  static const String raViewerScriptUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/main/Scripts/ra_viewer.sh';
  static const String defaultConfig = '''[retroachievements]
username=
api_key=
''';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const RaViewerActions({
    required this.connectionService,
    required this.scriptsService,
  });

  String _quote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  Future<bool> isConfigured() async {
    final config = await loadConfig();
    return config.username.trim().isNotEmpty &&
        config.apiKey.trim().isNotEmpty;
  }

  Future<String> _readRemoteText(String path) async {
    final result = await connectionService.runCommand(
      'if [ -f ${_quote(path)} ]; then cat ${_quote(path)}; fi',
    );
    return result.success ? result.message : '';
  }

  String _extractHelperPython(String scriptText) {
    final patterns = <RegExp>[
      RegExp(
        r'''cat\s*>\s*["']?\$HELPER["']?\s*<<\s*["']?([A-Za-z0-9_]+)["']?\n(.*?)\n\1''',
        dotAll: true,
      ),
      RegExp(
        r'''cat\s*>\s*["']?\$BASE/ra_viewer\.py["']?\s*<<\s*["']?([A-Za-z0-9_]+)["']?\n(.*?)\n\1''',
        dotAll: true,
      ),
    ];

    for (final pattern in patterns) {
      final match = pattern.firstMatch(scriptText);
      if (match != null) {
        return '${match.group(2)!.trimRight()}\n';
      }
    }

    throw Exception('Could not extract embedded ra_viewer.py from ra_viewer.sh.');
  }

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? scriptPath;

    try {
      onLogLine('Downloading ra_viewer.sh...');
      scriptPath = await scriptsService.downloadFileToTemp(
        url: raViewerScriptUrl,
        filename: 'ra_viewer.sh',
      );

      final scriptText = await File(scriptPath).readAsString();
      final helperPython = _extractHelperPython(scriptText);

      onLogLine('Preparing RA Viewer folders...');
      final mkdirResult = await connectionService.runCommand(
        'mkdir -p /media/fat/Scripts /media/fat/Scripts/.config/ra_viewer /media/fat/Scripts/.config/ra_viewer/python_lib /media/fat/Scripts/.config/ra_viewer/pip_bootstrap /media/fat/Scripts/.config/ra_viewer/lib /media/fat/Scripts/.config/ra_viewer/debs /media/fat/Scripts/.config/ra_viewer/tmp /media/fat/Scripts/.config/ra_viewer/fonts',
      );
      if (!mkdirResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to create RA Viewer folders: ${mkdirResult.message}',
        );
      }

      onLogLine('Uploading ra_viewer.sh...');
      final scriptUpload = await connectionService.uploadText(
        text: scriptText,
        remotePath: '/media/fat/Scripts/ra_viewer.sh',
      );
      if (!scriptUpload.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload ra_viewer.sh: ${scriptUpload.message}',
        );
      }

      onLogLine('Uploading ra_viewer.py helper...');
      final helperUpload = await connectionService.uploadText(
        text: helperPython,
        remotePath: '/media/fat/Scripts/.config/ra_viewer/ra_viewer.py',
      );
      if (!helperUpload.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload ra_viewer.py: ${helperUpload.message}',
        );
      }

      final configExists = await connectionService.runCommand(
        'test -f /media/fat/Scripts/.config/ra_viewer/config.ini && echo exists || echo missing',
      );
      if (!configExists.message.contains('exists')) {
        onLogLine('Creating default RA Viewer config...');
        final configUpload = await connectionService.uploadText(
          text: defaultConfig,
          remotePath: '/media/fat/Scripts/.config/ra_viewer/config.ini',
        );
        if (!configUpload.success) {
          return StreamedCommandResult(
            success: false,
            output: '',
            error: 'Failed to create RA Viewer config: ${configUpload.message}',
          );
        }
      }

      await connectionService.runCommand(
        'touch /media/fat/Scripts/.config/ra_viewer/ra_viewer.log',
      );

      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/ra_viewer.sh /media/fat/Scripts/.config/ra_viewer/ra_viewer.py',
      );
      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to set RA Viewer permissions: ${chmodResult.message}',
        );
      }

      onLogLine('RA Viewer installed successfully.');
      return const StreamedCommandResult(success: true, output: '', error: '');
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install RA Viewer: $e',
      );
    } finally {
      if (scriptPath != null) {
        try {
          final file = File(scriptPath);
          if (await file.exists()) await file.delete();
          final dir = file.parent;
          if (await dir.exists()) await dir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<RaViewerConfig> loadConfig() async {
    final text = await _readRemoteText('/media/fat/Scripts/.config/ra_viewer/config.ini');
    String username = '';
    String apiKey = '';

    for (final line in text.replaceAll('\r\n', '\n').split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#') || trimmed.startsWith(';')) {
        continue;
      }

      final separatorIndex = trimmed.indexOf('=');
      if (separatorIndex < 0) {
        continue;
      }

      final key = trimmed.substring(0, separatorIndex).trim().toLowerCase();
      final value = trimmed.substring(separatorIndex + 1).trim();

      if (key == 'username') {
        username = value;
      } else if (key == 'api_key' || key == 'apikey' || key == 'api key') {
        apiKey = value;
      }
    }

    return RaViewerConfig(username: username, apiKey: apiKey);
  }

  Future<void> saveConfig(RaViewerConfig config) async {
    final text = '''[retroachievements]
username=${config.username.trim()}
api_key=${config.apiKey.trim()}
''';
    final result = await connectionService.uploadText(
      text: text,
      remotePath: '/media/fat/Scripts/.config/ra_viewer/config.ini',
    );
    if (!result.success) {
      throw Exception(result.message);
    }
  }

  Future<StreamedCommandResult> uninstall(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing RA Viewer files...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/ra_viewer.sh && rm -rf /media/fat/Scripts/.config/ra_viewer',
    );

    return StreamedCommandResult(
      success: result.success,
      output: '',
      error: result.success ? '' : result.message,
    );
  }
}
