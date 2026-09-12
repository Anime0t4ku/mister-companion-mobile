import 'package:flutter/material.dart';

import '../services/cloud_account_service.dart';

Future<ProfileConflictResolution?> showProfileSyncConflictDialog(
  BuildContext context,
  ProfileSyncConflict conflict,
  Set<String> reservedNames,
) async {
  final sameInitialName = conflict.local.name.trim().toLowerCase() ==
      conflict.cloud.name.trim().toLowerCase();
  final localName = TextEditingController(
    text: sameInitialName ? '${conflict.local.name} (Local)' : conflict.local.name,
  );
  final cloudName = TextEditingController(
    text: sameInitialName ? '${conflict.cloud.name} (Cloud)' : conflict.cloud.name,
  );
  String? validation;

  final result = await showDialog<ProfileConflictResolution>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) {
        bool validName(String value, {String? other}) {
          final normalized = value.trim().toLowerCase();
          if (normalized.isEmpty) return false;
          if (other != null && normalized == other.trim().toLowerCase()) return false;
          return !reservedNames.contains(normalized);
        }

        ProfileConflictResolution? make(String action) {
          final local = localName.text.trim();
          final cloud = cloudName.text.trim();
          if (action == 'use_local') {
            if (!validName(local)) {
              setState(() => validation = 'Choose a unique local profile name.');
              return null;
            }
          } else if (action == 'use_cloud') {
            if (!validName(cloud)) {
              setState(() => validation = 'Choose a unique cloud profile name.');
              return null;
            }
          } else {
            if (!validName(local, other: cloud) ||
                !validName(cloud, other: local)) {
              setState(() => validation = 'Both profiles need unique names.');
              return null;
            }
          }
          return ProfileConflictResolution(
            action: action,
            localName: local,
            cloudName: cloud,
          );
        }

        Widget profileCard(String title, String name, String ip, String username) {
          return Card(
            margin: const EdgeInsets.only(top: 8),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  Text('Name: $name'),
                  Text('IP: $ip'),
                  Text('Username: $username'),
                ],
              ),
            ),
          );
        }

        return AlertDialog(
          title: const Text('Resolve Profile Sync'),
          content: SizedBox(
            width: 480,
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(conflict.reason),
                  profileCard(
                    'Local profile',
                    conflict.local.name,
                    conflict.local.ip,
                    conflict.local.username,
                  ),
                  profileCard(
                    'Cloud profile',
                    conflict.cloud.name,
                    conflict.cloud.ip,
                    conflict.cloud.username,
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: localName,
                    decoration: const InputDecoration(
                      labelText: 'Local profile name',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: cloudName,
                    decoration: const InputDecoration(
                      labelText: 'Cloud profile name',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  if (validation != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      validation!,
                      style: TextStyle(color: Theme.of(context).colorScheme.error),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                final value = make('use_local');
                if (value != null) Navigator.pop(dialogContext, value);
              },
              child: const Text('Use Local Profile'),
            ),
            TextButton(
              onPressed: () {
                final value = make('use_cloud');
                if (value != null) Navigator.pop(dialogContext, value);
              },
              child: const Text('Use Cloud Profile'),
            ),
            FilledButton(
              onPressed: () {
                final value = make('keep_both');
                if (value != null) Navigator.pop(dialogContext, value);
              },
              child: const Text('Keep Both Profiles'),
            ),
          ],
        );
      },
    ),
  );

  localName.dispose();
  cloudName.dispose();
  return result;
}
