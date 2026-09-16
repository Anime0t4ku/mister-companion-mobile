import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/connection_service.dart';
import '../services/misterzine_service.dart';
import '../widgets/zaparoo_pairing_dialog.dart';

const _sortOptions = <String, String>{
  'title': 'Title',
  '_type': 'Core Type',
  'core': 'FPGA Core',
  'updated': 'Last Updated',
  'date': 'MiSTer Debut',
  'year': 'Original Year',
  'manufacturer': 'Manufacturer',
};

class MiSTerZineScreen extends StatefulWidget {
  const MiSTerZineScreen({super.key});

  @override
  State<MiSTerZineScreen> createState() => _MiSTerZineScreenState();
}

class _MiSTerZineScreenState extends State<MiSTerZineScreen> {
  static const _sortKeyPref = 'misterzine_sort_key';
  static const _sortAscendingPref = 'misterzine_sort_ascending';

  final MiSTerZineService _service = MiSTerZineService();
  final ConnectionService _connectionService = ConnectionService.instance;
  final TextEditingController _search = TextEditingController();
  StreamSubscription<void>? _connectionStateSubscription;
  List<Map<String, dynamic>> _entries = const [];
  List<Map<String, dynamic>> _visible = const [];
  bool _loading = false;
  bool _refreshing = false;
  bool _initializing = false;
  String? _error;
  String _status = 'Loading MiSTerZine…';
  String _sortKey = 'updated';
  bool _sortAscending = false;
  String _typeFilter = '';
  String _genreFilter = '';
  String _yearFilter = '';

  @override
  void initState() {
    super.initState();
    _search.addListener(_applyView);
    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;
      if (_connectionService.isConnected) {
        unawaited(_initialize());
      } else {
        setState(() {
          _entries = const [];
          _visible = const [];
          _loading = false;
          _refreshing = false;
          _error = null;
          _status = '';
        });
      }
    });
    if (_connectionService.isConnected) unawaited(_initialize());
  }

  @override
  void dispose() {
    _connectionStateSubscription?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    if (_initializing || !_connectionService.isConnected) return;
    _initializing = true;
    if (mounted) setState(() => _loading = true);
    try {
    final prefs = await SharedPreferences.getInstance();
    final sortKey = prefs.getString(_sortKeyPref);
    final sortAscending = prefs.getBool(_sortAscendingPref);
    final cached = await _service.cachedCatalog();
    if (!mounted || !_connectionService.isConnected) return;
    setState(() {
      if (sortKey != null && _sortOptions.containsKey(sortKey)) _sortKey = sortKey;
      if (sortAscending != null) _sortAscending = sortAscending;
      if (cached.isNotEmpty) {
        _entries = cached;
        _loading = false;
        _status = 'Loaded ${cached.length} cached MiSTerZine entries.';
      }
    });
    _applyView();
    await _refresh(force: false, showSpinner: cached.isEmpty);
    } finally {
      _initializing = false;
      if (mounted && !_refreshing) setState(() => _loading = false);
    }
  }

  Future<void> _refresh({required bool force, bool showSpinner = true}) async {
    if (_refreshing || !_connectionService.isConnected) return;
    setState(() {
      _refreshing = true;
      if (showSpinner) _loading = true;
      _error = null;
    });
    try {
      final result = await _service.refreshCatalog(force: force);
      if (!mounted || !_connectionService.isConnected) return;
      final updated = (result.meta['updated'] ?? '').toString().trim();
      setState(() {
        _entries = result.entries;
        _status = '${result.entries.length} entries • MiSTerZine updated ${updated.isEmpty ? 'unknown' : updated}${result.error == null ? '' : ' • cached'}';
      });
      _applyView();
    } catch (e) {
      if (!mounted || !_connectionService.isConnected) return;
      setState(() => _error = e.toString());
    } finally {
      if (mounted && _connectionService.isConnected) setState(() {
        _refreshing = false;
        _loading = false;
      });
    }
  }

  void _applyView() {
    final query = _search.text.trim().toLowerCase();
    final filtered = _entries.where((entry) {
      if (_typeFilter.isNotEmpty && (entry['base'] ?? '').toString() != _typeFilter) return false;
      if (_genreFilter.isNotEmpty && (entry['genre'] ?? '').toString() != _genreFilter) return false;
      if (_yearFilter.isNotEmpty && (entry['year'] ?? '').toString() != _yearFilter) return false;
      if (query.isNotEmpty) {
        final haystack = entry.values.map((v) => v?.toString() ?? '').join(' ').toLowerCase();
        if (!haystack.contains(query)) return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      final av = MiSTerZineService.value(a, _sortKey).toLowerCase();
      final bv = MiSTerZineService.value(b, _sortKey).toLowerCase();
      final result = _naturalCompare(av, bv);
      return _sortAscending ? result : -result;
    });

    if (mounted) setState(() => _visible = filtered);
  }

  int _naturalCompare(String a, String b) {
    final an = num.tryParse(a);
    final bn = num.tryParse(b);
    if (an != null && bn != null) return an.compareTo(bn);
    return a.compareTo(b);
  }

  Future<void> _setSort(String key) async {
    setState(() => _sortKey = key);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sortKeyPref, key);
    _applyView();
  }

  Future<void> _toggleSortDirection() async {
    setState(() => _sortAscending = !_sortAscending);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_sortAscendingPref, _sortAscending);
    _applyView();
  }

  List<String> _valuesFor(String key) {
    final values = _entries.map((e) => (e[key] ?? '').toString().trim()).where((v) => v.isNotEmpty).toSet().toList();
    values.sort((a, b) => key == 'year' ? b.compareTo(a) : a.toLowerCase().compareTo(b.toLowerCase()));
    return values;
  }

  Future<void> _showFilters() async {
    var type = _typeFilter;
    var genre = _genreFilter;
    var year = _yearFilter;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheetState) => SafeArea(
          child: Padding(
            padding: EdgeInsets.fromLTRB(20, 0, 20, 20 + MediaQuery.viewInsetsOf(context).bottom),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('Filter releases', style: Theme.of(context).textTheme.titleLarge),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Type'),
                  items: [const DropdownMenuItem(value: '', child: Text('All types')), for (final v in _valuesFor('base')) DropdownMenuItem(value: v, child: Text(v))],
                  onChanged: (v) => setSheetState(() => type = v ?? ''),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: genre,
                  decoration: const InputDecoration(labelText: 'Genre'),
                  items: [const DropdownMenuItem(value: '', child: Text('All genres')), for (final v in _valuesFor('genre')) DropdownMenuItem(value: v, child: Text(v))],
                  onChanged: (v) => setSheetState(() => genre = v ?? ''),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: year,
                  decoration: const InputDecoration(labelText: 'Original year'),
                  items: [const DropdownMenuItem(value: '', child: Text('All years')), for (final v in _valuesFor('year')) DropdownMenuItem(value: v, child: Text(v))],
                  onChanged: (v) => setSheetState(() => year = v ?? ''),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: () => setSheetState(() { type = ''; genre = ''; year = ''; }),
                        child: const Text('Clear'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        onPressed: () {
                          setState(() { _typeFilter = type; _genreFilter = genre; _yearFilter = year; });
                          _applyView();
                          Navigator.pop(context);
                        },
                        child: const Text('Apply'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  int get _activeFilterCount => [_typeFilter, _genreFilter, _yearFilter].where((v) => v.isNotEmpty).length;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (!_connectionService.isConnected) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.cable_rounded, size: 48),
              SizedBox(height: 12),
              Text(
                'Connect to a MiSTer to show MiSTerZine',
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
      );
    }
    if (_loading && _entries.isEmpty) return const Center(child: CircularProgressIndicator());
    if (_error != null && _entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.cloud_off_rounded, size: 48),
            const SizedBox(height: 12),
            Text('Could not load MiSTerZine', style: theme.textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton.icon(onPressed: () => _refresh(force: true), icon: const Icon(Icons.refresh), label: const Text('Try again')),
          ]),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _refresh(force: true, showSpinner: false),
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _search,
                    decoration: InputDecoration(
                      hintText: 'Find anything',
                      prefixIcon: const Icon(Icons.search_rounded),
                      suffixIcon: _search.text.isEmpty ? null : IconButton(onPressed: _search.clear, icon: const Icon(Icons.close_rounded)),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: MenuAnchor(
                          builder: (context, controller, child) => OutlinedButton.icon(
                            onPressed: () => controller.isOpen ? controller.close() : controller.open(),
                            icon: const Icon(Icons.sort_rounded),
                            label: Text('Sort: ${_sortOptions[_sortKey]}', overflow: TextOverflow.ellipsis),
                          ),
                          menuChildren: [
                            for (final option in _sortOptions.entries)
                              MenuItemButton(
                                onPressed: () => _setSort(option.key),
                                leadingIcon: _sortKey == option.key ? const Icon(Icons.check_rounded) : const SizedBox(width: 24),
                                child: Text(option.value),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton.filledTonal(
                        tooltip: _sortAscending ? 'Ascending' : 'Descending',
                        onPressed: _toggleSortDirection,
                        icon: Icon(_sortAscending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded),
                      ),
                      const SizedBox(width: 8),
                      Badge(
                        isLabelVisible: _activeFilterCount > 0,
                        label: Text('$_activeFilterCount'),
                        child: IconButton.filledTonal(
                          tooltip: 'Filters',
                          onPressed: _showFilters,
                          icon: const Icon(Icons.tune_rounded),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: Text('${_visible.length} of ${_entries.length} releases', style: theme.textTheme.bodySmall)),
                      if (_refreshing) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) else IconButton(tooltip: 'Refresh MiSTerZine', visualDensity: VisualDensity.compact, onPressed: () => _refresh(force: true, showSpinner: false), icon: const Icon(Icons.refresh_rounded)),
                    ],
                  ),
                  Text(_status, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
          if (_visible.isEmpty)
            const SliverFillRemaining(hasScrollBody: false, child: Center(child: Text('No MiSTerZine releases match these filters.')))
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
              sliver: SliverList.builder(
                itemCount: _visible.length,
                itemBuilder: (context, index) => _ReleaseCard(
                  entry: _visible[index],
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => MiSTerZineDetailScreen(entry: _visible[index]))),
                ),
              ),
            ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: Text('Powered by MiSTerZine — core release data maintained by Matija Erceg.', textAlign: TextAlign.center, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
          ),
        ],
      ),
    );
  }
}

class _ReleaseCard extends StatelessWidget {
  const _ReleaseCard({required this.entry, required this.onTap});
  final Map<String, dynamic> entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final title = (entry['title'] ?? 'Untitled').toString();
    final type = MiSTerZineService.entryTypeText(entry);
    final core = (entry['core'] ?? '').toString().trim();
    final updated = (entry['updated'] ?? '').toString().trim();
    final manufacturer = (entry['manufacturer'] ?? '').toString().trim();
    final year = (entry['year'] ?? '').toString().trim();
    final subtitle = [type, core].where((v) => v.isNotEmpty).join(' • ');
    final meta = [if (updated.isNotEmpty) 'Updated $updated', if (year.isNotEmpty) year, if (manufacturer.isNotEmpty) manufacturer].join(' • ');

    return Card(
      margin: const EdgeInsets.symmetric(vertical: 5),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 42,
                height: 42,
                decoration: BoxDecoration(color: theme.colorScheme.primaryContainer, borderRadius: BorderRadius.circular(12)),
                child: Icon(Icons.videogame_asset_rounded, color: theme.colorScheme.onPrimaryContainer),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  if (subtitle.isNotEmpty) ...[const SizedBox(height: 3), Text(subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant))],
                  if (meta.isNotEmpty) ...[const SizedBox(height: 7), Text(meta, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant))],
                ]),
              ),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right_rounded),
            ],
          ),
        ),
      ),
    );
  }
}

class MiSTerZineDetailScreen extends StatefulWidget {
  const MiSTerZineDetailScreen({super.key, required this.entry});
  final Map<String, dynamic> entry;

  @override
  State<MiSTerZineDetailScreen> createState() => _MiSTerZineDetailScreenState();
}

class _MiSTerZineDetailScreenState extends State<MiSTerZineDetailScreen> {
  final ConnectionService _connection = ConnectionService.instance;
  final MiSTerZineZaparooClient _zaparoo = MiSTerZineZaparooClient();
  StreamSubscription<void>? _connectionSubscription;
  late String _imageSlot;
  int _imageCandidate = 0;
  bool _launching = false;

  static const _details = <(String, String)>[
    ('Type', '_type'),
    ('Core', 'core'),
    ('ROM Name', 'sn'),
    ('Manufacturer', 'manufacturer'),
    ('Year', 'year'),
    ('Genre', 'genre'),
    ('Resolution', 'res'),
    ('Rotation', 'rot'),
    ('Players', 'plr'),
    ('Controls', 'ctl'),
    ('Flip', 'flip'),
    ('Region', 'reg'),
    ('MiSTer Debut', 'date'),
    ('Latest Update', 'updated'),
    ('Latest Commit', 'act'),
    ('MRA', 'mra'),
  ];

  @override
  void initState() {
    super.initState();
    _imageSlot = MiSTerZineService.preferredImageSlot(widget.entry);
    _connectionSubscription = _connection.stateChanges.listen((_) { if (mounted) setState(() {}); });
  }

  @override
  void dispose() {
    _connectionSubscription?.cancel();
    super.dispose();
  }

  Future<void> _launch() async {
    final host = _connection.connectedHost;
    final command = MiSTerZineService.entryZaparooCommand(widget.entry);
    if (!_connection.isConnected || host == null) {
      _message('Connect to your MiSTer before launching.');
      return;
    }
    if (command.isEmpty) {
      _message('This MiSTerZine entry does not contain a launch target.');
      return;
    }
    setState(() => _launching = true);
    try {
      await runWithZaparooPairing(
        context,
        service: _zaparoo.service,
        host: host,
        action: () => _zaparoo.run(host: host, command: command),
      );
      if (mounted) _message('Launch sent to Zaparoo.');
    } catch (e) {
      if (mounted) _message('Could not launch through Zaparoo: $e');
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  void _message(String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _open(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || !await launchUrl(uri, mode: LaunchMode.externalApplication)) {
      if (mounted) _message('Could not open link.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final entry = widget.entry;
    final title = (entry['title'] ?? 'Untitled').toString();
    final core = (entry['core'] ?? '').toString().trim();
    final type = MiSTerZineService.entryTypeText(entry);
    final slots = MiSTerZineService.entryImageSlots(entry);
    final imageUrls = _imageSlot.isEmpty ? const <String>[] : MiSTerZineService.imageUrlCandidates(entry, _imageSlot);
    final imageIndex = imageUrls.isEmpty ? 0 : (_imageCandidate < imageUrls.length ? _imageCandidate : imageUrls.length - 1);
    final command = MiSTerZineService.entryZaparooCommand(entry);
    final canLaunch = _connection.isConnected && command.isNotEmpty && !_launching;
    final repo = MiSTerZineService.entryRepoLink(entry);
    final notes = (entry['notes'] ?? entry['note'] ?? '').toString().trim();

    return Scaffold(
      appBar: AppBar(title: Text(title, overflow: TextOverflow.ellipsis)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          Text(title, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
          if (type.isNotEmpty || core.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text([type, core].where((v) => v.isNotEmpty).join(' • '), style: theme.textTheme.bodyLarge?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ],
          if (imageUrls.isNotEmpty) ...[
            const SizedBox(height: 16),
            ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: AspectRatio(
                aspectRatio: 4 / 3,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
                    return Container(
                      color: theme.colorScheme.surfaceContainerHighest,
                      child: Image.network(
                        imageUrls[imageIndex],
                        fit: BoxFit.contain,
                        cacheWidth: (constraints.maxWidth * pixelRatio).round(),
                        cacheHeight: (constraints.maxHeight * pixelRatio).round(),
                        errorBuilder: (context, error, stack) {
                          if (_imageCandidate + 1 < imageUrls.length) {
                            WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) setState(() => _imageCandidate++); });
                            return const Center(child: CircularProgressIndicator());
                          }
                          return const Center(child: Icon(Icons.image_not_supported_outlined, size: 42));
                        },
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
          if (slots.length > 1) ...[
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final slot in slots)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(switch (slot) { 'title' => 'Title', 'snap' => 'Snapshot', 'ingame' => 'In-game', 'system' => 'Hardware', _ => slot }),
                      selected: slot == _imageSlot,
                      onSelected: (_) => setState(() { _imageSlot = slot; _imageCandidate = 0; }),
                    ),
                  ),
              ]),
            ),
          ],
          const SizedBox(height: 18),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                for (final detail in _details)
                  if (MiSTerZineService.value(entry, detail.$2).isNotEmpty)
                    _DetailRow(label: detail.$1, value: MiSTerZineService.value(entry, detail.$2)),
              ]),
            ),
          ),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Notes', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  const SizedBox(height: 8),
                  Text(notes),
                ]),
              ),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: canLaunch ? _launch : null,
            icon: _launching ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.play_arrow_rounded),
            label: Text(_connection.isConnected ? (command.isEmpty ? 'No launch target' : 'Launch on MiSTer') : 'Connect to launch'),
          ),
          const SizedBox(height: 10),
          OutlinedButton.icon(onPressed: () => _open(MiSTerZineService.entryDeepLink(entry)), icon: const Icon(Icons.open_in_new_rounded), label: const Text('View on MiSTerZine')),
          if (repo.isNotEmpty) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(onPressed: () => _open(repo), icon: const Icon(Icons.code_rounded), label: const Text('Repository')),
          ],
        ],
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 118, child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600, color: theme.colorScheme.onSurfaceVariant))),
          const SizedBox(width: 8),
          Expanded(child: SelectableText(value)),
        ],
      ),
    );
  }
}
