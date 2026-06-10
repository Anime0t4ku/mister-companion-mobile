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
  static const int _tabIndex = 6;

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

  Widget _remoteButton({
    required String label,
    required Future<void> Function() onDown,
    required Future<void> Function() onUp,
    double width = 76,
    double height = 56,
    double fontSize = 14,
  }) {
    final enabled = _remoteReady;

    return Listener(
      onPointerDown: enabled ? (_) => unawaited(onDown()) : null,
      onPointerUp: enabled ? (_) => unawaited(onUp()) : null,
      onPointerCancel: enabled ? (_) => unawaited(onUp()) : null,
      child: SizedBox(
        width: width,
        height: height,
        child: FilledButton(
          onPressed: enabled ? () {} : null,
          child: Text(label, textAlign: TextAlign.center, style: TextStyle(fontSize: fontSize)),
        ),
      ),
    );
  }

  Widget _buildDpad({
    double buttonWidth = 76,
    double buttonHeight = 56,
    double sideGap = 84,
    double gap = 8,
    double fontSize = 14,
  }) {
    return SizedBox(
      width: (buttonWidth * 2) + sideGap,
      child: Column(
        children: [
          _remoteButton(
            label: '↑',
            onDown: () => _sendDpad('up', 'down'),
            onUp: () => _sendDpad('up', 'up'),
            width: buttonWidth,
            height: buttonHeight,
            fontSize: fontSize,
          ),
          SizedBox(height: gap),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _remoteButton(
                label: '←',
                onDown: () => _sendDpad('left', 'down'),
                onUp: () => _sendDpad('left', 'up'),
                width: buttonWidth,
                height: buttonHeight,
                fontSize: fontSize,
              ),
              SizedBox(width: sideGap),
              _remoteButton(
                label: '→',
                onDown: () => _sendDpad('right', 'down'),
                onUp: () => _sendDpad('right', 'up'),
                width: buttonWidth,
                height: buttonHeight,
                fontSize: fontSize,
              ),
            ],
          ),
          SizedBox(height: gap),
          _remoteButton(
            label: '↓',
            onDown: () => _sendDpad('down', 'down'),
            onUp: () => _sendDpad('down', 'up'),
            width: buttonWidth,
            height: buttonHeight,
            fontSize: fontSize,
          ),
        ],
      ),
    );
  }

  Widget _buildSystemButtons({
    double buttonWidth = 96,
    double buttonHeight = 50,
    double gap = 12,
    double fontSize = 14,
  }) {
    return Column(
      children: [
        _remoteButton(
          label: 'OSD',
          onDown: () => _sendOsd('down'),
          onUp: () => _sendOsd('up'),
          width: buttonWidth,
          height: buttonHeight,
          fontSize: fontSize,
        ),
        SizedBox(height: gap),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _remoteButton(
              label: 'Select',
              onDown: () => _sendButton('select', 'down'),
              onUp: () => _sendButton('select', 'up'),
              width: buttonWidth,
              height: buttonHeight,
              fontSize: fontSize,
            ),
            SizedBox(width: gap),
            _remoteButton(
              label: 'Start',
              onDown: () => _sendButton('start', 'down'),
              onUp: () => _sendButton('start', 'up'),
              width: buttonWidth,
              height: buttonHeight,
              fontSize: fontSize,
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFaceButtons({
    double buttonWidth = 76,
    double buttonHeight = 56,
    double sideGap = 84,
    double gap = 8,
    double fontSize = 14,
  }) {
    return SizedBox(
      width: (buttonWidth * 2) + sideGap,
      child: Column(
        children: [
          _remoteButton(
            label: 'Y',
            onDown: () => _sendButton('x', 'down'),
            onUp: () => _sendButton('x', 'up'),
            width: buttonWidth,
            height: buttonHeight,
            fontSize: fontSize,
          ),
          SizedBox(height: gap),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _remoteButton(
                label: 'X',
                onDown: () => _sendButton('y', 'down'),
                onUp: () => _sendButton('y', 'up'),
                width: buttonWidth,
                height: buttonHeight,
                fontSize: fontSize,
              ),
              SizedBox(width: sideGap),
              _remoteButton(
                label: 'A',
                onDown: () => _sendButton('b', 'down'),
                onUp: () => _sendButton('b', 'up'),
                width: buttonWidth,
                height: buttonHeight,
                fontSize: fontSize,
              ),
            ],
          ),
          SizedBox(height: gap),
          _remoteButton(
            label: 'B',
            onDown: () => _sendButton('a', 'down'),
            onUp: () => _sendButton('a', 'up'),
            width: buttonWidth,
            height: buttonHeight,
            fontSize: fontSize,
          ),
        ],
      ),
    );
  }

  Widget _buildControllerPanel(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Controller',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: _remoteReady ? _openFullscreenController : null,
                  icon: const Icon(Icons.fullscreen),
                  label: const Text('Fullscreen'),
                ),
              ],
            ),
            const SizedBox(height: 16),
            LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                final wide = width >= 760;
                final medium = width >= 560;
                final compact = width < 340;

                final buttonWidth = compact ? 64.0 : 76.0;
                final buttonHeight = compact ? 50.0 : 56.0;
                final sideGap = compact ? 52.0 : 84.0;
                final gap = compact ? 6.0 : 8.0;
                final fontSize = compact ? 12.0 : 14.0;
                final systemWidth = compact ? 86.0 : 96.0;
                final systemHeight = compact ? 46.0 : 50.0;

                final dpad = _buildDpad(
                  buttonWidth: buttonWidth,
                  buttonHeight: buttonHeight,
                  sideGap: sideGap,
                  gap: gap,
                  fontSize: fontSize,
                );
                final faceButtons = _buildFaceButtons(
                  buttonWidth: buttonWidth,
                  buttonHeight: buttonHeight,
                  sideGap: sideGap,
                  gap: gap,
                  fontSize: fontSize,
                );
                final systemButtons = _buildSystemButtons(
                  buttonWidth: systemWidth,
                  buttonHeight: systemHeight,
                  gap: gap + 4,
                  fontSize: fontSize,
                );

                if (wide) {
                  return Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      dpad,
                      const SizedBox(width: 28),
                      systemButtons,
                      const SizedBox(width: 28),
                      faceButtons,
                    ],
                  );
                }

                if (medium) {
                  return Column(
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: [
                          dpad,
                          faceButtons,
                        ],
                      ),
                      const SizedBox(height: 18),
                      systemButtons,
                    ],
                  );
                }

                return Column(
                  children: [
                    dpad,
                    const SizedBox(height: 18),
                    systemButtons,
                    const SizedBox(height: 18),
                    faceButtons,
                  ],
                );
              },
            ),
            const SizedBox(height: 12),
            Text(
              _remoteReady
                  ? 'Remote input is ready.'
                  : 'Install and start the daemon to enable controls.',
              textAlign: TextAlign.center,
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
            _buildControllerPanel(context),
          ],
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
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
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
        ),
      ),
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
