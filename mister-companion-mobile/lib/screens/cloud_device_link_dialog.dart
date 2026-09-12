import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/cloud_account_service.dart';

class CloudDeviceLinkDialog extends StatefulWidget {
  final CloudPairingSession pairing;

  const CloudDeviceLinkDialog({super.key, required this.pairing});

  @override
  State<CloudDeviceLinkDialog> createState() => _CloudDeviceLinkDialogState();
}

class _CloudDeviceLinkDialogState extends State<CloudDeviceLinkDialog> {
  Timer? _timer;
  int _remaining = 0;
  int _ticks = 0;
  bool _polling = false;
  bool _expired = false;
  String _message = 'Waiting for approval...';

  @override
  void initState() {
    super.initState();
    _remaining = widget.pairing.expiresIn;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _tick() async {
    if (!mounted || _expired) return;
    _remaining--;
    _ticks++;
    if (_remaining <= 0) {
      _timer?.cancel();
      setState(() {
        _remaining = 0;
        _expired = true;
        _message = 'Code expired.';
      });
      return;
    }
    if (mounted) setState(() {});
    if (_ticks % 2 != 0 || _polling) return;
    _polling = true;
    try {
      final status = await CloudAccountService.instance.pollLink(widget.pairing);
      if (!mounted) return;
      if (status == 'linked') {
        _timer?.cancel();
        Navigator.of(context).pop(true);
      } else if (status == 'expired' || status == 'revoked' || status == 'denied') {
        _timer?.cancel();
        setState(() {
          _expired = true;
          _message = status == 'denied' ? 'Link request denied.' : 'Code expired.';
        });
      }
    } catch (_) {
      if (mounted) setState(() => _message = 'Waiting for approval...');
    } finally {
      _polling = false;
    }
  }

  Future<void> _openCloud() async {
    final base = widget.pairing.verificationUrl;
    final separator = base.contains('?') ? '&' : '?';
    final uri = Uri.parse('$base${separator}code=${Uri.encodeQueryComponent(widget.pairing.userCode)}');
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  String get _time {
    final minutes = _remaining ~/ 60;
    final seconds = _remaining % 60;
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Link Companion Cloud'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Sign in with RetroAccount and approve this device using the code below.'),
          const SizedBox(height: 16),
          SelectableText(
            widget.pairing.userCode,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.headlineMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  letterSpacing: 3,
                ),
          ),
          const SizedBox(height: 8),
          Text(
            _expired ? _message : 'Code expires in $_time',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _expired ? null : _openCloud,
            icon: const Icon(Icons.open_in_new),
            label: const Text('Open Companion Cloud'),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: Text(_expired ? 'Close' : 'Cancel'),
        ),
      ],
    );
  }
}
