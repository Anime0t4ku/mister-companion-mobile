import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/app_settings_service.dart';
import '../services/connection_service.dart';
import '../services/foreground_connection_service.dart';

class AppSettingsScreen extends StatefulWidget {
  const AppSettingsScreen({super.key});

  @override
  State<AppSettingsScreen> createState() => _AppSettingsScreenState();
}

class _AppSettingsScreenState extends State<AppSettingsScreen> {
  final ConnectionService _connectionService = ConnectionService.instance;

  StreamSubscription<void>? _connectionStateSubscription;
  bool _loading = true;
  bool _keepConnectionActive = false;
  bool _changing = false;

  @override
  void initState() {
    super.initState();
    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;
      setState(() {});
    });
    _load();
  }

  @override
  void dispose() {
    _connectionStateSubscription?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    final enabled =
        await AppSettingsService.instance.getKeepConnectionActive();

    if (!mounted) return;
    setState(() {
      _keepConnectionActive = enabled;
      _loading = false;
    });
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

    final theme = Theme.of(context);
    final isConnected = _connectionService.isConnected;
    final connectedName =
        _connectionService.connectedName ?? _connectionService.connectedHost;

    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            leading: const Icon(Icons.settings),
            title: const Text('App Settings Status'),
            subtitle: Text(
              isConnected
                  ? 'Connected to ${connectedName ?? 'device'}'
                  : 'No active connection',
            ),
            trailing: Chip(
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
            value: _keepConnectionActive,
            onChanged: !(Platform.isAndroid || Platform.isIOS) || _changing
                ? null
                : _setKeepConnectionActive,
            title: Text(
              'Keep MiSTer connection active: '
              '${_keepConnectionActive ? 'Enabled' : 'Disabled'}',
            ),
            subtitle: Text(
              isConnected
                  ? Platform.isIOS
                      ? 'Keeps the SSH session alive for as long as iOS allows after MiSTer Companion goes to the background. iOS may still suspend the app after a short time.'
                      : 'Keeps an SSH connection active while MiSTer Companion is in the background. Android displays a persistent connection notification while enabled and connected.'
                  : 'The setting can be changed while disconnected. The background connection service will start the next time a MiSTer connection is active.',
            ),
            secondary: const Icon(Icons.sync_lock),
          ),
        ),
        if (Platform.isIOS)
          const Padding(
            padding: EdgeInsets.only(top: 12),
            child: Text(
              'iOS support is limited by Apple background execution rules. It can keep the connection alive briefly in the background, but iOS may suspend it after a short time.',
            ),
          )
        else if (!Platform.isAndroid)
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
