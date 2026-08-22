import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../main.dart';
import '../services/connection_service.dart';
import '../services/zapscripts_service.dart';
import '../widgets/zaparoo_pairing_dialog.dart';

class ZapScriptsScreen extends StatefulWidget {
  const ZapScriptsScreen({super.key});

  @override
  State<ZapScriptsScreen> createState() => _ZapScriptsScreenState();
}

class _ZapScriptsScreenState extends State<ZapScriptsScreen> {
  static const int _tabIndex = 8;
  static const String _hideScanNoticeKey = 'hide_zapscripts_scan_notice';

  final ConnectionService _connection = ConnectionService.instance;
  final ZapScriptsService _service = ZapScriptsService();
  final TextEditingController _search = TextEditingController();
  StreamSubscription<void>? _connectionSubscription;

  List<Map<String, dynamic>> _entries = const [];
  List<Map<String, dynamic>> _scripts = const [];
  List<Map<String, dynamic>> _visible = const [];
  List<String> _systems = const ['All', 'Scripts'];
  Map<String, dynamic>? _selected;
  String _system = 'All';
  String _status = 'Connect to your MiSTer to use ZapScripts';
  bool _loading = false;
  bool _scanning = false;
  bool _aborting = false;
  int _scanGeneration = 0;

  @override
  void initState() {
    super.initState();
    _search.addListener(_filter);
    _connectionSubscription = _connection.stateChanges.listen((_) {
      if (!mounted) return;
      if (!_connection.isConnected) {
        setState(_resetDisconnected);
      } else if (TabActivation.selectedIndex.value == _tabIndex) {
        unawaited(_load());
      }
    });
    TabActivation.selectedIndex.addListener(_handleTabActivated);
    if (_connection.isConnected) unawaited(_load());
  }

  @override
  void dispose() {
    _scanGeneration++;
    TabActivation.selectedIndex.removeListener(_handleTabActivated);
    _connectionSubscription?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _handleTabActivated() {
    if (TabActivation.selectedIndex.value == _tabIndex && _connection.isConnected && !_loading && !_scanning) {
      unawaited(_load());
    }
  }

  void _resetDisconnected() {
    _scanGeneration++;
    _entries = const [];
    _scripts = const [];
    _visible = const [];
    _systems = const ['All', 'Scripts'];
    _system = 'All';
    _selected = null;
    _loading = false;
    _scanning = false;
    _aborting = false;
    _status = 'Connect to your MiSTer to use ZapScripts';
  }

  Future<void> _load() async {
    final host = _connection.connectedHost;
    if (host == null || _loading || _scanning) return;
    setState(() { _loading = true; _status = 'Refreshing ZapScripts…'; });
    try {
      final results = await Future.wait<dynamic>([
        _service.cachedEntries(host),
        _service.scripts(),
        _service.state(),
        _service.lastScan(host),
      ]);
      if (!mounted || host != _connection.connectedHost) return;
      final entries = results[0] as List<Map<String, dynamic>>;
      final scripts = results[1] as List<Map<String, dynamic>>;
      final state = results[2] as ZapScriptsState;
      final lastScan = results[3] as DateTime?;
      final systems = entries
          .map((item) => (item['system'] ?? 'Unknown').toString())
          .toSet()
          .toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      setState(() {
        _entries = entries;
        _scripts = scripts;
        _systems = ['All', 'Scripts', ...systems];
        if (!_systems.contains(_system)) _system = 'All';
        if (!state.installed) {
          _status = 'Zaparoo is not installed';
        } else if (!state.serviceEnabled) {
          _status = 'Zaparoo service is not enabled';
        } else if (lastScan != null) {
          _status = 'Last scan: ${_formatDate(lastScan)}';
        } else {
          _status = 'No scan has been run yet';
        }
      });
      _filter();
    } catch (e) {
      if (mounted) setState(() => _status = 'Could not load ZapScripts: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _formatDate(DateTime value) =>
      '${value.year.toString().padLeft(4, '0')}-${value.month.toString().padLeft(2, '0')}-${value.day.toString().padLeft(2, '0')} '
      '${value.hour.toString().padLeft(2, '0')}:${value.minute.toString().padLeft(2, '0')}';

  void _filter() {
    final query = _search.text.trim().toLowerCase();
    final combined = [..._entries, ..._scripts];
    final visible = combined.where((item) {
      final name = (item['name'] ?? '').toString();
      if (query.isNotEmpty && !name.toLowerCase().contains(query)) return false;
      if (_system == 'Scripts') return item['type'] == 'script';
      if (_system != 'All') return item['system'] == _system;
      return true;
    }).toList()
      ..sort((a, b) => (a['name'] ?? '').toString().toLowerCase().compareTo((b['name'] ?? '').toString().toLowerCase()));
    if (mounted) setState(() {
      _visible = visible;
      if (_selected != null && !visible.contains(_selected)) _selected = null;
    });
  }

  Future<bool> _showScanNotice() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_hideScanNoticeKey) == true) return true;
    if (!mounted) return false;
    var hide = false;
    final proceed = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Before scanning'),
          content: SingleChildScrollView(child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'Scanning in MiSTer Companion requires a populated Zaparoo media database.\n\n'
                'You can build that database using the Zaparoo mobile app or the Zaparoo script on your MiSTer.\n\n'
                'Fetching your game list can take a while, especially with large libraries. If you add games, rescan in Zaparoo first and then rescan here.',
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                value: hide,
                title: const Text('Don’t show this again'),
                onChanged: (value) => setDialogState(() => hide = value ?? false),
              ),
            ],
          )),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Exit')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Continue')),
          ],
        ),
      ),
    ) ?? false;
    if (hide) await prefs.setBool(_hideScanNoticeKey, true);
    return proceed;
  }

  Future<void> _scan() async {
    if (_scanning) {
      _scanGeneration++;
      setState(() { _aborting = true; _status = 'Aborting scan…'; });
      return;
    }
    final host = _connection.connectedHost;
    if (host == null) { _message('Please connect to your MiSTer first.'); return; }
    try {
      final state = await _service.state();
      if (!state.installed) { setState(() => _status = 'Zaparoo is not installed'); return; }
      if (!state.serviceEnabled) { setState(() => _status = 'Zaparoo service is not enabled'); return; }
      if (!await _showScanNotice()) return;
      if (!await _service.remoteDatabaseExists()) {
        setState(() => _status = 'No media database found');
        _message('Zaparoo media database was not found at ${ZapScriptsService.remoteDatabase}.');
        return;
      }
      final generation = ++_scanGeneration;
      setState(() { _scanning = true; _status = 'Downloading media.db…'; });
      final entries = await _service.scan(
        host,
        isCancelled: () => generation != _scanGeneration,
        onProgress: (count) {
          if (mounted && generation == _scanGeneration) setState(() => _status = 'Items scanned: $count');
        },
      );
      if (!mounted || generation != _scanGeneration || host != _connection.connectedHost) return;
      setState(() { _entries = entries; _status = 'Last scan: ${_formatDate(DateTime.now())}'; });
      await _loadScriptsAfterScan();
    } catch (e) {
      if (e.toString().contains('__SCAN_ABORTED__')) {
        if (mounted) setState(() => _status = 'Scan aborted');
      } else if (mounted) {
        setState(() => _status = 'Scan failed: $e');
        _message('Scan failed: $e');
      }
    } finally {
      if (mounted) setState(() { _scanning = false; _aborting = false; });
    }
  }

  Future<void> _loadScriptsAfterScan() async {
    _scripts = await _service.scripts();
    final systems = _entries
        .map((e) => (e['system'] ?? 'Unknown').toString())
        .toSet()
        .toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    _systems = ['All', 'Scripts', ...systems];
    _filter();
  }

  Future<void> _launch() async {
    final host = _connection.connectedHost;
    final selected = _selected;
    if (host == null || selected == null) return;
    try {
      await runWithZaparooPairing(
        context,
        service: _service.zaparoo,
        host: host,
        action: () => _service.launch(host, selected),
      );
      _message('Launch sent to Zaparoo.');
    } catch (e) {
      _message('Launch failed: $e');
    }
  }

  Future<void> _control(String command) async {
    final host = _connection.connectedHost;
    if (host == null) return;
    try {
      await runWithZaparooPairing(
        context,
        service: _service.zaparoo,
        host: host,
        action: () => _service.zaparoo.runCommand(host, command),
      );
    } catch (e) { _message('Control failed: $e'); }
  }

  void _showControls() => showModalBottomSheet<void>(
        context: context,
        showDragHandle: true,
        builder: (context) => SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Controls', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            for (final item in const [
              ('Open Bluetooth Menu', '**input.keyboard:{f11}', Icons.bluetooth),
              ('Open OSD Menu', '**input.keyboard:{f12}', Icons.tv),
              ('Cycle Wallpaper', '**input.keyboard:{f1}', Icons.wallpaper),
              ('Return to MiSTer Home', '**stop', Icons.home),
            ])
              ListTile(
                leading: Icon(item.$3),
                title: Text(item.$1),
                onTap: () {
                  Navigator.pop(context);
                  unawaited(_control(item.$2));
                },
              ),
          ]),
        )),
      );

  void _message(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connection.isConnected;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(children: [
          Card(child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              if (_loading || _scanning)
                const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5))
              else
                const Icon(Icons.bolt),
              const SizedBox(width: 12),
              Expanded(child: Text(_status)),
              const SizedBox(width: 8),
              FilledButton.tonalIcon(
                onPressed: !connected || _loading || _aborting ? null : _scan,
                icon: Icon(_scanning ? Icons.stop : Icons.sync),
                label: Text(_scanning ? 'Abort' : 'Scan'),
              ),
            ]),
          )),
          const SizedBox(height: 10),
          TextField(
            controller: _search,
            enabled: connected && !_scanning,
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search games and scripts…'),
          ),
          const SizedBox(height: 10),
          DropdownButtonFormField<String>(
            key: ValueKey(_system),
            initialValue: _system,
            decoration: const InputDecoration(labelText: 'System'),
            items: _systems.map((system) => DropdownMenuItem(value: system, child: Text(system))).toList(),
            onChanged: !connected || _scanning ? null : (value) { _system = value ?? 'All'; _selected = null; _filter(); },
          ),
        ]),
      ),
      Expanded(
        child: !connected
            ? const Center(child: Padding(padding: EdgeInsets.all(24), child: Text('Connect to your MiSTer to browse and launch ZapScripts.', textAlign: TextAlign.center)))
            : _visible.isEmpty
                ? Center(child: Text(_loading ? 'Loading…' : 'No matching items.'))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    itemCount: _visible.length,
                    itemBuilder: (context, index) {
                      final item = _visible[index];
                      final selected = identical(item, _selected);
                      final script = item['type'] == 'script';
                      return Card(
                        margin: const EdgeInsets.only(bottom: 8),
                        color: selected ? Theme.of(context).colorScheme.primaryContainer : null,
                        child: ListTile(
                          leading: Icon(script ? Icons.terminal : Icons.videogame_asset),
                          title: Text((item['name'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text(script ? 'Script' : (item['system'] ?? 'Unknown').toString()),
                          trailing: selected ? const Icon(Icons.check_circle) : const Icon(Icons.chevron_right),
                          onTap: () => setState(() => _selected = item),
                          onLongPress: () {
                            setState(() => _selected = item);
                            unawaited(_launch());
                          },
                        ),
                      );
                    },
                  ),
      ),
      SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(children: [
            Expanded(child: FilledButton.icon(
              onPressed: !connected || _selected == null || _scanning ? null : _launch,
              icon: const Icon(Icons.play_arrow),
              label: const Text('Launch'),
            )),
            const SizedBox(width: 8),
            IconButton.filledTonal(onPressed: !connected || _scanning ? null : _showControls, tooltip: 'Controls', icon: const Icon(Icons.gamepad)),
          ]),
        ),
      ),
    ]);
  }
}
