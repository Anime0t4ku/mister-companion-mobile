import 'dart:convert';

import 'package:flutter/material.dart';

import '../services/connection_service.dart';

const String _smbPath = '/media/fat/Scripts/.config/MiSTerHiFi/smb.json';

class MisterHiFiSmbScreen extends StatefulWidget {
  final ConnectionService connectionService;

  const MisterHiFiSmbScreen({super.key, required this.connectionService});

  @override
  State<MisterHiFiSmbScreen> createState() => _MisterHiFiSmbScreenState();
}

class _MisterHiFiSmbScreenState extends State<MisterHiFiSmbScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _shares = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  String _quote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final result = await widget.connectionService.runCommand(
        'cat ${_quote(_smbPath)} 2>/dev/null',
      );
      final values = <Map<String, dynamic>>[];
      if (result.message.trim().isNotEmpty) {
        final decoded = jsonDecode(result.message);
        if (decoded is Map && decoded['shares'] is List) {
          for (final value in (decoded['shares'] as List).whereType<Map>()) {
            values.add(Map<String, dynamic>.from(value));
          }
        }
      }
      if (mounted) setState(() => _shares = values);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveAll() async {
    final result = await widget.connectionService.uploadBytesBatch(
      items: [
        BatchUploadItem(
          remotePath: _smbPath,
          bytes: utf8.encode(
            const JsonEncoder.withIndent('  ').convert({'shares': _shares}),
          ),
        ),
      ],
    );
    if (!result.success) throw Exception(result.errors.join('\n'));
  }

  Future<void> _edit([int? index]) async {
    final value = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) => _SmbShareEditorScreen(
          connectionService: widget.connectionService,
          initial: index == null ? null : _shares[index],
        ),
      ),
    );
    if (value == null || !mounted) return;
    setState(() {
      if (index == null) {
        _shares.add(value);
      } else {
        _shares[index] = value;
      }
    });
    try {
      await _saveAll();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  Future<void> _delete(int index) async {
    final yes = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Delete SMB Share?'),
            content: Text('Remove "${_displayName(_shares[index])}"?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
            ],
          ),
        ) ??
        false;
    if (!yes) return;
    final old = List<Map<String, dynamic>>.from(_shares);
    setState(() => _shares.removeAt(index));
    try {
      await _saveAll();
    } catch (e) {
      setState(() => _shares = old);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    }
  }

  String _displayName(Map<String, dynamic> share) {
    final name = (share['name'] ?? '').toString().trim();
    if (name.isNotEmpty) return name;
    return '${share['server'] ?? ''}/${share['share'] ?? ''}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('MiSTer Hi-Fi SMB Shares')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _loading ? null : () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('Add SMB Share'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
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
            if (!_loading && _shares.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 64, horizontal: 24),
                child: Center(
                  child: Text(
                    'No SMB shares configured.\nTap Add SMB Share to create one.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            for (var i = 0; i < _shares.length; i++)
              Card(
                child: ListTile(
                  title: Text(_displayName(_shares[i])),
                  subtitle: Text(
                    '${_shares[i]['server'] ?? ''}/${_shares[i]['share'] ?? ''}'
                    '${(_shares[i]['path'] ?? '').toString().trim().isEmpty ? '' : '/${_shares[i]['path']}'}',
                  ),
                  onTap: () => _edit(i),
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) {
                      if (value == 'edit') _edit(i);
                      if (value == 'delete') _delete(i);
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

class _SmbShareEditorScreen extends StatefulWidget {
  final ConnectionService connectionService;
  final Map<String, dynamic>? initial;

  const _SmbShareEditorScreen({
    required this.connectionService,
    required this.initial,
  });

  @override
  State<_SmbShareEditorScreen> createState() => _SmbShareEditorScreenState();
}

class _SmbShareEditorScreenState extends State<_SmbShareEditorScreen> {
  late final TextEditingController _name;
  late final TextEditingController _server;
  late final TextEditingController _share;
  late final TextEditingController _path;
  late final TextEditingController _username;
  late final TextEditingController _password;
  late bool _guest;
  bool _testing = false;

  @override
  void initState() {
    super.initState();
    final value = widget.initial ?? const <String, dynamic>{};
    _name = TextEditingController(text: (value['name'] ?? '').toString());
    _server = TextEditingController(text: (value['server'] ?? '').toString());
    _share = TextEditingController(text: (value['share'] ?? '').toString());
    _path = TextEditingController(text: (value['path'] ?? '').toString());
    _username = TextEditingController(text: (value['username'] ?? '').toString());
    _password = TextEditingController(text: (value['password'] ?? '').toString());
    _guest = value['guest'] == true;
  }

  @override
  void dispose() {
    _name.dispose();
    _server.dispose();
    _share.dispose();
    _path.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  String _quote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

  Map<String, dynamic>? _value({bool showErrors = true}) {
    final server = _server.text.trim();
    final share = _share.text.trim();
    if (server.isEmpty || share.isEmpty) {
      if (showErrors) _message('Server and Share are required.');
      return null;
    }
    if (!_guest && _username.text.trim().isEmpty) {
      if (showErrors) _message('Username is required unless Guest access is enabled.');
      return null;
    }
    return {
      'name': _name.text.trim(),
      'server': server,
      'share': share,
      'path': _path.text.trim(),
      'username': _guest ? '' : _username.text.trim(),
      'password': _guest ? '' : _password.text,
      'guest': _guest,
    };
  }

  Future<void> _test() async {
    final value = _value();
    if (value == null) return;
    setState(() => _testing = true);
    try {
      final server = value['server'].toString();
      final share = value['share'].toString();
      final subPath = value['path'].toString().trim().replaceFirst(RegExp(r'^/+'), '');
      const mount = '/tmp/mistercompanion-smb-test';
      final commands = <String>[
        'umount ${_quote(mount)} >/dev/null 2>&1 || true',
        'rm -rf ${_quote(mount)}',
        'mkdir -p ${_quote(mount)}',
      ];
      String auth;
      if (value['guest'] == true) {
        auth = 'guest';
      } else {
        const credentials = '/tmp/mistercompanion-smb-test.credentials';
        final usernameLine = 'username=${value['username']}';
        final passwordLine = 'password=${value['password']}';
        commands.add(
          "printf '%s\\n' ${_quote(usernameLine)} ${_quote(passwordLine)} > ${_quote(credentials)}",
        );
        commands.add('chmod 600 ${_quote(credentials)}');
        auth = 'credentials=$credentials';
      }
      final target = '//$server/$share';
      final pathCheck = subPath.isEmpty
          ? 'echo OK'
          : '[ -d ${_quote('$mount/$subPath')} ] && echo OK || echo PATH_MISSING';
      commands.add(
        "ok=0; for v in 3.0 2.1 2.0 default 1.0; do "
        "opts='ro,$auth'; [ \"\$v\" = default ] || opts=\"\$opts,vers=\$v\"; "
        "if mount -t cifs ${_quote(target)} ${_quote(mount)} -o \"\$opts\" >/dev/null 2>&1; then ok=1; break; fi; "
        "done; "
        "if [ \"\$ok\" -eq 1 ]; then $pathCheck; else echo FAILED; fi; "
        "umount ${_quote(mount)} >/dev/null 2>&1 || true; "
        "rm -rf ${_quote(mount)} /tmp/mistercompanion-smb-test.credentials",
      );
      final result = await widget.connectionService.runCommand(commands.join('; '));
      final text = result.message.trim();
      if (text.contains('OK')) {
        _message('Connection successful.');
      } else if (text.contains('PATH_MISSING')) {
        _message('Share connected, but the optional path was not found.');
      } else {
        _message('Unable to connect to the SMB share.');
      }
    } catch (e) {
      _message(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _testing = false);
    }
  }

  void _message(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  void _save() {
    final value = _value();
    if (value != null) Navigator.pop(context, value);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(widget.initial == null ? 'Add SMB Share' : 'Edit SMB Share')),
      bottomNavigationBar: SafeArea(
        minimum: const EdgeInsets.all(12),
        child: FilledButton(onPressed: _save, child: const Text('Save Share')),
      ),
      body: ListView(
        padding: const EdgeInsets.all(12),
        children: [
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name (optional)', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _server, decoration: const InputDecoration(labelText: 'Server', hintText: '192.168.1.100 or hostname', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(controller: _share, decoration: const InputDecoration(labelText: 'Share', border: OutlineInputBorder())),
          const SizedBox(height: 12),
          TextField(
            controller: _path,
            decoration: const InputDecoration(
              labelText: 'Path (optional)',
              helperText: 'Leave blank to use the root of the share.',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Guest access'),
            value: _guest,
            onChanged: (value) => setState(() => _guest = value),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _username,
            enabled: !_guest,
            decoration: const InputDecoration(labelText: 'Username', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _password,
            enabled: !_guest,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Password', border: OutlineInputBorder()),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _testing ? null : _test,
            icon: const Icon(Icons.network_check),
            label: Text(_testing ? 'Testing...' : 'Test Connection'),
          ),
        ],
      ),
    );
  }
}
