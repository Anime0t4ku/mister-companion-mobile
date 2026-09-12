import 'package:flutter/material.dart';

import '../models/mister_device.dart';

class EditDeviceScreen extends StatefulWidget {
  final MiSTerDevice? device;
  final String? initialName;
  final String? initialIp;
  final String? initialUsername;
  final String? initialPassword;

  const EditDeviceScreen({
    super.key,
    this.device,
    this.initialName,
    this.initialIp,
    this.initialUsername,
    this.initialPassword,
  });

  @override
  State<EditDeviceScreen> createState() => _EditDeviceScreenState();
}

class _EditDeviceScreenState extends State<EditDeviceScreen> {
  final _formKey = GlobalKey<FormState>();

  late final TextEditingController _nameController;
  late final TextEditingController _ipController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;

  bool get _isEditing => widget.device != null;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.device?.name ?? widget.initialName ?? '',
    );
    _ipController = TextEditingController(
      text: widget.device?.ip ?? widget.initialIp ?? '',
    );
    _usernameController = TextEditingController(
      text: widget.device?.username ?? widget.initialUsername ?? 'root',
    );
    _passwordController = TextEditingController(
      text: widget.device?.password ?? widget.initialPassword ?? '1',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _ipController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _save() {
    if (!_formKey.currentState!.validate()) {
      return;
    }

    final device = MiSTerDevice(
      name: _nameController.text.trim(),
      ip: _ipController.text.trim(),
      username: _usernameController.text.trim(),
      password: _passwordController.text,
      cloudItemId: widget.device?.cloudItemId ?? '',
    );

    Navigator.of(context).pop(device);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_isEditing ? 'Edit Device' : 'Add Device'),
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(16.0),
          children: [
            TextFormField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'Device Name',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Please enter a device name';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _ipController,
              decoration: const InputDecoration(
                labelText: 'IP Address',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Please enter an IP address';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _usernameController,
              decoration: const InputDecoration(
                labelText: 'Username',
                border: OutlineInputBorder(),
              ),
              validator: (value) {
                if (value == null || value.trim().isEmpty) {
                  return 'Please enter a username';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _passwordController,
              decoration: const InputDecoration(
                labelText: 'Password',
                border: OutlineInputBorder(),
              ),
              obscureText: true,
              validator: (value) {
                if (value == null || value.isEmpty) {
                  return 'Please enter a password';
                }
                return null;
              },
            ),
            const SizedBox(height: 12),
            const Text('Default MiSTer credentials are usually root / 1'),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _save,
              icon: const Icon(Icons.save),
              label: Text(_isEditing ? 'Save Changes' : 'Add Device'),
            ),
          ],
        ),
      ),
    );
  }
}