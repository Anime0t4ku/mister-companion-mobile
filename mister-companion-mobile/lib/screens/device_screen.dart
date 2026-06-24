import 'dart:async';

import 'package:flutter/material.dart';

import '../features/scripts/actions/static_wallpaper_actions.dart';
import '../features/scripts/actions/update_all_actions.dart';
import '../main.dart';
import '../services/connection_service.dart';
import '../services/scripts_service.dart';
import 'script_task_log_screen.dart';
import 'static_wallpaper_picker_screen.dart';
import 'update_all_config_screen.dart';

class DeviceScreen extends StatefulWidget {
  const DeviceScreen({super.key});

  @override
  State<DeviceScreen> createState() => _DeviceScreenState();
}

class _DeviceScreenState extends State<DeviceScreen> {
  static const int _tabIndex = 1;

  final ConnectionService _connectionService = ConnectionService.instance;
  late final ScriptsService _scriptsService;
  late final UpdateAllActions _updateAllActions;
  late final StaticWallpaperActions _staticWallpaperActions;

  StreamSubscription<void>? _connectionStateSubscription;

  bool _isBusy = false;

  String _sdUsageText = 'Unknown';
  String _usbUsageText = 'Unknown';
  double _sdProgress = 0.0;
  double _usbProgress = 0.0;

  String _smbStatusText = 'Unknown';
  bool _smbEnabled = false;

  bool _updateAllInstalled = false;
  bool _updateAllInitialized = false;
  bool _staticWallpaperScriptInstalled = false;
  bool _hasActiveStaticWallpaper = false;

  String _nowPlayingText = '';
  bool _showNowPlaying = false;

  bool _isReconnectingAfterReboot = false;
  int _reconnectAttempt = 0;
  static const int _maxReconnectAttempts = 24;

  @override
  void initState() {
    super.initState();

    _scriptsService = ScriptsService(_connectionService);
    _updateAllActions = UpdateAllActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _staticWallpaperActions = StaticWallpaperActions(
      connectionService: _connectionService,
    );

    _refreshAllSections();

    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;

      final isConnected = _connectionService.isConnected;

      if (!isConnected && !_isReconnectingAfterReboot) {
        setState(() {
          _resetDisconnectedState();
        });
        return;
      }

      if (isConnected && !_isBusy && !_isReconnectingAfterReboot) {
        _refreshAllSections();
      }

      setState(() {});
    });

    TabActivation.selectedIndex.addListener(_handleTabActivated);
  }

  @override
  void dispose() {
    TabActivation.selectedIndex.removeListener(_handleTabActivated);
    _connectionStateSubscription?.cancel();
    super.dispose();
  }

  void _handleTabActivated() {
    if (!mounted) return;
    if (TabActivation.selectedIndex.value != _tabIndex) return;
    if (_isBusy || _isReconnectingAfterReboot) return;

    _refreshAllSections();
  }

  void _resetDisconnectedState() {
    _sdUsageText = 'Not connected';
    _usbUsageText = 'Not connected';
    _sdProgress = 0.0;
    _usbProgress = 0.0;
    _smbStatusText = 'Not connected';
    _smbEnabled = false;
    _updateAllInstalled = false;
    _updateAllInitialized = false;
    _staticWallpaperScriptInstalled = false;
    _hasActiveStaticWallpaper = false;
    _nowPlayingText = '';
    _showNowPlaying = false;
  }

  Future<void> _runBusyTask(Future<void> Function() task) async {
    if (_isBusy) return;

    setState(() {
      _isBusy = true;
    });

    try {
      await task();
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  Future<void> _refreshAllSectionsInternal() async {
    if (!_connectionService.isConnected) {
      if (!mounted) return;
      setState(() {
        _resetDisconnectedState();
      });
      return;
    }

    await _refreshStorage();
    await _refreshSmbStatus();
    await _refreshDeviceQuickActions();
    await _refreshNowPlaying();
  }

  Future<void> _refreshAllSections() async {
    await _runBusyTask(_refreshAllSectionsInternal);
  }

  Future<void> _refreshStorageOnly() async {
    if (!_connectionService.isConnected) {
      setState(() {
        _sdUsageText = 'Not connected';
        _usbUsageText = 'Not connected';
        _sdProgress = 0.0;
        _usbProgress = 0.0;
      });
      return;
    }

    await _runBusyTask(_refreshStorage);
  }

  Future<void> _refreshStorage() async {
    final sdResult = await _connectionService.runCommand(
      'df -h /media/fat | tail -1',
    );

    if (sdResult.success && sdResult.message.trim().isNotEmpty) {
      final parts = sdResult.message.trim().split(RegExp(r'\s+'));
      if (parts.length >= 5) {
        final size = parts[1];
        final avail = parts[3];
        final percentText = parts[4].replaceAll('%', '');
        final percent = int.tryParse(percentText) ?? 0;

        if (mounted) {
          setState(() {
            _sdProgress = (percent / 100).clamp(0.0, 1.0);
            _sdUsageText = '$avail free of $size ($percent% used)';
          });
        }
      }
    } else {
      if (mounted) {
        setState(() {
          _sdProgress = 0.0;
          _sdUsageText = 'Unable to read storage';
        });
      }
    }

    final usbResult = await _connectionService.runCommand(
      'df -h | grep /media/usb',
    );

    if (!usbResult.success || usbResult.message.trim().isEmpty) {
      if (mounted) {
        setState(() {
          _usbProgress = 0.0;
          _usbUsageText = 'No USB storage detected';
        });
      }
      return;
    }

    final usbLine = usbResult.message.trim().split('\n').first;
    final usbParts = usbLine.split(RegExp(r'\s+'));

    if (usbParts.length >= 5) {
      final size = usbParts[1];
      final avail = usbParts[3];
      final percentText = usbParts[4].replaceAll('%', '');
      final percent = int.tryParse(percentText) ?? 0;

      if (mounted) {
        setState(() {
          _usbProgress = (percent / 100).clamp(0.0, 1.0);
          _usbUsageText = '$avail free of $size ($percent% used)';
        });
      }
    } else {
      if (mounted) {
        setState(() {
          _usbProgress = 0.0;
          _usbUsageText = 'USB detected (unable to read usage)';
        });
      }
    }
  }

  Future<void> _refreshSmbStatus() async {
    final result = await _connectionService.runCommand(
      'test -f /media/fat/linux/samba.sh && echo enabled || echo disabled',
    );

    if (!mounted) return;

    if (!result.success) {
      setState(() {
        _smbStatusText = 'Unknown';
        _smbEnabled = false;
      });
      return;
    }

    final enabled = result.message.trim() == 'enabled';

    setState(() {
      _smbEnabled = enabled;
      _smbStatusText = enabled ? 'Enabled' : 'Disabled';
    });
  }

  String _normalizeCoreName(String coreName) {
    var value = coreName.trim();
    if (value.isEmpty) return 'Unknown';

    value = value.replaceAll('_', ' ');
    value = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    value = value.replaceAll(
      RegExp(r'\bRELEASEDATE\b', caseSensitive: false),
      '',
    ).trim();
    value = value.replaceAll(
      RegExp(r'\b20\d{2}[-_]?\d{2}[-_]?\d{2}\b'),
      '',
    ).trim();
    value = value.replaceAll(RegExp(r'\s+'), ' ').trim();

    final compact = value.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').toUpperCase();

    const aliases = {
      'TGFX16': 'TurboGrafx-16',
      'PCECD': 'PC Engine CD',
      'SMS': 'Master System',
      'GENESIS': 'Genesis',
      'MEGADRIVE': 'Mega Drive',
      'NES': 'NES',
      'SNES': 'SNES',
      'GBA': 'Game Boy Advance',
      'GBC': 'Game Boy Color',
      'GB': 'Game Boy',
      'PSX': 'PlayStation',
      'AO486': 'ao486',
    };

    return aliases[compact] ?? value;
  }

  String _prettifyGameName(String pathText) {
    var value = pathText.trim();
    if (value.isEmpty) return 'Unknown';

    value = value.replaceAll(RegExp(r'[/\\]+$'), '');

    final lastPart = value.split('/').last;
    var name = lastPart.contains('.')
        ? lastPart.substring(0, lastPart.lastIndexOf('.'))
        : lastPart;

    name = name.replaceAll(
      RegExp(r'\(Disc\s*\d+\)', caseSensitive: false),
      '',
    );
    name = name.replaceAll(RegExp(r'\[[^\]]+\]'), '');
    name = name.replaceAll(
      RegExp(
        r'\([^\)]*(USA|EUR|EUROPE|JAPAN|JPN|WORLD|REV[^\)]*|BETA|PROTO|DEMO)[^\)]*\)',
        caseSensitive: false,
      ),
      '',
    );
    name = name.replaceAll(RegExp(r'_+'), ' ');
    name = name.replaceAll(RegExp(r'\s+'), ' ').trim();

    return name.isEmpty ? 'Unknown' : name;
  }

  Future<void> _refreshNowPlaying() async {
    final coreResult = await _connectionService.runCommand(
      'cat /tmp/CORENAME 2>/dev/null',
    );
    final activeGameResult = await _connectionService.runCommand(
      'cat /tmp/ACTIVEGAME 2>/dev/null',
    );

    String activeGame =
        activeGameResult.success ? activeGameResult.message.trim() : '';

    if (activeGame.isEmpty) {
      final fullPathResult = await _connectionService.runCommand(
        'cat /tmp/FULLPATH 2>/dev/null',
      );
      activeGame =
          fullPathResult.success ? fullPathResult.message.trim() : '';
    }

    final coreRaw = coreResult.success ? coreResult.message.trim() : '';
    final coreDisplay = _normalizeCoreName(coreRaw);
    final hasCore =
        coreDisplay.isNotEmpty &&
        coreDisplay.toUpperCase() != 'UNKNOWN' &&
        coreDisplay.toUpperCase() != 'MENU';

    final hasGame = activeGame.isNotEmpty;
    final gameDisplay = hasGame ? _prettifyGameName(activeGame) : '';

    if (!mounted) return;

    setState(() {
      if (hasCore && hasGame) {
        _nowPlayingText = '$coreDisplay  |  $gameDisplay';
        _showNowPlaying = true;
      } else {
        _nowPlayingText = '';
        _showNowPlaying = false;
      }
    });
  }

  Future<void> _toggleSmb(bool enabled) async {
    if (!_connectionService.isConnected) {
      _showMessage('No active connection.');
      return;
    }

    await _runBusyTask(() async {
      final command = enabled
          ? 'if [ -f /media/fat/linux/_samba.sh ]; then mv /media/fat/linux/_samba.sh /media/fat/linux/samba.sh; fi'
          : 'if [ -f /media/fat/linux/samba.sh ]; then mv /media/fat/linux/samba.sh /media/fat/linux/_samba.sh; fi';

      final result = await _connectionService.runCommand(command);

      if (result.success) {
        await _refreshSmbStatus();
        _showMessage(
          enabled
              ? 'SMB enabled. A reboot is required.'
              : 'SMB disabled. A reboot is required.',
        );
      } else {
        _showMessage(result.message);
      }
    });
  }


  Future<void> _refreshDeviceQuickActions() async {
    final updateAllResult = await _connectionService.runCommand(
      'test -f /media/fat/Scripts/update_all.sh && echo installed || echo missing',
    );

    final staticWallpaperResult = await _connectionService.runCommand(
      'test -f /media/fat/Scripts/static_wallpaper.sh && echo installed || echo missing',
    );

    final updateAllInitialized = updateAllResult.success &&
        updateAllResult.message.trim() == 'installed' &&
        await _scriptsService.isUpdateAllInitialized();

    final hasActiveStaticWallpaper = staticWallpaperResult.success &&
        staticWallpaperResult.message.trim() == 'installed' &&
        await _staticWallpaperActions.hasActiveWallpaper();

    if (!mounted) return;

    setState(() {
      _updateAllInstalled =
          updateAllResult.success && updateAllResult.message.trim() == 'installed';
      _updateAllInitialized = updateAllInitialized;
      _staticWallpaperScriptInstalled = staticWallpaperResult.success &&
          staticWallpaperResult.message.trim() == 'installed';
      _hasActiveStaticWallpaper = hasActiveStaticWallpaper;
    });
  }

  Future<void> _runTaskScreen({
    required String title,
    required String runningLabel,
    required String completedLabel,
    required ScriptTaskRunner taskRunner,
    bool allowReconnectAfterDisconnect = false,
    String reconnectingLabel = 'Connection lost, trying to reconnect...',
    String reconnectedLabel = 'MiSTer reconnected.',
    String reconnectFailedLabel = 'MiSTer did not reconnect automatically.',
  }) async {
    if (!_connectionService.isConnected || _isBusy) return;

    setState(() {
      _isBusy = true;
    });

    try {
      final success = await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => ScriptTaskLogScreen(
                title: title,
                runningLabel: runningLabel,
                completedLabel: completedLabel,
                taskRunner: taskRunner,
                allowReconnectAfterDisconnect: allowReconnectAfterDisconnect,
                reconnectingLabel: reconnectingLabel,
                reconnectedLabel: reconnectedLabel,
                reconnectFailedLabel: reconnectFailedLabel,
              ),
            ),
          ) ??
          false;

      if (!mounted) return;

      await _refreshAllSectionsInternal();

      if (!success) {
        _showMessage('$title finished with errors.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  Future<void> _openUpdateAllConfig() async {
    if (!_connectionService.isConnected || _isBusy || !_updateAllInstalled) {
      return;
    }

    setState(() {
      _isBusy = true;
    });

    try {
      try {
        await _updateAllActions.ensureBootstrap();
      } catch (e) {
        _showMessage('Could not prepare update_all configuration files.\n$e');
        return;
      }

      if (!mounted) return;

      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => const UpdateAllConfigScreen(),
        ),
      );

      if (!mounted) return;
      await _refreshDeviceQuickActions();
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  Future<void> _runUpdateAll() async {
    if (!_connectionService.isConnected || _isBusy || !_updateAllInstalled) {
      return;
    }

    final proceed =
            await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Run update_all'),
                content: const Text(
                  'update_all will run through SSH.\n\n'
                  'This is different from running it from the MiSTer Scripts menu, where output appears on the TV.\n\n'
                  'Continue?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Run'),
                  ),
                ],
              ),
            ) ??
        false;

    if (!proceed) return;

    await _runTaskScreen(
      title: 'Run update_all',
      runningLabel: 'Running update_all...',
      completedLabel: 'update_all finished.',
      allowReconnectAfterDisconnect: true,
      reconnectingLabel:
          'MiSTer may be rebooting after update_all, trying to reconnect...',
      reconnectedLabel: 'MiSTer reconnected after update_all.',
      reconnectFailedLabel:
          'MiSTer did not reconnect automatically after update_all.',
      taskRunner: _updateAllActions.run,
    );
  }

  Future<void> _setStaticWallpaper() async {
    if (!_connectionService.isConnected || _isBusy) return;

    setState(() {
      _isBusy = true;
    });

    try {
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => const StaticWallpaperPickerScreen(),
        ),
      );

      if (!mounted) return;
      await _refreshDeviceQuickActions();
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
        });
      }
    }
  }

  Future<void> _removeStaticWallpaper() async {
    if (!_connectionService.isConnected || _isBusy || !_hasActiveStaticWallpaper) {
      return;
    }

    final confirmed =
            await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Remove Static Wallpaper'),
                content: const Text(
                  'Remove the current static wallpaper from the MiSTer?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Remove'),
                  ),
                ],
              ),
            ) ??
        false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Remove Static Wallpaper',
      runningLabel: 'Removing static wallpaper...',
      completedLabel: 'Static wallpaper removal finished.',
      taskRunner: (onLogLine) => _staticWallpaperActions.removeWallpaper(
        onLogLine,
      ),
    );
  }

  Future<void> _rebootMiSTer() async {
    if (!_connectionService.isConnected) {
      _showMessage('No active connection.');
      return;
    }

    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Confirm Reboot'),
            content: const Text('Are you sure you want to reboot the MiSTer?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Reboot'),
              ),
            ],
          ),
        ) ??
        false;

    if (!confirmed) {
      return;
    }

    setState(() {
      _isBusy = true;
      _isReconnectingAfterReboot = true;
      _reconnectAttempt = 0;
      _sdUsageText = 'Rebooting...';
      _usbUsageText = 'Rebooting...';
      _smbStatusText = 'Rebooting...';
      _nowPlayingText = '';
      _showNowPlaying = false;
      _sdProgress = 0.0;
      _usbProgress = 0.0;
      _smbEnabled = false;
    });

    final result = await _connectionService.reboot();

    if (!mounted) {
      return;
    }

    if (!result.success) {
      setState(() {
        _isBusy = false;
        _isReconnectingAfterReboot = false;
      });
      _showMessage(result.message);
      return;
    }

    _showMessage('Reboot command sent. Waiting for MiSTer to come back...');
    await _reconnectAfterReboot();
  }

  Future<void> _reconnectAfterReboot() async {
    final host = _connectionService.lastHost;
    if (host == null) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _isReconnectingAfterReboot = false;
      });
      _showMessage('No previous connection available for reconnect.');
      return;
    }

    await Future.delayed(const Duration(seconds: 3));

    for (int attempt = 1; attempt <= _maxReconnectAttempts; attempt++) {
      if (!mounted) return;

      setState(() {
        _reconnectAttempt = attempt;
      });

      final portOpen = await _connectionService.isPortOpen(
        host,
        timeout: const Duration(milliseconds: 1200),
      );

      if (portOpen) {
        final reconnectResult =
            await _connectionService.reconnectLastConnection();

        if (reconnectResult.success) {
          if (!mounted) return;

          await _refreshAllSectionsInternal();

          if (!mounted) return;

          setState(() {
            _isBusy = false;
            _isReconnectingAfterReboot = false;
          });

          _showMessage('MiSTer reconnected after reboot.');
          return;
        }
      }

      await Future.delayed(const Duration(seconds: 2));
    }

    if (!mounted) return;

    setState(() {
      _isBusy = false;
      _isReconnectingAfterReboot = false;
      _sdUsageText = 'Disconnected';
      _usbUsageText = 'Disconnected';
      _smbStatusText = 'Disconnected';
      _nowPlayingText = '';
      _showNowPlaying = false;
      _sdProgress = 0.0;
      _usbProgress = 0.0;
      _smbEnabled = false;
    });

    _showMessage('MiSTer did not reconnect automatically.');
  }

  Future<void> _returnToMenu() async {
    if (!_connectionService.isConnected) {
      _showMessage('No active connection.');
      return;
    }

    await _runBusyTask(() async {
      final result = await _connectionService.runCommand(
        'echo "load_core /media/fat/menu.rbf" > /dev/MiSTer_cmd',
      );

      if (result.success) {
        _showMessage('Return to menu command sent.');
        await _refreshNowPlaying();
      } else {
        _showMessage(result.message);
      }
    });
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isConnected = _connectionService.isConnected;
    final connectedName =
        _connectionService.connectedName ?? _connectionService.connectedHost;

    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.memory),
            title: const Text('Connected Device'),
            subtitle: Text(
              _isReconnectingAfterReboot
                  ? 'Waiting for MiSTer to return... ($_reconnectAttempt/$_maxReconnectAttempts)'
                  : isConnected
                        ? (connectedName ?? 'Connected')
                        : 'No active connection',
            ),
            trailing: _isBusy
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
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Storage',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                const Text('SD Card'),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: _sdProgress),
                const SizedBox(height: 8),
                Text(_sdUsageText),
                const SizedBox(height: 16),
                const Text('USB Storage'),
                const SizedBox(height: 6),
                LinearProgressIndicator(value: _usbProgress),
                const SizedBox(height: 8),
                Text(_usbUsageText),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: _isBusy ? null : _refreshStorageOnly,
                    icon: const Icon(Icons.refresh),
                    label: const Text('Refresh'),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(
            children: [
              ListTile(
                leading: const Icon(Icons.folder_shared),
                title: const Text('File Sharing'),
                subtitle: Text('SMB is currently $_smbStatusText'),
                trailing: Chip(
                  label: Text(
                    _smbStatusText,
                    style: const TextStyle(color: Colors.white),
                  ),
                  backgroundColor:
                      _smbEnabled ? Colors.green : theme.colorScheme.primary,
                ),
              ),
              const Divider(height: 1),
              SwitchListTile(
                value: _smbEnabled,
                onChanged: _isBusy || !isConnected ? null : _toggleSmb,
                title: const Text('Enable SMB'),
                subtitle: const Text('Allow file sharing over the network'),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Update All',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  _updateAllInstalled
                      ? (_updateAllInitialized
                            ? 'update_all is installed and configured.'
                            : 'update_all is installed. Configuration files will be prepared when opening Configure.')
                      : 'Install update_all from the Install Center to use these quick actions.',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _isBusy || !isConnected || !_updateAllInstalled
                      ? null
                      : _runUpdateAll,
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Run Update All'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _isBusy || !isConnected || !_updateAllInstalled
                      ? null
                      : _openUpdateAllConfig,
                  icon: const Icon(Icons.tune),
                  label: const Text('Configure Update All'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Static Wallpaper',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 8),
                Text(
                  _staticWallpaperScriptInstalled
                      ? (_hasActiveStaticWallpaper
                            ? 'A static wallpaper is currently active.'
                            : 'No static wallpaper is currently active.')
                      : 'Install static_wallpaper from the Install Center to use these quick actions.',
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed:
                      _isBusy || !isConnected || !_staticWallpaperScriptInstalled
                          ? null
                          : _setStaticWallpaper,
                  icon: const Icon(Icons.wallpaper),
                  label: const Text('Set Static Wallpaper'),
                ),
                const SizedBox(height: 12),
                OutlinedButton.icon(
                  onPressed: _isBusy ||
                          !isConnected ||
                          !_staticWallpaperScriptInstalled ||
                          !_hasActiveStaticWallpaper
                      ? null
                      : _removeStaticWallpaper,
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Remove Static Wallpaper'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Power',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _isBusy || !isConnected ? null : _returnToMenu,
                  icon: const Icon(Icons.home),
                  label: const Text('Return to Menu'),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: _isBusy || !isConnected ? null : _rebootMiSTer,
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Reboot MiSTer'),
                ),
              ],
            ),
          ),
        ),
        if (_showNowPlaying) ...[
          const SizedBox(height: 12),
          Card(
            child: ListTile(
              leading: const Icon(Icons.videogame_asset),
              title: const Text('Now Playing'),
              subtitle: Text(_nowPlayingText),
            ),
          ),
        ],
      ],
    );
  }
}