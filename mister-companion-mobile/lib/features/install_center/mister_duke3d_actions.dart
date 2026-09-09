import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../../services/connection_service.dart';

class MisterDuke3dStatus {
  final bool installed, updateAvailable, grpPresent;
  final String installedVersion, latestVersion, latestError;
  const MisterDuke3dStatus(this.installed, this.updateAvailable, this.grpPresent,
      this.installedVersion, this.latestVersion, this.latestError);
}

class MisterDuke3dActions {
  static const repo = 'neofreno/Mister_Duke3d';
  static const marker = '/media/fat/games/DUKE3D/.mister_companion_version';
  final ConnectionService connectionService;
  const MisterDuke3dActions({required this.connectionService});

  Future<Map<String, String>> _latest() async {
    final response = await http.get(Uri.parse('https://api.github.com/repos/$repo/releases/latest'), headers: const {'User-Agent': 'MiSTerCompanionMobile'});
    if (response.statusCode != 200) throw Exception('Could not check the latest MiSTer Duke3D release.');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    for (final asset in (data['assets'] as List? ?? const [])) {
      if (asset is! Map) continue;
      final name = (asset['name'] ?? '').toString();
      final match = RegExp(r'^Mister_duke3d_(\d{8})\.zip$', caseSensitive: false).firstMatch(name);
      if (match != null) return {'version': match.group(1)!, 'url': (asset['browser_download_url'] ?? '').toString()};
    }
    throw Exception('Could not find the MiSTer Duke3D release archive.');
  }

  Future<MisterDuke3dStatus> status({bool checkLatest = false}) async {
    final result = await connectionService.runCommand("test -f /media/fat/Mister_duke3d -a -f /media/fat/_Other/DUKE3D.rbf -a -f /media/fat/games/DUKE3D/bin/duke3d-mister && echo YES || echo NO; cat $marker 2>/dev/null; test -f /media/fat/games/DUKE3D/duke3d.grp && echo GRPYES || true");
    final lines = result.message.split(RegExp(r'\r?\n'));
    final installed = lines.any((e) => e.trim() == 'YES');
    final grp = lines.any((e) => e.trim() == 'GRPYES');
    final version = lines.skipWhile((e) => e.trim() != 'YES' && e.trim() != 'NO').skip(1).firstWhere((e) => e.trim().isNotEmpty && e.trim() != 'GRPYES', orElse: () => '').trim();
    var latest = '', error = '';
    if (checkLatest) { try { latest = (await _latest())['version'] ?? ''; } catch (e) { error = e.toString(); } }
    return MisterDuke3dStatus(installed, installed && latest.isNotEmpty && version != latest, grp, version, latest, error);
  }

  Future<StreamedCommandResult> installOrUpdate(void Function(String) log) async {
    try {
      final release = await _latest();
      final response = await http.get(Uri.parse(release['url']!), headers: const {'User-Agent': 'MiSTerCompanionMobile'});
      if (response.statusCode != 200) throw Exception('Download failed: HTTP ${response.statusCode}');
      final archive = ZipDecoder().decodeBytes(response.bodyBytes);
      final temp = await Directory.systemTemp.createTemp('mister_duke3d_');
      for (final entry in archive.files.where((e) => e.isFile)) {
        final relative = entry.name.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
        if (relative.contains('../') || relative.toLowerCase() == 'games/duke3d/duke3d.grp') continue;
        final file = File('${temp.path}/${relative.replaceAll('/', Platform.pathSeparator)}');
        await file.parent.create(recursive: true); await file.writeAsBytes(entry.content as List<int>);
        final uploaded = await connectionService.uploadFile(localPath: file.path, remotePath: '/media/fat/$relative', createDirectories: true);
        if (!uploaded.success) throw Exception(uploaded.message); log('Installed $relative');
      }
      await connectionService.runCommand('chmod +x /media/fat/Mister_duke3d /media/fat/games/DUKE3D/bin/duke3d-mister');
      await connectionService.uploadText(remotePath: marker, text: '${release['version']}\n', createDirectories: true);
      await _ensureIni();
      return const StreamedCommandResult(success: true, output: '', error: '');
    } catch (e) { return StreamedCommandResult(success: false, output: '', error: e.toString()); }
  }

  Future<void> _ensureIni() async {
    const block = '[DUKE3D]\nmain=Mister_duke3d\nvga_scaler=0\n\n[Mister_duke3d]\nmain=Mister_duke3d\nvga_scaler=0\n';
    final command = "touch /media/fat/MiSTer.ini; awk 'BEGIN{s=0} /^\\[/{s=(\$0==\"[DUKE3D]\" || \$0==\"[Mister_duke3d]\")} !s{print}' /media/fat/MiSTer.ini > /media/fat/MiSTer.ini.tmp && mv /media/fat/MiSTer.ini.tmp /media/fat/MiSTer.ini; cat <<'__MC_DUKE_EOF__' >> /media/fat/MiSTer.ini\n\n${block}__MC_DUKE_EOF__";
    final result = await connectionService.runCommand(command);
    if (!result.success) throw Exception('Could not update MiSTer.ini.');
  }

  Future<void> ensureIniForDownloader() => _ensureIni();

  Future<void> finishDownloaderInstall() async {
    await connectionService.runCommand(
      'mkdir -p /media/fat/games/DUKE3D; '
      'chmod +x /media/fat/Mister_duke3d '
      '/media/fat/games/DUKE3D/bin/duke3d-mister 2>/dev/null || true; '
      'rm -f $marker',
    );
  }

  Future<StreamedCommandResult> uploadGrp(String path, void Function(String) log) async {
    if (path.split(RegExp(r'[/\\]')).last.toLowerCase() != 'duke3d.grp') return const StreamedCommandResult(success: false, output: '', error: 'Select a file named DUKE3D.GRP.');
    final result = await connectionService.uploadFile(localPath: path, remotePath: '/media/fat/games/DUKE3D/duke3d.grp', createDirectories: true);
    if (result.success) log('Uploaded DUKE3D.GRP');
    return StreamedCommandResult(success: result.success, output: result.message, error: result.success ? '' : result.message);
  }

  Future<StreamedCommandResult> uninstall(void Function(String) log) async {
    log('Removing MiSTer Duke3D while preserving personal files in games/DUKE3D...');
    final command = "rm -f /media/fat/Mister_duke3d /media/fat/_Other/DUKE3D.rbf $marker; rm -rf /media/fat/games/DUKE3D/bin /media/fat/games/DUKE3D/lib; rm -f /media/fat/games/DUKE3D/README_INSTALL.txt; awk 'BEGIN{s=0} /^\\[/{s=(\$0==\"[DUKE3D]\" || \$0==\"[Mister_duke3d]\")} !s{print}' /media/fat/MiSTer.ini > /media/fat/MiSTer.ini.tmp && mv /media/fat/MiSTer.ini.tmp /media/fat/MiSTer.ini";
    final result = await connectionService.runCommand(command);
    return StreamedCommandResult(success: result.success, output: result.message, error: result.success ? '' : result.message);
  }
}
