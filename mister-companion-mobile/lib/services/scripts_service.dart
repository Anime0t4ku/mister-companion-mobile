import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import 'connection_service.dart';

class ScriptsService {
  static const String updateAllReleaseApi =
      'https://api.github.com/repos/theypsilon/Update_All_MiSTer/releases/latest';

  static const String zaparooReleaseApi =
      'https://api.github.com/repos/ZaparooProject/zaparoo-core/releases/latest';

  static const String defaultUpdateAllJson =
      '{"migration_version": 6, "theme": "Blue Installer", "mirror": "", "countdown_time": 15, "log_viewer": true, "use_settings_screen_theme_in_log_viewer": true, "autoreboot": true, "download_beta_cores": false, "names_region": "JP", "names_char_code": "CHAR18", "names_sort_code": "Common", "introduced_arcade_names_txt": true, "pocket_firmware_update": false, "pocket_backup": false, "timeline_after_logs": true, "overscan": "medium", "monochrome_ui": false}';

  static const String defaultDownloaderIni = '''
[distribution_mister]
db_url = https://raw.githubusercontent.com/MiSTer-devel/Distribution_MiSTer/main/db.json.zip

[jtcores]
db_url = https://raw.githubusercontent.com/jotego/jtcores_mister/main/jtbindb.json.zip

[Coin-OpCollection/Distribution-MiSTerFPGA]
db_url = https://raw.githubusercontent.com/Coin-OpCollection/Distribution-MiSTerFPGA/db/db.json.zip

[update_all_mister]
db_url = https://raw.githubusercontent.com/theypsilon/Update_All_MiSTer/db/update_all_db.json
''';

  static const String zaparooStartupBlock = r'''
# mrext/zaparoo
[[ -e /media/fat/Scripts/zaparoo.sh ]] && /media/fat/Scripts/zaparoo.sh -service $1
''';

  final ConnectionService _connectionService;

  ScriptsService(this._connectionService);

  Future<bool> isUpdateAllInitialized() async {
    final result = await _connectionService.runCommand(
      'test -f /media/fat/Scripts/.config/update_all/update_all.json && echo initialized || echo missing',
    );
    return result.success && result.message.trim() == 'initialized';
  }

  Future<bool> isZaparooServiceEnabled() async {
    final result = await _connectionService.runCommand(
      "grep 'mrext/zaparoo' /media/fat/linux/user-startup.sh 2>/dev/null && echo enabled || echo disabled",
    );
    return result.success && result.message.trim().endsWith('enabled');
  }

  Future<String> fetchLatestUpdateAllScriptUrl() async {
    final client = HttpClient();

    try {
      final request = await client.getUrl(Uri.parse(updateAllReleaseApi));
      request.headers.set(HttpHeaders.userAgentHeader, 'MiSTerCompanionMobile');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');

      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();

      if (response.statusCode != 200) {
        throw Exception('GitHub API returned ${response.statusCode}');
      }

      final data = json.decode(body);
      if (data is! Map<String, dynamic>) {
        throw Exception('Unexpected GitHub API response.');
      }

      final assets = data['assets'];
      if (assets is! List) {
        throw Exception('No release assets found.');
      }

      String? fallbackUrl;

      for (final asset in assets) {
        if (asset is! Map<String, dynamic>) continue;

        final name = asset['name'];
        final url = asset['browser_download_url'];

        if (name is! String || url is! String) continue;

        final lowerName = name.toLowerCase();

        if (lowerName == 'update_all.sh' ||
            lowerName.endsWith('/update_all.sh')) {
          return url;
        }

        if (lowerName.contains('update_all') && lowerName.endsWith('.sh')) {
          fallbackUrl ??= url;
        }
      }

      if (fallbackUrl != null) {
        return fallbackUrl;
      }

      throw Exception('Could not find update_all script asset.');
    } finally {
      client.close(force: true);
    }
  }

  Future<String> fetchLatestZaparooZipUrl() async {
    final client = HttpClient();

    try {
      final request = await client.getUrl(Uri.parse(zaparooReleaseApi));
      request.headers.set(HttpHeaders.userAgentHeader, 'MiSTerCompanionMobile');
      request.headers.set(HttpHeaders.acceptHeader, 'application/json');

      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();

      if (response.statusCode != 200) {
        throw Exception('GitHub API returned ${response.statusCode}');
      }

      final data = json.decode(body);
      if (data is! Map<String, dynamic>) {
        throw Exception('Unexpected GitHub API response.');
      }

      final assets = data['assets'];
      if (assets is! List) {
        throw Exception('No release assets found.');
      }

      for (final asset in assets) {
        if (asset is! Map<String, dynamic>) continue;

        final name = asset['name'];
        final url = asset['browser_download_url'];

        if (name is! String || url is! String) continue;

        final lowerName = name.toLowerCase();
        if (lowerName.contains('mister_arm') && lowerName.endsWith('.zip')) {
          return url;
        }
      }

      throw Exception('Could not find Zaparoo MiSTer ARM release zip.');
    } finally {
      client.close(force: true);
    }
  }

  Future<String> downloadFileToTemp({
    required String url,
    required String filename,
  }) async {
    final client = HttpClient();
    File? file;

    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.userAgentHeader, 'MiSTerCompanionMobile');
      request.headers.set(HttpHeaders.acceptHeader, '*/*');

      final response = await request.close();
      if (response.statusCode != 200) {
        throw Exception('Download failed with status ${response.statusCode}');
      }

      final tempDir = await Directory.systemTemp.createTemp(
        'mister_companion_',
      );
      file = File('${tempDir.path}${Platform.pathSeparator}$filename');

      final sink = file.openWrite();
      await response.pipe(sink);
      await sink.flush();
      await sink.close();

      return file.path;
    } finally {
      client.close(force: true);
    }
  }

  Future<String> extractZaparooScriptFromZip(String zipPath) async {
    final zipFile = File(zipPath);
    if (!await zipFile.exists()) {
      throw Exception('Downloaded Zaparoo zip was not found.');
    }

    final bytes = await zipFile.readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    for (final file in archive.files) {
      final name = file.name.replaceAll('\\', '/').toLowerCase();
      if (name.endsWith('/zaparoo.sh') || name == 'zaparoo.sh') {
        final tempDir = await Directory.systemTemp.createTemp(
          'mister_companion_zaparoo_',
        );
        final outPath = '${tempDir.path}${Platform.pathSeparator}zaparoo.sh';
        final outFile = File(outPath);
        final content = file.content;
        if (content is List<int>) {
          await outFile.writeAsBytes(content);
          return outPath;
        }
      }
    }

    throw Exception('Could not find zaparoo.sh inside the Zaparoo zip.');
  }

  Future<void> ensureUpdateAllBootstrap() async {
    final mkdirResult = await _connectionService.runCommand(
      'mkdir -p /media/fat/Scripts /media/fat/Scripts/.config/update_all',
    );
    if (!mkdirResult.success) {
      throw Exception('Could not prepare update_all folders.');
    }

    final jsonQuoted = defaultUpdateAllJson.replaceAll("'", r"'\''");
    final iniQuoted = defaultDownloaderIni.replaceAll("'", r"'\''");

    final jsonResult = await _connectionService.runCommand(
      "test -f /media/fat/Scripts/.config/update_all/update_all.json || printf '%s\n' '$jsonQuoted' > /media/fat/Scripts/.config/update_all/update_all.json",
    );
    if (!jsonResult.success) {
      throw Exception('Could not prepare update_all.json.');
    }

    final iniResult = await _connectionService.runCommand(
      "test -f /media/fat/downloader.ini || printf '%s\n' '$iniQuoted' > /media/fat/downloader.ini",
    );
    if (!iniResult.success) {
      throw Exception('Could not prepare downloader.ini.');
    }
  }
}