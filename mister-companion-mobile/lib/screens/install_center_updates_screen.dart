import 'package:flutter/material.dart';

import '../features/install_center/install_center_models.dart';
import '../features/install_center/install_center_service.dart';
import '../services/connection_service.dart';

class InstallCenterUpdatesScreen extends StatefulWidget {
  final InstallCenterService service;
  final List<InstallCenterItem> updates;

  const InstallCenterUpdatesScreen({
    super.key,
    required this.service,
    required this.updates,
  });

  @override
  State<InstallCenterUpdatesScreen> createState() =>
      _InstallCenterUpdatesScreenState();
}

class _InstallCenterUpdatesScreenState
    extends State<InstallCenterUpdatesScreen> {
  late final List<InstallCenterItem> _updates;
  final List<String> _output = [];
  final ScrollController _scrollController = ScrollController();
  int? _selectedIndex;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _updates = [...widget.updates];
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _log(String line) {
    if (!mounted) return;
    setState(() => _output.add(line));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
    });
  }

  Future<void> _run(List<InstallCenterItem> items) async {
    if (_running || items.isEmpty) return;
    if (!await _migrateCifsBeforeUpdate(items)) return;
    setState(() {
      _running = true;
      _output.clear();
    });
    final result = await widget.service.updateItems(items, _log);
    final rebootAnnounced =
        '${result.output}\n${result.error}'.toLowerCase().contains('rebooting in');
    if (result.success && rebootAnnounced) await _reconnectAfterReboot();
    if (!mounted) return;
    setState(() {
      _running = false;
      if (result.success) {
        final completed = items.map((item) => item.id).toSet();
        _updates.removeWhere((item) => completed.contains(item.id));
        _selectedIndex = null;
        _output.add('Updates finished.');
      } else {
        final error = result.error.trim();
        _output.add(error.isEmpty ? 'Updates finished with errors.' : error);
      }
    });
    if (result.success && !rebootAnnounced && mounted &&
        items.any((item) => widget.service.requiresRecipeReboot(item))) {
      final reboot = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Soft Reboot Required'),
          content: const Text('A soft reboot is required to apply the changes. Return MiSTer to the menu now?'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Later')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Soft Reboot')),
          ],
        ),
      );
      if (reboot == true && mounted) {
        try {
          await widget.service.softReboot();
        } catch (e) {
          _log('$e');
        }
      }
    }
  }

  Future<bool> _migrateCifsBeforeUpdate(List<InstallCenterItem> items) async {
    if (!items.any((item) => item.handler == 'cifs_mount')) return true;

    try {
      if (!await widget.service.cifsMigrationAvailable()) return true;
      if (!mounted) return false;
      final confirmed = await showDialog<bool>(
            context: context,
            builder: (context) => AlertDialog(
              title: const Text('Migrate CIFS Configuration'),
              content: const Text(
                'CIFS settings were found inside cifs_mount.sh, but cifs_mount.ini does not exist.\n\n'
                'Migrate these settings to cifs_mount.ini now?\n\n'
                'The scripts will only be updated after the migration succeeds.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(true),
                  child: const Text('Migrate'),
                ),
              ],
            ),
          ) ??
          false;
      if (!confirmed) return false;
      final migrated = await widget.service.migrateCifsConfiguration();
      if (migrated) return true;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No embedded CIFS configuration was migrated.')),
        );
      }
      return false;
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not migrate CIFS configuration: $error')),
        );
      }
      return false;
    }
  }

  Future<void> _reconnectAfterReboot() async {
    final connection = ConnectionService.instance;
    final host = connection.lastHost;
    if (host == null || host.isEmpty) return;
    _log('MiSTer may be rebooting, trying to reconnect...');
    await Future<void>.delayed(const Duration(seconds: 3));
    for (var attempt = 1; attempt <= 24; attempt++) {
      if (await connection.isPortOpen(
        host,
        timeout: const Duration(milliseconds: 1200),
      )) {
        final result = await connection.reconnectLastConnection();
        if (result.success) {
          _log('MiSTer reconnected.');
          return;
        }
      }
      if (attempt < 24) await Future<void>.delayed(const Duration(seconds: 2));
    }
    _log('MiSTer did not reconnect automatically.');
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedIndex != null &&
            _selectedIndex! >= 0 &&
            _selectedIndex! < _updates.length
        ? _updates[_selectedIndex!]
        : null;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Install Center Updates'),
        automaticallyImplyLeading: !_running,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _updates.isEmpty
                    ? const Center(child: Text('No updates remaining.'))
                    : ListView.builder(
                        itemCount: _updates.length,
                        itemBuilder: (context, index) {
                          final item = _updates[index];
                          return Card(
                            child: ListTile(
                              selected: _selectedIndex == index,
                              title: Text(item.name),
                              subtitle: const Text('Update available'),
                              onTap: _running
                                  ? null
                                  : () => setState(() => _selectedIndex = index),
                            ),
                          );
                        },
                      ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      onPressed: _running || selected == null
                          ? null
                          : () => _run([selected]),
                      child: const Text('Update Selected'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonal(
                      onPressed: _running || _updates.isEmpty
                          ? null
                          : () => _run([..._updates]),
                      child: const Text('Update All'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                constraints: const BoxConstraints(minHeight: 150, maxHeight: 240),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  border: Border.all(color: Theme.of(context).dividerColor),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: _output.isEmpty
                    ? const Text('Update output will appear here.')
                    : ListView.builder(
                        controller: _scrollController,
                        itemCount: _output.length,
                        itemBuilder: (context, index) => Text(_output[index]),
                      ),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _running ? null : () => Navigator.of(context).pop(true),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
