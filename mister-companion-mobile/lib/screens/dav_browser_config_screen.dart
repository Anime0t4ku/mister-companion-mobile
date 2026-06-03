import 'package:flutter/material.dart';

import '../services/connection_service.dart';

class DavBrowserConfigScreen extends StatefulWidget {
  const DavBrowserConfigScreen({super.key});

  @override
  State<DavBrowserConfigScreen> createState() => _DavBrowserConfigScreenState();
}

class _DavBrowserConfigScreenState extends State<DavBrowserConfigScreen> {
  final ConnectionService _connectionService = ConnectionService.instance;

  final _serverUrlController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _remotePathController = TextEditingController();

  bool _skipTlsVerify = true;
  bool _isLoading = true;
  bool _isSaving = false;
  bool _obscurePassword = true;

  @override
  void initState() {
    super.initState();
    _loadExistingConfig();
  }

  @override
  void dispose() {
    _serverUrlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _remotePathController.dispose();
    super.dispose();
  }

  bool get _isBusy => _isLoading || _isSaving;

  Future<void> _loadExistingConfig() async {
    setState(() {
      _isLoading = true;
    });

    final result = await _connectionService.runCommand(
      'cat /media/fat/Scripts/.config/dav_browser/dav_browser.ini 2>/dev/null',
    );

    if (result.success && result.message.trim().isNotEmpty) {
      final lines = result.message.split('\n');

      String readValue(String key) {
        for (final line in lines) {
          final trimmed = line.trim();
          if (!trimmed.startsWith('$key=')) continue;
          return trimmed.substring(key.length + 1).trim();
        }
        return '';
      }

      _serverUrlController.text = readValue('SERVER_URL');
      _usernameController.text = readValue('USERNAME');
      _passwordController.text = readValue('PASSWORD');
      _remotePathController.text = readValue('REMOTE_PATH');

      final skipTlsValue = readValue('SKIP_TLS_VERIFY').toLowerCase();
      _skipTlsVerify = skipTlsValue.isEmpty ? true : skipTlsValue == 'true';
    }

    if (!mounted) return;

    setState(() {
      _isLoading = false;
    });
  }

  String _normalizeRemotePath(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '';
    if (trimmed.startsWith('/')) return trimmed;
    return '/$trimmed';
  }

  String _buildConfigText() {
    return [
      'SERVER_URL=${_serverUrlController.text.trim()}',
      'USERNAME=${_usernameController.text.trim()}',
      'PASSWORD=${_passwordController.text}',
      'REMOTE_PATH=${_normalizeRemotePath(_remotePathController.text)}',
      'SKIP_TLS_VERIFY=${_skipTlsVerify ? 'true' : 'false'}',
      '',
    ].join('\n');
  }

  Future<void> _saveConfig() async {
    final serverUrl = _serverUrlController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;

    if (serverUrl.isEmpty || username.isEmpty || password.isEmpty) {
      _showMessage('Please fill in Server URL, Username, and Password.');
      return;
    }

    setState(() {
      _isSaving = true;
    });

    final result = await _connectionService.uploadText(
      text: _buildConfigText(),
      remotePath: '/media/fat/Scripts/.config/dav_browser/dav_browser.ini',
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
        title: const Text('Configure dav_browser'),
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
                        const Text(
                          'Configure the WebDAV connection used by DAV Browser.\n'
                          'Leave Remote Path empty to browse from the server root.',
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _serverUrlController,
                          enabled: !_isBusy,
                          decoration: _decoration('Server URL'),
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
                        TextField(
                          controller: _remotePathController,
                          enabled: !_isBusy,
                          decoration: _decoration('Remote Path'),
                        ),
                        const SizedBox(height: 12),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _skipTlsVerify,
                          onChanged: _isBusy
                              ? null
                              : (value) {
                                  setState(() {
                                    _skipTlsVerify = value;
                                  });
                                },
                          title: const Text('Skip TLS certificate verification'),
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
                    child: SizedBox(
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
                  ),
                ],
              ),
      ),
    );
  }
}