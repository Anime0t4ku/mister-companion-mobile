import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../features/scripts/actions/extras_actions.dart';
import '../main.dart';
import '../services/connection_service.dart';
import '../widgets/script_card.dart';
import 'script_task_log_screen.dart';

class ExtrasScreen extends StatefulWidget {
  const ExtrasScreen({super.key});

  @override
  State<ExtrasScreen> createState() => _ExtrasScreenState();
}

class _ExtrasScreenState extends State<ExtrasScreen> {
  static const int _tabIndex = 5;
  static const int _maxReconnectAttempts = 30;

  final ConnectionService _connectionService = ConnectionService.instance;
  late final ExtrasActions _extrasActions;
  late final DesktopExtrasActions _desktopExtrasActions;

  StreamSubscription<void>? _connectionStateSubscription;

  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isActionBusy = false;
  bool _isReconnectingAfterReboot = false;

  ExtraStatusResult? _threeSStatus;
  DesktopExtraStatusResult? _sonicManiaStatus;
  DesktopExtraStatusResult? _zaparooFrontendStatus;
  DesktopExtraStatusResult? _raCoresStatus;
  DesktopExtraStatusResult? _mms2GbCoreStatus;
  DesktopExtraStatusResult? _papriumMegaDriveStatus;

  @override
  void initState() {
    super.initState();

    _extrasActions = ExtrasActions(connectionService: _connectionService);
    _desktopExtrasActions = DesktopExtrasActions(
      connectionService: _connectionService,
    );

    _refreshStatuses();

    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;

      if (_connectionService.isConnected) {
        _refreshStatuses();
      } else {
        setState(() {
          _threeSStatus = null;
          _sonicManiaStatus = null;
          _zaparooFrontendStatus = null;
          _raCoresStatus = null;
          _mms2GbCoreStatus = null;
          _papriumMegaDriveStatus = null;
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

  bool get _isBusy => _isRefreshing || _isActionBusy || _isReconnectingAfterReboot;

  void _handleTabActivated() {
    if (!mounted) return;
    if (TabActivation.selectedIndex.value != _tabIndex) return;
    if (_isRefreshing) return;

    _refreshStatuses();
  }

  Future<void> _refreshStatuses({bool checkLatest = false}) async {
    if (_isRefreshing) return;

    if (!_connectionService.isConnected) {
      if (!mounted) return;

      setState(() {
        _threeSStatus = null;
        _sonicManiaStatus = null;
        _zaparooFrontendStatus = null;
        _raCoresStatus = null;
        _mms2GbCoreStatus = null;
        _papriumMegaDriveStatus = null;
        _isLoading = false;
      });
      return;
    }

    setState(() {
      _isRefreshing = true;
      _isLoading = true;
    });

    try {
      final threeSStatus = await _extrasActions.get3sxStatus(checkLatest: checkLatest);
      final sonicManiaStatus =
          await _desktopExtrasActions.getSonicManiaStatus(checkLatest: checkLatest);
      final zaparooFrontendStatus = await _desktopExtrasActions
          .getZaparooFrontendStatus(checkLatest: checkLatest);
      final raCoresStatus =
          await _desktopExtrasActions.getRaCoresStatus(checkLatest: checkLatest);
      final mms2GbCoreStatus =
          await _desktopExtrasActions.getMms2GbCoreStatus(checkLatest: checkLatest);
      final papriumMegaDriveStatus =
          await _desktopExtrasActions.getPapriumMegaDriveStatus(checkLatest: checkLatest);

      if (!mounted) return;

      setState(() {
        _threeSStatus = threeSStatus;
        _sonicManiaStatus = sonicManiaStatus;
        _zaparooFrontendStatus = zaparooFrontendStatus;
        _raCoresStatus = raCoresStatus;
        _mms2GbCoreStatus = mms2GbCoreStatus;
        _papriumMegaDriveStatus = papriumMegaDriveStatus;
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

  Future<bool> _runTaskScreen({
    required String title,
    required String runningLabel,
    required String completedLabel,
    required ScriptTaskRunner taskRunner,
    bool refreshAfter = true,
  }) async {
    if (!mounted) return false;

    setState(() {
      _isActionBusy = true;
    });

    var success = false;

    try {
      success =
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

      if (!mounted) return success;

      if (refreshAfter) {
        await _refreshStatuses();
      }

      if (!success) {
        _showMessage('$title finished with errors.');
      }

      return success;
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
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
    } catch (e) {
      _showMessage(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
        });
      }
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> _installOrUpdate3sx() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final status = _threeSStatus;
    final title = (status?.updateAvailable ?? false)
        ? 'Update 3S-ARM'
        : 'Install 3S-ARM';
    final runningLabel = (status?.updateAvailable ?? false)
        ? 'Updating 3S-ARM...'
        : 'Installing 3S-ARM...';
    final completedLabel = (status?.updateAvailable ?? false)
        ? '3S-ARM updated successfully.'
        : '3S-ARM installed successfully.';

    await _runTaskScreen(
      title: title,
      runningLabel: runningLabel,
      completedLabel: completedLabel,
      taskRunner: (onLogLine) async {
        await _extrasActions.installOrUpdate3sx(onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );
  }

  Future<void> _upload3sxAfs() async {
    if (!_connectionService.isConnected || _isBusy) return;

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

    await _runTaskScreen(
      title: 'Upload SF33RD.AFS',
      runningLabel: 'Uploading SF33RD.AFS...',
      completedLabel: 'SF33RD.AFS uploaded successfully.',
      taskRunner: (onLogLine) async {
        await _extrasActions.upload3sxAfs(selectedPath, onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );
  }

  Future<void> _uninstall3sx() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed = await _confirm(
      title: 'Uninstall 3S-ARM',
      message:
          'Are you sure you want to remove 3S-ARM?\n\nThis removes the launcher, game files, version marker, and MiSTer.ini block.',
      actionLabel: 'Uninstall',
    );
    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall 3S-ARM',
      runningLabel: 'Uninstalling 3S-ARM...',
      completedLabel: '3S-ARM removed.',
      taskRunner: (onLogLine) async {
        await _extrasActions.uninstall3sx(onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );
  }

  Future<void> _installOrUpdateSonicMania() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final updating = _sonicManiaStatus?.updateAvailable ?? false;
    await _runTaskScreen(
      title: updating ? 'Update Sonic Mania MiSTer' : 'Install Sonic Mania MiSTer',
      runningLabel: updating ? 'Updating Sonic Mania MiSTer...' : 'Installing Sonic Mania MiSTer...',
      completedLabel: updating ? 'Sonic Mania MiSTer updated successfully.' : 'Sonic Mania MiSTer installed successfully.',
      taskRunner: (onLogLine) async {
        await _desktopExtrasActions.installOrUpdateSonicMania(onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );
  }

  Future<void> _uploadSonicManiaData() async {
    if (!_connectionService.isConnected || _isBusy) return;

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

    await _runTaskScreen(
      title: 'Upload Data.rsdk',
      runningLabel: 'Uploading Data.rsdk...',
      completedLabel: 'Data.rsdk uploaded successfully.',
      taskRunner: (onLogLine) async {
        await _desktopExtrasActions.uploadSonicManiaData(selectedPath, onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );
  }

  Future<void> _uninstallSonicMania() async {
    if (!_connectionService.isConnected || _isBusy) return;
    final confirmed = await _confirm(
      title: 'Uninstall Sonic Mania MiSTer',
      message: 'Are you sure you want to remove Sonic Mania MiSTer?',
      actionLabel: 'Uninstall',
    );
    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall Sonic Mania MiSTer',
      runningLabel: 'Uninstalling Sonic Mania MiSTer...',
      completedLabel: 'Sonic Mania MiSTer removed.',
      taskRunner: (onLogLine) async {
        await _desktopExtrasActions.uninstallSonicMania(onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );
  }

  Future<void> _installOrUpdateZaparooFrontend() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final status = _zaparooFrontendStatus;
    final enableOnly = (status?.installed ?? false) && !(status?.configured ?? false);
    final updating = status?.updateAvailable ?? false;
    final success = await _runTaskScreen(
      title: enableOnly
          ? 'Enable Zaparoo Frontend'
          : updating
              ? 'Update Zaparoo Frontend'
              : 'Install Zaparoo Frontend',
      runningLabel: enableOnly
          ? 'Enabling Zaparoo Frontend...'
          : updating
              ? 'Updating Zaparoo Frontend...'
              : 'Installing Zaparoo Frontend...',
      completedLabel: enableOnly
          ? 'Zaparoo Frontend enabled successfully.'
          : updating
              ? 'Zaparoo Frontend updated successfully.'
              : 'Zaparoo Frontend installed successfully.',
      taskRunner: (onLogLine) async {
        if (enableOnly) {
          await _desktopExtrasActions.enableZaparooFrontend(onLogLine);
        } else {
          await _desktopExtrasActions.installOrUpdateZaparooFrontend(onLogLine);
        }
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );

    if (!success || !mounted) return;

    final rebootNow = await _confirm(
      title: 'Reboot MiSTer?',
      message: enableOnly
          ? 'Zaparoo Frontend was enabled.\n\nPlease reboot your MiSTer to apply the changes. Do you want to reboot now?'
          : 'Zaparoo Frontend was installed or updated.\n\nPlease reboot your MiSTer to apply the changes. Do you want to reboot now?',
      actionLabel: 'Reboot',
    );

    if (rebootNow) {
      await _rebootAndWaitForReconnect();
    } else {
      _showMessage('Please reboot your MiSTer to apply the Zaparoo Frontend changes.');
    }
  }

  Future<void> _uninstallZaparooFrontend() async {
    if (!_connectionService.isConnected || _isBusy) return;
    final confirmed = await _confirm(
      title: 'Uninstall Zaparoo Frontend',
      message:
          'Are you sure you want to remove Zaparoo Frontend?\n\nThis leaves the existing Zaparoo script untouched.',
      actionLabel: 'Uninstall',
    );
    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall Zaparoo Frontend',
      runningLabel: 'Uninstalling Zaparoo Frontend...',
      completedLabel: 'Zaparoo Frontend removed.',
      taskRunner: (onLogLine) async {
        await _desktopExtrasActions.uninstallZaparooFrontend(onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );
  }

  Future<void> _installOrUpdateRaCores() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final updating = _raCoresStatus?.updateAvailable ?? false;
    await _runTaskScreen(
      title: updating ? 'Update RetroAchievement Cores' : 'Install RetroAchievement Cores',
      runningLabel: updating ? 'Updating RetroAchievement Cores...' : 'Installing RetroAchievement Cores...',
      completedLabel: updating ? 'RetroAchievement Cores updated successfully.' : 'RetroAchievement Cores installed successfully.',
      taskRunner: (onLogLine) async {
        await _desktopExtrasActions.installOrUpdateRaCores(onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );
  }

  Future<void> _editRaCoresConfig() async {
    if (!_connectionService.isConnected || _isBusy) return;

    await _runAction(() async {
      final config = await _desktopExtrasActions.readRaCoresConfig();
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
      bool leaderboards =
          (config.values['leaderboards-enabled'] ?? '1') == '1';
      bool debug = (config.values['debug'] ?? '0') == '1';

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
                            decoration: const InputDecoration(labelText: 'Username'),
                          ),
                          TextField(
                            controller: passwordController,
                            decoration: const InputDecoration(labelText: 'Password'),
                            obscureText: true,
                          ),
                          SwitchListTile(
                            title: const Text('Hardcore'),
                            value: hardcore,
                            onChanged: (value) => setDialogState(() => hardcore = value),
                          ),
                          SwitchListTile(
                            title: const Text('Challenge show popup'),
                            value: challengeShow,
                            onChanged: (value) => setDialogState(() => challengeShow = value),
                          ),
                          SwitchListTile(
                            title: const Text('Challenge hide popup'),
                            value: challengeHide,
                            onChanged: (value) => setDialogState(() => challengeHide = value),
                          ),
                          SwitchListTile(
                            title: const Text('Progress popups'),
                            value: progress,
                            onChanged: (value) => setDialogState(() => progress = value),
                          ),
                          SwitchListTile(
                            title: const Text('Show progress name'),
                            value: progressName,
                            onChanged: (value) => setDialogState(() => progressName = value),
                          ),
                          SwitchListTile(
                            title: const Text('Leaderboards'),
                            value: leaderboards,
                            onChanged: (value) => setDialogState(() => leaderboards = value),
                          ),
                          SwitchListTile(
                            title: const Text('Debug'),
                            value: debug,
                            onChanged: (value) => setDialogState(() => debug = value),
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
      await _desktopExtrasActions.writeRaCoresConfig(RaCoresConfig(values));

      if (!mounted) return;
      await _refreshStatuses();
      _showMessage('RetroAchievement Cores config saved.');
    });
  }

  Future<void> _uninstallRaCores() async {
    if (!_connectionService.isConnected || _isBusy) return;
    final confirmed = await _confirm(
      title: 'Uninstall RetroAchievement Cores',
      message: 'Are you sure you want to remove RetroAchievement Cores?',
      actionLabel: 'Uninstall',
    );
    if (!confirmed) return;

    await _runTaskScreen(
      title: 'Uninstall RetroAchievement Cores',
      runningLabel: 'Uninstalling RetroAchievement Cores...',
      completedLabel: 'RetroAchievement Cores removed.',
      taskRunner: (onLogLine) async {
        await _desktopExtrasActions.uninstallRaCores(onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );
  }


  Future<void> _installOrUpdateMms2GbCore() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final updating = _mms2GbCoreStatus?.updateAvailable ?? false;
    final success = await _runTaskScreen(
      title: updating ? 'Update MMS2 GB Core' : 'Install MMS2 GB Core',
      runningLabel: updating ? 'Updating MMS2 GB Core...' : 'Installing MMS2 GB Core...',
      completedLabel: updating ? 'MMS2 GB Core updated successfully.' : 'MMS2 GB Core installed successfully.',
      taskRunner: (onLogLine) async {
        await _desktopExtrasActions.installOrUpdateMms2GbCore(onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );

    if (!success || !mounted) return;

    await _askReturnToMenuAfterMms2Change(
      'MMS2 GB Core was installed or updated. Do you want to return MiSTer to the home screen now?',
    );
  }

  Future<void> _uninstallMms2GbCore() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed = await _confirm(
      title: 'Uninstall MMS2 GB Core',
      message:
          'Are you sure you want to remove MMS2 GB Core?\n\nThis will remove the custom MMS2 GB cartridge core, the MiSTer home screen shortcut, and the MMS2 GB cartridge config file.\n\nThe original Game Boy core and your regular Game Boy ROMs will not be affected.',
      actionLabel: 'Uninstall',
    );
    if (!confirmed) return;

    final success = await _runTaskScreen(
      title: 'Uninstall MMS2 GB Core',
      runningLabel: 'Uninstalling MMS2 GB Core...',
      completedLabel: 'MMS2 GB Core removed.',
      taskRunner: (onLogLine) async {
        await _desktopExtrasActions.uninstallMms2GbCore(onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );

    if (!success || !mounted) return;

    await _askReturnToMenuAfterMms2Change(
      'MMS2 GB Core was removed. Do you want to return MiSTer to the home screen now?',
    );
  }


  Future<void> _installOrUpdatePapriumMegaDrive() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final updating = _papriumMegaDriveStatus?.updateAvailable ?? false;
    final success = await _runTaskScreen(
      title: updating ? 'Update Paprium MegaDrive' : 'Install Paprium MegaDrive',
      runningLabel: updating ? 'Updating Paprium MegaDrive...' : 'Installing Paprium MegaDrive...',
      completedLabel: updating ? 'Paprium MegaDrive updated successfully.' : 'Paprium MegaDrive installed successfully.',
      taskRunner: (onLogLine) async {
        await _desktopExtrasActions.installOrUpdatePapriumMegaDrive(onLogLine);
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );

    if (!success || !mounted) return;

    await _askReturnToMenuAfterMms2Change(
      'Paprium MegaDrive was installed or updated. Do you want to return MiSTer to the home screen now?',
    );
  }

  Future<void> _uninstallPapriumMegaDrive() async {
    if (!_connectionService.isConnected || _isBusy) return;

    final confirmed = await _confirm(
      title: 'Uninstall Paprium MegaDrive',
      message:
          'Are you sure you want to remove Paprium MegaDrive?\n\nThis removes the Paprium MegaDrive core and MGL launcher.',
      actionLabel: 'Uninstall',
    );
    if (!confirmed) return;

    final removeGameFolder = await _askRemovePapriumGameFolder();
    if (removeGameFolder == null) return;

    final success = await _runTaskScreen(
      title: 'Uninstall Paprium MegaDrive',
      runningLabel: 'Uninstalling Paprium MegaDrive...',
      completedLabel: 'Paprium MegaDrive removed.',
      taskRunner: (onLogLine) async {
        await _desktopExtrasActions.uninstallPapriumMegaDrive(
          removeGameFolder: removeGameFolder,
          log: onLogLine,
        );
        return const StreamedCommandResult(success: true, output: '', error: '');
      },
    );

    if (!success || !mounted) return;

    await _askReturnToMenuAfterMms2Change(
      'Paprium MegaDrive was removed. Do you want to return MiSTer to the home screen now?',
    );
  }

  Future<void> _check3sxForUpdates() async {
    if (!_connectionService.isConnected || _isBusy) return;
    if (!(_threeSStatus?.installed ?? false)) return;

    setState(() {
      _isActionBusy = true;
    });

    try {
      final status = await _extrasActions.get3sxStatus(checkLatest: true);
      if (!mounted) return;
      setState(() {
        _threeSStatus = status;
      });
      _showMessage('3S-ARM update check finished.');
    } catch (e) {
      _showMessage(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
        });
      }
    }
  }

  Future<void> _checkSonicManiaForUpdates() async {
    if (!_connectionService.isConnected || _isBusy) return;
    if (!(_sonicManiaStatus?.installed ?? false)) return;

    setState(() {
      _isActionBusy = true;
    });

    try {
      final status = await _desktopExtrasActions.getSonicManiaStatus(checkLatest: true);
      if (!mounted) return;
      setState(() {
        _sonicManiaStatus = status;
      });
      _showMessage('Sonic Mania MiSTer update check finished.');
    } catch (e) {
      _showMessage(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
        });
      }
    }
  }

  Future<void> _checkZaparooFrontendForUpdates() async {
    if (!_connectionService.isConnected || _isBusy) return;
    if (!(_zaparooFrontendStatus?.installed ?? false)) return;

    setState(() {
      _isActionBusy = true;
    });

    try {
      final status = await _desktopExtrasActions.getZaparooFrontendStatus(checkLatest: true);
      if (!mounted) return;
      setState(() {
        _zaparooFrontendStatus = status;
      });
      _showMessage('Zaparoo Frontend update check finished.');
    } catch (e) {
      _showMessage(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
        });
      }
    }
  }

  Future<void> _checkRaCoresForUpdates() async {
    if (!_connectionService.isConnected || _isBusy) return;
    if (!(_raCoresStatus?.installed ?? false)) return;

    setState(() {
      _isActionBusy = true;
    });

    try {
      final status = await _desktopExtrasActions.getRaCoresStatus(checkLatest: true);
      if (!mounted) return;
      setState(() {
        _raCoresStatus = status;
      });
      _showMessage('RetroAchievement Cores update check finished.');
    } catch (e) {
      _showMessage(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
        });
      }
    }
  }


  Future<void> _checkMms2GbCoreForUpdates() async {
    if (!_connectionService.isConnected || _isBusy) return;
    if (!(_mms2GbCoreStatus?.installed ?? false)) return;

    setState(() {
      _isActionBusy = true;
    });

    try {
      final status = await _desktopExtrasActions.getMms2GbCoreStatus(checkLatest: true);
      if (!mounted) return;
      setState(() {
        _mms2GbCoreStatus = status;
      });
      _showMessage('MMS2 GB Core update check finished.');
    } catch (e) {
      _showMessage(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
        });
      }
    }
  }


  Future<void> _checkPapriumMegaDriveForUpdates() async {
    if (!_connectionService.isConnected || _isBusy) return;
    if (!(_papriumMegaDriveStatus?.installed ?? false)) return;

    setState(() {
      _isActionBusy = true;
    });

    try {
      final status = await _desktopExtrasActions.getPapriumMegaDriveStatus(checkLatest: true);
      if (!mounted) return;
      setState(() {
        _papriumMegaDriveStatus = status;
      });
      _showMessage('Paprium MegaDrive update check finished.');
    } catch (e) {
      _showMessage(e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _isActionBusy = false;
        });
      }
    }
  }


  Future<void> _rebootAndWaitForReconnect() async {
    if (!_connectionService.isConnected) {
      _showMessage('No active connection.');
      return;
    }

    setState(() {
      _isReconnectingAfterReboot = true;
    });

    final result = await _connectionService.reboot();

    if (!mounted) return;

    if (!result.success) {
      setState(() {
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
        _isReconnectingAfterReboot = false;
      });

      _showMessage('No previous connection available for reconnect.');
      return;
    }

    await Future.delayed(const Duration(seconds: 3));

    for (int attempt = 1; attempt <= _maxReconnectAttempts; attempt++) {
      if (!mounted) return;

      setState(() {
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

          await _refreshStatuses();

          if (!mounted) return;

          setState(() {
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
      _isReconnectingAfterReboot = false;
    });

    _showMessage(
      'MiSTer did not reconnect automatically. Please reconnect manually.',
    );
  }


  Future<void> _askReturnToMenuAfterMms2Change(String message) async {
    final returnNow = await _confirm(
      title: 'Return to MiSTer Home?',
      message: message,
      actionLabel: 'Return to Home',
    );

    if (!returnNow || !mounted) return;

    final result = await _connectionService.runCommand(
      'echo "load_core /media/fat/menu.rbf" > /dev/MiSTer_cmd',
    );

    if (result.success) {
      _showMessage('Return to home command sent.');
    } else {
      _showMessage(result.message);
    }
  }

  Future<bool?> _askRemovePapriumGameFolder() async {
    return await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove PapriumMD Game Folder?'),
        content: const Text(
          'Do you also want to remove /media/fat/games/PapriumMD?\n\nChoose Keep Folder if you want to keep your ROM and WAV files.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(null),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Keep Folder'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Remove Folder'),
          ),
        ],
      ),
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

  List<ScriptAction> _build3sxActions(bool isConnected) {
    final status = _threeSStatus;
    if (status == null) return const [];

    return [
      ScriptAction(
        label: status.installLabel,
        onPressed: !isConnected || _isBusy || !status.installEnabled
            ? null
            : _installOrUpdate3sx,
        primary: true,
      ),
      ScriptAction(
        label: 'Check for Updates',
        onPressed: !isConnected || _isBusy || !status.installed
            ? null
            : _check3sxForUpdates,
      ),
      ScriptAction(
        label: status.afsPresent ? 'SF33RD.AFS Uploaded' : 'Upload SF33RD.AFS',
        onPressed: !isConnected || _isBusy || !status.uploadEnabled
            ? null
            : _upload3sxAfs,
      ),
      ScriptAction(
        label: 'Uninstall',
        onPressed: !isConnected || _isBusy || !status.uninstallEnabled
            ? null
            : _uninstall3sx,
      ),
    ];
  }

  List<ScriptAction> _buildSonicManiaActions(bool isConnected) {
    final status = _sonicManiaStatus;
    if (status == null) return const [];

    return [
      ScriptAction(
        label: status.installLabel,
        onPressed: !isConnected || _isBusy || !status.installEnabled
            ? null
            : _installOrUpdateSonicMania,
        primary: true,
      ),
      ScriptAction(
        label: 'Check for Updates',
        onPressed: !isConnected || _isBusy || !status.checkUpdatesEnabled
            ? null
            : _checkSonicManiaForUpdates,
      ),
      ScriptAction(
        label: status.dataFilePresent ? 'Data.rsdk Uploaded' : 'Upload Data.rsdk',
        onPressed: !isConnected || _isBusy || !status.uploadEnabled
            ? null
            : _uploadSonicManiaData,
      ),
      ScriptAction(
        label: 'Uninstall',
        onPressed: !isConnected || _isBusy || !status.uninstallEnabled
            ? null
            : _uninstallSonicMania,
      ),
    ];
  }

  List<ScriptAction> _buildZaparooFrontendActions(bool isConnected) {
    final status = _zaparooFrontendStatus;
    if (status == null) return const [];

    return [
      ScriptAction(
        label: status.installLabel,
        onPressed: !isConnected || _isBusy || !status.installEnabled
            ? null
            : _installOrUpdateZaparooFrontend,
        primary: true,
      ),
      ScriptAction(
        label: 'Check for Updates',
        onPressed: !isConnected || _isBusy || !status.checkUpdatesEnabled
            ? null
            : _checkZaparooFrontendForUpdates,
      ),
      ScriptAction(
        label: 'Uninstall',
        onPressed: !isConnected || _isBusy || !status.uninstallEnabled
            ? null
            : _uninstallZaparooFrontend,
      ),
    ];
  }

  List<ScriptAction> _buildRaCoresActions(bool isConnected) {
    final status = _raCoresStatus;
    if (status == null) return const [];

    return [
      ScriptAction(
        label: status.installLabel,
        onPressed: !isConnected || _isBusy || !status.installEnabled
            ? null
            : _installOrUpdateRaCores,
        primary: true,
      ),
      ScriptAction(
        label: 'Check for Updates',
        onPressed: !isConnected || _isBusy || !status.checkUpdatesEnabled
            ? null
            : _checkRaCoresForUpdates,
      ),
      ScriptAction(
        label: 'Edit Config',
        onPressed: !isConnected || _isBusy || !status.editConfigEnabled
            ? null
            : _editRaCoresConfig,
      ),
      ScriptAction(
        label: 'Uninstall',
        onPressed: !isConnected || _isBusy || !status.uninstallEnabled
            ? null
            : _uninstallRaCores,
      ),
    ];
  }


  List<ScriptAction> _buildMms2GbCoreActions(bool isConnected) {
    final status = _mms2GbCoreStatus;
    if (status == null) return const [];

    return [
      ScriptAction(
        label: status.installLabel,
        onPressed: !isConnected || _isBusy || !status.installEnabled
            ? null
            : _installOrUpdateMms2GbCore,
        primary: true,
      ),
      ScriptAction(
        label: 'Check for Updates',
        onPressed: !isConnected || _isBusy || !status.checkUpdatesEnabled
            ? null
            : _checkMms2GbCoreForUpdates,
      ),
      ScriptAction(
        label: 'Uninstall',
        onPressed: !isConnected || _isBusy || !status.uninstallEnabled
            ? null
            : _uninstallMms2GbCore,
      ),
    ];
  }

  List<ScriptAction> _buildPapriumMegaDriveActions(bool isConnected) {
    final status = _papriumMegaDriveStatus;
    if (status == null) return const [];

    return [
      ScriptAction(
        label: status.installLabel,
        onPressed: !isConnected || _isBusy || !status.installEnabled
            ? null
            : _installOrUpdatePapriumMegaDrive,
        primary: true,
      ),
      ScriptAction(
        label: 'Check for Updates',
        onPressed: !isConnected || _isBusy || !status.checkUpdatesEnabled
            ? null
            : _checkPapriumMegaDriveForUpdates,
      ),
      ScriptAction(
        label: 'Uninstall',
        onPressed: !isConnected || _isBusy || !status.uninstallEnabled
            ? null
            : _uninstallPapriumMegaDrive,
      ),
    ];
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
            leading: const Icon(Icons.extension),
            title: const Text('Extras Status'),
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
        else ...[
          ScriptCard(
            title: '3S-ARM',
            description:
                'Install or update 3S-ARM, upload SF33RD.AFS, or remove the existing installation.',
            statusText: _threeSStatus?.statusText ?? 'Unknown',
            installed: _threeSStatus?.installed ?? false,
            actions: _build3sxActions(isConnected),
          ),
          const SizedBox(height: 12),
          ScriptCard(
            title: 'Sonic Mania MiSTer',
            description:
                'Install or update Sonic Mania MiSTer, upload the required Data.rsdk file, or remove the installation.',
            statusText: _sonicManiaStatus?.statusText ?? 'Unknown',
            installed: _sonicManiaStatus?.installed ?? false,
            actions: _buildSonicManiaActions(isConnected),
          ),
          const SizedBox(height: 12),
          ScriptCard(
            title: 'Zaparoo Frontend',
            description:
                'Install or update Zaparoo Frontend, a controller-friendly interface for browsing and launching MiSTer content with artwork support.',
            statusText: _zaparooFrontendStatus?.statusText ?? 'Unknown',
            installed: _zaparooFrontendStatus?.installed ?? false,
            actions: _buildZaparooFrontendActions(isConnected),
          ),
          const SizedBox(height: 12),
          ScriptCard(
            title: 'RetroAchievement Cores',
            description:
                'Install or update RetroAchievements-enabled MiSTer cores and the required MiSTer_RA support files.',
            statusText: _raCoresStatus?.statusText ?? 'Unknown',
            installed: _raCoresStatus?.installed ?? false,
            actions: _buildRaCoresActions(isConnected),
          ),
          const SizedBox(height: 12),
          ScriptCard(
            title: 'MMS2 GB Core',
            description:
                'Installs Heber’s custom GB core for MMS2 with physical cartridge support. The core is installed in a separate custom location and adds a MiSTer home screen shortcut for directly loading cartridges. This does not affect the original Game Boy core, and regular ROMs should still be launched with the standard Game Boy core.',
            statusText: _mms2GbCoreStatus?.statusText ?? 'Unknown',
            installed: _mms2GbCoreStatus?.installed ?? false,
            actions: _buildMms2GbCoreActions(isConnected),
          ),

          const SizedBox(height: 12),
          ScriptCard(
            title: 'Paprium MegaDrive',
            description:
                'Installs Pezz82’s customized MegaDrive core for Paprium. This only installs the core and launcher. Provide your own ROM and use the correct version with WAV files, not MP3 files.',
            statusText: _papriumMegaDriveStatus?.statusText ?? 'Unknown',
            installed: _papriumMegaDriveStatus?.installed ?? false,
            actions: _buildPapriumMegaDriveActions(isConnected),
          ),

        ],
      ],
    );
  }
}
