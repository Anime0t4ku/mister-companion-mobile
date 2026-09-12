import 'package:flutter/material.dart';

import '../models/update_all_extra_source.dart';
import '../services/cloud_account_service.dart';

Future<UpdateAllSourceConflictResolution?> showUpdateAllSourceSyncConflictDialog(
  BuildContext context,
  UpdateAllSourceSyncConflict conflict,
) {
  Widget sourceDetails(BuildContext context, String title, UpdateAllExtraSource source) {
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 6),
            Text('Name: ${source.displayName}'),
            Text('Database ID: ${source.databaseId}'),
            Text('URL: ${source.databaseUrl}'),
          ],
        ),
      ),
    );
  }

  return showDialog<UpdateAllSourceConflictResolution>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AlertDialog(
      title: const Text('Resolve Custom Source Sync'),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(conflict.reason),
              sourceDetails(context, 'Local source', conflict.local),
              sourceDetails(context, 'Cloud source', conflict.cloud),
              const SizedBox(height: 10),
              const Text(
                'Enabled/disabled state is specific to each MiSTer and is not synced.',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(
            dialogContext,
            const UpdateAllSourceConflictResolution('keep_local'),
          ),
          child: const Text('Keep Local'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(
            dialogContext,
            const UpdateAllSourceConflictResolution('keep_cloud'),
          ),
          child: const Text('Keep Cloud'),
        ),
      ],
    ),
  );
}
