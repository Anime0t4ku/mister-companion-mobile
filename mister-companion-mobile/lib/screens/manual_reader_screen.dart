import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../main.dart';
import 'package:pdfrx/pdfrx.dart';

import '../services/connection_service.dart';
import '../services/manuals_service.dart';

class ManualReaderScreen extends StatefulWidget {
  const ManualReaderScreen({super.key});

  @override
  State<ManualReaderScreen> createState() => _ManualReaderScreenState();
}

class _ManualReaderScreenState extends State<ManualReaderScreen> {
  static const int _tabIndex = 7;
  final ConnectionService _connectionService = ConnectionService.instance;
  late final ManualsService _manualsService;
  final TextEditingController _searchController = TextEditingController();

  StreamSubscription<void>? _connectionSubscription;
  List<ManualSystem> _systems = const <ManualSystem>[];
  bool _loading = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _manualsService = ManualsService(connectionService: _connectionService);
    _connectionSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;
      if (!_connectionService.isConnected) {
        setState(() {
          _systems = const <ManualSystem>[];
          _error = '';
          _loading = false;
        });
      } else if (_systems.isEmpty && !_loading) {
        unawaited(_refresh());
      }
    });
    TabActivation.selectedIndex.addListener(_handleTabActivated);
    if (_connectionService.isConnected) {
      unawaited(_refresh());
    }
  }

  @override
  void dispose() {
    TabActivation.selectedIndex.removeListener(_handleTabActivated);
    _connectionSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _handleTabActivated() {
    if (!mounted) return;
    if (TabActivation.selectedIndex.value != _tabIndex) return;
    if (!_connectionService.isConnected || _loading) return;
    unawaited(_refresh());
  }

  Future<void> _refresh() async {
    if (!_connectionService.isConnected || _loading) return;

    setState(() {
      _loading = true;
      _error = '';
    });

    try {
      final systems = await _manualsService.scanSystems();
      if (!mounted) return;
      setState(() {
        _systems = systems;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  List<ManualSystem> get _filteredSystems {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return _systems;
    return _systems
        .where((system) => system.name.toLowerCase().contains(query))
        .toList();
  }

  void _openSystem(ManualSystem system) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ManualsListScreen(
          system: system,
          manualsService: _manualsService,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connectionService.isConnected;
    final systems = _filteredSystems;

    final theme = Theme.of(context);
    final connectedName =
        _connectionService.connectedName ?? _connectionService.connectedHost;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.menu_book),
              title: const Text('Manual Reader Status'),
              subtitle: Text(
                connected
                    ? 'Connected to ${connectedName ?? 'device'}'
                    : 'No active connection',
              ),
              trailing: _loading
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    )
                  : Chip(
                      label: Text(
                        connected ? 'Connected' : 'Disconnected',
                        style: const TextStyle(color: Colors.white),
                      ),
                      backgroundColor: connected
                          ? Colors.green
                          : theme.colorScheme.primary,
                    ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  enabled: connected,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search systems...',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: _searchController.text.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              _searchController.clear();
                              setState(() {});
                            },
                            icon: const Icon(Icons.close),
                          ),
                    border: const OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              IconButton.filledTonal(
                tooltip: 'Refresh manuals',
                onPressed: connected && !_loading ? _refresh : null,
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
        ),
        Expanded(
          child: !connected
              ? const _ManualEmptyState(
                  icon: Icons.link_off,
                  title: 'Not connected to MiSTer',
                  message: 'Connect first to browse manuals.',
                )
              : _loading && _systems.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _error.isNotEmpty
                      ? _ManualEmptyState(
                          icon: Icons.error_outline,
                          title: 'Unable to load manuals',
                          message: _error,
                          actionLabel: 'Try again',
                          onAction: _refresh,
                        )
                      : systems.isEmpty
                          ? _ManualEmptyState(
                              icon: Icons.picture_as_pdf_outlined,
                              title: _systems.isEmpty
                                  ? 'No manuals found'
                                  : 'No matching systems',
                              message: _systems.isEmpty
                                  ? 'No PDF manuals were found in the MiSTer docs folders.'
                                  : 'Try a different search term.',
                            )
                          : RefreshIndicator(
                              onRefresh: _refresh,
                              child: ListView.separated(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 4, 12, 16),
                                itemCount: systems.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 6),
                                itemBuilder: (context, index) {
                                  final system = systems[index];
                                  return Card(
                                    margin: EdgeInsets.zero,
                                    child: ListTile(
                                      minVerticalPadding: 14,
                                      leading: const Icon(Icons.folder_outlined),
                                      title: Text(system.name),
                                      subtitle: Text(
                                        '${system.manualCount} ${system.manualCount == 1 ? 'manual' : 'manuals'}',
                                      ),
                                      trailing:
                                          const Icon(Icons.chevron_right),
                                      onTap: () => _openSystem(system),
                                    ),
                                  );
                                },
                              ),
                            ),
        ),
      ],
    );
  }
}

class ManualsListScreen extends StatefulWidget {
  const ManualsListScreen({
    super.key,
    required this.system,
    required this.manualsService,
  });

  final ManualSystem system;
  final ManualsService manualsService;

  @override
  State<ManualsListScreen> createState() => _ManualsListScreenState();
}

class _ManualsListScreenState extends State<ManualsListScreen> {
  final ConnectionService _connectionService = ConnectionService.instance;
  final TextEditingController _searchController = TextEditingController();
  StreamSubscription<void>? _connectionSubscription;
  List<ManualDocument> _manuals = const <ManualDocument>[];
  bool _loading = false;
  String _error = '';

  @override
  void initState() {
    super.initState();
    _connectionSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;
      if (!_connectionService.isConnected) {
        setState(() {
          _manuals = const <ManualDocument>[];
          _error = '';
          _loading = false;
        });
      } else if (_manuals.isEmpty && !_loading) {
        unawaited(_refresh());
      } else {
        setState(() {});
      }
    });
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _connectionSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!_connectionService.isConnected || _loading) return;
    setState(() {
      _loading = true;
      _error = '';
    });

    try {
      final manuals = await widget.manualsService.scanManuals(widget.system.name);
      if (!mounted) return;
      setState(() {
        _manuals = manuals;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.toString().replaceFirst('Exception: ', '');
      });
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    }
  }

  List<ManualDocument> get _filteredManuals {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return _manuals;
    return _manuals
        .where((manual) => manual.relativePath.toLowerCase().contains(query))
        .toList();
  }

  Future<void> _openManual(ManualDocument manual) async {
    if (!_connectionService.isConnected) return;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        content: Row(
          children: [
            const CircularProgressIndicator(),
            const SizedBox(width: 20),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Downloading manual...'),
                  const SizedBox(height: 6),
                  Text(
                    manual.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );

    try {
      final file = await widget.manualsService.downloadTemporaryManual(manual);
      if (!mounted) {
        await _deleteTemporaryFile(file);
        return;
      }
      Navigator.of(context, rootNavigator: true).pop();
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ManualPdfViewerScreen(
            title: manual.name,
            file: file,
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(error.toString().replaceFirst('Exception: ', '')),
        ),
      );
    }
  }

  Future<void> _deleteTemporaryFile(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final connected = _connectionService.isConnected;
    final manuals = _filteredManuals;

    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.system.name} Manuals'),
        actions: [
          IconButton(
            tooltip: 'Refresh manuals',
            onPressed: connected && !_loading ? _refresh : null,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _searchController,
                enabled: connected,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: 'Search manuals...',
                  prefixIcon: const Icon(Icons.search),
                  suffixIcon: _searchController.text.isEmpty
                      ? null
                      : IconButton(
                          onPressed: () {
                            _searchController.clear();
                            setState(() {});
                          },
                          icon: const Icon(Icons.close),
                        ),
                  border: const OutlineInputBorder(),
                ),
              ),
            ),
            Expanded(
              child: !connected
                  ? const _ManualEmptyState(
                      icon: Icons.link_off,
                      title: 'Not connected to MiSTer',
                      message: 'Reconnect to continue browsing manuals.',
                    )
                  : _loading && _manuals.isEmpty
                  ? const Center(child: CircularProgressIndicator())
                  : _error.isNotEmpty
                      ? _ManualEmptyState(
                          icon: Icons.error_outline,
                          title: 'Unable to load manuals',
                          message: _error,
                          actionLabel: 'Try again',
                          onAction: _refresh,
                        )
                      : manuals.isEmpty
                          ? _ManualEmptyState(
                              icon: Icons.picture_as_pdf_outlined,
                              title: _manuals.isEmpty
                                  ? 'No PDFs found'
                                  : 'No matching manuals',
                              message: _manuals.isEmpty
                                  ? 'This system does not contain any PDF manuals.'
                                  : 'Try a different search term.',
                            )
                          : RefreshIndicator(
                              onRefresh: _refresh,
                              child: ListView.separated(
                                padding:
                                    const EdgeInsets.fromLTRB(12, 0, 12, 16),
                                itemCount: manuals.length,
                                separatorBuilder: (_, __) =>
                                    const SizedBox(height: 6),
                                itemBuilder: (context, index) {
                                  final manual = manuals[index];
                                  return Card(
                                    margin: EdgeInsets.zero,
                                    child: ListTile(
                                      minVerticalPadding: 12,
                                      leading: const Icon(
                                        Icons.picture_as_pdf_outlined,
                                      ),
                                      title: Text(
                                        manual.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      subtitle: manual.folderPath.isEmpty
                                          ? null
                                          : Text(
                                              manual.folderPath,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                      trailing:
                                          const Icon(Icons.chevron_right),
                                      onTap: () => _openManual(manual),
                                    ),
                                  );
                                },
                              ),
                            ),
            ),
          ],
        ),
      ),
    );
  }
}

class ManualPdfViewerScreen extends StatefulWidget {
  const ManualPdfViewerScreen({
    super.key,
    required this.title,
    required this.file,
  });

  final String title;
  final File file;

  @override
  State<ManualPdfViewerScreen> createState() => _ManualPdfViewerScreenState();
}

class _ManualPdfViewerScreenState extends State<ManualPdfViewerScreen> {
  final PdfViewerController _controller = PdfViewerController();
  int _currentPage = 1;
  int _pageCount = 0;

  @override
  void initState() {
    super.initState();
    _controller.addListener(_handleViewerChanged);
  }

  void _handleViewerChanged() {
    if (!mounted || !_controller.isReady) return;
    final page = _controller.pageNumber ?? 1;
    final count = _controller.pageCount;
    if (page == _currentPage && count == _pageCount) return;
    setState(() {
      _currentPage = page;
      _pageCount = count;
    });
  }

  void _goToPage(int page) {
    if (!_controller.isReady || _pageCount <= 0) return;
    final target = page.clamp(1, _pageCount);
    _controller.goToPage(pageNumber: target);
  }

  @override
  void dispose() {
    _controller.removeListener(_handleViewerChanged);
    unawaited(_deleteTemporaryFile());
    super.dispose();
  }

  Future<void> _deleteTemporaryFile() async {
    try {
      if (await widget.file.exists()) await widget.file.delete();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: PdfViewer.file(
                widget.file.path,
                controller: _controller,
                params: PdfViewerParams(
                  maxScale: 8,
                  keyHandlerParams:
                      const PdfViewerKeyHandlerParams(enabled: false),
                  onViewerReady: (document, controller) {
                    if (!mounted) return;
                    setState(() {
                      _pageCount = document.pages.length;
                      _currentPage = controller.pageNumber ?? 1;
                    });
                  },
                  errorBannerBuilder:
                      (context, error, stackTrace, documentRef) {
                    return _ManualEmptyState(
                      icon: Icons.error_outline,
                      title: 'Unable to display PDF',
                      message: error.toString(),
                    );
                  },
                ),
              ),
            ),
            Material(
              elevation: 8,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 8,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextButton.icon(
                        onPressed: _currentPage > 1
                            ? () => _goToPage(_currentPage - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left),
                        label: const Text('Previous'),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      child: Text(
                        _pageCount > 0
                            ? '$_currentPage / $_pageCount'
                            : 'Loading...',
                        style: Theme.of(context).textTheme.labelLarge,
                      ),
                    ),
                    Expanded(
                      child: TextButton.icon(
                        onPressed:
                            _pageCount > 0 && _currentPage < _pageCount
                                ? () => _goToPage(_currentPage + 1)
                                : null,
                        iconAlignment: IconAlignment.end,
                        icon: const Icon(Icons.chevron_right),
                        label: const Text('Next'),
                      ),
                    ),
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

class _ManualEmptyState extends StatelessWidget {
  const _ManualEmptyState({
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 64,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium,
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 20),
              FilledButton(
                onPressed: onAction,
                child: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
