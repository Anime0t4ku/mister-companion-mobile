import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_settings_service.dart';
import '../services/connection_service.dart';
import '../services/foreground_connection_service.dart';
import '../services/cloud_account_service.dart';
import 'cloud_device_link_dialog.dart';
import 'cloud_profile_conflict_dialog.dart';
import 'cloud_update_all_source_conflict_dialog.dart';

class AppSettingsScreen extends StatefulWidget {
  const AppSettingsScreen({super.key});

  @override
  State<AppSettingsScreen> createState() => _AppSettingsScreenState();
}

class _AppSettingsScreenState extends State<AppSettingsScreen> {
  final ConnectionService _connectionService = ConnectionService.instance;

  StreamSubscription<void>? _connectionStateSubscription;
  StreamSubscription<void>? _cloudStateSubscription;
  bool _loading = true;
  bool _keepConnectionActive = false;
  bool _changing = false;
  bool _showZapScriptsScanNotice = true;
  bool _cloudBusy = false;

  @override
  void initState() {
    super.initState();
    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;
      setState(() {});
    });
    _cloudStateSubscription = CloudAccountService.instance.stateChanges.listen((_) {
      if (mounted) setState(() {});
    });
    _load();
  }

  @override
  void dispose() {
    _connectionStateSubscription?.cancel();
    _cloudStateSubscription?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final results = await Future.wait<dynamic>([
      AppSettingsService.instance.getKeepConnectionActive(),
      SharedPreferences.getInstance(),
    ]);
    final enabled = results[0] as bool;
    final preferences = results[1] as SharedPreferences;

    if (!mounted) return;
    setState(() {
      _keepConnectionActive = enabled;
      _showZapScriptsScanNotice =
          preferences.getBool('hide_zapscripts_scan_notice') != true;
      _loading = false;
    });
  }

  Future<void> _setZapScriptsScanNotice(bool enabled) async {
    final preferences = await SharedPreferences.getInstance();
    await preferences.setBool('hide_zapscripts_scan_notice', !enabled);
    if (mounted) setState(() => _showZapScriptsScanNotice = enabled);
  }



  Future<void> _openPatreon() async {
    await launchUrl(
      Uri.parse('https://www.patreon.com/Anime0t4ku'),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _openCompanionCloud() async {
    await launchUrl(
      Uri.parse('https://api.mistercompanion.org/account/'),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _linkCompanionCloud() async {
    if (_cloudBusy) return;
    final controller = TextEditingController(text: 'MiSTer Companion Mobile');
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Link Companion Cloud'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Device name',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = controller.text.trim();
              if (value.isNotEmpty) Navigator.pop(dialogContext, value);
            },
            child: const Text('Continue'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || !mounted) return;

    setState(() => _cloudBusy = true);
    try {
      final pairing = await CloudAccountService.instance.startLink(name);
      if (!mounted) return;
      final linked = await showDialog<bool>(
            context: context,
            barrierDismissible: false,
            builder: (_) => CloudDeviceLinkDialog(pairing: pairing),
          ) ??
          false;
      if (!linked || !mounted) return;
      await CloudAccountService.instance.connectAndSync(
        profileResolver: (conflict, reservedNames) =>
            showProfileSyncConflictDialog(context, conflict, reservedNames),
        sourceResolver: (conflict) =>
            showUpdateAllSourceSyncConflictDialog(context, conflict),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Unable to link Companion Cloud: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _cloudBusy = false);
    }
  }

  Future<void> _syncCompanionCloud() async {
    if (_cloudBusy) return;
    setState(() => _cloudBusy = true);
    try {
      await CloudAccountService.instance.connectAndSync(
        profileResolver: (conflict, reservedNames) =>
            showProfileSyncConflictDialog(context, conflict, reservedNames),
        sourceResolver: (conflict) =>
            showUpdateAllSourceSyncConflictDialog(context, conflict),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Companion Cloud sync failed: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _cloudBusy = false);
    }
  }

  Future<void> _unlinkCompanionCloud() async {
    if (_cloudBusy) return;
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            title: const Text('Unlink Companion Cloud?'),
            content: const Text(
              'This removes this mobile device from Companion Cloud. Local MiSTer profiles and Update_All sources remain on this device.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(dialogContext, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(dialogContext, true),
                child: const Text('Unlink'),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;
    setState(() => _cloudBusy = true);
    try {
      await CloudAccountService.instance.unlink();
    } finally {
      if (mounted) setState(() => _cloudBusy = false);
    }
  }

  Future<void> _openFeedbackPage() async {
    final uri = Uri.parse(
      'https://github.com/Anime0t4ku/mister-companion/issues/new/choose',
    );
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  Future<void> _setKeepConnectionActive(bool enabled) async {
    if (_changing) return;

    setState(() {
      _changing = true;
    });

    try {
      if (enabled) {
        final permissionGranted = await ForegroundConnectionService.instance
            .requestNotificationPermission();

        if (!permissionGranted) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text(
                'Notification permission is required for the foreground connection service.',
              ),
            ),
          );
          return;
        }
      }

      await AppSettingsService.instance.setKeepConnectionActive(enabled);

      if (enabled) {
        await _connectionService.syncForegroundConnection();
      } else {
        await ForegroundConnectionService.instance.stop();
      }

      if (!mounted) return;
      setState(() {
        _keepConnectionActive = enabled;
      });
    } finally {
      if (mounted) {
        setState(() {
          _changing = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }


    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Builder(
              builder: (context) {
                final cloud = CloudAccountService.instance;
                final linked = cloud.isLinked;
                final status = cloud.statusLabel;
                final statusColor = status == 'Active'
                    ? Colors.green
                    : status == 'Syncing'
                        ? Colors.blue
                        : Colors.red;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.cloud_outlined),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'Companion Cloud',
                            style: Theme.of(context).textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.bold,
                                ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(linked
                        ? 'Companion Cloud: Linked${cloud.friendlyName.isEmpty ? '' : ' (${cloud.friendlyName})'}'
                        : 'Companion Cloud: Not linked'),
                    if (linked)
                      Text.rich(
                        TextSpan(
                          children: [
                            const TextSpan(text: 'Sync Status: '),
                            TextSpan(
                              text: status,
                              style: TextStyle(
                                color: statusColor,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ),
                      ),
                    if (linked && !cloud.isSyncActive && !cloud.isSyncing && cloud.inactiveReason.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(cloud.inactiveReason),
                    ],
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (!linked)
                          FilledButton.icon(
                            onPressed: _cloudBusy ? null : _linkCompanionCloud,
                            icon: const Icon(Icons.link),
                            label: const Text('Link Companion Cloud'),
                          ),
                        if (!linked)
                          OutlinedButton.icon(
                            onPressed: _openPatreon,
                            icon: const Icon(Icons.favorite_outline),
                            label: const Text('Become a Patreon Member'),
                          ),
                        if (linked)
                          FilledButton.tonalIcon(
                            onPressed: _cloudBusy ? null : _syncCompanionCloud,
                            icon: const Icon(Icons.sync),
                            label: const Text('Sync Now'),
                          ),
                        OutlinedButton.icon(
                          onPressed: _openCompanionCloud,
                          icon: const Icon(Icons.open_in_new),
                          label: const Text('Open Companion Cloud'),
                        ),
                        if (linked)
                          OutlinedButton.icon(
                            onPressed: _cloudBusy ? null : _unlinkCompanionCloud,
                            icon: const Icon(Icons.link_off),
                            label: const Text('Unlink'),
                          ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: ListTile(
            leading: const Icon(Icons.bug_report),
            title: const Text('Report Bug / Request Feature'),
            subtitle: const Text(
              'Open the GitHub issue form to report bugs, request features, or ask questions.',
            ),
            trailing: const Icon(Icons.open_in_new),
            onTap: _openFeedbackPage,
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: SwitchListTile(
            value: _showZapScriptsScanNotice,
            onChanged: _setZapScriptsScanNotice,
            title: const Text('Show ZapScripts scan notice'),
            subtitle: const Text('Show the database reminder before starting a scan.'),
            secondary: const Icon(Icons.info_outline),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: SwitchListTile(
            value: _keepConnectionActive,
            onChanged: !(Platform.isAndroid || Platform.isIOS) || _changing
                ? null
                : _setKeepConnectionActive,
            title: Text(
              Platform.isIOS
                  ? 'Keep it running in the background as long as iOS allows it'
                  : 'Keep the connection active in the background',
            ),
            secondary: const Icon(Icons.sync_lock),
          ),
        ),
        if (!(Platform.isAndroid || Platform.isIOS))
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text(
              'Background connection service is currently available on Android and iOS only.',
            ),
          ),
      ],
    );
  }
}
