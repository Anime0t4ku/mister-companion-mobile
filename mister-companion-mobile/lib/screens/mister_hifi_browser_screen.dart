import 'package:flutter/material.dart';

import '../services/mister_hifi_service.dart';

class MisterHiFiBrowserScreen extends StatefulWidget {
  const MisterHiFiBrowserScreen({super.key, required this.host, required this.service});
  final String host;
  final MisterHiFiService service;

  @override
  State<MisterHiFiBrowserScreen> createState() => _MisterHiFiBrowserScreenState();
}

class _MisterHiFiBrowserScreenState extends State<MisterHiFiBrowserScreen> {
  List<Map<String, dynamic>> _sources = const [];
  List<Map<String, dynamic>> _items = const [];
  String _source = '';
  String _path = '';
  String _rootPath = '';
  String? _error;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    try {
      final sources = await widget.service.sources(widget.host);
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _source = sources.isEmpty ? '' : (sources.first['id'] ?? '').toString();
      });
      await _browse('');
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); });
    }
  }

  Future<void> _browse(String path) async {
    if (_source.isEmpty) {
      setState(() { _loading = false; _items = const []; });
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final data = await widget.service.browse(widget.host, source: _source, path: path);
      final rawItems = data['entries'];
      final items = rawItems is List
          ? rawItems.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
          : <Map<String, dynamic>>[];
      if (mounted) setState(() {
        _items = items;
        _path = (data['path'] ?? path).toString();
        _rootPath = (data['root'] ?? _rootPath).toString();
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _text(Map<String, dynamic> item, String key, [String fallback = '']) =>
      (item[key] ?? fallback).toString();

  bool _directory(Map<String, dynamic> item) {
    final type = _text(item, 'type').toLowerCase();
    return item['directory'] == true || item['is_dir'] == true || type == 'directory' || type == 'folder';
  }

  Future<void> _open(Map<String, dynamic> item) async {
    if (_directory(item)) {
      await _browse(_text(item, 'path', _text(item, 'name')));
      return;
    }
    try {
      await widget.service.play(
        widget.host,
        source: _source,
        path: _text(item, 'path', _text(item, 'name')),
      );
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Playing in MiSTer Hi-Fi.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString())));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final pagePadding = isLandscape ? 8.0 : 16.0;

    return Scaffold(
        appBar: AppBar(title: const Text('MiSTer Hi-Fi')),
        body: Column(children: [
          Padding(
            padding: EdgeInsets.all(pagePadding),
            child: Column(children: [
              DropdownButtonFormField<String>(
                initialValue: _source.isEmpty ? null : _source,
                decoration: const InputDecoration(labelText: 'Source'),
                items: _sources.map((s) {
                  final id = (s['id'] ?? '').toString();
                  return DropdownMenuItem(value: id, child: Text((s['name'] ?? id).toString()));
                }).toList(),
                onChanged: (value) async {
                  if (value == null) return;
                  setState(() { _source = value; _rootPath = ''; });
                  await _browse('');
                },
              ),
              if (_path.isNotEmpty && _path != _rootPath)
                ListTile(
                  dense: isLandscape,
                  visualDensity: isLandscape ? VisualDensity.compact : null,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.arrow_upward),
                  title: const Text('Up'),
                  subtitle: Text(_path),
                  onTap: () {
                    final parts = _path.split('/')..removeWhere((e) => e.isEmpty);
                    if (parts.isNotEmpty) parts.removeLast();
                    _browse(parts.join('/'));
                  },
                ),
            ]),
          ),
          if (_loading) const LinearProgressIndicator(),
          if (_error != null) Padding(padding: EdgeInsets.all(pagePadding), child: Text(_error!)),
          Expanded(
            child: ListView.builder(
              itemCount: _items.length,
              itemBuilder: (context, index) {
                final item = _items[index];
                final directory = _directory(item);
                return ListTile(
                  leading: Icon(directory ? Icons.folder : Icons.music_note),
                  title: Text(_text(item, 'name', _text(item, 'title', 'Unknown'))),
                  subtitle: _text(item, 'artist').isEmpty ? null : Text(_text(item, 'artist')),
                  trailing: directory ? const Icon(Icons.chevron_right) : const Icon(Icons.play_arrow),
                  onTap: () => _open(item),
                );
              },
            ),
          ),
        ]),
      );
  }
}
