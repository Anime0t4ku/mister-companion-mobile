import 'dart:convert';

import 'package:flutter/material.dart';

import '../services/connection_service.dart';

const String _radioPath = '/media/fat/Scripts/.config/MiSTerHiFi/radio.json';

class MisterHiFiRadioScreen extends StatefulWidget {
  final ConnectionService connectionService;

  const MisterHiFiRadioScreen({super.key, required this.connectionService});

  @override
  State<MisterHiFiRadioScreen> createState() => _MisterHiFiRadioScreenState();
}

class _MisterHiFiRadioScreenState extends State<MisterHiFiRadioScreen> {
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _document = <String, dynamic>{};
  List<Map<String, dynamic>> _stations = <Map<String, dynamic>>[];

  String _quote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final result = await widget.connectionService.runCommand('cat ${_quote(_radioPath)} 2>/dev/null');
      final document = <String, dynamic>{};
      final stations = <Map<String, dynamic>>[];
      if (result.message.trim().isNotEmpty) {
        final decoded = jsonDecode(result.message);
        if (decoded is Map) {
          document.addAll(Map<String, dynamic>.from(decoded));
          if (decoded['stations'] is List) {
            for (final station in (decoded['stations'] as List).whereType<Map>()) {
              stations.add(Map<String, dynamic>.from(station));
            }
          }
        }
      }
      if (mounted) setState(() { _document = document; _stations = stations; });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    final payload = <String, dynamic>{..._document, 'stations': _stations};
    final result = await widget.connectionService.uploadBytesBatch(items: [
      BatchUploadItem(
        remotePath: _radioPath,
        bytes: utf8.encode('${const JsonEncoder.withIndent('  ').convert(payload)}\n'),
      ),
    ]);
    if (!result.success) throw Exception(result.errors.join('\n'));
    _document = payload;
  }

  Future<void> _edit([int? index]) async {
    final station = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(builder: (_) => _RadioStationEditorScreen(initial: index == null ? null : _stations[index])),
    );
    if (station == null || !mounted) return;
    final old = List<Map<String, dynamic>>.from(_stations);
    setState(() {
      if (index == null) {
        _stations.add(station);
      } else {
        _stations[index] = station;
      }
    });
    try {
      await _save();
    } catch (error) {
      if (mounted) setState(() => _stations = old);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(error.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _delete(int index) async {
    final name = (_stations[index]['name'] ?? 'this station').toString();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete Radio Station?'),
        content: Text('Remove "$name" from MiSTer Hi-Fi?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
        ],
      ),
    ) ?? false;
    if (!confirmed) return;
    final old = List<Map<String, dynamic>>.from(_stations);
    setState(() => _stations.removeAt(index));
    try {
      await _save();
    } catch (error) {
      if (mounted) setState(() => _stations = old);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Radio Stations')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add Station'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
          children: [
            const Card(child: Padding(padding: EdgeInsets.all(12), child: Text('Add or manage internet radio stations used by MiSTer Hi-Fi. Use direct, supported audio stream URLs.'))),
            if (_loading) const LinearProgressIndicator(),
            if (_error != null) Card(color: Theme.of(context).colorScheme.errorContainer, child: Padding(padding: const EdgeInsets.all(12), child: Text(_error!))),
            if (!_loading && _stations.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 48, horizontal: 24), child: Center(child: Text('No radio stations configured.\nTap Add Station to create one.', textAlign: TextAlign.center))),
            for (var index = 0; index < _stations.length; index++)
              Card(child: ListTile(
                title: Text((_stations[index]['name'] ?? 'Unnamed Station').toString()),
                subtitle: Text([
                  (_stations[index]['genre'] ?? '').toString().trim(),
                  (_stations[index]['url'] ?? '').toString().trim(),
                ].where((value) => value.isNotEmpty).join('\n')),
                onTap: () => _edit(index),
                trailing: PopupMenuButton<String>(
                  onSelected: (value) => value == 'edit' ? _edit(index) : _delete(index),
                  itemBuilder: (_) => const [
                    PopupMenuItem(value: 'edit', child: Text('Edit')),
                    PopupMenuItem(value: 'delete', child: Text('Delete')),
                  ],
                ),
              )),
          ],
        ),
      ),
    );
  }
}

class _RadioStationEditorScreen extends StatefulWidget {
  final Map<String, dynamic>? initial;

  const _RadioStationEditorScreen({required this.initial});

  @override
  State<_RadioStationEditorScreen> createState() => _RadioStationEditorScreenState();
}

class _RadioStationEditorScreenState extends State<_RadioStationEditorScreen> {
  late final TextEditingController _name;
  late final TextEditingController _url;
  late final TextEditingController _genre;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial ?? const <String, dynamic>{};
    _name = TextEditingController(text: (initial['name'] ?? '').toString());
    _url = TextEditingController(text: (initial['url'] ?? '').toString());
    _genre = TextEditingController(text: (initial['genre'] ?? '').toString());
  }

  @override
  void dispose() { _name.dispose(); _url.dispose(); _genre.dispose(); super.dispose(); }

  void _save() {
    final name = _name.text.trim();
    final url = _url.text.trim();
    if (name.isEmpty || url.isEmpty || !(url.startsWith('http://') || url.startsWith('https://'))) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a name and a valid HTTP or HTTPS stream URL.')));
      return;
    }
    Navigator.pop(context, <String, dynamic>{...?widget.initial, 'name': name, 'url': url, 'genre': _genre.text.trim()});
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.initial == null ? 'Add Radio Station' : 'Edit Radio Station')),
    bottomNavigationBar: SafeArea(minimum: const EdgeInsets.all(12), child: FilledButton(onPressed: _save, child: const Text('Save Station'))),
    body: ListView(padding: const EdgeInsets.all(12), children: [
      TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      TextField(controller: _url, keyboardType: TextInputType.url, autocorrect: false, decoration: const InputDecoration(labelText: 'Direct stream URL', border: OutlineInputBorder())),
      const SizedBox(height: 12),
      TextField(controller: _genre, decoration: const InputDecoration(labelText: 'Genre (optional)', border: OutlineInputBorder())),
    ]),
  );
}
