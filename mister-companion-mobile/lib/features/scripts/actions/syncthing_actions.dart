import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class SyncthingActions {
  static const String syncthingScriptUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/main/Scripts/syncthing.sh';
  static const String syncthingVersion = 'v2.0.16';
  static const String syncthingArchiveName =
      'syncthing-linux-arm-$syncthingVersion.tar.gz';
  static const String syncthingDownloadUrl =
      'https://github.com/syncthing/syncthing/releases/download/$syncthingVersion/$syncthingArchiveName';

  static const String baseDir = '/media/fat/Scripts/.config/syncthing';
  static const String binDir = '$baseDir/bin';
  static const String homeDir = '$baseDir/home';
  static const String tmpDir = '$baseDir/tmp';
  static const String servicePath = '$baseDir/syncthing_service.sh';
  static const String logPath = '$baseDir/syncthing.log';
  static const String pidPath = '$baseDir/syncthing.pid';
  static const String installLogPath = '$baseDir/install.log';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const SyncthingActions({
    required this.connectionService,
    required this.scriptsService,
  });

  Future<bool> isStartOnBootEnabled() async {
    final result = await connectionService.runCommand(
      "grep -F '$servicePath' /media/fat/linux/user-startup.sh 2>/dev/null && echo enabled || echo disabled",
    );
    return result.success && result.message.trim().endsWith('enabled');
  }

  Future<bool> isRunning() async {
    final result = await connectionService.runCommand(r'''if [ -f /media/fat/Scripts/.config/syncthing/syncthing.pid ]; then
  pid="$(cat /media/fat/Scripts/.config/syncthing/syncthing.pid 2>/dev/null)"
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    echo running
    exit 0
  fi
fi
pgrep -f /media/fat/Scripts/.config/syncthing/bin/syncthing >/dev/null 2>&1 && echo running || echo stopped
''');
    return result.success && result.message.trim() == 'running';
  }

  static const String _serviceScript = r'''#!/bin/sh

BASE="/media/fat/Scripts/.config/syncthing"
BIN="/media/fat/Scripts/.config/syncthing/bin/syncthing"
HOME_DIR="/media/fat/Scripts/.config/syncthing/home"
LOG_FILE="/media/fat/Scripts/.config/syncthing/syncthing.log"
PID_FILE="/media/fat/Scripts/.config/syncthing/syncthing.pid"
GUI_ADDRESS="0.0.0.0:8384"

mkdir -p "$BASE" "$HOME_DIR"

is_running() {
    if [ -f "$PID_FILE" ]; then
        PID="$(cat "$PID_FILE" 2>/dev/null)"
        if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
            return 0
        fi
    fi

    ps | grep "$BIN" | grep -v grep >/dev/null 2>&1
}

stop_existing() {
    if [ -f "$PID_FILE" ]; then
        PID="$(cat "$PID_FILE" 2>/dev/null)"
        if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
            kill "$PID" 2>/dev/null || true
            rm -f "$PID_FILE"
            sleep 1
        fi
    fi

    PIDS="$(ps | grep "$BIN" | grep -v grep | cut -d ' ' -f 1)"
    for PID in $PIDS; do
        if [ "$PID" != "$$" ]; then
            kill "$PID" 2>/dev/null || true
        fi
    done
}

case "$1" in
    start)
        if [ ! -x "$BIN" ]; then
            echo "Syncthing binary missing or not executable: $BIN" >> "$LOG_FILE"
            exit 1
        fi

        if is_running; then
            echo "Syncthing is already running."
            exit 0
        fi

        nohup "$BIN" serve \
            --home "$HOME_DIR" \
            --no-browser \
            --gui-address "$GUI_ADDRESS" \
            > "$LOG_FILE" 2>&1 &

        echo $! > "$PID_FILE"
        echo "Syncthing started."
        ;;
    stop)
        stop_existing
        echo "Syncthing stopped."
        ;;
    restart)
        stop_existing
        "$0" start
        ;;
    status)
        if is_running; then
            echo "Syncthing is running."
            exit 0
        fi
        echo "Syncthing is not running."
        exit 1
        ;;
    *)
        echo "Usage: $0 {start|stop|restart|status}"
        exit 1
        ;;
esac
''';

  Future<StreamedCommandResult> _installBinaryOnMister(
    void Function(String line) onLogLine,
  ) async {
    var installer = r'''set -u

BASE="__BASE__"
BIN_DIR="__BIN_DIR__"
HOME_DIR="__HOME_DIR__"
TMP_DIR="__TMP_DIR__"
LOG_FILE="__LOG__"
INSTALL_LOG="__INSTALL_LOG__"
PID_FILE="__PID__"
VERSION="__VERSION__"
ARCHIVE="__ARCHIVE__"
DOWNLOAD_URL="__URL__"
EXTRACTED_DIR="$TMP_DIR/syncthing-linux-arm-$VERSION"
BIN="$BIN_DIR/syncthing"
SUCCESS_MARKER="MC_SYNCTHING_INSTALL_OK"

log_line() {
    echo "[$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null)] $1" >> "$INSTALL_LOG"
}

fail() {
    log_line "ERROR: $1"
    echo "ERROR: $1"
    echo "Installer log: $INSTALL_LOG"
    exit 1
}

has_cmd() {
    command -v "$1" >/dev/null 2>&1
}

download_file() {
    URL="$1"
    OUT="$2"
    rm -f "$OUT"
    if has_cmd curl; then
        curl -k -L --fail --connect-timeout 20 --max-time 300 -A "MiSTer-Syncthing-Installer" -o "$OUT" "$URL" >> "$INSTALL_LOG" 2>&1
        if [ $? -eq 0 ] && [ -s "$OUT" ] && gzip -t "$OUT" >/dev/null 2>&1; then
            return 0
        fi
    fi
    if has_cmd wget; then
        wget --no-check-certificate --timeout=20 --tries=3 -O "$OUT" "$URL" >> "$INSTALL_LOG" 2>&1
        if [ $? -eq 0 ] && [ -s "$OUT" ] && gzip -t "$OUT" >/dev/null 2>&1; then
            return 0
        fi
    fi
    rm -f "$OUT"
    return 1
}

extract_archive() {
    ARCHIVE_PATH="$1"
    DEST_DIR="$2"
    tar --no-same-owner --no-same-permissions -xzf "$ARCHIVE_PATH" -C "$DEST_DIR" >> "$INSTALL_LOG" 2>&1
    RESULT=$?
    if [ $RESULT -eq 0 ]; then
        return 0
    fi
    gzip -dc "$ARCHIVE_PATH" | tar --no-same-owner --no-same-permissions -xf - -C "$DEST_DIR" >> "$INSTALL_LOG" 2>&1
    return $?
}

find_real_binary() {
    REAL_BIN="$EXTRACTED_DIR/syncthing"
    if [ -x "$REAL_BIN" ]; then
        echo "$REAL_BIN"
        return 0
    fi
    if [ -f "$REAL_BIN" ]; then
        chmod +x "$REAL_BIN"
        echo "$REAL_BIN"
        return 0
    fi
    FOUND="$(find "$TMP_DIR" -type f -name syncthing 2>/dev/null | head -n 1)"
    if [ -n "$FOUND" ]; then
        chmod +x "$FOUND" 2>/dev/null || true
        echo "$FOUND"
        return 0
    fi
    return 1
}

is_running() {
    if [ -f "$PID_FILE" ]; then
        PID="$(cat "$PID_FILE" 2>/dev/null)"
        if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
            return 0
        fi
    fi
    ps | grep "$BIN" | grep -v grep >/dev/null 2>&1
}

stop_existing_syncthing() {
    if [ -f "$PID_FILE" ]; then
        PID="$(cat "$PID_FILE" 2>/dev/null)"
        if [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null; then
            kill "$PID" 2>/dev/null || true
            rm -f "$PID_FILE"
            sleep 1
        fi
    fi
    PIDS="$(ps | grep "$BIN" | grep -v grep | cut -d ' ' -f 1)"
    for PID in $PIDS; do
        if [ "$PID" != "$$" ]; then
            kill "$PID" 2>/dev/null || true
        fi
    done
}

mkdir -p "$BASE" "$BIN_DIR" "$HOME_DIR" "$TMP_DIR"
{
    echo "Syncthing for MiSTer Installer Log"
    echo "=================================="
    echo "Started: $(date 2>/dev/null)"
    echo "Version: $VERSION"
    echo "URL: $DOWNLOAD_URL"
} > "$INSTALL_LOG"
: > "$LOG_FILE"

if ! has_cmd tar; then fail "tar was not found on this MiSTer installation."; fi
if ! has_cmd gzip; then fail "gzip was not found on this MiSTer installation."; fi
if ! has_cmd curl && ! has_cmd wget; then fail "Neither curl nor wget was found, cannot download Syncthing."; fi

rm -rf "$TMP_DIR"
mkdir -p "$TMP_DIR" "$BIN_DIR" "$HOME_DIR"
ARCHIVE_PATH="$TMP_DIR/$ARCHIVE"

echo "Step 1/4: Downloading Syncthing $VERSION..."
if ! download_file "$DOWNLOAD_URL" "$ARCHIVE_PATH"; then fail "Download failed or the archive was invalid."; fi

echo "Step 2/4: Validating archive..."
if ! gzip -t "$ARCHIVE_PATH" >/dev/null 2>&1; then fail "Downloaded file is not a valid gzip archive."; fi

echo "Step 3/4: Extracting Syncthing..."
if ! extract_archive "$ARCHIVE_PATH" "$TMP_DIR"; then fail "Extraction failed."; fi

FOUND_BIN="$(find_real_binary)"
if [ -z "$FOUND_BIN" ]; then fail "Could not find the real Syncthing binary after extraction."; fi
log_line "Found real binary: $FOUND_BIN"

echo "Step 4/4: Installing Syncthing binary..."
if is_running; then
    log_line "Existing Syncthing process is running. Stopping before install."
    stop_existing_syncthing >> "$INSTALL_LOG" 2>&1
    sleep 1
else
    log_line "No existing Syncthing process detected."
fi

cp "$FOUND_BIN" "$BIN" >> "$INSTALL_LOG" 2>&1 || fail "Failed to copy Syncthing binary."
chmod +x "$BIN"

VERSION_TEXT="$($BIN --version 2>>"$INSTALL_LOG" | head -n 1)"
if [ -z "$VERSION_TEXT" ]; then
    VERSION_TEXT="$($BIN version 2>>"$INSTALL_LOG" | head -n 1)"
fi
if [ -z "$VERSION_TEXT" ]; then fail "Syncthing binary was copied, but the version check failed."; fi

log_line "Installed binary version: $VERSION_TEXT"
echo "$VERSION_TEXT"
echo "$SUCCESS_MARKER"
''';

    installer = installer
        .replaceAll('__BASE__', baseDir)
        .replaceAll('__BIN_DIR__', binDir)
        .replaceAll('__HOME_DIR__', homeDir)
        .replaceAll('__TMP_DIR__', tmpDir)
        .replaceAll('__LOG__', logPath)
        .replaceAll('__INSTALL_LOG__', installLogPath)
        .replaceAll('__PID__', pidPath)
        .replaceAll('__VERSION__', syncthingVersion)
        .replaceAll('__ARCHIVE__', syncthingArchiveName)
        .replaceAll('__URL__', syncthingDownloadUrl);

    final remoteInstaller = '/tmp/mc_syncthing_install.sh';
    final uploadResult = await connectionService.uploadText(
      text: installer,
      remotePath: remoteInstaller,
    );
    if (!uploadResult.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to upload Syncthing installer: ${uploadResult.message}',
      );
    }

    await connectionService.runCommand('chmod +x $remoteInstaller');

    final result = await connectionService.runCommandStream(
      command: 'sh $remoteInstaller; result=\$?; rm -f $remoteInstaller; exit \$result',
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );

    if (!result.success || !result.output.contains('MC_SYNCTHING_INSTALL_OK')) {
      final tail = await connectionService.runCommand(
        'tail -n 80 $installLogPath 2>/dev/null || true',
      );
      return StreamedCommandResult(
        success: false,
        output: result.output,
        error: tail.message.isNotEmpty
            ? 'Syncthing install did not complete.\n${tail.message}'
            : (result.error.isNotEmpty
                ? result.error
                : 'Syncthing install did not complete.'),
      );
    }

    return result;
  }

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? scriptPath;

    try {
      onLogLine('Preparing Syncthing folders...');
      final mkdirResult = await connectionService.runCommand(
        'mkdir -p /media/fat/Scripts $baseDir $binDir $homeDir $tmpDir',
      );
      if (!mkdirResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to create Syncthing folders: ${mkdirResult.message}',
        );
      }

      onLogLine('Downloading syncthing.sh...');
      scriptPath = await scriptsService.downloadFileToTemp(
        url: syncthingScriptUrl,
        filename: 'syncthing.sh',
      );

      onLogLine('Uploading syncthing.sh...');
      final scriptUpload = await connectionService.uploadFile(
        localPath: scriptPath,
        remotePath: '/media/fat/Scripts/syncthing.sh',
      );
      if (!scriptUpload.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload syncthing.sh: ${scriptUpload.message}',
        );
      }

      onLogLine('Writing Syncthing service script...');
      final serviceUpload = await connectionService.uploadText(
        text: _serviceScript,
        remotePath: servicePath,
      );
      if (!serviceUpload.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload Syncthing service script: ${serviceUpload.message}',
        );
      }

      final chmodScripts = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/syncthing.sh $servicePath',
      );
      if (!chmodScripts.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to set Syncthing script permissions: ${chmodScripts.message}',
        );
      }

      final binaryResult = await _installBinaryOnMister(onLogLine);
      if (!binaryResult.success) {
        return binaryResult;
      }

      onLogLine('Syncthing installed successfully.');
      return const StreamedCommandResult(success: true, output: '', error: '');
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install Syncthing: $e',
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

  Future<StreamedCommandResult> enableStartOnBoot(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Enabling Syncthing start on boot...');
    final command = '''mkdir -p /media/fat/linux
if [ ! -f /media/fat/linux/user-startup.sh ]; then
  printf '#!/bin/sh\n' > /media/fat/linux/user-startup.sh
fi
grep -F '$servicePath' /media/fat/linux/user-startup.sh >/dev/null 2>&1 || {
  printf '\n# Start Syncthing\n$servicePath start &\n' >> /media/fat/linux/user-startup.sh
}
chmod +x /media/fat/linux/user-startup.sh
''';
    final result = await connectionService.runCommand(command);
    return StreamedCommandResult(
      success: result.success,
      output: '',
      error: result.success ? '' : result.message,
    );
  }

  Future<StreamedCommandResult> disableStartOnBoot(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Disabling Syncthing start on boot...');
    final command = '''if [ -f /media/fat/linux/user-startup.sh ]; then
  sed -i '/# Start Syncthing/d;/\/media\/fat\/Scripts\/.config\/syncthing\/syncthing_service.sh start &/d' /media/fat/linux/user-startup.sh
fi
''';
    final result = await connectionService.runCommand(command);
    return StreamedCommandResult(
      success: result.success,
      output: '',
      error: result.success ? '' : result.message,
    );
  }

  Future<StreamedCommandResult> uninstall(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Stopping Syncthing...');
    await connectionService.runCommand(
      '$servicePath stop >/dev/null 2>&1 || true',
    );
    await disableStartOnBoot(onLogLine);

    onLogLine('Removing Syncthing files...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/syncthing.sh && rm -rf $baseDir',
    );

    return StreamedCommandResult(
      success: result.success,
      output: '',
      error: result.success ? '' : result.message,
    );
  }
}
