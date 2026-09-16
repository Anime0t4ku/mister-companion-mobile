import 'dart:async';

import 'package:flutter/material.dart';

import '../main.dart';
import '../models/mister_settings.dart';
import '../services/connection_service.dart';
import '../services/mister_settings_service.dart';

class MiSTerSettingsScreen extends StatefulWidget {
  const MiSTerSettingsScreen({super.key});

  @override
  State<MiSTerSettingsScreen> createState() => _MiSTerSettingsScreenState();
}

class _MiSTerSettingsScreenState extends State<MiSTerSettingsScreen> {
  static const int _tabIndex = 3;
  static const int _maxReconnectAttempts = 24;

  final ConnectionService _connectionService = ConnectionService.instance;
  late final MiSTerSettingsService _settingsService;

  StreamSubscription<void>? _connectionStateSubscription;

  bool _isRefreshing = false;
  bool _isSaving = false;
  bool _isRestoringDefaults = false;
  bool _isReconnectingAfterReboot = false;

  int _reconnectAttempt = 0;

  MiSTerSettings _settings = MiSTerSettings.defaults();
  List<String> _fonts = const [];
  List<String> _iniFiles = const [];
  String _selectedIniFile = 'MiSTer.ini';
  String _workingIniText = '';
  String _loadedIniText = '';

  @override
  void initState() {
    super.initState();

    _settingsService = MiSTerSettingsService(
      connectionService: _connectionService,
    );

    _refreshSettings();

    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;

      final isConnected = _connectionService.isConnected;

      if (!isConnected && !_isReconnectingAfterReboot) {
        setState(() {
          _settings = MiSTerSettings.defaults();
          _fonts = const [];
          _iniFiles = const [];
          _selectedIniFile = 'MiSTer.ini';
          _workingIniText = '';
          _loadedIniText = '';
        });
        return;
      }

      if (isConnected &&
          !_isRefreshing &&
          !_isSaving &&
          !_isRestoringDefaults &&
          !_isReconnectingAfterReboot &&
          !_hasUnsavedChanges) {
        _refreshSettings();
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

  bool get _isBusy =>
      _isRefreshing ||
      _isSaving ||
      _isRestoringDefaults ||
      _isReconnectingAfterReboot;

  bool get _isConnected => _connectionService.isConnected;

  void _handleTabActivated() {
    if (!mounted) return;
    if (TabActivation.selectedIndex.value != _tabIndex) return;
    if (_isBusy) return;
    if (_hasUnsavedChanges) return;

    _refreshSettings();
  }

  Future<void> _refreshSettings() async {
    if (_isRefreshing) return;

    if (!_isConnected) {
      if (!mounted) return;
      setState(() {
        _settings = MiSTerSettings.defaults();
        _fonts = const [];
        _iniFiles = const [];
        _selectedIniFile = 'MiSTer.ini';
        _workingIniText = '';
        _loadedIniText = '';
      });
      return;
    }

    setState(() {
      _isRefreshing = true;
    });

    var missingIni = false;

    try {
      final result = await _settingsService.loadSettings(
        preferredIniFile: _selectedIniFile,
      );

      if (!mounted) return;

      setState(() {
        _settings = result.settings;
        _fonts = result.fonts;
        _iniFiles = result.iniFiles;
        _selectedIniFile = result.selectedIniFile;
        _workingIniText = result.iniText;
        _loadedIniText = result.iniText;
      });
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _fonts = const [];
      });

      if (e is MiSTerIniNotFoundException) {
        missingIni = true;
        setState(() {
          _settings = MiSTerSettings.defaults();
          _iniFiles = const [];
          _selectedIniFile = 'MiSTer.ini';
          _workingIniText = '';
          _loadedIniText = '';
        });
      } else {
        _showMessage('Unable to load MiSTer settings: $e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshing = false;
        });
      }
    }

    if (missingIni && mounted) {
      await _promptToCreateMissingIni();
    }
  }

  Future<void> _promptToCreateMissingIni() async {
    final choice = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('No MiSTer INI File Found'),
        content: const Text(
          'No MiSTer configuration file was found on this device.\n\n'
          'Would you like to create a blank MiSTer.ini, or create one using '
          'the official MiSTer template?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Create Blank File'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Create from Template'),
          ),
        ],
      ),
    );

    if (choice == null || !mounted) return;

    try {
      await _settingsService.createMisterIni(fromTemplate: choice);
      if (!mounted) return;
      _selectedIniFile = 'MiSTer.ini';
      await _refreshSettings();
    } catch (e) {
      if (!mounted) return;
      _showMessage('Unable to create MiSTer.ini: $e');
    }
  }

  Future<void> _saveSettings() async {
    if (!_isConnected || _isBusy) return;

    setState(() {
      _isSaving = true;
    });

    try {
      await _settingsService.saveIniText(
        _workingIniText,
        iniFile: _selectedIniFile,
      );

      if (!mounted) return;

      await _refreshSettings();

      if (!mounted) return;

      final rebootNow =
          await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Settings Applied'),
              content: const Text(
                'MiSTer settings were applied successfully.\n\n'
                'A reboot is recommended.\n\n'
                'Reboot now?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('No'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Yes'),
                ),
              ],
            ),
          ) ??
          false;

      if (rebootNow) {
        await _rebootAndWaitForReconnect();
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage('Unable to save MiSTer settings: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  Future<void> _restoreDefaults() async {
    if (!_isConnected || _isBusy) return;

    final confirmed =
        await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Restore Default Settings'),
            content: Text(
              'This will download the default MiSTer.ini and replace the current $_selectedIniFile.\n\nContinue?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Restore'),
              ),
            ],
          ),
        ) ??
        false;

    if (!confirmed) return;

    setState(() {
      _isRestoringDefaults = true;
    });

    try {
      await _settingsService.restoreDefaults(iniFile: _selectedIniFile);

      if (!mounted) return;

      await _refreshSettings();

      if (!mounted) return;

      final rebootNow =
          await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Defaults Restored'),
              content: const Text(
                'Default MiSTer settings were restored successfully.\n\n'
                'A reboot is recommended.\n\n'
                'Reboot now?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('No'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Yes'),
                ),
              ],
            ),
          ) ??
          false;

      if (rebootNow) {
        await _rebootAndWaitForReconnect();
      }
    } catch (e) {
      if (!mounted) return;
      _showMessage('Unable to restore defaults: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isRestoringDefaults = false;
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
      _reconnectAttempt = 0;
    });

    final result = await _connectionService.reboot();

    if (!mounted) {
      return;
    }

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

          await _refreshSettings();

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

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _updateSettings(MiSTerSettings updated, Set<String> settingKeys) {
    setState(() {
      _settings = updated;
      _workingIniText = _settingsService.applyEasyModeChanges(
        _workingIniText,
        updated,
        settingKeys,
      );
    });
  }

  bool get _hasUnsavedChanges =>
      _workingIniText.isNotEmpty && _workingIniText != _loadedIniText;

  Future<void> _selectIniFile(String? value) async {
    if (value == null || value.trim().isEmpty) return;
    if (value == _selectedIniFile) return;

    if (_hasUnsavedChanges) {
      final switchIni =
          await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Unsaved MiSTer Settings'),
              content: Text(
                'You have unsaved changes to $_selectedIniFile.\n\n'
                'Switching to $value will discard those changes. '
                'Do you want to continue?',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Switch INI'),
                ),
              ],
            ),
          ) ??
          false;
      if (!switchIni || !mounted) return;
    }

    setState(() {
      _selectedIniFile = value;
    });

    await _refreshSettings();
  }

  @override
  Widget build(BuildContext context) {
    final isConnected = _connectionService.isConnected;
    final controlsEnabled = isConnected && !_isBusy && _iniFiles.isNotEmpty;
    final directVideo = _settings.isDirectVideo;

    return RefreshIndicator(
      onRefresh: _refreshSettings,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          88 + MediaQuery.of(context).padding.bottom,
        ),
        children: [
          if (_isReconnectingAfterReboot) ...[
            Card(
              child: ListTile(
                leading: const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(strokeWidth: 2.5),
                ),
                title: const Text('Reconnecting to MiSTer'),
                subtitle: Text(
                  'Waiting for MiSTer to return... ($_reconnectAttempt/$_maxReconnectAttempts)',
                ),
              ),
            ),
            const SizedBox(height: 12),
          ],
          Card(
            child: _DropdownTile(
              title: 'INI File',
              value: _selectedIniFile,
              items: _iniFiles.isNotEmpty ? _iniFiles : const ['MiSTer.ini'],
              enabled: controlsEnabled && _iniFiles.isNotEmpty,
              onChanged: _selectIniFile,
            ),
          ),
          const SizedBox(height: 12),
          Card(
            child: Column(
              children: [
                _DropdownTile(
                  title: 'HDMI Mode',
                  value: _settings.hdmiMode,
                  items: const [
                    MiSTerSettingsService.notSetLabel,
                    'HD Output (Default)',
                    'Direct Video (CRT / Scaler)',
                  ],
                  enabled: controlsEnabled,
                  disabledItems: const {MiSTerSettingsService.notSetLabel},
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(hdmiMode: value),
                      {'direct_video'},
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'Resolution',
                  value: _settings.resolution,
                  items: const [
                    MiSTerSettingsService.notSetLabel,
                    '1280x720@60',
                    '1024x768@60',
                    '720x480@60',
                    '720x576@50',
                    '1280x1024@60',
                    '800x600@60',
                    '640x480@60',
                    '1280x720@50',
                    '1920x1080@60',
                    '1920x1080@50',
                    '1366x768@60',
                    '1024x600@60',
                    '1920x1440@60',
                    '2048x1536@60',
                    '2560x1440@60',
                    MiSTerSettingsService.customResolutionLabel,
                  ],
                  enabled: controlsEnabled && !directVideo,
                  disabledItems: const {
                    MiSTerSettingsService.notSetLabel,
                    MiSTerSettingsService.customResolutionLabel,
                  },
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(resolution: value),
                      {'video_mode'},
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'HDMI VSync Mode',
                  value: _settings.scaling,
                  items: const [
                    MiSTerSettingsService.notSetLabel,
                    'Compatible Mode (Triple Buffering)',
                    'Low Latency (1 Frame)',
                    'Exact Refresh (Original Core Rate)',
                  ],
                  enabled: controlsEnabled && !directVideo,
                  disabledItems: const {MiSTerSettingsService.notSetLabel},
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(scaling: value),
                      {'vsync_adjust'},
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'HDMI Audio',
                  value: _settings.hdmiAudio,
                  items: const [
                    MiSTerSettingsService.notSetLabel,
                    'Enabled',
                    'Disabled (DVI Mode)',
                  ],
                  enabled: controlsEnabled,
                  disabledItems: const {MiSTerSettingsService.notSetLabel},
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(hdmiAudio: value),
                      {'dvi_mode'},
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'HDR',
                  value: _settings.hdr,
                  items: const [
                    MiSTerSettingsService.notSetLabel,
                    'Disabled',
                    'Enabled',
                  ],
                  enabled: controlsEnabled && !directVideo,
                  disabledItems: const {MiSTerSettingsService.notSetLabel},
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(hdr: value),
                      {'hdr'},
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'HDMI Range',
                  value: _settings.hdmiLimited,
                  items: const [
                    MiSTerSettingsService.notSetLabel,
                    'Full Range',
                    'Limited Range',
                  ],
                  enabled: controlsEnabled && !directVideo,
                  disabledItems: const {MiSTerSettingsService.notSetLabel},
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(hdmiLimited: value),
                      {'hdmi_limited'},
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'Analogue Output',
                  value: _settings.analogue,
                  items: const [
                    MiSTerSettingsService.notSetLabel,
                    'RGBS (SCART)',
                    'RGBHV (VGA 15 kHz)',
                    'RGsB (Sync-on-Green)',
                    'YPbPr (Component)',
                    'S-Video',
                    'Composite (CVBS)',
                    'VGA Scaler (31 kHz+)',
                    'Custom',
                  ],
                  enabled: controlsEnabled,
                  disabledItems: const {
                    MiSTerSettingsService.notSetLabel,
                    'Custom',
                  },
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(analogue: value),
                      {
                        'vga_mode',
                        'composite_sync',
                        'vga_sog',
                        'vga_scaler',
                        'forced_scandoubler',
                      },
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'MiSTer Logo',
                  value: _settings.logo,
                  items: const [
                    MiSTerSettingsService.notSetLabel,
                    'Enabled',
                    'Disabled',
                  ],
                  enabled: controlsEnabled && !directVideo,
                  disabledItems: const {MiSTerSettingsService.notSetLabel},
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(logo: value),
                      {'logo'},
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'Recents',
                  value: _settings.recents,
                  items: const [
                    MiSTerSettingsService.notSetLabel,
                    'Off',
                    'On',
                  ],
                  enabled: controlsEnabled,
                  disabledItems: const {MiSTerSettingsService.notSetLabel},
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(recents: value),
                      {'recents'},
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'Font',
                  value: _settings.font,
                  items: [
                    MiSTerSettingsService.notSetLabel,
                    'Default',
                    ..._fonts.where(
                      (font) =>
                          font != 'Default' &&
                          font != MiSTerSettingsService.notSetLabel,
                    ),
                    if (_settings.font != 'Default' &&
                        _settings.font != MiSTerSettingsService.notSetLabel &&
                        !_fonts.contains(_settings.font))
                      _settings.font,
                  ],
                  enabled: controlsEnabled,
                  disabledItems: const {MiSTerSettingsService.notSetLabel},
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(font: value),
                      {'font'},
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'AmigaVision Preset',
                  value: _settings.amigavisionPreset,
                  items: const [
                    'Disabled',
                    'Enabled',
                  ],
                  enabled: controlsEnabled,
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(amigavisionPreset: value),
                      {MiSTerSettingsService.amigavisionPresetKey},
                    );
                  },
                ),
                const Divider(height: 1),
                _DropdownTile(
                  title: 'Menu CRT Preset',
                  value: _settings.menuCrtPreset,
                  items: const [
                    'Disabled',
                    'NTSC, Large Text',
                    'NTSC, Small Text',
                    'PAL, Large Text',
                    'PAL, Small Text',
                  ],
                  enabled: controlsEnabled,
                  onChanged: (value) {
                    if (value == null) return;
                    _updateSettings(
                      _settings.copyWith(menuCrtPreset: value),
                      {MiSTerSettingsService.menuCrtPresetKey},
                    );
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: controlsEnabled ? _saveSettings : null,
            icon: _isSaving
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save),
            label: Text(_isSaving ? 'Saving...' : 'Save'),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: controlsEnabled ? _restoreDefaults : null,
            icon: _isRestoringDefaults
                ? const SizedBox(
                    height: 18,
                    width: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.settings_backup_restore),
            label: Text(
              _isRestoringDefaults ? 'Restoring...' : 'Restore Defaults',
            ),
          ),
          if (directVideo) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'Direct Video is enabled, so Resolution, HDMI VSync Mode, HDR, HDMI Range, and MiSTer Logo are disabled.',
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _DropdownTile extends StatelessWidget {
  final String title;
  final String value;
  final List<String> items;
  final Set<String> disabledItems;
  final bool enabled;
  final ValueChanged<String?> onChanged;

  const _DropdownTile({
    required this.title,
    required this.value,
    required this.items,
    this.disabledItems = const {},
    required this.enabled,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final safeValue = items.contains(value) ? value : items.first;

    return ListTile(
      title: Text(title),
      subtitle: DropdownButtonFormField<String>(
        value: safeValue,
        isExpanded: true,
        items: items
            .map(
              (item) => DropdownMenuItem<String>(
                value: item,
                enabled: !disabledItems.contains(item),
                child: Text(
                  item,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            )
            .toList(),
        onChanged: enabled ? onChanged : null,
        decoration: const InputDecoration(
          border: InputBorder.none,
          isDense: true,
        ),
      ),
    );
  }
}
