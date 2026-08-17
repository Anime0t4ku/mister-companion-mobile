import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/connection_service.dart';
import '../services/retroachievements_service.dart';

class RetroAchievementsScreen extends StatefulWidget {
  const RetroAchievementsScreen({super.key});

  @override
  State<RetroAchievementsScreen> createState() => _RetroAchievementsScreenState();
}

class _RetroAchievementsScreenState extends State<RetroAchievementsScreen> {
  final RetroAchievementsService _service = RetroAchievementsService();
  final ConnectionService _connectionService = ConnectionService.instance;
  final TextEditingController _searchController = TextEditingController();
  RetroAchievementsCredentials _credentials = const RetroAchievementsCredentials(username: '', apiKey: '');
  RaDashboard? _dashboard;
  bool _loading = true;
  String _error = '';
  bool _recent = true;
  String _filter = 'all';
  StreamSubscription<void>? _connectionSubscription;

  @override
  void initState() {
    super.initState();
    _connectionSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;
      setState(() {});
    });
    unawaited(_initialize());
  }

  @override
  void dispose() {
    _connectionSubscription?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    _credentials = await _service.loadCredentials();
    if (_credentials.isComplete) {
      await _refresh();
    } else if (mounted) {
      setState(() => _loading = false);
    }
  }

  Future<void> _refresh() async {
    if (!_credentials.isComplete) return;
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final dashboard = await _service.loadDashboard(_credentials);
      if (!mounted) return;
      setState(() => _dashboard = dashboard);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openSettings() async {
    final updated = await Navigator.of(context).push<RetroAchievementsCredentials>(
      MaterialPageRoute(builder: (_) => RetroAchievementsSettingsScreen(initial: _credentials)),
    );
    if (updated == null) return;
    _credentials = updated;
    await _refresh();
  }

  List<RaGame> get _games {
    final dashboard = _dashboard;
    if (dashboard == null) return const [];
    final query = _searchController.text.trim().toLowerCase();
    return (_recent ? dashboard.recentGames : dashboard.allGames).where((game) {
      if (query.isNotEmpty && !game.title.toLowerCase().contains(query) && !game.console.toLowerCase().contains(query)) {
        return false;
      }
      if (_filter == 'softcore' && game.achieved <= 0) return false;
      if (_filter == 'hardcore' && game.hardcore <= 0) return false;
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return _buildContent();
  }

  Widget _buildContent() {
    if (!_credentials.isComplete && !_loading) {
      return _EmptyState(
        icon: Icons.emoji_events_outlined,
        title: 'RetroAchievements is not configured',
        message: 'Add your username and Web API key to load your profile and achievements.',
        actionLabel: 'Open Settings',
        onAction: _openSettings,
      );
    }

    return RefreshIndicator(
      onRefresh: _refresh,
      child: CustomScrollView(
        slivers: [
          SliverToBoxAdapter(child: _buildHeader()),
          if (_loading && _dashboard == null)
            const SliverFillRemaining(child: Center(child: CircularProgressIndicator()))
          else if (_error.isNotEmpty && _dashboard == null)
            SliverFillRemaining(
              child: _EmptyState(icon: Icons.error_outline, title: 'Unable to load RetroAchievements', message: _error, actionLabel: 'Try again', onAction: _refresh),
            )
          else if (_games.isEmpty)
            const SliverFillRemaining(
              child: _EmptyState(icon: Icons.search_off, title: 'No games found', message: 'No games match the current search and filter.'),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
              sliver: SliverList.separated(
                itemCount: _games.length,
                separatorBuilder: (_, __) => const SizedBox(height: 6),
                itemBuilder: (context, index) {
                  final game = _games[index];
                  return Card(
                    margin: EdgeInsets.zero,
                    child: ListTile(
                      contentPadding: const EdgeInsets.all(10),
                      leading: _GameIcon(url: game.iconUrl, size: 52),
                      title: Text(game.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                      subtitle: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('${game.console} • ${game.achieved} / ${game.total} • Hardcore ${game.hardcore}'),
                          const SizedBox(height: 6),
                          LinearProgressIndicator(value: game.total == 0 ? 0 : game.achieved / game.total),
                        ],
                      ),
                      trailing: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [Text('${game.percent}%'), const Icon(Icons.chevron_right)],
                      ),
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(builder: (_) => RetroAchievementsGameScreen(service: _service, credentials: _credentials, game: game)),
                      ),
                    ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    final profile = _dashboard?.profile;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Row(
                children: [
                  _GameIcon(url: profile?.avatarUrl ?? '', size: 62, fallback: Icons.person),
                  const SizedBox(width: 14),
                  Expanded(
                    child: profile == null
                        ? const Text('Loading profile...')
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(profile.username, style: Theme.of(context).textTheme.titleLarge),
                              Text('${profile.points} points • ${profile.truePoints} true points'),
                              Text('Rank ${profile.rank}${profile.status.isEmpty ? '' : ' • ${profile.status}'}'),
                              if (profile.lastGame.isNotEmpty) Text('Last played: ${profile.lastGame}', maxLines: 1, overflow: TextOverflow.ellipsis),
                            ],
                          ),
                  ),
                  IconButton(tooltip: 'RetroAchievements settings', onPressed: _openSettings, icon: const Icon(Icons.settings)),
                  IconButton(tooltip: 'Refresh', onPressed: _loading ? null : _refresh, icon: const Icon(Icons.refresh)),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _searchController,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search games...', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 10),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [ButtonSegment(value: true, label: Text('Recent')), ButtonSegment(value: false, label: Text('All Games'))],
            selected: {_recent},
            onSelectionChanged: (value) => setState(() => _recent = value.first),
          ),
          const SizedBox(height: 8),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<String>(
              showSelectedIcon: false,
              segments: const [
                ButtonSegment(value: 'all', label: Text('All')),
                ButtonSegment(value: 'softcore', label: Text('Softcore')),
                ButtonSegment(value: 'hardcore', label: Text('Hardcore')),
              ],
              selected: {_filter},
              onSelectionChanged: (value) => setState(() => _filter = value.first),
            ),
          ),
          if (_loading && _dashboard != null) const Padding(padding: EdgeInsets.only(top: 10), child: LinearProgressIndicator()),
          if (_error.isNotEmpty && _dashboard != null)
            Padding(padding: const EdgeInsets.only(top: 8), child: Text(_error, style: TextStyle(color: Theme.of(context).colorScheme.error))),
        ],
      ),
    );
  }
}

class RetroAchievementsSettingsScreen extends StatefulWidget {
  const RetroAchievementsSettingsScreen({super.key, required this.initial});
  final RetroAchievementsCredentials initial;

  @override
  State<RetroAchievementsSettingsScreen> createState() => _RetroAchievementsSettingsScreenState();
}

class _RetroAchievementsSettingsScreenState extends State<RetroAchievementsSettingsScreen> {
  late final TextEditingController _username = TextEditingController(text: widget.initial.username);
  late final TextEditingController _apiKey = TextEditingController(text: widget.initial.apiKey);
  bool _showKey = false;
  bool _saving = false;

  @override
  void dispose() {
    _username.dispose();
    _apiKey.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final credentials = RetroAchievementsCredentials(username: _username.text.trim(), apiKey: _apiKey.text.trim());
    if (!credentials.isComplete) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Username and Web API key are required.')));
      return;
    }
    setState(() => _saving = true);
    await RetroAchievementsService().saveCredentials(credentials);
    if (!mounted) return;
    Navigator.of(context).pop(credentials);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('RetroAchievements Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(controller: _username, decoration: const InputDecoration(labelText: 'Username', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
            controller: _apiKey,
            obscureText: !_showKey,
            decoration: InputDecoration(
              labelText: 'Web API key',
              border: const OutlineInputBorder(),
              suffixIcon: IconButton(onPressed: () => setState(() => _showKey = !_showKey), icon: Icon(_showKey ? Icons.visibility_off : Icons.visibility)),
            ),
          ),
          const SizedBox(height: 12),
          OutlinedButton.icon(
            onPressed: () => launchUrl(Uri.parse('https://retroachievements.org/settings'), mode: LaunchMode.externalApplication),
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open API Key Page'),
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving...' : 'Save and Load')),
        ],
      ),
    );
  }
}

class RetroAchievementsGameScreen extends StatefulWidget {
  const RetroAchievementsGameScreen({super.key, required this.service, required this.credentials, required this.game});
  final RetroAchievementsService service;
  final RetroAchievementsCredentials credentials;
  final RaGame game;

  @override
  State<RetroAchievementsGameScreen> createState() => _RetroAchievementsGameScreenState();
}

class _RetroAchievementsGameScreenState extends State<RetroAchievementsGameScreen> {
  RaGameDetails? _details;
  bool _loading = true;
  String _error = '';
  String _filter = 'all';
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load(widget.game));
  }

  Future<void> _load(RaGame game) async {
    setState(() {
      _loading = true;
      _error = '';
    });
    try {
      final details = await widget.service.loadGameDetails(widget.credentials, game);
      if (!mounted) return;
      setState(() => _details = details);
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<RaAchievement> get _filtered {
    final achievements = _details?.achievements ?? const [];
    return achievements.where((achievement) {
      if (_filter == 'locked') return !achievement.unlocked;
      if (_filter == 'hardcore_locked') return !achievement.hardcoreUnlocked;
      if (_filter == 'softcore') return achievement.softcoreUnlocked;
      if (_filter == 'hardcore') return achievement.hardcoreUnlocked;
      return true;
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(_details?.game.title ?? widget.game.title)),
      body: _loading && _details == null
          ? const Center(child: CircularProgressIndicator())
          : _error.isNotEmpty && _details == null
              ? _EmptyState(icon: Icons.error_outline, title: 'Unable to load game', message: _error, actionLabel: 'Try again', onAction: () => _load(widget.game))
              : _buildContent(),
    );
  }

  Widget _buildContent() {
    final details = _details!;
    final total = details.achievements.length;
    final unlocked = details.achievements.where((a) => a.unlocked).length;
    final softcore = details.achievements.where((a) => a.softcoreUnlocked).length;
    final hardcore = details.achievements.where((a) => a.hardcoreUnlocked).length;
    final totalPoints =
        details.achievements.fold<int>(0, (sum, a) => sum + a.points);
    final earnedPoints = details.achievements
        .where((a) => a.unlocked)
        .fold<int>(0, (sum, a) => sum + a.points);
    final hardcorePoints = details.achievements
        .where((a) => a.hardcoreUnlocked)
        .fold<int>(0, (sum, a) => sum + a.points);

    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          sliver: SliverToBoxAdapter(
            child: _buildGameSummary(
              details,
              total: total,
              unlocked: unlocked,
              softcore: softcore,
              hardcore: hardcore,
              totalPoints: totalPoints,
              earnedPoints: earnedPoints,
              hardcorePoints: hardcorePoints,
            ),
          ),
        ),
        if (details.sets.length > 1)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            sliver: SliverToBoxAdapter(
              child: DropdownButtonFormField<String>(
                key: ValueKey(details.game.id),
                initialValue: details.game.id,
                decoration: const InputDecoration(
                  labelText: 'Achievement set',
                  prefixIcon: Icon(Icons.layers_outlined),
                ),
                items: details.sets
                    .map(
                      (set) => DropdownMenuItem(
                        value: set.id,
                        child: Text(
                          set.displayTitle,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (id) {
                  if (id == null) return;
                  final set = details.sets.firstWhere((item) => item.id == id);
                  _load(
                    RaGame(
                      id: set.id,
                      title: set.title,
                      console: details.game.console,
                      iconUrl: set.imageUrl,
                      achieved: 0,
                      hardcore: 0,
                      total: 0,
                      consoleId: details.game.consoleId,
                      lastPlayed: '',
                    ),
                  );
                },
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          sliver: SliverToBoxAdapter(child: _buildModeSelector()),
        ),
        if (_tab == 0) ..._buildAchievementSlivers() else ..._buildStatsSlivers(
          total,
          unlocked,
          softcore,
          hardcore,
          totalPoints,
          earnedPoints,
          hardcorePoints,
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 16)),
      ],
    );
  }

  Widget _buildGameSummary(
    RaGameDetails details, {
    required int total,
    required int unlocked,
    required int softcore,
    required int hardcore,
    required int totalPoints,
    required int earnedPoints,
    required int hardcorePoints,
  }) {
    final theme = Theme.of(context);
    final percent = total == 0 ? 0 : ((unlocked / total) * 100).round();

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _GameIcon(url: details.game.iconUrl, size: 56),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        details.game.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        details.game.console,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.primaryContainer,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '$percent%',
                    style: theme.textTheme.labelLarge?.copyWith(
                      color: theme.colorScheme.onPrimaryContainer,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            LinearProgressIndicator(value: total == 0 ? 0 : unlocked / total),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _SummaryPill(
                  icon: Icons.emoji_events_outlined,
                  label: '$unlocked / $total',
                ),
                _SummaryPill(
                  icon: Icons.sports_esports_outlined,
                  label: 'Softcore $softcore',
                ),
                _SummaryPill(
                  icon: Icons.local_fire_department_outlined,
                  label: 'Hardcore $hardcore',
                ),
                _SummaryPill(
                  icon: Icons.stars_outlined,
                  label: '$earnedPoints / $totalPoints pts',
                ),
                if (hardcorePoints > 0)
                  _SummaryPill(
                    icon: Icons.workspace_premium_outlined,
                    label: '$hardcorePoints HC pts',
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModeSelector() {
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<int>(
        showSelectedIcon: false,
        segments: const [
          ButtonSegment(
            value: 0,
            icon: Icon(Icons.emoji_events_outlined, size: 18),
            label: Text('Achievements'),
          ),
          ButtonSegment(
            value: 1,
            icon: Icon(Icons.bar_chart_rounded, size: 18),
            label: Text('Stats'),
          ),
        ],
        selected: {_tab},
        onSelectionChanged: (value) => setState(() => _tab = value.first),
      ),
    );
  }

  Future<void> _selectAchievementFilter(String filter) async {
    if (filter != 'locked' && filter != 'hardcore_locked') {
      setState(() => _filter = filter);
      return;
    }

    final selected = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Locked achievements'),
        children: [
          ListTile(
            leading: Icon(_filter == 'hardcore_locked' ? Icons.radio_button_unchecked : Icons.radio_button_checked),
            title: const Text('Locked'),
            subtitle: const Text('Not unlocked in softcore or hardcore.'),
            onTap: () => Navigator.of(context).pop('locked'),
          ),
          ListTile(
            leading: Icon(_filter == 'hardcore_locked' ? Icons.radio_button_checked : Icons.radio_button_unchecked),
            title: const Text('Locked for Hardcore'),
            subtitle: const Text('Includes achievements unlocked only in softcore.'),
            onTap: () => Navigator.of(context).pop('hardcore_locked'),
          ),
        ],
      ),
    );

    if (selected != null && mounted) {
      setState(() => _filter = selected);
    }
  }

  List<Widget> _buildAchievementSlivers() {
    final lockedFilter =
        _filter == 'hardcore_locked' ? 'hardcore_locked' : 'locked';
    final lockedLabel =
        _filter == 'hardcore_locked' ? 'Hardcore locked' : 'Locked';
    final selectedLabel = switch (_filter) {
      'locked' => 'Locked',
      'hardcore_locked' => 'Hardcore locked',
      'softcore' => 'Softcore',
      'hardcore' => 'Hardcore',
      _ => 'All achievements',
    };

    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
        sliver: SliverToBoxAdapter(
          child: Row(
            children: [
              Expanded(
                child: PopupMenuButton<String>(
                  initialValue: _filter,
                  onSelected: _selectAchievementFilter,
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'all',
                      child: Text('All achievements'),
                    ),
                    PopupMenuItem(
                      value: lockedFilter,
                      child: Row(
                        children: [
                          Expanded(child: Text(lockedLabel)),
                          const Icon(Icons.tune_rounded, size: 18),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'softcore',
                      child: Text('Softcore unlocked'),
                    ),
                    const PopupMenuItem(
                      value: 'hardcore',
                      child: Text('Hardcore unlocked'),
                    ),
                  ],
                  child: Container(
                    height: 46,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.filter_list_rounded,
                          size: 19,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            selectedLabel,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                        ),
                        const Icon(Icons.expand_more_rounded),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(15),
                ),
                child: Text(
                  '${_filtered.length}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
        ),
      ),
      if (_filtered.isEmpty)
        const SliverToBoxAdapter(
          child: SizedBox(
            height: 260,
            child: _EmptyState(
              icon: Icons.emoji_events_outlined,
              title: 'No achievements found',
              message: 'No achievements match the selected filter.',
            ),
          ),
        )
      else
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 0),
          sliver: SliverList.separated(
            itemCount: _filtered.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, index) =>
                _AchievementCard(achievement: _filtered[index]),
          ),
        ),
    ];
  }

  List<Widget> _buildStatsSlivers(
    int total,
    int unlocked,
    int softcore,
    int hardcore,
    int totalPoints,
    int earnedPoints,
    int hardcorePoints,
  ) {
    final stats = <Widget>[
      _StatTile(label: 'Total', value: '$total', icon: Icons.emoji_events_outlined),
      _StatTile(
        label: 'Unlocked',
        value: '$unlocked (${total == 0 ? 0 : ((unlocked / total) * 100).round()}%)',
        icon: Icons.lock_open_rounded,
      ),
      _StatTile(label: 'Softcore', value: '$softcore', icon: Icons.sports_esports_outlined),
      _StatTile(label: 'Hardcore', value: '$hardcore', icon: Icons.local_fire_department_outlined),
      _StatTile(label: 'Locked', value: '${total - unlocked}', icon: Icons.lock_outline_rounded),
      _StatTile(label: 'Points', value: '$earnedPoints / $totalPoints', icon: Icons.stars_outlined),
      _StatTile(label: 'HC points', value: '$hardcorePoints / $totalPoints', icon: Icons.workspace_premium_outlined),
    ];

    return [
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
            childAspectRatio: 1.55,
          ),
          delegate: SliverChildBuilderDelegate(
            (context, index) => stats[index],
            childCount: stats.length,
          ),
        ),
      ),
    ];
  }

}

class _SummaryPill extends StatelessWidget {
  const _SummaryPill({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainer,
        borderRadius: BorderRadius.circular(11),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 15, color: theme.colorScheme.primary),
          const SizedBox(width: 5),
          Text(
            label,
            style: theme.textTheme.labelMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _AchievementCard extends StatelessWidget {
  const _AchievementCard({required this.achievement});
  final RaAchievement achievement;

  @override
  Widget build(BuildContext context) {
    final gold = Colors.amber.shade700;
    return Card(
      margin: EdgeInsets.zero,
      child: InkWell(
        onTap: () => showDialog<void>(context: context, builder: (_) => _AchievementDetailsDialog(achievement: achievement)),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                decoration: BoxDecoration(border: achievement.hardcoreUnlocked ? Border.all(color: gold, width: 2) : null, borderRadius: BorderRadius.circular(8)),
                child: achievement.unlocked
                    ? _GameIcon(
                        url: achievement.badgeUrl,
                        size: 52,
                        fallback: Icons.emoji_events,
                      )
                    : ColorFiltered(
                        colorFilter: const ColorFilter.matrix(<double>[
                          0.2126, 0.7152, 0.0722, 0, 0,
                          0.2126, 0.7152, 0.0722, 0, 0,
                          0.2126, 0.7152, 0.0722, 0, 0,
                          0, 0, 0, 1, 0,
                        ]),
                        child: _GameIcon(
                          url: achievement.badgeUrl,
                          size: 52,
                          fallback: Icons.emoji_events,
                        ),
                      ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(achievement.title, style: TextStyle(fontWeight: FontWeight.w600, color: achievement.unlocked ? null : Colors.grey)),
                    const SizedBox(height: 3),
                    Text(achievement.description, maxLines: 3, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 5),
                    Text('${achievement.points} points • ${achievement.hardcoreUnlocked ? 'Hardcore' : achievement.softcoreUnlocked ? 'Softcore' : 'Locked'}', style: TextStyle(color: achievement.hardcoreUnlocked ? gold : achievement.softcoreUnlocked ? Colors.green : Colors.grey)),
                    if (achievement.unlocked) Text(achievement.hardcoreUnlocked ? achievement.dateEarnedHardcore : achievement.dateEarned),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AchievementDetailsDialog extends StatelessWidget {
  const _AchievementDetailsDialog({required this.achievement});
  final RaAchievement achievement;

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(achievement.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            _GameIcon(url: achievement.badgeUrl, size: 96, fallback: Icons.emoji_events),
            const SizedBox(height: 12),
            Text(achievement.description),
            const SizedBox(height: 12),
            _DetailRow(label: 'Game', value: achievement.gameTitle),
            _DetailRow(label: 'Console', value: achievement.console),
            _DetailRow(label: 'Points', value: '${achievement.points}'),
            if (achievement.trueRatio.isNotEmpty) _DetailRow(label: 'True Ratio', value: achievement.trueRatio),
            _DetailRow(label: 'Status', value: achievement.hardcoreUnlocked ? 'Hardcore' : achievement.softcoreUnlocked ? 'Softcore' : 'Locked'),
            if (achievement.unlocked) _DetailRow(label: 'Unlocked', value: achievement.hardcoreUnlocked ? achievement.dateEarnedHardcore : achievement.dateEarned),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close'))],
    );
  }
}

class _GameIcon extends StatelessWidget {
  const _GameIcon({required this.url, required this.size, this.fallback = Icons.videogame_asset});
  final String url;
  final double size;
  final IconData fallback;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: SizedBox(
        width: size,
        height: size,
        child: url.isEmpty
            ? Icon(fallback, size: size * 0.65)
            : Image.network(
                url,
                fit: BoxFit.cover,
                cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                cacheHeight: (size * MediaQuery.devicePixelRatioOf(context)).round(),
                errorBuilder: (_, __, ___) => Icon(fallback, size: size * 0.65),
              ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.title, required this.message, this.actionLabel, this.onAction});
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(28),
        children: [
          Icon(icon, size: 58, color: Theme.of(context).colorScheme.primary),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(message, textAlign: TextAlign.center),
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: 16),
            Center(child: FilledButton(onPressed: onAction, child: Text(actionLabel!))),
          ],
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(
                icon,
                size: 18,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 88, child: Text(label, style: const TextStyle(fontWeight: FontWeight.bold))), Expanded(child: Text(value))]),
      );
}
