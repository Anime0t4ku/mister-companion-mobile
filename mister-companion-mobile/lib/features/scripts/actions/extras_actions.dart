import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;

import '../../../services/connection_service.dart';

typedef ExtraLogCallback = void Function(String line);

Map<String, String> _githubHtmlHeaders() {
  return const {
    'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
    'User-Agent': 'MiSTerCompanionMobile',
  };
}

String _latestTagFromGitHubUrl(String url, String repo) {
  final uri = Uri.tryParse(url);
  if (uri == null) return '';

  final segments = uri.pathSegments;
  if (segments.length < 5) return '';
  if (segments[0].toLowerCase() != repo.split('/')[0].toLowerCase()) return '';
  if (segments[1].toLowerCase() != repo.split('/')[1].toLowerCase()) return '';

  final releasesIndex = segments.indexOf('releases');
  if (releasesIndex < 0 || releasesIndex + 2 >= segments.length) return '';
  if (segments[releasesIndex + 1] != 'tag') return '';

  return Uri.decodeComponent(segments[releasesIndex + 2]).trim();
}

Future<String> _resolveLatestGitHubTag(String repo) async {
  final latestUrl = Uri.parse('https://github.com/$repo/releases/latest');
  final client = http.Client();

  try {
    final request = http.Request('GET', latestUrl)
      ..followRedirects = false
      ..headers.addAll(_githubHtmlHeaders());

    final streamed = await client.send(request);
    final location = streamed.headers['location'];

    if (location != null && location.trim().isNotEmpty) {
      final resolvedLocation = latestUrl.resolve(location.trim()).toString();
      final tagFromLocation = _latestTagFromGitHubUrl(resolvedLocation, repo);
      if (tagFromLocation.isNotEmpty) return tagFromLocation;
    }

    final response = await http.Response.fromStream(streamed);
    final body = response.body;

    final patterns = <RegExp>[
      RegExp('href="/[^"]*${RegExp.escape(repo)}/releases/tag/([^"?#/]+)', caseSensitive: false),
      RegExp('href="https://github.com/${RegExp.escape(repo)}/releases/tag/([^"?#/]+)', caseSensitive: false),
      RegExp('property="og:url" content="https://github.com/${RegExp.escape(repo)}/releases/tag/([^"?#/]+)', caseSensitive: false),
      RegExp('rel="canonical" href="https://github.com/${RegExp.escape(repo)}/releases/tag/([^"?#/]+)', caseSensitive: false),
    ];

    for (final pattern in patterns) {
      final match = pattern.firstMatch(body);
      final tag = Uri.decodeComponent(match?.group(1) ?? '').trim();
      if (tag.isNotEmpty && tag.toLowerCase() != 'latest') return tag;
    }
  } finally {
    client.close();
  }

  throw Exception('Unable to determine latest release tag for $repo.');
}

List<Map<String, String>> _extractGitHubReleaseAssets({
  required String repo,
  required String tagName,
  required String html,
}) {
  final assets = <Map<String, String>>[];
  final seenUrls = <String>{};
  final hrefPattern = RegExp('href="([^"]+)"');

  for (final match in hrefPattern.allMatches(html)) {
    var href = match.group(1) ?? '';
    href = href.replaceAll('&amp;', '&');

    if (!href.contains('/releases/download/')) continue;
    if (!href.contains('/$repo/releases/download/$tagName/')) continue;

    final url = Uri.parse('https://github.com').resolve(href).toString();
    final cleanUrl = url.split('?').first;
    if (seenUrls.contains(cleanUrl)) continue;
    seenUrls.add(cleanUrl);

    final name = Uri.decodeComponent(cleanUrl.split('/').last.trim());
    if (name.isEmpty) continue;
    if (name.toLowerCase().startsWith('source code')) continue;

    assets.add({
      'name': name,
      'browser_download_url': url,
    });
  }

  return assets;
}

Future<List<Map<String, String>>> _fetchGitHubReleaseAssets({
  required String repo,
  required String tagName,
}) async {
  final urls = <Uri>[
    Uri.parse('https://github.com/$repo/releases/expanded_assets/$tagName'),
    Uri.parse('https://github.com/$repo/releases/tag/$tagName'),
  ];

  for (final url in urls) {
    final response = await http.get(url, headers: _githubHtmlHeaders());
    if (response.statusCode != 200) continue;

    final assets = _extractGitHubReleaseAssets(
      repo: repo,
      tagName: tagName,
      html: response.body,
    );
    if (assets.isNotEmpty) return assets;
  }

  throw Exception('Unable to find downloadable release assets for $repo $tagName.');
}


class ExtraStatusResult {
  final bool installed;
  final String installedVersion;
  final String latestVersion;
  final String latestError;
  final bool updateAvailable;
  final bool afsPresent;
  final String statusText;
  final String installLabel;
  final bool installEnabled;
  final bool uploadEnabled;
  final bool uninstallEnabled;

  const ExtraStatusResult({
    required this.installed,
    required this.installedVersion,
    required this.latestVersion,
    required this.latestError,
    required this.updateAvailable,
    required this.afsPresent,
    required this.statusText,
    required this.installLabel,
    required this.installEnabled,
    required this.uploadEnabled,
    required this.uninstallEnabled,
  });
}

class ExtrasActions {
  static const String githubRepo = 'kimchiman52/3s-mister-arm';

  static const String remoteRbfPath = '/media/fat/_Other/3S-ARM.rbf';
  static const String remoteGameDir = '/media/fat/games/3s-arm';
  static const String remoteResourcesDir = '/media/fat/games/3s-arm/resources';
  static const String remoteLauncherPath = '/media/fat/MiSTer_3S-ARM';
  static const String remoteVersionFile =
      '/media/fat/games/3s-arm/.mister_companion_version';
  static const String remoteIniPath = '/media/fat/MiSTer.ini';
  static const String remoteAfsPath =
      '/media/fat/games/3s-arm/resources/SF33RD.AFS';

  static const String oldRemoteRbfPath = '/media/fat/_Other/3SX.rbf';
  static const String oldRemoteGameDir = '/media/fat/games/3sx';
  static const String oldRemoteResourcesDir = '/media/fat/games/3sx/resources';
  static const String oldRemoteLauncherPath = '/media/fat/MiSTer_3SX';
  static const String oldRemoteVersionFile =
      '/media/fat/games/3sx/.mister_companion_version';
  static const String oldRemoteAfsPath =
      '/media/fat/games/3sx/resources/SF33RD.AFS';

  static const String iniBlock =
      '[3S-ARM]\nmain=MiSTer_3S-ARM\n';


  final ConnectionService connectionService;

  const ExtrasActions({
    required this.connectionService,
  });

  String _quote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  String _parentDir(String path) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    if (index <= 0) {
      return '/';
    }
    return normalized.substring(0, index);
  }

  Future<void> _runOrThrow(String command, String errorMessage) async {
    final result = await connectionService.runCommand(command);
    if (!result.success) {
      final details = result.message.trim();
      if (details.isNotEmpty) {
        throw Exception('$errorMessage: $details');
      }
      throw Exception(errorMessage);
    }
  }

  Future<bool> _pathExists(String path) async {
    final result = await connectionService.runCommand(
      'test -e ${_quote(path)} && echo EXISTS || echo MISSING',
    );
    return result.success && result.message.contains('EXISTS');
  }

  Future<void> _ensureRemoteDir(String remoteDir) async {
    await _runOrThrow(
      'mkdir -p ${_quote(remoteDir)}',
      'Failed to create remote directory: $remoteDir',
    );
  }

  Future<String> _readRemoteText(String path) async {
    final result = await connectionService.runCommand(
      "if [ -f ${_quote(path)} ]; then cat ${_quote(path)}; fi",
    );
    if (!result.success) {
      return '';
    }
    return result.message;
  }

  Future<void> _writeRemoteText(String path, String text) async {
    final parent = _parentDir(path);
    await _ensureRemoteDir(parent);

    final command =
        "cat <<'__MISTER_COMPANION_EOF__' > ${_quote(path)}\n$text\n__MISTER_COMPANION_EOF__";
    await _runOrThrow(command, 'Failed to write $path');
  }

  Future<bool> _is3sxInstalled() async {
    return await _pathExists(remoteRbfPath) &&
        await _pathExists(remoteGameDir) &&
        await _pathExists(remoteLauncherPath);
  }

  Future<bool> _isOld3sxInstalled() async {
    return await _pathExists(oldRemoteRbfPath) &&
        await _pathExists(oldRemoteGameDir) &&
        await _pathExists(oldRemoteLauncherPath);
  }





Future<Map<String, String>> _fetchLatestRelease() async {
    final tagName = await _resolveLatestGitHubTag(githubRepo);
    final assets = await _fetchGitHubReleaseAssets(
      repo: githubRepo,
      tagName: tagName,
    );

    String zipUrl = '';
    for (final asset in assets) {
      final name = (asset['name'] ?? '').toLowerCase();
      final url = asset['browser_download_url'] ?? '';
      if (name.endsWith('.zip') || url.toLowerCase().split('?').first.endsWith('.zip')) {
        zipUrl = url;
        break;
      }
    }

    if (zipUrl.isEmpty) {
      throw Exception(
        'Unable to find a ZIP asset in the latest 3s-mister-arm release.',
      );
    }

    return {
      'version': tagName,
      'zip_url': zipUrl,
      'release_name': tagName,
    };
  }


Future<String> _readInstalledVersion() async {
    final version = (await _readRemoteText(remoteVersionFile)).trim();
    if (version.isNotEmpty) {
      return version;
    }
    return (await _readRemoteText(oldRemoteVersionFile)).trim();
  }


Future<void> _writeInstalledVersion(String version) async {
    await _writeRemoteText(remoteVersionFile, '${version.trim()}\n');
  }


String _normalizeIniTextForAppend(String text) {
    var normalized =
        text.replaceAll('\r\n', '\n').replaceAll(RegExp(r'\n+$'), '');
    if (normalized.isNotEmpty) {
      normalized += '\n\n';
    }
    return normalized;
  }

  Future<bool> _ensureIniBlock() async {
    final current = await _readRemoteText(remoteIniPath);
    var normalized = current.replaceAll('\r\n', '\n');

    if (normalized.contains('[3S-ARM]') &&
        normalized.contains('main=MiSTer_3S-ARM')) {
      return false;
    }

    normalized = normalized.replaceAllMapped(
      RegExp(
        r'(?:\n{0,2})\[3SX\]\nmain=MiSTer_3SX\n(?:video_mode=8\n?)?',
        multiLine: true,
      ),
      (_) => '\n',
    );
    normalized = normalized.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    normalized = normalized.replaceAll(RegExp(r'\n+$'), '');

    final updated = _normalizeIniTextForAppend(normalized) + iniBlock;
    await _writeRemoteText(remoteIniPath, updated);
    return true;
  }

  Future<void> ensure3sArmIniForDownloader(ExtraLogCallback log) async {
    if (await _ensureIniBlock()) log('Updated MiSTer.ini to [3S-ARM]');
  }

  Future<void> finish3sArmDownloaderInstall() async {
    await connectionService.runCommand(
      'chmod +x ${_quote(remoteLauncherPath)}; '
      'rm -f ${_quote(remoteVersionFile)} ${_quote(oldRemoteVersionFile)}',
    );
  }

  Future<bool> _removeIniBlock() async {
    final current = await _readRemoteText(remoteIniPath);
    if (current.isEmpty) {
      return false;
    }

    final normalized = current.replaceAll('\r\n', '\n');
    var updated = normalized.replaceAllMapped(
      RegExp(
        r'(?:\n{0,2})\[(?:3SX|3S-ARM)\]\nmain=(?:MiSTer_3SX|MiSTer_3S-ARM)\n(?:video_mode=8\n?)?',
        multiLine: true,
      ),
      (_) => '\n',
    );
    updated = updated.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    updated = updated.replaceAll(RegExp(r'\n+$'), '');
    if (updated.isNotEmpty) {
      updated += '\n';
    }

    if (updated == normalized) {
      return false;
    }

    await _writeRemoteText(remoteIniPath, updated);
    return true;
  }

  Future<bool> _migrateOldInstall(ExtraLogCallback log) async {
    final oldPresent = await _isOld3sxInstalled();
    if (!oldPresent) {
      return false;
    }

    log('Detected legacy 3SX install, migrating to 3S-ARM layout...\n');

    await _ensureRemoteDir('/media/fat/_Other');
    await _ensureRemoteDir('/media/fat/games');

    if (await _pathExists(oldRemoteLauncherPath) &&
        !await _pathExists(remoteLauncherPath)) {
      log('Renaming launcher: $oldRemoteLauncherPath -> $remoteLauncherPath\n');
      await connectionService.runCommand(
        'mv ${_quote(oldRemoteLauncherPath)} ${_quote(remoteLauncherPath)}',
      );
    }

    if (await _pathExists(oldRemoteRbfPath) &&
        !await _pathExists(remoteRbfPath)) {
      log('Renaming RBF: $oldRemoteRbfPath -> $remoteRbfPath\n');
      await connectionService.runCommand(
        'mv ${_quote(oldRemoteRbfPath)} ${_quote(remoteRbfPath)}',
      );
    }

    if (await _pathExists(oldRemoteGameDir) &&
        !await _pathExists(remoteGameDir)) {
      log('Renaming game data: $oldRemoteGameDir -> $remoteGameDir\n');
      await connectionService.runCommand(
        'mv ${_quote(oldRemoteGameDir)} ${_quote(remoteGameDir)}',
      );
    }

    if (await _pathExists(oldRemoteVersionFile) &&
        !await _pathExists(remoteVersionFile)) {
      log(
        'Moving version marker: $oldRemoteVersionFile -> $remoteVersionFile\n',
      );
      await connectionService.runCommand(
        'mv ${_quote(oldRemoteVersionFile)} ${_quote(remoteVersionFile)}',
      );
    }

    final iniChanged = await _ensureIniBlock();
    if (iniChanged) {
      log('Updated MiSTer.ini to [3S-ARM]\n');
    }

    if (await _pathExists(remoteLauncherPath)) {
      await connectionService.runCommand(
        'chmod +x ${_quote(remoteLauncherPath)}',
      );
    }

    return true;
  }


ExtraStatusResult _build3sxStatusResult({
    required bool installed,
    required bool legacyInstalled,
    required String installedVersion,
    required String latestVersion,
    required String latestError,
    required bool updateAvailable,
    required bool afsPresent,
  }) {
    if (!installed && !legacyInstalled) {
      return ExtraStatusResult(
        installed: false,
        installedVersion: installedVersion,
        latestVersion: latestVersion,
        latestError: latestError,
        updateAvailable: false,
        afsPresent: false,
        statusText: 'Not installed',
        installLabel: 'Install',
        installEnabled: true,
        uploadEnabled: false,
        uninstallEnabled: false,
      );
    }

    if (legacyInstalled && !installed) {
      return ExtraStatusResult(
        installed: true,
        installedVersion: installedVersion,
        latestVersion: latestVersion,
        latestError: latestError,
        updateAvailable: true,
        afsPresent: afsPresent,
        statusText: 'Installed, legacy version',
        installLabel: 'Update',
        installEnabled: true,
        uploadEnabled: !afsPresent,
        uninstallEnabled: true,
      );
    }

    if (updateAvailable) {
      return ExtraStatusResult(
        installed: true,
        installedVersion: installedVersion,
        latestVersion: latestVersion,
        latestError: latestError,
        updateAvailable: true,
        afsPresent: afsPresent,
        statusText: 'Installed, update available',
        installLabel: 'Update',
        installEnabled: true,
        uploadEnabled: !afsPresent,
        uninstallEnabled: true,
      );
    }

    if (afsPresent) {
      return ExtraStatusResult(
        installed: true,
        installedVersion: installedVersion,
        latestVersion: latestVersion,
        latestError: latestError,
        updateAvailable: false,
        afsPresent: true,
        statusText: 'Installed, AFS uploaded',
        installLabel: 'Installed',
        installEnabled: false,
        uploadEnabled: false,
        uninstallEnabled: true,
      );
    }

    return ExtraStatusResult(
      installed: true,
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      latestError: latestError,
      updateAvailable: false,
      afsPresent: false,
      statusText: 'Installed, AFS missing',
      installLabel: 'Installed',
      installEnabled: false,
      uploadEnabled: true,
      uninstallEnabled: true,
    );
  }


  Future<ExtraStatusResult> get3sxStatus({bool checkLatest = false}) async {
    if (!connectionService.isConnected) {
      return const ExtraStatusResult(
        installed: false,
        installedVersion: '',
        latestVersion: '',
        latestError: '',
        updateAvailable: false,
        afsPresent: false,
        statusText: 'Unknown',
        installLabel: 'Install',
        installEnabled: false,
        uploadEnabled: false,
        uninstallEnabled: false,
      );
    }

    var latestVersion = '';
    var latestError = '';

    if (checkLatest) {
      try {
        final latest = await _fetchLatestRelease();
        latestVersion = latest['version'] ?? '';
      } catch (e) {
        latestError = e.toString();
      }
    }

    final installed = await _is3sxInstalled();
    final legacyInstalled = await _isOld3sxInstalled();
    final installedVersion =
        (installed || legacyInstalled) ? await _readInstalledVersion() : '';

    var afsPresent = false;
    if (installed) {
      afsPresent = await _pathExists(remoteAfsPath);
    } else if (legacyInstalled) {
      afsPresent = await _pathExists(oldRemoteAfsPath);
    }

    var updateAvailable = false;
    if ((installed || legacyInstalled) &&
        latestVersion.isNotEmpty &&
        installedVersion.isNotEmpty) {
      updateAvailable = installedVersion != latestVersion;
    } else if ((installed || legacyInstalled) &&
        latestVersion.isNotEmpty &&
        installedVersion.isEmpty) {
      updateAvailable = true;
    }

    return _build3sxStatusResult(
      installed: installed,
      legacyInstalled: legacyInstalled,
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      latestError: latestError,
      updateAvailable: updateAvailable,
      afsPresent: afsPresent,
    );
  }


Future<Map<String, dynamic>> installOrUpdate3sx(ExtraLogCallback log) async {
    if (!connectionService.isConnected) {
      throw Exception('Not connected to MiSTer.');
    }

    await _migrateOldInstall(log);

    final latest = await _fetchLatestRelease();
    final version = latest['version']!;
    final zipUrl = latest['zip_url']!;

    log('Latest version on GitHub: $version\n');
    log('Downloading: $zipUrl\n');

    final response = await http.get(Uri.parse(zipUrl));
    if (response.statusCode != 200) {
      throw Exception('Failed to download 3s-mister-arm ZIP.');
    }

    final archiveData = response.bodyBytes;
    log('Downloaded ${archiveData.length} bytes.\n');

    final archive = ZipDecoder().decodeBytes(archiveData);
    if (archive.files.isEmpty) {
      throw Exception('The 3s-mister-arm ZIP archive is empty.');
    }

    log('Inspecting archive contents...\n');

    for (final file in archive.files) {
      if (!file.isFile) continue;

      final name = file.name.replaceAll('\\', '/');
      final basename = name.split('/').last;
      if (basename.isEmpty) continue;

      if (basename.toLowerCase() == 'readme.txt') {
        log('Skipping README: $name\n');
        continue;
      }

      final data = file.content as List<int>;

      if (basename == 'MiSTer_3S-ARM') {
        log('Uploading launcher: $remoteLauncherPath\n');
        final result = await connectionService.uploadBytes(
          bytes: data,
          remotePath: remoteLauncherPath,
        );
        if (!result.success) {
          throw Exception(result.message);
        }
        continue;
      }

      final parts = name.split('/').where((p) => p.isNotEmpty).toList();
      if (parts.contains('_Other')) {
        final idx = parts.indexOf('_Other');
        final relative = parts.sublist(idx + 1);
        if (relative.isEmpty) continue;
        final remotePath = '/media/fat/_Other/${relative.join('/')}';
        await _ensureRemoteDir(
          remotePath.substring(0, remotePath.lastIndexOf('/')),
        );
        log('Merging into /media/fat/_Other: ${relative.join('/')}\n');
        final result = await connectionService.uploadBytes(
          bytes: data,
          remotePath: remotePath,
        );
        if (!result.success) {
          throw Exception(result.message);
        }
        continue;
      }

      if (parts.contains('games')) {
        final idx = parts.indexOf('games');
        final relative = parts.sublist(idx + 1);
        if (relative.isEmpty) continue;
        final remotePath = '/media/fat/games/${relative.join('/')}';
        await _ensureRemoteDir(
          remotePath.substring(0, remotePath.lastIndexOf('/')),
        );
        log('Merging into /media/fat/games: ${relative.join('/')}\n');
        final result = await connectionService.uploadBytes(
          bytes: data,
          remotePath: remotePath,
        );
        if (!result.success) {
          throw Exception(result.message);
        }
        continue;
      }

      if (basename == '3S-ARM.rbf') {
        await _ensureRemoteDir('/media/fat/_Other');
        log('Uploading RBF: $remoteRbfPath\n');
        final result = await connectionService.uploadBytes(
          bytes: data,
          remotePath: remoteRbfPath,
        );
        if (!result.success) {
          throw Exception(result.message);
        }
        continue;
      }

      log('Skipping unhandled file: $name\n');
    }

    await connectionService.runCommand('chmod +x ${_quote(remoteLauncherPath)}');

    final iniAdded = await _ensureIniBlock();
    if (iniAdded) {
      log('Added [3S-ARM] block to MiSTer.ini\n');
    } else {
      log('[3S-ARM] block already present in MiSTer.ini\n');
    }

    await _writeInstalledVersion(version);
    log('Stored installed version marker: $version\n');

    return {
      'installed_version': version,
    };
  }


Future<Map<String, dynamic>> upload3sxAfs(
    String localPath,
    ExtraLogCallback log,
  ) async {
    if (!connectionService.isConnected) {
      throw Exception('Not connected to MiSTer.');
    }

    final file = File(localPath);
    if (!await file.exists()) {
      throw Exception('Selected SF33RD.AFS file does not exist.');
    }

    final localName = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : localPath.split(Platform.pathSeparator).last;
    if (localName.toLowerCase() != 'sf33rd.afs') {
      log('Warning: selected file name is $localName, expected SF33RD.AFS\n');
    }

    if (!await _is3sxInstalled() && !await _isOld3sxInstalled()) {
      throw Exception('3s-mister-arm is not installed.');
    }

    final installed = await _is3sxInstalled();
    final targetResourcesDir =
        installed ? remoteResourcesDir : oldRemoteResourcesDir;
    final targetAfsPath = installed ? remoteAfsPath : oldRemoteAfsPath;

    await _ensureRemoteDir(targetResourcesDir);

    final fileBytes = await file.readAsBytes();
    log('Uploading asset to $targetAfsPath\n');
    log('File size: ${fileBytes.length} bytes\n');

    final result = await connectionService.uploadBytes(
      bytes: fileBytes,
      remotePath: targetAfsPath,
    );

    if (!result.success) {
      throw Exception(result.message);
    }

    log('Upload completed.\n');
    return {'afs_present': true};
  }

  Future<Map<String, dynamic>> uninstall3sx(ExtraLogCallback log) async {
    if (!connectionService.isConnected) {
      throw Exception('Not connected to MiSTer.');
    }

    log('Removing $remoteRbfPath\n');
    await connectionService.runCommand('rm -f ${_quote(remoteRbfPath)}');

    log('Removing $remoteLauncherPath\n');
    await connectionService.runCommand('rm -f ${_quote(remoteLauncherPath)}');

    if (await _pathExists(remoteVersionFile)) {
      log('Removing version marker: $remoteVersionFile\n');
      await connectionService.runCommand('rm -f ${_quote(remoteVersionFile)}');
    }

    log('Removing $remoteGameDir\n');
    await connectionService.runCommand('rm -rf ${_quote(remoteGameDir)}');

    log('Removing legacy $oldRemoteRbfPath\n');
    await connectionService.runCommand('rm -f ${_quote(oldRemoteRbfPath)}');

    log('Removing legacy $oldRemoteLauncherPath\n');
    await connectionService.runCommand(
      'rm -f ${_quote(oldRemoteLauncherPath)}',
    );

    if (await _pathExists(oldRemoteVersionFile)) {
      log('Removing legacy version marker: $oldRemoteVersionFile\n');
      await connectionService.runCommand(
        'rm -f ${_quote(oldRemoteVersionFile)}',
      );
    }

    log('Removing legacy $oldRemoteGameDir\n');
    await connectionService.runCommand('rm -rf ${_quote(oldRemoteGameDir)}');

    final removedIni = await _removeIniBlock();
    if (removedIni) {
      log('Removed 3S-ARM / 3SX block from MiSTer.ini\n');
    } else {
      log('No 3S-ARM / 3SX block found in MiSTer.ini\n');
    }

    return {'uninstalled': true};
  }


}

class DesktopExtraStatusResult {
  final bool installed;
  final String installedVersion;
  final String latestVersion;
  final String latestError;
  final bool updateAvailable;
  final bool configured;
  final bool dataFilePresent;
  final String statusText;
  final String installLabel;
  final bool installEnabled;
  final bool checkUpdatesEnabled;
  final bool uploadEnabled;
  final bool editConfigEnabled;
  final bool uninstallEnabled;

  const DesktopExtraStatusResult({
    required this.installed,
    required this.installedVersion,
    required this.latestVersion,
    required this.latestError,
    required this.updateAvailable,
    required this.configured,
    required this.dataFilePresent,
    required this.statusText,
    required this.installLabel,
    required this.installEnabled,
    required this.checkUpdatesEnabled,
    required this.uploadEnabled,
    required this.editConfigEnabled,
    required this.uninstallEnabled,
  });
}

class RaCoresConfig {
  final Map<String, String> values;

  const RaCoresConfig(this.values);

  String get username => values['username'] ?? '';
  String get password => values['password'] ?? '';
}

class RaCoreComponentStatus {
  final String key;
  final String title;
  final bool coreInstalled;
  final bool mglInstalled;
  final bool versionKnown;
  final bool updateAvailable;

  const RaCoreComponentStatus({
    required this.key,
    required this.title,
    required this.coreInstalled,
    required this.mglInstalled,
    this.versionKnown = false,
    this.updateAvailable = false,
  });

  bool get installed => coreInstalled && mglInstalled;
  bool get missing => !coreInstalled && !mglInstalled;
  bool get incomplete => (coreInstalled || mglInstalled) && !installed;
}



class Mms2GbCoreRelease {
  final String version;
  final String fileName;
  final String downloadUrl;

  const Mms2GbCoreRelease({
    required this.version,
    required this.fileName,
    required this.downloadUrl,
  });
}

class PapriumMegaDriveRelease {
  final String version;
  final String fileName;
  final String downloadUrl;

  const PapriumMegaDriveRelease({
    required this.version,
    required this.fileName,
    required this.downloadUrl,
  });
}

class DesktopExtrasActions {
  final ConnectionService connectionService;

  const DesktopExtrasActions({required this.connectionService});

  static const String _fallbackMisterIniUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/mister-companion/main/assets/MiSTer_example.ini';

  static const String _papriumRepo = 'MisterPezz82/Paprium_MegaDrive_MiSTer';
  static const String _papriumMglUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/mister-companion/main/assets/PapriumMD.mgl';
  static const String _papriumCustomDir = '/media/fat/_Custom Cores';
  static const String _papriumCoresDir = '/media/fat/_Custom Cores/Cores';
  static const String _papriumMglPath = '/media/fat/_Custom Cores/PapriumMD.mgl';
  static const String _papriumGameDir = '/media/fat/games/PapriumMD';

  static const String _raDefaultConfig = '''username=odelot
password=

# Show popup when a challenge indicator appears (1=yes, 0=no)
show_challenge_show_popup=1

# Show popup when a challenge indicator disappears / is missed (1=yes, 0=no)
show_challenge_hide_popup=0

# Show popup for achievement progress updates (1=yes, 0=no)
show_progress_popups=1

# Include achievement name in progress popups (1=yes, 0=no)
show_progress_name=1

# Enable leaderboard events/tracker popups (1=yes, 0=no)
leaderboards-enabled=1

# Turn on debug logging (1=yes, 0=no)
debug=0

# Enable hardcore mode for supported cores (1=yes, 0=no)
hardcore=0
''';

  static const List<Map<String, String>> _raSources = [
    {'key': 'main', 'title': 'Main_MiSTer', 'repo': 'odelot/Main_MiSTer', 'kind': 'main_zip'},
    {'key': 'nes', 'title': 'NES', 'repo': 'odelot/NES_MiSTer', 'kind': 'rbf'},
    {'key': 'snes', 'title': 'SNES', 'repo': 'odelot/SNES_MiSTer', 'kind': 'rbf'},
    {'key': 'gameboy', 'title': 'Gameboy', 'repo': 'odelot/Gameboy_MiSTer', 'kind': 'rbf'},
    {'key': 'gba', 'title': 'GBA', 'repo': 'odelot/GBA_MiSTer', 'kind': 'rbf'},
    {'key': 'n64', 'title': 'N64', 'repo': 'odelot/N64_MiSTer', 'kind': 'rbf'},
    {'key': 'psx', 'title': 'PSX', 'repo': 'odelot/PSX_MiSTer', 'kind': 'rbf'},
    {'key': 'megadrive', 'title': 'MegaDrive', 'repo': 'odelot/MegaDrive_MiSTer', 'kind': 'rbf'},
    {'key': 'megacd', 'title': 'MegaCD', 'repo': 'odelot/MegaCD_MiSTer', 'kind': 'rbf'},
    {'key': 'sms', 'title': 'SMS', 'repo': 'odelot/SMS_MiSTer', 'kind': 'rbf'},
    {'key': 'neogeo', 'title': 'NeoGeo', 'repo': 'odelot/NeoGeo_MiSTer', 'kind': 'rbf'},
    {'key': 'turbografx16', 'title': 'TurboGrafx16', 'repo': 'odelot/TurboGrafx16_MiSTer', 'kind': 'rbf'},
    {'key': 'atari7800', 'title': 'Atari7800', 'repo': 'odelot/Atari7800_MiSTer', 'kind': 'rbf'},
    {'key': 's32x', 'title': 'S32X', 'repo': 'odelot/S32X_MiSTer', 'kind': 'rbf'},
  ];

  String _quote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  Future<bool> _pathExists(String path) async {
    final result = await connectionService.runCommand(
      'test -e ${_quote(path)} && echo EXISTS || echo MISSING',
    );
    return result.success && result.message.contains('EXISTS');
  }

  Future<bool> _globExists(String pattern) async {
    final slashIndex = pattern.lastIndexOf('/');
    final dir = slashIndex >= 0 ? pattern.substring(0, slashIndex) : '.';
    final filePattern = slashIndex >= 0 ? pattern.substring(slashIndex + 1) : pattern;
    final result = await connectionService.runCommand(
      'for f in ${_quote(dir)}/$filePattern; do [ -e "\$f" ] && echo EXISTS && exit 0; done; echo MISSING',
    );
    return result.success && result.message.contains('EXISTS');
  }

  Future<String> _readRemoteText(String path) async {
    final result = await connectionService.runCommand(
      'if [ -f ${_quote(path)} ]; then cat ${_quote(path)}; fi',
    );
    return result.success ? result.message : '';
  }

  Future<void> _writeRemoteText(String path, String text) async {
    final result = await connectionService.uploadText(text: text, remotePath: path);
    if (!result.success) throw Exception(result.message);
  }

  Future<void> _writeRemoteBytes(String path, List<int> bytes) async {
    final result = await connectionService.uploadBytes(bytes: bytes, remotePath: path);
    if (!result.success) throw Exception(result.message);
  }

  Future<void> _runOrThrow(String command, String message) async {
    final result = await connectionService.runCommand(command);
    if (!result.success) throw Exception('$message: ${result.message}');
  }

  Future<Map<String, String>> _fetchLatestRelease(String repo) async {
    final tagName = await _resolveLatestGitHubTag(repo);
    final assets = await _fetchGitHubReleaseAssets(
      repo: repo,
      tagName: tagName,
    );

    final body = json.encode({
      'tag_name': tagName,
      'name': tagName,
      'assets': assets,
    });

    return {
      'version': tagName,
      'body': body,
      'assets': json.encode(assets),
    };
  }

  Future<Map<String, String>> _fetchLatestZipRelease(String repo) async {
    final release = await _fetchLatestRelease(repo);
    final assets = json.decode(release['assets'] ?? '[]') as List<dynamic>;
    String zipUrl = '';

    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) continue;
      final name = (asset['name'] ?? '').toString().toLowerCase();
      final url = (asset['browser_download_url'] ?? '').toString();
      if (name.endsWith('.zip') || url.toLowerCase().split('?').first.endsWith('.zip')) {
        zipUrl = url;
        break;
      }
    }

    if ((release['version'] ?? '').isEmpty || zipUrl.isEmpty) {
      throw Exception('Unable to find ZIP release asset for $repo.');
    }

    return {
      'version': release['version'] ?? '',
      'zip_url': zipUrl,
      'body': release['body'] ?? '',
    };
  }

  Future<List<int>> _downloadBytes(String url) async {
    final response = await http.get(
      Uri.parse(url),
      headers: {'User-Agent': 'MiSTerCompanionMobile'},
    );
    if (response.statusCode != 200) {
      throw Exception('Download failed with status ${response.statusCode}.');
    }
    return response.bodyBytes;
  }

  ArchiveFile _requiredArchiveFile(Archive archive, String wantedPath) {
    final wanted = wantedPath.replaceAll('\\', '/').toLowerCase();
    for (final file in archive.files) {
      final name = file.name.replaceAll('\\', '/').toLowerCase();
      if (name == wanted && file.isFile) return file;
    }
    throw Exception('Required file missing from ZIP: $wantedPath');
  }

  List<int> _fileBytes(ArchiveFile file) {
    return file.content;
  }

  String _normalizeForAppend(String text) {
    final trimmed = text.replaceAll('\r\n', '\n').trimRight();
    if (trimmed.isEmpty) return '';
    return '$trimmed\n\n';
  }

  Future<DesktopExtraStatusResult> getSonicManiaStatus({bool checkLatest = true}) async {
    String latestVersion = '';
    String latestError = '';
    if (checkLatest) {
      try {
        latestVersion = (await _fetchLatestZipRelease('kimchiman52/sonic-mania-mister'))['version'] ?? '';
      } catch (e) {
        latestError = e.toString();
      }
    }

    final installed = await _globExists('/media/fat/_Other/Sonic_Mania*.rbf') &&
        await _pathExists('/media/fat/games/sonic-mania') &&
        await _pathExists('/media/fat/MiSTer_SonicMania');
    final installedVersion = installed
        ? (await _readRemoteText('/media/fat/games/sonic-mania/.mister_companion_version')).trim()
        : '';
    final dataPresent = installed && await _pathExists('/media/fat/games/sonic-mania/Data.rsdk');
    final updateAvailable = installed && latestVersion.isNotEmpty && installedVersion != latestVersion;

    return DesktopExtraStatusResult(
      installed: installed,
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      latestError: latestError,
      updateAvailable: updateAvailable,
      configured: dataPresent,
      dataFilePresent: dataPresent,
      statusText: !installed
          ? 'Not installed'
          : updateAvailable
              ? 'Update available'
              : dataPresent
                  ? 'Installed, Data.rsdk present'
                  : 'Installed, Data.rsdk missing',
      installLabel: installed ? (updateAvailable ? 'Update' : 'Installed') : 'Install',
      installEnabled: !installed || updateAvailable,
      checkUpdatesEnabled: installed,
      uploadEnabled: installed,
      editConfigEnabled: false,
      uninstallEnabled: installed,
    );
  }

  Future<void> installOrUpdateSonicMania(void Function(String line) log) async {
    final release = await _fetchLatestZipRelease('kimchiman52/sonic-mania-mister');
    final version = release['version']!;
    final zipUrl = release['zip_url']!;
    log('Latest version on GitHub: $version');
    log('Downloading Sonic Mania MiSTer...');
    final archive = ZipDecoder().decodeBytes(await _downloadBytes(zipUrl));

    await _runOrThrow('mkdir -p /media/fat/_Other /media/fat/games/sonic-mania', 'Failed to create Sonic Mania folders');
    await connectionService.runCommand('for f in /media/fat/_Other/Sonic_Mania*.rbf; do [ -e "\$f" ] && rm -f "\$f"; done');

    for (final file in archive.files) {
      if (!file.isFile) continue;
      final name = file.name.replaceAll('\\', '/');
      final parts = name.split('/').where((p) => p.isNotEmpty).toList();
      final basename = parts.isEmpty ? '' : parts.last;
      final lower = basename.toLowerCase();
      if (lower == 'readme.txt' || lower == 'readme.md' || lower == 'license.txt' || lower == 'license.md') continue;

      if (basename == 'MiSTer_SonicMania') {
        log('Uploading launcher: /media/fat/MiSTer_SonicMania');
        await _writeRemoteBytes('/media/fat/MiSTer_SonicMania', _fileBytes(file));
      } else if (parts.contains('_Other')) {
        final idx = parts.indexOf('_Other');
        final relative = parts.sublist(idx + 1);
        if (relative.isEmpty) continue;
        final remotePath = '/media/fat/_Other/${relative.join('/')}';
        log('Uploading: $remotePath');
        await _writeRemoteBytes(remotePath, _fileBytes(file));
      } else if (parts.contains('games')) {
        final idx = parts.indexOf('games');
        final relative = parts.sublist(idx + 1);
        if (relative.isEmpty) continue;
        if (relative.length == 2 && relative[0] == 'sonic-mania' && relative[1] == 'Data.rsdk') {
          log('Skipping bundled Data.rsdk placeholder.');
          continue;
        }
        final remotePath = '/media/fat/games/${relative.join('/')}';
        log('Uploading: $remotePath');
        await _writeRemoteBytes(remotePath, _fileBytes(file));
      }
    }

    await connectionService.runCommand('chmod +x /media/fat/MiSTer_SonicMania /media/fat/games/sonic-mania/bin/RSDKv5U /media/fat/games/sonic-mania/scripts/run-mania.sh 2>/dev/null || true');
    await _ensureSonicManiaIniBlocks(log);
    await _writeRemoteText('/media/fat/games/sonic-mania/.mister_companion_version', '$version\n');
    log('Sonic Mania installed successfully.');
  }

  Future<void> _ensureSonicManiaIniBlocks(void Function(String line) log) async {
    final current = await _readRemoteText('/media/fat/MiSTer.ini');
    var updated = current.replaceAll('\r\n', '\n');
    final has169 = updated.contains('[Sonic Mania]') && updated.contains('main=MiSTer_SonicMania');
    final has43 = updated.contains('[Sonic Mania (4:3)]') && updated.contains('main=MiSTer_SonicMania');
    if (!has169) updated = '${_normalizeForAppend(updated)}[Sonic Mania]\nmain=MiSTer_SonicMania\n';
    if (!has43) updated = '${_normalizeForAppend(updated)}[Sonic Mania (4:3)]\nmain=MiSTer_SonicMania\n';
    if (!has169 || !has43) {
      await _writeRemoteText('/media/fat/MiSTer.ini', updated);
      log('Added Sonic Mania blocks to MiSTer.ini');
    }
  }

  Future<void> ensureSonicManiaIniForDownloader(
    void Function(String line) log,
  ) => _ensureSonicManiaIniBlocks(log);

  Future<void> finishSonicManiaDownloaderInstall() async {
    await connectionService.runCommand(
      'chmod +x /media/fat/MiSTer_SonicMania '
      '/media/fat/games/sonic-mania/bin/RSDKv5U '
      '/media/fat/games/sonic-mania/scripts/run-mania.sh 2>/dev/null || true; '
      'rm -f /media/fat/games/sonic-mania/.mister_companion_version',
    );
  }

  Future<void> uploadSonicManiaData(String localPath, void Function(String line) log) async {
    log('Uploading Data.rsdk...');
    final result = await connectionService.uploadFile(
      localPath: localPath,
      remotePath: '/media/fat/games/sonic-mania/Data.rsdk',
    );
    if (!result.success) throw Exception(result.message);
  }

  Future<void> uninstallSonicMania(void Function(String line) log) async {
    log('Removing Sonic Mania files...');
    await connectionService.runCommand('for f in /media/fat/_Other/Sonic_Mania*.rbf; do [ -e "\$f" ] && rm -f "\$f"; done');
    await connectionService.runCommand('rm -f /media/fat/MiSTer_SonicMania && rm -rf /media/fat/games/sonic-mania');
    final current = await _readRemoteText('/media/fat/MiSTer.ini');
    final updated = current
        .replaceAll(RegExp(r'\n*\[Sonic Mania\]\nmain=MiSTer_SonicMania\n?', multiLine: true), '\n')
        .replaceAll(RegExp(r'\n*\[Sonic Mania \(4:3\)\]\nmain=MiSTer_SonicMania\n?', multiLine: true), '\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trimRight();
    await _writeRemoteText('/media/fat/MiSTer.ini', updated.isEmpty ? '' : '$updated\n');
  }

  Future<DesktopExtraStatusResult> getZaparooFrontendStatus({bool checkLatest = true}) async {
    String latestVersion = '';
    String latestError = '';
    if (checkLatest) {
      try {
        latestVersion = (await _fetchLatestZipRelease('ZaparooProject/zaparoo-frontend'))['version'] ?? '';
      } catch (e) {
        latestError = e.toString();
      }
    }
    final filesInstalled = await _pathExists('/media/fat/zaparoo/MiSTer_Zaparoo') &&
        await _pathExists('/media/fat/zaparoo/frontend') &&
        await _pathExists('/media/fat/zaparoo/menu_zaparoo.rbf');
    final frontendEnabled = await _misterIniHasZaparooFrontendEntry();
    final installedVersion = filesInstalled
        ? (await _readRemoteText('/media/fat/Scripts/.config/zaparoo_frontend/version.txt')).trim()
        : '';
    final installedButNotEnabled = filesInstalled && !frontendEnabled;
    final updateAvailable = filesInstalled &&
        frontendEnabled &&
        latestVersion.isNotEmpty &&
        installedVersion.isNotEmpty &&
        installedVersion != latestVersion;
    return DesktopExtraStatusResult(
      installed: filesInstalled,
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      latestError: latestError,
      updateAvailable: updateAvailable,
      configured: frontendEnabled,
      dataFilePresent: false,
      statusText: !filesInstalled
          ? 'Not installed'
          : installedButNotEnabled
              ? 'Installed but not enabled'
              : updateAvailable
                  ? 'Update available'
                  : 'Installed',
      installLabel: !filesInstalled
          ? 'Install'
          : installedButNotEnabled
              ? 'Enable Frontend'
              : updateAvailable
                  ? 'Update'
                  : 'Installed',
      installEnabled: !filesInstalled || installedButNotEnabled || updateAvailable,
      checkUpdatesEnabled: filesInstalled,
      uploadEnabled: false,
      editConfigEnabled: false,
      uninstallEnabled: filesInstalled,
    );
  }

  Future<void> installOrUpdateZaparooFrontend(void Function(String line) log) async {
    final filesInstalled = await _pathExists('/media/fat/zaparoo/MiSTer_Zaparoo') &&
        await _pathExists('/media/fat/zaparoo/frontend') &&
        await _pathExists('/media/fat/zaparoo/menu_zaparoo.rbf');
    if (filesInstalled) {
      await _patchMisterIniForZaparooFrontend(log);
      log('Zaparoo Frontend enabled successfully.');
      return;
    }
    final release = await _fetchLatestZipRelease('ZaparooProject/zaparoo-frontend');
    final version = release['version']!;
    final zipUrl = release['zip_url']!;
    log('Latest version on GitHub: $version');
    log('Downloading Zaparoo Frontend...');
    final archive = ZipDecoder().decodeBytes(await _downloadBytes(zipUrl));
    final main = _requiredArchiveFile(archive, 'zaparoo/MiSTer_Zaparoo');
    final frontend = _requiredArchiveFile(archive, 'zaparoo/frontend');
    final menu = _requiredArchiveFile(archive, 'zaparoo/menu_zaparoo.rbf');

    await _runOrThrow('mkdir -p /media/fat/zaparoo /media/fat/Scripts/.config/zaparoo_frontend', 'Failed to create Zaparoo Frontend folders');
    await connectionService.runCommand('rm -f /media/fat/zaparoo/MiSTer_Zaparoo /media/fat/zaparoo/frontend /media/fat/zaparoo/launcher /media/fat/zaparoo/menu_zaparoo.rbf');
    log('Leaving existing Zaparoo script untouched.');
    await _writeRemoteBytes('/media/fat/zaparoo/MiSTer_Zaparoo', _fileBytes(main));
    await _writeRemoteBytes('/media/fat/zaparoo/frontend', _fileBytes(frontend));
    await _writeRemoteBytes('/media/fat/zaparoo/menu_zaparoo.rbf', _fileBytes(menu));
    await connectionService.runCommand('chmod +x /media/fat/zaparoo/MiSTer_Zaparoo /media/fat/zaparoo/frontend');
    await _patchMisterIniForZaparooFrontend(log);
    await _writeRemoteText('/media/fat/Scripts/.config/zaparoo_frontend/version.txt', '$version\n');
    log('Zaparoo Frontend installed successfully.');
  }

  Future<void> _ensureMisterIniExists(void Function(String line) log) async {
    if (await _pathExists('/media/fat/MiSTer.ini')) return;
    log('MiSTer.ini not found, downloading fallback MiSTer_example.ini...');
    final fallback = utf8.decode(await _downloadBytes(_fallbackMisterIniUrl), allowMalformed: true);
    await _writeRemoteText('/media/fat/MiSTer.ini', fallback);
  }

  MapEntry<String, String>? _lineKeyValue(String line) {
    final trimmed = line.trim();
    if (trimmed.isEmpty || trimmed.startsWith('#') || trimmed.startsWith(';')) {
      return null;
    }

    final separator = trimmed.indexOf('=');
    if (separator < 0) return null;

    final key = trimmed.substring(0, separator).trim().toLowerCase();
    final value = trimmed.substring(separator + 1).trim();
    return MapEntry(key, value);
  }

  List<String> _stripZaparooFrontendEntriesFromSectionBody(List<String> sectionBody) {
    final cleanedBody = <String>[];
    var index = 0;

    while (index < sectionBody.length) {
      final line = sectionBody[index];
      final stripped = line.trim();

      if (stripped == '```' || stripped == '```ini') {
        final blockLines = <String>[line];
        index += 1;

        while (index < sectionBody.length) {
          blockLines.add(sectionBody[index]);
          if (sectionBody[index].trim() == '```') {
            index += 1;
            break;
          }
          index += 1;
        }

        final blockText = blockLines.join('\n').replaceAll('\r\n', '\n').replaceAll('\r', '\n');
        if (blockText.contains('main=zaparoo/MiSTer_Zaparoo') ||
            blockText.contains('alt_launcher=zaparoo/launcher')) {
          continue;
        }

        cleanedBody.addAll(blockLines);
        continue;
      }

      final entry = _lineKeyValue(line);
      if (entry != null) {
        if (entry.key == 'main' && entry.value == 'zaparoo/MiSTer_Zaparoo') {
          index += 1;
          continue;
        }
        if (entry.key == 'alt_launcher' && entry.value == 'zaparoo/launcher') {
          index += 1;
          continue;
        }
      }

      cleanedBody.add(line);
      index += 1;
    }

    return cleanedBody;
  }

  bool _misterIniTextHasZaparooFrontendEntry(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    var inMisterSection = false;

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
        inMisterSection = trimmed.toLowerCase() == '[mister]';
        continue;
      }

      if (!inMisterSection) continue;

      final entry = _lineKeyValue(line);
      if (entry == null) continue;
      if (entry.key == 'main' && entry.value == 'zaparoo/MiSTer_Zaparoo') {
        return true;
      }
    }

    return false;
  }

  Future<bool> _misterIniHasZaparooFrontendEntry() async {
    if (!await _pathExists('/media/fat/MiSTer.ini')) return false;
    final current = await _readRemoteText('/media/fat/MiSTer.ini');
    return _misterIniTextHasZaparooFrontendEntry(current);
  }

  String _patchMisterIniTextForZaparooFrontend(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }

    final start = lines.indexWhere((line) => line.trim().toLowerCase() == '[mister]');
    if (start == -1) {
      final patched = <String>[
        '[MiSTer]',
        '',
        'main=zaparoo/MiSTer_Zaparoo',
        '',
        ...lines,
      ];
      return '${patched.join('\n').trimRight()}\n';
    }

    var end = lines.length;
    for (var i = start + 1; i < lines.length; i++) {
      if (lines[i].trim().startsWith('[')) {
        end = i;
        break;
      }
    }

    final before = lines.sublist(0, start + 1);
    final sectionBody = lines.sublist(start + 1, end);
    final after = lines.sublist(end);
    final cleanedBody = _stripZaparooFrontendEntriesFromSectionBody(sectionBody);

    while (cleanedBody.isNotEmpty && cleanedBody.last.trim().isEmpty) {
      cleanedBody.removeLast();
    }

    final patched = <String>[];
    patched.addAll(before);
    patched.addAll(cleanedBody);
    patched.add('');
    patched.add('main=zaparoo/MiSTer_Zaparoo');

    if (after.isNotEmpty) {
      patched.add('');
      patched.addAll(after);
    }

    return '${patched.join('\n').trimRight()}\n';
  }

  String _removeZaparooFrontendEntriesFromMisterIniText(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }

    final start = lines.indexWhere((line) => line.trim().toLowerCase() == '[mister]');
    if (start == -1) {
      final trimmed = lines.join('\n').trimRight();
      return trimmed.isEmpty ? '' : '$trimmed\n';
    }

    var end = lines.length;
    for (var i = start + 1; i < lines.length; i++) {
      if (lines[i].trim().startsWith('[')) {
        end = i;
        break;
      }
    }

    final before = lines.sublist(0, start + 1);
    final sectionBody = lines.sublist(start + 1, end);
    final after = lines.sublist(end);
    final cleanedBody = _stripZaparooFrontendEntriesFromSectionBody(sectionBody);

    while (cleanedBody.isNotEmpty && cleanedBody.last.trim().isEmpty) {
      cleanedBody.removeLast();
    }

    final patched = <String>[];
    patched.addAll(before);
    patched.addAll(cleanedBody);

    if (after.isNotEmpty) {
      if (patched.isNotEmpty && patched.last.trim().isNotEmpty) {
        patched.add('');
      }
      patched.addAll(after);
    }

    final trimmed = patched.join('\n').trimRight();
    return trimmed.isEmpty ? '' : '$trimmed\n';
  }

  Future<void> _patchMisterIniForZaparooFrontend(void Function(String line) log) async {
    await _ensureMisterIniExists(log);
    final current = await _readRemoteText('/media/fat/MiSTer.ini');
    final patched = _patchMisterIniTextForZaparooFrontend(current);
    await _writeRemoteText('/media/fat/MiSTer.ini', patched);
    log('Updated [MiSTer] section in MiSTer.ini for Zaparoo Frontend');
  }

  Future<void> enableZaparooFrontend(void Function(String line) log) async {
    await _patchMisterIniForZaparooFrontend(log);
    log('Zaparoo Frontend enabled successfully.');
  }

  Future<void> disableZaparooFrontend(void Function(String line) log) async {
    if (await _pathExists('/media/fat/MiSTer.ini')) {
      final current = await _readRemoteText('/media/fat/MiSTer.ini');
      final updated = _removeZaparooFrontendEntriesFromMisterIniText(current);
      await _writeRemoteText('/media/fat/MiSTer.ini', updated);
    }
    log('Zaparoo Frontend disabled.');
  }

  Future<void> uninstallZaparooFrontend(void Function(String line) log) async {
    log('Removing Zaparoo Frontend files...');
    await connectionService.runCommand('rm -f /media/fat/zaparoo/MiSTer_Zaparoo /media/fat/zaparoo/frontend /media/fat/zaparoo/launcher /media/fat/zaparoo/menu_zaparoo.rbf /media/fat/Scripts/.config/zaparoo_frontend/version.txt /media/fat/Scripts/.config/zaparoo_launcher/version.txt');
    if (await _pathExists('/media/fat/MiSTer.ini')) {
      final current = await _readRemoteText('/media/fat/MiSTer.ini');
      final updated = _removeZaparooFrontendEntriesFromMisterIniText(current);
      await _writeRemoteText('/media/fat/MiSTer.ini', updated);
      log('Removed Zaparoo Frontend entries from MiSTer.ini.');
    }
    await connectionService.runCommand('rmdir /media/fat/Scripts/.config/zaparoo_frontend 2>/dev/null || true');
    log('Leaving existing Zaparoo script untouched.');
  }


  Future<bool> _misterIniHasRaBlock() async {
    final current = await _readRemoteText('/media/fat/MiSTer.ini');
    final normalized = current.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    return RegExp(
      r'^\[RA_\*\]\s*\nmain\s*=\s*MiSTer_RA\s*$',
      multiLine: true,
    ).hasMatch(normalized);
  }

  Iterable<Map<String, String>> get _raSelectableSources sync* {
    for (final source in _raSources) {
      if (source['key'] == 'main') continue;
      yield source;
    }
  }

  Future<bool> _isRaBaseInstalled() async {
    return await _pathExists('/media/fat/MiSTer_RA') &&
        await _pathExists('/media/fat/retroachievements.cfg') &&
        await _pathExists('/media/fat/achievement.wav') &&
        await _misterIniHasRaBlock();
  }

  Future<RaCoreComponentStatus> _raComponentStatus(
    Map<String, String> source, {
    Map<String, dynamic>? versionsPayload,
    bool checkLatest = false,
  }) async {
    final key = source['key']!;
    final title = source['title']!;
    final coreInstalled = await _pathExists('/media/fat/_RA_Cores/Cores/$title.rbf');
    final mglInstalled = await _pathExists('/media/fat/_RA_Cores/$title.mgl');
    var versionKnown = false;
    var updateAvailable = false;

    if (checkLatest && coreInstalled && mglInstalled) {
      try {
        final payload = versionsPayload ?? await _readRaCoreVersionsPayload();
        final release = await _fetchLatestRelease(source['repo']!);
        final latestVersion = release['version'] ?? '';
        final installedVersion = _installedRaCoreVersionFor(payload, key);
        versionKnown = latestVersion.isNotEmpty;
        updateAvailable = latestVersion.isNotEmpty && installedVersion != latestVersion;
      } catch (_) {}
    }

    return RaCoreComponentStatus(
      key: key,
      title: title,
      coreInstalled: coreInstalled,
      mglInstalled: mglInstalled,
      versionKnown: versionKnown,
      updateAvailable: updateAvailable,
    );
  }

  Future<List<RaCoreComponentStatus>> getRaCoreComponentStatuses({
    bool checkLatest = false,
  }) async {
    final versionsPayload = checkLatest ? await _readRaCoreVersionsPayload() : null;
    final statuses = <RaCoreComponentStatus>[];
    for (final source in _raSelectableSources) {
      statuses.add(await _raComponentStatus(
        source,
        versionsPayload: versionsPayload,
        checkLatest: checkLatest,
      ));
    }
    return statuses;
  }

  Future<void> ensureRaCoresConfig(void Function(String line) log) async {
    if (await _pathExists('/media/fat/retroachievements.cfg')) {
      log('Keeping existing /media/fat/retroachievements.cfg');
      return;
    }
    await _writeRemoteText('/media/fat/retroachievements.cfg', _raDefaultConfig);
    log('Created default /media/fat/retroachievements.cfg');
  }

  Future<bool> _isRaCoresFullyInstalled() async {
    if (!await _isRaBaseInstalled()) return false;
    final statuses = await getRaCoreComponentStatuses();
    return statuses.isNotEmpty && statuses.every((status) => status.installed);
  }

  Future<bool> _isRaCoresPartiallyInstalled() async {
    if (await _pathExists('/media/fat/MiSTer_RA')) return true;
    if (await _pathExists('/media/fat/retroachievements.cfg')) return true;
    if (await _pathExists('/media/fat/achievement.wav')) return true;
    if (await _pathExists('/media/fat/Scripts/.config/ra_cores/versions.json')) return true;
    if (await _globExists('/media/fat/_RA_Cores/*.mgl')) return true;
    if (await _globExists('/media/fat/_RA_Cores/Cores/*.rbf')) return true;
    if (await _misterIniHasRaBlock()) return true;
    return false;
  }


  String _removeRaWildcardBlocksFromMisterIni(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    final output = <String>[];
    var index = 0;

    while (index < lines.length) {
      final line = lines[index];
      if (line.trim() == '[RA_*]') {
        final block = <String>[line];
        var nextIndex = index + 1;

        while (nextIndex < lines.length) {
          final nextLine = lines[nextIndex];
          if (RegExp(r'^\s*\[[^\]]+\]\s*$').hasMatch(nextLine)) {
            break;
          }
          block.add(nextLine);
          nextIndex += 1;
        }

        final hasRaMain = block.skip(1).any(
          (blockLine) => RegExp(r'^\s*main\s*=\s*MiSTer_RA\s*$').hasMatch(blockLine),
        );

        if (hasRaMain) {
          index = nextIndex;
          continue;
        }
      }

      output.add(line);
      index += 1;
    }

    final cleaned = output.join('\n').replaceAll(RegExp(r'\n{3,}'), '\n\n').trimRight();
    return cleaned.isEmpty ? '' : '$cleaned\n';
  }

  Future<DesktopExtraStatusResult> getRaCoresStatus({bool checkLatest = true}) async {
    String latestVersion = '';
    String latestError = '';
    final baseInstalled = await _isRaBaseInstalled();
    final partial = await _isRaCoresPartiallyInstalled();
    final versionsPayload = await _readRaCoreVersionsPayload();
    final componentStatuses = <RaCoreComponentStatus>[];
    var updateAvailable = false;

    for (final source in _raSelectableSources) {
      final status = await _raComponentStatus(
        source,
        versionsPayload: versionsPayload,
        checkLatest: checkLatest,
      );
      componentStatuses.add(status);
      if (status.incomplete) updateAvailable = true;
      if (status.installed && status.updateAvailable) updateAvailable = true;
    }

    if (checkLatest) {
      try {
        for (final source in _raSelectableSources) {
          final installed = componentStatuses.any(
            (status) => status.key == source['key'] && status.installed,
          );
          if (!installed) continue;
          final release = await _fetchLatestRelease(source['repo']!);
          latestVersion = release['version'] ?? latestVersion;
          if (latestVersion.isNotEmpty) break;
        }
      } catch (e) {
        latestError = e.toString();
      }
    }

    final installedCount = componentStatuses.where((status) => status.installed).length;
    final missingCount = componentStatuses.where((status) => status.missing).length;
    final incompleteCount = componentStatuses.where((status) => status.incomplete).length;
    final installed = baseInstalled && installedCount > 0;
    final configured = (installed || partial) &&
        (await readRaCoresConfig()).password.trim().isNotEmpty;
    final installedVersion = (installed || partial) ? 'installed' : '';
    final installEnabled = updateAvailable || !baseInstalled || missingCount > 0;
    final installLabel = updateAvailable
        ? 'Update'
        : baseInstalled && missingCount == 0
            ? 'Installed'
            : 'Install';

    return DesktopExtraStatusResult(
      installed: installed,
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      latestError: latestError,
      updateAvailable: updateAvailable,
      configured: configured,
      dataFilePresent: false,
      statusText: updateAvailable
          ? '▲ Update available'
          : installed
              ? configured
                  ? '✓ Installed, configured'
                  : '✓ Installed, not configured'
              : partial
                  ? '⚠ Files missing'
                  : '✗ Not installed',
      installLabel: installLabel,
      installEnabled: installEnabled,
      checkUpdatesEnabled: installedCount > 0,
      uploadEnabled: false,
      editConfigEnabled: installed || partial,
      uninstallEnabled: installedCount > 0 || partial,
    );
  }

  Future<void> installOrUpdateRaCores(
    void Function(String line) log, {
    List<String>? selectedKeys,
  }) async {
    await _runOrThrow('mkdir -p /media/fat/_RA_Cores /media/fat/_RA_Cores/Cores /media/fat/Scripts/.config/ra_cores', 'Failed to create RetroAchievement Cores folders');
    await _ensureMisterIniExists(log);

    final baseInstalled = await _isRaBaseInstalled();
    final existingConfigPresent = await _pathExists('/media/fat/retroachievements.cfg');
    final versionsPayload = await _readRaCoreVersionsPayload();
    final componentStatuses = await getRaCoreComponentStatuses(checkLatest: true);
    final updatedVersions = Map<String, dynamic>.from(
      (versionsPayload['sources'] as Map<String, dynamic>? ?? <String, dynamic>{}),
    );
    var changedCount = 0;
    var skippedCount = 0;

    final targetKeys = <String>{};
    if (selectedKeys != null) {
      targetKeys.addAll(selectedKeys);
    } else {
      for (final status in componentStatuses) {
        if (status.installed && status.updateAvailable) targetKeys.add(status.key);
        if (status.incomplete) targetKeys.add(status.key);
      }
      if (targetKeys.isEmpty && !baseInstalled) {
        targetKeys.addAll(_raSelectableSources.map((source) => source['key']!));
      }
    }

    if (targetKeys.isEmpty && baseInstalled) {
      log('RetroAchievement Cores are already up to date.');
      return;
    }

    for (final source in _raSources) {
      final repo = source['repo']!;
      final key = source['key']!;
      final title = source['title']!;
      final kind = source['kind']!;
      final isMain = key == 'main';
      final shouldInstall = isMain ? !baseInstalled || selectedKeys == null : targetKeys.contains(key);
      if (!shouldInstall) continue;

      final release = await _fetchLatestRelease(repo);
      final version = release['version'] ?? '';

      if (!isMain && selectedKeys == null && version.isNotEmpty &&
          _installedRaCoreVersionFor(versionsPayload, key) == version &&
          componentStatuses.any((status) => status.key == key && status.installed)) {
        skippedCount += 1;
        updatedVersions[key] = _raCoreVersionEntry(source, release, version);
        continue;
      }

      final payload = json.decode(release['body']!) as Map<String, dynamic>;
      final assets = payload['assets'] as List<dynamic>;

      if (kind == 'main_zip') {
        final asset = assets.cast<Map<String, dynamic>>().firstWhere(
          (asset) => (asset['name'] ?? '').toString().toLowerCase().endsWith('.zip'),
        );
        log('Downloading $title $version...');
        final archive = ZipDecoder().decodeBytes(await _downloadBytes(asset['browser_download_url'].toString()));
        for (final file in archive.files) {
          if (!file.isFile) continue;
          final basename = file.name.replaceAll('\\', '/').split('/').last;
          if (basename == 'MiSTer') {
            await _writeRemoteBytes('/media/fat/MiSTer_RA', _fileBytes(file));
            await connectionService.runCommand('chmod +x /media/fat/MiSTer_RA');
            log('Installed /media/fat/MiSTer_RA');
          } else if (basename == 'achievement.wav') {
            await _writeRemoteBytes('/media/fat/achievement.wav', _fileBytes(file));
            log('Installed /media/fat/achievement.wav');
          } else if (basename == 'retroachievements.cfg' && !existingConfigPresent) {
            await _writeRemoteBytes('/media/fat/retroachievements.cfg', _fileBytes(file));
            log('Installed /media/fat/retroachievements.cfg');
          }
        }
        if (!existingConfigPresent && !await _pathExists('/media/fat/retroachievements.cfg')) {
          await _writeRemoteText('/media/fat/retroachievements.cfg', _raDefaultConfig);
        }
      } else {
        Map<String, dynamic>? selected;
        for (final asset in assets.cast<Map<String, dynamic>>()) {
          final name = (asset['name'] ?? '').toString().toLowerCase();
          if (name.endsWith('.rbf') || name.endsWith('.rbf.zip') || name.endsWith('.zip')) {
            selected = asset;
            break;
          }
        }
        if (selected == null) throw Exception('No RBF asset found for $repo.');
        log('Downloading $title $version...');
        final url = selected['browser_download_url'].toString();
        final name = (selected['name'] ?? '').toString().toLowerCase();
        if (name.endsWith('.zip')) {
          final archive = ZipDecoder().decodeBytes(await _downloadBytes(url));
          ArchiveFile? rbf;
          for (final file in archive.files) {
            if (file.isFile && file.name.toLowerCase().endsWith('.rbf')) {
              rbf = file;
              break;
            }
          }
          if (rbf == null) throw Exception('No RBF found inside $repo ZIP.');
          await _writeRemoteBytes('/media/fat/_RA_Cores/Cores/$title.rbf', _fileBytes(rbf));
        } else {
          await _writeRemoteBytes('/media/fat/_RA_Cores/Cores/$title.rbf', await _downloadBytes(url));
        }
        await _writeRemoteText('/media/fat/_RA_Cores/$title.mgl', '<mistergamedescription>\n    <rbf>_RA_Cores/Cores/$title</rbf>\n    <setname same_dir="1">RA_$title</setname>\n</mistergamedescription>\n');
        log('Installed $title RA core');
      }

      if (version.isNotEmpty) {
        updatedVersions[key] = _raCoreVersionEntry(source, release, version);
      }
      changedCount += 1;
    }

    await _ensureRaIniBlock(log);
    await _writeRemoteText(
      '/media/fat/Scripts/.config/ra_cores/versions.json',
      '${const JsonEncoder.withIndent('  ').convert(<String, dynamic>{'sources': updatedVersions})}\n',
    );

    if (changedCount == 0) {
      log('RetroAchievement Cores are already up to date.');
    } else if (selectedKeys == null && baseInstalled) {
      log('RetroAchievement Cores update complete. Updated $changedCount source(s), skipped $skippedCount current source(s).');
    } else {
      log('RetroAchievement Cores install complete. Installed $changedCount source(s).');
    }
  }

  Future<Map<String, dynamic>> _readRaCoreVersionsPayload() async {
    final versionsText = await _readRemoteText('/media/fat/Scripts/.config/ra_cores/versions.json');
    if (versionsText.trim().isEmpty) {
      return <String, dynamic>{'sources': <String, dynamic>{}};
    }

    try {
      final decoded = json.decode(versionsText);
      if (decoded is! Map<String, dynamic>) {
        return <String, dynamic>{'sources': <String, dynamic>{}};
      }

      final sources = decoded['sources'];
      if (sources is Map<String, dynamic>) {
        return <String, dynamic>{
          ...decoded,
          'sources': Map<String, dynamic>.from(sources),
        };
      }

      final migratedSources = <String, dynamic>{};
      for (final source in _raSources) {
        final key = source['key'];
        if (key == null) continue;
        final value = decoded[key];
        if (value == null || value.toString().trim().isEmpty) continue;
        migratedSources[key] = <String, dynamic>{'version': value.toString()};
      }

      return <String, dynamic>{'sources': migratedSources};
    } catch (_) {
      return <String, dynamic>{'sources': <String, dynamic>{}};
    }
  }

  String _installedRaCoreVersionFor(Map<String, dynamic> versionsPayload, String key) {
    final sources = versionsPayload['sources'];
    if (sources is! Map<String, dynamic>) return '';

    final sourceInfo = sources[key];
    if (sourceInfo is Map<String, dynamic>) {
      return sourceInfo['version']?.toString() ?? '';
    }

    return sourceInfo?.toString() ?? '';
  }

  Map<String, dynamic> _raCoreVersionEntry(
    Map<String, String> source,
    Map<String, String> release,
    String version,
  ) {
    final key = source['key'] ?? '';
    final title = source['title'] ?? '';
    final kind = source['kind'] ?? '';
    final assetName = _selectedRaAssetName(release, kind);

    return <String, dynamic>{
      'version': version,
      'files': key == 'main'
          ? <String>[
              '/media/fat/MiSTer_RA',
              '/media/fat/achievement.wav',
              '/media/fat/retroachievements.cfg',
            ]
          : <String>[
              '/media/fat/_RA_Cores/Cores/$title.rbf',
              '/media/fat/_RA_Cores/$title.mgl',
            ],
      'asset': assetName,
    };
  }

  String _selectedRaAssetName(Map<String, String> release, String kind) {
    try {
      final payload = json.decode(release['body'] ?? '{}') as Map<String, dynamic>;
      final assets = payload['assets'] as List<dynamic>? ?? <dynamic>[];

      for (final asset in assets.cast<Map<String, dynamic>>()) {
        final name = (asset['name'] ?? '').toString();
        final lowerName = name.toLowerCase();
        if (kind == 'main_zip') {
          if (lowerName.endsWith('.zip')) return name;
        } else if (lowerName.endsWith('.rbf') ||
            lowerName.endsWith('.rbf.zip') ||
            lowerName.endsWith('.zip')) {
          return name;
        }
      }
    } catch (_) {}

    return '';
  }

  Future<void> _ensureRaIniBlock(void Function(String line) log) async {
    final current = await _readRemoteText('/media/fat/MiSTer.ini');
    final normalized = current.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (RegExp(
      r'^\[RA_\*\]\s*\nmain\s*=\s*MiSTer_RA\s*$',
      multiLine: true,
    ).hasMatch(normalized)) {
      return;
    }
    final cleaned = _removeRaWildcardBlocksFromMisterIni(normalized);
    await _writeRemoteText('/media/fat/MiSTer.ini', '${_normalizeForAppend(cleaned)}[RA_*]\nmain=MiSTer_RA\n');
    log('Added RetroAchievement Cores block to MiSTer.ini');
  }

  Future<void> uninstallRaCores(
    void Function(String line) log, {
    List<String>? selectedKeys,
  }) async {
    final statuses = await getRaCoreComponentStatuses();
    final installedKeys = statuses.where((status) => status.installed || status.incomplete).map((status) => status.key).toSet();
    final keysToRemove = selectedKeys == null ? installedKeys : selectedKeys.toSet();
    final fullUninstall = selectedKeys == null || installedKeys.difference(keysToRemove).isEmpty;

    if (keysToRemove.isNotEmpty) {
      log('Removing selected RetroAchievement Cores...');
      for (final source in _raSelectableSources) {
        final key = source['key']!;
        if (!keysToRemove.contains(key)) continue;
        final title = source['title']!;
        await connectionService.runCommand('rm -f ${_quote('/media/fat/_RA_Cores/Cores/$title.rbf')} ${_quote('/media/fat/_RA_Cores/$title.mgl')}');
        log('Removed $title RA core');
      }
    }

    if (fullUninstall) {
      log('Removing RetroAchievement Cores main files...');
      await connectionService.runCommand('rm -rf /media/fat/_RA_Cores /media/fat/_RA\\ Cores /media/fat/Scripts/.config/ra_cores');
      await connectionService.runCommand('rm -f /media/fat/MiSTer_RA /media/fat/MiSTer_RA.ini /media/fat/achievement.wav');
      log('Kept /media/fat/retroachievements.cfg');
      final current = await _readRemoteText('/media/fat/MiSTer.ini');
      final updated = _removeRaWildcardBlocksFromMisterIni(current);
      await _writeRemoteText('/media/fat/MiSTer.ini', updated);
    } else {
      final versionsPayload = await _readRaCoreVersionsPayload();
      final updatedVersions = Map<String, dynamic>.from(
        (versionsPayload['sources'] as Map<String, dynamic>? ?? <String, dynamic>{}),
      );
      for (final key in keysToRemove) {
        updatedVersions.remove(key);
      }
      await _writeRemoteText(
        '/media/fat/Scripts/.config/ra_cores/versions.json',
        '${const JsonEncoder.withIndent('  ').convert(<String, dynamic>{'sources': updatedVersions})}\n',
      );
      log('RetroAchievement Cores uninstall complete.');
    }
  }

  Future<RaCoresConfig> readRaCoresConfig() async {
    var text = await _readRemoteText('/media/fat/retroachievements.cfg');
    if (text.trim().isEmpty) text = _raDefaultConfig;
    final values = <String, String>{};
    for (final line in text.replaceAll('\r\n', '\n').split('\n')) {
      if (!line.contains('=')) continue;
      final index = line.indexOf('=');
      values[line.substring(0, index).trim()] = line.substring(index + 1).trim();
    }
    return RaCoresConfig(values);
  }

  Future<void> writeRaCoresConfig(RaCoresConfig config) async {
    final keys = [
      'username',
      'password',
      'show_challenge_show_popup',
      'show_challenge_hide_popup',
      'show_progress_popups',
      'show_progress_name',
      'leaderboards-enabled',
      'debug',
      'hardcore',
    ];
    final lines = <String>[];
    for (final key in keys) {
      lines.add('$key=${config.values[key] ?? ''}');
    }
    await _writeRemoteText('/media/fat/retroachievements.cfg', '${lines.join('\n')}\n');
  }

  Future<Mms2GbCoreRelease> _fetchLatestMms2GbCoreRelease() async {
    final pattern = RegExp(r'^Gameboy_(\d{8})\.rbf$', caseSensitive: false);
    final apiUrl = Uri.parse(
      'https://api.github.com/repos/Heber-co-uk/Gameboy_MiSTer_Cart/contents/releases?ref=master',
    );

    final response = await http.get(
      apiUrl,
      headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'MiSTerCompanionMobile',
      },
    );

    if (response.statusCode == 200) {
      final decoded = json.decode(response.body);
      if (decoded is List<dynamic>) {
        Mms2GbCoreRelease? latest;

        for (final item in decoded) {
          if (item is! Map<String, dynamic>) continue;
          final name = (item['name'] ?? '').toString();
          final match = pattern.firstMatch(name);
          if (match == null) continue;

          final version = match.group(1)!;
          final downloadUrl = (item['download_url'] ?? '').toString();
          if (downloadUrl.isEmpty) continue;

          final candidate = Mms2GbCoreRelease(
            version: version,
            fileName: name,
            downloadUrl: downloadUrl,
          );

          if (latest == null || candidate.version.compareTo(latest.version) > 0) {
            latest = candidate;
          }
        }

        if (latest != null) return latest;
      }
    }

    final htmlResponse = await http.get(
      Uri.parse('https://github.com/Heber-co-uk/Gameboy_MiSTer_Cart/tree/master/releases'),
      headers: _githubHtmlHeaders(),
    );

    if (htmlResponse.statusCode == 200) {
      Mms2GbCoreRelease? latest;
      final htmlPattern = RegExp(r'Gameboy_(\d{8})\.rbf', caseSensitive: false);
      final seen = <String>{};

      for (final match in htmlPattern.allMatches(htmlResponse.body)) {
        final fileName = match.group(0)!;
        if (!seen.add(fileName.toLowerCase())) continue;

        final version = match.group(1)!;
        final candidate = Mms2GbCoreRelease(
          version: version,
          fileName: fileName,
          downloadUrl:
              'https://raw.githubusercontent.com/Heber-co-uk/Gameboy_MiSTer_Cart/master/releases/$fileName',
        );
        if (latest == null || candidate.version.compareTo(latest.version) > 0) {
          latest = candidate;
        }
      }
      if (latest != null) return latest;
    }

    throw Exception('Unable to find the latest MMS2 GB Core RBF file.');
  }

  Future<String> _readInstalledMms2GbCoreVersion() async {
    final result = await connectionService.runCommand(
      "for f in /media/fat/MMS2/Gameboy_*.rbf; do [ -e \"\$f\" ] && basename \"\$f\"; done | sort | tail -n 1",
    );
    if (!result.success) return '';

    final names = result.message
        .trim()
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .toList();
    final name = names.isEmpty ? '' : names.last.trim();
    final match = RegExp(r'^Gameboy_(\d{8})\.rbf$', caseSensitive: false).firstMatch(name);
    return match?.group(1) ?? '';
  }

  Future<bool> _isMms2GbCoreInstalled() async {
    return await _globExists('/media/fat/MMS2/Gameboy_*.rbf') &&
        await _pathExists('/media/fat/Load GB-GBC Cartridge.mgl') &&
        await _pathExists('/media/fat/config/MMS2_GB_Cart.CFG');
  }

  Future<DesktopExtraStatusResult> getMms2GbCoreStatus({bool checkLatest = false}) async {
    String latestVersion = '';
    String latestError = '';

    if (checkLatest) {
      try {
        latestVersion = (await _fetchLatestMms2GbCoreRelease()).version;
      } catch (e) {
        latestError = e.toString();
      }
    }

    final installed = await _isMms2GbCoreInstalled();
    final installedVersion = installed ? await _readInstalledMms2GbCoreVersion() : '';
    final updateAvailable = installed &&
        latestVersion.isNotEmpty &&
        (installedVersion.isEmpty || installedVersion != latestVersion);

    return DesktopExtraStatusResult(
      installed: installed,
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      latestError: latestError,
      updateAvailable: updateAvailable,
      configured: installed,
      dataFilePresent: false,
      statusText: !installed
          ? 'Not installed'
          : updateAvailable
              ? 'Update available'
              : 'Installed',
      installLabel: installed ? (updateAvailable ? 'Update' : 'Installed') : 'Install',
      installEnabled: !installed || updateAvailable,
      checkUpdatesEnabled: installed,
      uploadEnabled: false,
      editConfigEnabled: false,
      uninstallEnabled: installed,
    );
  }

  Future<void> installOrUpdateMms2GbCore(void Function(String line) log) async {
    final latest = await _fetchLatestMms2GbCoreRelease();
    final corePath = '/media/fat/MMS2/${latest.fileName}';

    log('Latest MMS2 GB Core: ${latest.fileName}');
    log('Downloading core...');
    final coreBytes = await _downloadBytes(latest.downloadUrl);

    log('Downloading launcher MGL...');
    final mglBytes = await _downloadBytes(
      'https://raw.githubusercontent.com/Anime0t4ku/mister-companion/main/assets/Load%20GB-GBC%20Cartridge.mgl',
    );

    log('Downloading cartridge config...');
    final cfgBytes = await _downloadBytes(
      'https://raw.githubusercontent.com/Anime0t4ku/mister-companion/main/assets/MMS2_GB_Cart.CFG',
    );

    await _runOrThrow('mkdir -p /media/fat/MMS2 /media/fat/config', 'Failed to create MMS2 folders');

    log('Uploading core: $corePath');
    await _writeRemoteBytes(corePath, coreBytes);

    log('Removing older MMS2 GB Core files...');
    await connectionService.runCommand(
      'for f in /media/fat/MMS2/Gameboy_*.rbf; do [ -e "\$f" ] || continue; [ "\$f" = ${_quote(corePath)} ] && continue; rm -f "\$f"; done',
    );

    log('Uploading launcher: /media/fat/Load GB-GBC Cartridge.mgl');
    await _writeRemoteBytes('/media/fat/Load GB-GBC Cartridge.mgl', mglBytes);

    log('Uploading config: /media/fat/config/MMS2_GB_Cart.CFG');
    await _writeRemoteBytes('/media/fat/config/MMS2_GB_Cart.CFG', cfgBytes);

    log('MMS2 GB Core installed successfully.');
  }

  Future<void> uninstallMms2GbCore(void Function(String line) log) async {
    log('Removing MMS2 GB Core files...');
    await connectionService.runCommand('for f in /media/fat/MMS2/Gameboy_*.rbf; do [ -e "\$f" ] && rm -f "\$f"; done');
    await connectionService.runCommand('rm -f ${_quote('/media/fat/Load GB-GBC Cartridge.mgl')} ${_quote('/media/fat/config/MMS2_GB_Cart.CFG')}');
    await connectionService.runCommand('rmdir /media/fat/MMS2 2>/dev/null || true');
    log('MMS2 GB Core removed.');
  }

  Future<PapriumMegaDriveRelease> _fetchLatestPapriumMegaDriveRelease() async {
    final release = await _fetchLatestRelease(_papriumRepo);
    final assets = json.decode(release['assets'] ?? '[]') as List<dynamic>;
    final pattern = RegExp(r'^MegaDrive_Paprium_(\d{8})\.rbf$', caseSensitive: false);

    PapriumMegaDriveRelease? latest;

    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) continue;
      final name = (asset['name'] ?? '').toString();
      final url = (asset['browser_download_url'] ?? '').toString();
      final match = pattern.firstMatch(name);
      if (match == null || url.isEmpty) continue;

      final candidate = PapriumMegaDriveRelease(
        version: match.group(1)!,
        fileName: name,
        downloadUrl: url,
      );

      if (latest == null || candidate.version.compareTo(latest.version) > 0) {
        latest = candidate;
      }
    }

    if (latest != null) return latest;

    throw Exception('Unable to find the latest Paprium MegaDrive RBF release asset.');
  }

  Future<String> _readInstalledPapriumMegaDriveVersion() async {
    final result = await connectionService.runCommand(
      'for f in ${_quote(_papriumCoresDir)}/MegaDrive_Paprium_*.rbf; do [ -e "\$f" ] && basename "\$f"; done | sort | tail -n 1',
    );
    if (!result.success) return '';

    final names = result.message
        .trim()
        .split('\n')
        .where((line) => line.trim().isNotEmpty)
        .toList();
    final name = names.isEmpty ? '' : names.last.trim();
    final match = RegExp(r'^MegaDrive_Paprium_(\d{8})\.rbf$', caseSensitive: false).firstMatch(name);
    return match?.group(1) ?? '';
  }

  Future<bool> _isPapriumMegaDriveInstalled() async {
    return await _globExists('$_papriumCoresDir/MegaDrive_Paprium_*.rbf') &&
        await _pathExists(_papriumMglPath) &&
        await _pathExists(_papriumGameDir);
  }

  Future<DesktopExtraStatusResult> getPapriumMegaDriveStatus({bool checkLatest = false}) async {
    String latestVersion = '';
    String latestError = '';

    if (checkLatest) {
      try {
        latestVersion = (await _fetchLatestPapriumMegaDriveRelease()).version;
      } catch (e) {
        latestError = e.toString();
      }
    }

    final installed = await _isPapriumMegaDriveInstalled();
    final installedVersion = installed ? await _readInstalledPapriumMegaDriveVersion() : '';
    final updateAvailable = installed &&
        latestVersion.isNotEmpty &&
        (installedVersion.isEmpty || installedVersion != latestVersion);

    return DesktopExtraStatusResult(
      installed: installed,
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      latestError: latestError,
      updateAvailable: updateAvailable,
      configured: installed,
      dataFilePresent: false,
      statusText: !installed
          ? 'Not installed'
          : updateAvailable
              ? 'Update available'
              : 'Installed',
      installLabel: installed ? (updateAvailable ? 'Update' : 'Installed') : 'Install',
      installEnabled: !installed || updateAvailable,
      checkUpdatesEnabled: installed,
      uploadEnabled: false,
      editConfigEnabled: false,
      uninstallEnabled: installed,
    );
  }

  Future<void> installOrUpdatePapriumMegaDrive(void Function(String line) log) async {
    final latest = await _fetchLatestPapriumMegaDriveRelease();
    final corePath = '$_papriumCoresDir/${latest.fileName}';

    log('Latest Paprium MegaDrive core: ${latest.fileName}');
    log('Downloading core from Pezz82 release...');
    final coreBytes = await _downloadBytes(latest.downloadUrl);

    log('Downloading launcher MGL...');
    final mglBytes = await _downloadBytes(_papriumMglUrl);

    await _runOrThrow(
      'mkdir -p ${_quote(_papriumCoresDir)} ${_quote(_papriumGameDir)}',
      'Failed to create Paprium MegaDrive folders',
    );

    log('Uploading core: $corePath');
    await _writeRemoteBytes(corePath, coreBytes);

    log('Removing older Paprium MegaDrive core files...');
    await connectionService.runCommand(
      'for f in ${_quote(_papriumCoresDir)}/MegaDrive_Paprium_*.rbf; do [ -e "\$f" ] || continue; [ "\$f" = ${_quote(corePath)} ] && continue; rm -f "\$f"; done',
    );

    log('Uploading launcher: $_papriumMglPath');
    await _writeRemoteBytes(_papriumMglPath, mglBytes);

    await _runOrThrow('mkdir -p ${_quote(_papriumGameDir)}', 'Failed to create PapriumMD game folder');

    log('Paprium MegaDrive installed successfully.');
  }

  Future<void> uninstallPapriumMegaDrive({
    required bool removeGameFolder,
    required void Function(String line) log,
  }) async {
    log('Removing Paprium MegaDrive core and launcher...');
    await connectionService.runCommand(
      'for f in ${_quote(_papriumCoresDir)}/MegaDrive_Paprium_*.rbf; do [ -e "\$f" ] && rm -f "\$f"; done',
    );
    await connectionService.runCommand('rm -f ${_quote(_papriumMglPath)}');

    if (removeGameFolder) {
      log('Removing PapriumMD game folder...');
      await connectionService.runCommand('rm -rf ${_quote(_papriumGameDir)}');
    } else {
      log('Keeping PapriumMD game folder.');
    }

    await connectionService.runCommand('rmdir ${_quote(_papriumCoresDir)} 2>/dev/null || true');
    await connectionService.runCommand('rmdir ${_quote(_papriumCustomDir)} 2>/dev/null || true');

    log('Paprium MegaDrive removed.');
  }

}
