import 'package:flutter/material.dart';

import '../services/connection_service.dart';

class CifsMountConfigScreen extends StatefulWidget {
  const CifsMountConfigScreen({super.key});

  @override
  State<CifsMountConfigScreen> createState() => _CifsMountConfigScreenState();
}

class _CifsMountConfigScreenState extends State<CifsMountConfigScreen> {
  final ConnectionService _connectionService = ConnectionService.instance;

  final _serverController = TextEditingController();
  final _shareController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();

  bool _mountAtBoot = true;
  bool _isLoading = true;
  bool _isSaving = false;
  bool _isTesting = false;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _loadExistingConfig();
  }

  @override
  void dispose() {
    _serverController.dispose();
    _shareController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  bool get _isBusy => _isLoading || _isSaving || _isTesting;

  Future<void> _loadExistingConfig() async {
    setState(() {
      _isLoading = true;
    });

    final result = await _connectionService.runCommand(
      'cat /media/fat/Scripts/cifs_mount.ini 2>/dev/null',
    );

    if (result.success && result.message.trim().isNotEmpty) {
      final lines = result.message.split('\n');

      String readValue(String key) {
        for (final line in lines) {
          final trimmed = line.trim();
          if (!trimmed.startsWith('$key=')) continue;
          final value = trimmed.substring(key.length + 1).trim();
          if (value.startsWith('"') && value.endsWith('"') && value.length >= 2) {
            return value.substring(1, value.length - 1);
          }
          return value;
        }
        return '';
      }

      _serverController.text = readValue('SERVER');
      _shareController.text = readValue('SHARE');
      _usernameController.text = readValue('USERNAME');
      _passwordController.text = readValue('PASSWORD');
      _mountAtBoot = readValue('MOUNT_AT_BOOT').toLowerCase() != 'false';
    }

    if (!mounted) return;

    setState(() {
      _isLoading = false;
    });
  }

  String _escapeIniValue(String value) {
    return value.replaceAll('"', r'\"');
  }

  String _buildConfigText() {
    return [
      'SERVER="${_escapeIniValue(_serverController.text.trim())}"',
      'SHARE="${_escapeIniValue(_shareController.text.trim())}"',
      'USERNAME="${_escapeIniValue(_usernameController.text.trim())}"',
      'PASSWORD="${_escapeIniValue(_passwordController.text)}"',
      'LOCAL_DIR="cifs/games"',
      'MOUNT_AT_BOOT="${_mountAtBoot ? 'true' : 'false'}"',
      'SINGLE_CIFS_CONNECTION="true"',
      '',
    ].join('\n');
  }

  Future<void> _saveConfig() async {
    final server = _serverController.text.trim();
    final share = _shareController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    if (server.isEmpty || share.isEmpty || username.isEmpty || password.isEmpty) {
      _showMessage('Please fill in all fields.');
      return;
    }

    setState(() {
      _isSaving = true;
    });

    final result = await _connectionService.uploadText(
      text: _buildConfigText(),
      remotePath: '/media/fat/Scripts/cifs_mount.ini',
    );

    if (!mounted) return;

    setState(() {
      _isSaving = false;
    });

    if (result.success) {
      Navigator.of(context).pop(true);
    } else {
      _showMessage(result.message);
    }
  }

  Future<void> _testConnection() async {
    final server = _serverController.text.trim();
    final share = _shareController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    if (server.isEmpty || share.isEmpty || username.isEmpty || password.isEmpty) {
      _showMessage('Please fill in all fields before testing.');
      return;
    }

    setState(() {
      _isTesting = true;
    });

    final escapedPassword = password.replaceAll("'", r"'\''");
    final escapedUsername = username.replaceAll("'", r"'\''");

    final command =
        "mkdir -p /tmp/cifs_test && "
        "mount -t cifs //$server/$share /tmp/cifs_test "
        "-o username='$escapedUsername',password='$escapedPassword',vers=3.0 >/dev/null 2>&1 && "
        "umount /tmp/cifs_test >/dev/null 2>&1 && "
        "rmdir /tmp/cifs_test >/dev/null 2>&1 && "
        "echo success || "
        "(umount /tmp/cifs_test >/dev/null 2>&1; rmdir /tmp/cifs_test >/dev/null 2>&1; echo failed)";

    final result = await _connectionService.runCommand(command);

    if (!mounted) return;

    setState(() {
      _isTesting = false;
    });

    if (result.success && result.message.trim() == 'success') {
      _showMessage('Connection test succeeded.');
    } else {
      _showMessage('Connection test failed.');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  InputDecoration _decoration(String label) {
    return InputDecoration(
      labelText: label,
      border: const OutlineInputBorder(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewPadding.bottom;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Configure cifs_mount'),
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                      children: [
                        TextField(
                          controller: _serverController,
                          enabled: !_isBusy,
                          decoration: _decoration('Server'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _shareController,
                          enabled: !_isBusy,
                          decoration: _decoration('Share'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _usernameController,
                          enabled: !_isBusy,
                          decoration: _decoration('Username'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _passwordController,
                          enabled: !_isBusy,
                          obscureText: _obscurePassword,
                          decoration: _decoration('Password').copyWith(
                            suffixIcon: IconButton(
                              onPressed: _isBusy
                                  ? null
                                  : () {
                                      setState(() {
                                        _obscurePassword = !_obscurePassword;
                                      });
                                    },
                              icon: Icon(
                                _obscurePassword
                                    ? Icons.visibility
                                    : Icons.visibility_off,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _mountAtBoot,
                          onChanged: _isBusy
                              ? null
                              : (value) {
                                  setState(() {
                                    _mountAtBoot = value;
                                  });
                                },
                          title: const Text('Mount at boot'),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16,
                      16,
                      16 + bottomInset,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: OutlinedButton.icon(
                            onPressed: _isBusy ? null : _testConnection,
                            icon: _isTesting
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.wifi_find),
                            label: const Text('Test Connection'),
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          width: double.infinity,
                          child: FilledButton.icon(
                            onPressed: _isBusy ? null : _saveConfig,
                            icon: _isSaving
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(strokeWidth: 2),
                                  )
                                : const Icon(Icons.save),
                            label: const Text('Save Configuration'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}