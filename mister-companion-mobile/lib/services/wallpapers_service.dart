import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';

import '../features/wallpapers/wallpaper_source_state.dart';
import 'connection_service.dart';

class WallpaperSourceDefinition {
  final String key;
  final String title;
  final String installLabel;
  final String updateLabel;
  final String removeConfirmMessage;
  final String dbZipUrl;
  final String rawBaseUrl;
  final List<String> variant43Tokens;
  final String? variant;

  const WallpaperSourceDefinition({
    required this.key,
    required this.title,
    required this.installLabel,
    required this.updateLabel,
    required this.removeConfirmMessage,
    required this.dbZipUrl,
    required this.rawBaseUrl,
    this.variant43Tokens = const ['4x3', '4:3', '4-3'],
    this.variant,
  });
}

class WallpaperItem {
  final String name;
  final String downloadUrl;

  const WallpaperItem({
    required this.name,
    required this.downloadUrl,
  });

  String get lowerName => name.toLowerCase();
}

class WallpapersService {
  static const String wallpapersDir = '/media/fat/wallpapers';

  static const WallpaperSourceDefinition ranny169 = WallpaperSourceDefinition(
    key: 'ranny_169',
    title: 'Ranny Snice Wallpapers',
    installLabel: 'Install 16:9 Wallpapers',
    updateLabel: 'Update 16:9 Wallpapers',
    removeConfirmMessage: 'Remove all Ranny Snice wallpapers from the MiSTer?',
    dbZipUrl:
        'https://raw.githubusercontent.com/Ranny-Snice/Ranny-Snice-Wallpapers/db/db.json.zip',
    rawBaseUrl:
        'https://raw.githubusercontent.com/Ranny-Snice/Ranny-Snice-Wallpapers/main/',
  );

  static const WallpaperSourceDefinition ranny43 = WallpaperSourceDefinition(
    key: 'ranny_43',
    title: 'Ranny Snice Wallpapers',
    installLabel: 'Install 4:3 Wallpapers',
    updateLabel: 'Update 4:3 Wallpapers',
    removeConfirmMessage: 'Remove all Ranny Snice wallpapers from the MiSTer?',
    dbZipUrl:
        'https://raw.githubusercontent.com/Ranny-Snice/Ranny-Snice-Wallpapers/db/db.json.zip',
    rawBaseUrl:
        'https://raw.githubusercontent.com/Ranny-Snice/Ranny-Snice-Wallpapers/main/',
  );

  static const WallpaperSourceDefinition rannyAll = WallpaperSourceDefinition(
    key: 'ranny_all',
    title: 'Ranny Snice Wallpapers',
    installLabel: 'Install Wallpapers',
    updateLabel: 'Update Wallpapers',
    removeConfirmMessage: 'Remove all Ranny Snice wallpapers from the MiSTer?',
    dbZipUrl:
        'https://raw.githubusercontent.com/Ranny-Snice/Ranny-Snice-Wallpapers/db/db.json.zip',
    rawBaseUrl:
        'https://raw.githubusercontent.com/Ranny-Snice/Ranny-Snice-Wallpapers/main/',
  );

  static const WallpaperSourceDefinition pcnChallenge =
      WallpaperSourceDefinition(
        key: 'pcn_challenge',
        title: 'PCN Challenge Wallpapers',
        installLabel: 'Install Wallpapers',
        updateLabel: 'Update Wallpapers',
        removeConfirmMessage:
            'Remove all PCN Challenge wallpapers from the MiSTer?',
        dbZipUrl:
            'https://raw.githubusercontent.com/Anime0t4ku/MiSTerWallpapers/db/db/pcnchallenge.json.zip',
        rawBaseUrl:
            'https://raw.githubusercontent.com/Anime0t4ku/MiSTerWallpapers/main/',
      );

  static const WallpaperSourceDefinition pcnPremium =
      WallpaperSourceDefinition(
        key: 'pcn_premium',
        title: 'PCN Premium Member Wallpapers',
        installLabel: 'Install Wallpapers',
        updateLabel: 'Update Wallpapers',
        removeConfirmMessage:
            'Remove all PCN Premium Member wallpapers from the MiSTer?',
        dbZipUrl:
            'https://raw.githubusercontent.com/Anime0t4ku/MiSTerWallpapers/db/db/pcnpremium.json.zip',
        rawBaseUrl:
            'https://raw.githubusercontent.com/Anime0t4ku/MiSTerWallpapers/main/',
      );

  static const WallpaperSourceDefinition anime0t4ku =
      WallpaperSourceDefinition(
        key: 'anime0t4ku',
        title: 'Anime0t4ku Wallpapers',
        installLabel: 'Install Wallpapers',
        updateLabel: 'Update Wallpapers',
        removeConfirmMessage: 'Remove all 0t4ku wallpapers from the MiSTer?',
        dbZipUrl:
            'https://raw.githubusercontent.com/Anime0t4ku/MiSTerWallpapers/db/db/0t4kuwallpapers.json.zip',
        rawBaseUrl:
            'https://raw.githubusercontent.com/Anime0t4ku/MiSTerWallpapers/main/',
      );

  static const List<WallpaperSourceDefinition> sources = [
    ranny169,
    ranny43,
    pcnChallenge,
    pcnPremium,
    anime0t4ku,
  ];

  final ConnectionService connectionService;

  const WallpapersService({
    required this.connectionService,
  });

  Future<List<WallpaperSourceState>> getAllSourceStates() async {
    final states = <WallpaperSourceState>[];
    for (final source in sources) {
      states.add(await getSourceState(source));
    }
    return states;
  }

  Future<WallpaperSourceState> getSourceState(
    WallpaperSourceDefinition source,
  ) async {
    final repoItems = await _fetchItemsForSource(source);
    final installedFiles = await getInstalledWallpapers();

    final installedSet = installedFiles.map((e) => e.toLowerCase()).toSet();
    final repoNames = repoItems.map((e) => e.lowerName).toSet();

    final installedMatches = repoNames.intersection(installedSet);
    final missing = repoNames.difference(installedSet);

    final hasInstalled = installedMatches.isNotEmpty;
    final hasMissing = missing.isNotEmpty;

    return WallpaperSourceState(
      key: source.key,
      title: source.title,
      hasInstalled: hasInstalled,
      hasMissing: hasMissing,
      isInstallEnabled: !repoItems.isEmpty && (!hasInstalled || hasMissing),
      isRemoveEnabled: hasInstalled,
      installLabel:
          hasInstalled && hasMissing ? source.updateLabel : source.installLabel,
    );
  }

  Future<List<String>> getInstalledWallpapers() async {
    if (!connectionService.isConnected) return const [];

    final result = await connectionService.runCommand(
      'ls -1 $wallpapersDir 2>/dev/null',
    );

    if (!result.success || result.message.trim().isEmpty) {
      return const [];
    }

    return result.message
        .split('\n')
        .map((line) => line.trim().replaceAll('\r', ''))
        .where((line) => line.isNotEmpty)
        .toList();
  }

  Future<bool> wallpaperFolderExists() async {
    if (!connectionService.isConnected) return false;

    final result = await connectionService.runCommand(
      'test -d $wallpapersDir && echo EXISTS',
    );

    return result.success && result.message.contains('EXISTS');
  }

  Future<void> ensureWallpaperFolder() async {
    if (!connectionService.isConnected) return;

    final result = await connectionService.runCommand(
      'mkdir -p $wallpapersDir',
    );

    if (!result.success) {
      throw Exception('Could not create wallpaper folder: ${result.message}');
    }
  }

  Future<StreamedCommandResult> installSource(
    WallpaperSourceDefinition source,
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Fetching wallpaper list...');
      final wallpapers = await _fetchItemsForSource(source);

      if (wallpapers.isEmpty) {
        onLogLine('No wallpapers found.');
        return const StreamedCommandResult(
          success: true,
          output: '',
          error: '',
        );
      }

      await ensureWallpaperFolder();

      final installed = await getInstalledWallpapers();
      final installedSet = installed.map((name) => name.toLowerCase()).toSet();

      int newCount = 0;
      int skippedCount = 0;
      int failedCount = 0;
      final failureMessages = <String>[];
      final pendingUploads = <BatchUploadItem>[];
      final pendingNamesByPath = <String, String>{};

      for (final item in wallpapers) {
        if (installedSet.contains(item.lowerName)) {
          skippedCount++;
          continue;
        }

        onLogLine('Downloading ${item.name}...');
        final data = await _downloadWallpaper(item.downloadUrl);

        if (data == null) {
          failedCount++;
          final message = 'Download failed: ${item.name}';
          failureMessages.add(message);
          onLogLine(message);
          continue;
        }

        final remotePath = '$wallpapersDir/${item.name}';
        pendingUploads.add(
          BatchUploadItem(
            remotePath: remotePath,
            bytes: data,
          ),
        );
        pendingNamesByPath[remotePath] = item.name;
      }

      if (pendingUploads.isNotEmpty) {
        onLogLine('Uploading ${pendingUploads.length} wallpapers...');
        final batchResult = await connectionService.uploadBytesBatch(
          items: pendingUploads,
        );

        final failedSet = batchResult.failedPaths.toSet();

        for (final item in pendingUploads) {
          final name = pendingNamesByPath[item.remotePath] ?? item.remotePath;

          if (failedSet.contains(item.remotePath)) {
            failedCount++;
            String? details;

            for (final error in batchResult.errors) {
              if (error.contains(item.remotePath)) {
                details = error;
                break;
              }
            }

            final message = details == null || details.trim().isEmpty
                ? 'Upload failed: $name'
                : 'Upload failed: $name ($details)';
            failureMessages.add(message);
            onLogLine(message);
          } else {
            newCount++;
            onLogLine('Installed $name');
          }
        }
      }

      onLogLine('');
      onLogLine(
        'Finished. $newCount wallpapers installed, $skippedCount skipped, $failedCount failed.',
      );

      if (failedCount > 0) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: failureMessages.join('\n'),
        );
      }

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Wallpaper install failed: $e',
      );
    }
  }

  Future<StreamedCommandResult> removeSource(
    WallpaperSourceDefinition source,
    void Function(String line) onLogLine,
  ) async {
    try {
      List<WallpaperItem> repoItems;

      if (source.key == 'ranny_all') {
        final pair = await fetchRannyWallpapers(source: source);
        repoItems = [...pair.$1, ...pair.$2];
      } else {
        repoItems = await _fetchItemsForSource(source);
      }

      final repoFiles = repoItems.map((e) => e.name).toSet();
      final installed = await getInstalledWallpapers();

      int removed = 0;
      int failed = 0;
      final failureMessages = <String>[];

      for (final name in installed) {
        if (!repoFiles.contains(name)) {
          continue;
        }

        final result = await connectionService.runCommand(
          "rm -- '${'$wallpapersDir/$name'.replaceAll("'", "'\"'\"'")}' && printf MC_REMOVED",
        );

        if (result.success && result.message.endsWith('MC_REMOVED')) {
          removed++;
          onLogLine('Removed $name');
        } else {
          failed++;
          final details = result.message.trim();
          final message = details.isEmpty
              ? 'Failed to remove $name'
              : 'Failed to remove $name ($details)';
          failureMessages.add(message);
          onLogLine(message);
        }
      }

      onLogLine('');
      onLogLine(
        'Finished. $removed wallpapers removed${failed > 0 ? ', $failed failed' : ''}.',
      );

      if (failed > 0) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: failureMessages.join('\n'),
        );
      }

      return const StreamedCommandResult(
        success: true,
        output: '',
        error: '',
      );
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Wallpaper removal failed: $e',
      );
    }
  }

  Future<(List<WallpaperItem>, List<WallpaperItem>)> fetchRannyWallpapers({WallpaperSourceDefinition source = ranny169}) async {
    final files = await _fetchDbItems(
      source.dbZipUrl,
      rawBase: source.rawBaseUrl,
    );

    final wallpapers169 = <WallpaperItem>[];
    final wallpapers43 = <WallpaperItem>[];

    for (final item in files) {
      final lowerName = item.name.toLowerCase();

      if (source.variant43Tokens.any((token) => lowerName.contains(token.toLowerCase()))) {
        wallpapers43.add(item);
      } else {
        wallpapers169.add(item);
      }
    }

    return (wallpapers169, wallpapers43);
  }

  Future<List<WallpaperItem>> _fetchItemsForSource(
    WallpaperSourceDefinition source,
  ) async {
    final variant = source.variant ?? switch (source.key) {
      'ranny_169' => '169',
      'ranny_43' => '43',
      'ranny_all' => 'all',
      _ => null,
    };
    switch (variant) {
      case '169':
        return (await fetchRannyWallpapers(source: source)).$1;
      case '43':
        return (await fetchRannyWallpapers(source: source)).$2;
      case 'all':
        final pair = await fetchRannyWallpapers(source: source);
        return [...pair.$1, ...pair.$2];
      default:
        return _fetchDbItems(source.dbZipUrl, rawBase: source.rawBaseUrl);
    }
  }

  Future<List<WallpaperItem>> _fetchDbItems(
    String url, {
    String rawBase = '',
  }) async {
    for (final candidateUrl in _candidateDbUrls(url)) {
      final data = await _requestBytes(candidateUrl);
      if (data == null) continue;

      final decoded = _loadDbJsonFromBytes(data, candidateUrl);
      if (decoded == null) continue;

      final items = _normalizeDbItems(decoded, rawBase: rawBase);
      if (items.isNotEmpty) {
        return items;
      }
    }

    return const [];
  }

  List<String> _candidateDbUrls(String url) {
    final urls = <String>[url];
    if (url.toLowerCase().endsWith('.json.zip')) {
      urls.add(url.substring(0, url.length - 4));
    }
    return urls;
  }

  Future<List<int>?> _requestBytes(String url) async {
    final client = HttpClient();

    try {
      for (int attempt = 0; attempt < 2; attempt++) {
        try {
          final request = await client.getUrl(Uri.parse(url));
          request.headers.set(HttpHeaders.userAgentHeader, 'MiSTer-Companion');
          request.headers.set(HttpHeaders.acceptHeader, '*/*');
          request.headers.set(HttpHeaders.cacheControlHeader, 'no-cache');

          final response = await request.close();
          if (response.statusCode != 200) {
            continue;
          }

          final bytes = <int>[];
          await for (final chunk in response) {
            bytes.addAll(chunk);
          }
          return bytes;
        } catch (_) {
          if (attempt == 0) {
            await Future.delayed(const Duration(seconds: 1));
          }
        }
      }
      return null;
    } finally {
      client.close(force: true);
    }
  }

  dynamic _loadDbJsonFromBytes(List<int> data, String sourceUrl) {
    try {
      if (sourceUrl.toLowerCase().endsWith('.zip')) {
        final archive = ZipDecoder().decodeBytes(data);
        for (final file in archive.files) {
          if (!file.isFile) continue;
          if (!file.name.toLowerCase().endsWith('.json')) continue;
          return json.decode(utf8.decode(file.content));
        }
        return null;
      }

      return json.decode(utf8.decode(data));
    } catch (_) {
      return null;
    }
  }

  List<WallpaperItem> _normalizeDbItems(
    dynamic data, {
    String rawBase = '',
  }) {
    final items = <WallpaperItem>[];

    WallpaperItem? buildItem(String repoPath, Map info) {
      if (repoPath.trim().isEmpty) return null;

      final name = repoPath.split('/').last.trim();
      if (name.isEmpty) return null;

      String downloadUrl =
          (info['url'] ?? info['raw_url'] ?? info['download_url'] ?? '')
              .toString()
              .trim();

      if (downloadUrl.isEmpty && rawBase.isNotEmpty) {
        downloadUrl = _joinRawUrl(rawBase, repoPath);
      }

      if (downloadUrl.isEmpty) return null;

      return WallpaperItem(name: name, downloadUrl: downloadUrl);
    }

    if (data is Map) {
      final files = data['files'];

      if (files is Map) {
        for (final entry in files.entries) {
          final repoPath = entry.key.toString();
          final info = entry.value;
          if (info is! Map) continue;

          final item = buildItem(repoPath, info);
          if (item != null) {
            items.add(item);
          }
        }

        if (items.isNotEmpty) {
          return items;
        }
      }

      for (final entry in data.entries) {
        final repoPath = entry.key.toString();
        final info = entry.value;
        if (info is! Map) continue;

        final item = buildItem(repoPath, info);
        if (item != null) {
          items.add(item);
        }
      }

      if (items.isNotEmpty) {
        return items;
      }
    }

    if (data is List) {
      for (final entry in data) {
        if (entry is! Map) continue;

        final repoPath =
            (entry['path'] ?? entry['name'] ?? '').toString().trim();

        if (repoPath.isEmpty) continue;

        final item = buildItem(repoPath, entry);
        if (item != null) {
          items.add(item);
        }
      }
    }

    final seen = <String>{};
    return items.where((item) => seen.add(item.lowerName)).toList();
  }

  String _joinRawUrl(String rawBase, String repoPath) {
    final normalizedBase = rawBase.endsWith('/') ? rawBase : '$rawBase/';
    final normalizedPath = repoPath.startsWith('/')
        ? repoPath.substring(1)
        : repoPath;
    return '$normalizedBase$normalizedPath';
  }

  Future<List<int>?> _downloadWallpaper(String url) async {
    return _requestBytes(url);
  }
}