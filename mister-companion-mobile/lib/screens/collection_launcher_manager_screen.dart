import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;

import '../services/connection_service.dart';

const String _collectionsRoot =
    '/media/fat/Scripts/.config/CollectionLauncher/Collections';

class CollectionLauncherManagerScreen extends StatefulWidget {
  final ConnectionService connectionService;

  const CollectionLauncherManagerScreen({
    super.key,
    required this.connectionService,
  });

  @override
  State<CollectionLauncherManagerScreen> createState() =>
      _CollectionLauncherManagerScreenState();
}

class _CollectionLauncherManagerScreenState
    extends State<CollectionLauncherManagerScreen> {
  bool _loading = true;
  String? _error;
  List<_CollectionRef> _collections = const [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  String _quote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

  Future<void> _reload() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.connectionService.runCommand(
        "find ${_quote(_collectionsRoot)} -mindepth 2 -maxdepth 2 "
        "-type f -name collection.json -print 2>/dev/null",
      );
      final refs = <_CollectionRef>[];
      for (final path in result.message
          .split(RegExp(r'[\r\n]+'))
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)) {
        final read = await widget.connectionService
            .runCommand('cat ${_quote(path)} 2>/dev/null');
        try {
          final decoded = jsonDecode(read.message);
          if (decoded is! Map) continue;
          refs.add(_CollectionRef(
            folder: path.substring(0, path.length - '/collection.json'.length),
            data: Map<String, dynamic>.from(decoded),
          ));
        } catch (_) {}
      }
      refs.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      if (mounted) setState(() => _collections = refs);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openEditor([_CollectionRef? existing]) async {
    final changed = await Navigator.of(context).push<bool>(
          MaterialPageRoute(
            builder: (_) => _CollectionEditorScreen(
              connectionService: widget.connectionService,
              existing: existing,
            ),
          ),
        ) ??
        false;
    if (changed) await _reload();
  }

  Future<void> _delete(_CollectionRef ref) async {
    final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Delete Collection?'),
            content: Text('Delete "${ref.title}" and its collection assets?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;
    if (!yes) return;
    await widget.connectionService.runCommand('rm -rf -- ${_quote(ref.folder)}');
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Collection Launcher')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : () => _openEditor(),
        icon: const Icon(Icons.add),
        label: const Text('Add Collection'),
      ),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 96),
          children: [
            if (_loading) const LinearProgressIndicator(),
            if (_error != null)
              Card(
                color: Theme.of(context).colorScheme.errorContainer,
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text(_error!),
                ),
              ),
            if (!_loading && _collections.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 64, horizontal: 24),
                child: Center(
                  child: Text(
                    'No collections found.\nTap Add Collection to create one.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            for (final collection in _collections)
              Card(
                child: ListTile(
                  title: Text(collection.title),
                  subtitle: Text(
                    'ID: ${collection.id}  •  ${collection.gameCount} '
                    '${collection.gameCount == 1 ? 'game' : 'games'}',
                  ),
                  onTap: () => _openEditor(collection),
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'edit') _openEditor(collection);
                      if (value == 'delete') _delete(collection);
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'edit', child: Text('Edit')),
                      PopupMenuItem(value: 'delete', child: Text('Delete')),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _CollectionEditorScreen extends StatefulWidget {
  final ConnectionService connectionService;
  final _CollectionRef? existing;

  const _CollectionEditorScreen({
    required this.connectionService,
    this.existing,
  });

  @override
  State<_CollectionEditorScreen> createState() => _CollectionEditorScreenState();
}

class _CollectionEditorScreenState extends State<_CollectionEditorScreen> {
  late final TextEditingController _title;
  late final TextEditingController _id;
  late Map<String, dynamic> _base;
  late List<Map<String, dynamic>> _entries;
  _PendingAsset? _wallpaper;
  _PendingAsset? _logo;
  _PendingAsset? _music;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _base = Map<String, dynamic>.from(widget.existing?.data ?? const {});
    _title = TextEditingController(text: (_base['title'] ?? '').toString());
    _id = TextEditingController(text: (_base['id'] ?? '').toString());
    final rawEntries = _base['entries'];
    _entries = rawEntries is List
        ? rawEntries.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : <Map<String, dynamic>>[];
  }

  @override
  void dispose() {
    _title.dispose();
    _id.dispose();
    super.dispose();
  }

  Future<_PendingAsset?> _pickAsset(_AssetKind kind, {bool fromUrl = false}) async {
    Uint8List bytes;
    String filename;
    if (fromUrl) {
      final controller = TextEditingController();
      final url = await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(kind == _AssetKind.music ? 'Music URL' : 'Image URL'),
          content: TextField(
            controller: controller,
            keyboardType: TextInputType.url,
            autocorrect: false,
            decoration: const InputDecoration(hintText: 'https://...'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(context, controller.text.trim()),
              child: const Text('Download'),
            ),
          ],
        ),
      );
      controller.dispose();
      if (url == null || url.isEmpty) return null;
      final response = await http.get(
        Uri.parse(url),
        headers: const {'User-Agent': 'MiSTerCompanionMobile'},
      ).timeout(const Duration(seconds: 30));
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw Exception('Download failed: HTTP ${response.statusCode}');
      }
      bytes = response.bodyBytes;
      filename = Uri.tryParse(url)?.pathSegments.lastOrNull ?? 'asset';
    } else {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: kind == _AssetKind.music
            ? const ['wav']
            : const ['png', 'jpg', 'jpeg', 'webp', 'bmp'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return null;
      final file = result.files.single;
      filename = file.name;
      if (file.bytes != null) {
        bytes = file.bytes!;
      } else if (file.path != null) {
        bytes = await File(file.path!).readAsBytes();
      } else {
        throw Exception('Unable to read the selected file.');
      }
    }

    if (kind == _AssetKind.music) {
      if (!filename.toLowerCase().endsWith('.wav') ||
          bytes.length < 12 ||
          ascii.decode(bytes.take(4).toList(), allowInvalid: true) != 'RIFF') {
        throw Exception('Music must be a WAV file.');
      }
      return _PendingAsset('music.wav', bytes);
    }

    final decoded = img.decodeImage(bytes);
    if (decoded == null) throw Exception('Unsupported image file.');
    final processed = switch (kind) {
      _AssetKind.wallpaper => _wallpaperImage(decoded),
      _AssetKind.logo => _boundedImage(decoded, 600, 200),
      _AssetKind.artwork => _boundedImage(decoded, 500, 500),
      _AssetKind.music => decoded,
    };
    final outName = switch (kind) {
      _AssetKind.wallpaper => 'wallpaper.png',
      _AssetKind.logo => 'logo.png',
      _AssetKind.artwork => 'artwork.png',
      _AssetKind.music => 'music.wav',
    };
    return _PendingAsset(outName, Uint8List.fromList(img.encodePng(processed)));
  }

  img.Image _wallpaperImage(img.Image source) {
    const targetW = 1280;
    const targetH = 720;
    final scale = math.max(targetW / source.width, targetH / source.height);
    final resized = img.copyResize(
      source,
      width: (source.width * scale).round(),
      height: (source.height * scale).round(),
      interpolation: img.Interpolation.cubic,
    );
    return img.copyCrop(
      resized,
      x: math.max(0, (resized.width - targetW) ~/ 2),
      y: math.max(0, (resized.height - targetH) ~/ 2),
      width: targetW,
      height: targetH,
    );
  }

  img.Image _boundedImage(img.Image source, int maxW, int maxH) {
    if (source.width <= maxW && source.height <= maxH) return source;
    final scale = math.min(maxW / source.width, maxH / source.height);
    return img.copyResize(
      source,
      width: math.max(1, (source.width * scale).round()),
      height: math.max(1, (source.height * scale).round()),
      interpolation: img.Interpolation.cubic,
    );
  }

  Future<void> _chooseAsset(_AssetKind kind, {bool fromUrl = false}) async {
    try {
      final asset = await _pickAsset(kind, fromUrl: fromUrl);
      if (asset == null || !mounted) return;
      setState(() {
        if (kind == _AssetKind.wallpaper) _wallpaper = asset;
        if (kind == _AssetKind.logo) _logo = asset;
        if (kind == _AssetKind.music) _music = asset;
      });
    } catch (e) {
      _message(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _editGame([int? index]) async {
    final initial = index == null ? null : _entries[index];
    final value = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) => _GameEditorScreen(
          connectionService: widget.connectionService,
          initial: initial,
          artworkPicker: ({bool fromUrl = false}) =>
              _pickAsset(_AssetKind.artwork, fromUrl: fromUrl),
        ),
      ),
    );
    if (value == null || !mounted) return;
    setState(() {
      if (index == null) {
        _entries.add(value);
      } else {
        _entries[index] = value;
      }
    });
  }

  String _safeFolderName(String value) {
    var text = value.trim().replaceAll(RegExp(r'[\\/:*?"<>|]'), '-');
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return text.isEmpty ? 'Collection' : text;
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    final id = _id.text.trim();
    if (title.isEmpty || id.isEmpty) {
      _message('Title and ID are required.');
      return;
    }
    if (_entries.isEmpty) {
      _message('Add at least one game.');
      return;
    }
    setState(() => _saving = true);
    try {
      final folder = widget.existing?.folder ?? '$_collectionsRoot/${_safeFolderName(title)}';
      final map = Map<String, dynamic>.from(_base)
        ..['id'] = id
        ..['title'] = title;

      final uploads = <BatchUploadItem>[];
      if (_wallpaper != null) {
        map['wallpaper'] = 'wallpaper.png';
        uploads.add(BatchUploadItem(remotePath: '$folder/wallpaper.png', bytes: _wallpaper!.bytes));
      } else if ((map['wallpaper'] ?? '').toString().isEmpty) {
        _message('A wallpaper is required.');
        return;
      }
      if (_logo != null) {
        map['logo'] = 'logo.png';
        uploads.add(BatchUploadItem(remotePath: '$folder/logo.png', bytes: _logo!.bytes));
      }
      if (_music != null) {
        map['music'] = 'music.wav';
        uploads.add(BatchUploadItem(remotePath: '$folder/music.wav', bytes: _music!.bytes));
      }

      for (var i = 0; i < _entries.length; i++) {
        final pending = _entries[i].remove('__artwork_bytes');
        if (pending is List<int>) {
          final name = 'game_${i + 1}.png';
          _entries[i]['artwork'] = 'artwork/$name';
          uploads.add(BatchUploadItem(remotePath: '$folder/artwork/$name', bytes: pending));
        }
      }
      map['entries'] = _entries;
      uploads.add(BatchUploadItem(
        remotePath: '$folder/collection.json',
        bytes: utf8.encode(const JsonEncoder.withIndent('  ').convert(map)),
      ));
      final result = await widget.connectionService.uploadBytesBatch(items: uploads);
      if (!result.success) throw Exception(result.errors.join('\n'));
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      _message(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _message(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _assetCard({
    required String title,
    required String current,
    required _AssetKind kind,
    required String help,
    bool optional = false,
  }) {
    final pending = kind == _AssetKind.wallpaper
        ? _wallpaper
        : kind == _AssetKind.logo
            ? _logo
            : kind == _AssetKind.music
                ? _music
                : null;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(optional ? '$title (optional)' : title,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(pending?.name ?? (current.isEmpty ? 'Not selected' : current)),
            const SizedBox(height: 4),
            Text(help, style: Theme.of(context).textTheme.bodySmall),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(onPressed: _saving ? null : () => _chooseAsset(kind), child: const Text('Upload')),
                OutlinedButton(onPressed: _saving ? null : () => _chooseAsset(kind, fromUrl: true), child: const Text('URL')),
                if (optional && (pending != null || current.isNotEmpty))
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => setState(() {
                              if (kind == _AssetKind.logo) {
                                _logo = null;
                                _base.remove('logo');
                              } else if (kind == _AssetKind.music) {
                                _music = null;
                                _base.remove('music');
                              }
                            }),
                    child: const Text('Remove'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.existing == null ? 'Add Collection' : 'Edit Collection')),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(child: OutlinedButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel'))),
            const SizedBox(width: 12),
            Expanded(child: FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving...' : 'Save Collection'))),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
        children: [
          TextField(controller: _title, decoration: const InputDecoration(labelText: 'Title', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _id, decoration: const InputDecoration(labelText: 'ID', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          _assetCard(title: 'Wallpaper', current: (_base['wallpaper'] ?? '').toString(), kind: _AssetKind.wallpaper, help: 'Automatically resized and cropped to 1280×720.'),
          _assetCard(title: 'Logo', current: (_base['logo'] ?? '').toString(), kind: _AssetKind.logo, help: 'Maximum 600×200. Aspect ratio is preserved.', optional: true),
          _assetCard(title: 'Music', current: (_base['music'] ?? '').toString(), kind: _AssetKind.music, help: 'WAV files only.', optional: true),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(child: Text('Games', style: Theme.of(context).textTheme.titleLarge)),
              FilledButton.tonalIcon(onPressed: _saving ? null : () => _editGame(), icon: const Icon(Icons.add), label: const Text('Add Game')),
            ],
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < _entries.length; i++)
            Card(
              child: ListTile(
                title: Text((_entries[i]['label'] ?? 'Game ${i + 1}').toString()),
                subtitle: Text(((_entries[i]['launch'] as Map?)?['system'] ?? '').toString()),
                onTap: () => _editGame(i),
                trailing: IconButton(
                  onPressed: _saving ? null : () => setState(() => _entries.removeAt(i)),
                  icon: const Icon(Icons.delete_outline),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

typedef _ArtworkPicker = Future<_PendingAsset?> Function({bool fromUrl});

class _GameEditorScreen extends StatefulWidget {
  final ConnectionService connectionService;
  final Map<String, dynamic>? initial;
  final _ArtworkPicker artworkPicker;

  const _GameEditorScreen({
    required this.connectionService,
    required this.initial,
    required this.artworkPicker,
  });

  @override
  State<_GameEditorScreen> createState() => _GameEditorScreenState();
}

class _GameEditorScreenState extends State<_GameEditorScreen> {
  late final TextEditingController _label;
  late Map<String, dynamic> _base;
  late String _system;
  late Map<String, String> _paths;
  late String _ram;
  _PendingAsset? _artwork;

  @override
  void initState() {
    super.initState();
    _base = Map<String, dynamic>.from(widget.initial ?? const {});
    _label = TextEditingController(text: (_base['label'] ?? '').toString());
    final launch = _base['launch'] is Map ? Map<String, dynamic>.from(_base['launch'] as Map) : <String, dynamic>{};
    _system = (launch['system'] ?? 'PSX').toString();
    if (!_systemPresets.containsKey(_system)) _system = 'PSX';
    _ram = (launch['ram'] ?? 'none').toString();
    _paths = <String, String>{};
    if (launch['path'] != null) {
      final roles = _systemPresets[_system] ?? const {};
      final role = roles.keys.isNotEmpty ? roles.keys.first : 'game';
      _paths[role] = launch['path'].toString();
    }
    final files = launch['files'];
    if (files is List) {
      for (final item in files.whereType<Map>()) {
        final role = (item['role'] ?? '').toString();
        final path = (item['path'] ?? '').toString();
        if (role.isNotEmpty && path.isNotEmpty) _paths[role] = path;
      }
    }
  }

  @override
  void dispose() {
    _label.dispose();
    super.dispose();
  }

  Future<void> _browse(String role, _RolePreset preset) async {
    final selected = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => _RemoteGameBrowserScreen(
          connectionService: widget.connectionService,
          arcade: _system == 'Arcade',
          extensions: preset.extensions,
        ),
      ),
    );
    if (selected != null && mounted) setState(() => _paths[role] = selected);
  }

  Future<void> _pickArtwork({bool fromUrl = false}) async {
    try {
      final art = await widget.artworkPicker(fromUrl: fromUrl);
      if (art != null && mounted) setState(() => _artwork = art);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    }
  }

  void _save() {
    final label = _label.text.trim();
    final selected = _paths.entries.where((e) => e.value.trim().isNotEmpty).toList();
    if (label.isEmpty || selected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Game label and at least one game file are required.')),
      );
      return;
    }
    final result = Map<String, dynamic>.from(_base);
    result['label'] = label;
    if (_artwork != null) {
      result['__artwork_bytes'] = _artwork!.bytes;
      result['artwork'] = 'artwork/pending.png';
    } else if ((result['artwork'] ?? '').toString().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Artwork is required.')),
      );
      return;
    }

    final launch = <String, dynamic>{'system': _system};
    if (_system == 'Saturn' && _ram != 'none') launch['ram'] = _ram;
    final roleCount = (_systemPresets[_system] ?? const <String, _RolePreset>{}).length;
    if (selected.length == 1 && roleCount == 1) {
      launch['path'] = selected.single.value;
    } else {
      launch['files'] = [for (final entry in selected) {'role': entry.key, 'path': entry.value}];
    }
    result['launch'] = launch;
    Navigator.pop(context, result);
  }

  @override
  Widget build(BuildContext context) {
    final roles = _systemPresets[_system] ?? const <String, _RolePreset>{};
    return Scaffold(
      appBar: AppBar(title: Text(widget.initial == null ? 'Add Game' : 'Edit Game')),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(12),
        child: FilledButton(onPressed: _save, child: const Text('Save Game')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          TextField(controller: _label, decoration: const InputDecoration(labelText: 'Game label', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          DropdownButtonFormField<String>(
            value: _system,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'System', border: OutlineInputBorder()),
            items: [for (final name in _systemPresets.keys) DropdownMenuItem(value: name, child: Text(name))],
            onChanged: (value) {
              if (value == null) return;
              setState(() {
                _system = value;
                _paths = {};
                _ram = 'none';
              });
            },
          ),
          const SizedBox(height: 12),
          for (final entry in roles.entries)
            Card(
              child: ListTile(
                title: Text(entry.value.label),
                subtitle: Text(_paths[entry.key]?.isNotEmpty == true ? _paths[entry.key]! : 'Supported: ${entry.value.extensions.join(', ')}'),
                trailing: const Icon(Icons.folder_open),
                onTap: () => _browse(entry.key, entry.value),
              ),
            ),
          if (_system == 'Saturn') ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _ram,
              decoration: const InputDecoration(labelText: 'RAM expansion', border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'none', child: Text('None')),
                DropdownMenuItem(value: '1MB', child: Text('1MB')),
                DropdownMenuItem(value: '4MB', child: Text('4MB')),
              ],
              onChanged: (value) => setState(() => _ram = value ?? 'none'),
            ),
          ],
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Artwork', style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(_artwork?.name ?? (_base['artwork'] ?? 'Not selected').toString()),
                  const SizedBox(height: 4),
                  const Text('Maximum 500×500. Aspect ratio is preserved.'),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      OutlinedButton(onPressed: () => _pickArtwork(), child: const Text('Upload')),
                      OutlinedButton(onPressed: () => _pickArtwork(fromUrl: true), child: const Text('URL')),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RemoteGameBrowserScreen extends StatefulWidget {
  final ConnectionService connectionService;
  final bool arcade;
  final List<String> extensions;

  const _RemoteGameBrowserScreen({
    required this.connectionService,
    required this.arcade,
    required this.extensions,
  });

  @override
  State<_RemoteGameBrowserScreen> createState() => _RemoteGameBrowserScreenState();
}

class _RemoteGameBrowserScreenState extends State<_RemoteGameBrowserScreen> {
  late final TextEditingController _search;
  bool _loading = true;
  String? _path;
  List<_RemoteEntry> _entries = const [];

  List<String> _roots = const [];

  @override
  void initState() {
    super.initState();
    _search = TextEditingController()..addListener(() => setState(() {}));
    _loadRoots();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  String _quote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

  Future<void> _loadRoots() async {
    final roots = widget.arcade
        ? <String>['/media/fat/_Arcade']
        : <String>['/media/fat/games', '/media/fat/cifs/games'];
    final mountResult = await widget.connectionService.runCommand(
      "awk '{print \$2}' /proc/mounts 2>/dev/null",
    );
    final usbMounts = <(int, String)>[];
    for (final rawPath in mountResult.message.split(RegExp(r'[\r\n]+'))) {
      final path = rawPath.trim().replaceAll(r'\040', ' ');
      final match = RegExp(r'^/media/usb(\d+)$').firstMatch(path);
      if (match != null) usbMounts.add((int.parse(match.group(1)!), path));
    }
    usbMounts.sort((a, b) => a.$1.compareTo(b.$1));
    for (final mount in usbMounts) {
      final path = '${mount.$2}/${widget.arcade ? '_Arcade' : 'games'}';
      if (!roots.contains(path)) roots.add(path);
    }

    final available = <_RemoteEntry>[];
    for (final root in roots) {
      final result = await widget.connectionService.runCommand('[ -d ${_quote(root)} ] && echo yes || echo no');
      if (result.message.trim() != 'yes') continue;
      final usb = RegExp(r'^/media/usb(\d+)/').firstMatch(root);
      final label = usb != null
          ? 'USB Drive ${usb.group(1)}'
          : root.startsWith('/media/fat/cifs/')
              ? 'CIFS'
              : 'SD Card';
      available.add(_RemoteEntry(label, root, true));
    }
    if (!mounted) return;
    setState(() {
      _roots = available.map((entry) => entry.path).toList();
      _path = null;
      _entries = available;
      _loading = false;
    });
  }

  Future<void> _open(String path) async {
    setState(() {
      _loading = true;
      _path = path;
    });
    final q = _quote(path);
    final result = await widget.connectionService.runCommand(
      "for p in $q/* $q/.[!.]* $q/..?*; do "
      "[ -e \"\$p\" ] || continue; n=\${p##*/}; "
      "if [ -d \"\$p\" ]; then printf 'd\\t%s\\n' \"\$n\"; "
      "else printf 'f\\t%s\\n' \"\$n\"; fi; done",
    );
    final values = <_RemoteEntry>[];
    for (final line in result.message.split(RegExp(r'[\r\n]+'))) {
      final tab = line.indexOf('\t');
      if (tab <= 0) continue;
      final type = line.substring(0, tab);
      final name = line.substring(tab + 1);
      final full = '$path/$name';
      if (type == 'd') {
        values.add(_RemoteEntry(name, full, true));
      } else {
        final low = name.toLowerCase();
        if (widget.extensions.any((ext) => low.endsWith(ext.toLowerCase()))) {
          values.add(_RemoteEntry(name, full, false));
        }
      }
    }
    values.sort((a, b) {
      if (a.directory != b.directory) return a.directory ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    if (mounted) setState(() { _entries = values; _loading = false; });
  }

  Future<void> _back() async {
    final current = _path;
    if (current == null) return;
    if (_roots.contains(current)) {
      await _loadRoots();
      return;
    }
    final slash = current.lastIndexOf('/');
    final parent = slash > 0 ? current.substring(0, slash) : '/';
    if (_roots.any((root) => parent.startsWith(root))) {
      await _open(parent);
    } else {
      await _loadRoots();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final query = _search.text.trim().toLowerCase();
    final visible = _entries.where((e) => query.isEmpty || e.name.toLowerCase().contains(query)).toList();
    return PopScope(
      canPop: _path == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _path != null) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_path ?? 'Select Location'),
          leading: _path == null ? null : IconButton(onPressed: _back, icon: const Icon(Icons.arrow_back)),
        ),
        body: Column(
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(12, isLandscape ? 6 : 12, 12, 4),
              child: TextField(
                controller: _search,
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search),
                  hintText: 'Search this folder',
                  border: const OutlineInputBorder(),
                  isDense: isLandscape,
                ),
              ),
            ),
            if (_loading) const LinearProgressIndicator(),
            Expanded(
              child: ListView.builder(
                itemCount: visible.length,
                itemBuilder: (context, index) {
                  final entry = visible[index];
                  return ListTile(
                    leading: Icon(entry.directory ? Icons.folder : Icons.insert_drive_file),
                    title: Text(entry.name),
                    subtitle: _path == null ? Text(entry.path) : null,
                    onTap: entry.directory ? () => _open(entry.path) : () => Navigator.pop(context, entry.path),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollectionRef {
  final String folder;
  final Map<String, dynamic> data;
  const _CollectionRef({required this.folder, required this.data});
  String get title => (data['title'] ?? folder.split('/').last).toString();
  String get id => (data['id'] ?? '').toString();
  int get gameCount => data['entries'] is List ? (data['entries'] as List).length : 0;
}

class _PendingAsset {
  final String name;
  final Uint8List bytes;
  const _PendingAsset(this.name, this.bytes);
}

enum _AssetKind { wallpaper, logo, music, artwork }

class _RemoteEntry {
  final String name;
  final String path;
  final bool directory;
  const _RemoteEntry(this.name, this.path, this.directory);
}

class _RolePreset {
  final String label;
  final List<String> extensions;
  const _RolePreset(this.label, this.extensions);
}

const Map<String, Map<String, _RolePreset>> _systemPresets = {
  'AcornAtom': {
    'game': _RolePreset('-', ['.vhd']),
  },
  'AcornElectron': {
    'game': _RolePreset('-', ['.vhd']),
  },
  'AdventureVision': {
    'game': _RolePreset('Game', ['.bin']),
  },
  'AliceMC10': {
    'tape': _RolePreset('Tape', ['.c10']),
  },
  'Amiga': {
    'floppy1': _RolePreset('df0', ['.adf']),
  },
  'AmigaCD32': {
    'cd': _RolePreset('CD Image', ['.cue', '.chd']),
  },
  'Amstrad': {
    'floppy1': _RolePreset('A:', ['.dsk']),
    'floppy2': _RolePreset('B:', ['.dsk']),
    'expansion': _RolePreset('Expansion', ['.e??']),
    'tape': _RolePreset('Tape', ['.cdt']),
  },
  'AmstradPCW': {
    'floppy1': _RolePreset('A:', ['.dsk']),
    'floppy2': _RolePreset('B:', ['.dsk']),
  },
  'ao486': {
    'floppy1': _RolePreset('Floppy A:', ['.img', '.ima', '.vfd']),
    'hdd': _RolePreset('IDE 0-0', ['.vhd']),
    'cd': _RolePreset('CD', ['.iso']),
  },
  'Apogee': {
    'game': _RolePreset('-', ['.rka', '.rkr', '.gam']),
  },
  'AppleI': {
    'ascii': _RolePreset('ASCII', ['.txt']),
  },
  'AppleII': {
    'game': _RolePreset('-', ['.nib', '.dsk', '.do', '.po', '.hdv']),
  },
  'Aquarius': {
    'cart': _RolePreset('Cartridge', ['.bin']),
    'tape': _RolePreset('Tape', ['.caq']),
  },
  'Arcade': {
    'mra': _RolePreset('MRA', ['.mra']),
  },
  'MiSTerDVD': {
    'video': _RolePreset('Video', ['.iso', '.bin', '.img', '.dat', '.vob', '.mpg', '.m2v']),
  },
  'Arcadia': {
    'cart': _RolePreset('Cartridge', ['.bin']),
  },
  'Arduboy': {
    'game': _RolePreset('-', ['.bin', '.hex']),
  },
  'Astrocade': {
    'game': _RolePreset('-', ['.bin']),
  },
  'Atari2600': {
    'game': _RolePreset('-', ['.a26']),
  },
  'Atari5200': {
    'cart': _RolePreset('Cart', ['.car', '.a52', '.bin', '.rom']),
  },
  'Atari7800': {
    'game': _RolePreset('-', ['.a78', '.bin']),
  },
  'Atari800': {
    'd1': _RolePreset('D1', ['.atr', '.xex', '.xfd', '.atx']),
    'd2': _RolePreset('D2', ['.atr', '.xex', '.xfd', '.atx']),
    'cart': _RolePreset('Cartridge', ['.car', '.rom', '.bin']),
  },
  'AtariLynx': {
    'game': _RolePreset('-', ['.lnx']),
  },
  'BBCMicro': {
    'game': _RolePreset('-', ['.vhd', '.ssd', '.dsd']),
  },
  'BK0011M': {
    'game': _RolePreset('-', ['.bin']),
    'fdda': _RolePreset('FDD(A)', ['.dsk']),
    'fddb': _RolePreset('FDD(B)', ['.dsk']),
    'hdd': _RolePreset('HDD', ['.vhd']),
  },
  'C16': {
    '8': _RolePreset('#8', ['.d64', '.g64']),
    '9': _RolePreset('#9', ['.d64', '.g64']),
    'game': _RolePreset('-', ['.prg', '.tap', '.bin']),
  },
  'C64': {
    '8': _RolePreset('#8', ['.d64', '.g64', '.t64', '.d81']),
    '9': _RolePreset('#9', ['.d64', '.g64', '.t64', '.d81']),
    'game': _RolePreset('-', ['.prg', '.crt', '.reu', '.tap']),
  },
  'CasioPV1000': {
    'cart': _RolePreset('Cartridge', ['.bin']),
  },
  'CasioPV2000': {
    'cart': _RolePreset('Cartridge', ['.bin']),
  },
  'CDI': {
    'game': _RolePreset('-', ['.cue', '.chd']),
  },
  'ChannelF': {
    'game': _RolePreset('-', ['.rom', '.bin']),
  },
  'Chip8': {
    'game': _RolePreset('-', ['.ch8']),
  },
  'CoCo2': {
    'cart': _RolePreset('Cartridge', ['.rom', '.ccc']),
    'diskdrive0': _RolePreset('Disk Drive 0', ['.dsk']),
    'diskdrive1': _RolePreset('Disk Drive 1', ['.dsk']),
    'diskdrive2': _RolePreset('Disk Drive 2', ['.dsk']),
    'diskdrive3': _RolePreset('Disk Drive 3', ['.dsk']),
    'tape': _RolePreset('Cassette', ['.cas']),
  },
  'ColecoVision': {
    'game': _RolePreset('-', ['.col', '.bin', '.rom']),
  },
  'CreatiVision': {
    'cart': _RolePreset('Cartridge', ['.rom', '.bin']),
    'basic': _RolePreset('BASIC', ['.bas']),
  },
  'EDSAC': {
    'tape': _RolePreset('Tape', ['.tap']),
  },
  'FDS': {
    'game': _RolePreset('-', ['.fds']),
  },
  'Galaksija': {
    'game': _RolePreset('-', ['.tap']),
  },
  'Gamate': {
    'game': _RolePreset('-', ['.bin']),
  },
  'Gameboy': {
    'game': _RolePreset('-', ['.gb']),
  },
  'Gameboy2P': {
    'game': _RolePreset('-', ['.gb', '.gbc']),
  },
  'GameboyColor': {
    'game': _RolePreset('-', ['.gbc']),
  },
  'GameGear': {
    'game': _RolePreset('-', ['.gg']),
  },
  'GameNWatch': {
    'game': _RolePreset('-', ['.bin']),
  },
  'GBA': {
    'game': _RolePreset('-', ['.gba']),
  },
  'GBA2P': {
    'game': _RolePreset('-', ['.gba']),
  },
  'Genesis': {
    'game': _RolePreset('-', ['.bin', '.gen', '.md']),
  },
  'Groovy': {
    'gmc': _RolePreset('GMC', ['.gmc']),
  },
  'Intellivision': {
    'game': _RolePreset('-', ['.int', '.bin']),
  },
  'Interact': {
    'tape': _RolePreset('Tape', ['.cin', '.k7']),
  },
  'Jaguar': {
    'game': _RolePreset('-', ['.jag', '.j64', '.rom', '.bin']),
  },
  'Jupiter': {
    'game': _RolePreset('-', ['.ace']),
  },
  'Laser': {
    'vzimage': _RolePreset('VZ Image', ['.vz']),
  },
  'Lynx48': {
    'tape': _RolePreset('Cassette', ['.tap']),
  },
  'MacPlus': {
    'prifloppy': _RolePreset('Pri Floppy', ['.dsk']),
    'secfloppy': _RolePreset('Sec Floppy', ['.dsk']),
    'scsi6': _RolePreset('SCSI-6', ['.img', '.vhd']),
    'scsi5': _RolePreset('SCSI-5', ['.img', '.vhd']),
  },
  'MasterSystem': {
    'game': _RolePreset('-', ['.sms']),
  },
  'MegaCD': {
    'disk': _RolePreset('Disk', ['.cue', '.chd']),
  },
  'MegaDuck': {
    'game': _RolePreset('-', ['.bin']),
  },
  'MSX': {
    'game': _RolePreset('-', ['.vhd']),
  },
  'MSX1': {
    'floppy1': _RolePreset('Drive A:', ['.dsk']),
    'slota': _RolePreset('SLOT A', ['.rom']),
    'slotb': _RolePreset('SLOT B', ['.rom']),
  },
  'MultiComp': {
    'game': _RolePreset('-', ['.img']),
  },
  'NeoGeo': {
    'cart': _RolePreset('ROM set', ['.neo']),
  },
  'NeoGeoCD': {
    'cd': _RolePreset('CD Image', ['.cue', '.chd']),
  },
  'NES': {
    'game': _RolePreset('-', ['.nes']),
  },
  'NESMusic': {
    'game': _RolePreset('-', ['.nsf']),
  },
  'Nintendo64': {
    'game': _RolePreset('-', ['.n64', '.z64']),
  },
  'Odyssey2': {
    'cart': _RolePreset('Cartridge', ['.bin']),
  },
  'Orao': {
    'game': _RolePreset('-', ['.tap']),
  },
  'Oric': {
    'floppy1': _RolePreset('Drive A:', ['.dsk']),
  },
  'PCXT': {
    'floppy1': _RolePreset('Floppy A:', ['.img', '.ima', '.vfd']),
    'floppy2': _RolePreset('Floppy B:', ['.img', '.ima', '.vfd']),
    'hdd': _RolePreset('IDE 0-0', ['.vhd']),
    'hdd2': _RolePreset('IDE 0-1', ['.vhd']),
  },
  'PDP1': {
    'game': _RolePreset('-', ['.pdp', '.rim', '.bin']),
  },
  'PET2001': {
    'game': _RolePreset('-', ['.prg', '.tap']),
  },
  'PMD85': {
    'rompack': _RolePreset('ROM Pack', ['.rmm']),
  },
  'PocketChallengeV2': {
    'rom': _RolePreset('ROM', ['.pc2']),
  },
  'PokemonMini': {
    'rom': _RolePreset('ROM', ['.min']),
  },
  'PSX': {
    'cd': _RolePreset('CD', ['.cue', '.chd']),
    'exe': _RolePreset('Exe', ['.exe']),
  },
  'QL': {
    'hdd': _RolePreset('HD Image', ['.win']),
    'mdvimage': _RolePreset('MDV Image', ['.mdv']),
  },
  'RX78': {
    'cart': _RolePreset('Cartridge', ['.bin']),
  },
  'SAMCoupe': {
    'drive1': _RolePreset('Drive 1', ['.dsk', '.mgt', '.img']),
    'drive2': _RolePreset('Drive 2', ['.dsk', '.mgt', '.img']),
  },
  'Saturn': {
    'disk': _RolePreset('Disk', ['.cue', '.chd']),
  },
  'Sega32X': {
    'game': _RolePreset('-', ['.32x']),
  },
  'SG1000': {
    'sg1000': _RolePreset('SG-1000', ['.sg']),
  },
  'SNES': {
    'game': _RolePreset('-', ['.sfc', '.smc', '.bin', '.bs']),
  },
  'SNESMusic': {
    'game': _RolePreset('-', ['.spc']),
  },
  'SordM5': {
    'rom': _RolePreset('ROM', ['.bin', '.rom']),
    'tape': _RolePreset('Tape', ['.cas']),
  },
  'Specialist': {
    'tape': _RolePreset('Tape', ['.rks']),
    'disk': _RolePreset('Disk', ['.odi']),
  },
  'SuperGameboy': {
    'game': _RolePreset('-', ['.gb', '.gbc']),
  },
  'SuperGrafx': {
    'supergrafx': _RolePreset('SuperGrafx', ['.sgx']),
  },
  'SuperVision': {
    'cart': _RolePreset('Cartridge', ['.bin', '.sv']),
  },
  'SVI328': {
    'cart': _RolePreset('Cartridge', ['.bin', '.rom']),
    'casfile': _RolePreset('CAS File', ['.cas']),
  },
  'TatungEinstein': {
    'floppy1': _RolePreset('Disk 0', ['.dsk']),
  },
  'TI994A': {
    'fullcart': _RolePreset('Full Cart', ['.m99', '.bin']),
    'romcart': _RolePreset('ROM Cart', ['.bin']),
    'gromcart': _RolePreset('GROM Cart', ['.bin']),
  },
  'TomyTutor': {
    'cart': _RolePreset('Cartridge', ['.bin']),
    'tapeimage': _RolePreset('Tape Image', ['.cas']),
  },
  'TRS80': {
    'floppy1': _RolePreset('Disk 0', ['.dsk', '.jvi']),
    'floppy2': _RolePreset('Disk 1', ['.dsk', '.jvi']),
    'program': _RolePreset('Program', ['.cmd']),
    'tape': _RolePreset('Cassette', ['.cas']),
  },
  'TSConf': {
    'virtualsd': _RolePreset('Virtual SD', ['.vhd']),
  },
  'TurboGrafx16': {
    'turbografx': _RolePreset('TurboGrafx', ['.bin', '.pce']),
  },
  'TurboGrafx16CD': {
    'cd': _RolePreset('CD', ['.cue', '.chd']),
  },
  'UK101': {
    'ascii': _RolePreset('ASCII', ['.txt', '.bas', '.lod']),
  },
  'VC4000': {
    'cart': _RolePreset('Cartridge', ['.bin']),
  },
  'Vector06C': {
    'game': _RolePreset('-', ['.rom', '.com', '.c00', '.edd']),
    'diska': _RolePreset('Disk A', ['.fdd']),
    'diskb': _RolePreset('Disk B', ['.fdd']),
  },
  'Vectrex': {
    'game': _RolePreset('-', ['.vec', '.bin', '.rom']),
  },
  'VIC20': {
    '8': _RolePreset('#8', ['.d64', '.g64']),
    '9': _RolePreset('#9', ['.d64', '.g64']),
    'game': _RolePreset('-', ['.prg', '.crt', '.ct?', '.tap']),
  },
  'WonderSwan': {
    'rom': _RolePreset('ROM', ['.ws']),
  },
  'WonderSwanColor': {
    'rom': _RolePreset('ROM', ['.wsc']),
  },
  'X68000': {
    'floppy1': _RolePreset('FDD0', ['.d88']),
    'floppy2': _RolePreset('FDD1', ['.d88']),
    'hdd': _RolePreset('SASI Hard Disk', ['.hdf']),
    'ram': _RolePreset('RAM', ['.ram']),
  },
  'ZX81': {
    'tape': _RolePreset('Tape', ['.0', '.p']),
  },
  'ZXNext': {
    'c': _RolePreset('C:', ['.vhd']),
    'd': _RolePreset('D:', ['.vhd']),
    'tape': _RolePreset('Tape', ['.tzx', '.csw']),
  },
  'ZXSpectrum': {
    'disk': _RolePreset('Disk', ['.trd', '.img', '.dsk', '.mgt']),
    'tape': _RolePreset('Tape', ['.tap', '.csw', '.tzx']),
    'snapshot': _RolePreset('Snapshot', ['.z80', '.sna']),
    'divmmc': _RolePreset('DivMMC', ['.vhd']),
  },
};

extension _LastOrNull<T> on List<T> {
  T? get lastOrNull => isEmpty ? null : last;
}
