import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter/material.dart';

import '../models/scan_result.dart';
import '../services/connection_service.dart';

class NetworkScanScreen extends StatefulWidget {
  final Future<void> Function(ScanResult result) onConnect;
  final Future<void> Function(ScanResult result) onSaveOnly;
  final Future<void> Function(ScanResult result) onSaveAndConnect;

  const NetworkScanScreen({
    super.key,
    required this.onConnect,
    required this.onSaveOnly,
    required this.onSaveAndConnect,
  });

  @override
  State<NetworkScanScreen> createState() => _NetworkScanScreenState();
}

class _NetworkScanScreenState extends State<NetworkScanScreen> {
  final ConnectionService _connectionService = ConnectionService.instance;

  StreamSubscription<void>? _connectionStateSubscription;

  final List<ScanResult> _scanResults = [];
  final Set<String> _foundIps = {};

  bool _isScanning = false;
  bool _isActionRunning = false;
  String _statusText = 'Ready to scan your local network.';

  bool get _isBusy => _isScanning || _isActionRunning;

  @override
  void initState() {
    super.initState();

    _connectionStateSubscription = _connectionService.stateChanges.listen((_) {
      if (!mounted) return;
      setState(() {});
    });

    unawaited(_scanNetwork());
  }

  @override
  void dispose() {
    _connectionStateSubscription?.cancel();
    super.dispose();
  }

  bool _isScanResultCurrentlyConnected(ScanResult scanResult) {
    if (!_connectionService.isConnected) {
      return false;
    }

    return _connectionService.connectedHost == scanResult.ip;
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

      final result = await client.run('test -d /media/fat && echo OK').timeout(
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

  Future<void> _scanSingleIp(String ip) async {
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

    if (_foundIps.contains(ip)) {
      return;
    }

    _foundIps.add(ip);

    if (!mounted) {
      return;
    }

    setState(() {
      _scanResults.add(
        ScanResult(
          ip: ip,
          name: 'MiSTer $ip',
        ),
      );
      _statusText = 'Found ${_scanResults.length} device(s).';
    });
  }

  Future<void> _scanNetwork() async {
    if (_isScanning) return;

    setState(() {
      _isScanning = true;
      _scanResults.clear();
      _foundIps.clear();
      _statusText = 'Scanning your local network...';
    });

    try {
      final subnets = await _getLocalSubnets();

      if (subnets.isEmpty) {
        if (!mounted) return;

        setState(() {
          _isScanning = false;
          _statusText = 'No valid local network detected.';
        });
        return;
      }

      for (final subnet in subnets) {
        final futures = <Future<void>>[];

        for (int i = 1; i <= 254; i++) {
          final ip = '$subnet.$i';
          futures.add(_scanSingleIp(ip));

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
        _statusText = _scanResults.isEmpty
            ? 'Scan complete, no MiSTer found.'
            : 'Scan complete, found ${_scanResults.length} device(s).';
      });
    } catch (e) {
      if (!mounted) {
        return;
      }

      setState(() {
        _isScanning = false;
        _statusText = 'Scan failed: $e';
      });
    }
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (_isBusy) return;

    setState(() {
      _isActionRunning = true;
    });

    try {
      await action();
    } finally {
      if (!mounted) return;
      setState(() {
        _isActionRunning = false;
      });
    }
  }

  Widget _buildResultCard(ScanResult result) {
    final isThisScanResultConnected = _isScanResultCurrentlyConnected(result);

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              result.name,
              style: const TextStyle(
                fontSize: 18,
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
                    backgroundColor:
                        isThisScanResultConnected ? Colors.green : null,
                    foregroundColor: Colors.white,
                    disabledBackgroundColor:
                        isThisScanResultConnected ? Colors.green : null,
                    disabledForegroundColor: Colors.white,
                  ),
                  onPressed: (_isBusy || isThisScanResultConnected)
                      ? null
                      : () => _runAction(() => widget.onConnect(result)),
                  child: Text(
                    isThisScanResultConnected ? 'Connected' : 'Connect',
                  ),
                ),
                OutlinedButton(
                  onPressed: _isBusy
                      ? null
                      : () => _runAction(() => widget.onSaveOnly(result)),
                  child: const Text('Save Only'),
                ),
                OutlinedButton(
                  onPressed: _isBusy
                      ? null
                      : () => _runAction(() => widget.onSaveAndConnect(result)),
                  child: const Text('Save & Connect'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Network Scan'),
        actions: [
          IconButton(
            onPressed: _isBusy ? null : _scanNetwork,
            icon: const Icon(Icons.refresh),
            tooltip: 'Scan Again',
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16.0),
        children: [
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Row(
                children: [
                  if (_isScanning)
                    const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    )
                  else
                    const Icon(Icons.manage_search),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(_statusText),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_scanResults.isEmpty)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Text(
                  _isScanning
                      ? 'Results will appear here as soon as a MiSTer is found.'
                      : 'No scan results to show.',
                ),
              ),
            )
          else
            ..._scanResults.map(_buildResultCard),
        ],
      ),
    );
  }
}
