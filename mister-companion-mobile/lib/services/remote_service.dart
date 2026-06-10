import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'connection_service.dart';

const int remoteDaemonPort = 9191;
const String remoteWsPath = '/remote/v1';
const String remoteScriptPath = '/media/fat/Scripts/companion_remote.sh';
const String remoteConfigDir = '/media/fat/Scripts/.config/companion_remote';
const String remoteDaemonPath =
    '/media/fat/Scripts/.config/companion_remote/companion_remote_daemon';
const String remoteStartupPath = '/media/fat/linux/user-startup.sh';
const String remoteScriptRawUrl =
    'https://raw.githubusercontent.com/Anime0t4ku/mister-companion/main/mister-companion/assets/companion_remote.sh';

String remoteWebSocketUrl(String host) {
  final cleanHost = host.trim();
  if (cleanHost.isEmpty) return '';
  return 'ws://$cleanHost:$remoteDaemonPort$remoteWsPath';
}


int compareVersionStrings(String a, String b) {
  final left = a.trim();
  final right = b.trim();

  if (left == right) return 0;
  if (left.isEmpty && right.isEmpty) return 0;
  if (left.isEmpty) return -1;
  if (right.isEmpty) return 1;

  final leftParts = left.split(RegExp(r'[^0-9]+'));
  final rightParts = right.split(RegExp(r'[^0-9]+'));
  final maxLength = leftParts.length > rightParts.length
      ? leftParts.length
      : rightParts.length;

  for (var i = 0; i < maxLength; i += 1) {
    final leftValue = i < leftParts.length
        ? int.tryParse(leftParts[i]) ?? 0
        : 0;
    final rightValue = i < rightParts.length
        ? int.tryParse(rightParts[i]) ?? 0
        : 0;

    if (leftValue < rightValue) return -1;
    if (leftValue > rightValue) return 1;
  }

  return left.compareTo(right);
}

String parseRemoteScriptVersion(String scriptText) {
  final patterns = <RegExp>[
    RegExp(r'''^\s*SCRIPT_VERSION\s*=\s*["']([^"']+)["']''', multiLine: true),
    RegExp(r'''^\s*COMPANION_REMOTE_VERSION\s*=\s*["']([^"']+)["']''', multiLine: true),
    RegExp(r'''^\s*REMOTE_VERSION\s*=\s*["']([^"']+)["']''', multiLine: true),
    RegExp(r'''^\s*VERSION\s*=\s*["']([^"']+)["']''', multiLine: true),
  ];

  for (final pattern in patterns) {
    final match = pattern.firstMatch(scriptText);
    if (match != null) {
      return (match.group(1) ?? '').trim();
    }
  }

  return '';
}

class RemoteScriptDownload {
  final String scriptText;
  final String version;

  const RemoteScriptDownload({
    required this.scriptText,
    required this.version,
  });
}

class RemoteDaemonStatus {
  final bool scriptExists;
  final bool configDirExists;
  final bool daemonExists;
  final bool processRunning;
  final bool portListening;
  final bool startupEnabled;
  final String version;
  final String latestVersion;
  final bool updateAvailable;
  final String rawOutput;
  final String error;

  const RemoteDaemonStatus({
    this.scriptExists = false,
    this.configDirExists = false,
    this.daemonExists = false,
    this.processRunning = false,
    this.portListening = false,
    this.startupEnabled = false,
    this.version = '',
    this.latestVersion = '',
    this.updateAvailable = false,
    this.rawOutput = '',
    this.error = '',
  });

  bool get installed => scriptExists && configDirExists && daemonExists;
  bool get running => processRunning || portListening;
  bool get needsUpdate => installed && updateAvailable;
  bool get ready => installed && !needsUpdate && running && portListening;

  RemoteDaemonStatus copyWith({
    String? latestVersion,
    bool? updateAvailable,
    String? error,
  }) {
    return RemoteDaemonStatus(
      scriptExists: scriptExists,
      configDirExists: configDirExists,
      daemonExists: daemonExists,
      processRunning: processRunning,
      portListening: portListening,
      startupEnabled: startupEnabled,
      version: version,
      latestVersion: latestVersion ?? this.latestVersion,
      updateAvailable: updateAvailable ?? this.updateAvailable,
      rawOutput: rawOutput,
      error: error ?? this.error,
    );
  }

  static bool _parseBool(String value) {
    final clean = value.trim().toLowerCase();
    return clean == '1' ||
        clean == 'true' ||
        clean == 'yes' ||
        clean == 'y' ||
        clean == 'on';
  }

  static String _value(Map<String, String> values, List<String> keys) {
    for (final key in keys) {
      final value = values[key.toLowerCase()];
      if (value != null) return value;
    }
    return '';
  }

  factory RemoteDaemonStatus.fromOutput(String output) {
    final values = <String, String>{};

    for (final line in output.split('\n')) {
      if (!line.contains('=')) continue;
      final index = line.indexOf('=');
      final key = line.substring(0, index).trim().toLowerCase();
      final value = line.substring(index + 1).trim();
      values[key] = value;
    }

    return RemoteDaemonStatus(
      scriptExists: _parseBool(
        _value(values, ['script_exists', 'script_installed']),
      ),
      configDirExists: _parseBool(
        _value(values, ['config_dir_exists', 'base_exists']),
      ),
      daemonExists: _parseBool(
        _value(values, ['daemon_exists', 'daemon_installed']),
      ),
      processRunning: _parseBool(
        _value(values, ['process_running', 'daemon_running']),
      ),
      portListening: _parseBool(_value(values, ['port_listening'])),
      startupEnabled: _parseBool(
        _value(values, ['startup_enabled', 'start_on_boot']),
      ),
      version: _value(values, ['version']),
      rawOutput: output,
    );
  }
}

class RemoteService {
  RemoteService({ConnectionService? connectionService})
      : _connectionService = connectionService ?? ConnectionService.instance;

  final ConnectionService _connectionService;

  String _quote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

  Future<RemoteDaemonStatus> getStatus() async {
    if (!_connectionService.isConnected) {
      return const RemoteDaemonStatus(error: 'Not connected');
    }

    final command = """
SCRIPT_PATH='$remoteScriptPath'
CONFIG_DIR='$remoteConfigDir'
DAEMON_PATH='$remoteDaemonPath'
STARTUP_PATH='$remoteStartupPath'
PORT='$remoteDaemonPort'

if [ -f "\$SCRIPT_PATH" ]; then
    STATUS_OUTPUT=\$(sh "\$SCRIPT_PATH" status --unattended 2>/dev/null)
    STATUS_RESULT=\$?

    if [ \$STATUS_RESULT -eq 0 ] && echo "\$STATUS_OUTPUT" | grep '=' >/dev/null 2>&1; then
        echo "\$STATUS_OUTPUT"
        if ! echo "\$STATUS_OUTPUT" | grep '^version=' >/dev/null 2>&1; then
            installed_version=\$(grep -E '^(SCRIPT_VERSION|COMPANION_REMOTE_VERSION|REMOTE_VERSION|VERSION)=' "\$SCRIPT_PATH" 2>/dev/null | head -n 1 | sed -E 's/^[^=]+=//' | tr -d '"'"'"' ')
            echo "version=\$installed_version"
        fi
        exit 0
    fi
fi

echo_bool() {
    if "\$@" >/dev/null 2>&1; then
        echo 1
    else
        echo 0
    fi
}

script_exists=\$(echo_bool test -f "\$SCRIPT_PATH")
config_dir_exists=\$(echo_bool test -d "\$CONFIG_DIR")
daemon_exists=\$(echo_bool test -f "\$DAEMON_PATH")

if command -v pgrep >/dev/null 2>&1; then
    process_running=\$(echo_bool pgrep -f "\$DAEMON_PATH")
else
    process_running=\$(ps 2>/dev/null | grep "\$DAEMON_PATH" | grep -v grep >/dev/null 2>&1 && echo 1 || echo 0)
fi

if command -v ss >/dev/null 2>&1; then
    port_listening=\$(ss -ltn 2>/dev/null | grep -E "[:.]\$PORT[[:space:]]" >/dev/null 2>&1 && echo 1 || echo 0)
elif command -v netstat >/dev/null 2>&1; then
    port_listening=\$(netstat -ltn 2>/dev/null | grep -E "[:.]\$PORT[[:space:]]" >/dev/null 2>&1 && echo 1 || echo 0)
else
    port_listening=0
fi

if [ -f "\$STARTUP_PATH" ]; then
    startup_enabled=\$(grep -F "# MiSTer Companion Remote BEGIN" "\$STARTUP_PATH" >/dev/null 2>&1 && echo 1 || echo 0)
else
    startup_enabled=0
fi

echo "script_exists=\$script_exists"
echo "config_dir_exists=\$config_dir_exists"
echo "daemon_exists=\$daemon_exists"
echo "process_running=\$process_running"
echo "port_listening=\$port_listening"
installed_version=""
if [ -f "\$SCRIPT_PATH" ]; then
    installed_version=\$(grep -E '^(SCRIPT_VERSION|COMPANION_REMOTE_VERSION|REMOTE_VERSION|VERSION)=' "\$SCRIPT_PATH" 2>/dev/null | head -n 1 | sed -E 's/^[^=]+=//' | tr -d '"'"'"' ')
fi

echo "startup_enabled=\$startup_enabled"
echo "version=\$installed_version"
""";

    try {
      final result = await _connectionService.runCommand(command);
      if (!result.success) {
        return RemoteDaemonStatus(error: result.message);
      }
      final status = RemoteDaemonStatus.fromOutput(result.message);

      if (!status.installed) {
        return status;
      }

      try {
        final latest = await fetchLatestScript();
        final installedVersion = status.version.trim();
        final latestVersion = latest.version.trim();
        final updateAvailable = latestVersion.isNotEmpty &&
            (installedVersion.isEmpty ||
                compareVersionStrings(installedVersion, latestVersion) < 0);

        return status.copyWith(
          latestVersion: latestVersion,
          updateAvailable: updateAvailable,
        );
      } catch (e) {
        return status.copyWith(
          error: status.error.isEmpty
              ? 'Could not check GitHub Companion Remote version: $e'
              : '${status.error}\nCould not check GitHub Companion Remote version: $e',
        );
      }
    } catch (e) {
      return RemoteDaemonStatus(error: e.toString());
    }
  }

  Future<RemoteScriptDownload> fetchLatestScript() async {
    final uri = Uri.parse(remoteScriptRawUrl);
    final response = await http.get(uri).timeout(const Duration(seconds: 20));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw StateError(
        'GitHub returned HTTP ${response.statusCode} while downloading Companion Remote.',
      );
    }

    final scriptText = response.body;
    if (!scriptText.contains('Companion Remote') ||
        !scriptText.contains('companion_remote_daemon')) {
      throw StateError('Downloaded Companion Remote script does not look valid.');
    }

    return RemoteScriptDownload(
      scriptText: scriptText,
      version: parseRemoteScriptVersion(scriptText),
    );
  }

  Future<String> install() async {
    if (!_connectionService.isConnected) {
      throw StateError('Not connected to MiSTer.');
    }

    final latestScript = await fetchLatestScript();
    final uploadResult = await _connectionService.uploadBytes(
      bytes: utf8.encode(latestScript.scriptText),
      remotePath: remoteScriptPath,
      createDirectories: true,
    );

    if (!uploadResult.success) {
      throw StateError(uploadResult.message);
    }

    final command = """
chmod +x ${_quote(remoteScriptPath)}

echo "Installing or updating Companion Remote..."
sh ${_quote(remoteScriptPath)} install --unattended
INSTALL_RESULT=\$?

if [ \$INSTALL_RESULT -ne 0 ]; then
    echo "ERROR: Companion Remote install failed."
    exit \$INSTALL_RESULT
fi

echo ""
echo "Starting Companion Remote daemon..."
sh ${_quote(remoteScriptPath)} start --unattended
START_RESULT=\$?

if [ \$START_RESULT -ne 0 ]; then
    echo "ERROR: Companion Remote daemon failed to start."
    exit \$START_RESULT
fi

echo ""
echo "OK: Companion Remote installed and started."
""";

    return _runCommandOrThrow(command);
  }

  Future<String> runDaemonCommand(String commandName) async {
    final clean = commandName.trim();

    switch (clean) {
      case 'install':
        return install();
      case 'uninstall':
        return uninstall();
      case 'start-stop':
        final status = await getStatus();
        return runDaemonCommand(status.running ? 'stop' : 'start');
      case 'toggle-boot':
        final status = await getStatus();
        return runDaemonCommand(
          status.startupEnabled ? 'disable-boot' : 'enable-boot',
        );
    }

    const allowed = <String>{
      'status',
      'status-human',
      'start',
      'stop',
      'restart',
      'enable-boot',
      'disable-boot',
      'log',
      'clear-log',
    };

    if (!allowed.contains(clean)) {
      throw ArgumentError('Unsupported remote daemon command: $clean');
    }

    final command = """
SCRIPT_PATH='$remoteScriptPath'

if [ ! -f "\$SCRIPT_PATH" ]; then
    echo "ERROR: Companion Remote script is missing:"
    echo "\$SCRIPT_PATH"
    exit 1
fi

sh "\$SCRIPT_PATH" $clean --unattended
""";

    return _runCommandOrThrow(command);
  }

  Future<String> uninstall() async {
    if (!_connectionService.isConnected) {
      throw StateError('Not connected to MiSTer.');
    }

    final command = """
SCRIPT_PATH='$remoteScriptPath'
CONFIG_DIR='$remoteConfigDir'
DAEMON_PATH='$remoteDaemonPath'
STARTUP_PATH='$remoteStartupPath'

echo "Uninstalling Companion Remote..."

if [ -f "\$SCRIPT_PATH" ]; then
    sh "\$SCRIPT_PATH" stop --unattended >/dev/null 2>&1
    sh "\$SCRIPT_PATH" disable-boot --unattended >/dev/null 2>&1
else
    if [ -f "\$STARTUP_PATH" ]; then
        TMP_FILE="\$STARTUP_PATH.tmp.\$\$"

        awk '
            BEGIN { skip = 0 }

            /^# MiSTer Companion Remote BEGIN\$/ {
                skip = 1
                next
            }

            /^# MiSTer Companion Remote END\$/ {
                skip = 0
                next
            }

            /^# MiSTer Companion Remote\$/ {
                skip = 1
                next
            }

            skip == 1 && /^fi\$/ {
                skip = 0
                next
            }

            skip == 1 {
                next
            }

            /companion_remote_daemon/ {
                next
            }

            {
                print
            }
        ' "\$STARTUP_PATH" > "\$TMP_FILE" 2>/dev/null

        if [ -f "\$TMP_FILE" ]; then
            mv "\$TMP_FILE" "\$STARTUP_PATH"
            chmod +x "\$STARTUP_PATH" 2>/dev/null
        else
            rm -f "\$TMP_FILE" 2>/dev/null
        fi
    fi

    if command -v pkill >/dev/null 2>&1; then
        pkill -f "\$DAEMON_PATH" >/dev/null 2>&1
    else
        PIDS=\$(ps 2>/dev/null | grep "\$DAEMON_PATH" | grep -v grep | awk '{print \$1}')
        for PID in \$PIDS; do
            kill "\$PID" >/dev/null 2>&1
        done
    fi
fi

rm -f "\$SCRIPT_PATH" >/dev/null 2>&1
rm -rf "\$CONFIG_DIR" >/dev/null 2>&1

echo "OK: Companion Remote uninstalled."
""";

    return _runCommandOrThrow(command);
  }

  Future<StreamedCommandResult> runDaemonCommandStream(
    String commandName, {
    void Function(String line)? onLogLine,
  }) async {
    if (!_connectionService.isConnected) {
      return const StreamedCommandResult(
        success: false,
        output: '',
        error: 'Not connected to MiSTer.',
      );
    }

    final clean = commandName.trim();

    if (clean == 'start-stop') {
      final status = await getStatus();
      return runDaemonCommandStream(
        status.running ? 'stop' : 'start',
        onLogLine: onLogLine,
      );
    }

    if (clean == 'toggle-boot') {
      final status = await getStatus();
      return runDaemonCommandStream(
        status.startupEnabled ? 'disable-boot' : 'enable-boot',
        onLogLine: onLogLine,
      );
    }

    String command;

    if (clean == 'install') {
      onLogLine?.call('Downloading Companion Remote script from GitHub...');

      final latestScript = await fetchLatestScript();
      final uploadResult = await _connectionService.uploadBytes(
        bytes: utf8.encode(latestScript.scriptText),
        remotePath: remoteScriptPath,
        createDirectories: true,
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: uploadResult.message,
        );
      }

      command = """
chmod +x ${_quote(remoteScriptPath)}

echo "Installing or updating Companion Remote..."
sh ${_quote(remoteScriptPath)} install --unattended
INSTALL_RESULT=\$?

if [ \$INSTALL_RESULT -ne 0 ]; then
    echo "ERROR: Companion Remote install failed."
    exit \$INSTALL_RESULT
fi

echo ""
echo "Starting Companion Remote daemon..."
sh ${_quote(remoteScriptPath)} start --unattended
START_RESULT=\$?

if [ \$START_RESULT -ne 0 ]; then
    echo "ERROR: Companion Remote daemon failed to start."
    exit \$START_RESULT
fi

echo ""
echo "OK: Companion Remote installed and started."
""";
    } else if (clean == 'uninstall') {
      command = """
SCRIPT_PATH='$remoteScriptPath'
CONFIG_DIR='$remoteConfigDir'
DAEMON_PATH='$remoteDaemonPath'
STARTUP_PATH='$remoteStartupPath'

echo "Uninstalling Companion Remote..."

if [ -f "\$SCRIPT_PATH" ]; then
    sh "\$SCRIPT_PATH" stop --unattended >/dev/null 2>&1
    sh "\$SCRIPT_PATH" disable-boot --unattended >/dev/null 2>&1
else
    if [ -f "\$STARTUP_PATH" ]; then
        TMP_FILE="\$STARTUP_PATH.tmp.\$\$"

        awk '
            BEGIN { skip = 0 }

            /^# MiSTer Companion Remote BEGIN\$/ {
                skip = 1
                next
            }

            /^# MiSTer Companion Remote END\$/ {
                skip = 0
                next
            }

            /^# MiSTer Companion Remote\$/ {
                skip = 1
                next
            }

            skip == 1 && /^fi\$/ {
                skip = 0
                next
            }

            skip == 1 {
                next
            }

            /companion_remote_daemon/ {
                next
            }

            {
                print
            }
        ' "\$STARTUP_PATH" > "\$TMP_FILE" 2>/dev/null

        if [ -f "\$TMP_FILE" ]; then
            mv "\$TMP_FILE" "\$STARTUP_PATH"
            chmod +x "\$STARTUP_PATH" 2>/dev/null
        else
            rm -f "\$TMP_FILE" 2>/dev/null
        fi
    fi

    if command -v pkill >/dev/null 2>&1; then
        pkill -f "\$DAEMON_PATH" >/dev/null 2>&1
    else
        PIDS=\$(ps 2>/dev/null | grep "\$DAEMON_PATH" | grep -v grep | awk '{print \$1}')
        for PID in \$PIDS; do
            kill "\$PID" >/dev/null 2>&1
        done
    fi
fi

rm -f "\$SCRIPT_PATH" >/dev/null 2>&1
rm -rf "\$CONFIG_DIR" >/dev/null 2>&1

echo "OK: Companion Remote uninstalled."
""";
    } else {
      const allowed = <String>{
        'status',
        'status-human',
        'start',
        'stop',
        'restart',
        'enable-boot',
        'disable-boot',
        'log',
        'clear-log',
      };

      if (!allowed.contains(clean)) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: 'Unsupported remote daemon command: $clean',
        );
      }

      command = """
SCRIPT_PATH='$remoteScriptPath'

if [ ! -f "\$SCRIPT_PATH" ]; then
    echo "ERROR: Companion Remote script is missing:"
    echo "\$SCRIPT_PATH"
    exit 1
fi

sh "\$SCRIPT_PATH" $clean --unattended
""";
    }

    return _connectionService.runCommandStream(
      command: command,
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
  }

  Future<String> _runCommandOrThrow(String command) async {
    final result = await _connectionService.runCommand(command);
    if (!result.success) {
      throw StateError(result.message);
    }
    return result.message;
  }
}

class RemoteWebSocketClient {
  RemoteWebSocketClient({
    required this.host,
    this.timeout = const Duration(seconds: 2),
  });

  final String host;
  final Duration timeout;
  WebSocket? _socket;
  StreamSubscription<dynamic>? _subscription;
  final Queue<dynamic> _messageQueue = Queue<dynamic>();
  final Queue<Completer<dynamic>> _waiters = Queue<Completer<dynamic>>();

  String get url => remoteWebSocketUrl(host);
  bool get isConnected => _socket != null;

  Future<void> connect() async {
    if (host.trim().isEmpty) {
      throw StateError('Missing MiSTer host.');
    }

    if (_socket != null) return;

    final socket = await WebSocket.connect(url).timeout(timeout);
    _socket = socket;
    _subscription = socket.listen(
      _handleSocketMessage,
      onError: _handleSocketError,
      onDone: _handleSocketDone,
      cancelOnError: false,
    );

    try {
      await _nextMessage().timeout(timeout);
    } catch (_) {}
  }

  Future<void> close() async {
    try {
      await releaseAll();
    } catch (_) {}

    await _forceClose();
  }

  Future<void> _forceClose() async {
    final socket = _socket;
    if (socket == null) return;

    _socket = null;
    _messageQueue.clear();

    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) {
        waiter.completeError(StateError('WebSocket closed.'));
      }
    }

    try {
      await _subscription?.cancel();
    } catch (_) {}
    _subscription = null;

    try {
      await socket.close();
    } catch (_) {}
  }

  void _handleSocketMessage(dynamic message) {
    if (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) {
        waiter.complete(message);
      }
      return;
    }

    _messageQueue.add(message);
  }

  void _handleSocketError(Object error) {
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) {
        waiter.completeError(error);
      }
    }
  }

  void _handleSocketDone() {
    _socket = null;
    while (_waiters.isNotEmpty) {
      final waiter = _waiters.removeFirst();
      if (!waiter.isCompleted) {
        waiter.completeError(StateError('WebSocket closed.'));
      }
    }
  }

  Future<dynamic> _nextMessage() {
    if (_messageQueue.isNotEmpty) {
      return Future<dynamic>.value(_messageQueue.removeFirst());
    }

    final completer = Completer<dynamic>();
    _waiters.add(completer);
    return completer.future;
  }

  Future<Map<String, dynamic>> sendJson(Map<String, dynamic> payload) async {
    try {
      return await _sendJsonOnce(payload);
    } catch (_) {
      await _forceClose();
      return _sendJsonOnce(payload);
    }
  }

  Future<Map<String, dynamic>> _sendJsonOnce(Map<String, dynamic> payload) async {
    if (_socket == null) {
      await connect();
    }

    final socket = _socket;
    if (socket == null) {
      throw StateError('WebSocket is not connected.');
    }

    socket.add(jsonEncode(payload));
    final raw = await _nextMessage().timeout(timeout);

    final result = raw is String
        ? jsonDecode(raw) as Map<String, dynamic>
        : jsonDecode(utf8.decode(raw as List<int>)) as Map<String, dynamic>;

    if (result['ok'] != true) {
      throw StateError(result['message']?.toString() ?? 'Remote command failed.');
    }

    return result;
  }

  Future<Map<String, dynamic>> ping() {
    return sendJson({'type': 'ping'});
  }

  Future<Map<String, dynamic>> sendControllerButton(
    String name,
    String action,
  ) {
    return sendJson({
      'type': 'controller',
      'control': 'button',
      'name': name.toLowerCase().trim(),
      'action': action.toLowerCase().trim(),
    });
  }

  Future<Map<String, dynamic>> sendDpad(String direction, String action) {
    return sendJson({
      'type': 'controller',
      'control': 'dpad',
      'name': direction.toLowerCase().trim(),
      'action': action.toLowerCase().trim(),
    });
  }

  Future<Map<String, dynamic>> sendKeyboardKey(String key, String action) {
    return sendJson({
      'type': 'keyboard',
      'key': key.toUpperCase().trim(),
      'action': action.toLowerCase().trim(),
    });
  }

  Future<Map<String, dynamic>> releaseAll() {
    return sendJson({
      'type': 'system',
      'command': 'release_all',
    });
  }
}
