import 'package:flutter/material.dart';
import '../services/remote_service.dart';

String formatRemoteDaemonVersion(RemoteDaemonStatus status) {
  if (!status.installed) return 'Not Installed';
  final installed = status.version.trim().isEmpty
      ? 'Unknown'
      : status.version.trim();
  final latest = status.latestVersion.trim();
  if (status.needsUpdate)
    return latest.isEmpty
        ? '$installed, Update Available'
        : '$installed, Update Available ($latest)';
  return latest.isEmpty || latest == installed
      ? installed
      : '$installed, Latest $latest';
}

class RemoteDaemonStatusPanel extends StatelessWidget {
  const RemoteDaemonStatusPanel({
    super.key,
    required this.installed,
    required this.running,
    required this.startup,
    required this.version,
  });
  final String installed, running, startup, version;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Daemon Status', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          for (final row in [
            ('Installed', installed),
            ('Running', running),
            ('Start on boot', startup),
            ('Version', version),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 110, child: Text(row.$1)),
                  Expanded(
                    child: Text(
                      row.$2,
                      style: const TextStyle(fontWeight: FontWeight.w600),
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

class RemoteDaemonManagementPanel extends StatelessWidget {
  const RemoteDaemonManagementPanel({
    super.key,
    required this.status,
    required this.connected,
    required this.busy,
    required this.onRefresh,
    required this.onCommand,
    required this.onUninstall,
  });
  final RemoteDaemonStatus? status;
  final bool connected, busy;
  final VoidCallback onRefresh, onUninstall;
  final void Function(String) onCommand;
  @override
  Widget build(BuildContext context) {
    final installed = status?.installed == true,
        running = status?.running == true,
        scriptExists = status?.scriptExists == true,
        startupEnabled = status?.startupEnabled == true,
        needsUpdate = status?.needsUpdate == true;
    final canRefresh = connected && !busy;
    final canInstall = connected && !busy && (!installed || needsUpdate);
    final canManage =
        connected && !busy && installed && scriptExists && !needsUpdate;
    final canUninstall = connected && !busy && installed;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Daemon Management',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: canRefresh ? onRefresh : null,
                  child: const Text('Refresh'),
                ),
                FilledButton(
                  onPressed: canInstall ? () => onCommand('install') : null,
                  child: Text(installed ? 'Update' : 'Install'),
                ),
                FilledButton(
                  onPressed: canManage ? () => onCommand('start-stop') : null,
                  child: Text(running ? 'Stop Daemon' : 'Start Daemon'),
                ),
                FilledButton(
                  onPressed: canManage ? () => onCommand('toggle-boot') : null,
                  child: Text(
                    startupEnabled
                        ? 'Disable Start on Boot'
                        : 'Enable Start on Boot',
                  ),
                ),
                OutlinedButton(
                  onPressed: canUninstall ? onUninstall : null,
                  child: const Text('Uninstall'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
