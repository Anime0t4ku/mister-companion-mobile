import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';

import '../main.dart';
import '../services/connection_service.dart';
import '../services/file_manager_service.dart';

class FileManagerScreen extends StatefulWidget {
  const FileManagerScreen({super.key, this.connection, this.service});
  final ConnectionService? connection;
  final FileManagerService? service;
  @override
  State<FileManagerScreen> createState() => _FileManagerScreenState();
}

class _FileManagerScreenState extends State<FileManagerScreen> {
  late final connection = widget.connection ?? ConnectionService.instance;
  late final FileManagerService service =
      widget.service ?? FileManagerService(connection);
  StreamSubscription<void>? subscription;
  String path = '/media/fat', query = '', sort = 'Name', message = '';
  String? host, clipboardHost;
  List<String> roots = ['/media/fat'], clipboard = [];
  List<RemoteEntry> entries = [];
  final selected = <String>{};
  bool busy = false, move = false, hidden = false, descending = false;
  double? progress;
  bool searching = false;
  String activity = '';
  String? remoteChoice, localChoice;
  final log = <String>[];
  final searchController = TextEditingController();
  final browserScroll = ScrollController();
  bool get selectionMode => selected.isNotEmpty;
  @override
  void initState() {
    super.initState();
    service.remoteConflict = (p, d) => resolveConflict(p, d, false);
    service.localConflict = (p, d) => resolveConflict(p, d, true);
    service.onActivity = (text) {
      if (mounted)
        setState(() {
          activity = text;
          log.add(text);
        });
    };
    host = connection.connectedHost;
    subscription = connection.stateChanges.listen((_) {
      if (!mounted) return;
      service.cancelled = true;
      if (host != connection.connectedHost) {
        path = '/media/fat';
        clipboard = [];
        clipboardHost = null;
      }
      host = connection.connectedHost;
      setState(() {
        entries = [];
        selected.clear();
      });
      if (TabActivation.selectedIndex.value == 10 &&
          connection.isConnected &&
          !busy)
        unawaited(refresh());
    });
    TabActivation.selectedIndex.addListener(activated);
  }

  void activated() {
    if (TabActivation.selectedIndex.value == 10 &&
        connection.isConnected &&
        !busy)
      unawaited(refresh());
  }

  @override
  void dispose() {
    service.cancelled = true;
    searchController.dispose();
    browserScroll.dispose();
    subscription?.cancel();
    TabActivation.selectedIndex.removeListener(activated);
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    if (busy || !connection.isConnected) return;
    final startHost = connection.connectedHost;
    setState(() {
      busy = true;
      message = '';
      progress = null;
      remoteChoice = null;
      localChoice = null;
      activity = 'Working…';
      log.clear();
    });
    service.cancelled = false;
    service.expectedHost = startHost;
    try {
      await action();
    } catch (e) {
      if (mounted)
        setState(() {
          message = e.toString();
          log.add(message);
        });
    } finally {
      if (mounted)
        setState(() {
          busy = false;
          progress = null;
        });
    }
    if (mounted && startHost != connection.connectedHost) {
      setState(() {
        entries = [];
        selected.clear();
      });
    }
  }

  Future<void> load() async {
    final startHost = connection.connectedHost;
    final foundRoots = await service.roots();
    final found = await service.list(path);
    if (!mounted || startHost != connection.connectedHost) return;
    setState(() {
      roots = foundRoots;
      entries = found;
      selected.clear();
      query = '';
      searchController.clear();
    });
  }

  Future<void> refresh() => run(load);
  void transfer(int current, int total) {
    if (mounted) setState(() => progress = total > 0 ? current / total : null);
  }

  Future<String?> ask(String title, {String value = ''}) async {
    final input = TextEditingController(text: value);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: input,
          autofocus: true,
          onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, input.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    input.dispose();
    return result;
  }

  Future<bool> confirm(String title, String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      ) ??
      false;
  Future<String?> resolveConflict(
    String target,
    bool directory,
    bool local,
  ) async {
    var choice = local ? localChoice : remoteChoice;
    if (choice == null) {
      if (!mounted) return null;
      var applyAll = false;
      final result = await showDialog<(String, bool)>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, update) => AlertDialog(
            title: const Text('Destination exists'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(target),
                const SizedBox(height: 8),
                Text(
                  directory
                      ? 'Merge this folder, keeping unrelated files. Nested conflicts are handled separately.'
                      : 'Choose what to do with this file.',
                ),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Apply to all subsequent conflicts'),
                  value: applyAll,
                  onChanged: (v) => update(() => applyAll = v ?? false),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, ('cancel', false)),
                child: const Text('Cancel transfer'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, ('skip', applyAll)),
                child: const Text('Skip'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, ('both', applyAll)),
                child: const Text('Keep Both'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, ('replace', applyAll)),
                child: Text(directory ? 'Merge / Replace' : 'Overwrite'),
              ),
            ],
          ),
        ),
      );
      choice = result?.$1 ?? 'cancel';
      if (result?.$2 == true) {
        if (local) {
          localChoice = choice;
        } else {
          remoteChoice = choice;
        }
      }
    }
    if (choice == 'cancel') {
      service.cancelled = true;
      service.check();
    }
    if (choice == 'skip') {
      log.add('Skipped: $target');
      return null;
    }
    if (choice == 'both') {
      final name = remoteName(target);
      final parent = remoteParent(target);
      final dot = directory ? -1 : name.lastIndexOf('.');
      final stem = dot > 0 ? name.substring(0, dot) : name,
          ext = dot > 0 ? name.substring(dot) : '';
      var i = 2;
      String candidate;
      do {
        candidate = '$parent/$stem ($i)$ext';
        i++;
      } while (local
          ? await FileSystemEntity.type(candidate) !=
                FileSystemEntityType.notFound
          : await service.exists(candidate));
      return candidate;
    }
    return target;
  }

  Future<void> upload(bool folder) async {
    if (busy) return;
    final startHost = connection.connectedHost;
    final startPath = path;
    List<String> files;
    if (folder) {
      final dir = await FilePicker.platform.getDirectoryPath();
      files = dir == null ? [] : [dir];
    } else {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true);
      files = result?.paths.whereType<String>().toList() ?? [];
    }
    if (!mounted ||
        startHost != connection.connectedHost ||
        startPath != path ||
        files.isEmpty)
      return;
    await run(() async {
      for (final file in files) {
        service.check();
        final name = File(
          file,
        ).uri.pathSegments.where((s) => s.isNotEmpty).last;
        final to = childPath(path, name);
        await service.upload(file, to, transfer);
      }
      await load();
    });
  }

  Future<void> download() async {
    final items = entries.where((e) => selected.contains(e.path)).toList();
    if (items.isEmpty) return;
    final startHost = connection.connectedHost;
    final folder = await FilePicker.platform.getDirectoryPath(
      dialogTitle: 'Choose download folder',
    );
    if (folder == null || !mounted || startHost != connection.connectedHost)
      return;
    await run(() async {
      for (final e in items) {
        service.check();
        var local = '$folder/${e.name}';
        await service.download(e.path, local, transfer);
      }
      if (mounted) setState(() => message = 'Download complete: $folder');
    });
  }

  Future<void> paste() async {
    if (clipboardHost != connection.connectedHost) {
      setState(() => message = 'Copy files again from this MiSTer.');
      return;
    }
    await run(() async {
      for (final from in List<String>.from(clipboard)) {
        service.check();
        final to = childPath(path, remoteName(from));
        final complete = await service.copy(from, to, move, transfer);
        if (move && complete) clipboard.remove(from);
      }
      await load();
    });
  }

  Future<void> rename() async {
    if (selected.length != 1) return;
    final from = selected.single;
    final name = await ask('Rename', value: remoteName(from));
    if (name == null || !mounted) return;
    await run(() async {
      final target = childPath(remoteParent(from), name);
      if (target == from) return;
      if (await service.exists(target)) {
        await service.copy(from, target, true, transfer);
      } else {
        await service.rename(from, target);
      }
      await load();
    });
  }

  Future<void> remove() async {
    final paths = selected.toList();
    if (paths.isEmpty ||
        !await confirm(
          'Delete permanently?',
          'Delete ${paths.length} selected item(s) and their contents?\n${paths.map(remoteName).join('\n')}',
        ) ||
        !mounted)
      return;
    await run(() async {
      for (final p in paths) {
        await service.delete(p);
      }
      await load();
    });
  }

  Future<void> open(RemoteEntry entry) async {
    if (entry.directory) {
      await run(() async {
        final old = path;
        path = storagePath(entry.path);
        try {
          await load();
        } catch (_) {
          path = old;
          rethrow;
        }
      });
    } else {
      setState(() => selected.add(entry.path));
      await selectedActions();
    }
  }

  List<RemoteEntry> get visible {
    final result = entries
        .where(
          (e) =>
              (hidden || !e.name.startsWith('.')) &&
              e.name.toLowerCase().contains(query.toLowerCase()),
        )
        .toList();
    result.sort((a, b) {
      if (a.directory != b.directory) return a.directory ? -1 : 1;
      var v = switch (sort) {
        'Size' => a.size.compareTo(b.size),
        'Modified' => a.modified.compareTo(b.modified),
        _ => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      };
      return descending ? -v : v;
    });
    return result;
  }

  String size(int bytes) => bytes >= 1073741824
      ? '${(bytes / 1073741824).toStringAsFixed(1)} GB'
      : bytes >= 1048576
      ? '${(bytes / 1048576).toStringAsFixed(1)} MB'
      : bytes >= 1024
      ? '${(bytes / 1024).toStringAsFixed(1)} KB'
      : '$bytes B';
  Widget button(String label, VoidCallback action, {bool enabled = true}) =>
      OutlinedButton(
        onPressed: !busy && connection.isConnected && enabled ? action : null,
        child: Text(label),
      );
  Future<void> visit(String target) => run(() async {
    final previous = path;
    path = storagePath(target);
    try {
      await load();
      if (browserScroll.hasClients) browserScroll.jumpTo(0);
    } catch (_) {
      path = previous;
      rethrow;
    }
  });
  void putClipboard(bool moving) {
    setState(() {
      clipboard = selected.toList();
      clipboardHost = connection.connectedHost;
      move = moving;
      selected.clear();
    });
  }

  Future<void> addMenu() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final item in [
              ('Upload Files', Icons.upload_file),
              ('Upload Folder', Icons.drive_folder_upload),
              ('New Folder', Icons.create_new_folder),
            ])
              ListTile(
                leading: Icon(item.$2),
                title: Text(item.$1),
                onTap: () => Navigator.pop(ctx, item.$1),
              ),
          ],
        ),
      ),
    );
    if (choice == 'Upload Files') await upload(false);
    if (choice == 'Upload Folder') await upload(true);
    if (choice == 'New Folder') {
      final name = await ask('New folder');
      if (name != null && mounted)
        await run(() async {
          await service.mkdir(childPath(path, name));
          await load();
        });
    }
  }

  Future<void> selectedActions() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(title: Text('${selected.length} selected')),
            for (final item in [
              ('Download', Icons.download),
              ('Copy', Icons.copy),
              ('Move', Icons.drive_file_move),
              if (selected.length == 1) ('Rename', Icons.edit),
              ('Delete', Icons.delete_outline),
              ('Select All', Icons.select_all),
            ])
              ListTile(
                leading: Icon(item.$2),
                title: Text(item.$1),
                onTap: () => Navigator.pop(ctx, item.$1),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'Download':
        await download();
      case 'Copy':
        putClipboard(false);
      case 'Move':
        putClipboard(true);
      case 'Rename':
        await rename();
      case 'Delete':
        await remove();
      case 'Select All':
        setState(() => selected.addAll(visible.map((e) => e.path)));
    }
  }

  Future<void> browserOptions() async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => SafeArea(
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  title: const Text('Show hidden files'),
                  value: hidden,
                  onChanged: (v) {
                    setState(() => hidden = v);
                    update(() {});
                  },
                ),
                SwitchListTile(
                  title: const Text('Descending order'),
                  value: descending,
                  onChanged: (v) {
                    setState(() => descending = v);
                    update(() {});
                  },
                ),
                for (final type in ['Name', 'Size', 'Modified'])
                  ListTile(
                    title: Text('Sort by $type'),
                    trailing: sort == type ? const Icon(Icons.check) : null,
                    onTap: () {
                      setState(() => sort = type);
                      update(() {});
                    },
                  ),
                ListTile(
                  leading: const Icon(Icons.edit_location_alt),
                  title: const Text('Go to path'),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final target = await ask('Go to path', value: path);
                    if (target != null && mounted) await visit(target);
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> shortcuts() async {
    final root = roots.firstWhere(
      (r) => path == r || path.startsWith('$r/'),
      orElse: () => '/media/fat',
    );
    final target = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final f in [
                ('Root', ''),
                ('Games', 'games'),
                ('Scripts', 'Scripts'),
                ('Docs', 'docs'),
                ('Saves', 'saves'),
                ('Savestates', 'savestates'),
                ('Wallpapers', 'wallpapers'),
              ])
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: Text(f.$1),
                  onTap: () =>
                      Navigator.pop(ctx, f.$2.isEmpty ? root : '$root/${f.$2}'),
                ),
            ],
          ),
        ),
      ),
    );
    if (target != null && mounted) await visit(target);
  }

  Future<void> transferDetails() async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Transfer details'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: SelectableText(
              log.isEmpty ? 'No transfer activity.' : log.join('\n'),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!connection.isConnected)
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('Connect to MiSTer to browse files over SFTP.'),
        ),
      );
    final shown = visible;
    final root = roots.firstWhere(
      (r) => path == r || path.startsWith('$r/'),
      orElse: () => '/media/fat',
    );
    final crumbs = path
        .substring(root.length)
        .split('/')
        .where((s) => s.isNotEmpty)
        .toList();
    return PopScope(
      canPop: !selectionMode && path == root,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          if (selectionMode) {
            setState(() => selected.clear());
          } else if (!busy) {
            visit(remoteParent(path));
          }
        }
      },
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  if (selectionMode)
                    IconButton(
                      tooltip: 'Clear selection',
                      onPressed: busy
                          ? null
                          : () => setState(() => selected.clear()),
                      icon: const Icon(Icons.close),
                    ),
                  Expanded(
                    child: selectionMode
                        ? Text('${selected.length} selected')
                        : DropdownButtonHideUnderline(
                            child: DropdownButton<String>(
                              isExpanded: true,
                              value: root,
                              items: roots
                                  .map(
                                    (r) => DropdownMenuItem(
                                      value: r,
                                      child: Text(
                                        r == '/media/fat'
                                            ? 'SD Card'
                                            : remoteName(r).toUpperCase(),
                                      ),
                                    ),
                                  )
                                  .toList(),
                              onChanged: busy
                                  ? null
                                  : (r) {
                                      if (r != null) visit(r);
                                    },
                            ),
                          ),
                  ),
                  IconButton(
                    tooltip: 'Search folder',
                    onPressed: () => setState(() => searching = !searching),
                    icon: const Icon(Icons.search),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: busy ? null : refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                  IconButton(
                    tooltip: 'Sort and options',
                    onPressed: busy ? null : browserOptions,
                    icon: const Icon(Icons.more_vert),
                  ),
                ],
              ),
            ),
            Row(
              children: [
                IconButton(
                  tooltip: 'Up',
                  onPressed: busy || path == root
                      ? null
                      : () => visit(remoteParent(path)),
                  icon: const Icon(Icons.arrow_upward),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: busy ? null : () => visit(root),
                          child: const Text('Root'),
                        ),
                        for (var i = 0; i < crumbs.length; i++) ...[
                          const Icon(Icons.chevron_right, size: 16),
                          TextButton(
                            onPressed: busy
                                ? null
                                : () => visit(
                                    '$root/${crumbs.take(i + 1).join('/')}',
                                  ),
                            child: Text(crumbs[i]),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: 'Folder shortcuts',
                  onPressed: busy ? null : shortcuts,
                  icon: const Icon(Icons.bookmarks_outlined),
                ),
              ],
            ),
            if (searching)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 6,
                ),
                child: TextField(
                  controller: searchController,
                  decoration: const InputDecoration(
                    labelText: 'Search this folder',
                    prefixIcon: Icon(Icons.search),
                  ),
                  onChanged: (v) => setState(() => query = v),
                ),
              ),
            if (clipboard.isNotEmpty)
              Material(
                color: Theme.of(context).colorScheme.secondaryContainer,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${move ? 'Move' : 'Copy'} ${clipboard.length} item(s)',
                        ),
                      ),
                      TextButton(
                        onPressed: busy ? null : paste,
                        child: const Text('Paste Here'),
                      ),
                      IconButton(
                        tooltip: 'Cancel pending operation',
                        onPressed: busy
                            ? null
                            : () => setState(() => clipboard = []),
                        icon: const Icon(Icons.close),
                      ),
                    ],
                  ),
                ),
              ),
            if (busy) ...[
              LinearProgressIndicator(value: progress),
              ListTile(
                dense: true,
                title: Text(
                  activity,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: TextButton(
                  onPressed: () => service.cancelled = true,
                  child: const Text('Cancel'),
                ),
              ),
            ],
            if (message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 4,
                ),
                child: Text(message),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: refresh,
                child: ListView.builder(
                  controller: browserScroll,
                  key: PageStorageKey(path),
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: shown.isEmpty ? 1 : shown.length,
                  itemBuilder: (ctx, i) {
                    if (shown.isEmpty)
                      return const ListTile(
                        title: Text('This folder is empty.'),
                      );
                    final entry = shown[i];
                    final checked = selected.contains(entry.path);
                    return ListTile(
                      selected: checked,
                      leading: selectionMode
                          ? Checkbox(
                              value: checked,
                              onChanged: busy
                                  ? null
                                  : (_) => toggleEntry(entry),
                            )
                          : Icon(
                              entry.directory
                                  ? Icons.folder
                                  : Icons.insert_drive_file_outlined,
                            ),
                      title: Text(entry.name),
                      subtitle: Text(
                        '${entry.link ? 'Link · ' : ''}${entry.directory ? 'Folder' : size(entry.size)}${entry.modified > 0 ? ' · ${DateTime.fromMillisecondsSinceEpoch(entry.modified * 1000).toLocal().toString().split('.').first}' : ''}',
                      ),
                      trailing: entry.directory && !selectionMode
                          ? const Icon(Icons.chevron_right)
                          : null,
                      onLongPress: busy ? null : () => toggleEntry(entry),
                      onTap: busy
                          ? null
                          : () {
                              if (selectionMode) {
                                toggleEntry(entry);
                              } else {
                                open(entry);
                              }
                            },
                    );
                  },
                ),
              ),
            ),
            const Divider(height: 1),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  if (selectionMode) ...[
                    Expanded(
                      child: TextButton.icon(
                        onPressed: busy ? null : download,
                        icon: const Icon(Icons.download),
                        label: const Text('Download'),
                      ),
                    ),
                    Expanded(
                      child: TextButton.icon(
                        onPressed: busy ? null : () => putClipboard(false),
                        icon: const Icon(Icons.copy),
                        label: const Text('Copy'),
                      ),
                    ),
                    Expanded(
                      child: TextButton.icon(
                        onPressed: busy ? null : selectedActions,
                        icon: const Icon(Icons.more_horiz),
                        label: const Text('More'),
                      ),
                    ),
                  ] else ...[
                    Expanded(child: Text('${shown.length} items')),
                    IconButton(
                      tooltip: 'Select all',
                      onPressed: busy
                          ? null
                          : () => setState(
                              () => selected.addAll(shown.map((e) => e.path)),
                            ),
                      icon: const Icon(Icons.select_all),
                    ),
                    IconButton(
                      tooltip: 'Transfer details',
                      onPressed: transferDetails,
                      icon: const Icon(Icons.receipt_long),
                    ),
                    FilledButton.icon(
                      onPressed: busy ? null : addMenu,
                      icon: const Icon(Icons.add),
                      label: const Text('Add'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void toggleEntry(RemoteEntry entry) => setState(() {
    if (!selected.add(entry.path)) selected.remove(entry.path);
  });
}
