import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../features/scripts/actions/auto_time_actions.dart';
import '../features/scripts/actions/cifs_mount_actions.dart';
import '../features/scripts/actions/cd_game_organizer_actions.dart';
import '../features/scripts/actions/dav_browser_actions.dart';
import '../features/scripts/actions/ftp_save_sync_actions.dart';
import '../features/scripts/actions/migrate_sd_actions.dart';
import '../features/scripts/actions/ra_viewer_actions.dart';
import '../features/scripts/actions/static_wallpaper_actions.dart';
import '../features/scripts/actions/syncthing_actions.dart';
import '../features/scripts/actions/update_all_actions.dart';
import '../features/scripts/actions/zaparoo_actions.dart';
import '../features/scripts/script_definitions.dart';
import '../features/scripts/script_status.dart';
import '../main.dart';
import '../services/connection_service.dart';
import '../services/scripts_service.dart';
import '../widgets/script_card.dart';
import 'cifs_mount_config_screen.dart';
import 'dav_browser_config_screen.dart';
import 'ftp_save_sync_config_screen.dart';
import 'script_task_log_screen.dart';
import 'update_all_config_screen.dart';

class ScriptsScreen extends StatefulWidget {
  const ScriptsScreen({super.key});

  @override
  State<ScriptsScreen> createState() => _ScriptsScreenState();
}

class _ScriptsScreenState extends State<ScriptsScreen> {
  static const int _tabIndex = 2;

  final ConnectionService _connectionService = ConnectionService.instance;

  late final ScriptsService _scriptsService;
  late final UpdateAllActions _updateAllActions;
  late final ZaparooActions _zaparooActions;
  late final MigrateSdActions _migrateSdActions;
  late final CifsMountActions _cifsMountActions;
  late final AutoTimeActions _autoTimeActions;
  late final CdGameOrganizerActions _cdGameOrganizerActions;
  late final DavBrowserActions _davBrowserActions;
  late final FtpSaveSyncActions _ftpSaveSyncActions;
  late final StaticWallpaperActions _staticWallpaperActions;
  late final SyncthingActions _syncthingActions;
  late final RaViewerActions _raViewerActions;

  StreamSubscription<void>? _connectionStateSubscription;

  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isActionBusy = false;

  ScriptStatus _status = ScriptStatus.initial();

  @override
  void initState() {
    super.initState();

    _scriptsService = ScriptsService(_connectionService);
    _updateAllActions = UpdateAllActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _zaparooActions = ZaparooActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _migrateSdActions = MigrateSdActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _cifsMountActions = CifsMountActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _autoTimeActions = AutoTimeActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _cdGameOrganizerActions = CdGameOrganizerActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _davBrowserActions = DavBrowserActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _ftpSaveSyncActions = FtpSaveSyncActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _staticWallpaperActions = StaticWallpaperActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _syncthingActions = SyncthingActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );
    _raViewerActions = RaViewerActions(
      connectionService: _connectionService,
      scriptsService: _scriptsService,
    );

    _refreshScriptStates();

    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;

      if (_connectionService.isConnected) {
        _refreshScriptStates();
      } else {
        setState(() {
          _status = ScriptStatus.initial();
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

    _refreshScriptStates();
  }

  Future<void> _refreshScriptStates() async {
    if (_isRefreshing) return;

    if (!_connectionService.isConnected) {
      if (!mounted) return;

      setState(() {
        _status = ScriptStatus.initial();
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _isRefreshing = true;
      _isLoading = true;
    });

    try {
      final Map<String, bool> updatedStates = {};

      for (final script in scriptDefinitions) {
        final result = await _connectionService.runCommand(script.checkCommand);
        final installed =
            result.success && result.message.trim() == 'installed';
        updatedStates[script.key] = installed;
      }

      bool updateAllInitialized = false;
      bool zaparooServiceEnabled = false;
      bool cifsMountConfigured = false;
      bool davBrowserConfigured = false;
      bool ftpSaveSyncConfigured = false;
      bool ftpSaveSyncServiceEnabled = false;
      bool staticWallpaperSaved = false;
      bool staticWallpaperActive = false;
      bool syncthingStartOnBootEnabled = false;
      bool syncthingRunning = false;
      bool raViewerConfigured = false;

      if (updatedStates['update_all'] == true) {
        updateAllInitialized = await _scriptsService.isUpdateAllInitialized();
      }

      if (updatedStates['zaparoo'] == true) {
        zaparooServiceEnabled = await _scriptsService.isZaparooServiceEnabled();
      }

      if (updatedStates['cifs_mount'] == true) {
        cifsMountConfigured = await _cifsMountActions.isConfigured();
      }

      if (updatedStates['dav_browser'] == true) {
        davBrowserConfigured = await _davBrowserActions.isConfigured();
      }

      if (updatedStates['ftp_save_sync'] == true) {
        ftpSaveSyncConfigured = await _ftpSaveSyncActions.isConfigured();
        ftpSaveSyncServiceEnabled =
            await _ftpSaveSyncActions.isServiceEnabled();
      }

      if (updatedStates['static_wallpaper'] == true) {
        staticWallpaperSaved = await _staticWallpaperActions.hasSavedSelection();
        staticWallpaperActive =
            await _staticWallpaperActions.hasActiveWallpaper();
      }

      if (updatedStates['syncthing'] == true) {
        syncthingStartOnBootEnabled =
            await _syncthingActions.isStartOnBootEnabled();
        syncthingRunning = await _syncthingActions.isRunning();
      }

      if (updatedStates['ra_viewer'] == true) {
        raViewerConfigured = await _raViewerActions.isConfigured();
      }

      if (!mounted) return;

      setState(() {
        _status = ScriptStatus(
          installedStates: updatedStates,
          updateAllInitialized: updateAllInitialized,
          zaparooServiceEnabled: zaparooServiceEnabled,
          cifsMountConfigured: cifsMountConfigured,
          davBrowserConfigured: davBrowserConfigured,
          ftpSaveSyncConfigured: ftpSaveSyncConfigured,
          ftpSaveSyncServiceEnabled: ftpSaveSyncServiceEnabled,
          staticWallpaperSaved: staticWallpaperSaved,
          staticWallpaperActive: staticWallpaperActive,
          syncthingStartOnBootEnabled: syncthingStartOnBootEnabled,
          syncthingRunning: syncthingRunning,
          raViewerConfigured: raViewerConfigured,
        );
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

  Future<void> _runAction(Future<void> Function() action) async {
    if (_isActionBusy) return;

    setState(() {
      _isActionBusy = true;
    });

    try {
      await action();
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
        });
      }
    }
  }

  Future<void> _runTaskScreen({
    required String title,
    required String runningLabel,
    required String completedLabel,
    required ScriptTaskRunner taskRunner,
    bool allowReconnectAfterDisconnect = false,
    String reconnectingLabel = '',
    String reconnectedLabel = '',
    String reconnectFailedLabel = '',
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
                    allowReconnectAfterDisconnect: allowReconnectAfterDisconnect,
                    reconnectingLabel: reconnectingLabel,
                    reconnectedLabel: reconnectedLabel,
                    reconnectFailedLabel: reconnectFailedLabel,
                    taskRunner: taskRunner,
                  ),
                ),
              ) ??
          false;

      if (!mounted) return;

      await _refreshScriptStates();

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

  Future<void> _openUpdateAllConfig() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runAction(() async {
      try {
        await _updateAllActions.ensureBootstrap();

        if (!mounted) return;

        await Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const UpdateAllConfigScreen(),
          ),
        );

        await _refreshScriptStates();
      } catch (e) {
        _showMessage('Could not prepare update_all configuration files.\n$e');
      }
    });
  }

  Future<void> _installUpdateAll() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: 'Install update_all',
      runningLabel: 'Installing update_all...',
      completedLabel: 'update_all installed successfully.',
      taskRunner: _updateAllActions.install,
    );
  }

  Future<void> _runUpdateAll() async {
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
    if (!_connectionService.isConnected || _isBusy) return;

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

  Future<void> _uninstallUpdateAll() async {
    if (!_connectionService.isConnected) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall update_all'),
                content: const Text('Are you sure you want to remove update_all?'),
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
            ) ??
            false;

    if (!confirmed) return;

    await _runAction(() async {
      final result = await _connectionService.runCommand(
        'rm -f /media/fat/Scripts/update_all.sh',
      );

      if (result.success) {
        await _refreshScriptStates();
        _showMessage('update_all removed.');
      } else {
        _showMessage(result.message);
      }
    });
  }

  Future<void> _installZaparoo() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: 'Install Zaparoo',
      runningLabel: 'Installing Zaparoo...',
      completedLabel: 'Zaparoo installed successfully.',
      taskRunner: _zaparooActions.install,
    );
  }

  Future<void> _enableZaparooService() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: 'Enable Zaparoo Service',
      runningLabel: 'Enabling Zaparoo startup service...',
      completedLabel: 'Zaparoo service enabled.',
      taskRunner: _zaparooActions.enableService,
    );
  }

  Future<void> _uninstallZaparoo() async {
    if (!_connectionService.isConnected) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall Zaparoo'),
                content: const Text(
                  'Are you sure you want to remove Zaparoo?\n\nThis matches the desktop app and removes:\n- /media/fat/Scripts/zaparoo.sh\n- /media/fat/zaparoo',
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
            ) ??
            false;

    if (!confirmed) return;

    await _runAction(() async {
      final result = await _connectionService.runCommand(
        'rm -f /media/fat/Scripts/zaparoo.sh && rm -rf /media/fat/zaparoo',
      );

      if (result.success) {
        await _refreshScriptStates();
        _showMessage('Zaparoo removed.');
      } else {
        _showMessage(result.message);
      }
    });
  }

  Future<void> _installMigrateSd() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final proceed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Install migrate_sd'),
                content: const Text(
                  "This tool installs the 'migrate_sd' script on your MiSTer.\n\n"
                  'Important:\n'
                  'The migration process must be started directly on the MiSTer\n'
                  'from the Scripts menu.\n\n'
                  'This app only installs the script, it does not run the migration.\n\n'
                  'Install the script now?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Install'),
                  ),
                ],
              ),
            ) ??
            false;

    if (!proceed) return;

    await _runTaskScreen(
      title: 'Install migrate_sd',
      runningLabel: 'Installing migrate_sd...',
      completedLabel: 'migrate_sd installed successfully.',
      taskRunner: _migrateSdActions.install,
    );
  }

  Future<void> _uninstallMigrateSd() async {
    if (!_connectionService.isConnected) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall migrate_sd'),
                content: const Text('Are you sure you want to remove migrate_sd?'),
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
            ) ??
            false;

    if (!confirmed) return;

    await _runAction(() async {
      final result = await _connectionService.runCommand(
        'rm -f /media/fat/Scripts/migrate_sd.sh',
      );

      if (result.success) {
        await _refreshScriptStates();
        _showMessage('migrate_sd removed.');
      } else {
        _showMessage(result.message);
      }
    });
  }

  Future<void> _installCifsMount() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: 'Install cifs_mount',
      runningLabel: 'Installing cifs_mount...',
      completedLabel: 'cifs_mount installed successfully.',
      taskRunner: _cifsMountActions.install,
    );
  }

  Future<void> _configureCifsMount() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runAction(() async {
      final saved =
          await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => const CifsMountConfigScreen(),
                ),
              ) ??
          false;

      if (!mounted) return;

      if (saved) {
        await _refreshScriptStates();
        _showMessage('cifs_mount configuration saved.');
      }
    });
  }

  Future<void> _mountCifsMount() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: 'Mount CIFS Share',
      runningLabel: 'Mounting CIFS share...',
      completedLabel: 'CIFS share mount command completed.',
      taskRunner: _cifsMountActions.mount,
    );
  }

  Future<void> _unmountCifsMount() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: 'Unmount CIFS Share',
      runningLabel: 'Unmounting CIFS share...',
      completedLabel: 'CIFS share unmount command completed.',
      taskRunner: _cifsMountActions.unmount,
    );
  }

  Future<void> _removeCifsConfig() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Remove cifs_mount Config'),
                content: const Text(
                  'Are you sure you want to remove the cifs_mount configuration?',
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
      title: 'Remove cifs_mount Config',
      runningLabel: 'Removing cifs_mount configuration...',
      completedLabel: 'cifs_mount configuration removed.',
      taskRunner: _cifsMountActions.removeConfig,
    );
  }

  Future<void> _uninstallCifsMount() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall cifs_mount'),
                content: const Text(
                  'Are you sure you want to remove cifs_mount?\n\n'
                  'This removes:\n'
                  '- /media/fat/Scripts/cifs_mount.sh\n'
                  '- /media/fat/Scripts/cifs_umount.sh\n\n'
                  'The configuration file is not removed automatically.',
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
            ) ??
            false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall cifs_mount',
      runningLabel: 'Removing cifs_mount scripts...',
      completedLabel: 'cifs_mount removed.',
      taskRunner: _cifsMountActions.uninstall,
    );
  }

  Future<void> _installAutoTime() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final proceed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Install auto_time'),
                content: const Text(
                  "This tool installs the 'auto_time' script on your MiSTer.\n\n"
                  'Important:\n'
                  'The script must be started directly on the MiSTer\n'
                  'from the Scripts menu.\n\n'
                  'This app only installs the script, it does not run it.\n\n'
                  'Install the script now?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Install'),
                  ),
                ],
              ),
            ) ??
            false;

    if (!proceed) return;

    await _runTaskScreen(
      title: 'Install auto_time',
      runningLabel: 'Installing auto_time...',
      completedLabel: 'auto_time installed successfully.',
      taskRunner: _autoTimeActions.install,
    );
  }

  Future<void> _uninstallAutoTime() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall auto_time'),
                content: const Text('Are you sure you want to remove auto_time?'),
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
            ) ??
            false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall auto_time',
      runningLabel: 'Removing auto_time...',
      completedLabel: 'auto_time removed.',
      taskRunner: _autoTimeActions.uninstall,
    );
  }


  Future<void> _installCdGameOrganizer() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final proceed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Install cd_game_organizer'),
                content: const Text(
                  "This tool installs the 'cd_game_organizer' script on your MiSTer.\n\n"
                  'Important:\n'
                  'The script must be started directly on the MiSTer from the Scripts menu.\n\n'
                  'Install the script now?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Install'),
                  ),
                ],
              ),
            ) ??
            false;

    if (!proceed) return;

    await _runTaskScreen(
      title: 'Install cd_game_organizer',
      runningLabel: 'Installing cd_game_organizer...',
      completedLabel: 'cd_game_organizer installed successfully.',
      taskRunner: _cdGameOrganizerActions.install,
    );
  }

  Future<void> _uninstallCdGameOrganizer() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall cd_game_organizer'),
                content: const Text(
                  'Are you sure you want to remove cd_game_organizer?',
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
            ) ??
            false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall cd_game_organizer',
      runningLabel: 'Removing cd_game_organizer...',
      completedLabel: 'cd_game_organizer removed.',
      taskRunner: _cdGameOrganizerActions.uninstall,
    );
  }

  Future<void> _installDavBrowser() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final proceed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Install dav_browser'),
                content: const Text(
                  "This tool installs the 'dav_browser' script on your MiSTer.\n\n"
                  'Important:\n'
                  'The script must be started directly on the MiSTer\n'
                  'from the Scripts menu.\n\n'
                  'This app installs and configures the script, but does not run it.\n\n'
                  'Install the script now?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Install'),
                  ),
                ],
              ),
            ) ??
            false;

    if (!proceed) return;

    await _runTaskScreen(
      title: 'Install dav_browser',
      runningLabel: 'Installing dav_browser...',
      completedLabel: 'dav_browser installed successfully.',
      taskRunner: _davBrowserActions.install,
    );
  }

  Future<void> _configureDavBrowser() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runAction(() async {
      final saved =
          await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => const DavBrowserConfigScreen(),
                ),
              ) ??
          false;

      if (!mounted) return;

      if (saved) {
        await _refreshScriptStates();
        _showMessage('dav_browser configuration saved.');
      }
    });
  }

  Future<void> _removeDavBrowserConfig() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Remove dav_browser Config'),
                content: const Text(
                  'Are you sure you want to remove the dav_browser configuration?',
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
      title: 'Remove dav_browser Config',
      runningLabel: 'Removing dav_browser configuration...',
      completedLabel: 'dav_browser configuration removed.',
      taskRunner: _davBrowserActions.removeConfig,
    );
  }

  Future<void> _uninstallDavBrowser() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall dav_browser'),
                content: const Text(
                  'Are you sure you want to remove dav_browser?\n\n'
                  'This removes:\n'
                  '- /media/fat/Scripts/dav_browser.sh\n'
                  '- /media/fat/Scripts/.config/dav_browser',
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
            ) ??
            false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall dav_browser',
      runningLabel: 'Removing dav_browser...',
      completedLabel: 'dav_browser removed.',
      taskRunner: _davBrowserActions.uninstall,
    );
  }

  Future<void> _installFtpSaveSync() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final proceed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Install ftp_save_sync'),
                content: const Text(
                  "This tool installs the 'ftp_save_sync' script on your MiSTer.\n\n"
                  'Important:\n'
                  'This app installs and configures the script, but does not manually run sync jobs.\n\n'
                  'The service can later be enabled to start automatically on boot.\n\n'
                  'Install the script now?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Install'),
                  ),
                ],
              ),
            ) ??
            false;

    if (!proceed) return;

    await _runTaskScreen(
      title: 'Install ftp_save_sync',
      runningLabel: 'Installing ftp_save_sync...',
      completedLabel: 'ftp_save_sync installed successfully.',
      taskRunner: _ftpSaveSyncActions.install,
    );
  }

  Future<void> _configureFtpSaveSync() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runAction(() async {
      final saved =
          await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => const FtpSaveSyncConfigScreen(),
                ),
              ) ??
          false;

      if (!mounted) return;

      if (saved) {
        await _refreshScriptStates();
        _showMessage('ftp_save_sync configuration saved.');
      }
    });
  }

  Future<void> _enableFtpSaveSyncService() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Enable ftp_save_sync Service'),
                content: const Text(
                  'This will enable ftp_save_sync to start automatically on boot.\n\nContinue?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Enable'),
                  ),
                ],
              ),
            ) ??
            false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Enable ftp_save_sync Service',
      runningLabel: 'Enabling ftp_save_sync service...',
      completedLabel:
          'ftp_save_sync service enabled.\nPlease reboot your MiSTer.',
      taskRunner: _ftpSaveSyncActions.enableService,
    );
  }

  Future<void> _disableFtpSaveSyncService() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Disable ftp_save_sync Service'),
                content: const Text(
                  'This will remove the ftp_save_sync startup entry from user-startup.sh.\n\nContinue?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Disable'),
                  ),
                ],
              ),
            ) ??
            false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Disable ftp_save_sync Service',
      runningLabel: 'Disabling ftp_save_sync service...',
      completedLabel: 'ftp_save_sync service disabled.',
      taskRunner: _ftpSaveSyncActions.disableService,
    );
  }

  Future<void> _removeFtpSaveSyncConfig() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Remove ftp_save_sync Config'),
                content: const Text('Delete ftp_save_sync configuration?'),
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
      title: 'Remove ftp_save_sync Config',
      runningLabel: 'Removing ftp_save_sync configuration...',
      completedLabel: 'ftp_save_sync configuration removed.',
      taskRunner: _ftpSaveSyncActions.removeConfig,
    );
  }

  Future<void> _uninstallFtpSaveSync() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall ftp_save_sync'),
                content: const Text(
                  'This will uninstall ftp_save_sync, remove its config folder, and disable its startup service.\n\nContinue?',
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
            ) ??
            false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall ftp_save_sync',
      runningLabel: 'Uninstalling ftp_save_sync...',
      completedLabel: 'ftp_save_sync removed.',
      taskRunner: _ftpSaveSyncActions.uninstall,
    );
  }

  Future<void> _installStaticWallpaper() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final proceed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Install static_wallpaper'),
                content: const Text(
                  "This tool installs the 'static_wallpaper' script on your MiSTer.\n\n"
                  'Important:\n'
                  'The script must be started directly on the MiSTer\n'
                  'from the Scripts menu.\n\n'
                  'This app installs the script, while setting and removing the active static wallpaper is handled from the Wallpapers tab.\n\n'
                  'Install the script now?',
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.of(context).pop(true),
                    child: const Text('Install'),
                  ),
                ],
              ),
            ) ??
            false;

    if (!proceed) return;

    await _runTaskScreen(
      title: 'Install static_wallpaper',
      runningLabel: 'Installing static_wallpaper...',
      completedLabel:
          'Script installed successfully.\n\nYou can run it from the MiSTer Scripts menu.',
      taskRunner: _staticWallpaperActions.install,
    );
  }

  Future<void> _uninstallStaticWallpaper() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall static_wallpaper'),
                content: const Text(
                  'Are you sure you want to remove static_wallpaper?\n\n'
                  'This removes:\n'
                  '- /media/fat/Scripts/static_wallpaper.sh\n'
                  '- /media/fat/Scripts/.config/static_wallpaper\n'
                  '- /media/fat/menu.jpg\n'
                  '- /media/fat/menu.png',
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
            ) ??
            false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall static_wallpaper',
      runningLabel: 'Removing static_wallpaper...',
      completedLabel: 'static_wallpaper removed.',
      taskRunner: _staticWallpaperActions.uninstall,
    );
  }


  Future<void> _installSyncthing() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: 'Install Syncthing',
      runningLabel: 'Installing Syncthing...',
      completedLabel: 'Syncthing installed successfully.',
      taskRunner: _syncthingActions.install,
    );
  }

  Future<void> _enableSyncthingStartOnBoot() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: 'Enable Syncthing Start on Boot',
      runningLabel: 'Enabling Syncthing start on boot...',
      completedLabel: 'Syncthing start on boot enabled.',
      taskRunner: _syncthingActions.enableStartOnBoot,
    );
  }

  Future<void> _disableSyncthingStartOnBoot() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: 'Disable Syncthing Start on Boot',
      runningLabel: 'Disabling Syncthing start on boot...',
      completedLabel: 'Syncthing start on boot disabled.',
      taskRunner: _syncthingActions.disableStartOnBoot,
    );
  }

  Future<void> _openSyncthingWebConfig() async {
    final host = _connectionService.connectedHost;
    if (host == null || host.isEmpty) return;

    final uri = Uri.parse('http://$host:8384');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _uninstallSyncthing() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall Syncthing'),
                content: const Text(
                  'This will stop Syncthing, remove its startup entry, and remove its script/config folder.\n\nContinue?',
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
            ) ??
            false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall Syncthing',
      runningLabel: 'Uninstalling Syncthing...',
      completedLabel: 'Syncthing removed.',
      taskRunner: _syncthingActions.uninstall,
    );
  }

  Future<void> _installRaViewer() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runTaskScreen(
      title: 'Install RA Viewer',
      runningLabel: 'Installing RA Viewer...',
      completedLabel: 'RA Viewer installed successfully.',
      taskRunner: _raViewerActions.install,
    );
  }

  Future<void> _editRaViewerConfig() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runAction(() async {
      final config = await _raViewerActions.loadConfig();
      if (!mounted) return;

      final usernameController = TextEditingController(text: config.username);
      final apiKeyController = TextEditingController(text: config.apiKey);

      final saved =
          await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: const Text('RA Viewer Config'),
                  content: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: usernameController,
                        decoration: const InputDecoration(
                          labelText: 'RetroAchievements username',
                        ),
                      ),
                      TextField(
                        controller: apiKeyController,
                        decoration: const InputDecoration(
                          labelText: 'RetroAchievements API key',
                        ),
                      ),
                    ],
                  ),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(false),
                      child: const Text('Cancel'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(true),
                      child: const Text('Save'),
                    ),
                  ],
                ),
              ) ??
              false;

      if (!saved) return;

      await _raViewerActions.saveConfig(
        RaViewerConfig(
          username: usernameController.text,
          apiKey: apiKeyController.text,
        ),
      );

      if (!mounted) return;
      await _refreshScriptStates();
      _showMessage('RA Viewer config saved.');
    });
  }

  Future<void> _uninstallRaViewer() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: const Text('Uninstall RA Viewer'),
                content: const Text(
                  'Are you sure you want to remove RA Viewer and its config folder?',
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
            ) ??
            false;

    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall RA Viewer',
      runningLabel: 'Removing RA Viewer...',
      completedLabel: 'RA Viewer removed.',
      taskRunner: _raViewerActions.uninstall,
    );
  }

  String _statusTextForScript(String key, bool installed) {
    if (key == 'update_all') {
      if (!installed) return 'Not installed';
      return _status.updateAllInitialized ? 'Configured' : 'Installed';
    }

    if (key == 'zaparoo') {
      if (!installed) return 'Not installed';
      return _status.zaparooServiceEnabled
          ? 'Installed, service enabled'
          : 'Installed, service disabled';
    }

    if (key == 'cifs_mount') {
      if (!installed) return 'Not installed';
      return _status.cifsMountConfigured
          ? 'Configured'
          : 'Installed, not configured';
    }

    if (key == 'cd_game_organizer') {
      return installed ? 'Installed' : 'Not installed';
    }

    if (key == 'dav_browser') {
      if (!installed) return 'Not installed';
      return _status.davBrowserConfigured
          ? 'Configured'
          : 'Installed, not configured';
    }

    if (key == 'ftp_save_sync') {
      if (!installed) return 'Not installed';
      if (!_status.ftpSaveSyncConfigured) return 'Installed, not configured';
      return _status.ftpSaveSyncServiceEnabled
          ? 'Configured, service enabled'
          : 'Configured, service disabled';
    }

    if (key == 'syncthing') {
      if (!installed) return 'Not installed';
      if (_status.syncthingRunning && _status.syncthingStartOnBootEnabled) {
        return 'Installed, running, start on boot enabled';
      }
      if (_status.syncthingRunning) return 'Installed, running';
      if (_status.syncthingStartOnBootEnabled) {
        return 'Installed, start on boot enabled';
      }
      return 'Installed';
    }

    if (key == 'ra_viewer') {
      if (!installed) return 'Not installed';
      return _status.raViewerConfigured
          ? 'Installed, configured'
          : 'Installed, not configured';
    }

    if (key == 'static_wallpaper') {
      if (!installed) return 'Not installed';
      if (_status.staticWallpaperActive) return 'Installed, wallpaper active';
      if (_status.staticWallpaperSaved) return 'Installed, selection saved';
      return 'Installed';
    }

    return installed ? 'Installed' : 'Not installed';
  }

  List<ScriptAction> _buildActionsForScript(
    ScriptDefinition script,
    bool installed,
    bool isConnected,
  ) {
    if (script.key == 'update_all') {
      return [
        ScriptAction(
          label: installed ? 'Run' : 'Install',
          onPressed: !isConnected || _isBusy
              ? null
              : installed
                  ? _runUpdateAll
                  : _installUpdateAll,
          primary: true,
        ),
        ScriptAction(
          label: 'Configure',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _openUpdateAllConfig,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _uninstallUpdateAll,
        ),
      ];
    }

    if (script.key == 'zaparoo') {
      return [
        ScriptAction(
          label: installed ? 'Installed' : 'Install',
          onPressed:
              !isConnected || _isBusy || installed ? null : _installZaparoo,
          primary: true,
        ),
        ScriptAction(
          label: _status.zaparooServiceEnabled
              ? 'Service Enabled'
              : 'Enable Service',
          onPressed: !isConnected ||
                  !installed ||
                  _isBusy ||
                  _status.zaparooServiceEnabled
              ? null
              : _enableZaparooService,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed:
              !isConnected || !installed || _isBusy ? null : _uninstallZaparoo,
        ),
      ];
    }

    if (script.key == 'migrate_sd') {
      return [
        ScriptAction(
          label: installed ? 'Installed' : 'Install',
          onPressed:
              !isConnected || _isBusy || installed ? null : _installMigrateSd,
          primary: true,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _uninstallMigrateSd,
        ),
      ];
    }

    if (script.key == 'cifs_mount') {
      return [
        ScriptAction(
          label: installed ? 'Installed' : 'Install',
          onPressed:
              !isConnected || _isBusy || installed ? null : _installCifsMount,
          primary: true,
        ),
        ScriptAction(
          label: _status.cifsMountConfigured ? 'Reconfigure' : 'Configure',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _configureCifsMount,
        ),
        ScriptAction(
          label: 'Mount',
          onPressed: !isConnected ||
                  !installed ||
                  !_status.cifsMountConfigured ||
                  _isBusy
              ? null
              : _mountCifsMount,
        ),
        ScriptAction(
          label: 'Unmount',
          onPressed: !isConnected ||
                  !installed ||
                  !_status.cifsMountConfigured ||
                  _isBusy
              ? null
              : _unmountCifsMount,
        ),
        ScriptAction(
          label: 'Remove Config',
          onPressed: !isConnected ||
                  !installed ||
                  !_status.cifsMountConfigured ||
                  _isBusy
              ? null
              : _removeCifsConfig,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _uninstallCifsMount,
        ),
      ];
    }

    if (script.key == 'auto_time') {
      return [
        ScriptAction(
          label: installed ? 'Installed' : 'Install',
          onPressed:
              !isConnected || _isBusy || installed ? null : _installAutoTime,
          primary: true,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed:
              !isConnected || !installed || _isBusy ? null : _uninstallAutoTime,
        ),
      ];
    }


    if (script.key == 'cd_game_organizer') {
      return [
        ScriptAction(
          label: installed ? 'Installed' : 'Install',
          onPressed: !isConnected || _isBusy || installed
              ? null
              : _installCdGameOrganizer,
          primary: true,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _uninstallCdGameOrganizer,
        ),
      ];
    }

    if (script.key == 'dav_browser') {
      return [
        ScriptAction(
          label: installed ? 'Installed' : 'Install',
          onPressed: !isConnected || _isBusy || installed
              ? null
              : _installDavBrowser,
          primary: true,
        ),
        ScriptAction(
          label: _status.davBrowserConfigured ? 'Reconfigure' : 'Configure',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _configureDavBrowser,
        ),
        ScriptAction(
          label: 'Remove Config',
          onPressed: !isConnected ||
                  !installed ||
                  !_status.davBrowserConfigured ||
                  _isBusy
              ? null
              : _removeDavBrowserConfig,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _uninstallDavBrowser,
        ),
      ];
    }

    if (script.key == 'ftp_save_sync') {
      return [
        ScriptAction(
          label: installed ? 'Installed' : 'Install',
          onPressed: !isConnected || _isBusy || installed
              ? null
              : _installFtpSaveSync,
          primary: true,
        ),
        ScriptAction(
          label: _status.ftpSaveSyncConfigured ? 'Reconfigure' : 'Configure',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _configureFtpSaveSync,
        ),
        ScriptAction(
          label: _status.ftpSaveSyncServiceEnabled
              ? 'Service Enabled'
              : 'Enable Service',
          onPressed: !isConnected ||
                  !installed ||
                  !_status.ftpSaveSyncConfigured ||
                  _isBusy ||
                  _status.ftpSaveSyncServiceEnabled
              ? null
              : _enableFtpSaveSyncService,
        ),
        ScriptAction(
          label: 'Disable Service',
          onPressed: !isConnected ||
                  !installed ||
                  !_status.ftpSaveSyncConfigured ||
                  _isBusy ||
                  !_status.ftpSaveSyncServiceEnabled
              ? null
              : _disableFtpSaveSyncService,
        ),
        ScriptAction(
          label: 'Remove Config',
          onPressed: !isConnected ||
                  !installed ||
                  !_status.ftpSaveSyncConfigured ||
                  _isBusy
              ? null
              : _removeFtpSaveSyncConfig,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _uninstallFtpSaveSync,
        ),
      ];
    }


    if (script.key == 'syncthing') {
      return [
        ScriptAction(
          label: installed ? 'Installed' : 'Install',
          onPressed:
              !isConnected || _isBusy || installed ? null : _installSyncthing,
          primary: true,
        ),
        ScriptAction(
          label: _status.syncthingStartOnBootEnabled
              ? 'Start on Boot Enabled'
              : 'Enable Start on Boot',
          onPressed: !isConnected ||
                  !installed ||
                  _isBusy ||
                  _status.syncthingStartOnBootEnabled
              ? null
              : _enableSyncthingStartOnBoot,
        ),
        ScriptAction(
          label: 'Disable Start on Boot',
          onPressed: !isConnected ||
                  !installed ||
                  _isBusy ||
                  !_status.syncthingStartOnBootEnabled
              ? null
              : _disableSyncthingStartOnBoot,
        ),
        ScriptAction(
          label: 'Open Web Config',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _openSyncthingWebConfig,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _uninstallSyncthing,
        ),
      ];
    }

    if (script.key == 'ra_viewer') {
      return [
        ScriptAction(
          label: installed ? 'Installed' : 'Install',
          onPressed:
              !isConnected || _isBusy || installed ? null : _installRaViewer,
          primary: true,
        ),
        ScriptAction(
          label: 'Edit Config',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _editRaViewerConfig,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _uninstallRaViewer,
        ),
      ];
    }

    if (script.key == 'static_wallpaper') {
      return [
        ScriptAction(
          label: installed ? 'Installed' : 'Install',
          onPressed: !isConnected || _isBusy || installed
              ? null
              : _installStaticWallpaper,
          primary: true,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed: !isConnected || !installed || _isBusy
              ? null
              : _uninstallStaticWallpaper,
        ),
      ];
    }

    return const [];
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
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
            leading: const Icon(Icons.terminal),
            title: const Text('Scripts Status'),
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
        ),
        const SizedBox(height: 16),
        if (_isLoading)
          const Center(
            child: Padding(
              padding: EdgeInsets.symmetric(vertical: 24.0),
              child: CircularProgressIndicator(),
            ),
          )
        else
          ...scriptDefinitions.map((script) {
            final installed = _status.installedStates[script.key] ?? false;

            return Padding(
              padding: const EdgeInsets.only(bottom: 12.0),
              child: ScriptCard(
                title: script.title,
                description: script.description,
                statusText: _statusTextForScript(script.key, installed),
                installed: installed,
                actions: _buildActionsForScript(
                  script,
                  installed,
                  isConnected,
                ),
              ),
            );
          }),
      ],
    );
  }
}