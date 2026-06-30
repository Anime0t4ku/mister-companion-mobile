import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class DavBrowserActions {
  static const String davBrowserUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/main/Scripts/dav_browser.sh';
  static const String configDir = '/media/fat/Scripts/.config/dav_browser';
  static const String rclonePath = '$configDir/rclone';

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

  Future<bool> _remoteCommandSuccess(String command) async {
    final result = await connectionService.runCommand(
      '$command >/dev/null 2>&1 && echo OK || echo FAIL',
    );
    return result.success && result.message.contains('OK');
  }

  Future<StreamedCommandResult> _installRcloneOnMister(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Installing dav_browser rclone binary on MiSTer...');
    const command = r'''set -eu
BASE_DIR="/media/fat/Scripts/.config/dav_browser"
RCLONE_BIN="$BASE_DIR/rclone"
RCLONE_ZIP="/tmp/dav_browser_rclone.zip"
RCLONE_EXTRACT_DIR="/tmp/dav_browser_rclone_extract"
RCLONE_URL="https://downloads.rclone.org/rclone-current-linux-arm.zip"
DOWNLOAD_LOG="/tmp/dav_browser_rclone_download.log"
UNZIP_LOG="/tmp/dav_browser_rclone_unzip.log"
mkdir -p "$BASE_DIR"
rm -f "$RCLONE_ZIP" "$DOWNLOAD_LOG" "$UNZIP_LOG"
rm -rf "$RCLONE_EXTRACT_DIR"
mkdir -p "$RCLONE_EXTRACT_DIR"
DOWNLOAD_OK=0
if command -v curl >/dev/null 2>&1; then
    curl -L --fail "$RCLONE_URL" -o "$RCLONE_ZIP" >"$DOWNLOAD_LOG" 2>&1 && DOWNLOAD_OK=1 || true
    if [ "$DOWNLOAD_OK" -ne 1 ]; then
        curl -k -L --fail "$RCLONE_URL" -o "$RCLONE_ZIP" >"$DOWNLOAD_LOG" 2>&1 && DOWNLOAD_OK=1 || true
    fi
fi
if [ "$DOWNLOAD_OK" -ne 1 ] && command -v wget >/dev/null 2>&1; then
    wget -O "$RCLONE_ZIP" "$RCLONE_URL" >"$DOWNLOAD_LOG" 2>&1 && DOWNLOAD_OK=1 || true
    if [ "$DOWNLOAD_OK" -ne 1 ]; then
        wget --no-check-certificate -O "$RCLONE_ZIP" "$RCLONE_URL" >"$DOWNLOAD_LOG" 2>&1 && DOWNLOAD_OK=1 || true
    fi
fi
if [ "$DOWNLOAD_OK" -ne 1 ] || [ ! -s "$RCLONE_ZIP" ]; then
    echo "Failed to download dav_browser rclone."
    tail -n 8 "$DOWNLOAD_LOG" 2>/dev/null || true
    exit 10
fi
if command -v unzip >/dev/null 2>&1; then
    unzip -o "$RCLONE_ZIP" -d "$RCLONE_EXTRACT_DIR" >"$UNZIP_LOG" 2>&1
elif command -v busybox >/dev/null 2>&1; then
    busybox unzip -o "$RCLONE_ZIP" -d "$RCLONE_EXTRACT_DIR" >"$UNZIP_LOG" 2>&1
else
    echo "No unzip tool found on MiSTer."
    exit 11
fi
BIN_PATH="$(find "$RCLONE_EXTRACT_DIR" -type f -name rclone 2>/dev/null | head -n1)"
if [ -z "$BIN_PATH" ] || [ ! -f "$BIN_PATH" ]; then
    echo "Failed to extract dav_browser rclone."
    tail -n 8 "$UNZIP_LOG" 2>/dev/null || true
    exit 12
fi
cp "$BIN_PATH" "$RCLONE_BIN"
chmod +x "$RCLONE_BIN"
"$RCLONE_BIN" version >/dev/null 2>&1
rm -f "$RCLONE_ZIP" "$DOWNLOAD_LOG" "$UNZIP_LOG"
rm -rf "$RCLONE_EXTRACT_DIR"
''';

    final result = await connectionService.runCommand(command);
    if (!result.success || !await _remoteCommandSuccess('$rclonePath version')) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: result.message.isNotEmpty
            ? result.message
            : 'dav_browser rclone could not be installed on MiSTer.',
      );
    }

    onLogLine('dav_browser rclone installed successfully.');
    return const StreamedCommandResult(success: true, output: '', error: '');
  }

  Future<StreamedCommandResult> _ensureBootstrap(
    void Function(String line) onLogLine,
  ) async {
    final mkdirResult = await connectionService.runCommand(
      'mkdir -p /media/fat/Scripts $configDir',
    );
    if (!mkdirResult.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to prepare dav_browser folders: ${mkdirResult.message}',
      );
    }

    if (await _remoteCommandSuccess('$rclonePath version')) {
      onLogLine('Existing dav_browser rclone binary is valid, keeping it.');
      return const StreamedCommandResult(success: true, output: '', error: '');
    }

    return _installRcloneOnMister(onLogLine);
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

      final bootstrapResult = await _ensureBootstrap(onLogLine);
      if (!bootstrapResult.success) {
        return bootstrapResult;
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
