import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../../services/connection_service.dart';

class MisterQuakeStatus {
  final bool installed;
  final bool updateAvailable;
  final String installedVersion;
  final String latestVersion;
  final String latestError;
  final bool pakPresent;

  const MisterQuakeStatus({required this.installed, required this.updateAvailable, required this.installedVersion, required this.latestVersion, required this.latestError, required this.pakPresent});
}

class MisterQuakeActions {
  static const repo = 'neofreno/Mister_Quake';
  static const marker = '/media/fat/games/quake/.mister_companion_version';
  final ConnectionService connectionService;

  const MisterQuakeActions({required this.connectionService});


  Future<Map<String, String>> _latest() async {
    final response = await http.get(Uri.parse('https://api.github.com/repos/$repo/releases/latest'), headers: const {'User-Agent': 'MiSTerCompanionMobile'});
    if (response.statusCode != 200) throw Exception('Could not check the latest MiSTer Quake release.');
    final data = jsonDecode(response.body) as Map<String, dynamic>;
    final tag = (data['tag_name'] ?? '').toString();
    for (final asset in (data['assets'] as List? ?? const [])) {
      if (asset is! Map) continue;
      final name = (asset['name'] ?? '').toString();
      final url = (asset['browser_download_url'] ?? '').toString();
      if (RegExp(r'^MiSTer_Quake_\d+\.zip$', caseSensitive: false).hasMatch(name)) return {'version': tag, 'url': url};
    }
    throw Exception('Could not find the MiSTer Quake release archive.');
  }

  Future<MisterQuakeStatus> status({bool checkLatest = false}) async {
    final result = await connectionService.runCommand("test -f /media/fat/MiSTer_Quake -a -f '/media/fat/_Other/Quake.rbf' -a -f /media/fat/games/quake/bin/quake-mister && echo YES || echo NO; cat $marker 2>/dev/null; test -f /media/fat/games/quake/id1/PAK0.PAK && echo PAKYES || true");
    final lines = result.message.split(RegExp(r'\r?\n'));
    final installed = lines.any((e) => e.trim() == 'YES');
    final pakPresent = lines.any((e) => e.trim() == 'PAKYES');
    final installedVersion = lines.skipWhile((e) => e.trim() != 'YES' && e.trim() != 'NO').skip(1).firstWhere((e) => e.trim().isNotEmpty && e.trim() != 'PAKYES', orElse: () => '').trim();
    var latestVersion = '';
    var latestError = '';
    if (checkLatest) {
      try { latestVersion = (await _latest())['version'] ?? ''; } catch (e) { latestError = e.toString(); }
    }
    return MisterQuakeStatus(installed: installed, updateAvailable: installed && latestVersion.isNotEmpty && installedVersion.isNotEmpty && latestVersion != installedVersion, installedVersion: installedVersion, latestVersion: latestVersion, latestError: latestError, pakPresent: pakPresent);
  }

  Future<StreamedCommandResult> installOrUpdate(void Function(String line) log) async {
    try {
      final release = await _latest();
      log('Downloading MiSTer Quake ${release['version']}...');
      final response = await http.get(Uri.parse(release['url']!), headers: const {'User-Agent': 'MiSTerCompanionMobile'});
      if (response.statusCode != 200) throw Exception('Download failed: HTTP ${response.statusCode}');
      final archive = ZipDecoder().decodeBytes(response.bodyBytes);
      final temp = await Directory.systemTemp.createTemp('mister_quake_');
      for (final entry in archive.files) {
        if (!entry.isFile) continue;
        final relative = entry.name.replaceAll('\\', '/');
        final file = File('${temp.path}${Platform.pathSeparator}${relative.replaceAll('/', Platform.pathSeparator)}');
        await file.parent.create(recursive: true);
        await file.writeAsBytes(entry.content as List<int>);
        final remote = '/media/fat/$relative';
        final upload = await connectionService.uploadFile(localPath: file.path, remotePath: remote, createDirectories: true);
        if (!upload.success) throw Exception(upload.message);
        log('Installed $relative');
      }
      await connectionService.uploadText(remotePath: marker, text: '${release['version']}\n', createDirectories: true);
      await _ensureIni();
      return const StreamedCommandResult(success: true, output: '', error: '');
    } catch (e) {
      return StreamedCommandResult(success: false, output: '', error: e.toString());
    }
  }

  Future<void> _ensureIni() async {
    const block = '[Quake]\nmain=MiSTer_Quake\nvga_scaler=0\n\n[MiSTer_Quake]\nmain=MiSTer_Quake\nvga_scaler=0\n';
    final command = "touch /media/fat/MiSTer.ini; grep -Fqx '[Quake]' /media/fat/MiSTer.ini || cat <<'__MC_QUAKE_EOF__' >> /media/fat/MiSTer.ini\n\n${block}__MC_QUAKE_EOF__";
    final result = await connectionService.runCommand(command);
    if (!result.success) throw Exception('Could not update MiSTer.ini.');
  }

  Future<void> ensureIniForDownloader() => _ensureIni();

  Future<void> finishDownloaderInstall() async {
    await connectionService.runCommand(
      'chmod +x /media/fat/MiSTer_Quake '
      '/media/fat/games/quake/bin/quake-mister 2>/dev/null || true; '
      'rm -f $marker',
    );
  }

  Future<StreamedCommandResult> uninstall(void Function(String line) log) async {
    log('Removing MiSTer Quake while preserving games/quake/id1...');
    final command = "rm -f /media/fat/MiSTer_Quake '/media/fat/_Other/Quake.rbf' $marker; rm -rf /media/fat/games/quake/bin; "
        "awk 'BEGIN{skip=0} /^\\[/{skip=(\$0==\"[Quake]\" || \$0==\"[MiSTer_Quake]\")} !skip{print}' /media/fat/MiSTer.ini > /media/fat/MiSTer.ini.tmp && mv /media/fat/MiSTer.ini.tmp /media/fat/MiSTer.ini";
    final result = await connectionService.runCommand(command);
    return StreamedCommandResult(success: result.success, output: result.message, error: result.success ? '' : result.message);
  }

  Future<StreamedCommandResult> uploadPaks(List<String> paths, void Function(String line) log) async {
    for (final path in paths) {
      final name = path.split(RegExp(r'[/\\]')).last.toUpperCase();
      if (name != 'PAK0.PAK' && name != 'PAK1.PAK') continue;
      final result = await connectionService.uploadFile(localPath: path, remotePath: '/media/fat/games/quake/id1/$name', createDirectories: true);
      if (!result.success) return StreamedCommandResult(success: false, output: '', error: result.message);
      log('Uploaded $name');
    }
    return const StreamedCommandResult(success: true, output: '', error: '');
  }
}
