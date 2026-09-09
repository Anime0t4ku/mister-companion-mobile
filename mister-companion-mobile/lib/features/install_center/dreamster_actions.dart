import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../../services/connection_service.dart';

class DreamsterStatus {
  final bool installed, updateAvailable, biosPresent;
  final String installedVersion, latestVersion, latestError;
  const DreamsterStatus(this.installed, this.updateAvailable, this.biosPresent,
      this.installedVersion, this.latestVersion, this.latestError);
}

class DreamsterActions {
  static const repo = 'skmp/DreamSTer';
  static const marker = '/media/fat/minicast/.mister_companion_manifest.json';
  final ConnectionService connectionService;
  const DreamsterActions({required this.connectionService});

  Future<Map<String, String>> _latest() async {
    final response = await http.get(Uri.parse('https://api.github.com/repos/$repo/releases'),
        headers: const {'User-Agent': 'MiSTerCompanionMobile'});
    if (response.statusCode != 200) throw Exception('Could not check the latest DreamSTer release.');
    for (final release in jsonDecode(response.body) as List) {
      if (release is! Map || release['draft'] == true) continue;
      for (final asset in (release['assets'] as List? ?? const [])) {
        if (asset is! Map) continue;
        final name = (asset['name'] ?? '').toString();
        final url = (asset['browser_download_url'] ?? '').toString();
        if (RegExp(r'^DreamSTer-.*\.zip$', caseSensitive: false).hasMatch(name)) {
          return {'version': (release['tag_name'] ?? release['name'] ?? '').toString(), 'url': url};
        }
      }
    }
    throw Exception('Could not find the DreamSTer release archive.');
  }

  Future<DreamsterStatus> status({bool checkLatest = false}) async {
    final result = await connectionService.runCommand(
        "test -f /media/fat/Scripts/DreamSTer.sh -a -f /media/fat/minicast/minicast.elf && echo YES || echo NO; "
        "test -f $marker && echo MANIFESTYES || echo MANIFESTNO; cat $marker 2>/dev/null; "
        "test -f /media/fat/games/Dreamcast/dc_boot.bin -a -f /media/fat/games/Dreamcast/dc_flash.bin && echo BIOSYES || true");
    final installed = result.message.split(RegExp(r'\r?\n')).any((e) => e.trim() == 'YES');
    final manifestPresent = result.message.contains('MANIFESTYES');
    final biosPresent = result.message.contains('BIOSYES');
    var installedVersion = '';
    if (manifestPresent) {
      try {
        final start = result.message.indexOf('{');
        final end = result.message.lastIndexOf('}');
        if (start >= 0 && end >= start) installedVersion = (jsonDecode(result.message.substring(start, end + 1))['installed_version'] ?? '').toString();
      } catch (_) {}
    }
    var latestVersion = '', latestError = '';
    if (checkLatest) {
      try { latestVersion = (await _latest())['version'] ?? ''; } catch (e) { latestError = e.toString(); }
    }
    final update = installed && (!manifestPresent || (latestVersion.isNotEmpty && installedVersion != latestVersion));
    return DreamsterStatus(installed, update, biosPresent, installedVersion, latestVersion, latestError);
  }

  Future<StreamedCommandResult> installOrUpdate(void Function(String) log) async {
    try {
      final release = await _latest();
      final response = await http.get(Uri.parse(release['url']!), headers: const {'User-Agent': 'MiSTerCompanionMobile'});
      if (response.statusCode != 200) throw Exception('Download failed: HTTP ${response.statusCode}');
      final archive = ZipDecoder().decodeBytes(response.bodyBytes);
      final temp = await Directory.systemTemp.createTemp('dreamster_');
      for (final entry in archive.files.where((e) => e.isFile)) {
        final relative = entry.name.replaceAll('\\', '/').replaceFirst(RegExp(r'^/+'), '');
        if (relative.contains('../')) throw Exception('Unsafe path in DreamSTer archive.');
        final file = File('${temp.path}/${relative.replaceAll('/', Platform.pathSeparator)}');
        await file.parent.create(recursive: true); await file.writeAsBytes(entry.content as List<int>);
        final uploaded = await connectionService.uploadFile(localPath: file.path, remotePath: '/media/fat/$relative', createDirectories: true);
        if (!uploaded.success) throw Exception(uploaded.message); log('Installed $relative');
      }
      await connectionService.runCommand("mkdir -p /media/fat/games/Dreamcast; chmod +x /media/fat/Scripts/DreamSTer.sh /media/fat/minicast/load_fpga_bitstream /media/fat/minicast/minicast.elf /media/fat/minicast/setup_hdmi");
      final manifest = jsonEncode({'schema_version': 1, 'id': 'dreamster', 'installed_version': release['version']});
      await connectionService.uploadText(remotePath: marker, text: '$manifest\n', createDirectories: true);
      return const StreamedCommandResult(success: true, output: '', error: '');
    } catch (e) { return StreamedCommandResult(success: false, output: '', error: e.toString()); }
  }

  Future<StreamedCommandResult> uploadBios(List<String> paths, void Function(String) log) async {
    for (final path in paths) {
      final name = path.split(RegExp(r'[/\\]')).last.toLowerCase();
      if (name != 'dc_boot.bin' && name != 'dc_flash.bin') continue;
      final result = await connectionService.uploadFile(localPath: path, remotePath: '/media/fat/games/Dreamcast/$name', createDirectories: true);
      if (!result.success) return StreamedCommandResult(success: false, output: '', error: result.message);
      log('Uploaded $name');
    }
    return const StreamedCommandResult(success: true, output: '', error: '');
  }

  Future<void> finishDownloaderInstall() async {
    await connectionService.runCommand(
      'mkdir -p /media/fat/games/Dreamcast; '
      'chmod +x /media/fat/Scripts/DreamSTer.sh '
      '/media/fat/minicast/load_fpga_bitstream '
      '/media/fat/minicast/minicast.elf '
      '/media/fat/minicast/setup_hdmi 2>/dev/null || true; '
      'rm -f $marker',
    );
  }

  Future<StreamedCommandResult> uninstall(void Function(String) log) async {
    log('Removing DreamSTer...');
    final result = await connectionService.runCommand('rm -f /media/fat/Scripts/DreamSTer.sh; rm -rf /media/fat/minicast');
    return StreamedCommandResult(success: result.success, output: result.message, error: result.success ? '' : result.message);
  }
}
