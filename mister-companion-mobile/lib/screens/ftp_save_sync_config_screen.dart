import 'package:flutter/material.dart';

import '../services/connection_service.dart';

class FtpSaveSyncConfigScreen extends StatefulWidget {
  const FtpSaveSyncConfigScreen({super.key});

  @override
  State<FtpSaveSyncConfigScreen> createState() =>
      _FtpSaveSyncConfigScreenState();
}

class _FtpSaveSyncConfigScreenState extends State<FtpSaveSyncConfigScreen> {
  final ConnectionService _connectionService = ConnectionService.instance;

  final _hostController = TextEditingController();
  final _portController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _remoteBaseController = TextEditingController(text: '/');
  final _deviceNameController = TextEditingController();

  String _protocol = 'sftp';
  bool _syncSavestates = false;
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
    _hostController.dispose();
    _portController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _remoteBaseController.dispose();
    _deviceNameController.dispose();
    super.dispose();
  }

  bool get _isBusy => _isLoading || _isSaving;

  Future<void> _loadExistingConfig() async {
    setState(() {
      _isLoading = true;
    });

    final result = await _connectionService.runCommand(
      'cat /media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync.ini 2>/dev/null',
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

      final protocol = readValue('PROTOCOL').toLowerCase();
      _protocol = protocol == 'ftp' ? 'ftp' : 'sftp';

      _hostController.text = readValue('HOST');
      _portController.text = readValue('PORT');
      _usernameController.text = readValue('USERNAME');
      _passwordController.text = readValue('PASSWORD');

      final remoteBase = readValue('REMOTE_BASE');
      _remoteBaseController.text = remoteBase.isEmpty ? '/' : remoteBase;

      _deviceNameController.text = readValue('DEVICE_NAME');

      _syncSavestates =
          readValue('SYNC_SAVESTATES').toLowerCase() == 'true';
    } else {
      _portController.text = _protocol == 'sftp' ? '22' : '21';
    }

    if (!mounted) return;

    setState(() {
      _isLoading = false;
    });
  }

  void _updateDefaultPortForProtocol(String protocol) {
    final current = _portController.text.trim();
    if (current.isEmpty || current == '21' || current == '22') {
      _portController.text = protocol == 'sftp' ? '22' : '21';
    }
  }

  String _normalizeRemoteBase(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) return '/';
    if (trimmed.startsWith('/')) return trimmed;
    return '/$trimmed';
  }

  String _buildConfigText() {
    return [
      'PROTOCOL=$_protocol',
      'HOST=${_hostController.text.trim()}',
      'PORT=${_portController.text.trim()}',
      'USERNAME=${_usernameController.text.trim()}',
      'PASSWORD=${_passwordController.text}',
      'REMOTE_BASE=${_normalizeRemoteBase(_remoteBaseController.text)}',
      'DEVICE_NAME=${_deviceNameController.text.trim()}',
      '',
      'SYNC_SAVES=true',
      'SYNC_SAVESTATES=${_syncSavestates ? 'true' : 'false'}',
      'SYNC_INTERVAL=15',
      '',
      'SKIP_HOST_KEY_CHECK=true',
      'SKIP_TLS_VERIFY=false',
      'PAUSE_WHILE_CORE_RUNNING=true',
      '',
      'MIN_AGE_SECONDS=5',
      '',
    ].join('\n');
  }

  Future<void> _saveConfig() async {
    final host = _hostController.text.trim();
    final port = _portController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    final deviceName = _deviceNameController.text.trim();

    if (host.isEmpty ||
        port.isEmpty ||
        username.isEmpty ||
        password.isEmpty ||
        deviceName.isEmpty) {
      _showMessage(
        'Please fill in Host, Port, Username, Password, and Device Name.',
      );
      return;
    }

    if (int.tryParse(port) == null) {
      _showMessage('Port must be a valid number.');
      return;
    }

    setState(() {
      _isSaving = true;
    });

    final result = await _connectionService.uploadText(
      text: _buildConfigText(),
      remotePath: '/media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync.ini',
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
        title: const Text('Configure ftp_save_sync'),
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
                          'Configure the remote sync connection used by ftp_save_sync.\n'
                          'Remote Base is the working directory on the remote server.',
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          'Warning: syncing savestates may cause issues depending on the core or game.',
                        ),
                        const SizedBox(height: 16),
                        DropdownButtonFormField<String>(
                          value: _protocol,
                          decoration: _decoration('Protocol'),
                          items: const [
                            DropdownMenuItem(
                              value: 'sftp',
                              child: Text('SFTP (recommended)'),
                            ),
                            DropdownMenuItem(
                              value: 'ftp',
                              child: Text('FTP'),
                            ),
                          ],
                          onChanged: _isBusy
                              ? null
                              : (value) {
                                  if (value == null) return;
                                  setState(() {
                                    _protocol = value;
                                    _updateDefaultPortForProtocol(value);
                                  });
                                },
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _hostController,
                          enabled: !_isBusy,
                          decoration: _decoration('Host'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _portController,
                          enabled: !_isBusy,
                          keyboardType: TextInputType.number,
                          decoration: _decoration('Port'),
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
                          controller: _remoteBaseController,
                          enabled: !_isBusy,
                          decoration: _decoration('Remote Base'),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _deviceNameController,
                          enabled: !_isBusy,
                          decoration: _decoration('Device Name'),
                        ),
                        const SizedBox(height: 12),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          value: _syncSavestates,
                          onChanged: _isBusy
                              ? null
                              : (value) {
                                  setState(() {
                                    _syncSavestates = value;
                                  });
                                },
                          title: const Text('Sync savestates'),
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