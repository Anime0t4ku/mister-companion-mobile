import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';

import '../main.dart';
import '../models/mister_device.dart';
import '../models/scan_result.dart';
import '../services/config_repository.dart';
import '../services/connection_service.dart';
import '../widgets/device_card.dart';
import 'edit_device_screen.dart';
import 'save_device_name_screen.dart';

class ConnectionScreen extends StatefulWidget {
  const ConnectionScreen({super.key});

  @override
  State<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends State<ConnectionScreen> {
  static const int _tabIndex = 0;

  final ConfigRepository _repository = ConfigRepository();
  final ConnectionService _connectionService = ConnectionService.instance;

  StreamSubscription<void>? _connectionStateSubscription;

  List<MiSTerDevice> _devices = [];
  List<ScanResult> _scanResults = [];

  String? _lastConnected;
  bool _isLoading = true;
  bool _isConnecting = false;
  bool _isScanning = false;

  final TextEditingController _manualIpController = TextEditingController();
  final TextEditingController _manualUsernameController =
      TextEditingController(text: 'root');
  final TextEditingController _manualPasswordController =
      TextEditingController(text: '1');

  @override
  void initState() {
    super.initState();
    _loadConfig();

    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;
      setState(() {});
    });

    TabActivation.selectedIndex.addListener(_handleTabActivated);
  }

  @override
  void dispose() {
    TabActivation.selectedIndex.removeListener(_handleTabActivated);
    _connectionStateSubscription?.cancel();
    _manualIpController.dispose();
    _manualUsernameController.dispose();
    _manualPasswordController.dispose();
    super.dispose();
  }

  void _handleTabActivated() {
    if (!mounted) return;
    if (TabActivation.selectedIndex.value != _tabIndex) return;
    if (_isBusy) return;

    _loadConfig();
  }

  Future<void> _loadConfig() async {
    final config = await _repository.loadConfig();

    if (!mounted) return;

    setState(() {
      _devices = config.devices;
      _lastConnected = config.lastConnected;
      _isLoading = false;
    });
  }

  Future<void> _saveConfig() async {
    final config = AppConfig(
      devices: _devices,
      lastConnected: _lastConnected,
    );
    await _repository.saveConfig(config);
  }

  bool get _isBusy => _isConnecting || _isScanning;

  bool get _isConnected => _connectionService.isConnected;
  String? get _connectedName => _connectionService.connectedName;
  String? get _connectedHost => _connectionService.connectedHost;

  bool _isDeviceCurrentlyConnected(MiSTerDevice device) {
    if (!_isConnected) {
      return false;
    }

    return _connectedName == device.name || _connectedHost == device.ip;
  }

  bool _isManualTargetCurrentlyConnected() {
    if (!_isConnected) {
      return false;
    }

    final ip = _manualIpController.text.trim();
    if (ip.isEmpty) {
      return false;
    }

    return _connectedHost == ip;
  }

  bool _isScanResultCurrentlyConnected(ScanResult scanResult) {
    if (!_isConnected) {
      return false;
    }

    return _connectedHost == scanResult.ip;
  }

  bool _deviceNameExists(String name, {String? ignoreName}) {
    return _devices.any(
      (device) =>
          device.name.toLowerCase() == name.toLowerCase() &&
          device.name.toLowerCase() != ignoreName?.toLowerCase(),
    );
  }

  Future<String?> _askForDeviceName() async {
    return Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => const SaveDeviceNameScreen(),
      ),
    );
  }

  Future<void> _saveDeviceOnly(MiSTerDevice device) async {
    if (_deviceNameExists(device.name)) {
      _showMessage('Device name already exists.');
      return;
    }

    setState(() {
      _devices = [..._devices, device];
      _lastConnected = device.name;
    });

    await _saveConfig();
    _showMessage('Saved ${device.name}.');
  }

  Future<void> _saveAndConnectDevice(MiSTerDevice device) async {
    if (_deviceNameExists(device.name)) {
      _showMessage('Device name already exists.');
      return;
    }

    setState(() {
      _devices = [..._devices, device];
      _lastConnected = device.name;
    });

    await _saveConfig();
    await _connectToDevice(device);
  }

  Future<void> _createDeviceManuallyAndSave() async {
    final ip = _manualIpController.text.trim();
    final username = _manualUsernameController.text.trim();
    final password = _manualPasswordController.text;

    if (ip.isEmpty || username.isEmpty || password.isEmpty) {
      _showMessage('Please fill in IP address, username, and password.');
      return;
    }

    final deviceName = await _askForDeviceName();

    if (deviceName == null || deviceName.trim().isEmpty) {
      return;
    }

    final device = MiSTerDevice(
      name: deviceName.trim(),
      ip: ip,
      username: username,
      password: password,
    );

    await _saveDeviceOnly(device);
  }

  Future<void> _saveScannedDeviceOnly(ScanResult scanResult) async {
    final deviceName = await _askForDeviceName();

    if (deviceName == null || deviceName.trim().isEmpty) {
      return;
    }

    final device = MiSTerDevice(
      name: deviceName.trim(),
      ip: scanResult.ip,
      username: 'root',
      password: '1',
    );

    await _saveDeviceOnly(device);
  }

  Future<void> _saveScannedDeviceAndConnect(ScanResult scanResult) async {
    final deviceName = await _askForDeviceName();

    if (deviceName == null || deviceName.trim().isEmpty) {
      return;
    }

    final device = MiSTerDevice(
      name: deviceName.trim(),
      ip: scanResult.ip,
      username: 'root',
      password: '1',
    );

    await _saveAndConnectDevice(device);
  }

  Future<void> _editDevice(int index) async {
    final result = await Navigator.of(context).push<MiSTerDevice>(
      MaterialPageRoute(
        builder: (_) => EditDeviceScreen(device: _devices[index]),
      ),
    );

    if (result == null) {
      return;
    }

    final oldName = _devices[index].name;

    if (_deviceNameExists(result.name, ignoreName: oldName)) {
      _showMessage('Device name already exists.');
      return;
    }

    setState(() {
      _devices[index] = result;

      if (_lastConnected == oldName) {
        _lastConnected = result.name;
      }
    });

    await _saveConfig();
  }

  Future<void> _deleteDevice(int index) async {
    final device = _devices[index];

    final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('Delete Device'),
            content: Text('Delete "${device.name}"?'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(false),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(context).pop(true),
                child: const Text('Delete'),
              ),
            ],
          ),
        ) ??
        false;

    if (!confirmed) {
      return;
    }

    if (_connectionService.connectedName == device.name) {
      await _connectionService.disconnect();
    }

    setState(() {
      if (_lastConnected == device.name) {
        _lastConnected = null;
      }

      _devices.removeAt(index);
    });

    await _saveConfig();
  }

  Future<void> _connectToDevice(MiSTerDevice device) async {
    if (_isBusy) return;

    setState(() {
      _isConnecting = true;
    });

    final result = await _connectionService.connect(
      name: device.name,
      host: device.ip,
      username: device.username,
      password: device.password,
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _isConnecting = false;
      if (result.success) {
        _lastConnected = device.name;
      }
    });

    if (result.success) {
      await _saveConfig();
      _showMessage('Connected to ${device.name}.');
    } else {
      _showMessage(result.message);
    }
  }

  Future<void> _connectUsingManualFields() async {
    if (_isBusy) return;

    final ip = _manualIpController.text.trim();
    final username = _manualUsernameController.text.trim();
    final password = _manualPasswordController.text;

    if (ip.isEmpty || username.isEmpty || password.isEmpty) {
      _showMessage('Please fill in IP address, username, and password.');
      return;
    }

    setState(() {
      _isConnecting = true;
    });

    final result = await _connectionService.connect(
      name: 'Manual Connection',
      host: ip,
      username: username,
      password: password,
    );

    if (!mounted) {
      return;
    }

    setState(() {
      _isConnecting = false;
      if (result.success) {
        _lastConnected = null;
      }
    });

    _showMessage(
      result.success ? 'Connected manually to $ip.' : result.message,
    );
  }

  Future<void> _saveAndConnectFromManualFields() async {
    if (_isBusy) return;

    final ip = _manualIpController.text.trim();
    final username = _manualUsernameController.text.trim();
    final password = _manualPasswordController.text;

    if (ip.isEmpty || username.isEmpty || password.isEmpty) {
      _showMessage('Please fill in IP address, username, and password.');
      return;
    }

    final deviceName = await _askForDeviceName();

    if (deviceName == null || deviceName.trim().isEmpty) {
      return;
    }

    final device = MiSTerDevice(
      name: deviceName.trim(),
      ip: ip,
      username: username,
      password: password,
    );

    await _saveAndConnectDevice(device);
  }

  Future<void> _connectScannedResult(ScanResult scanResult) async {
    if (_isBusy) return;

    final device = MiSTerDevice(
      name: scanResult.name,
      ip: scanResult.ip,
      username: 'root',
      password: '1',
    );

    await _connectToDevice(device);
  }

  Future<void> _disconnect() async {
    if (!_connectionService.isConnected) {
      _showMessage('No device is currently connected.');
      return;
    }

    final previousName =
        _connectionService.connectedName ?? _connectionService.connectedHost;

    await _connectionService.disconnect();

    if (!mounted) {
      return;
    }

    setState(() {});

    _showMessage('Disconnected from ${previousName ?? 'device'}.');
  }

  Future<List<String>> _getLocalSubnets() async {
    final interfaces = await NetworkInterface.list(
      includeLoopback: false,
      type: InternetAddressType.IPv4,
    );

    final subnets = <String>{};

    for (final interface in interfaces) {
      final name = interface.name.toLowerCase();

      if (name.contains('vpn') ||
          name.contains('docker') ||
          name.contains('virtual') ||
          name.contains('vmware') ||
          name.contains('loopback') ||
          name.contains('hamachi') ||
          name.contains('tailscale')) {
        continue;
      }

      for (final addr in interface.addresses) {
        final ip = addr.address;

        if (ip.startsWith('127.')) {
          continue;
        }

        final parts = ip.split('.');
        if (parts.length != 4) {
          continue;
        }

        subnets.add('${parts[0]}.${parts[1]}.${parts[2]}');
      }
    }

    return subnets.toList();
  }

  Future<bool> _isPort22Open(String ip) async {
    Socket? socket;

    try {
      socket = await Socket.connect(
        ip,
        22,
        timeout: const Duration(milliseconds: 450),
      );
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        await socket?.close();
      } catch (_) {}
    }
  }

  Future<bool> _verifyMiSTer(String ip) async {
    SSHClient? client;

    try {
      final socket = await SSHSocket.connect(
        ip,
        22,
      ).timeout(const Duration(milliseconds: 700));

      client = SSHClient(
        socket,
        username: 'root',
        onPasswordRequest: () => '1',
      );

      final result =
          await client.run('test -d /media/fat && echo OK').timeout(
                const Duration(milliseconds: 1200),
              );

      final output = utf8.decode(result).trim();
      return output == 'OK';
    } catch (_) {
      return false;
    } finally {
      try {
        client?.close();
        await client?.done;
      } catch (_) {}
    }
  }

  Future<void> _scanSingleIp(
    String ip,
    Set<String> foundIps,
    List<ScanResult> results,
  ) async {
    if (!mounted) {
      return;
    }

    final portOpen = await _isPort22Open(ip);
    if (!portOpen) {
      return;
    }

    final isMiSTer = await _verifyMiSTer(ip);
    if (!isMiSTer) {
      return;
    }

    if (foundIps.contains(ip)) {
      return;
    }

    foundIps.add(ip);

    if (!mounted) {
      return;
    }

    setState(() {
      results.add(
        ScanResult(
          ip: ip,
          name: 'MiSTer $ip',
        ),
      );
      _scanResults = List<ScanResult>.from(results);
    });
  }

  Future<void> _scanNetwork() async {
    if (_isBusy) return;

    setState(() {
      _isScanning = true;
      _scanResults = [];
    });

    try {
      final subnets = await _getLocalSubnets();

      if (subnets.isEmpty) {
        if (!mounted) return;

        setState(() {
          _isScanning = false;
        });

        _showMessage('No valid local network detected.');
        return;
      }

      final foundIps = <String>{};
      final results = <ScanResult>[];

      for (final subnet in subnets) {
        final futures = <Future<void>>[];

        for (int i = 1; i <= 254; i++) {
          final ip = '$subnet.$i';
          futures.add(_scanSingleIp(ip, foundIps, results));

          if (futures.length >= 64) {
            await Future.wait(futures);
            futures.clear();
          }
        }

        if (futures.isNotEmpty) {
          await Future.wait(futures);
        }
      }

      if (!mounted) {
        return;
      }

      setState(() {
        _isScanning = false;
      });

      if (_scanResults.isEmpty) {
        _showMessage('Scan complete, no MiSTer found.');
      } else {
        _showMessage('Scan complete, found ${_scanResults.length} device(s).');
      }
    } catch (e) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isScanning = false;
      });

      _showMessage('Scan failed: $e');
    }
  }

  void _showMessage(String message) {
    if (!mounted) {
      return;
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Center(
        child: CircularProgressIndicator(),
      );
    }

    final theme = Theme.of(context);
    final bool isConnected = _isConnected;
    final String? connectedName = _connectedName;
    final String? connectedHost = _connectedHost;
    final bool manualTargetConnected = _isManualTargetCurrentlyConnected();

    return ListView(
      padding: const EdgeInsets.all(16.0),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16.0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isConnected ? Icons.link : Icons.link_off,
                    ),
                    const SizedBox(width: 12),
                    const Expanded(
                      child: Text(
                        'Connection Status',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    if (_isConnecting)
                      const SizedBox(
                        width: 28,
                        height: 28,
                        child: CircularProgressIndicator(strokeWidth: 3),
                      )
                    else
                      Chip(
                        label: Text(
                          isConnected ? 'Connected' : 'Disconnected',
                          style: const TextStyle(color: Colors.white),
                        ),
                        backgroundColor: isConnected
                            ? Colors.green
                            : theme.colorScheme.primary,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  isConnected
                      ? 'Connected to: ${connectedName ?? connectedHost ?? 'Unknown'}'
                      : 'Disconnected',
                ),
                if (_lastConnected != null && !isConnected) ...[
                  const SizedBox(height: 4),
                  Text('Last connected: $_lastConnected'),
                ],
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: isConnected ? _disconnect : null,
                      icon: const Icon(Icons.link_off),
                      label: const Text('Disconnect'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          child: Theme(
            data: Theme.of(context).copyWith(
              dividerColor: Colors.transparent,
            ),
            child: ExpansionTile(
              initiallyExpanded: false,
              leading: const Icon(Icons.devices),
              title: const Text(
                'Saved Devices',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: const Text(
                'Tap to view your saved MiSTer systems.',
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                const SizedBox(height: 8),
                if (_devices.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8.0),
                    child: Text(
                      'No saved devices yet.',
                      style: Theme.of(context).textTheme.bodyMedium,
                    ),
                  )
                else
                  ..._devices.asMap().entries.map((entry) {
                    final device = entry.value;
                    final isThisDeviceConnected =
                        _isDeviceCurrentlyConnected(device);

                    return DeviceCard(
                      name: device.name,
                      ipAddress: device.ip,
                      status: isThisDeviceConnected ? 'Connected' : 'Saved',
                      onConnect: (_isBusy || isThisDeviceConnected)
                          ? null
                          : () => _connectToDevice(device),
                      onEdit: _isBusy ? null : () => _editDevice(entry.key),
                      onDelete: _isBusy ? null : () => _deleteDevice(entry.key),
                    );
                  }),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Theme(
            data: Theme.of(context).copyWith(
              dividerColor: Colors.transparent,
            ),
            child: ExpansionTile(
              initiallyExpanded: false,
              leading: const Icon(Icons.add_link),
              title: const Text(
                'Connect a New Device',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.bold,
                ),
              ),
              subtitle: const Text(
                'Enter details manually or scan your network.',
              ),
              childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
              children: [
                const SizedBox(height: 8),
                TextField(
                  controller: _manualIpController,
                  decoration: const InputDecoration(
                    labelText: 'IP Address',
                    border: OutlineInputBorder(),
                  ),
                  enabled: !_isBusy,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _manualUsernameController,
                  decoration: const InputDecoration(
                    labelText: 'Username',
                    border: OutlineInputBorder(),
                  ),
                  enabled: !_isBusy,
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _manualPasswordController,
                  decoration: const InputDecoration(
                    labelText: 'Password',
                    border: OutlineInputBorder(),
                  ),
                  obscureText: true,
                  enabled: !_isBusy,
                ),
                const SizedBox(height: 8),
                const Text('Default credentials: root / 1'),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton(
                      onPressed: _isBusy ? null : _scanNetwork,
                      child: Text(_isScanning ? 'Scanning...' : 'Scan Network'),
                    ),
                    FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: manualTargetConnected ? Colors.green : null,
                        foregroundColor: Colors.white,
                        disabledBackgroundColor: manualTargetConnected
                            ? Colors.green
                            : null,
                        disabledForegroundColor: Colors.white,
                      ),
                      onPressed: (_isBusy || manualTargetConnected)
                          ? null
                          : _connectUsingManualFields,
                      child: Text(
                        manualTargetConnected ? 'Connected' : 'Connect',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _isBusy ? null : _createDeviceManuallyAndSave,
                      child: const Text('Save Only'),
                    ),
                    OutlinedButton(
                      onPressed: _isBusy ? null : _saveAndConnectFromManualFields,
                      child: const Text('Save & Connect'),
                    ),
                  ],
                ),
                if (_scanResults.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  const Text(
                    'Scan Results',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ..._scanResults.map((result) {
                    final isThisScanResultConnected =
                        _isScanResultCurrentlyConnected(result);

                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(12.0),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              result.name,
                              style: const TextStyle(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(result.ip),
                            const SizedBox(height: 12),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: isThisScanResultConnected
                                        ? Colors.green
                                        : null,
                                    foregroundColor: Colors.white,
                                    disabledBackgroundColor:
                                        isThisScanResultConnected
                                        ? Colors.green
                                        : null,
                                    disabledForegroundColor: Colors.white,
                                  ),
                                  onPressed:
                                      (_isBusy || isThisScanResultConnected)
                                          ? null
                                          : () => _connectScannedResult(result),
                                  child: Text(
                                    isThisScanResultConnected
                                        ? 'Connected'
                                        : 'Connect',
                                  ),
                                ),
                                OutlinedButton(
                                  onPressed: _isBusy
                                      ? null
                                      : () => _saveScannedDeviceOnly(result),
                                  child: const Text('Save Only'),
                                ),
                                OutlinedButton(
                                  onPressed: _isBusy
                                      ? null
                                      : () =>
                                          _saveScannedDeviceAndConnect(result),
                                  child: const Text('Save & Connect'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }
}