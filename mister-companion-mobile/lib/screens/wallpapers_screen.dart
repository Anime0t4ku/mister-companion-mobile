import 'dart:async';

import 'package:flutter/material.dart';

import '../features/scripts/actions/static_wallpaper_actions.dart';
import '../features/wallpapers/wallpaper_source_state.dart';
import '../main.dart';
import '../services/connection_service.dart';
import '../services/wallpapers_service.dart';
import '../widgets/wallpaper_group_card.dart';
import 'script_task_log_screen.dart';
import 'static_wallpaper_picker_screen.dart';

class WallpapersScreen extends StatefulWidget {
  const WallpapersScreen({super.key});

  @override
  State<WallpapersScreen> createState() => _WallpapersScreenState();
}

class _WallpapersScreenState extends State<WallpapersScreen> {
  static const int _tabIndex = 3;

  final ConnectionService _connectionService = ConnectionService.instance;
  late final WallpapersService _wallpapersService;
  late final StaticWallpaperActions _staticWallpaperActions;

  StreamSubscription<void>? _connectionStateSubscription;

  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isActionBusy = false;

  bool _hasActiveStaticWallpaper = false;

  Map<String, WallpaperSourceState> _sourceStates = const {};

  @override
  void initState() {
    super.initState();

    _wallpapersService = WallpapersService(
      connectionService: _connectionService,
    );

    _staticWallpaperActions = StaticWallpaperActions(
      connectionService: _connectionService,
    );

    _refreshWallpaperStates();

    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;

      if (_connectionService.isConnected) {
        _refreshWallpaperStates();
      } else {
        setState(() {
          _sourceStates = const {};
          _hasActiveStaticWallpaper = false;
          _isLoading = false;
        });
      }
    });

    TabActivation.selectedIndex.addListener(_handleTabActivated);
  }

  @override
  void dispose() {
    TabActivation.selectedIndex.removeListener(_handleTabActivated);
    _connectionStateSubscription?.cancel();
    super.dispose();
  }

  bool get _isBusy => _isRefreshing || _isActionBusy;

  void _handleTabActivated() {
    if (!mounted) return;
    if (TabActivation.selectedIndex.value != _tabIndex) return;
    if (_isRefreshing) return;

    _refreshWallpaperStates();
  }

  Future<void> _refreshWallpaperStates() async {
    if (_isRefreshing) return;

    if (!_connectionService.isConnected) {
      if (!mounted) return;
      setState(() {
        _sourceStates = const {};
        _hasActiveStaticWallpaper = false;
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _isRefreshing = true;
      _isLoading = true;
    });

    try {
      final states = await _wallpapersService.getAllSourceStates();
      final hasActiveStaticWallpaper =
          await _staticWallpaperActions.hasActiveWallpaper();

      if (!mounted) return;

      setState(() {
        _sourceStates = {
          for (final state in states) state.key: state,
        };
        _hasActiveStaticWallpaper = hasActiveStaticWallpaper;
        _isLoading = false;
      });
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshing = false;
        });
      }
    }
  }

  Future<void> _runTaskScreen({
    required String title,
    required String runningLabel,
    required String completedLabel,
    required ScriptTaskRunner taskRunner,
  }) async {
    if (!mounted) return;

    setState(() {
      _isActionBusy = true;
    });

    try {
      final success =
              await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => ScriptTaskLogScreen(
                    title: title,
                    runningLabel: runningLabel,
                    completedLabel: completedLabel,
                    taskRunner: taskRunner,
                  ),
                ),
              ) ??
          false;

      if (!mounted) return;

      await _refreshWallpaperStates();

      if (!success) {
        _showMessage('$title finished with errors.');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
        });
      }
    }
  }

  WallpaperSourceState _stateFor(WallpaperSourceDefinition source) {
    return _sourceStates[source.key] ??
        WallpaperSourceState(
          key: source.key,
          title: source.title,
          hasInstalled: false,
          hasMissing: false,
          isInstallEnabled: false,
          isRemoveEnabled: false,
          installLabel: source.installLabel,
        );
  }

  Future<void> _installSource(WallpaperSourceDefinition source) async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: source.installLabel,
      runningLabel: source.installLabel,
      completedLabel: 'Wallpaper install finished.',
      taskRunner: (onLogLine) => _wallpapersService.installSource(
        source,
        onLogLine,
      ),
    );
  }

  Future<void> _removeSource(WallpaperSourceDefinition source) async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
            await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Remove Installed Wallpapers'),
                content: Text(source.removeConfirmMessage),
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
      title: 'Remove Installed Wallpapers',
      runningLabel: 'Removing installed wallpapers...',
      completedLabel: 'Wallpaper removal finished.',
      taskRunner: (onLogLine) => _wallpapersService.removeSource(
        source,
        onLogLine,
      ),
    );
  }

  Future<void> _setStaticWallpaper() async {
    if (!_connectionService.isConnected || _isBusy) return;

    setState(() {
      _isActionBusy = true;
    });

    try {
      final applied =
              await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => const StaticWallpaperPickerScreen(),
                ),
              ) ??
          false;

      if (!mounted) return;

      await _refreshWallpaperStates();

      if (!applied) return;
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
        });
      }
    }
  }

  Future<void> _removeStaticWallpaper() async {
    if (!_connectionService.isConnected || _isBusy) return;
    if (!_hasActiveStaticWallpaper) return;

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
      taskRunner: (onLogLine) async {
        return _staticWallpaperActions.removeWallpaper(onLogLine);
      },
    );
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Widget _buildStatusCard() {
    final theme = Theme.of(context);
    final isConnected = _connectionService.isConnected;
    final connectedName =
        _connectionService.connectedName ?? _connectionService.connectedHost;

    return Card(
      child: ListTile(
        leading: const Icon(Icons.wallpaper),
        title: const Text('Wallpaper Sources'),
        subtitle: Text(
          isConnected
              ? 'Connected to ${connectedName ?? 'device'}'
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
    );
  }

  Widget _buildStaticWallpaperCard(bool isConnected) {
    return WallpaperGroupCard(
      title: 'Static Wallpapers',
      actions: [
        FilledButton(
          onPressed: isConnected && !_isBusy ? _setStaticWallpaper : null,
          child: const Text('Set Static Wallpaper'),
        ),
        OutlinedButton(
          onPressed: isConnected && !_isBusy && _hasActiveStaticWallpaper
              ? _removeStaticWallpaper
              : null,
          child: const Text('Remove Static Wallpaper'),
        ),
      ],
    );
  }

  Widget _buildRannyGroup(bool isConnected) {
    final state169 = _stateFor(WallpapersService.ranny169);
    final state43 = _stateFor(WallpapersService.ranny43);
    final removeEnabled =
        (state169.isRemoveEnabled || state43.isRemoveEnabled) &&
        isConnected &&
        !_isBusy;

    return WallpaperGroupCard(
      title: 'Ranny Snice Wallpapers',
      actions: [
        FilledButton(
          onPressed: isConnected && !_isBusy && state169.isInstallEnabled
              ? () => _installSource(WallpapersService.ranny169)
              : null,
          child: Text(state169.installLabel),
        ),
        FilledButton(
          onPressed: isConnected && !_isBusy && state43.isInstallEnabled
              ? () => _installSource(WallpapersService.ranny43)
              : null,
          child: Text(state43.installLabel),
        ),
        OutlinedButton(
          onPressed: removeEnabled
              ? () => _removeSource(WallpapersService.rannyAll)
              : null,
          child: const Text('Remove Installed Wallpapers'),
        ),
      ],
    );
  }

  Widget _buildStandardGroup({
    required WallpaperSourceDefinition source,
    required bool isConnected,
  }) {
    final state = _stateFor(source);

    return WallpaperGroupCard(
      title: source.title,
      actions: [
        FilledButton(
          onPressed: isConnected && !_isBusy && state.isInstallEnabled
              ? () => _installSource(source)
              : null,
          child: Text(state.installLabel),
        ),
        OutlinedButton(
          onPressed: isConnected && !_isBusy && state.isRemoveEnabled
              ? () => _removeSource(source)
              : null,
          child: const Text('Remove Installed Wallpapers'),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isConnected = _connectionService.isConnected;

    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        _buildStatusCard(),
        const SizedBox(height: 16),
        if (_isLoading)
          const Center(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 24.0),
              child: CircularProgressIndicator(),
            ),
          )
        else ...[
          _buildStaticWallpaperCard(isConnected),
          const SizedBox(height: 12),
          _buildRannyGroup(isConnected),
          _buildStandardGroup(
            source: WallpapersService.pcnChallenge,
            isConnected: isConnected,
          ),
          _buildStandardGroup(
            source: WallpapersService.pcnPremium,
            isConnected: isConnected,
          ),
          _buildStandardGroup(
            source: WallpapersService.anime0t4ku,
            isConnected: isConnected,
          ),
        ],
      ],
    );
  }
}