import '../services/mister_emby_service.dart';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../features/install_center/install_center_models.dart';
import '../features/install_center/install_center_service.dart';
import '../features/scripts/actions/ra_viewer_actions.dart';
import '../features/scripts/actions/extras_actions.dart';
import '../services/connection_service.dart';
import '../widgets/script_card.dart';
import 'cifs_mount_config_screen.dart';
import 'collection_launcher_manager_screen.dart';
import 'mister_hifi_smb_screen.dart';
import 'mister_hifi_radio_screen.dart';
import 'dav_browser_config_screen.dart';
import 'ftp_save_sync_config_screen.dart';
import 'script_task_log_screen.dart';
import 'update_all_config_screen.dart';

class InstallCenterItemScreen extends StatefulWidget {
  final InstallCenterItem item;
  final InstallCenterCatalog catalog;
  final InstallCenterStatus? initialStatus;
  final String imageUrl;
  final InstallCenterService installCenterService;
  final ConnectionService connectionService;
  final ValueChanged<InstallCenterStatus>? onStatusChanged;

  const InstallCenterItemScreen({
    super.key,
    required this.item,
    required this.catalog,
    required this.initialStatus,
    required this.imageUrl,
    required this.installCenterService,
    required this.connectionService,
    this.onStatusChanged,
  });

  @override
  State<InstallCenterItemScreen> createState() =>
      _InstallCenterItemScreenState();
}

class _InstallCenterItemScreenState extends State<InstallCenterItemScreen> {
  InstallCenterStatus? _status;
  bool _isRefreshing = false;
  bool _isActionBusy = false;
  bool _changed = false;
  String? _selectedRomInstallPath;

  bool get _isBusy => _isRefreshing || _isActionBusy;

  @override
  void initState() {
    super.initState();
    _status = widget.initialStatus;
    _selectedRomInstallPath = _romInitialPath();
    // Opening an item should be immediate. Update checks remain available from
    // the toolbar and the explicit "Check for Updates" action.
    _refreshStatus();
  }

  Future<void> _refreshStatus({bool checkLatest = false}) async {
    if (_isRefreshing) return;
    setState(() => _isRefreshing = true);
    try {
      final status = await widget.installCenterService.checkStatus(
        widget.item,
        checkLatest: checkLatest,
      );
      if (!mounted) return;
      setState(() {
        _status = status;
        if (widget.item.type == 'rom' && status.installPath.isNotEmpty) {
          _selectedRomInstallPath = status.installPath;
        }
      });
      widget.onStatusChanged?.call(status);
      if (checkLatest && status.latestError.trim().isNotEmpty) {
        _showMessage(status.latestError);
      }
    } finally {
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  Future<void> _installOrUpdate({String? wallpaperVariant}) async {
    if (!widget.connectionService.isConnected || _isBusy) return;

    final status = _status;
    final isUpdate = status?.updateAvailable == true;
    if (widget.item.handler == 'cifs_mount' &&
        isUpdate &&
        status?.extra['cifs_migration_available'] == true &&
        !await _migrateCifsConfiguration(beforeUpdate: true)) {
      return;
    }
    final labels = _installLabels(
      isUpdate: isUpdate,
      wallpaperVariant: wallpaperVariant,
    );

    await _runTaskScreen(
      title: labels.title,
      runningLabel: labels.running,
      completedLabel: labels.completed,
      promptRecipeReboot: widget.installCenterService.requiresRecipeReboot(widget.item),
      allowReconnectAfterDisconnect: widget.installCenterService.usesDownloader(
        widget.item,
      ),
      reconnectingLabel: 'MiSTer may be rebooting, trying to reconnect...',
      reconnectedLabel: 'MiSTer reconnected.',
      reconnectFailedLabel: 'MiSTer did not reconnect automatically.',
      taskRunner: (onLogLine) {
        if (widget.item.type == 'wallpaper_pack') {
          return widget.installCenterService.installWallpaperVariant(
            widget.item,
            wallpaperVariant,
            onLogLine,
          );
        }
        return widget.installCenterService.installOrUpdate(
          widget.item,
          onLogLine,
          romInstallPath: widget.item.type == 'rom'
              ? _selectedRomInstallPath
              : null,
        );
      },
    );
  }

  Future<bool> _migrateCifsConfiguration({bool beforeUpdate = false}) async {
    final confirmed = await _confirm(
      title: 'Migrate CIFS Configuration',
      message:
          'CIFS settings were found inside cifs_mount.sh, but cifs_mount.ini does not exist.\n\n'
          'Migrate these settings to cifs_mount.ini now?'
          '${beforeUpdate ? '\n\nThe scripts will only be updated after the migration succeeds.' : ''}',
      actionLabel: 'Migrate',
    );
    if (!confirmed) return false;

    try {
      final migrated = await widget.installCenterService
          .migrateCifsConfiguration();
      if (!mounted) return migrated;
      if (!migrated) {
        _showMessage('No embedded CIFS configuration was migrated.');
        return false;
      }
      _changed = true;
      await _refreshStatus();
      if (!beforeUpdate) {
        _showMessage('CIFS settings were saved to cifs_mount.ini.');
      }
      return true;
    } catch (error) {
      _showMessage('Could not migrate CIFS configuration: $error');
      return false;
    }
  }

  Future<void> _uninstall() async {
    if (!widget.connectionService.isConnected || _isBusy) return;

    final confirmed = await _confirmUninstall();
    if (!confirmed) return;

    final labels = _uninstallLabels();
    await _runTaskScreen(
      title: labels.title,
      runningLabel: labels.running,
      completedLabel: labels.completed,
      promptRecipeReboot: widget.installCenterService.requiresRecipeReboot(widget.item, uninstall: true),
      allowReconnectAfterDisconnect: widget.installCenterService.usesDownloader(
        widget.item,
      ),
      reconnectingLabel: 'MiSTer may be rebooting, trying to reconnect...',
      reconnectedLabel: 'MiSTer reconnected.',
      reconnectFailedLabel: 'MiSTer did not reconnect automatically.',
      taskRunner: (onLogLine) {
        return widget.installCenterService.uninstall(widget.item, onLogLine);
      },
    );
    if (!mounted ||
        !widget.installCenterService.takeDownloaderMissingDrivesError())
      return;
    final force =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('External drive not connected'),
            content: const Text(
              'Downloader found installed files on a drive that is not connected. Reconnect the drive and retry to remove everything, or continue without that drive.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Reconnect and Retry'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Continue Without Drive'),
              ),
            ],
          ),
        ) ??
        false;
    if (!force || !mounted) return;
    await _runTaskScreen(
      title: '${labels.title} (Force)',
      runningLabel: labels.running,
      completedLabel: labels.completed,
      promptRecipeReboot: widget.installCenterService.requiresRecipeReboot(widget.item, uninstall: true),
      taskRunner: (onLogLine) => widget.installCenterService.uninstall(
        widget.item,
        onLogLine,
        forceDownloader: true,
      ),
    );
  }

  Future<void> _toggleAutoDiscDetection() async {
    if (!widget.connectionService.isConnected || _isBusy) return;
    final extra = _status?.extra ?? const <String, dynamic>{};
    final enabled = extra['auto_disc_detection_enabled'] == true;
    if (!enabled) {
      final current = (extra['auto_disc_detection_current_main'] ?? '')
          .toString()
          .trim();
      if (current.isNotEmpty &&
          !RegExp(
            r'^main\s*=\s*MiSTer_Physical-CD(?:\s*[;#].*)?$',
            caseSensitive: false,
          ).hasMatch(current)) {
        final replace = await _confirm(
          title: 'Replace Existing Menu Setting?',
          message:
              '''Auto Disc Detection requires replacing the current setting:

$current

Replace it with main=MiSTer_Physical-CD?''',
          actionLabel: 'Replace',
        );
        if (!replace) return;
      }
    }

    setState(() => _isActionBusy = true);
    try {
      await widget.installCenterService.setAutoDiscDetectionEnabled(!enabled);
      _changed = true;
      await _refreshStatus();
    } catch (e) {
      _showMessage(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _isActionBusy = false);
    }
  }

  Future<void> _uploadMisterQuakePaks() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: const ['pak', 'PAK'],
    );
    if (result == null) return;
    final paths = result.files
        .map((file) => file.path)
        .whereType<String>()
        .where((path) {
          final name = path.split(RegExp(r'[/\\]')).last.toUpperCase();
          return name == 'PAK0.PAK' || name == 'PAK1.PAK';
        })
        .toList();
    if (paths.isEmpty) {
      _showMessage('Select PAK0.PAK and optionally PAK1.PAK.');
      return;
    }
    await _runTaskScreen(
      title: 'Upload MiSTer Quake PAK Files',
      runningLabel: 'Uploading PAK files...',
      completedLabel: 'PAK files uploaded successfully.',
      taskRunner: (onLogLine) =>
          widget.installCenterService.uploadMisterQuakePaks(paths, onLogLine),
    );
  }

  Future<void> _uploadDreamsterBios() async {
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: const ['bin'],
    );
    if (result == null) return;
    final paths = result.files
        .map((file) => file.path)
        .whereType<String>()
        .where((path) {
          final name = path.split(RegExp(r'[/\\]')).last.toLowerCase();
          return name == 'dc_boot.bin' || name == 'dc_flash.bin';
        })
        .toList();
    if (paths.isEmpty) {
      _showMessage('Select dc_boot.bin and dc_flash.bin.');
      return;
    }
    await _runTaskScreen(
      title: 'Upload DreamSTer BIOS Files',
      runningLabel: 'Uploading BIOS files...',
      completedLabel: 'DreamSTer BIOS files uploaded successfully.',
      taskRunner: (log) =>
          widget.installCenterService.uploadDreamsterBios(paths, log),
    );
  }

  Future<void> _uploadMisterDuke3dGrp() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['grp', 'GRP'],
    );
    final path = result?.files.single.path;
    if (path == null) return;
    if (path.split(RegExp(r'[/\\]')).last.toLowerCase() != 'duke3d.grp') {
      _showMessage('Select a file named DUKE3D.GRP.');
      return;
    }
    await _runTaskScreen(
      title: 'Upload DUKE3D.GRP',
      runningLabel: 'Uploading DUKE3D.GRP...',
      completedLabel: 'DUKE3D.GRP uploaded successfully.',
      taskRunner: (log) =>
          widget.installCenterService.uploadMisterDuke3dGrp(path, log),
    );
  }

  Future<void> _runScriptAction(
    String action, {
    required String title,
    required String runningLabel,
    required String completedLabel,
    bool allowReconnectAfterDisconnect = false,
  }) async {
    await _runTaskScreen(
      title: title,
      runningLabel: runningLabel,
      completedLabel: completedLabel,
      allowReconnectAfterDisconnect: allowReconnectAfterDisconnect,
      reconnectingLabel: 'MiSTer may be rebooting, trying to reconnect...',
      reconnectedLabel: 'MiSTer reconnected.',
      reconnectFailedLabel: 'MiSTer did not reconnect automatically.',
      taskRunner: (onLogLine) => widget.installCenterService.runScriptAction(
        widget.item.handler,
        action,
        onLogLine,
      ),
    );
  }

  Future<void> _runTaskScreen({
    required String title,
    required String runningLabel,
    required String completedLabel,
    required ScriptTaskRunner taskRunner,
    bool promptRecipeReboot = false,
    bool allowReconnectAfterDisconnect = false,
    String reconnectingLabel = '',
    String reconnectedLabel = '',
    String reconnectFailedLabel = '',
  }) async {
    if (!mounted) return;
    setState(() => _isActionBusy = true);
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
      _changed = true;
      await _refreshStatus();
      if (!success) {
        _showMessage('$title finished with errors.');
      } else if (mounted && promptRecipeReboot && widget.connectionService.isConnected &&
          await _confirm(title: 'Soft Reboot Required',
            message: 'A soft reboot is required to apply the changes. Return MiSTer to the menu now?',
            actionLabel: 'Soft Reboot')) {
        try {
          await widget.installCenterService.softReboot();
        } catch (e) {
          if (mounted) _showMessage('$e');
        }
      }
    } finally {
      if (mounted) setState(() => _isActionBusy = false);
    }
  }

  Future<void> _configureMisterEmby() async {
    if (_isBusy || !widget.connectionService.isConnected) return;
    setState(() => _isActionBusy = true);
    final startHost = widget.connectionService.connectedHost;
    final service = MisterEmbyService(widget.connectionService);
    final input = TextEditingController();
    try {
      final old = await service.read();
      final match = RegExp(r'^SERVER=(.*)$', multiLine: true).firstMatch(old);
      input.text = (match?.group(1) ?? '')
          .replaceAll("'", '')
          .replaceAll('"', '')
          .trim();
      if (!mounted) return;
      final value = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('MiSTerEmby Server'),
          content: TextField(
            controller: input,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'Emby server URL',
              hintText: 'http://192.168.1.10:8096',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, input.text),
              child: const Text('Save'),
            ),
          ],
        ),
      );
      if (value == null) return;
      if (startHost != widget.connectionService.connectedHost)
        throw StateError('Connection changed. Open the server settings again.');
      await service.save(old, value);
      if (mounted)
        _showMessage(
          'Server saved. Launch MiSTerEmby from Scripts, then enter its on-screen PIN at emby.media/pin.',
        );
    } catch (e) {
      if (mounted) _showMessage(e.toString());
    } finally {
      input.dispose();
      if (mounted) setState(() => _isActionBusy = false);
    }
  }

  Future<void> _configureScript() async {
    if (!widget.connectionService.isConnected || _isBusy) return;
    final handler = widget.item.handler;
    setState(() => _isActionBusy = true);
    try {
      bool changed = false;
      if (handler == 'update_all') {
        await widget.installCenterService.ensureUpdateAllBootstrap();
        if (!mounted) return;
        await Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const UpdateAllConfigScreen()),
        );
        changed = true;
      } else if (handler == 'cifs_mount') {
        changed =
            await Navigator.of(context).push<bool>(
              MaterialPageRoute(builder: (_) => const CifsMountConfigScreen()),
            ) ??
            false;
      } else if (handler == 'dav_browser') {
        changed =
            await Navigator.of(context).push<bool>(
              MaterialPageRoute(builder: (_) => const DavBrowserConfigScreen()),
            ) ??
            false;
      } else if (handler == 'ftp_save_sync') {
        changed =
            await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => const FtpSaveSyncConfigScreen(),
              ),
            ) ??
            false;
      } else if (handler == 'ra_viewer') {
        changed = await _editRaViewerConfig();
      }
      if (changed) {
        _changed = true;
        await _refreshStatus();
      }
    } catch (e) {
      _showMessage(e.toString());
    } finally {
      if (mounted) setState(() => _isActionBusy = false);
    }
  }

  Future<bool> _editRaViewerConfig() async {
    final config = await widget.installCenterService.loadRaViewerConfig();
    if (!mounted) return false;

    final usernameController = TextEditingController(text: config.username);
    final apiKeyController = TextEditingController(text: config.apiKey);
    try {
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
      if (!saved) return false;
      await widget.installCenterService.saveRaViewerConfig(
        RaViewerConfig(
          username: usernameController.text,
          apiKey: apiKeyController.text,
        ),
      );
      _showMessage('RA Viewer config saved.');
      return true;
    } finally {
      usernameController.dispose();
      apiKeyController.dispose();
    }
  }

  Future<void> _editRaCoresConfig() async {
    final config = await widget.installCenterService.readRaCoresConfig();
    if (!mounted) return;

    final usernameController = TextEditingController(text: config.username);
    final passwordController = TextEditingController(text: config.password);
    bool hardcore = (config.values['hardcore'] ?? '1') == '1';
    bool challengeShow =
        (config.values['show_challenge_show_popup'] ?? '1') == '1';
    bool challengeHide =
        (config.values['show_challenge_hide_popup'] ?? '0') == '1';
    bool progress = (config.values['show_progress_popups'] ?? '1') == '1';
    bool progressName = (config.values['show_progress_name'] ?? '1') == '1';
    bool leaderboards = (config.values['leaderboards-enabled'] ?? '1') == '1';
    bool debug = (config.values['debug'] ?? '0') == '1';

    try {
      final saved =
          await showDialog<bool>(
            context: context,
            builder: (context) => StatefulBuilder(
              builder: (context, setDialogState) => AlertDialog(
                title: const Text('RetroAchievement Cores Config'),
                content: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextField(
                        controller: usernameController,
                        decoration: const InputDecoration(
                          labelText: 'Username',
                        ),
                      ),
                      TextField(
                        controller: passwordController,
                        decoration: const InputDecoration(
                          labelText: 'Password',
                        ),
                        obscureText: true,
                      ),
                      SwitchListTile(
                        title: const Text('Hardcore'),
                        value: hardcore,
                        onChanged: (value) =>
                            setDialogState(() => hardcore = value),
                      ),
                      SwitchListTile(
                        title: const Text('Challenge show popup'),
                        value: challengeShow,
                        onChanged: (value) =>
                            setDialogState(() => challengeShow = value),
                      ),
                      SwitchListTile(
                        title: const Text('Challenge hide popup'),
                        value: challengeHide,
                        onChanged: (value) =>
                            setDialogState(() => challengeHide = value),
                      ),
                      SwitchListTile(
                        title: const Text('Progress popups'),
                        value: progress,
                        onChanged: (value) =>
                            setDialogState(() => progress = value),
                      ),
                      SwitchListTile(
                        title: const Text('Show progress name'),
                        value: progressName,
                        onChanged: (value) =>
                            setDialogState(() => progressName = value),
                      ),
                      SwitchListTile(
                        title: const Text('Leaderboards'),
                        value: leaderboards,
                        onChanged: (value) =>
                            setDialogState(() => leaderboards = value),
                      ),
                      SwitchListTile(
                        title: const Text('Debug'),
                        value: debug,
                        onChanged: (value) =>
                            setDialogState(() => debug = value),
                      ),
                    ],
                  ),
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
            ),
          ) ??
          false;
      if (!saved) return;
      final values = Map<String, String>.from(config.values);
      values['username'] = usernameController.text.trim();
      values['password'] = passwordController.text.trim();
      values['hardcore'] = hardcore ? '1' : '0';
      values['show_challenge_show_popup'] = challengeShow ? '1' : '0';
      values['show_challenge_hide_popup'] = challengeHide ? '1' : '0';
      values['show_progress_popups'] = progress ? '1' : '0';
      values['show_progress_name'] = progressName ? '1' : '0';
      values['leaderboards-enabled'] = leaderboards ? '1' : '0';
      values['debug'] = debug ? '1' : '0';
      await widget.installCenterService.writeRaCoresConfig(
        RaCoresConfig(values),
      );
      _changed = true;
      await _refreshStatus();
      _showMessage('RetroAchievement Cores config saved.');
    } finally {
      usernameController.dispose();
      passwordController.dispose();
    }
  }

  Future<void> _uploadExtraFile(String kind) async {
    if (!widget.connectionService.isConnected || _isBusy) return;
    final result = await FilePicker.platform.pickFiles(
      allowMultiple: false,
      type: FileType.any,
    );
    if (result == null || result.files.isEmpty) return;
    final selectedPath = result.files.single.path;
    if (selectedPath == null || selectedPath.isEmpty) {
      _showMessage('Could not access the selected file.');
      return;
    }

    if (kind == '3s_afs') {
      await _runTaskScreen(
        title: 'Upload SF33RD.AFS',
        runningLabel: 'Uploading SF33RD.AFS...',
        completedLabel: 'SF33RD.AFS uploaded successfully.',
        taskRunner: (onLogLine) async {
          await widget.installCenterService.upload3sxAfs(
            selectedPath,
            onLogLine,
          );
          return const StreamedCommandResult(
            success: true,
            output: '',
            error: '',
          );
        },
      );
    } else if (kind == 'sonic_data') {
      await _runTaskScreen(
        title: 'Upload Data.rsdk',
        runningLabel: 'Uploading Data.rsdk...',
        completedLabel: 'Data.rsdk uploaded successfully.',
        taskRunner: (onLogLine) async {
          await widget.installCenterService.uploadSonicManiaData(
            selectedPath,
            onLogLine,
          );
          return const StreamedCommandResult(
            success: true,
            output: '',
            error: '',
          );
        },
      );
    } else if (kind == 'dvd_libdvdcss') {
      await _runTaskScreen(
        title: 'Upload libdvdcss.so.2',
        runningLabel: 'Uploading libdvdcss.so.2...',
        completedLabel: 'libdvdcss.so.2 uploaded successfully.',
        taskRunner: (onLogLine) async {
          await widget.installCenterService.uploadDvdPlayerLibdvdcss(
            selectedPath,
            onLogLine,
          );
          return const StreamedCommandResult(
            success: true,
            output: '',
            error: '',
          );
        },
      );
    }
  }

  Future<void> _chooseRomInstallFolder() async {
    final controller = TextEditingController(
      text: _selectedRomInstallPath ?? _romInitialPath(),
    );
    try {
      final value = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Choose Install Folder'),
          content: TextField(
            controller: controller,
            autofocus: true,
            decoration: const InputDecoration(
              labelText: 'MiSTer folder',
              hintText: '/games/SNES',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () =>
                  Navigator.of(context).pop(controller.text.trim()),
              child: const Text('Use Folder'),
            ),
          ],
        ),
      );
      if (value == null) return;
      setState(
        () => _selectedRomInstallPath = _normalizeMisterRelativePath(value),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _openUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    final uri = Uri.parse(trimmed);
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _openSyncthingWebConfig() async {
    final host = widget.connectionService.connectedHost;
    if (host == null || host.isEmpty) return;
    await launchUrl(
      Uri.parse('http://$host:8384'),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _openZaparooWebInterface() async {
    final host = widget.connectionService.connectedHost;
    if (host == null || host.isEmpty) return;
    await launchUrl(
      Uri.parse('http://$host:7497'),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<bool> _confirmUninstall() async {
    final item = widget.item;
    if (item.type == 'wallpaper_pack') {
      final source = widget.installCenterService.wallpaperSourceForItem(item);
      return await _confirm(
        title: 'Remove Installed Wallpapers',
        message:
            source?.removeConfirmMessage ??
            'Remove the installed wallpapers from this pack?',
        actionLabel: 'Remove',
      );
    }
    if (item.type == 'rom') {
      return await _confirm(
        title: 'Uninstall ${item.name}',
        message:
            'This removes only the ROM files tracked by the Install Center manifest. It will not remove the whole game folder.',
        actionLabel: 'Uninstall',
      );
    }
    return await _confirm(
      title: 'Uninstall ${item.name}',
      message: 'Are you sure you want to remove ${item.name}?',
      actionLabel: 'Uninstall',
    );
  }

  Future<bool> _confirm({
    required String title,
    required String message,
    required String actionLabel,
  }) async {
    return await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(title),
            content: Text(message),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: Text(actionLabel),
              ),
            ],
          ),
        ) ??
        false;
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.of(context).pop(_changed);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.item.name),
          leading: BackButton(
            onPressed: () => Navigator.of(context).pop(_changed),
          ),
          actions: [
            IconButton(
              tooltip: 'Check status / updates',
              onPressed: _isBusy
                  ? null
                  : () => _refreshStatus(checkLatest: true),
              icon: const Icon(Icons.system_update),
            ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            _buildHeader(context, status),
            const SizedBox(height: 16),
            if (_isRefreshing) ...[
              const LinearProgressIndicator(),
              const SizedBox(height: 16),
            ],
            if (widget.item.description.isNotEmpty) ...[
              Text(widget.item.description),
              const SizedBox(height: 20),
            ],
            _MetaRows(
              item: widget.item,
              status: status,
              selectedRomInstallPath: _selectedRomInstallPath,
            ),
            if (_romRedistributionText().isNotEmpty) ...[
              const SizedBox(height: 12),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_romRedistributionText()),
                ),
              ),
            ],
            if (status?.latestError.trim().isNotEmpty == true) ...[
              const SizedBox(height: 12),
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(
                    status!.latestError,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(height: 24),
            _buildActions(context, status),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, InstallCenterStatus? status) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Thumbnail(imageUrl: widget.imageUrl, width: 160, height: 120),
        const SizedBox(width: 16),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.item.name,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 4),
              Text(widget.item.displayType),
              if (widget.item.author.isNotEmpty)
                Text('By ${widget.item.author}'),
              const SizedBox(height: 10),
              _FullStatusChip(status: status),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _openCollectionLauncherManager() async {
    if (!widget.connectionService.isConnected || _isBusy) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CollectionLauncherManagerScreen(
          connectionService: widget.connectionService,
        ),
      ),
    );
    if (mounted) await _refreshStatus();
  }

  Future<void> _openMisterHiFiSmbManager() async {
    if (!widget.connectionService.isConnected || _isBusy) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            MisterHiFiSmbScreen(connectionService: widget.connectionService),
      ),
    );
    if (mounted) await _refreshStatus();
  }

  Future<void> _openMisterHiFiRadioManager() async {
    if (!widget.connectionService.isConnected || _isBusy) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            MisterHiFiRadioScreen(connectionService: widget.connectionService),
      ),
    );
  }

  Widget _buildActions(BuildContext context, InstallCenterStatus? status) {
    final actions = _actionsForStatus(status);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: actions.map((action) {
        if (action.primary) {
          return FilledButton(
            onPressed: action.onPressed,
            child: Text(action.label),
          );
        }
        return OutlinedButton(
          onPressed: action.onPressed,
          child: Text(action.label),
        );
      }).toList(),
    );
  }

  List<ScriptAction> _actionsForStatus(InstallCenterStatus? status) {
    final connected = widget.connectionService.isConnected;
    final installed = status?.installed == true;
    final updateAvailable = status?.updateAvailable == true;
    final extra = status?.extra ?? const <String, dynamic>{};
    final item = widget.item;
    final disabled = !connected || _isBusy;

    final links = <ScriptAction>[
      if (item.licenseUrl.isNotEmpty)
        ScriptAction(
          label: 'License',
          onPressed: () => _openUrl(item.licenseUrl),
        ),
      if (item.sourceUrl.isNotEmpty)
        ScriptAction(
          label: 'Source',
          onPressed: () => _openUrl(item.sourceUrl),
        ),
      if (item.officialUrl.isNotEmpty)
        ScriptAction(
          label: 'Official Page',
          onPressed: () => _openUrl(item.officialUrl),
        ),
    ];

    if (item.type == 'rom') {
      return [
        if (item.allowCustomInstallPath && !installed)
          ScriptAction(
            label: 'Choose Install Folder',
            onPressed: disabled ? null : () => _chooseRomInstallFolder(),
          ),
        ScriptAction(
          label: updateAvailable ? 'Update' : 'Install',
          onPressed: disabled || (installed && !updateAvailable)
              ? null
              : () => _installOrUpdate(),
          primary: true,
        ),
        ScriptAction(
          label: 'Uninstall',
          onPressed: disabled || !installed ? null : () => _uninstall(),
        ),
        ...links,
      ];
    }

    if (item.type == 'wallpaper_pack') {
      if (widget.installCenterService.hasWallpaperVariants(item)) {
        return [
          ScriptAction(
            label: (extra['ranny_169_label'] ?? 'Install 16:9 Wallpapers')
                .toString(),
            onPressed: disabled || extra['ranny_169_install_enabled'] != true
                ? null
                : () => _installOrUpdate(wallpaperVariant: '169'),
            primary: true,
          ),
          ScriptAction(
            label: (extra['ranny_43_label'] ?? 'Install 4:3 Wallpapers')
                .toString(),
            onPressed: disabled || extra['ranny_43_install_enabled'] != true
                ? null
                : () => _installOrUpdate(wallpaperVariant: '43'),
            primary: true,
          ),
          ScriptAction(
            label: 'Remove Installed Wallpapers',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
          ...links,
        ];
      }
      return [
        ScriptAction(
          label:
              (extra['wallpaper_label'] ??
                      (updateAvailable
                          ? 'Update Wallpapers'
                          : 'Install Wallpapers'))
                  .toString(),
          onPressed: disabled || status?.installEnabled != true
              ? null
              : () => _installOrUpdate(),
          primary: true,
        ),
        ScriptAction(
          label: 'Remove Installed Wallpapers',
          onPressed: disabled || status?.uninstallEnabled != true
              ? null
              : () => _uninstall(),
        ),
        ...links,
      ];
    }

    if (item.type == 'script') {
      final handler = item.handler;
      final actions = <ScriptAction>[
        ScriptAction(
          label:
              (extra['install_label'] ??
                      (handler == 'update_all' && installed
                          ? 'Run'
                          : updateAvailable
                          ? 'Update'
                          : installed
                          ? 'Installed'
                          : 'Install'))
                  .toString(),
          onPressed:
              disabled ||
                  (handler != 'update_all' && status?.installEnabled != true)
              ? null
              : handler == 'update_all' && installed
              ? () => _runScriptAction(
                  'run',
                  title: 'Run update_all',
                  runningLabel: 'Running update_all...',
                  completedLabel: 'update_all finished.',
                  allowReconnectAfterDisconnect: true,
                )
              : () => _installOrUpdate(),
          primary: true,
        ),
        if (widget.installCenterService.supportsItemUpdateCheck(item))
          ScriptAction(
            label: 'Check for Updates',
            onPressed: disabled || !installed
                ? null
                : () => _refreshStatus(checkLatest: true),
          ),
      ];
      if (handler == 'update_all') {
        actions.add(
          ScriptAction(
            label: 'Configure',
            onPressed: disabled || !installed ? null : () => _configureScript(),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      } else if (handler == 'zaparoo') {
        actions.add(
          ScriptAction(
            label: extra['service_enabled'] == true
                ? 'Service Enabled'
                : 'Enable Service',
            onPressed:
                disabled || !installed || extra['service_enabled'] == true
                ? null
                : () => _runScriptAction(
                    'enable_service',
                    title: 'Enable Zaparoo Service',
                    runningLabel: 'Enabling Zaparoo startup service...',
                    completedLabel: 'Zaparoo service enabled.',
                  ),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Open Web Interface',
            onPressed: disabled || !installed ? null : _openZaparooWebInterface,
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      } else if (handler == 'cifs_mount') {
        final configured = extra['configured'] == true;
        if (extra['cifs_migration_available'] == true) {
          actions.add(
            ScriptAction(
              label: 'Migrate Configuration',
              onPressed: disabled ? null : () => _migrateCifsConfiguration(),
            ),
          );
        }
        actions.add(
          ScriptAction(
            label: configured ? 'Reconfigure' : 'Configure',
            onPressed: disabled || !installed ? null : () => _configureScript(),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Mount',
            onPressed: disabled || !installed || !configured
                ? null
                : () => _runScriptAction(
                    'mount',
                    title: 'Mount CIFS Share',
                    runningLabel: 'Mounting CIFS share...',
                    completedLabel: 'CIFS share mount command completed.',
                  ),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Unmount',
            onPressed: disabled || !installed || !configured
                ? null
                : () => _runScriptAction(
                    'unmount',
                    title: 'Unmount CIFS Share',
                    runningLabel: 'Unmounting CIFS share...',
                    completedLabel: 'CIFS share unmount command completed.',
                  ),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Remove Config',
            onPressed: disabled || !installed || !configured
                ? null
                : () => _runScriptAction(
                    'remove_config',
                    title: 'Remove cifs_mount Config',
                    runningLabel: 'Removing cifs_mount configuration...',
                    completedLabel: 'cifs_mount configuration removed.',
                  ),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      } else if (handler == 'dav_browser') {
        final configured = extra['configured'] == true;
        actions.add(
          ScriptAction(
            label: configured ? 'Reconfigure' : 'Configure',
            onPressed: disabled || !installed ? null : () => _configureScript(),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Remove Config',
            onPressed: disabled || !installed || !configured
                ? null
                : () => _runScriptAction(
                    'remove_config',
                    title: 'Remove dav_browser Config',
                    runningLabel: 'Removing dav_browser configuration...',
                    completedLabel: 'dav_browser configuration removed.',
                  ),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      } else if (handler == 'ftp_save_sync') {
        final configured = extra['configured'] == true;
        final serviceEnabled = extra['service_enabled'] == true;
        actions.add(
          ScriptAction(
            label: configured ? 'Reconfigure' : 'Configure',
            onPressed: disabled || !installed ? null : () => _configureScript(),
          ),
        );
        actions.add(
          ScriptAction(
            label: serviceEnabled
                ? 'Disable Start on Boot'
                : 'Enable Start on Boot',
            onPressed: disabled || !installed || !configured
                ? null
                : () => _runScriptAction(
                    serviceEnabled ? 'disable_service' : 'enable_service',
                    title: serviceEnabled
                        ? 'Disable ftp_save_sync Service'
                        : 'Enable ftp_save_sync Service',
                    runningLabel: serviceEnabled
                        ? 'Disabling ftp_save_sync service...'
                        : 'Enabling ftp_save_sync service...',
                    completedLabel: serviceEnabled
                        ? 'ftp_save_sync service disabled.'
                        : 'ftp_save_sync service enabled.',
                  ),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Remove Config',
            onPressed: disabled || !installed || !configured
                ? null
                : () => _runScriptAction(
                    'remove_config',
                    title: 'Remove ftp_save_sync Config',
                    runningLabel: 'Removing ftp_save_sync configuration...',
                    completedLabel: 'ftp_save_sync configuration removed.',
                  ),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      } else if (handler == 'syncthing') {
        final serviceEnabled = extra['service_enabled'] == true;
        final running = extra['running'] == true;
        actions.add(
          ScriptAction(
            label: serviceEnabled
                ? 'Disable Start on Boot'
                : 'Enable Start on Boot',
            onPressed: disabled || !installed
                ? null
                : () => _runScriptAction(
                    serviceEnabled ? 'disable_service' : 'enable_service',
                    title: serviceEnabled
                        ? 'Disable Syncthing Start on Boot'
                        : 'Enable Syncthing Start on Boot',
                    runningLabel: serviceEnabled
                        ? 'Disabling Syncthing start on boot...'
                        : 'Enabling Syncthing start on boot...',
                    completedLabel: serviceEnabled
                        ? 'Syncthing start on boot disabled.'
                        : 'Syncthing start on boot enabled.',
                  ),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Open Web Config',
            onPressed: disabled || !installed || !running
                ? null
                : _openSyncthingWebConfig,
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      } else if (handler == 'ra_viewer') {
        actions.add(
          ScriptAction(
            label: 'Edit Config',
            onPressed: disabled || !installed ? null : () => _configureScript(),
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      } else if (handler == 'collection_launcher') {
        actions.add(
          ScriptAction(
            label: 'Add / Manage Collections',
            onPressed: disabled || !installed
                ? null
                : _openCollectionLauncherManager,
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      } else if (handler == 'mister_hifi') {
        actions.add(
          ScriptAction(
            label: extra['smb_config_exists'] == true
                ? 'Manage SMB Shares'
                : 'Add SMB Share',
            onPressed: disabled || !installed
                ? null
                : _openMisterHiFiSmbManager,
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Manage Radio Stations',
            onPressed: disabled || !installed
                ? null
                : _openMisterHiFiRadioManager,
          ),
        );
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      } else {
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      }
      actions.addAll(links);
      return actions;
    }

    if (item.type == 'extra' || item.type == 'core') {
      final installLabel =
          (extra['install_label'] ?? (updateAvailable ? 'Update' : 'Install'))
              .toString();
      final actions = <ScriptAction>[
        ScriptAction(
          label: installLabel,
          onPressed: disabled || status?.installEnabled != true
              ? null
              : () => _installOrUpdate(),
          primary: true,
        ),
        if (item.handler != 'zaparoo_frontend')
          ScriptAction(
            label: 'Check for Updates',
            onPressed: disabled || !installed
                ? null
                : () => _refreshStatus(checkLatest: true),
          ),
      ];
      if (item.handler == 'mister_emby') {
        actions.add(
          ScriptAction(
            label: 'Add / Edit Server Address',
            onPressed: disabled || !installed ? null : _configureMisterEmby,
          ),
        );
      } else if (item.handler == '3s_arm') {
        actions.add(
          ScriptAction(
            label: extra['afs_present'] == true
                ? 'SF33RD.AFS Uploaded'
                : 'Upload SF33RD.AFS',
            onPressed: disabled || extra['upload_enabled'] != true
                ? null
                : () => _uploadExtraFile('3s_afs'),
          ),
        );
      } else if (item.handler == 'sonic_mania_mister') {
        actions.add(
          ScriptAction(
            label: extra['data_file_present'] == true
                ? 'Data.rsdk Uploaded'
                : 'Upload Data.rsdk',
            onPressed: disabled || extra['upload_enabled'] != true
                ? null
                : () => _uploadExtraFile('sonic_data'),
          ),
        );
      } else if (item.handler == 'dvd_player') {
        actions.add(
          ScriptAction(
            label: extra['libdvdcss_present'] == true
                ? 'libdvdcss.so.2 Uploaded'
                : 'Upload libdvdcss.so.2',
            onPressed: disabled || extra['upload_enabled'] != true
                ? null
                : () => _uploadExtraFile('dvd_libdvdcss'),
          ),
        );
      } else if (item.handler == 'mister_dvd') {
        actions.add(
          ScriptAction(
            label: 'Add / Manage Collections',
            onPressed: disabled || !installed
                ? null
                : _openCollectionLauncherManager,
          ),
        );
      } else if (item.handler == 'retroachievement_cores') {
        actions.add(
          ScriptAction(
            label: 'Edit Config',
            onPressed: disabled || extra['edit_config_enabled'] != true
                ? null
                : _editRaCoresConfig,
          ),
        );
      } else if (item.handler == 'zaparoo_frontend') {
        actions.add(
          ScriptAction(
            label: 'Disable',
            onPressed: disabled || extra['disable_enabled'] != true
                ? null
                : () => _runTaskScreen(
                    title: 'Disable Zaparoo Frontend',
                    runningLabel: 'Disabling Zaparoo Frontend...',
                    completedLabel: 'Zaparoo Frontend disabled.',
                    taskRunner:
                        widget.installCenterService.disableZaparooFrontend,
                  ),
          ),
        );
      } else if (item.handler == 'mister_quake') {
        actions.add(
          ScriptAction(
            label: 'Upload PAK Files',
            onPressed: disabled || extra['upload_enabled'] != true
                ? null
                : _uploadMisterQuakePaks,
          ),
        );
      } else if (item.handler == 'dreamster') {
        actions.add(
          ScriptAction(
            label: 'Upload BIOS Files',
            onPressed: disabled || extra['upload_enabled'] != true
                ? null
                : _uploadDreamsterBios,
          ),
        );
      } else if (item.handler == 'mister_duke3d') {
        actions.add(
          ScriptAction(
            label: 'Upload DUKE3D.GRP',
            onPressed: disabled || extra['upload_enabled'] != true
                ? null
                : _uploadMisterDuke3dGrp,
          ),
        );
      } else if (item.handler == 'physical_disc_cores') {
        final autoEnabled = extra['auto_disc_detection_enabled'] == true;
        actions.add(
          ScriptAction(
            label: autoEnabled
                ? 'Disable Auto Disc Detection'
                : 'Enable Auto Disc Detection',
            onPressed: disabled ? null : _toggleAutoDiscDetection,
          ),
        );
      }
      if (item.handler != 'zaparoo_frontend') {
        actions.add(
          ScriptAction(
            label: 'Uninstall',
            onPressed: disabled || status?.uninstallEnabled != true
                ? null
                : () => _uninstall(),
          ),
        );
      }
      actions.addAll(links);
      return actions;
    }

    return links;
  }

  _TaskLabels _installLabels({
    required bool isUpdate,
    String? wallpaperVariant,
  }) {
    final item = widget.item;
    if (item.type == 'wallpaper_pack') {
      final label = wallpaperVariant == '169'
          ? (isUpdate ? 'Update 16:9 Wallpapers' : 'Install 16:9 Wallpapers')
          : wallpaperVariant == '43'
          ? (isUpdate ? 'Update 4:3 Wallpapers' : 'Install 4:3 Wallpapers')
          : (isUpdate ? 'Update Wallpapers' : 'Install Wallpapers');
      return _TaskLabels(
        title: label,
        running: '$label...',
        completed: 'Wallpaper install finished.',
      );
    }
    if (item.type == 'rom') {
      return _TaskLabels(
        title: isUpdate ? 'Update ${item.name}' : 'Install ${item.name}',
        running: isUpdate
            ? 'Updating ${item.name}...'
            : 'Installing ${item.name}...',
        completed: isUpdate
            ? '${item.name} updated successfully.'
            : '${item.name} installed successfully.',
      );
    }
    final action = isUpdate ? 'Update' : 'Install';
    return _TaskLabels(
      title: '$action ${item.name}',
      running: '${action}ing ${item.name}...',
      completed: isUpdate
          ? '${item.name} updated successfully.'
          : '${item.name} installed successfully.',
    );
  }

  _TaskLabels _uninstallLabels() {
    if (widget.item.type == 'wallpaper_pack') {
      return const _TaskLabels(
        title: 'Remove Installed Wallpapers',
        running: 'Removing installed wallpapers...',
        completed: 'Wallpaper removal finished.',
      );
    }
    return _TaskLabels(
      title: 'Uninstall ${widget.item.name}',
      running: 'Uninstalling ${widget.item.name}...',
      completed: '${widget.item.name} removed successfully.',
    );
  }

  String _romInitialPath() {
    if (_status?.installPath.isNotEmpty == true) return _status!.installPath;
    if (widget.item.defaultInstallPath.isNotEmpty)
      return widget.item.defaultInstallPath;
    return '/games';
  }

  String _normalizeMisterRelativePath(String path) {
    var text = path.replaceAll('\\', '/').trim();
    if (text.isEmpty) text = '/games';
    if (text.startsWith('/media/fat'))
      text = text.substring('/media/fat'.length);
    while (text.contains('//')) text = text.replaceAll('//', '/');
    if (!text.startsWith('/')) text = '/$text';
    if (text == '/') return '/games';
    return text;
  }

  String _romRedistributionText() {
    final item = widget.item;
    if (item.type != 'rom') return '';
    final status = item.redistributionStatus.trim().toLowerCase();
    final licenseName = item.licenseName.trim();
    final permissionNote = item.permissionNote.trim();
    final redistributionNotes = item.redistributionNotes.trim();
    String text;
    if (status == 'license' || status == 'licensed') {
      text = licenseName.isEmpty
          ? 'Redistribution: Allowed by license'
          : 'Redistribution: Allowed by $licenseName license';
    } else if (status == 'permission' || status == 'developer_permission') {
      text = 'Redistribution: Allowed by developer permission';
    } else if (status == 'public_domain' ||
        status == 'public domain' ||
        status == 'cc0') {
      text = licenseName.isEmpty
          ? 'Redistribution: Public domain'
          : 'Redistribution: $licenseName';
    } else if (status == 'official_source_only' ||
        status == 'official source only') {
      text = 'Distribution: Official source download';
    } else if (status == 'allowed') {
      text = 'Redistribution: Allowed';
    } else if (licenseName.isNotEmpty) {
      text = 'License: $licenseName';
    } else if (permissionNote.isNotEmpty) {
      text = 'Redistribution: Allowed by developer permission';
    } else {
      return '';
    }
    final note = permissionNote.isNotEmpty
        ? permissionNote
        : redistributionNotes;
    if (note.isNotEmpty) text = '$text  •  $note';
    return text;
  }
}

class _TaskLabels {
  final String title;
  final String running;
  final String completed;
  const _TaskLabels({
    required this.title,
    required this.running,
    required this.completed,
  });
}

class _MetaRows extends StatelessWidget {
  final InstallCenterItem item;
  final InstallCenterStatus? status;
  final String? selectedRomInstallPath;

  const _MetaRows({
    required this.item,
    required this.status,
    required this.selectedRomInstallPath,
  });

  @override
  Widget build(BuildContext context) {
    final rows = <(String, String)>[];
    rows.add(('Status', status?.statusText ?? 'Checking...'));
    if (item.system.isNotEmpty) rows.add(('System', item.system));
    if (item.genres.isNotEmpty) rows.add(('Genres', item.genres.join(', ')));
    if (item.type == 'rom') {
      final path = status?.installPath.isNotEmpty == true
          ? status!.installPath
          : selectedRomInstallPath;
      if (path != null && path.isNotEmpty) rows.add(('Install Location', path));
      if (item.allowCustomInstallPath) rows.add(('Custom Location', 'Allowed'));
    }
    if (item.version.isNotEmpty) rows.add(('Catalog Version', item.version));
    if (status?.installedVersion.isNotEmpty == true)
      rows.add(('Installed Version', status!.installedVersion));
    if (status?.latestVersion.isNotEmpty == true &&
        status?.updateAvailable == true)
      rows.add(('Latest Version', status!.latestVersion));
    if (item.licenseName.isNotEmpty) rows.add(('License', item.licenseName));
    if (item.releaseDate.isNotEmpty)
      rows.add(('Release Date', _dateOnly(item.releaseDate)));
    if (item.dateAdded.isNotEmpty)
      rows.add(('Date Added', _dateOnly(item.dateAdded)));

    return Column(
      children: rows.map((row) {
        return Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 132,
                child: Text(
                  row.$1,
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
              Expanded(child: Text(row.$2)),
            ],
          ),
        );
      }).toList(),
    );
  }

  String _dateOnly(String value) {
    final trimmed = value.trim();
    if (trimmed.length >= 10) return trimmed.substring(0, 10);
    return trimmed;
  }
}

class _FullStatusChip extends StatelessWidget {
  final InstallCenterStatus? status;
  const _FullStatusChip({required this.status});

  @override
  Widget build(BuildContext context) {
    final value = status;
    final text = value?.statusText ?? 'Checking...';
    final colorScheme = Theme.of(context).colorScheme;
    final background = switch (value?.kind) {
      InstallCenterStatusKind.installed => colorScheme.primaryContainer,
      InstallCenterStatusKind.updateAvailable => colorScheme.tertiaryContainer,
      InstallCenterStatusKind.partial => colorScheme.errorContainer,
      InstallCenterStatusKind.unknown => colorScheme.errorContainer,
      _ => colorScheme.secondaryContainer,
    };
    final foreground = switch (value?.kind) {
      InstallCenterStatusKind.installed => colorScheme.onPrimaryContainer,
      InstallCenterStatusKind.updateAvailable =>
        colorScheme.onTertiaryContainer,
      InstallCenterStatusKind.partial => colorScheme.onErrorContainer,
      InstallCenterStatusKind.unknown => colorScheme.onErrorContainer,
      _ => colorScheme.onSecondaryContainer,
    };
    return Chip(
      visualDensity: VisualDensity.compact,
      backgroundColor: background,
      label: Text(text, style: TextStyle(color: foreground)),
    );
  }
}

class _Thumbnail extends StatelessWidget {
  final String imageUrl;
  final double width;
  final double height;
  const _Thumbnail({
    required this.imageUrl,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: width,
        height: height,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: imageUrl.isEmpty
            ? const Icon(Icons.extension)
            : Image.network(
                imageUrl,
                fit: BoxFit.cover,
                cacheWidth: (width * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                cacheHeight: (height * MediaQuery.devicePixelRatioOf(context))
                    .round(),
                errorBuilder: (_, __, ___) => const Icon(Icons.extension),
              ),
      ),
    );
  }
}
