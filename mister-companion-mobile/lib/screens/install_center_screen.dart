import 'dart:async';

import 'package:flutter/material.dart';

import '../features/install_center/install_center_models.dart';
import '../features/install_center/install_center_service.dart';
import '../main.dart';
import '../services/connection_service.dart';
import '../services/scripts_service.dart';
import '../services/wallpapers_service.dart';
import 'install_center_item_screen.dart';
import 'install_center_updates_screen.dart';

enum _InstallCenterSortMode {
  nameAz,
  nameZa,
  releaseNewest,
  releaseOldest,
  dateAddedNewest,
  dateAddedOldest,
}

class InstallCenterScreen extends StatefulWidget {
  const InstallCenterScreen({super.key});

  @override
  State<InstallCenterScreen> createState() => _InstallCenterScreenState();
}

class _InstallCenterScreenState extends State<InstallCenterScreen> {
  static const int _tabIndex = 2;

  final ConnectionService _connectionService = ConnectionService.instance;
  final TextEditingController _searchController = TextEditingController();

  late final InstallCenterService _installCenterService;

  StreamSubscription<void>? _connectionStateSubscription;

  InstallCenterCatalog? _catalog;
  Map<String, InstallCenterStatus> _statuses = const {};

  bool _isLoading = false;
  bool _isRefreshing = false;
  bool _checkingForUpdates = false;
  String _selectedCategory = 'all';
  String _searchText = '';
  String? _errorText;
  _InstallCenterSortMode _sortMode = _InstallCenterSortMode.nameAz;

  @override
  void initState() {
    super.initState();

    final scriptsService = ScriptsService(_connectionService);
    _installCenterService = InstallCenterService(
      connectionService: _connectionService,
      scriptsService: scriptsService,
      wallpapersService: WallpapersService(connectionService: _connectionService),
    );

    _searchController.addListener(() {
      setState(() {
        _searchText = _searchController.text.trim().toLowerCase();
      });
    });

    if (_connectionService.isConnected) {
      _loadCatalogAndStatus();
    }

    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;
      if (_connectionService.isConnected) {
        if (_catalog == null) {
          _loadCatalogAndStatus();
        } else {
          _refreshStatuses();
        }
      } else {
        setState(() {
          _catalog = null;
          _statuses = const {};
          _isLoading = false;
          _isRefreshing = false;
          _checkingForUpdates = false;
          _errorText = null;
        });
      }
    });

    TabActivation.selectedIndex.addListener(_handleTabActivated);
  }

  @override
  void dispose() {
    TabActivation.selectedIndex.removeListener(_handleTabActivated);
    _connectionStateSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  bool get _isBusy => _isLoading || _isRefreshing;

  void _handleTabActivated() {
    if (!mounted) return;
    if (TabActivation.selectedIndex.value != _tabIndex) return;
    if (!_connectionService.isConnected || _isRefreshing) return;
    if (_catalog == null) {
      _loadCatalogAndStatus();
    } else {
      _refreshStatuses();
    }
  }

  Future<void> _loadCatalogAndStatus({bool forceCatalogRefresh = false}) async {
    if (_isLoading || !_connectionService.isConnected) return;

    setState(() {
      _isLoading = true;
      _errorText = null;
    });

    try {
      final catalog = await _installCenterService.loadCatalog(
        forceRefresh: forceCatalogRefresh,
      );

      if (!mounted || !_connectionService.isConnected) return;
      setState(() {
        _catalog = catalog;
        _isLoading = false;
      });

      // Do not block the Install Center UI while MiSTer status checks run.
      // On iOS these checks can take noticeably longer, especially on first open.
      _refreshStatuses();
    } catch (e) {
      if (!mounted || !_connectionService.isConnected) return;
      setState(() {
        _errorText = e.toString();
        _isLoading = false;
      });
    }
  }

  Future<void> _refreshStatuses({bool checkLatest = false}) async {
    final catalog = _catalog;
    if (catalog == null || _isRefreshing || !_connectionService.isConnected) {
      return;
    }

    setState(() {
      _isRefreshing = true;
      _checkingForUpdates = checkLatest;
      _errorText = null;
    });

    List<InstallCenterItem>? availableUpdates;
    try {
      final statuses = await _installCenterService.checkStatuses(
        catalog.items,
        checkLatest: checkLatest,
      );
      if (!mounted || !_connectionService.isConnected) return;
      setState(() {
        _statuses = statuses;
      });
      if (checkLatest) {
        availableUpdates = catalog.items
            .where((item) => statuses[item.id]?.updateAvailable == true)
            .toList();
      }
    } catch (e) {
      if (!mounted || !_connectionService.isConnected) return;
      setState(() {
        _errorText = e.toString();
      });
    } finally {
      if (mounted && _connectionService.isConnected) {
        setState(() {
          _isRefreshing = false;
          _checkingForUpdates = false;
          _isLoading = false;
        });
      }
    }
    if (!mounted ||
        !_connectionService.isConnected ||
        !checkLatest ||
        availableUpdates == null) {
      return;
    }
    if (availableUpdates!.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No updates available.')),
      );
      return;
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => InstallCenterUpdatesScreen(
          service: _installCenterService,
          updates: availableUpdates!,
        ),
      ),
    );
    if (mounted) await _refreshStatuses();
  }

  Future<void> _refreshSingleStatus(
    InstallCenterItem item, {
    bool checkLatest = false,
  }) async {
    final status = await _installCenterService.checkStatus(
      item,
      checkLatest: checkLatest,
    );
    if (!mounted) return;
    setState(() {
      _statuses = {
        ..._statuses,
        item.id: status,
      };
    });
  }

  List<InstallCenterItem> _visibleItems(InstallCenterCatalog catalog) {
    final items = catalog.items.where((item) {
      if (_selectedCategory != 'all' && item.category != _selectedCategory) {
        return false;
      }

      if (_searchText.isEmpty) return true;

      final haystack = [
        item.name,
        item.author,
        item.description,
        item.type,
        item.category,
        item.handler,
        item.system,
        ...item.genres,
      ].join(' ').toLowerCase();

      return haystack.contains(_searchText);
    }).toList();

    items.sort(_compareItems);
    return items;
  }

  int _compareItems(InstallCenterItem a, InstallCenterItem b) {
    switch (_sortMode) {
      case _InstallCenterSortMode.nameAz:
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      case _InstallCenterSortMode.nameZa:
        return b.name.toLowerCase().compareTo(a.name.toLowerCase());
      case _InstallCenterSortMode.releaseNewest:
        return _compareDateWithMissingLast(b.releaseDate, a.releaseDate);
      case _InstallCenterSortMode.releaseOldest:
        return _compareDateWithMissingLast(a.releaseDate, b.releaseDate);
      case _InstallCenterSortMode.dateAddedNewest:
        return _compareDateWithMissingLast(b.dateAdded, a.dateAdded);
      case _InstallCenterSortMode.dateAddedOldest:
        return _compareDateWithMissingLast(a.dateAdded, b.dateAdded);
    }
  }

  int _compareDateWithMissingLast(String left, String right) {
    final leftDate = DateTime.tryParse(left);
    final rightDate = DateTime.tryParse(right);

    if (leftDate == null && rightDate == null) return 0;
    if (leftDate == null) return 1;
    if (rightDate == null) return -1;
    return leftDate.compareTo(rightDate);
  }

  Future<void> _openDetails(InstallCenterItem item) async {
    final catalog = _catalog;
    if (catalog == null) return;

    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => InstallCenterItemScreen(
          item: item,
          catalog: catalog,
          initialStatus: _statuses[item.id],
          imageUrl: _installCenterService.resolveThumbnailUrl(catalog, item),
          installCenterService: _installCenterService,
          connectionService: _connectionService,
          onStatusChanged: (status) {
            if (!mounted) return;
            setState(() {
              _statuses = {..._statuses, item.id: status};
            });
          },
        ),
      ),
    );

    if (changed == true && mounted) {
      await _refreshSingleStatus(item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final catalog = _catalog;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Show menu',
          onPressed: TabActions.toggleMenu,
          icon: const Icon(Icons.chevron_right),
        ),
        title: const Text('Install Center'),
        actions: [
          IconButton(
            tooltip: 'Check updates',
            onPressed: _isBusy || !_connectionService.isConnected
                ? null
                : () => _refreshStatuses(checkLatest: true),
            icon: const Icon(Icons.system_update),
          ),
          IconButton(
            tooltip: 'Reload catalog',
            onPressed: _isBusy || !_connectionService.isConnected
                ? null
                : () => _loadCatalogAndStatus(forceCatalogRefresh: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: !_connectionService.isConnected
          ? _buildNeedsConnection()
          : _isLoading && catalog == null
          ? const Center(child: CircularProgressIndicator())
          : catalog == null
              ? _buildError()
              : RefreshIndicator(
                  onRefresh: () => _refreshStatuses(checkLatest: true),
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                    children: [
                      if (_errorText != null) _buildInlineError(context),
                      _buildSearchField(),
                      const SizedBox(height: 12),
                      _buildFilterRow(catalog),
                      const SizedBox(height: 12),
                      if (_isRefreshing) ...[
                        const LinearProgressIndicator(),
                        if (_checkingForUpdates) ...[
                          const SizedBox(height: 8),
                          const Text('Checking for updates...'),
                        ],
                        const SizedBox(height: 12),
                      ],
                      ..._visibleItems(catalog).map(
                        (item) => _InstallCenterItemCard(
                          item: item,
                          status: _statuses[item.id],
                          imageUrl: _installCenterService.resolveThumbnailUrl(
                            catalog,
                            item,
                          ),
                          onTap: () => _openDetails(item),
                        ),
                      ),
                      if (_visibleItems(catalog).isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(top: 64),
                          child: Center(child: Text('No Install Center items found.')),
                        ),
                    ],
                  ),
                ),
    );
  }

  Widget _buildNeedsConnection() {
    return const Center(
      child: Padding(
        padding: EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.cable_rounded, size: 48),
            SizedBox(height: 12),
            Text(
              'Connect to a MiSTer to show Install Center',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildError() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline, size: 48),
            const SizedBox(height: 12),
            Text(_errorText ?? 'Install Center could not be loaded.'),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => _loadCatalogAndStatus(forceCatalogRefresh: true),
              child: const Text('Try Again'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInlineError(BuildContext context) {
    return Card(
      color: Theme.of(context).colorScheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Text(
          _errorText!,
          style: TextStyle(color: Theme.of(context).colorScheme.onErrorContainer),
        ),
      ),
    );
  }

  Widget _buildSearchField() {
    return TextField(
      controller: _searchController,
      decoration: InputDecoration(
        hintText: 'Search Install Center',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _searchText.isEmpty
            ? null
            : IconButton(
                onPressed: _searchController.clear,
                icon: const Icon(Icons.clear),
              ),
        border: const OutlineInputBorder(),
      ),
    );
  }

  Widget _buildFilterRow(InstallCenterCatalog catalog) {
    final categories = [
      const InstallCenterCategory(
        id: 'all',
        name: 'All',
        description: '',
        sortOrder: 0,
        hideWhenEmpty: false,
      ),
      ...catalog.categories,
    ];

    final categoryDropdown = DropdownButtonFormField<String>(
      value: _selectedCategory,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Type',
        border: OutlineInputBorder(),
        isDense: true,
      ),
      items: categories
          .map(
            (category) => DropdownMenuItem(
              value: category.id,
              child: Text(category.name, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      onChanged: (value) {
        if (value == null) return;
        setState(() {
          _selectedCategory = value;
        });
      },
    );

    final sortDropdown = DropdownButtonFormField<_InstallCenterSortMode>(
      value: _sortMode,
      isExpanded: true,
      decoration: const InputDecoration(
        labelText: 'Sort',
        border: OutlineInputBorder(),
        isDense: true,
      ),
      items: const [
        DropdownMenuItem(
          value: _InstallCenterSortMode.nameAz,
          child: Text('Name A-Z', overflow: TextOverflow.ellipsis),
        ),
        DropdownMenuItem(
          value: _InstallCenterSortMode.nameZa,
          child: Text('Name Z-A', overflow: TextOverflow.ellipsis),
        ),
        DropdownMenuItem(
          value: _InstallCenterSortMode.releaseNewest,
          child: Text('Release newest', overflow: TextOverflow.ellipsis),
        ),
        DropdownMenuItem(
          value: _InstallCenterSortMode.releaseOldest,
          child: Text('Release oldest', overflow: TextOverflow.ellipsis),
        ),
        DropdownMenuItem(
          value: _InstallCenterSortMode.dateAddedNewest,
          child: Text('Date added newest', overflow: TextOverflow.ellipsis),
        ),
        DropdownMenuItem(
          value: _InstallCenterSortMode.dateAddedOldest,
          child: Text('Date added oldest', overflow: TextOverflow.ellipsis),
        ),
      ],
      onChanged: (value) {
        if (value == null) return;
        setState(() {
          _sortMode = value;
        });
      },
    );

    return Row(
      children: [
        Expanded(child: categoryDropdown),
        const SizedBox(width: 8),
        Expanded(child: sortDropdown),
      ],
    );
  }
}

class _InstallCenterItemCard extends StatelessWidget {
  final InstallCenterItem item;
  final InstallCenterStatus? status;
  final String imageUrl;
  final VoidCallback onTap;

  const _InstallCenterItemCard({
    required this.item,
    required this.status,
    required this.imageUrl,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      margin: const EdgeInsets.only(bottom: 12),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              _Thumbnail(imageUrl: imageUrl, width: 96, height: 72),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.name,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.displayType,
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 8),
                    _CompactStatusChip(status: status),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right),
            ],
          ),
        ),
      ),
    );
  }
}

class _CompactStatusChip extends StatelessWidget {
  final InstallCenterStatus? status;

  const _CompactStatusChip({required this.status});

  @override
  Widget build(BuildContext context) {
    final value = status;
    final text = _compactStatusText(value);
    final colorScheme = Theme.of(context).colorScheme;

    final background = switch (value?.kind) {
      InstallCenterStatusKind.installed => colorScheme.primaryContainer,
      InstallCenterStatusKind.updateAvailable => colorScheme.tertiaryContainer,
      _ => colorScheme.secondaryContainer,
    };

    final foreground = switch (value?.kind) {
      InstallCenterStatusKind.installed => colorScheme.onPrimaryContainer,
      InstallCenterStatusKind.updateAvailable => colorScheme.onTertiaryContainer,
      _ => colorScheme.onSecondaryContainer,
    };

    return Chip(
      visualDensity: VisualDensity.compact,
      backgroundColor: background,
      label: Text(text, style: TextStyle(color: foreground)),
    );
  }

  String _compactStatusText(InstallCenterStatus? status) {
    if (status?.updateAvailable == true) return 'Update available';
    if (status?.installed == true) return 'Installed';
    return 'Not installed';
  }
}

class _Thumbnail extends StatelessWidget {
  final String imageUrl;
  final double width;
  final double height;

  const _Thumbnail({
    required this.imageUrl,
    required this.width,
    required this.height,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: width,
        height: height,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: imageUrl.isEmpty
            ? const Icon(Icons.extension)
            : Image.network(
                imageUrl,
                fit: BoxFit.cover,
                cacheWidth: (width * MediaQuery.devicePixelRatioOf(context)).round(),
                cacheHeight: (height * MediaQuery.devicePixelRatioOf(context)).round(),
                errorBuilder: (_, __, ___) => const Icon(Icons.extension),
              ),
      ),
    );
  }
}
