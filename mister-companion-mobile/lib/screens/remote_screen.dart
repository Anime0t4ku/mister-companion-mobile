import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../main.dart';
import '../services/connection_service.dart';
import '../services/remote_service.dart';
import 'script_task_log_screen.dart';

class RemoteScreen extends StatefulWidget {
  const RemoteScreen({super.key});

  @override
  State<RemoteScreen> createState() => _RemoteScreenState();
}

class _RemoteScreenState extends State<RemoteScreen> {
  static const int _tabIndex = 4;

  final ConnectionService _connectionService = ConnectionService.instance;
  late final RemoteService _remoteService;

  StreamSubscription<void>? _connectionStateSubscription;
  RemoteDaemonStatus? _lastStatus;
  RemoteWebSocketClient? _remoteClient;

  bool _isRefreshing = false;
  bool _isCommandBusy = false;
  String _installedText = 'Unknown';
  String _runningText = 'Unknown';
  String _startupText = 'Unknown';
  String _versionText = 'Unknown';

  bool get _connected => _connectionService.isConnected;
  bool get _isBusy => _isRefreshing || _isCommandBusy;
  bool get _remoteReady => _lastStatus?.ready == true && _remoteClient != null;

  @override
  void initState() {
    super.initState();
    _remoteService = RemoteService(connectionService: _connectionService);
    _refreshState();

    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;

      if (_connectionService.isConnected) {
        _refreshState();
      } else {
        _disconnectRemoteClient();
        setState(() {
          _resetDisconnectedState();
        });
      }
    });

    TabActivation.selectedIndex.addListener(_handleTabActivated);
  }

  @override
  void dispose() {
    TabActivation.selectedIndex.removeListener(_handleTabActivated);
    _connectionStateSubscription?.cancel();
    unawaited(_releaseAllInputs());
    unawaited(_disconnectRemoteClient());
    super.dispose();
  }

  void _handleTabActivated() {
    if (!mounted) return;
    if (TabActivation.selectedIndex.value != _tabIndex) return;
    if (_isBusy) return;

    _refreshState();
  }

  void _resetDisconnectedState() {
    _lastStatus = null;
    _installedText = 'Not Installed';
    _runningText = 'Not Running';
    _startupText = 'Disabled';
    _versionText = 'Unknown';
    _appendOutput('Connect to a MiSTer before using Remote.');
  }

  void _setCheckingState() {
    _installedText = 'Checking...';
    _runningText = 'Checking...';
    _startupText = 'Checking...';
    _versionText = 'Checking...';
  }

  void _appendOutput(String text) {}

  Future<void> _refreshState() async {
    if (_isRefreshing) return;

    await _disconnectRemoteClient();

    if (!_connected) {
      if (!mounted) return;
      setState(() {
        _resetDisconnectedState();
      });
      return;
    }

    setState(() {
      _isRefreshing = true;
      _lastStatus = null;
      _setCheckingState();
      _appendOutput('Checking Companion Remote daemon status...');
    });

    try {
      final status = await _remoteService.getStatus();
      if (!mounted) return;

      setState(() {
        _lastStatus = status;
        _installedText = status.installed ? 'Installed' : 'Not Installed';
        _runningText = status.running ? 'Running' : 'Not Running';
        _startupText = status.startupEnabled ? 'Enabled' : 'Disabled';
        _versionText = _formatVersionText(status);

        if (status.error.isNotEmpty) {
          _appendOutput('Status check failed: ${status.error}');
        }

        if (status.needsUpdate) {
          _appendOutput('Companion Remote update is available.');
        } else if (status.ready) {
          _appendOutput('Companion Remote daemon is installed and running.');
        } else if (status.installed) {
          _appendOutput(
            'Companion Remote daemon is installed, but it is not running yet.',
          );
        } else if (status.scriptExists) {
          _appendOutput(
            'Companion Remote script exists, but the daemon is not installed yet.',
          );
        } else {
          _appendOutput('Companion Remote daemon is not installed yet.');
        }
      });

      if (status.ready) {
        await _connectRemoteClient();
      }
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshing = false;
        });
      }
    }
  }

  Future<void> _connectRemoteClient() async {
    final host = _connectionService.connectedHost;
    if (host == null || host.trim().isEmpty) return;

    await _disconnectRemoteClient();

    try {
      final client = RemoteWebSocketClient(host: host);
      await client.connect();
      await client.ping();

      if (!mounted) {
        await client.close();
        return;
      }

      setState(() {
        _remoteClient = client;
        _appendOutput('WebSocket connected: ${remoteWebSocketUrl(host)}');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _remoteClient = null;
        _appendOutput('WebSocket failed: $e');
      });
    }
  }

  Future<void> _disconnectRemoteClient() async {
    final client = _remoteClient;
    _remoteClient = null;

    if (client == null) return;

    try {
      await client.close();
    } catch (_) {}
  }

  Future<void> _releaseAllInputs() async {
    final client = _remoteClient;
    if (client == null) return;

    try {
      await client.releaseAll();
    } catch (_) {}
  }

  Future<void> _runDaemonCommand(String commandName) async {
    if (_isCommandBusy || !_connected) return;

    setState(() {
      _isCommandBusy = true;
    });

    try {
      await _releaseAllInputs();
      await _disconnectRemoteClient();

      final title = _daemonCommandTitle(commandName);
      final success =
          await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => ScriptTaskLogScreen(
                    title: title,
                    runningLabel: 'Running $title...',
                    completedLabel: '$title completed.',
                    taskRunner: (onLogLine) {
                      return _remoteService.runDaemonCommandStream(
                        commandName,
                        onLogLine: onLogLine,
                      );
                    },
                  ),
                ),
              ) ??
          false;

      if (!mounted) return;

      await _refreshState();

      if (!success) {
        _showMessage('$title finished with errors.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isCommandBusy = false;
        });
      }
    }
  }

  String _daemonCommandTitle(String commandName) {
    switch (commandName) {
      case 'install':
        return (_lastStatus?.installed == true)
            ? 'Update Remote Daemon'
            : 'Install Remote Daemon';
      case 'uninstall':
        return 'Uninstall Remote Daemon';
      case 'start-stop':
        return (_lastStatus?.running == true)
            ? 'Stop Remote Daemon'
            : 'Start Remote Daemon';
      case 'toggle-boot':
        return (_lastStatus?.startupEnabled == true)
            ? 'Disable Remote Start on Boot'
            : 'Enable Remote Start on Boot';
      case 'start':
        return 'Start Remote Daemon';
      case 'stop':
        return 'Stop Remote Daemon';
      default:
        return 'Remote Daemon';
    }
  }

  Future<void> _confirmUninstall() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Uninstall Remote Daemon'),
        content: const Text(
          'This will stop Companion Remote, disable start on boot, remove the daemon files, and remove the script from the MiSTer.\n\nContinue?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Uninstall'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await _runDaemonCommand('uninstall');
    }
  }

  Future<void> _safeRemoteAction(
    String label,
    Future<void> Function(RemoteWebSocketClient client) action,
  ) async {
    final client = _remoteClient;
    if (client == null) return;

    try {
      await action(client);
    } catch (e) {
      await _releaseAllInputs();
      if (!mounted) return;
      setState(() {
        _remoteClient = null;
      });
      _showMessage('$label failed: $e');
    }
  }

  Future<void> _sendDpad(String direction, String action) {
    return _safeRemoteAction(
      'D-pad $direction $action',
      (client) => client.sendDpad(direction, action).then((_) {}),
    );
  }

  Future<void> _sendButton(String name, String action) {
    return _safeRemoteAction(
      'Button $name $action',
      (client) => client.sendControllerButton(name, action).then((_) {}),
    );
  }

  Future<void> _sendOsd(String action) {
    return _safeRemoteAction(
      'OSD $action',
      (client) => client.sendKeyboardKey('KEY_F12', action).then((_) {}),
    );
  }

  Future<void> _sendKeyboardKey(String key, String action) {
    return _safeRemoteAction(
      'Keyboard $key $action',
      (client) => client.sendKeyboardKey(key, action).then((_) {}),
    );
  }

  Future<void> _openFullscreenController() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _RemoteFullscreenControllerScreen(
          remoteReady: _remoteReady,
          onDpad: _sendDpad,
          onButton: _sendButton,
          onOsd: _sendOsd,
        ),
      ),
    );

    await _releaseAllInputs();
  }

  Future<void> _openFullscreenKeyboard() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _RemoteFullscreenKeyboardScreen(
          remoteReady: _remoteReady,
          onKey: _sendKeyboardKey,
        ),
      ),
    );

    await _releaseAllInputs();
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }


  String _formatVersionText(RemoteDaemonStatus status) {
    if (!status.installed) return 'Not Installed';

    final installed = status.version.trim().isEmpty
        ? 'Unknown'
        : status.version.trim();
    final latest = status.latestVersion.trim();

    if (status.needsUpdate) {
      if (latest.isEmpty) return '$installed, Update Available';
      return '$installed, Update Available ($latest)';
    }

    if (latest.isEmpty || latest == installed) return installed;
    return '$installed, Latest $latest';
  }

  Widget _buildConnectionPanel(BuildContext context) {
    final theme = Theme.of(context);
    final isConnected = _connectionService.isConnected;
    final connectedName =
        _connectionService.connectedName ?? _connectionService.connectedHost;

    return Card(
      child: ListTile(
        leading: Icon(isConnected ? Icons.link : Icons.link_off),
        title: const Text('Connection'),
        subtitle: Text(
          isConnected ? (connectedName ?? 'Connected') : 'No active connection',
        ),
        trailing: _isRefreshing
            ? const SizedBox(
                width: 24,
                height: 24,
                child: CircularProgressIndicator(strokeWidth: 3),
              )
            : Chip(
                label: Text(
                  isConnected ? 'Connected' : 'Disconnected',
                  style: const TextStyle(color: Colors.white),
                ),
                backgroundColor:
                    isConnected ? Colors.green : theme.colorScheme.primary,
              ),
      ),
    );
  }

  Widget _buildStatusPanel(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Daemon Status', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            _StatusRow(label: 'Installed', value: _installedText),
            _StatusRow(label: 'Running', value: _runningText),
            _StatusRow(label: 'Start on boot', value: _startupText),
            _StatusRow(label: 'Version', value: _versionText),
          ],
        ),
      ),
    );
  }

  Widget _buildDaemonPanel(BuildContext context) {
    final status = _lastStatus;
    final connected = _connected;
    final installed = status?.installed == true;
    final running = status?.running == true;
    final scriptExists = status?.scriptExists == true;
    final startupEnabled = status?.startupEnabled == true;
    final needsUpdate = status?.needsUpdate == true;

    final canRefresh = connected && !_isBusy;
    final canInstall = connected && !_isBusy && (!installed || needsUpdate);
    final canManage = connected && !_isBusy && installed && scriptExists && !needsUpdate;
    final canUninstall = connected && !_isBusy && installed;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Daemon Management', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: canRefresh ? _refreshState : null,
                  child: const Text('Refresh'),
                ),
                FilledButton(
                  onPressed: canInstall ? () => _runDaemonCommand('install') : null,
                  child: Text(installed ? 'Update' : 'Install'),
                ),
                FilledButton(
                  onPressed:
                      canManage ? () => _runDaemonCommand('start-stop') : null,
                  child: Text(running ? 'Stop Daemon' : 'Start Daemon'),
                ),
                FilledButton(
                  onPressed:
                      canManage ? () => _runDaemonCommand('toggle-boot') : null,
                  child: Text(
                    startupEnabled ? 'Disable Start on Boot' : 'Enable Start on Boot',
                  ),
                ),
                OutlinedButton(
                  onPressed: canUninstall ? _confirmUninstall : null,
                  child: const Text('Uninstall'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRemoteActionsPanel(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Remote Controls', style: theme.textTheme.titleMedium),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 72,
                    child: FilledButton.icon(
                      onPressed: _remoteReady ? _openFullscreenController : null,
                      icon: const Icon(Icons.sports_esports, size: 28),
                      label: const Text('Controller'),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: SizedBox(
                    height: 72,
                    child: FilledButton.icon(
                      onPressed: _remoteReady ? _openFullscreenKeyboard : null,
                      icon: const Icon(Icons.keyboard, size: 28),
                      label: const Text('Keyboard'),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              _remoteReady
                  ? 'Choose a fullscreen remote control.'
                  : 'Install and start the daemon to enable controls.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomPadding = MediaQuery.of(context).padding.bottom + 32;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Show menu',
          onPressed: TabActions.toggleMenu,
          icon: const Icon(Icons.chevron_right),
        ),
        title: const Text('Remote'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _connected && !_isBusy ? _refreshState : null,
            icon: _isRefreshing
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: EdgeInsets.fromLTRB(12, 12, 12, bottomPadding),
          children: [
            _buildConnectionPanel(context),
            const SizedBox(height: 12),
            _buildStatusPanel(context),
            _buildDaemonPanel(context),
            _buildRemoteActionsPanel(context),
          ],
        ),
      ),
    );
  }
}


class _RemoteOrientationGate extends StatelessWidget {
  const _RemoteOrientationGate({
    required this.builder,
  });

  final Widget Function(BuildContext context, BoxConstraints constraints) builder;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final readyForLandscape =
                constraints.maxWidth > constraints.maxHeight &&
                constraints.maxWidth >= 520 &&
                constraints.maxHeight >= 240;

            if (!readyForLandscape) {
              return const ColoredBox(
                color: Colors.black,
                child: Center(child: CircularProgressIndicator()),
              );
            }

            return builder(context, constraints);
          },
        ),
      ),
    );
  }
}


class _RemoteFullscreenControllerScreen extends StatefulWidget {
  const _RemoteFullscreenControllerScreen({
    required this.remoteReady,
    required this.onDpad,
    required this.onButton,
    required this.onOsd,
  });

  final bool remoteReady;
  final Future<void> Function(String direction, String action) onDpad;
  final Future<void> Function(String name, String action) onButton;
  final Future<void> Function(String action) onOsd;

  @override
  State<_RemoteFullscreenControllerScreen> createState() =>
      _RemoteFullscreenControllerScreenState();
}

class _RemoteFullscreenControllerScreenState
    extends State<_RemoteFullscreenControllerScreen> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  Widget _button({
    required String label,
    required Future<void> Function() onDown,
    required Future<void> Function() onUp,
    double size = 64,
    double width = 64,
    double height = 56,
  }) {
    final enabled = widget.remoteReady;

    return Listener(
      onPointerDown: enabled ? (_) => unawaited(onDown()) : null,
      onPointerUp: enabled ? (_) => unawaited(onUp()) : null,
      onPointerCancel: enabled ? (_) => unawaited(onUp()) : null,
      child: SizedBox(
        width: width == 64 ? size : width,
        height: height == 56 ? size : height,
        child: FilledButton(
          onPressed: enabled ? () {} : null,
          child: Text(label, textAlign: TextAlign.center),
        ),
      ),
    );
  }

  Widget _dpad(double size, double centerGap, double gap) {
    return SizedBox(
      width: (size * 2) + centerGap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _button(
            label: '↑',
            size: size,
            onDown: () => widget.onDpad('up', 'down'),
            onUp: () => widget.onDpad('up', 'up'),
          ),
          SizedBox(height: gap),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _button(
                label: '←',
                size: size,
                onDown: () => widget.onDpad('left', 'down'),
                onUp: () => widget.onDpad('left', 'up'),
              ),
              SizedBox(width: centerGap),
              _button(
                label: '→',
                size: size,
                onDown: () => widget.onDpad('right', 'down'),
                onUp: () => widget.onDpad('right', 'up'),
              ),
            ],
          ),
          SizedBox(height: gap),
          _button(
            label: '↓',
            size: size,
            onDown: () => widget.onDpad('down', 'down'),
            onUp: () => widget.onDpad('down', 'up'),
          ),
        ],
      ),
    );
  }

  Widget _faceButtons(double size, double centerGap, double gap) {
    return SizedBox(
      width: (size * 2) + centerGap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _button(
            label: 'Y',
            size: size,
            onDown: () => widget.onButton('x', 'down'),
            onUp: () => widget.onButton('x', 'up'),
          ),
          SizedBox(height: gap),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _button(
                label: 'X',
                size: size,
                onDown: () => widget.onButton('y', 'down'),
                onUp: () => widget.onButton('y', 'up'),
              ),
              SizedBox(width: centerGap),
              _button(
                label: 'A',
                size: size,
                onDown: () => widget.onButton('b', 'down'),
                onUp: () => widget.onButton('b', 'up'),
              ),
            ],
          ),
          SizedBox(height: gap),
          _button(
            label: 'B',
            size: size,
            onDown: () => widget.onButton('a', 'down'),
            onUp: () => widget.onButton('a', 'up'),
          ),
        ],
      ),
    );
  }

  Widget _systemButtons(double width, double height, double gap) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _button(
          label: 'OSD',
          width: width,
          height: height,
          onDown: () => widget.onOsd('down'),
          onUp: () => widget.onOsd('up'),
        ),
        SizedBox(height: gap),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _button(
              label: 'Select',
              width: width,
              height: height,
              onDown: () => widget.onButton('select', 'down'),
              onUp: () => widget.onButton('select', 'up'),
            ),
            SizedBox(width: gap),
            _button(
              label: 'Start',
              width: width,
              height: height,
              onDown: () => widget.onButton('start', 'down'),
              onUp: () => widget.onButton('start', 'up'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return _RemoteOrientationGate(
      builder: (context, constraints) {
        final shortest = constraints.biggest.shortestSide;
        final buttonSize = shortest < 360 ? 52.0 : 64.0;
        final centerGap = shortest < 360 ? 44.0 : 64.0;
        final gap = shortest < 360 ? 6.0 : 10.0;
        final systemWidth = shortest < 360 ? 82.0 : 96.0;
        final systemHeight = shortest < 360 ? 44.0 : 52.0;

        return Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 52, 16, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  _dpad(buttonSize, centerGap, gap),
                  _systemButtons(systemWidth, systemHeight, gap),
                  _faceButtons(buttonSize, centerGap, gap),
                ],
              ),
            ),
            Positioned(
              top: 8,
              left: 8,
              child: FilledButton.icon(
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.fullscreen_exit),
                label: const Text('Exit'),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _KeyboardKeySpec {
  const _KeyboardKeySpec(
    this.label,
    this.key, {
    this.flex = 10,
    this.modifier = false,
  });

  final String label;
  final String key;
  final int flex;
  final bool modifier;
}

class _RemoteFullscreenKeyboardScreen extends StatefulWidget {
  const _RemoteFullscreenKeyboardScreen({
    required this.remoteReady,
    required this.onKey,
  });

  final bool remoteReady;
  final Future<void> Function(String key, String action) onKey;

  @override
  State<_RemoteFullscreenKeyboardScreen> createState() =>
      _RemoteFullscreenKeyboardScreenState();
}

class _RemoteFullscreenKeyboardScreenState
    extends State<_RemoteFullscreenKeyboardScreen> {
  final Set<String> _activeModifiers = <String>{};

  static const List<List<_KeyboardKeySpec>> _rows = [
    [
      _KeyboardKeySpec('Esc', 'KEY_ESC', flex: 12),
      _KeyboardKeySpec('F1', 'KEY_F1'),
      _KeyboardKeySpec('F2', 'KEY_F2'),
      _KeyboardKeySpec('F3', 'KEY_F3'),
      _KeyboardKeySpec('F4', 'KEY_F4'),
      _KeyboardKeySpec('F5', 'KEY_F5'),
      _KeyboardKeySpec('F6', 'KEY_F6'),
      _KeyboardKeySpec('F7', 'KEY_F7'),
      _KeyboardKeySpec('F8', 'KEY_F8'),
      _KeyboardKeySpec('F9', 'KEY_F9'),
      _KeyboardKeySpec('F10', 'KEY_F10'),
      _KeyboardKeySpec('F11', 'KEY_F11'),
      _KeyboardKeySpec('F12', 'KEY_F12'),
    ],
    [
      _KeyboardKeySpec('Insert', 'KEY_INSERT', flex: 14),
      _KeyboardKeySpec('Home', 'KEY_HOME', flex: 14),
      _KeyboardKeySpec('PgUp', 'KEY_PAGEUP', flex: 14),
      _KeyboardKeySpec('Delete', 'KEY_DELETE', flex: 14),
      _KeyboardKeySpec('End', 'KEY_END', flex: 14),
      _KeyboardKeySpec('PgDn', 'KEY_PAGEDOWN', flex: 14),
    ],
    [
      _KeyboardKeySpec('`', 'KEY_GRAVE'),
      _KeyboardKeySpec('1', 'KEY_1'),
      _KeyboardKeySpec('2', 'KEY_2'),
      _KeyboardKeySpec('3', 'KEY_3'),
      _KeyboardKeySpec('4', 'KEY_4'),
      _KeyboardKeySpec('5', 'KEY_5'),
      _KeyboardKeySpec('6', 'KEY_6'),
      _KeyboardKeySpec('7', 'KEY_7'),
      _KeyboardKeySpec('8', 'KEY_8'),
      _KeyboardKeySpec('9', 'KEY_9'),
      _KeyboardKeySpec('0', 'KEY_0'),
      _KeyboardKeySpec('-', 'KEY_MINUS'),
      _KeyboardKeySpec('=', 'KEY_EQUAL'),
      _KeyboardKeySpec('Backspace', 'KEY_BACKSPACE', flex: 20),
    ],
    [
      _KeyboardKeySpec('Tab', 'KEY_TAB', flex: 15),
      _KeyboardKeySpec('Q', 'KEY_Q'),
      _KeyboardKeySpec('W', 'KEY_W'),
      _KeyboardKeySpec('E', 'KEY_E'),
      _KeyboardKeySpec('R', 'KEY_R'),
      _KeyboardKeySpec('T', 'KEY_T'),
      _KeyboardKeySpec('Y', 'KEY_Y'),
      _KeyboardKeySpec('U', 'KEY_U'),
      _KeyboardKeySpec('I', 'KEY_I'),
      _KeyboardKeySpec('O', 'KEY_O'),
      _KeyboardKeySpec('P', 'KEY_P'),
      _KeyboardKeySpec('[', 'KEY_LEFTBRACE'),
      _KeyboardKeySpec(']', 'KEY_RIGHTBRACE'),
      _KeyboardKeySpec('\\', 'KEY_BACKSLASH', flex: 15),
    ],
    [
      _KeyboardKeySpec('Caps', 'KEY_CAPSLOCK', flex: 18, modifier: true),
      _KeyboardKeySpec('A', 'KEY_A'),
      _KeyboardKeySpec('S', 'KEY_S'),
      _KeyboardKeySpec('D', 'KEY_D'),
      _KeyboardKeySpec('F', 'KEY_F'),
      _KeyboardKeySpec('G', 'KEY_G'),
      _KeyboardKeySpec('H', 'KEY_H'),
      _KeyboardKeySpec('J', 'KEY_J'),
      _KeyboardKeySpec('K', 'KEY_K'),
      _KeyboardKeySpec('L', 'KEY_L'),
      _KeyboardKeySpec(';', 'KEY_SEMICOLON'),
      _KeyboardKeySpec("'", 'KEY_APOSTROPHE'),
      _KeyboardKeySpec('Enter', 'KEY_ENTER', flex: 22),
    ],
    [
      _KeyboardKeySpec('Shift', 'KEY_LEFTSHIFT', flex: 23, modifier: true),
      _KeyboardKeySpec('Z', 'KEY_Z'),
      _KeyboardKeySpec('X', 'KEY_X'),
      _KeyboardKeySpec('C', 'KEY_C'),
      _KeyboardKeySpec('V', 'KEY_V'),
      _KeyboardKeySpec('B', 'KEY_B'),
      _KeyboardKeySpec('N', 'KEY_N'),
      _KeyboardKeySpec('M', 'KEY_M'),
      _KeyboardKeySpec(',', 'KEY_COMMA'),
      _KeyboardKeySpec('.', 'KEY_DOT'),
      _KeyboardKeySpec('/', 'KEY_SLASH'),
      _KeyboardKeySpec('Shift', 'KEY_RIGHTSHIFT', flex: 23, modifier: true),
    ],
    [
      _KeyboardKeySpec('Ctrl', 'KEY_LEFTCTRL', flex: 15, modifier: true),
      _KeyboardKeySpec('Alt', 'KEY_LEFTALT', flex: 15, modifier: true),
      _KeyboardKeySpec('Space', 'KEY_SPACE', flex: 60),
      _KeyboardKeySpec('AltGr', 'KEY_RIGHTALT', flex: 15, modifier: true),
      _KeyboardKeySpec('Ctrl', 'KEY_RIGHTCTRL', flex: 15, modifier: true),
    ],
  ];

  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }


  bool get _shiftActive =>
      _activeModifiers.contains('KEY_LEFTSHIFT') ||
      _activeModifiers.contains('KEY_RIGHTSHIFT');

  bool get _capsLockActive =>
      _activeModifiers.contains('KEY_CAPSLOCK');

  String _displayLabel(_KeyboardKeySpec key) {
    if (key.label.length == 1 && RegExp(r'[A-Z]').hasMatch(key.label)) {
      final uppercase = _shiftActive != _capsLockActive;
      return uppercase ? key.label : key.label.toLowerCase();
    }

    if (!_shiftActive) return key.label;

    const shiftedLabels = <String, String>{
      '`': '~',
      '1': '!',
      '2': '@',
      '3': '#',
      '4': r'$',
      '5': '%',
      '6': '^',
      '7': '&',
      '8': '*',
      '9': '(',
      '0': ')',
      '-': '_',
      '=': '+',
      '[': '{',
      ']': '}',
      '\\': '|',
      ';': ':',
      "'": '"',
      ',': '<',
      '.': '>',
      '/': '?',
    };

    return shiftedLabels[key.label] ?? key.label;
  }

  Future<void> _toggleModifier(_KeyboardKeySpec key) async {
    final active = _activeModifiers.contains(key.key);

    if (key.key == 'KEY_CAPSLOCK') {
      await widget.onKey(key.key, 'down');
      await widget.onKey(key.key, 'up');
    } else {
      await widget.onKey(key.key, active ? 'up' : 'down');
    }

    if (!mounted) return;

    setState(() {
      if (active) {
        _activeModifiers.remove(key.key);
      } else {
        _activeModifiers.add(key.key);
      }
    });
  }

  Widget _buildKey(_KeyboardKeySpec key, double fontSize) {
    final active = _activeModifiers.contains(key.key);
    final enabled = widget.remoteReady;

    final button = FilledButton(
      onPressed: enabled
          ? key.modifier
              ? () => unawaited(_toggleModifier(key))
              : () {}
          : null,
      style: FilledButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        backgroundColor: active
            ? Theme.of(context).colorScheme.tertiary
            : null,
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Text(
          _displayLabel(key),
          style: TextStyle(fontSize: fontSize),
        ),
      ),
    );

    if (key.modifier) return button;

    return Listener(
      onPointerDown: enabled
          ? (_) => unawaited(widget.onKey(key.key, 'down'))
          : null,
      onPointerUp: enabled
          ? (_) => unawaited(widget.onKey(key.key, 'up'))
          : null,
      onPointerCancel: enabled
          ? (_) => unawaited(widget.onKey(key.key, 'up'))
          : null,
      child: button,
    );
  }

  Widget _buildRow(
    List<_KeyboardKeySpec> row,
    double height,
    double spacing,
    double fontSize,
  ) {
    return SizedBox(
      height: height,
      child: Row(
        children: [
          for (var index = 0; index < row.length; index++) ...[
            Expanded(
              flex: row[index].flex,
              child: _buildKey(row[index], fontSize),
            ),
            if (index != row.length - 1) SizedBox(width: spacing),
          ],
        ],
      ),
    );
  }

  Widget _buildArrowCluster(
    double keyHeight,
    double spacing,
    double fontSize,
  ) {
    final up = _KeyboardKeySpec('↑', 'KEY_UP');
    final left = _KeyboardKeySpec('←', 'KEY_LEFT');
    final down = _KeyboardKeySpec('↓', 'KEY_DOWN');
    final right = _KeyboardKeySpec('→', 'KEY_RIGHT');

    return Column(
      children: [
        SizedBox(
          height: keyHeight,
          child: Row(
            children: [
              const Expanded(child: SizedBox()),
              SizedBox(width: spacing),
              Expanded(child: _buildKey(up, fontSize)),
              SizedBox(width: spacing),
              const Expanded(child: SizedBox()),
            ],
          ),
        ),
        SizedBox(height: spacing),
        SizedBox(
          height: keyHeight,
          child: Row(
            children: [
              Expanded(child: _buildKey(left, fontSize)),
              SizedBox(width: spacing),
              Expanded(child: _buildKey(down, fontSize)),
              SizedBox(width: spacing),
              Expanded(child: _buildKey(right, fontSize)),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return _RemoteOrientationGate(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 390;
        final rowSpacing = compact ? 4.0 : 6.0;
        final keySpacing = compact ? 3.0 : 5.0;
        final topBarHeight = compact ? 38.0 : 44.0;
        final keyboardHeight = constraints.maxHeight - topBarHeight - 24;
        final keyHeight =
            (keyboardHeight - (rowSpacing * (_rows.length - 1))) /
            _rows.length;
        final fontSize = compact ? 11.0 : 13.0;

        return Padding(
          padding: const EdgeInsets.all(8),
          child: Column(
            children: [
              SizedBox(
                height: topBarHeight,
                child: Row(
                  children: [
                    FilledButton.icon(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.fullscreen_exit),
                      label: const Text('Exit'),
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Virtual Keyboard',
                        textAlign: TextAlign.center,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      width: 92,
                      child: Text(
                        _activeModifiers.isEmpty
                            ? ''
                            : 'Modifiers: ${_activeModifiers.length}',
                        textAlign: TextAlign.end,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              for (var index = 0; index < _rows.length - 2; index++) ...[
                _buildRow(
                  _rows[index],
                  keyHeight,
                  keySpacing,
                  fontSize,
                ),
                SizedBox(height: rowSpacing),
              ],
              SizedBox(
                height: (keyHeight * 2) + rowSpacing,
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        children: [
                          _buildRow(
                            _rows[_rows.length - 2],
                            keyHeight,
                            keySpacing,
                            fontSize,
                          ),
                          SizedBox(height: rowSpacing),
                          _buildRow(
                            _rows[_rows.length - 1],
                            keyHeight,
                            keySpacing,
                            fontSize,
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: keySpacing),
                    SizedBox(
                      width: constraints.maxWidth * 0.18,
                      child: _buildArrowCluster(
                        keyHeight,
                        rowSpacing,
                        fontSize,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.label,
    required this.value,
  });

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          Expanded(child: Text('$label:')),
          Text(
            value,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ],
      ),
    );
  }
}
