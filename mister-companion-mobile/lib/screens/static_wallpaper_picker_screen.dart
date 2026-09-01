import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../features/scripts/actions/static_wallpaper_actions.dart';
import '../services/connection_service.dart';

class StaticWallpaperPickerScreen extends StatefulWidget {
  const StaticWallpaperPickerScreen({super.key});

  @override
  State<StaticWallpaperPickerScreen> createState() =>
      _StaticWallpaperPickerScreenState();
}

class _StaticWallpaperPickerScreenState
    extends State<StaticWallpaperPickerScreen> {
  final ConnectionService _connectionService = ConnectionService.instance;
  late final StaticWallpaperActions _staticWallpaperActions;

  bool _isLoading = true;
  bool _isApplying = false;
  bool _isRefreshing = false;

  List<String> _wallpapers = [];
  String? _selectedWallpaperPath;
  Uint8List? _previewBytes;

  String? _savedWallpaperPath;
  bool _hasActiveWallpaper = false;

  @override
  void initState() {
    super.initState();
    _staticWallpaperActions = StaticWallpaperActions(
      connectionService: _connectionService,
    );
    _loadData();
  }

  String _displayName(String path) {
    final parts = path.split('/');
    return parts.isEmpty ? path : parts.last;
  }

  Future<void> _loadData() async {
    setState(() {
      _isLoading = true;
    });

    await Future.wait([
      _loadWallpaperList(),
      _loadSavedSelection(),
      _loadActiveState(),
    ]);

    if (!mounted) return;

    if (_selectedWallpaperPath != null) {
      await _loadPreview(_selectedWallpaperPath!);
    }

    if (!mounted) return;

    setState(() {
      _isLoading = false;
    });
  }

  Future<void> _loadWallpaperList() async {
    final wallpapers = await _connectionService.listRemoteFiles(
      '/media/fat/wallpapers',
      allowedExtensions: const ['.png', '.jpg', '.jpeg'],
    );

    if (!mounted) return;

    String? selected = _selectedWallpaperPath;
    if (selected == null && wallpapers.isNotEmpty) {
      selected = wallpapers.first;
    } else if (selected != null && !wallpapers.contains(selected)) {
      selected = wallpapers.isNotEmpty ? wallpapers.first : null;
    }

    setState(() {
      _wallpapers = wallpapers;
      _selectedWallpaperPath = selected;
    });
  }

  Future<void> _loadSavedSelection() async {
    final result = await _connectionService.runCommand(
      'cat /media/fat/Scripts/.config/static_wallpaper/selected_wallpaper.txt 2>/dev/null',
    );

    if (!mounted) return;

    final saved = result.success ? result.message.trim() : '';

    setState(() {
      _savedWallpaperPath = saved.isEmpty ? null : saved;
      if (_selectedWallpaperPath == null && saved.isNotEmpty) {
        _selectedWallpaperPath = saved;
      }
    });
  }

  Future<void> _loadActiveState() async {
    final hasActive = await _staticWallpaperActions.hasActiveWallpaper();

    if (!mounted) return;

    setState(() {
      _hasActiveWallpaper = hasActive;
    });
  }

  Future<void> _loadPreview(String remotePath) async {
    setState(() {
      _previewBytes = null;
    });

    final bytes = await _connectionService.readRemoteBytes(remotePath);

    if (!mounted) return;
    if (_selectedWallpaperPath != remotePath) return;

    setState(() {
      _previewBytes = bytes;
    });
  }

  Future<void> _refreshWallpapers() async {
    if (_isRefreshing || _isApplying) return;

    setState(() {
      _isRefreshing = true;
    });

    try {
      await _loadData();
    } finally {
      if (mounted) {
        setState(() {
          _isRefreshing = false;
        });
      }
    }
  }

  Future<void> _selectWallpaper(String path) async {
    if (_isApplying) return;

    setState(() {
      _selectedWallpaperPath = path;
      _previewBytes = null;
    });

    await _loadPreview(path);
  }

  Future<void> _applyWallpaper() async {
    final selectedPath = _selectedWallpaperPath;
    if (selectedPath == null || _isApplying) return;

    setState(() {
      _isApplying = true;
    });

    try {
      final result = await _staticWallpaperActions.applyWallpaper(
        remoteWallpaperPath: selectedPath,
        onLogLine: (_) {},
      );

      if (!mounted) return;

      if (result.success) {
        setState(() {
          _savedWallpaperPath = selectedPath;
          _hasActiveWallpaper = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Static wallpaper applied.')),
        );
        Navigator.of(context).pop(true);
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              result.error.isNotEmpty
                  ? result.error
                  : 'Failed to apply wallpaper.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isApplying = false;
        });
      }
    }
  }

  Widget _buildInfoCard() {
    final savedName = _savedWallpaperPath == null
        ? 'None'
        : _displayName(_savedWallpaperPath!);

    final activeText = _hasActiveWallpaper ? 'Yes' : 'No';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: DefaultTextStyle(
          style: Theme.of(context).textTheme.bodyMedium ?? const TextStyle(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Set Static Wallpaper',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 12),
              Text('Saved selection: $savedName'),
              const SizedBox(height: 6),
              Text('Wallpaper active: $activeText'),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWallpaperList() {
    if (_wallpapers.isEmpty) {
      return const Card(
        child: Padding(
          padding: EdgeInsets.all(16),
          child: Text('No wallpapers found in /media/fat/wallpapers'),
        ),
      );
    }

    return Card(
      child: ListView.separated(
        itemCount: _wallpapers.length,
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemBuilder: (context, index) {
          final path = _wallpapers[index];
          final selected = path == _selectedWallpaperPath;
          final saved = path == _savedWallpaperPath;

          return ListTile(
            selected: selected,
            enabled: !_isApplying,
            title: Text(_displayName(path)),
            subtitle: saved ? const Text('Saved selection') : null,
            trailing: selected ? const Icon(Icons.check) : null,
            onTap: () => _selectWallpaper(path),
          );
        },
      ),
    );
  }

  Widget _buildPreviewCard() {
    Widget child;

    if (_selectedWallpaperPath == null) {
      child = const Center(
        child: Text(
          'No preview',
          textAlign: TextAlign.center,
        ),
      );
    } else if (_previewBytes == null) {
      child = const Center(
        child: SizedBox(
          width: 28,
          height: 28,
          child: CircularProgressIndicator(strokeWidth: 2.5),
        ),
      );
    } else {
      final pixelRatio = MediaQuery.devicePixelRatioOf(context);
      final targetWidth = (MediaQuery.sizeOf(context).width * pixelRatio).round();
      child = Image.memory(
        _previewBytes!,
        fit: BoxFit.cover,
        cacheWidth: targetWidth,
        errorBuilder: (_, __, ___) {
          return const Center(
            child: Text(
              'Preview unavailable',
              textAlign: TextAlign.center,
            ),
          );
        },
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Preview',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 10),
            AspectRatio(
              aspectRatio: 16 / 9,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ColoredBox(
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  child: child,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTopSection() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: _buildInfoCard(),
        ),
        const SizedBox(width: 12),
        Expanded(
          flex: 4,
          child: _buildPreviewCard(),
        ),
      ],
    );
  }

  Widget _buildButtons() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _isApplying || _isRefreshing ? null : _refreshWallpapers,
            icon: _isRefreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh),
            label: const Text('Refresh'),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: FilledButton.icon(
            onPressed: _selectedWallpaperPath == null || _isApplying
                ? null
                : _applyWallpaper,
            icon: _isApplying
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.wallpaper),
            label: const Text('Apply Wallpaper'),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final pagePadding = isLandscape ? 8.0 : 16.0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Set Static Wallpaper'),
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : Padding(
                padding: EdgeInsets.all(pagePadding),
                child: Column(
                  children: [
                    if (isLandscape)
                      Flexible(
                        flex: 2,
                        child: SingleChildScrollView(
                          child: _buildTopSection(),
                        ),
                      )
                    else
                      _buildTopSection(),
                    SizedBox(height: isLandscape ? 6 : 12),
                    Expanded(
                      child: _buildWallpaperList(),
                    ),
                    SizedBox(height: isLandscape ? 6 : 12),
                    _buildButtons(),
                  ],
                ),
              ),
      ),
    );
  }
}