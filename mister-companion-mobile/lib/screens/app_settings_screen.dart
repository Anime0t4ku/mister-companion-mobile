import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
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
  bool _showZapScriptsScanNotice = true;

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
