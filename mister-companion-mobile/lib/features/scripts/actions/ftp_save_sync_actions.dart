import 'dart:io';

import '../../../services/connection_service.dart';
import '../../../services/scripts_service.dart';

class FtpSaveSyncActions {
  static const String ftpSaveSyncScriptUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/refs/heads/main/Scripts/ftp_save_sync.sh';
  static const String configDir = '/media/fat/Scripts/.config/ftp_save_sync';
  static const String rclonePath = '$configDir/rclone';
  static const String logPath = '$configDir/ftp_save_sync.log';
  static const String statePath = '$configDir/ftp_save_sync_state.db';
  static const String daemonPath = '$configDir/ftp_save_sync_daemon.sh';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;

  const FtpSaveSyncActions({
    required this.connectionService,
    required this.scriptsService,
  });

  static const String _daemonScript = r'''#!/bin/sh

APP_NAME="ftp_save_sync"
BASE_DIR="/media/fat/Scripts/.config/$APP_NAME"
CONFIG_FILE="$BASE_DIR/ftp_save_sync.ini"
LOG_FILE="$BASE_DIR/ftp_save_sync.log"
STATE_FILE="$BASE_DIR/ftp_save_sync_state.db"
PID_FILE="/tmp/ftp_save_sync.pid"
RCLONE_BIN="$BASE_DIR/rclone"
RCLONE_CONFIG_TMP="/tmp/ftp_save_sync_rclone.conf.$$"
CORENAME_FILE="/tmp/CORENAME"
SYNC_ERROR_LOG="/tmp/ftp_save_sync_sync_error.log.$$"

PROTOCOL="sftp"
HOST=""
PORT="22"
USERNAME=""
PASSWORD=""
REMOTE_BASE="/mister-sync"
DEVICE_NAME="mister_1"
SYNC_SAVES="true"
SYNC_SAVESTATES="false"
SYNC_INTERVAL="15"
SKIP_HOST_KEY_CHECK="true"
SKIP_TLS_VERIFY="false"
MIN_AGE_SECONDS="5"
CURRENT_CORE_NAME=""
LAST_RUN_STATE=""

trim() {
    echo "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//'
}

bool_is_true() {
    case "$1" in
        true|TRUE|1|yes|YES) return 0 ;;
        *) return 1 ;;
    esac
}

log() {
    mkdir -p "$BASE_DIR"
    [ -f "$LOG_FILE" ] || : > "$LOG_FILE"
    echo "[$(date '+%Y-%m-%d %H:%M:%S')] $1" >> "$LOG_FILE"
}

file_mtime() {
    stat -c %Y "$1" 2>/dev/null
}

file_age_is_old_enough() {
    f="$1"
    mtime="$(file_mtime "$f")"
    [ -n "$mtime" ] || return 1
    now="$(date +%s)"
    age=$((now - mtime))
    [ "$age" -ge "$MIN_AGE_SECONDS" ]
}

load_config() {
    [ -f "$CONFIG_FILE" ] || return 1

    PROTOCOL="$(trim "$(sed -n 's/^PROTOCOL=//p' "$CONFIG_FILE" | head -n1)")"
    HOST="$(trim "$(sed -n 's/^HOST=//p' "$CONFIG_FILE" | head -n1)")"
    PORT="$(trim "$(sed -n 's/^PORT=//p' "$CONFIG_FILE" | head -n1)")"
    USERNAME="$(trim "$(sed -n 's/^USERNAME=//p' "$CONFIG_FILE" | head -n1)")"
    PASSWORD="$(trim "$(sed -n 's/^PASSWORD=//p' "$CONFIG_FILE" | head -n1)")"
    REMOTE_BASE="$(trim "$(sed -n 's/^REMOTE_BASE=//p' "$CONFIG_FILE" | head -n1)")"
    DEVICE_NAME="$(trim "$(sed -n 's/^DEVICE_NAME=//p' "$CONFIG_FILE" | head -n1)")"
    SYNC_SAVES="$(trim "$(sed -n 's/^SYNC_SAVES=//p' "$CONFIG_FILE" | head -n1)")"
    SYNC_SAVESTATES="$(trim "$(sed -n 's/^SYNC_SAVESTATES=//p' "$CONFIG_FILE" | head -n1)")"
    SYNC_INTERVAL="$(trim "$(sed -n 's/^SYNC_INTERVAL=//p' "$CONFIG_FILE" | head -n1)")"
    SKIP_HOST_KEY_CHECK="$(trim "$(sed -n 's/^SKIP_HOST_KEY_CHECK=//p' "$CONFIG_FILE" | head -n1)")"
    SKIP_TLS_VERIFY="$(trim "$(sed -n 's/^SKIP_TLS_VERIFY=//p' "$CONFIG_FILE" | head -n1)")"
    MIN_AGE_SECONDS="$(trim "$(sed -n 's/^MIN_AGE_SECONDS=//p' "$CONFIG_FILE" | head -n1)")"

    [ -z "$PROTOCOL" ] && PROTOCOL="sftp"
    [ -z "$PORT" ] && PORT="22"
    [ -z "$REMOTE_BASE" ] && REMOTE_BASE="/mister-sync"
    [ -z "$DEVICE_NAME" ] && DEVICE_NAME="mister_1"
    [ -z "$SYNC_SAVES" ] && SYNC_SAVES="true"
    [ -z "$SYNC_SAVESTATES" ] && SYNC_SAVESTATES="false"
    [ -z "$SYNC_INTERVAL" ] && SYNC_INTERVAL="15"
    [ -z "$SKIP_HOST_KEY_CHECK" ] && SKIP_HOST_KEY_CHECK="true"
    [ -z "$SKIP_TLS_VERIFY" ] && SKIP_TLS_VERIFY="false"
    [ -z "$MIN_AGE_SECONDS" ] && MIN_AGE_SECONDS="5"

    return 0
}

cleanup() {
    if [ -f "$PID_FILE" ]; then
        run_pid="$(cat "$PID_FILE" 2>/dev/null)"
        if [ "$run_pid" = "$$" ]; then
            rm -f "$PID_FILE"
        fi
    fi
    rm -f "$SYNC_ERROR_LOG" "$RCLONE_CONFIG_TMP"
}

cleanup_and_exit() {
    cleanup
    exit 0
}

build_rclone_config() {
    obscured_pass="$($RCLONE_BIN obscure "$PASSWORD" 2>/dev/null)"
    [ -n "$obscured_pass" ] || return 1

    {
        echo "[remote]"
        echo "type = $PROTOCOL"
        echo "host = $HOST"
        echo "user = $USERNAME"
        echo "pass = $obscured_pass"
        echo "port = $PORT"

        case "$PROTOCOL" in
            sftp)
                echo "shell_type = unix"
                if bool_is_true "$SKIP_HOST_KEY_CHECK"; then
                    echo "skip_host_key_check = true"
                fi
                ;;
            ftp)
                echo "disable_mlsd = true"
                if bool_is_true "$SKIP_TLS_VERIFY"; then
                    echo "no_check_certificate = true"
                fi
                ;;
        esac
    } > "$RCLONE_CONFIG_TMP"

    return 0
}

test_connection() {
    "$RCLONE_BIN" --config "$RCLONE_CONFIG_TMP" lsf "remote:$REMOTE_BASE" >/dev/null 2>&1
}

is_sync_allowed() {
    CURRENT_CORE_NAME=""

    if [ ! -f "$CORENAME_FILE" ]; then
        return 0
    fi

    CURRENT_CORE_NAME="$(tr -d '\\r\\n' < "$CORENAME_FILE" 2>/dev/null)"

    case "$CURRENT_CORE_NAME" in
        ""|MENU)
            return 0
            ;;
        *)
            return 1
            ;;
    esac
}

manifest_get_mtime() {
    manifest_file="$1"
    rel_path="$2"
    awk -F'|' -v p="$rel_path" '$1==p {print $2; exit}' "$manifest_file" 2>/dev/null
}

manifest_upsert() {
    manifest_file="$1"
    rel_path="$2"
    mtime="$3"
    device="$4"
    tmp_file="${manifest_file}.tmp.$$"

    [ -f "$manifest_file" ] || : > "$manifest_file"

    awk -F'|' -v p="$rel_path" -v m="$mtime" -v d="$device" '
        BEGIN { found=0 }
        $1==p { print p "|" m "|" d; found=1; next }
        { print }
        END { if (!found) print p "|" m "|" d }
    ' "$manifest_file" > "$tmp_file" && mv "$tmp_file" "$manifest_file"
}

build_local_manifest() {
    local_dir="$1"
    out_file="$2"

    : > "$out_file"

    [ -d "$local_dir" ] || return 0

    find "$local_dir" -type f | while IFS= read -r file_path; do
        rel_path="${file_path#$local_dir/}"
        mtime="$(file_mtime "$file_path")"
        [ -n "$mtime" ] || continue
        printf '%s|%s|%s\\n' "$rel_path" "$mtime" "$DEVICE_NAME"
    done | sort > "$out_file"
}

download_remote_manifest() {
    remote_manifest_path="$1"
    local_manifest_path="$2"

    : > "$local_manifest_path"

    "$RCLONE_BIN" --config "$RCLONE_CONFIG_TMP" copyto \
        "remote:$remote_manifest_path" "$local_manifest_path" >/dev/null 2>"$SYNC_ERROR_LOG"

    if [ $? -ne 0 ]; then
        : > "$local_manifest_path"
    fi
}

upload_manifest() {
    local_manifest_path="$1"
    remote_manifest_path="$2"

    "$RCLONE_BIN" --config "$RCLONE_CONFIG_TMP" copyto \
        "$local_manifest_path" "remote:$remote_manifest_path" >/dev/null 2>"$SYNC_ERROR_LOG"
}

sync_folder_sftp() {
    local_dir="$1"
    remote_sub="$2"
    remote_path="remote:${REMOTE_BASE}/${remote_sub}"

    [ -d "$local_dir" ] || return 0

    : > "$SYNC_ERROR_LOG"

    "$RCLONE_BIN" --config "$RCLONE_CONFIG_TMP" copy \
        "$local_dir" "$remote_path" \
        --update \
        --create-empty-src-dirs \
        --min-age "${MIN_AGE_SECONDS}s" \
        --log-file "$LOG_FILE" \
        --log-level NOTICE >/dev/null 2>"$SYNC_ERROR_LOG"

    if [ $? -ne 0 ]; then
        err_msg="$(tail -n 5 "$SYNC_ERROR_LOG" 2>/dev/null)"
        [ -z "$err_msg" ] && err_msg="Unknown upload error"
        log "Upload sync warning for $remote_sub: $err_msg"
    fi

    : > "$SYNC_ERROR_LOG"

    "$RCLONE_BIN" --config "$RCLONE_CONFIG_TMP" copy \
        "$remote_path" "$local_dir" \
        --update \
        --create-empty-src-dirs \
        --min-age "${MIN_AGE_SECONDS}s" \
        --log-file "$LOG_FILE" \
        --log-level NOTICE >/dev/null 2>"$SYNC_ERROR_LOG"

    if [ $? -ne 0 ]; then
        err_msg="$(tail -n 5 "$SYNC_ERROR_LOG" 2>/dev/null)"
        [ -z "$err_msg" ] && err_msg="Unknown download error"
        log "Download sync warning for $remote_sub: $err_msg"
    fi
}

sync_folder_ftp_manifest() {
    local_dir="$1"
    remote_sub="$2"
    remote_base_path="${REMOTE_BASE}/${remote_sub}"
    remote_manifest_path="${remote_base_path}/.ftp_save_sync_manifest.tsv"
    safe_name="$(echo "$remote_sub" | tr '/ ' '__')"
    remote_manifest_tmp="/tmp/ftp_save_sync_${safe_name}_remote_manifest.tsv.$$"
    local_manifest_tmp="/tmp/ftp_save_sync_${safe_name}_local_manifest.tsv.$$"
    final_manifest_tmp="/tmp/ftp_save_sync_${safe_name}_final_manifest.tsv.$$"

    [ -d "$local_dir" ] || return 0

    download_remote_manifest "$remote_manifest_path" "$remote_manifest_tmp"
    build_local_manifest "$local_dir" "$local_manifest_tmp"

    while IFS='|' read -r rel_path local_mtime local_device; do
        [ -n "$rel_path" ] || continue

        local_file="${local_dir}/${rel_path}"
        [ -f "$local_file" ] || continue
        file_age_is_old_enough "$local_file" || continue

        remote_mtime="$(manifest_get_mtime "$remote_manifest_tmp" "$rel_path")"

        if [ -z "$remote_mtime" ] || [ "$local_mtime" -gt "$remote_mtime" ]; then
            : > "$SYNC_ERROR_LOG"
            "$RCLONE_BIN" --config "$RCLONE_CONFIG_TMP" copyto \
                "$local_file" "remote:${remote_base_path}/${rel_path}" >/dev/null 2>"$SYNC_ERROR_LOG"

            if [ $? -eq 0 ]; then
                manifest_upsert "$remote_manifest_tmp" "$rel_path" "$local_mtime" "$DEVICE_NAME"
            else
                err_msg="$(tail -n 5 "$SYNC_ERROR_LOG" 2>/dev/null)"
                [ -z "$err_msg" ] && err_msg="Unknown upload error"
                log "Upload sync warning for $remote_sub/$rel_path: $err_msg"
            fi
        fi
    done < "$local_manifest_tmp"

    while IFS='|' read -r rel_path remote_mtime remote_device; do
        [ -n "$rel_path" ] || continue

        local_file="${local_dir}/${rel_path}"
        local_mtime=""
        if [ -f "$local_file" ]; then
            local_mtime="$(file_mtime "$local_file")"
        fi

        if [ ! -f "$local_file" ] || [ "$remote_mtime" -gt "$local_mtime" ]; then
            mkdir -p "$(dirname "$local_file")"
            : > "$SYNC_ERROR_LOG"

            "$RCLONE_BIN" --config "$RCLONE_CONFIG_TMP" copyto \
                "remote:${remote_base_path}/${rel_path}" "$local_file" >/dev/null 2>"$SYNC_ERROR_LOG"

            if [ $? -ne 0 ]; then
                err_msg="$(tail -n 5 "$SYNC_ERROR_LOG" 2>/dev/null)"
                [ -z "$err_msg" ] && err_msg="Unknown download error"
                log "Download sync warning for $remote_sub/$rel_path: $err_msg"
            fi
        fi
    done < "$remote_manifest_tmp"

    build_local_manifest "$local_dir" "$final_manifest_tmp"
    : > "$SYNC_ERROR_LOG"
    upload_manifest "$final_manifest_tmp" "$remote_manifest_path"

    if [ $? -ne 0 ]; then
        err_msg="$(tail -n 5 "$SYNC_ERROR_LOG" 2>/dev/null)"
        [ -z "$err_msg" ] && err_msg="Unknown manifest upload error"
        log "Manifest sync warning for $remote_sub: $err_msg"
    fi

    rm -f "$remote_manifest_tmp" "$local_manifest_tmp" "$final_manifest_tmp"
}

sync_folder() {
    local_dir="$1"
    remote_sub="$2"

    if [ "$PROTOCOL" = "ftp" ]; then
        sync_folder_ftp_manifest "$local_dir" "$remote_sub"
    else
        sync_folder_sftp "$local_dir" "$remote_sub"
    fi
}

run_sync_pass() {
    if ! load_config; then
        log "Config missing during sync pass."
        return 1
    fi

    if ! build_rclone_config; then
        log "Failed to rebuild rclone config for sync pass."
        return 1
    fi

    if bool_is_true "$SYNC_SAVES"; then
        sync_folder "/media/fat/saves" "saves"
    fi

    if bool_is_true "$SYNC_SAVESTATES"; then
        sync_folder "/media/fat/savestates" "savestates"
    fi
}

main() {
    one_shot="false"
    if [ "$1" = "--sync-once" ]; then
        one_shot="true"
    fi

    mkdir -p "$BASE_DIR"
    [ -f "$LOG_FILE" ] || : > "$LOG_FILE"
    [ -f "$STATE_FILE" ] || : > "$STATE_FILE"

    if [ "$one_shot" != "true" ]; then
        if [ -f "$PID_FILE" ]; then
            old_pid="$(cat "$PID_FILE" 2>/dev/null)"
            if [ -n "$old_pid" ] && kill -0 "$old_pid" 2>/dev/null; then
                exit 0
            fi
            rm -f "$PID_FILE"
        fi

        echo $$ > "$PID_FILE"
    fi

    trap 'cleanup_and_exit' INT TERM EXIT

    if ! load_config; then
        log "Config missing, daemon exiting."
        exit 1
    fi

    if [ ! -x "$RCLONE_BIN" ]; then
        log "rclone missing, daemon exiting."
        exit 1
    fi

    if ! "$RCLONE_BIN" version >/dev/null 2>&1; then
        log "rclone exists but is not executable on this MiSTer, daemon exiting."
        exit 1
    fi

    if ! build_rclone_config; then
        log "Failed to build rclone config, daemon exiting."
        exit 1
    fi

    if ! test_connection; then
        log "Initial connection test failed, daemon will keep retrying."
    fi

    if [ "$one_shot" = "true" ]; then
        if test_connection && is_sync_allowed; then
            run_sync_pass
        else
            log "Manual sync skipped, connection unavailable or sync not allowed."
        fi
        rm -f "$RCLONE_CONFIG_TMP" "$SYNC_ERROR_LOG"
        exit 0
    fi

    log "Service started for device: $DEVICE_NAME"

    while true; do
        if is_sync_allowed; then
            if test_connection; then
                if [ "$LAST_RUN_STATE" != "allowed" ]; then
                    log "Sync resumed."
                    LAST_RUN_STATE="allowed"
                fi
                run_sync_pass
            else
                if [ "$LAST_RUN_STATE" != "waiting_for_connection" ]; then
                    log "Connection unavailable, waiting to retry."
                    LAST_RUN_STATE="waiting_for_connection"
                fi
            fi
        else
            if [ "$LAST_RUN_STATE" != "paused:$CURRENT_CORE_NAME" ]; then
                log "Sync paused, active core detected: $CURRENT_CORE_NAME"
                LAST_RUN_STATE="paused:$CURRENT_CORE_NAME"
            fi
        fi

        sleep "$SYNC_INTERVAL"
    done
}

main "$@"
''';

  Future<bool> _remoteCommandSuccess(String command) async {
    final result = await connectionService.runCommand(
      '$command >/dev/null 2>&1 && echo OK || echo FAIL',
    );
    return result.success && result.message.contains('OK');
  }

  Future<StreamedCommandResult> _installRcloneOnMister(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Installing ftp_save_sync rclone binary on MiSTer...');
    const command = r'''set -eu
BASE_DIR="/media/fat/Scripts/.config/ftp_save_sync"
RCLONE_BIN="$BASE_DIR/rclone"
RCLONE_ZIP="/tmp/ftp_save_sync_rclone.zip"
RCLONE_EXTRACT_DIR="/tmp/ftp_save_sync_rclone_extract"
RCLONE_URL="https://downloads.rclone.org/rclone-current-linux-arm.zip"
DOWNLOAD_LOG="/tmp/ftp_save_sync_rclone_download.log"
UNZIP_LOG="/tmp/ftp_save_sync_rclone_unzip.log"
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
    echo "Failed to download ftp_save_sync rclone."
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
    echo "Failed to extract ftp_save_sync rclone."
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
            : 'ftp_save_sync rclone could not be installed on MiSTer.',
      );
    }

    onLogLine('ftp_save_sync rclone installed successfully.');
    return const StreamedCommandResult(success: true, output: '', error: '');
  }

  Future<StreamedCommandResult> _ensureBootstrap(
    void Function(String line) onLogLine,
  ) async {
    final prepareResult = await connectionService.runCommand(
      'mkdir -p /media/fat/Scripts $configDir; '
      'test -f $logPath || : > $logPath; '
      'test -f $statePath || : > $statePath',
    );
    if (!prepareResult.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to prepare ftp_save_sync folders: ${prepareResult.message}',
      );
    }

    if (await _remoteCommandSuccess('$rclonePath version')) {
      onLogLine('Existing ftp_save_sync rclone binary is valid, keeping it.');
    } else {
      final rcloneResult = await _installRcloneOnMister(onLogLine);
      if (!rcloneResult.success) {
        return rcloneResult;
      }
    }

    onLogLine('Writing ftp_save_sync daemon script...');
    final daemonUpload = await connectionService.uploadText(
      text: _daemonScript,
      remotePath: daemonPath,
    );
    if (!daemonUpload.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to write ftp_save_sync daemon: ${daemonUpload.message}',
      );
    }

    final chmodResult = await connectionService.runCommand('chmod +x $daemonPath');
    if (!chmodResult.success || !await _remoteCommandSuccess('test -x $daemonPath')) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'ftp_save_sync daemon script could not be prepared on MiSTer.',
      );
    }

    onLogLine('ftp_save_sync bootstrap complete.');
    return const StreamedCommandResult(success: true, output: '', error: '');
  }

  Future<bool> isConfigured() async {
    final result = await connectionService.runCommand(
      'test -f /media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync.ini && echo configured || echo missing',
    );

    return result.success && result.message.trim() == 'configured';
  }

  Future<bool> isServiceEnabled() async {
    final result = await connectionService.runCommand(
      "grep 'ftp_save_sync_daemon.sh' /media/fat/linux/user-startup.sh 2>/dev/null && echo enabled || echo disabled",
    );

    return result.success && result.message.trim().endsWith('enabled');
  }

  Future<StreamedCommandResult> install(
    void Function(String line) onLogLine,
  ) async {
    String? scriptPath;

    try {
      onLogLine('Downloading ftp_save_sync.sh...');
      scriptPath = await scriptsService.downloadFileToTemp(
        url: ftpSaveSyncScriptUrl,
        filename: 'ftp_save_sync.sh',
      );

      onLogLine('Uploading ftp_save_sync.sh...');
      final uploadResult = await connectionService.uploadFile(
        localPath: scriptPath,
        remotePath: '/media/fat/Scripts/ftp_save_sync.sh',
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to upload ftp_save_sync.sh: ${uploadResult.message}',
        );
      }

      onLogLine('Setting executable permission...');
      final chmodResult = await connectionService.runCommand(
        'chmod +x /media/fat/Scripts/ftp_save_sync.sh',
      );

      if (!chmodResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to set executable permission on ftp_save_sync.sh: ${chmodResult.message}',
        );
      }

      final bootstrapResult = await _ensureBootstrap(onLogLine);
      if (!bootstrapResult.success) {
        return bootstrapResult;
      }

      onLogLine('ftp_save_sync installed successfully.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install ftp_save_sync: $e',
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

  Future<StreamedCommandResult> enableService(
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Checking user-startup.sh...');
      final readResult = await connectionService.runCommand(
        'cat /media/fat/linux/user-startup.sh 2>/dev/null',
      );

      final existing = readResult.success ? readResult.message : '';

      const block = '''
# ftp_save_sync START
(
    sleep 15
    /media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync_daemon.sh >/dev/null 2>&1
) &
# ftp_save_sync END
''';

      if (existing.contains('# ftp_save_sync START') ||
          existing.contains('ftp_save_sync_daemon.sh')) {
        onLogLine('ftp_save_sync startup entry already exists.');
        return const StreamedCommandResult(
          success: true,
          output: '',
          error: '',
        );
      }

      if (existing.trim().isEmpty) {
        onLogLine('Creating user-startup.sh...');
        final createResult = await connectionService.uploadText(
          text: '#!/bin/sh\n\n$block',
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
        onLogLine('Appending ftp_save_sync startup entry...');
        final appendResult = await connectionService.runCommand(
          r'''cat >> /media/fat/linux/user-startup.sh <<'EOF'

# ftp_save_sync START
(
    sleep 15
    /media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync_daemon.sh >/dev/null 2>&1
) &
# ftp_save_sync END
EOF''',
        );

        if (!appendResult.success) {
          return StreamedCommandResult(
            success: false,
            output: '',
            error:
                'Failed to append ftp_save_sync startup entry: ${appendResult.message}',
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

      onLogLine('ftp_save_sync service enabled.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to enable ftp_save_sync service: $e',
      );
    }
  }

  Future<StreamedCommandResult> disableService(
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Removing ftp_save_sync startup entry...');
      final result = await connectionService.runCommand(
        r"""python - <<'PY'
from pathlib import Path
path = Path('/media/fat/linux/user-startup.sh')
if not path.exists():
    print('missing')
    raise SystemExit(0)

text = path.read_text()
start = '# ftp_save_sync START'
end = '# ftp_save_sync END'

while start in text and end in text:
    s = text.find(start)
    e = text.find(end, s)
    if e == -1:
        break
    e += len(end)
    while e < len(text) and text[e] in '\r\n':
        e += 1
    text = text[:s].rstrip() + '\n\n' + text[e:].lstrip()

text = text.strip() + '\n'
path.write_text(text)
print('ok')
PY""",
      );

      if (!result.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to remove ftp_save_sync startup entry: ${result.message}',
        );
      }

      onLogLine('ftp_save_sync service disabled.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to disable ftp_save_sync service: $e',
      );
    }
  }

  Future<StreamedCommandResult> removeConfig(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing ftp_save_sync configuration...');
    final result = await connectionService.runCommand(
      'rm -f /media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync.ini',
    );

    if (!result.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error:
            'Failed to remove ftp_save_sync configuration: ${result.message}',
      );
    }

    onLogLine('ftp_save_sync configuration removed.');

    return const StreamedCommandResult(
      success: true,
      output: '',
      error: '',
    );
  }

  Future<StreamedCommandResult> uninstall(
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Disabling ftp_save_sync startup service...');
      final disableResult = await disableService(onLogLine);
      if (!disableResult.success) {
        return disableResult;
      }

      onLogLine('Removing ftp_save_sync files...');
      final result = await connectionService.runCommand(
        'rm -f /media/fat/Scripts/ftp_save_sync.sh && rm -rf /media/fat/Scripts/.config/ftp_save_sync',
      );

      if (!result.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Failed to uninstall ftp_save_sync: ${result.message}',
        );
      }

      onLogLine('ftp_save_sync removed.');

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to uninstall ftp_save_sync: $e',
      );
    }
  }
}