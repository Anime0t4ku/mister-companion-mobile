import 'dart:async';

import 'package:flutter/material.dart';

import '../models/update_all_extra_source.dart';
import '../services/cloud_account_service.dart';
import '../services/update_all_sources_repository.dart';
import 'cloud_profile_conflict_dialog.dart';
import 'cloud_update_all_source_conflict_dialog.dart';

class UpdateAllExtraSourcesScreen extends StatefulWidget {
  final List<UpdateAllExtraSource> sources;
  const UpdateAllExtraSourcesScreen({super.key, required this.sources});
  @override
  State<UpdateAllExtraSourcesScreen> createState() => _UpdateAllExtraSourcesScreenState();
}

class _UpdateAllExtraSourcesScreenState extends State<UpdateAllExtraSourcesScreen> {
  late List<UpdateAllExtraSource> _sources;
  final UpdateAllSourcesRepository _repository = UpdateAllSourcesRepository();
  bool _saving = false;

  @override
  void initState() { super.initState(); _sources = List.of(widget.sources); }

  Future<void> _persist({bool syncCloud = true}) async {
    if (_saving) return;
    _saving = true;
    try {
      await _repository.save(_sources);
      if (syncCloud && CloudAccountService.instance.isLinked && mounted) {
        await CloudAccountService.instance.syncAfterLocalUpdateAllChange(
          profileResolver: (conflict, reservedNames) =>
              showProfileSyncConflictDialog(context, conflict, reservedNames),
          sourceResolver: (conflict) =>
              showUpdateAllSourceSyncConflictDialog(context, conflict),
        );
        if (mounted) {
          final refreshed = await _repository.load();
          setState(() => _sources = refreshed);
        }
      }
    } catch (_) {
      // The local change is already saved. Cloud status will expose retry state.
    } finally {
      _saving = false;
    }
  }

  Future<void> _edit([int? index]) async {
    final result = await Navigator.of(context).push<UpdateAllExtraSource>(MaterialPageRoute(
      builder: (_) => _ExtraSourceEditorScreen(
        initial: index == null ? null : _sources[index],
        existingIds: _sources.asMap().entries.where((entry) => entry.key != index).map((entry) => entry.value.databaseId.toLowerCase()).toSet(),
      ),
    ));
    if (result == null || !mounted) return;
    setState(() => index == null ? _sources.add(result) : _sources[index] = result);
    await _persist();
  }

  Future<void> _delete(int index) async {
    final yes = await showDialog<bool>(context: context, builder: (context) => AlertDialog(
      title: const Text('Remove Extra Source?'),
      content: Text('Remove "${_sources[index].displayName}"?'),
      actions: [TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Remove'))],
    )) ?? false;
    if (yes && mounted) {
      final removed = _sources[index];
      await CloudAccountService.instance.queueUpdateAllSourceDeletion(removed.cloudItemId);
      setState(() => _sources.removeAt(index));
      await _persist();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Extra Sources'), actions: [TextButton(onPressed: () => Navigator.pop(context, _sources), child: const Text('Done'))]),
    floatingActionButton: FloatingActionButton.extended(onPressed: () => _edit(), icon: const Icon(Icons.add), label: const Text('Add Source')),
    body: ListView(padding: const EdgeInsets.fromLTRB(12, 12, 12, 96), children: [
      const Card(child: Padding(padding: EdgeInsets.all(12), child: Text('Add Downloader databases that are not included in Update All by default. Enable or disable each source for this MiSTer.'))),
      if (_sources.isEmpty) const Padding(padding: EdgeInsets.symmetric(vertical: 48, horizontal: 24), child: Center(child: Text('No extra sources added.', textAlign: TextAlign.center))),
      for (var index = 0; index < _sources.length; index++) Card(child: SwitchListTile(
        value: _sources[index].enabled,
        onChanged: _saving ? null : (value) {
          setState(() => _sources[index] = _sources[index].copyWith(enabled: value));
          unawaited(_persist(syncCloud: false));
        },
        title: Text(_sources[index].displayName),
        subtitle: Text('${_sources[index].databaseId}\n${_sources[index].databaseUrl}'),
        secondary: PopupMenuButton<String>(
          onSelected: (value) => value == 'edit' ? _edit(index) : _delete(index),
          itemBuilder: (_) => const [PopupMenuItem(value: 'edit', child: Text('Edit')), PopupMenuItem(value: 'delete', child: Text('Remove'))],
        ),
      )),
    ]),
  );
}

class _ExtraSourceEditorScreen extends StatefulWidget {
  final UpdateAllExtraSource? initial;
  final Set<String> existingIds;
  const _ExtraSourceEditorScreen({required this.initial, required this.existingIds});
  @override
  State<_ExtraSourceEditorScreen> createState() => _ExtraSourceEditorScreenState();
}

class _ExtraSourceEditorScreenState extends State<_ExtraSourceEditorScreen> {
  late final TextEditingController _name;
  late final TextEditingController _paste;
  late final TextEditingController _id;
  late final TextEditingController _url;
  String _iniBlock = '';
  @override
  void initState() {
    super.initState(); final value = widget.initial;
    _iniBlock = value?.iniBlock ?? '';
    _name = TextEditingController(text: value?.displayName ?? ''); _paste = TextEditingController();
    _id = TextEditingController(text: value?.databaseId ?? ''); _url = TextEditingController(text: value?.databaseUrl ?? '');
  }
  @override
  void dispose() { _name.dispose(); _paste.dispose(); _id.dispose(); _url.dispose(); super.dispose(); }

  void _parsePaste(String text) {
    final section = RegExp(r'^\s*\[([^\]]+)\]', multiLine: true).firstMatch(text);
    final url = RegExp(r'^\s*db_url\s*=\s*(\S+)\s*$', multiLine: true, caseSensitive: false).firstMatch(text);
    final description = RegExp(r'^\s*description\s*=\s*(.+?)\s*$', multiLine: true, caseSensitive: false).firstMatch(text);
    if (section != null) _id.text = '[${section.group(1)!.trim()}]';
    if (url != null) _url.text = url.group(1)!.trim();
    if (description != null) _name.text = description.group(1)!.trim();
    if (section != null && url != null) _iniBlock = text.trim();
  }

  void _save() {
    final name = _name.text.trim(); var id = _id.text.trim(); final url = _url.text.trim();
    if (!id.startsWith('[')) id = '[$id]'; if (!id.endsWith(']')) id = '$id]';
    final validId = RegExp(r'^\[[^\[\]\r\n]+\]$').hasMatch(id);
    final uri = Uri.tryParse(url);
    if (name.isEmpty || !validId || uri == null || !uri.hasAuthority || !(uri.scheme == 'http' || uri.scheme == 'https')) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Enter a display name, valid database ID, and HTTP or HTTPS database URL.'))); return;
    }
    if (widget.existingIds.contains(id.toLowerCase())) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('That database ID is already in use.'))); return; }
    Navigator.pop(context, UpdateAllExtraSource(displayName: name, databaseId: id, databaseUrl: url, iniBlock: _iniBlock, enabled: widget.initial?.enabled ?? true, cloudItemId: widget.initial?.cloudItemId ?? ''));
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.initial == null ? 'Add Extra Source' : 'Edit Extra Source')),
    bottomNavigationBar: SafeArea(minimum: const EdgeInsets.all(12), child: FilledButton(onPressed: _save, child: const Text('Save Source'))),
    body: ListView(padding: const EdgeInsets.all(12), children: [
      TextField(controller: _name, decoration: const InputDecoration(labelText: 'Display name', border: OutlineInputBorder())),
      if (widget.initial == null) ...[const SizedBox(height: 12), TextField(controller: _paste, onChanged: _parsePaste, minLines: 3, maxLines: 5, decoration: const InputDecoration(labelText: 'Paste INI entry (optional)', hintText: '[owner/database]\ndb_url = https://example.com/db.json.zip', border: OutlineInputBorder()))],
      const SizedBox(height: 12), TextField(controller: _id, autocorrect: false, decoration: const InputDecoration(labelText: 'Database ID', hintText: '[owner/database]', border: OutlineInputBorder())),
      const SizedBox(height: 12), TextField(controller: _url, keyboardType: TextInputType.url, autocorrect: false, decoration: const InputDecoration(labelText: 'Database URL', border: OutlineInputBorder())),
    ]),
  );
}
