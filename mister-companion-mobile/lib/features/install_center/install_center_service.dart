import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../services/connection_service.dart';
import '../../services/scripts_service.dart';
import '../../services/wallpapers_service.dart';
import '../scripts/actions/auto_time_actions.dart';
import '../scripts/actions/cd_game_organizer_actions.dart';
import '../scripts/actions/cifs_mount_actions.dart';
import '../scripts/actions/dav_browser_actions.dart';
import '../scripts/actions/extras_actions.dart';
import '../scripts/actions/ftp_save_sync_actions.dart';
import '../scripts/actions/migrate_sd_actions.dart';
import '../scripts/actions/ra_viewer_actions.dart';
import '../scripts/actions/static_wallpaper_actions.dart';
import '../scripts/actions/syncthing_actions.dart';
import '../scripts/actions/update_all_actions.dart';
import '../scripts/actions/zaparoo_actions.dart';
import '../scripts/script_definitions.dart';
import 'install_center_models.dart';
import 'downloader_actions.dart';
import 'mister_quake_actions.dart';
import 'dreamster_actions.dart';
import 'mister_duke3d_actions.dart';

class InstallCenterService {
  static const String hubRawBaseUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/mister-companion-hub/main/';
  static const String catalogUrl =
      '${hubRawBaseUrl}generated/catalog_full.json';
  static const String _cacheKey = 'install_center_catalog_json_v1';
  static const String _romManifestPath =
      '/media/fat/Scripts/.config/mister_companion/install_center/installed_roms.json';
  static const String _romManifestDir =
      '/media/fat/Scripts/.config/mister_companion/install_center';

  static const String _scriptRawBaseUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/main/Scripts';

  static const Map<String, String> _scriptUpdateFilenames = {
    'auto_time': 'auto_time.sh',
    'cd_game_organizer': 'cd_game_organizer.sh',
    'dav_browser': 'dav_browser.sh',
    'ftp_save_sync': 'ftp_save_sync.sh',
    'ra_viewer': 'ra_viewer.sh',
    'static_wallpaper': 'static_wallpaper.sh',
    'syncthing': 'syncthing.sh',
  };

  static bool isSupportedScriptUpdateHandler(String handler) {
    return handler == 'zaparoo' ||
        handler == 'cifs_mount' ||
        _scriptUpdateFilenames.containsKey(handler);
  }

  bool supportsItemUpdateCheck(InstallCenterItem item) {
    return item.type == 'script' &&
        (isSupportedScriptUpdateHandler(item.handler) ||
            _downloaderDatabaseForHandler(item.handler) != null);
  }

  static const String _megaVgmDriveRepo = 'dai-VGM/MegaVGMDrive';
  static const String _megaVgmDriveRbfName = 'VGM_MD_MiSTer.rbf';
  static const String _megaVgmDriveMglUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/mister-companion/main/assets/MegaVGMDrive.mgl';
  static const String _megaVgmDriveCustomDir = '/media/fat/_Custom Cores';
  static const String _megaVgmDriveCoresDir = '/media/fat/_Custom Cores/Cores';
  static const String _megaVgmDriveGameDir = '/media/fat/games/MegaVGMDrive';
  static const String _megaVgmDriveMglPath =
      '/media/fat/_Custom Cores/MegaVGMDrive.mgl';
  static const String _megaVgmDriveRbfPath =
      '/media/fat/_Custom Cores/Cores/VGM_MD_MiSTer.rbf';
  static const String _megaVgmDriveConfigDir =
      '/media/fat/Scripts/.config/MegaVGMDrive';
  static const String _megaVgmDriveMarkerPath =
      '/media/fat/Scripts/.config/MegaVGMDrive/release.json';

  final ConnectionService connectionService;
  final ScriptsService scriptsService;
  final WallpapersService wallpapersService;

  late final UpdateAllActions _updateAllActions;
  late final ZaparooActions _zaparooActions;
  late final MigrateSdActions _migrateSdActions;
  late final CifsMountActions _cifsMountActions;
  late final AutoTimeActions _autoTimeActions;
  late final CdGameOrganizerActions _cdGameOrganizerActions;
  late final DavBrowserActions _davBrowserActions;
  late final FtpSaveSyncActions _ftpSaveSyncActions;
  late final StaticWallpaperActions _staticWallpaperActions;
  late final SyncthingActions _syncthingActions;
  late final RaViewerActions _raViewerActions;
  late final ExtrasActions _extrasActions;
  late final DesktopExtrasActions _desktopExtrasActions;
  late final DownloaderActions _downloaderActions;
  late final MisterQuakeActions _misterQuakeActions;
  late final DreamsterActions _dreamsterActions;
  late final MisterDuke3dActions _misterDuke3dActions;
  Map<String, bool>? _batchDownloaderUpdates;
  Map<String, DownloaderInstallState>? _batchDownloaderInstallStates;
  Map<String, DownloaderConfigurationState>? _batchDownloaderConfigurations;
  bool _batchStatusRefreshActive = false;
  Future<InstallCenterStatus>? _batchPhysicalDiscSupplementalStatus;
  bool _lastDownloaderUninstallMissingDrives = false;
  final Map<String, List<String>> _downloaderMarkerCache = {};

  bool takeDownloaderMissingDrivesError() {
    final value = _lastDownloaderUninstallMissingDrives;
    _lastDownloaderUninstallMissingDrives = false;
    return value;
  }

  Future<bool> cifsMigrationAvailable() async {
    return (await _cifsMountActions.migrationInfo()).available;
  }

  Future<bool> migrateCifsConfiguration() async {
    return _cifsMountActions.migrateEmbeddedConfiguration();
  }

  InstallCenterService({
    required this.connectionService,
    required this.scriptsService,
    required this.wallpapersService,
  }) {
    _updateAllActions = UpdateAllActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _zaparooActions = ZaparooActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _migrateSdActions = MigrateSdActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _cifsMountActions = CifsMountActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _autoTimeActions = AutoTimeActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _cdGameOrganizerActions = CdGameOrganizerActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _davBrowserActions = DavBrowserActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _ftpSaveSyncActions = FtpSaveSyncActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _staticWallpaperActions = StaticWallpaperActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _syncthingActions = SyncthingActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _raViewerActions = RaViewerActions(
      connectionService: connectionService,
      scriptsService: scriptsService,
    );
    _extrasActions = ExtrasActions(connectionService: connectionService);
    _desktopExtrasActions = DesktopExtrasActions(
      connectionService: connectionService,
    );
    _downloaderActions = DownloaderActions(
      connectionService: connectionService,
    );
    _misterQuakeActions = MisterQuakeActions(
      connectionService: connectionService,
    );
    _dreamsterActions = DreamsterActions(connectionService: connectionService);
    _misterDuke3dActions = MisterDuke3dActions(
      connectionService: connectionService,
    );
  }

  Future<InstallCenterCatalog> loadCatalog({bool forceRefresh = false}) async {
    final prefs = await SharedPreferences.getInstance();

    if (!forceRefresh) {
      final cached = prefs.getString(_cacheKey);
      if (cached != null && cached.trim().isNotEmpty) {
        try {
          return _withRequiredMobileItems(
            InstallCenterCatalog.fromJson(jsonDecode(cached)),
          );
        } catch (_) {}
      }
    }

    try {
      final response = await http
          .get(
            Uri.parse(catalogUrl),
            headers: const {
              'Accept': 'application/json,text/plain,*/*',
              'User-Agent': 'MiSTerCompanionMobile/InstallCenter',
            },
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode >= 200 && response.statusCode < 300) {
        await prefs.setString(_cacheKey, response.body);
        return _withRequiredMobileItems(
          InstallCenterCatalog.fromJson(jsonDecode(response.body)),
        );
      }
    } catch (_) {}

    final cached = prefs.getString(_cacheKey);
    if (cached != null && cached.trim().isNotEmpty) {
      return _withRequiredMobileItems(
        InstallCenterCatalog.fromJson(jsonDecode(cached)),
      );
    }

    return _withRequiredMobileItems(
      InstallCenterCatalog.fromJson(_fallbackCatalog),
    );
  }

  InstallCenterCatalog _withRequiredMobileItems(InstallCenterCatalog catalog) {
    final categories = List<InstallCenterCategory>.from(catalog.categories);
    if (!categories.any((category) => category.id == 'extras')) {
      categories.add(
        const InstallCenterCategory(
          id: 'extras',
          name: 'Extras',
          description:
              'MiSTer ARM ports, frontends, and additional tools that expand what your MiSTer setup can do.',
          sortOrder: 30,
          hideWhenEmpty: false,
        ),
      );
      categories.sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    }

    final items = List<InstallCenterItem>.from(catalog.items);
    if (!items.any(
      (item) => item.id == 'mister_quake' || item.handler == 'mister_quake',
    )) {
      items.add(
        InstallCenterItem.fromJson(const <String, dynamic>{
          'id': 'mister_quake',
          'category': 'extras',
          'type': 'extra',
          'handler': 'mister_quake',
          'name': 'MiSTer Quake',
          'author': 'neofreno',
          'description':
              'Installs the MiSTer Quake ARM port and lets you upload the required PAK files.',
          'project_url': 'https://github.com/neofreno/Mister_Quake',
        }),
      );
      items.sort(
        (a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      );
    }
    if (!items.any((item) => item.handler == 'dreamster')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'dreamster',
          'category': 'extras',
          'type': 'extra',
          'handler': 'dreamster',
          'name': 'DreamSTer',
          'author': 'skmp',
          'description':
              'DreamSTer is an emulation core that uses partial FPGA output to run Dreamcast software on MiSTer. It is currently in pre-release.',
          'project_url': 'https://github.com/skmp/DreamSTer',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'mister_duke3d')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'mister_duke3d',
          'category': 'extras',
          'type': 'extra',
          'handler': 'mister_duke3d',
          'name': 'MiSTer Duke3D',
          'author': 'neofreno',
          'description':
              'MiSTer Duke3D installs the Duke Nukem 3D port for MiSTer. Provide your own DUKE3D.GRP game data file.',
          'project_url': 'https://github.com/neofreno/Mister_Duke3d',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'physical_disc_cores')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'physical_disc_cores',
          'category': 'cores',
          'type': 'core',
          'handler': 'physical_disc_cores',
          'name': 'Physical Disc Cores',
          'author': 'Anime0t4ku',
          'description':
              'Adds physical CD support to selected MiSTer cores using compatible external USB CD/DVD drives. Compatibility and performance may vary depending on the drive.',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'mister_emby')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'mister_emby',
          'category': 'extras',
          'type': 'extra',
          'handler': 'mister_emby',
          'name': 'MiSTerEmby',
          'author': 'freemchr',
          'visibility': 'public',
          'description':
              'Browse movies, TV, music and music videos from an Emby server on MiSTer, including CRT playback. The server handles transcoding. Use Add / Edit Server Address after installing, then enter the on-screen PIN at emby.media/pin.',
          'project_url': 'https://github.com/freemchr/MiSTerEmby',
          'resolved_thumbnail': 'assets/thumbnails/extras/mister_emby.png',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'misterfin')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'misterfin',
          'category': 'scripts',
          'type': 'script',
          'handler': 'misterfin',
          'name': 'MiSTerFin',
          'author': 'MiSTerFin project',
          'description':
              'MiSTerFin is a Jellyfin media client for MiSTer. It runs as ARM software from the Scripts menu on the standard menu core, uses the regular MiSTer framebuffer, and plays server-transcoded media through its bundled mplayer-arm.',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'mister_monitor')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'mister_monitor',
          'category': 'scripts',
          'type': 'script',
          'handler': 'mister_monitor',
          'name': 'MiSTer Monitor',
          'author': 'chipster6502',
          'description':
              'Displays real-time game artwork, game information, system statistics, storage status, and network details from MiSTer on supported ESP32-based screens. The display firmware is installed separately for the supported hardware.',
          'project_url': 'https://github.com/chipster6502/MiSTer_monitor',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'user_profiles')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'user_profiles',
          'category': 'scripts',
          'type': 'script',
          'handler': 'user_profiles',
          'name': 'User Profiles',
          'author': 'BertSVG',
          'description': 'Adds user profiles to the MiSTer FPGA Project.',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'solarus')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'solarus',
          'category': 'extras',
          'type': 'extra',
          'handler': 'solarus',
          'name': 'Solarus',
          'author': 'Solarus Team',
          'description':
              'A port of the Solarus 2D action-RPG engine to MiSTer FPGA, supporting Zelda-like games such as The Legend of Zelda: Mystery of Solarus DX, Ocean\'s Heart, Yarntown, and many more.',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'collection_launcher')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'collection_launcher',
          'category': 'scripts',
          'type': 'script',
          'handler': 'collection_launcher',
          'name': 'Collection Launcher',
          'author': 'Anime0t4ku',
          'description': 'Launch a GUI for user defined Game Collections.',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'mister_hifi')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'mister_hifi',
          'category': 'scripts',
          'type': 'script',
          'handler': 'mister_hifi',
          'name': 'MiSTer Hi-Fi',
          'author': 'Anime0t4ku',
          'description':
              'A Music Player with lossless audio formats support for MiSTer FPGA.',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'disc_tools')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'disc_tools',
          'category': 'scripts',
          'type': 'script',
          'handler': 'disc_tools',
          'name': 'Disc Tools',
          'author': 'Anime0t4ku',
          'description': 'Rip and burn optical discs directly on MiSTer FPGA.',
          'project_url': 'https://github.com/Anime0t4ku/MiSTer-Disc-Tools',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'mister_dvd')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'mister_dvd',
          'category': 'extras',
          'type': 'extra',
          'handler': 'mister_dvd',
          'name': 'MiSTer DVD',
          'author': 'owenb321',
          'description': 'An FPGA DVD-Video core based on MPEG2FPGA.',
          'project_url': 'https://github.com/owenb321/MiSTer_DVD',
          'thumbnail': 'assets/thumbnails/extras/mister_dvd.png',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'misterzine_frontend')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'misterzine_frontend',
          'category': 'extras',
          'type': 'extra',
          'handler': 'misterzine_frontend',
          'name': 'MiSTerZine Frontend',
          'author': 'Matija Erceg',
          'description':
              'Browse MiSTer cores and arcade releases directly on your MiSTer, with release tracking, screenshots, installed/update status, and game launching.',
          'project_url': 'https://github.com/matijaerceg/misterzine-on-device',
          'thumbnail': 'assets/thumbnails/extras/misterzine_frontend.png',
        }),
      );
    }
    if (!items.any((item) => item.handler == 'dvd_player')) {
      items.add(
        InstallCenterItem.fromJson(const {
          'id': 'dvd_player',
          'category': 'extras',
          'type': 'extra',
          'handler': 'dvd_player',
          'name': 'DVD-Player',
          'author': 'joedaniels198512-gif',
          'description':
              'A hybrid DVD-Video core combining an FPGA companion core with ARM-side DVD playback and navigation.',
          'project_url': 'https://github.com/joedaniels198512-gif/dvd-core',
          'thumbnail': 'assets/thumbnails/extras/dvd_player.png',
        }),
      );
    }
    items.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return InstallCenterCatalog(
      catalogVersion: catalog.catalogVersion,
      updated: catalog.updated,
      categories: categories,
      items: items,
    );
  }

  String resolveThumbnailUrl(
    InstallCenterCatalog catalog,
    InstallCenterItem item,
  ) {
    final categoryDefault =
        catalog.categories.any((category) => category.id == item.category)
        ? 'assets/defaults/${item.category}.png'
        : '';

    final candidates = <String>[
      item.resolvedThumbnail,
      item.thumbnail,
      categoryDefault,
    ];

    for (final candidate in candidates) {
      final trimmed = candidate.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
        return trimmed;
      }
      return '$hubRawBaseUrl${trimmed.replaceFirst(RegExp(r'^/+'), '')}';
    }

    return '';
  }

  Future<Map<String, DownloaderInstallState>>
  _cheapDownloaderInstallationStates(List<DownloaderDatabase> databases) async {
    final unique = <String, DownloaderDatabase>{
      for (final database in databases) database.id: database,
    }.values.toList();
    if (unique.isEmpty) return const {};

    final markerResults = await Future.wait<MapEntry<String, List<String>>>(
      unique.map((database) async {
        final cached = _downloaderMarkerCache[database.id];
        if (cached != null) return MapEntry(database.id, cached);
        try {
          final data = await _downloadBytes(database.url);
          List<int> jsonBytes = data;
          if (database.url.toLowerCase().endsWith('.zip')) {
            final archive = ZipDecoder().decodeBytes(data);
            final jsonFile = archive.files.firstWhere(
              (file) =>
                  file.isFile && file.name.toLowerCase().endsWith('.json'),
            );
            jsonBytes = List<int>.from(jsonFile.content as List<int>);
          }
          final payload = jsonDecode(utf8.decode(jsonBytes));
          if (payload is! Map) return MapEntry(database.id, const <String>[]);

          final candidates = <String>[];
          final files = payload['files'];
          if (files is Map) {
            candidates.addAll(files.keys.map((value) => value.toString()));
          }
          final archives = payload['archives'];
          if (archives is Map) {
            for (final value in archives.values) {
              if (value is! Map) continue;
              final summary = value['summary_inline'];
              if (summary is! Map) continue;
              final archiveFiles = summary['files'];
              if (archiveFiles is Map) {
                candidates.addAll(
                  archiveFiles.keys.map((value) => value.toString()),
                );
              }
            }
          }

          final seen = <String>{};
          final cleaned = <String>[];
          for (final raw in candidates) {
            var path = raw
                .replaceAll('\\', '/')
                .replaceFirst(RegExp(r'^/+'), '');
            if (path.startsWith('media/fat/'))
              path = path.substring('media/fat/'.length);
            if (path.isEmpty || !seen.add(path)) continue;
            final name = path.split('/').last.toLowerCase();
            if (const {
              'readme',
              'readme.md',
              'license',
              'license.txt',
              'changelog',
              'changelog.md',
            }.contains(name)) {
              continue;
            }
            if (name.endsWith('.example') ||
                name.endsWith('.example.json') ||
                name.endsWith('.sample') ||
                name.endsWith('.sample.json')) {
              continue;
            }
            cleaned.add(path);
          }
          if (cleaned.isEmpty) {
            for (final raw in candidates) {
              var path = raw
                  .replaceAll('\\', '/')
                  .replaceFirst(RegExp(r'^/+'), '');
              if (path.startsWith('media/fat/'))
                path = path.substring('media/fat/'.length);
              if (path.isNotEmpty && seen.add(path)) cleaned.add(path);
            }
          }
          cleaned.sort((a, b) {
            final depth = a.split('/').length.compareTo(b.split('/').length);
            if (depth != 0) return depth;
            final length = a.length.compareTo(b.length);
            return length != 0
                ? length
                : a.toLowerCase().compareTo(b.toLowerCase());
          });
          final selected = cleaned.take(3).toList();
          _downloaderMarkerCache[database.id] = selected;
          return MapEntry(database.id, selected);
        } catch (_) {
          return MapEntry(database.id, const <String>[]);
        }
      }),
    );

    final markers = <String, List<String>>{
      for (final entry in markerResults) entry.key: entry.value,
    };
    final commands = <String>[];
    final indexed = <String>[];
    String q(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";
    for (final database in unique) {
      final paths = markers[database.id] ?? const <String>[];
      if (paths.isEmpty) continue;
      final tests = paths
          .map((path) => '[ -e ${q('/media/fat/$path')} ]')
          .join(' || ');
      final index = indexed.length;
      indexed.add(database.id);
      commands.add(
        "if $tests; then printf 'MCDB\\t$index\\t1\\n'; else printf 'MCDB\\t$index\\t0\\n'; fi",
      );
    }

    final states = <String, DownloaderInstallState>{
      for (final database in unique)
        database.id: const DownloaderInstallState(
          installed: false,
          recognized: false,
        ),
    };
    if (commands.isEmpty) return states;

    final result = await connectionService.runCommand(commands.join('; '));
    if (!result.success) return states;
    for (final line in result.message.split(RegExp(r'[\r\n]+'))) {
      final parts = line.split('\t');
      if (parts.length != 3 || parts[0] != 'MCDB') continue;
      final index = int.tryParse(parts[1]);
      if (index == null || index < 0 || index >= indexed.length) continue;
      states[indexed[index]] = DownloaderInstallState(
        installed: parts[2] == '1',
        recognized: true,
      );
    }
    return states;
  }

  Future<Map<String, InstallCenterStatus>> checkStatuses(
    List<InstallCenterItem> items, {
    bool checkLatest = false,
  }) async {
    final statuses = <String, InstallCenterStatus>{};
    _batchStatusRefreshActive = true;
    try {
      if (connectionService.isConnected) {
        if (items.any((item) => item.handler == 'physical_disc_cores')) {
          _batchPhysicalDiscSupplementalStatus =
              _checkPhysicalDiscSupplementalStatus();
        }
        final candidates = items
            .map((item) => _downloaderDatabaseForHandler(item.handler))
            .whereType<DownloaderDatabase>()
            .toSet()
            .toList();
        if (items.any(
          (item) =>
              item.handler == 'zaparoo_frontend' || item.handler == 'zaparoo',
        )) {
          candidates.add(DownloaderActions.zaparoo);
        }

        final uniqueCandidates = candidates.toSet().toList();
        if (uniqueCandidates.isNotEmpty) {
          try {
            _batchDownloaderConfigurations = await _downloaderActions
                .configurationStates(uniqueCandidates);
          } catch (_) {
            _batchDownloaderConfigurations = const {};
          }

          try {
            _batchDownloaderInstallStates =
                await _cheapDownloaderInstallationStates(uniqueCandidates);
          } catch (_) {
            _batchDownloaderInstallStates = const {};
          }

          if (checkLatest) {
            final configured = uniqueCandidates.where((database) {
              final state = _batchDownloaderConfigurations?[database.id];
              final installState = _batchDownloaderInstallStates?[database.id];
              return state?.configured == true &&
                  state?.duplicate != true &&
                  installState?.installed == true;
            }).toList();

            for (final database in configured) {
              await _downloaderActions.adoptIfMissing(database);
            }
            if (configured.isNotEmpty) {
              _batchDownloaderUpdates = await _downloaderActions
                  .checkForUpdates(configured);
            }
          }
        }
      }

      const concurrency = 4;
      for (var offset = 0; offset < items.length; offset += concurrency) {
        final end = (offset + concurrency < items.length)
            ? offset + concurrency
            : items.length;
        final batch = items.sublist(offset, end);
        final results = await Future.wait(
          batch.map(
            (item) async => MapEntry(
              item.id,
              await checkStatus(item, checkLatest: checkLatest),
            ),
          ),
        );
        statuses.addEntries(results);
      }
      return statuses;
    } finally {
      _batchDownloaderUpdates = null;
      _batchDownloaderInstallStates = null;
      _batchDownloaderConfigurations = null;
      _batchPhysicalDiscSupplementalStatus = null;
      _batchStatusRefreshActive = false;
    }
  }

  Future<InstallCenterStatus> checkStatus(
    InstallCenterItem item, {
    bool checkLatest = false,
  }) async {
    if (!connectionService.isConnected) {
      return const InstallCenterStatus.needsConnection();
    }

    if (item.type == 'script' &&
        _downloaderDatabaseForHandler(item.handler) == null) {
      return _checkScriptStatus(item.handler, checkLatest: checkLatest);
    }

    if (item.type == 'wallpaper_pack') {
      return _checkWallpaperStatus(
        item.handler == 'wallpaper_pack' ? item.id : item.handler,
      );
    }

    if (item.type == 'rom') {
      return _checkRomStatus(item);
    }

    return _checkExtraStatus(item.handler, checkLatest: checkLatest);
  }

  Future<InstallCenterStatus> _checkScriptStatus(
    String handler, {
    required bool checkLatest,
  }) async {
    ScriptDefinition? definition;
    for (final candidate in scriptDefinitions) {
      if (candidate.key == handler) {
        definition = candidate;
        break;
      }
    }
    if (definition == null) {
      return const InstallCenterStatus.unsupported();
    }

    final result = await connectionService.runCommand(definition.checkCommand);
    final installed = result.success && result.message.trim() == 'installed';
    final extra = <String, dynamic>{};
    var statusText = installed ? 'Installed' : 'Not installed';
    CifsInstalledState? cifsInstalledState;

    if (installed) {
      if (handler == 'update_all') {
        final initialized = await scriptsService.isUpdateAllInitialized();
        extra['update_all_initialized'] = initialized;
        if (!initialized) statusText = 'Installed, not initialized';
      } else if (handler == 'zaparoo') {
        final enabled = await scriptsService.isZaparooServiceEnabled();
        extra['service_enabled'] = enabled;
        statusText = enabled
            ? 'Installed, service enabled'
            : 'Installed, service disabled';
      } else if (handler == 'cifs_mount') {
        final configured = await _cifsMountActions.isConfigured();
        cifsInstalledState = await _cifsMountActions.installedState();
        final migration = await _cifsMountActions.migrationInfo(
          mountText: cifsInstalledState.mountText,
        );
        final missingRequiredHelper = cifsInstalledState.umountText
            .trim()
            .isEmpty;
        extra['configured'] = configured;
        extra['missing_required_helper'] = missingRequiredHelper;
        extra['cifs_migration_available'] = migration.available;
        statusText = missingRequiredHelper
            ? 'Installed, cifs_umount.sh missing'
            : configured
            ? 'Installed, configured'
            : 'Installed, not configured';
      } else if (handler == 'dav_browser') {
        final configured = await _davBrowserActions.isConfigured();
        extra['configured'] = configured;
        statusText = configured
            ? 'Installed, configured'
            : 'Installed, not configured';
      } else if (handler == 'ftp_save_sync') {
        final configured = await _ftpSaveSyncActions.isConfigured();
        final serviceEnabled = await _ftpSaveSyncActions.isServiceEnabled();
        extra['configured'] = configured;
        extra['service_enabled'] = serviceEnabled;
        if (!configured) {
          statusText = 'Installed, not configured';
        } else {
          statusText = serviceEnabled
              ? 'Installed, start on boot enabled'
              : 'Installed, start on boot disabled';
        }
      } else if (handler == 'static_wallpaper') {
        final saved = await _staticWallpaperActions.hasSavedSelection();
        final active = await _staticWallpaperActions.hasActiveWallpaper();
        extra['static_wallpaper_saved'] = saved;
        extra['static_wallpaper_active'] = active;
        if (active) {
          statusText = 'Installed, wallpaper active';
        } else if (saved) {
          statusText = 'Installed, selection saved';
        }
      } else if (handler == 'syncthing') {
        final bootEnabled = await _syncthingActions.isStartOnBootEnabled();
        final running = await _syncthingActions.isRunning();
        extra['service_enabled'] = bootEnabled;
        extra['running'] = running;
        statusText = bootEnabled
            ? 'Installed, start on boot enabled'
            : 'Installed, start on boot disabled';
      } else if (handler == 'ra_viewer') {
        final configured = await _raViewerActions.isConfigured();
        extra['configured'] = configured;
        statusText = configured
            ? 'Installed, configured'
            : 'Installed, not configured';
      }
    }

    var installedVersion = '';
    var latestVersion = '';
    var latestError = '';
    var updateAvailable = false;

    if (installed && handler == 'cifs_mount') {
      try {
        final updateStatus = await _checkCifsUpdate(
          cifsInstalledState ?? await _cifsMountActions.installedState(),
          checkLatest: checkLatest,
        );
        updateAvailable = updateStatus.updateAvailable;
        latestError = updateStatus.error;
      } catch (e) {
        latestError = e.toString();
      }
    }

    if (installed && checkLatest && handler != 'cifs_mount') {
      try {
        final updateStatus = handler == 'zaparoo'
            ? await _checkDownloaderScriptUpdate(DownloaderActions.zaparoo)
            : await _checkSupportedScriptUpdate(handler);
        if (updateStatus != null) {
          installedVersion = updateStatus.installedVersion;
          latestVersion = updateStatus.latestVersion;
          latestError = updateStatus.error;
          updateAvailable = updateAvailable || updateStatus.updateAvailable;
        }
      } catch (e) {
        latestError = e.toString();
      }
    }

    final migrationAvailable = extra['cifs_migration_available'] == true;
    if (updateAvailable && migrationAvailable) {
      statusText = 'Update available; configuration migration required';
    } else if (updateAvailable) {
      statusText = 'Update available';
    } else if (migrationAvailable) {
      statusText = 'Configuration migration available';
    }

    return InstallCenterStatus(
      kind: updateAvailable
          ? InstallCenterStatusKind.updateAvailable
          : installed
          ? InstallCenterStatusKind.installed
          : InstallCenterStatusKind.notInstalled,
      installed: installed,
      updateAvailable: updateAvailable,
      installEnabled: !installed || updateAvailable,
      uninstallEnabled: installed,
      statusText: statusText,
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      latestError: latestError,
      extra: extra,
    );
  }

  Future<_ScriptUpdateStatus?> _checkSupportedScriptUpdate(
    String handler,
  ) async {
    final filename = _scriptUpdateFilenames[handler];
    if (filename == null || filename.isEmpty) return null;

    final installedText = await _readRemoteText('/media/fat/Scripts/$filename');
    final installedVersion = _extractShellScriptVersion(installedText);
    final latestText = await _downloadText('$_scriptRawBaseUrl/$filename');
    final latestVersion = _extractShellScriptVersion(latestText);

    if (latestVersion.isEmpty) {
      throw Exception('Could not detect latest version for $filename.');
    }

    final updateAvailable =
        installedVersion.isEmpty ||
        _compareVersions(installedVersion, latestVersion) < 0;

    return _ScriptUpdateStatus(
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      updateAvailable: updateAvailable,
    );
  }

  Future<_ScriptUpdateStatus> _checkCifsUpdate(
    CifsInstalledState installed, {
    required bool checkLatest,
  }) async {
    var updateAvailable =
        installed.mountVersion.isEmpty || installed.umountVersion.isEmpty;
    var error = '';

    if (checkLatest) {
      try {
        final latestMountText = await _downloadText(
          CifsMountActions.cifsMountUrl,
        );
        final latestUmountText = await _downloadText(
          CifsMountActions.cifsUmountUrl,
        );
        final latestMountVersion = CifsMountActions.extractVersion(
          latestMountText,
        );
        final latestUmountVersion = CifsMountActions.extractVersion(
          latestUmountText,
        );
        if (latestMountVersion.isEmpty || latestUmountVersion.isEmpty) {
          throw Exception('Could not detect the latest CIFS script versions.');
        }
        updateAvailable =
            updateAvailable ||
            _compareVersions(installed.mountVersion, latestMountVersion) < 0 ||
            _compareVersions(installed.umountVersion, latestUmountVersion) < 0;
      } catch (e) {
        error = e.toString();
      }
    }

    return _ScriptUpdateStatus(
      installedVersion: '',
      latestVersion: '',
      updateAvailable: updateAvailable,
      error: error,
    );
  }

  Future<_ScriptUpdateStatus> _checkDownloaderScriptUpdate(
    DownloaderDatabase database,
  ) async {
    final updateAvailable =
        _batchDownloaderUpdates?[database.id] ??
        await _downloaderActions.checkForUpdate(database, null);
    return _ScriptUpdateStatus(
      installedVersion: '',
      latestVersion: '',
      updateAvailable: updateAvailable,
    );
  }

  Future<String> _readRemoteText(String path) async {
    final result = await connectionService.runCommand(
      'cat ${_quote(path)} 2>/dev/null',
    );
    if (!result.success) return '';
    return result.message;
  }

  Future<String> _downloadText(String url) async {
    final response = await http
        .get(
          Uri.parse(url),
          headers: const {'User-Agent': 'MiSTerCompanionMobile'},
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Download failed: HTTP ${response.statusCode}');
    }
    return response.body;
  }

  Future<String> _fetchLatestGitHubReleaseVersion(String repo) async {
    final response = await http
        .get(
          Uri.parse('https://api.github.com/repos/$repo/releases/latest'),
          headers: const {
            'Accept': 'application/json',
            'User-Agent': 'MiSTerCompanionMobile',
          },
        )
        .timeout(const Duration(seconds: 20));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('GitHub API returned ${response.statusCode}.');
    }
    final data = jsonDecode(response.body);
    if (data is! Map) return '';
    return _normalizeVersion(
      (data['tag_name'] ?? data['name'] ?? '').toString(),
    );
  }

  String _extractShellScriptVersion(String text) {
    final patterns = [
      RegExp(
        r'''^\s*(?:readonly\s+)?(?:SCRIPT_)?VERSION\s*=\s*["']?([^"'\s#]+)''',
        multiLine: true,
      ),
      RegExp(
        r'''^\s*(?:readonly\s+)?APP_VERSION\s*=\s*["']?([^"'\s#]+)''',
        multiLine: true,
      ),
    ];
    for (final pattern in patterns) {
      final match = pattern.firstMatch(text);
      if (match != null) return _normalizeVersion(match.group(1) ?? '');
    }
    return '';
  }

  String _extractVersion(String text) {
    final match = RegExp(
      r'v?\d+(?:\.\d+){1,3}(?:[-+][0-9A-Za-z.-]+)?',
    ).firstMatch(text);
    return _normalizeVersion(match?.group(0) ?? '');
  }

  String _normalizeVersion(String value) {
    var version = value.trim();
    if (version.startsWith('refs/tags/'))
      version = version.substring('refs/tags/'.length);
    if (version.startsWith('V')) version = 'v${version.substring(1)}';
    if (!version.startsWith('v') && RegExp(r'^\d').hasMatch(version)) {
      version = 'v$version';
    }
    return version;
  }

  int _compareVersions(String left, String right) {
    final leftParts = _versionParts(left);
    final rightParts = _versionParts(right);
    final maxLength = leftParts.length > rightParts.length
        ? leftParts.length
        : rightParts.length;
    for (var index = 0; index < maxLength; index++) {
      final l = index < leftParts.length ? leftParts[index] : 0;
      final r = index < rightParts.length ? rightParts[index] : 0;
      if (l != r) return l.compareTo(r);
    }
    return 0;
  }

  List<int> _versionParts(String version) {
    final normalized = version.trim().replaceFirst(RegExp(r'^[vV]'), '');
    final core = normalized.split(RegExp(r'[-+]')).first;
    return core
        .split('.')
        .map(
          (part) => int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0,
        )
        .toList();
  }

  Future<InstallCenterStatus> _checkWallpaperStatus(String handler) async {
    final resolvedHandler = handler == 'wallpaper_pack' ? '' : handler;
    final effectiveHandler = resolvedHandler.isEmpty
        ? handler
        : resolvedHandler;

    if (effectiveHandler == 'ranny_snice_wallpapers') {
      final state169 = await wallpapersService.getSourceState(
        WallpapersService.ranny169,
      );
      final state43 = await wallpapersService.getSourceState(
        WallpapersService.ranny43,
      );
      final installed = state169.hasInstalled || state43.hasInstalled;
      final missing =
          (state169.hasInstalled && state169.hasMissing) ||
          (state43.hasInstalled && state43.hasMissing);
      return InstallCenterStatus(
        kind: installed
            ? missing
                  ? InstallCenterStatusKind.updateAvailable
                  : InstallCenterStatusKind.installed
            : InstallCenterStatusKind.notInstalled,
        installed: installed,
        updateAvailable: installed && missing,
        installEnabled: state169.isInstallEnabled || state43.isInstallEnabled,
        uninstallEnabled: state169.isRemoveEnabled || state43.isRemoveEnabled,
        statusText: installed
            ? missing
                  ? 'Update available'
                  : 'Installed'
            : 'Not installed',
        extra: <String, dynamic>{
          'ranny_169_installed': state169.hasInstalled,
          'ranny_169_missing': state169.hasMissing,
          'ranny_169_install_enabled': state169.isInstallEnabled,
          'ranny_169_label': state169.installLabel,
          'ranny_43_installed': state43.hasInstalled,
          'ranny_43_missing': state43.hasMissing,
          'ranny_43_install_enabled': state43.isInstallEnabled,
          'ranny_43_label': state43.installLabel,
        },
      );
    }

    final source = _wallpaperSourceForHandler(effectiveHandler);
    if (source == null) {
      return const InstallCenterStatus.unsupported();
    }

    final state = await wallpapersService.getSourceState(source);
    return InstallCenterStatus(
      kind: state.hasInstalled
          ? state.hasMissing
                ? InstallCenterStatusKind.updateAvailable
                : InstallCenterStatusKind.installed
          : InstallCenterStatusKind.notInstalled,
      installed: state.hasInstalled,
      updateAvailable: state.hasInstalled && state.hasMissing,
      installEnabled: state.isInstallEnabled,
      uninstallEnabled: state.isRemoveEnabled,
      statusText: state.hasInstalled
          ? state.hasMissing
                ? 'Update available'
                : 'Installed'
          : 'Not installed',
      extra: <String, dynamic>{
        'wallpaper_installed': state.hasInstalled,
        'wallpaper_missing': state.hasMissing,
        'wallpaper_label': state.installLabel,
      },
    );
  }

  Future<InstallCenterStatus> _checkExtraStatus(
    String handler, {
    required bool checkLatest,
  }) async {
    final database = _downloaderDatabaseForHandler(handler);
    if (database == null)
      return _checkExtraStatusLegacy(handler, checkLatest: checkLatest);

    final configuration = _batchDownloaderConfigurations?[database.id];
    if (configuration?.duplicate == true) {
      throw Exception(
        "The Downloader database '${database.id}' is registered more than once. "
        'Remove the duplicate section before continuing.',
      );
    }
    final configured =
        configuration?.configured ??
        (_batchStatusRefreshActive
            ? false
            : await _downloaderActions.isConfigured(database));

    DownloaderInstallState? downloaderState =
        _batchDownloaderInstallStates?[database.id];
    if (downloaderState == null && !_batchStatusRefreshActive) {
      try {
        downloaderState = (await _cheapDownloaderInstallationStates([
          database,
        ]))[database.id];
      } catch (_) {}
    }

    final effectiveConfigured = configured;

    final InstallCenterStatus base;
    if (handler == 'physical_disc_cores') {
      if (_batchStatusRefreshActive) {
        base = await (_batchPhysicalDiscSupplementalStatus ??=
            _checkPhysicalDiscSupplementalStatus());
      } else if (effectiveConfigured) {
        base = await _checkPhysicalDiscSupplementalStatus();
      } else {
        base = await _checkPhysicalDiscBaseStatus();
      }
    } else if (effectiveConfigured || _batchStatusRefreshActive) {
      base = const InstallCenterStatus(
        kind: InstallCenterStatusKind.notInstalled,
        installed: false,
        updateAvailable: false,
        installEnabled: false,
        uninstallEnabled: false,
        statusText: 'Not installed',
      );
    } else {
      base = await _checkExtraStatusLegacy(handler, checkLatest: false);
    }
    final installed = downloaderState?.recognized == true
        ? downloaderState!.installed
        : base.installed;
    final manualInstall = installed && !effectiveConfigured;
    final legacyPhysicalIni =
        handler == 'physical_disc_cores' &&
        installed &&
        effectiveConfigured &&
        base.extra['physical_ini_legacy_present'] == true;
    final downloaderUpdate =
        checkLatest &&
        effectiveConfigured &&
        (_batchDownloaderUpdates?[database.id] ??
            (_batchStatusRefreshActive
                ? false
                : await _downloaderActions.checkForUpdate(database, null)));
    final update = downloaderUpdate || legacyPhysicalIni;
    final missingPhysicalIni =
        !manualInstall &&
        handler == 'physical_disc_cores' &&
        installed &&
        effectiveConfigured &&
        !(base.extra['physical_ini_present'] == true) &&
        !legacyPhysicalIni;
    final managedIni = _managedIniForHandler(handler);
    final managedIniPresent = installed && managedIni != null
        ? await _managedIniEntryPresent(managedIni.$1, managedIni.$2)
        : true;
    final missingManagedIni =
        !manualInstall && installed && managedIni != null && !managedIniPresent;
    final preservePartial =
        downloaderState?.recognized != true &&
        base.kind == InstallCenterStatusKind.partial;
    final visibleUpdate = missingManagedIni ? false : update;
    final kind = visibleUpdate
        ? InstallCenterStatusKind.updateAvailable
        : preservePartial
        ? InstallCenterStatusKind.partial
        : installed
        ? InstallCenterStatusKind.installed
        : InstallCenterStatusKind.notInstalled;
    final installLabel = manualInstall
        ? 'Migrate / Update'
        : (missingPhysicalIni || missingManagedIni)
        ? 'Add INI Entry'
        : visibleUpdate
        ? 'Update'
        : installed
        ? 'Installed'
        : 'Install';
    final extraValues = <String, dynamic>{...base.extra};
    if (handler == 'dvd_player' && installed) {
      try {
        final css = await connectionService.runCommand(
          "test -f '/media/fat/DVD/lib/libdvdcss.so.2' && echo yes || echo no",
        );
        final present = css.message.trim() == 'yes';
        extraValues['libdvdcss_present'] = present;
        extraValues['upload_enabled'] = !present;
      } catch (_) {
        extraValues['libdvdcss_present'] = false;
        extraValues['upload_enabled'] = true;
      }
    }
    if (handler == 'mister_hifi' && installed) {
      try {
        final smb = await connectionService.runCommand(
          "test -f '/media/fat/Scripts/.config/MiSTerHiFi/smb.json' && echo yes || echo no",
        );
        extraValues['smb_config_exists'] = smb.message.trim() == 'yes';
      } catch (_) {
        extraValues['smb_config_exists'] = false;
      }
    }

    return InstallCenterStatus(
      kind: kind,
      installed: installed,
      updateAvailable: visibleUpdate,
      installEnabled:
          manualInstall ||
          !installed ||
          update ||
          missingPhysicalIni ||
          missingManagedIni ||
          preservePartial,
      uninstallEnabled: !manualInstall && installed,
      statusText: manualInstall
          ? 'Manual install found'
          : (missingPhysicalIni || missingManagedIni)
          ? 'MiSTer.ini entry missing'
          : visibleUpdate
          ? 'Update available'
          : preservePartial
          ? 'Missing files'
          : installed
          ? 'Installed'
          : 'Not installed',
      latestError: base.latestError,
      extra: {
        ...extraValues,
        'configured': effectiveConfigured,
        'manual_install': manualInstall,
        'install_label': installLabel,
      },
    );
  }

  Future<InstallCenterStatus> _checkExtraStatusLegacy(
    String handler, {
    required bool checkLatest,
  }) async {
    try {
      if (handler == '3s_arm') {
        final status = await _extrasActions.get3sxStatus(
          checkLatest: checkLatest,
        );
        return _fromExtraStatus(
          installed: status.installed,
          updateAvailable: status.updateAvailable,
          installEnabled: status.installEnabled,
          uninstallEnabled: status.uninstallEnabled,
          statusText: status.statusText,
          installedVersion: status.installedVersion,
          latestVersion: status.latestVersion,
          latestError: status.latestError,
          extra: <String, dynamic>{
            'install_label': status.installLabel,
            'upload_enabled': status.uploadEnabled,
            'afs_present': status.afsPresent,
          },
        );
      }

      if (handler == 'megavgmdrive') {
        return _checkMegaVgmDriveStatus(checkLatest: checkLatest);
      }

      final status = switch (handler) {
        'sonic_mania_mister' => await _desktopExtrasActions.getSonicManiaStatus(
          checkLatest: checkLatest,
        ),
        'zaparoo_frontend' => await _checkZaparooFrontendStatus(
          checkLatest: checkLatest,
        ),
        'retroachievement_cores' =>
          await _desktopExtrasActions.getRaCoresStatus(checkLatest: false),
        'mister_quake' => await _checkMisterQuakeStatus(
          checkLatest: checkLatest,
        ),
        'dreamster' => await _checkDreamsterStatus(checkLatest: checkLatest),
        'mister_duke3d' => await _checkMisterDuke3dStatus(
          checkLatest: checkLatest,
        ),
        'mms2_gb_core' => await _desktopExtrasActions.getMms2GbCoreStatus(
          checkLatest: checkLatest,
        ),
        'paprium_megadrive' =>
          await _desktopExtrasActions.getPapriumMegaDriveStatus(
            checkLatest: checkLatest,
          ),
        _ => null,
      };

      if (status == null) {
        return const InstallCenterStatus.unsupported();
      }

      return _fromExtraStatus(
        installed: status.installed,
        updateAvailable: status.updateAvailable,
        installEnabled: status.installEnabled,
        uninstallEnabled: status.uninstallEnabled,
        statusText: status.statusText,
        installedVersion: status.installedVersion,
        latestVersion: status.latestVersion,
        latestError: status.latestError,
        extra: <String, dynamic>{
          'install_label': status.installLabel,
          'check_updates_enabled': status.checkUpdatesEnabled,
          'upload_enabled': status.uploadEnabled,
          'edit_config_enabled': status.editConfigEnabled,
          'data_file_present': status.dataFilePresent,
          'configured': status.configured,
          if (handler == 'zaparoo_frontend')
            'disable_enabled': status.installed && status.configured,
        },
      );
    } catch (e) {
      return InstallCenterStatus(
        kind: InstallCenterStatusKind.unknown,
        installed: false,
        updateAvailable: false,
        installEnabled: false,
        uninstallEnabled: false,
        statusText: 'Status check failed',
        latestError: e.toString(),
      );
    }
  }

  Future<DesktopExtraStatusResult> _checkZaparooFrontendStatus({
    required bool checkLatest,
  }) async {
    final base = await _desktopExtrasActions.getZaparooFrontendStatus(
      checkLatest: false,
    );
    var updateAvailable = false;
    var latestError = '';
    if (base.installed && checkLatest) {
      try {
        updateAvailable =
            _batchDownloaderUpdates?[DownloaderActions.zaparoo.id] ??
            await _downloaderActions.checkForUpdate(
              DownloaderActions.zaparoo,
              null,
            );
      } catch (e) {
        latestError = e.toString();
      }
    }
    final enabled = base.configured;
    return DesktopExtraStatusResult(
      installed: base.installed,
      installedVersion: '',
      latestVersion: '',
      latestError: latestError,
      updateAvailable: updateAvailable,
      configured: enabled,
      dataFilePresent: false,
      statusText: !base.installed
          ? 'Not installed'
          : !enabled
          ? 'Installed but disabled'
          : updateAvailable
          ? 'Update available'
          : 'Installed and enabled',
      installLabel: !base.installed
          ? 'Install'
          : !enabled
          ? 'Enable'
          : updateAvailable
          ? 'Update'
          : 'Installed',
      installEnabled: !base.installed || !enabled || updateAvailable,
      checkUpdatesEnabled: base.installed,
      uploadEnabled: false,
      editConfigEnabled: false,
      uninstallEnabled: false,
    );
  }

  Future<void> _removeMisterEmby(void Function(String) log) async {
    final result = await connectionService.runCommandStream(
      command:
          "rm -rf -- '/media/fat/misteremby' && rm -f -- '/media/fat/Scripts/MiSTerEmby.sh'",
    );
    if (!result.success) throw StateError(result.error);
    await _downloaderActions.removeSection(DownloaderActions.misterEmby);
    log('MiSTerEmby files and server configuration removed.');
  }

  DownloaderDatabase? _downloaderDatabaseForHandler(String handler) =>
      switch (handler) {
        '3s_arm' || '3sx_mister' => DownloaderActions.threeSArm,
        'dreamster' => DownloaderActions.dreamster,
        'mister_duke3d' => DownloaderActions.duke3d,
        'megavgmdrive' => DownloaderActions.megaVgmDrive,
        'mister_quake' => DownloaderActions.misterQuake,
        'mms2_gb_core' => DownloaderActions.mms2Gb,
        'paprium_megadrive' => DownloaderActions.paprium,
        'sonic_mania_mister' => DownloaderActions.sonicMania,
        'physical_disc_cores' => DownloaderActions.physicalDisc,
        'retroachievement_cores' => DownloaderActions.retroAchievements,
        'mister_emby' => DownloaderActions.misterEmby,
        'misterfin' => DownloaderActions.misterFin,
        'mister_monitor' => DownloaderActions.misterMonitor,
        'user_profiles' => DownloaderActions.userProfiles,
        'solarus' => DownloaderActions.solarus,
        'collection_launcher' => DownloaderActions.collectionLauncher,
        'mister_hifi' => DownloaderActions.misterHiFi,
        'disc_tools' => DownloaderActions.discTools,
        'mister_dvd' => DownloaderActions.misterDvd,
        'dvd_player' => DownloaderActions.dvdPlayer,
        'misterzine_frontend' => DownloaderActions.misterzineFrontend,
        _ => null,
      };

  DownloaderDatabase? _updateDatabaseForHandler(String handler) =>
      handler == 'zaparoo' || handler == 'zaparoo_frontend'
      ? DownloaderActions.zaparoo
      : handler == 'mister_monitor'
      ? null
      : _downloaderDatabaseForHandler(handler);

  bool usesDownloader(InstallCenterItem item) =>
      _updateDatabaseForHandler(item.handler) != null;

  Future<StreamedCommandResult> updateItems(
    List<InstallCenterItem> items,
    void Function(String line) onLogLine,
  ) async {
    final regularItems = <InstallCenterItem>[];
    final downloaderItems = <(InstallCenterItem, DownloaderDatabase)>[];
    for (final item in items) {
      final database = _updateDatabaseForHandler(item.handler);
      if (database == null) {
        regularItems.add(item);
      } else {
        downloaderItems.add((item, database));
      }
    }

    // Desktop updates regular entries first, one at a time.
    for (final item in regularItems) {
      onLogLine('Updating ${item.name}...');
      final result = await installOrUpdate(item, onLogLine);
      if (!result.success) return result;
      onLogLine('');
    }

    if (downloaderItems.isEmpty) return _successResult();

    final snapshots = <DownloaderConfigurationSnapshot>[];
    try {
      // Desktop prepares every selected entry in display order before the one
      // combined Downloader invocation.
      for (final entry in downloaderItems) {
        final item = entry.$1;
        final database = entry.$2;
        onLogLine('Preparing ${item.name}...');
        snapshots.add(await _downloaderActions.prepare(database));
        await _prepareDownloaderEntryFiles(item.handler, onLogLine);
      }

      onLogLine(
        'Updating ${downloaderItems.map((entry) => entry.$2.id).toSet().length} Downloader database(s) together...',
      );
      final result = await _downloaderActions.runOnlyManyPrepared(
        downloaderItems.map((entry) => entry.$2).toList(),
        onLogLine,
      );
      if (!result.success) {
        for (final snapshot in snapshots.reversed) {
          await _downloaderActions.restore(snapshot);
        }
        return result;
      }

      final rebootAnnounced = '${result.output}\n${result.error}'
          .toLowerCase()
          .contains('rebooting in');
      if (rebootAnnounced) {
        onLogLine(
          'Downloader scheduled a reboot; postponing redundant post-update checks.',
        );
        return result;
      }

      // Apply entry-specific completion in the same order without invoking
      // Downloader again.
      for (final entry in downloaderItems) {
        await _finishDownloaderEntryFiles(entry.$1.handler, onLogLine);
      }
      return result;
    } catch (error) {
      for (final snapshot in snapshots.reversed) {
        try {
          await _downloaderActions.restore(snapshot);
        } catch (_) {}
      }
      return StreamedCommandResult(
        success: false,
        output: '',
        error: error.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  Future<void> _prepareDownloaderEntryFiles(
    String handler,
    void Function(String line) log,
  ) async {
    switch (handler) {
      case '3s_arm':
      case '3sx_mister':
        await _extrasActions.ensure3sArmIniForDownloader(log);
        break;
      case 'sonic_mania_mister':
        await _desktopExtrasActions.ensureSonicManiaIniForDownloader(log);
        break;
      case 'mister_quake':
        await _misterQuakeActions.ensureIniForDownloader();
        break;
      case 'mister_duke3d':
        await _misterDuke3dActions.ensureIniForDownloader();
        break;
      case 'physical_disc_cores':
        await _ensurePhysicalDiscIni(log);
        break;
      case 'retroachievement_cores':
        await _ensureRaMisterIni(log);
        break;
    }
  }

  Future<void> _finishDownloaderEntryFiles(
    String handler,
    void Function(String line) log,
  ) async {
    final managedIni = _managedIniForHandler(handler);
    if (managedIni != null) {
      await _ensureManagedIniEntry(managedIni.$1, managedIni.$2, log);
    }
    switch (handler) {
      case '3s_arm':
      case '3sx_mister':
        await _extrasActions.finish3sArmDownloaderInstall();
        break;
      case 'sonic_mania_mister':
        await _desktopExtrasActions.finishSonicManiaDownloaderInstall();
        break;
      case 'mister_quake':
        await _misterQuakeActions.finishDownloaderInstall();
        break;
      case 'mister_duke3d':
        await _misterDuke3dActions.finishDownloaderInstall();
        break;
      case 'dreamster':
        await _dreamsterActions.finishDownloaderInstall();
        break;
      case 'paprium_megadrive':
        await connectionService.runCommand(
          'mkdir -p /media/fat/games/PapriumMD',
        );
        break;
      case 'megavgmdrive':
        await connectionService.runCommand(
          'mkdir -p /media/fat/games/MegaVGMDrive; '
          'rm -f /media/fat/Scripts/.config/MegaVGMDrive/release.json',
        );
        break;
      case 'physical_disc_cores':
        await connectionService.runCommand(
          'chmod +x /media/fat/MiSTer_Physical-CD 2>/dev/null || true',
        );
        break;
      case 'retroachievement_cores':
        await _desktopExtrasActions.ensureRaCoresConfig(log);
        break;
      case 'zaparoo_frontend':
        await _desktopExtrasActions.enableZaparooFrontend(log);
        break;
    }
  }

  Future<InstallCenterStatus> _checkPhysicalDiscSupplementalStatus() async {
    final ini = await connectionService.runCommand(
      r'''awk 'BEGIN{old=0;new=0;m=0;legacy=0;current_ok=0;menu=0;current=""} /^[ \t]*\[[^]]+\][ \t]*([;#].*)?$/{line=$0; sub(/^[ \t]*\[/,"",line); sub(/\].*$/,"",line); section=tolower(line); old=(section=="cd-*"); new=(section=="a0cd-*"); m=(section=="menu"); next} old && /^[ \t]*main[ \t]*=[ \t]*MiSTer_Physical-CD([ \t]*[;#].*)?[ \t]*$/{legacy=1} new && /^[ \t]*main[ \t]*=[ \t]*MiSTer_Physical-CD([ \t]*[;#].*)?[ \t]*$/{current_ok=1} m && /^[ \t]*main[ \t]*=/{line=$0; sub(/^[ \t]*/,"",line); if(current=="") current=line; value=line; sub(/^[^=]*=[ \t]*/,"",value); sub(/[ \t]*[;#].*$/,"",value); sub(/[ \t]*$/,"",value); if(value=="MiSTer_Physical-CD") menu=1} END{printf "%s\t%s\t%s\t%s\n", current_ok?"yes":"no", legacy?"yes":"no", menu?"yes":"no", current}' /media/fat/MiSTer.ini 2>/dev/null''',
    );
    final parts = ini.message.trimRight().split('\t');
    return InstallCenterStatus(
      kind: InstallCenterStatusKind.notInstalled,
      installed: false,
      updateAvailable: false,
      installEnabled: false,
      uninstallEnabled: false,
      statusText: 'Not installed',
      extra: {
        'physical_ini_present': parts.isNotEmpty && parts[0] == 'yes',
        'physical_ini_legacy_present': parts.length > 1 && parts[1] == 'yes',
        'auto_disc_detection_enabled': parts.length > 2 && parts[2] == 'yes',
        'auto_disc_detection_current_main': parts.length > 3
            ? parts.sublist(3).join('\t')
            : '',
      },
    );
  }

  Future<InstallCenterStatus> _checkPhysicalDiscBaseStatus() async {
    final files = await connectionService.runCommand(
      r'''for f in '/media/fat/MiSTer_Physical-CD' '/media/fat/_Physical Disc Cores/CDi.mgl' '/media/fat/_Physical Disc Cores/Cores/CDi.rbf' '/media/fat/_Physical Disc Cores/MegaCD.mgl' '/media/fat/_Physical Disc Cores/PSX.mgl' '/media/fat/_Physical Disc Cores/Saturn.mgl' '/media/fat/_Physical Disc Cores/TurboGrafx16-CD.mgl'; do [ -e "$f" ] && echo x; done''',
    );
    final count = RegExp(
      r'^x$',
      multiLine: true,
    ).allMatches(files.message).length;
    final supplemental = await _checkPhysicalDiscSupplementalStatus();
    return InstallCenterStatus(
      kind: count == 0
          ? InstallCenterStatusKind.notInstalled
          : count == 7
          ? InstallCenterStatusKind.installed
          : InstallCenterStatusKind.partial,
      installed: count > 0,
      updateAvailable: false,
      installEnabled: count < 7,
      uninstallEnabled: count > 0,
      statusText: count == 0
          ? 'Not installed'
          : count == 7
          ? 'Installed'
          : 'Missing files',
      extra: supplemental.extra,
    );
  }

  Future<bool> setAutoDiscDetectionEnabled(bool enabled) async {
    if (!connectionService.isConnected) {
      throw Exception('No active MiSTer connection.');
    }
    final command = enabled
        ? r'''touch /media/fat/MiSTer.ini && awk 'BEGIN{inmenu=0;seen=0;written=0} /^[ \t]*\[[^]]+\]/{if(inmenu&&!written){print "main=MiSTer_Physical-CD";written=1} line=$0; name=line; sub(/^[ \t]*\[/,"",name); sub(/\].*$/,"",name); inmenu=(tolower(name)=="menu"); if(inmenu)seen=1; print; next} inmenu && /^[ \t]*main[ \t]*=/{if(!written){print "main=MiSTer_Physical-CD";written=1} next} {print} END{if(inmenu&&!written)print "main=MiSTer_Physical-CD"; else if(!seen)print "\n[menu]\nmain=MiSTer_Physical-CD"}' /media/fat/MiSTer.ini > /media/fat/MiSTer.ini.mc && mv /media/fat/MiSTer.ini.mc /media/fat/MiSTer.ini'''
        : r'''awk 'BEGIN{inmenu=0} /^[ \t]*\[[^]]+\]/{line=$0; name=line; sub(/^[ \t]*\[/,"",name); sub(/\].*$/,"",name); inmenu=(tolower(name)=="menu"); print; next} inmenu && /^[ \t]*main[ \t]*=[ \t]*MiSTer_Physical-CD([ \t]*[;#].*)?[ \t]*$/{next} {print}' /media/fat/MiSTer.ini > /media/fat/MiSTer.ini.mc && mv /media/fat/MiSTer.ini.mc /media/fat/MiSTer.ini''';
    final result = await connectionService.runCommand(command);
    if (!result.success) {
      throw Exception('Could not update Auto Disc Detection in MiSTer.ini.');
    }
    await connectionService.runCommand(
      'echo "load_core /media/fat/menu.rbf" > /dev/MiSTer_cmd',
    );
    return true;
  }

  Future<void> _ensurePhysicalDiscIni(void Function(String) log) async {
    final command =
        r'''touch /media/fat/MiSTer.ini && awk 'BEGIN{s=0;done=0} /^[ \t]*\[(CD-\*|A0CD-\*)\][ \t]*([;#].*)?$/{s=1;next} /^[ \t]*\[/{s=0} !s{print} END{print "\n[A0CD-*]\nmain=MiSTer_Physical-CD"}' /media/fat/MiSTer.ini > /media/fat/MiSTer.ini.mc && mv /media/fat/MiSTer.ini.mc /media/fat/MiSTer.ini''';
    final result = await connectionService.runCommand(command);
    if (!result.success)
      throw Exception('Could not update Physical Disc Cores in MiSTer.ini.');
    log('Ensured [A0CD-*] in MiSTer.ini.');
  }

  Future<void> _removePhysicalDiscIni(void Function(String) log) async {
    await connectionService.runCommand(
      r'''awk 'BEGIN{s=0} /^[ \t]*\[(CD-\*|A0CD-\*)\][ \t]*([;#].*)?$/{s=1;next} /^[ \t]*\[/{s=0} !s{print}' /media/fat/MiSTer.ini > /media/fat/MiSTer.ini.mc && mv /media/fat/MiSTer.ini.mc /media/fat/MiSTer.ini''',
    );
    log('Removed Physical Disc INI entry from MiSTer.ini.');
  }

  Future<void> _prepareDownloaderMigration(
    String handler,
    void Function(String) log,
  ) async {
    final commands = <String, String>{
      '3s_arm':
          "rm -f /media/fat/MiSTer_3S-ARM /media/fat/_Other/3S-ARM.rbf /media/fat/games/3s-arm/.mister_companion_version /media/fat/games/3sx/.mister_companion_version",
      'dreamster':
          "rm -f /media/fat/Scripts/DreamSTer.sh /media/fat/minicast/load_fpga_bitstream /media/fat/minicast/mem_wc.ko /media/fat/minicast/minicast.elf /media/fat/minicast/polly2-rtl.rbf /media/fat/minicast/setup_hdmi /media/fat/minicast/.mister_companion_manifest.json",
      'mister_duke3d':
          "rm -f /media/fat/Mister_duke3d /media/fat/_Other/DUKE3D.rbf /media/fat/games/DUKE3D/.mister_companion_version",
      'megavgmdrive':
          "rm -f '/media/fat/_Custom Cores/MegaVGMDrive.mgl' '/media/fat/_Custom Cores/Cores/VGM_MD_MiSTer.rbf' '/media/fat/_Custom Cores/Cores'/MegaVGMdrive_MiSTer*.rbf /media/fat/Scripts/.config/MegaVGMDrive/release.json",
      'mister_quake':
          "rm -f /media/fat/MiSTer_Quake /media/fat/_Other/Quake.rbf /media/fat/games/quake/.mister_companion_version",
      'mms2_gb_core':
          "rm -f /media/fat/MMS2/Gameboy_*.rbf '/media/fat/Load GB-GBC Cartridge.mgl' /media/fat/config/MMS2_GB_Cart.CFG",
      'paprium_megadrive':
          "rm -f '/media/fat/_Custom Cores/Cores'/MegaDrive_Paprium_*.rbf '/media/fat/_Custom Cores/PapriumMD.mgl'",
      'sonic_mania_mister':
          "rm -f /media/fat/_Other/Sonic_Mania*.rbf /media/fat/MiSTer_SonicMania /media/fat/games/sonic-mania/.mister_companion_version",
      'physical_disc_cores':
          "rm -f '/media/fat/MiSTer_Physical-CD' '/media/fat/_Physical Disc Cores/CDi.mgl' '/media/fat/_Physical Disc Cores/Cores/CDi.rbf' '/media/fat/_Physical Disc Cores/MegaCD.mgl' '/media/fat/_Physical Disc Cores/PSX.mgl' '/media/fat/_Physical Disc Cores/Saturn.mgl' '/media/fat/_Physical Disc Cores/TurboGrafx16-CD.mgl'",
      'retroachievement_cores':
          "rm -rf /media/fat/_RA_Cores '/media/fat/_RA Cores' /media/fat/Scripts/.config/ra_cores; rm -f /media/fat/MiSTer_RA /media/fat/MiSTer_RA.ini /media/fat/achievement.wav",
    };
    final command = commands[handler];
    if (command != null) {
      log('Detected a manual installation; preparing it for Downloader...');
      await connectionService.runCommand(command);
    }
  }

  Future<DesktopExtraStatusResult> _checkDownloaderExtraStatus(
    DownloaderDatabase database, {
    required bool checkLatest,
  }) async {
    final configured = await _downloaderActions.isConfigured(database);
    var updateAvailable = false;
    var latestError = '';
    if (configured && checkLatest) {
      try {
        updateAvailable = await _downloaderActions.checkForUpdate(
          database,
          null,
        );
      } catch (e) {
        latestError = e.toString();
      }
    }
    return DesktopExtraStatusResult(
      installed: configured,
      installedVersion: '',
      latestVersion: '',
      latestError: latestError,
      updateAvailable: updateAvailable,
      configured: configured,
      dataFilePresent: false,
      statusText: updateAvailable
          ? 'Update available'
          : configured
          ? 'Installed'
          : 'Not installed',
      installLabel: updateAvailable ? 'Update' : 'Install',
      installEnabled: !configured || updateAvailable,
      checkUpdatesEnabled: configured,
      uploadEnabled: false,
      editConfigEnabled: configured,
      uninstallEnabled: configured,
    );
  }

  Future<DesktopExtraStatusResult> _checkMisterQuakeStatus({
    required bool checkLatest,
  }) async {
    final status = await _misterQuakeActions.status(checkLatest: checkLatest);
    return DesktopExtraStatusResult(
      installed: status.installed,
      installedVersion: status.installedVersion,
      latestVersion: status.latestVersion,
      latestError: status.latestError,
      updateAvailable: status.updateAvailable,
      configured: status.installed,
      dataFilePresent: status.pakPresent,
      statusText: status.updateAvailable
          ? 'Update available'
          : (status.installed ? 'Installed' : 'Not installed'),
      installLabel: status.updateAvailable
          ? 'Update'
          : (status.installed ? 'Reinstall' : 'Install'),
      installEnabled: true,
      checkUpdatesEnabled: status.installed,
      uploadEnabled: status.installed,
      editConfigEnabled: false,
      uninstallEnabled: status.installed,
    );
  }

  Future<DesktopExtraStatusResult> _checkDreamsterStatus({
    required bool checkLatest,
  }) async {
    final status = await _dreamsterActions.status(checkLatest: checkLatest);
    return DesktopExtraStatusResult(
      installed: status.installed,
      installedVersion: status.installedVersion,
      latestVersion: status.latestVersion,
      latestError: status.latestError,
      updateAvailable: status.updateAvailable,
      configured: status.installed,
      dataFilePresent: status.biosPresent,
      statusText: status.updateAvailable
          ? 'Update available'
          : (status.installed ? 'Installed' : 'Not installed'),
      installLabel: status.updateAvailable
          ? 'Update'
          : (status.installed ? 'Installed' : 'Install'),
      installEnabled: !status.installed || status.updateAvailable,
      checkUpdatesEnabled: status.installed,
      uploadEnabled: status.installed && !status.biosPresent,
      editConfigEnabled: false,
      uninstallEnabled: status.installed,
    );
  }

  Future<DesktopExtraStatusResult> _checkMisterDuke3dStatus({
    required bool checkLatest,
  }) async {
    final status = await _misterDuke3dActions.status(checkLatest: checkLatest);
    return DesktopExtraStatusResult(
      installed: status.installed,
      installedVersion: status.installedVersion,
      latestVersion: status.latestVersion,
      latestError: status.latestError,
      updateAvailable: status.updateAvailable,
      configured: status.installed,
      dataFilePresent: status.grpPresent,
      statusText: status.updateAvailable
          ? 'Update available'
          : (status.installed ? 'Installed' : 'Not installed'),
      installLabel: status.updateAvailable
          ? 'Update'
          : (status.installed ? 'Installed' : 'Install'),
      installEnabled: !status.installed || status.updateAvailable,
      checkUpdatesEnabled: status.installed,
      uploadEnabled: status.installed && !status.grpPresent,
      editConfigEnabled: false,
      uninstallEnabled: status.installed,
    );
  }

  InstallCenterStatus _fromExtraStatus({
    required bool installed,
    required bool updateAvailable,
    required bool installEnabled,
    required bool uninstallEnabled,
    required String statusText,
    required String installedVersion,
    required String latestVersion,
    required String latestError,
    Map<String, dynamic> extra = const <String, dynamic>{},
  }) {
    return InstallCenterStatus(
      kind: updateAvailable
          ? InstallCenterStatusKind.updateAvailable
          : installed
          ? InstallCenterStatusKind.installed
          : InstallCenterStatusKind.notInstalled,
      installed: installed,
      updateAvailable: updateAvailable,
      installEnabled: installEnabled,
      uninstallEnabled: uninstallEnabled,
      statusText: _cleanStatusText(statusText),
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      latestError: latestError,
      extra: extra,
    );
  }

  Future<List<RaCoreComponentStatus>> getRaCoreComponentStatuses({
    bool checkLatest = false,
  }) {
    return _desktopExtrasActions.getRaCoreComponentStatuses(
      checkLatest: checkLatest,
    );
  }

  Future<StreamedCommandResult> installSelectedRaCores(
    List<String> selectedKeys,
    void Function(String line) onLogLine,
  ) async {
    await _desktopExtrasActions.installOrUpdateRaCores(
      onLogLine,
      selectedKeys: selectedKeys,
    );
    return _successResult();
  }

  Future<StreamedCommandResult> uninstallSelectedRaCores(
    List<String> selectedKeys,
    void Function(String line) onLogLine,
  ) async {
    await _desktopExtrasActions.uninstallRaCores(
      onLogLine,
      selectedKeys: selectedKeys,
    );
    return _successResult();
  }

  Future<StreamedCommandResult> installOrUpdate(
    InstallCenterItem item,
    void Function(String line) onLogLine, {
    String? romInstallPath,
  }) async {
    if (!connectionService.isConnected) {
      return const StreamedCommandResult(
        success: false,
        output: '',
        error: 'No active MiSTer connection.',
      );
    }

    if (item.type == 'script' &&
        _downloaderDatabaseForHandler(item.handler) == null) {
      return _installScript(item.handler, onLogLine);
    }

    if (item.type == 'wallpaper_pack') {
      final source = wallpaperSourceForItem(item);
      if (source == null) return _unsupportedResult();
      return wallpapersService.installSource(source, onLogLine);
    }

    if (item.type == 'rom') {
      return _installRomItem(item, onLogLine, installPath: romInstallPath);
    }

    if (item.handler == 'zaparoo_frontend') {
      DownloaderConfigurationSnapshot? snapshot;
      try {
        snapshot = await _downloaderActions.prepare(DownloaderActions.zaparoo);
        final result = await _downloaderActions.runOnlyPrepared(
          DownloaderActions.zaparoo,
          onLogLine,
        );
        if (!result.success) {
          await _downloaderActions.restore(snapshot);
          return result;
        }
        await _desktopExtrasActions.enableZaparooFrontend(onLogLine);
        return result;
      } catch (_) {
        if (snapshot != null) await _downloaderActions.restore(snapshot);
        rethrow;
      }
    }

    final downloaderDatabase = _downloaderDatabaseForHandler(item.handler);
    if (downloaderDatabase != null) {
      final configured = await _downloaderActions.isConfigured(
        downloaderDatabase,
      );
      DownloaderConfigurationSnapshot? snapshot;
      try {
        if (item.handler == 'physical_disc_cores') {
          final physical = await _checkPhysicalDiscBaseStatus();
          final legacyIni =
              physical.extra['physical_ini_legacy_present'] == true;
          final currentIni = physical.extra['physical_ini_present'] == true;
          if (configured && physical.installed && !currentIni && !legacyIni) {
            await _ensurePhysicalDiscIni(onLogLine);
            return _successResult();
          }
        } else {
          final managedIni = _managedIniForHandler(item.handler);
          if (configured && managedIni != null) {
            final states = await _cheapDownloaderInstallationStates([
              downloaderDatabase,
            ]);
            if (states[downloaderDatabase.id]?.installed == true &&
                !await _managedIniEntryPresent(managedIni.$1, managedIni.$2)) {
              await _ensureManagedIniEntry(
                managedIni.$1,
                managedIni.$2,
                onLogLine,
              );
              return _successResult();
            }
          }
        }

        // Match Desktop: canonicalize and snapshot the selected database
        // before migration, INI injection, or Downloader execution.
        snapshot = await _downloaderActions.prepare(downloaderDatabase);
        if (!configured) {
          await _prepareDownloaderMigration(item.handler, onLogLine);
        }
        await _prepareDownloaderEntryFiles(item.handler, onLogLine);

        final result = await _downloaderActions.runOnlyPrepared(
          downloaderDatabase,
          onLogLine,
        );
        if (result.success) {
          await _finishDownloaderEntryFiles(item.handler, onLogLine);
        } else if (snapshot != null) {
          await _downloaderActions.restore(snapshot);
        }
        return result;
      } catch (_) {
        if (snapshot != null) await _downloaderActions.restore(snapshot);
        rethrow;
      }
    }

    if (item.handler == '3s_arm') {
      await _extrasActions.installOrUpdate3sx(onLogLine);
      return _successResult();
    }

    if (item.handler == 'megavgmdrive') {
      return _installMegaVgmDrive(onLogLine);
    }

    switch (item.handler) {
      case 'sonic_mania_mister':
        await _desktopExtrasActions.installOrUpdateSonicMania(onLogLine);
        return _successResult();
      case 'zaparoo_frontend':
        await _desktopExtrasActions.installOrUpdateZaparooFrontend(onLogLine);
        return _successResult();
      case 'retroachievement_cores':
        {
          final result = await _downloaderActions.runOnly(
            DownloaderActions.retroAchievements,
            onLogLine,
          );
          if (result.success) await _ensureRaMisterIni(onLogLine);
          return result;
        }
      case 'mister_quake':
        return _misterQuakeActions.installOrUpdate(onLogLine);
      case 'dreamster':
        return _dreamsterActions.installOrUpdate(onLogLine);
      case 'mister_duke3d':
        return _misterDuke3dActions.installOrUpdate(onLogLine);
      case 'mms2_gb_core':
        await _desktopExtrasActions.installOrUpdateMms2GbCore(onLogLine);
        return _successResult();
      case 'paprium_megadrive':
        await _desktopExtrasActions.installOrUpdatePapriumMegaDrive(onLogLine);
        return _successResult();
    }

    return _unsupportedResult();
  }

  Future<StreamedCommandResult> uninstall(
    InstallCenterItem item,
    void Function(String line) onLogLine, {
    bool forceDownloader = false,
  }) async {
    if (!connectionService.isConnected) {
      return const StreamedCommandResult(
        success: false,
        output: '',
        error: 'No active MiSTer connection.',
      );
    }

    if (item.type == 'script' &&
        _downloaderDatabaseForHandler(item.handler) == null) {
      return _uninstallScript(item.handler, onLogLine);
    }

    if (item.type == 'wallpaper_pack') {
      final source = wallpaperSourceForItem(item);
      if (source == null) return _unsupportedResult();
      return wallpapersService.removeSource(source, onLogLine);
    }

    if (item.type == 'rom') {
      return _uninstallRomItem(item, onLogLine);
    }

    final downloaderDatabase = _downloaderDatabaseForHandler(item.handler);
    if (downloaderDatabase != null) {
      _lastDownloaderUninstallMissingDrives = false;
      final configured = await _downloaderActions.isConfigured(
        downloaderDatabase,
      );
      if (!configured) {
        await _prepareDownloaderMigration(item.handler, onLogLine);
        await _downloaderActions.removeSection(downloaderDatabase);
        if (item.handler == 'retroachievement_cores')
          await _removeRaMisterIni(onLogLine);
        if (item.handler == 'physical_disc_cores')
          await _removePhysicalDiscIni(onLogLine);
        final managedIni = _managedIniForHandler(item.handler);
        if (managedIni != null)
          await _removeManagedIniEntry(managedIni.$1, managedIni.$2, onLogLine);
        if (item.handler == 'mister_emby') await _removeMisterEmby(onLogLine);
        return _successResult();
      }
      final result = await _downloaderActions.uninstall(
        downloaderDatabase,
        onLogLine,
        force: forceDownloader,
      );
      _lastDownloaderUninstallMissingDrives = result.error.startsWith(
        'MISSING_DRIVES:',
      );
      if (result.success) {
        if (item.handler == 'mister_emby') await _removeMisterEmby(onLogLine);
        if (item.handler == 'retroachievement_cores')
          await _removeRaMisterIni(onLogLine);
        if (item.handler == 'physical_disc_cores')
          await _removePhysicalDiscIni(onLogLine);
        final managedIni = _managedIniForHandler(item.handler);
        if (managedIni != null)
          await _removeManagedIniEntry(managedIni.$1, managedIni.$2, onLogLine);
        if (item.handler == 'dvd_player') {
          final css = await connectionService.runCommand(
            "test -f '/media/fat/DVD/lib/libdvdcss.so.2' && echo yes || echo no",
          );
          if (css.message.trim() == 'yes') {
            onLogLine(
              'Preserved user library: /media/fat/DVD/lib/libdvdcss.so.2',
            );
          }
        }
      }
      return result;
    }

    if (item.handler == '3s_arm') {
      await _extrasActions.uninstall3sx(onLogLine);
      return _successResult();
    }

    if (item.handler == 'megavgmdrive') {
      return _uninstallMegaVgmDrive(onLogLine);
    }

    switch (item.handler) {
      case 'sonic_mania_mister':
        await _desktopExtrasActions.uninstallSonicMania(onLogLine);
        return _successResult();
      case 'zaparoo_frontend':
        await _desktopExtrasActions.uninstallZaparooFrontend(onLogLine);
        return _successResult();
      case 'retroachievement_cores':
        {
          final result = await _downloaderActions.uninstall(
            DownloaderActions.retroAchievements,
            onLogLine,
          );
          if (result.success) await _removeRaMisterIni(onLogLine);
          return result;
        }
      case 'mister_quake':
        return _misterQuakeActions.uninstall(onLogLine);
      case 'dreamster':
        return _dreamsterActions.uninstall(onLogLine);
      case 'mister_duke3d':
        return _misterDuke3dActions.uninstall(onLogLine);
      case 'mms2_gb_core':
        await _desktopExtrasActions.uninstallMms2GbCore(onLogLine);
        return _successResult();
      case 'paprium_megadrive':
        await _desktopExtrasActions.uninstallPapriumMegaDrive(
          removeGameFolder: false,
          log: onLogLine,
        );
        return _successResult();
    }

    return _unsupportedResult();
  }

  Future<StreamedCommandResult> _installScript(
    String handler,
    void Function(String line) onLogLine,
  ) {
    return switch (handler) {
      'update_all' => _updateAllActions.install(onLogLine),
      'zaparoo' => _installZaparooDownloader(onLogLine),
      'migrate_sd' => _migrateSdActions.install(onLogLine),
      'cifs_mount' => _cifsMountActions.install(onLogLine),
      'auto_time' => _autoTimeActions.install(onLogLine),
      'cd_game_organizer' => _cdGameOrganizerActions.install(onLogLine),
      'dav_browser' => _davBrowserActions.install(onLogLine),
      'ftp_save_sync' => _ftpSaveSyncActions.install(onLogLine),
      'static_wallpaper' => _staticWallpaperActions.install(onLogLine),
      'syncthing' => _syncthingActions.install(onLogLine),
      'ra_viewer' => _raViewerActions.install(onLogLine),
      _ => Future.value(_unsupportedResult()),
    };
  }

  Future<StreamedCommandResult> _installZaparooDownloader(
    void Function(String line) log,
  ) async {
    DownloaderConfigurationSnapshot? snapshot;
    try {
      snapshot = await _downloaderActions.prepare(DownloaderActions.zaparoo);
      final result = await _downloaderActions.runOnlyPrepared(
        DownloaderActions.zaparoo,
        log,
      );
      if (!result.success) await _downloaderActions.restore(snapshot);
      return result;
    } catch (_) {
      if (snapshot != null) await _downloaderActions.restore(snapshot);
      rethrow;
    }
  }

  Future<StreamedCommandResult> _uninstallScript(
    String handler,
    void Function(String line) onLogLine,
  ) {
    return switch (handler) {
      'cifs_mount' => _cifsMountActions.uninstall(onLogLine),
      'auto_time' => _autoTimeActions.uninstall(onLogLine),
      'cd_game_organizer' => _cdGameOrganizerActions.uninstall(onLogLine),
      'dav_browser' => _davBrowserActions.uninstall(onLogLine),
      'ftp_save_sync' => _ftpSaveSyncActions.uninstall(onLogLine),
      'static_wallpaper' => _staticWallpaperActions.uninstall(onLogLine),
      'syncthing' => _syncthingActions.uninstall(onLogLine),
      'ra_viewer' => _raViewerActions.uninstall(onLogLine),
      'zaparoo' => _downloaderActions.uninstall(
        DownloaderActions.zaparoo,
        onLogLine,
      ),
      _ => _genericScriptUninstall(handler, onLogLine),
    };
  }

  Future<StreamedCommandResult> _genericScriptUninstall(
    String handler,
    void Function(String line) onLogLine,
  ) async {
    if (!scriptDefinitions.any((definition) => definition.key == handler)) {
      return _unsupportedResult();
    }

    final path = '/media/fat/Scripts/$handler.sh';
    onLogLine('Removing $path...');
    final result = await connectionService.runCommand('rm -f ${_quote(path)}');
    if (!result.success) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to remove $path: ${result.message}',
      );
    }
    onLogLine('Removed $handler.');
    return _successResult();
  }

  WallpaperSourceDefinition? wallpaperSourceForItem(InstallCenterItem item) {
    final handler = item.handler == 'wallpaper_pack' ? item.id : item.handler;
    return _wallpaperSourceForHandler(handler);
  }

  WallpaperSourceDefinition? _wallpaperSourceForHandler(String handler) {
    return switch (handler) {
      'ranny_snice_wallpapers' => WallpapersService.rannyAll,
      'pcn_challenge_wallpapers' => WallpapersService.pcnChallenge,
      'pcn_premium_wallpapers' => WallpapersService.pcnPremium,
      'anime0t4ku_wallpapers' => WallpapersService.anime0t4ku,
      _ => null,
    };
  }

  Future<InstallCenterStatus> _checkMegaVgmDriveStatus({
    required bool checkLatest,
  }) async {
    final rbfResult = await connectionService.runCommand(
      "find ${_quote(_megaVgmDriveCoresDir)} -maxdepth 1 -type f "
      "\\( -name 'VGM_MD_MiSTer.rbf' -o -name 'MegaVGMdrive_MiSTer*.rbf' \\) "
      '-print -quit 2>/dev/null',
    );
    final rbfExists = rbfResult.success && rbfResult.message.trim().isNotEmpty;
    final mglExists = await _pathExists(_megaVgmDriveMglPath);
    final installed = rbfExists && mglExists;
    final partial = (rbfExists || mglExists) && !installed;
    final installedVersion = await _readMegaVgmDriveInstalledVersion();

    var latestVersion = '';
    var latestError = '';
    var updateAvailable = false;

    if (checkLatest) {
      try {
        final latest = await _fetchLatestMegaVgmDriveRelease();
        latestVersion = latest.version;
        updateAvailable =
            installed &&
            latestVersion.isNotEmpty &&
            (installedVersion.isEmpty || installedVersion != latestVersion);
      } catch (e) {
        latestError = e.toString();
      }
    }

    return InstallCenterStatus(
      kind: updateAvailable
          ? InstallCenterStatusKind.updateAvailable
          : installed
          ? InstallCenterStatusKind.installed
          : partial
          ? InstallCenterStatusKind.partial
          : InstallCenterStatusKind.notInstalled,
      installed: installed,
      updateAvailable: updateAvailable,
      installEnabled: !installed || updateAvailable || partial,
      uninstallEnabled: installed || partial,
      statusText: updateAvailable
          ? 'Update available'
          : installed
          ? 'Installed'
          : partial
          ? 'Missing files'
          : 'Not installed',
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      latestError: latestError,
      extra: <String, dynamic>{'folder_open_enabled': installed || partial},
    );
  }

  Future<StreamedCommandResult> _installMegaVgmDrive(
    void Function(String line) onLogLine,
  ) async {
    try {
      onLogLine('Checking latest MegaVGMDrive release...');
      final latest = await _fetchLatestMegaVgmDriveRelease();

      onLogLine(
        'Latest MegaVGMDrive core: ${latest.fileName} (${latest.version})',
      );
      onLogLine('Downloading ${latest.fileName}...');
      final rbfBytes = await _downloadBytes(latest.rbfUrl);

      onLogLine('Downloading launcher...');
      final mglBytes = await _downloadBytes(_megaVgmDriveMglUrl);

      final mkdirResult = await connectionService.runCommand(
        'mkdir -p ${_quote(_megaVgmDriveCoresDir)} ${_quote(_megaVgmDriveGameDir)} ${_quote(_megaVgmDriveConfigDir)}',
      );
      if (!mkdirResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error:
              'Failed to create MegaVGMDrive folders: ${mkdirResult.message}',
        );
      }

      final marker = jsonEncode({
        'schema_version': 1,
        'installed_at': DateTime.now().toUtc().toIso8601String(),
        'tag': latest.version,
        'version': latest.version,
        'filename': latest.fileName,
        'rbf_url': latest.rbfUrl,
      });

      final uploadResult = await connectionService.uploadBytesBatch(
        items: [
          BatchUploadItem(remotePath: _megaVgmDriveRbfPath, bytes: rbfBytes),
          BatchUploadItem(remotePath: _megaVgmDriveMglPath, bytes: mglBytes),
          BatchUploadItem(
            remotePath: _megaVgmDriveMarkerPath,
            bytes: utf8.encode(marker),
          ),
        ],
      );

      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: uploadResult.errors.join('\n'),
        );
      }

      onLogLine('MegaVGMDrive ${latest.version} installed.');
      onLogLine('Game folder ready at /media/fat/games/MegaVGMDrive.');
      onLogLine('Soft reboot MiSTer if the menu entry is not visible yet.');
      return _successResult();
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install MegaVGMDrive: $e',
      );
    }
  }

  Future<StreamedCommandResult> _uninstallMegaVgmDrive(
    void Function(String line) onLogLine,
  ) async {
    onLogLine('Removing MegaVGMDrive files...');
    final commands = [
      'rm -f ${_quote(_megaVgmDriveRbfPath)}',
      'rm -f ${_quote(_megaVgmDriveMglPath)}',
      'rm -f ${_quote(_megaVgmDriveMarkerPath)}',
      'rmdir ${_quote(_megaVgmDriveConfigDir)} 2>/dev/null || true',
      'rmdir ${_quote(_megaVgmDriveCoresDir)} 2>/dev/null || true',
      'rmdir ${_quote(_megaVgmDriveCustomDir)} 2>/dev/null || true',
    ];

    for (final command in commands) {
      final result = await connectionService.runCommand(command);
      if (!result.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: result.message,
        );
      }
    }

    onLogLine('MegaVGMDrive files removed.');
    onLogLine('Game folder was kept at /media/fat/games/MegaVGMDrive.');
    return _successResult();
  }

  Future<String> _readMegaVgmDriveInstalledVersion() async {
    final result = await connectionService.runCommand(
      'cat ${_quote(_megaVgmDriveMarkerPath)} 2>/dev/null',
    );
    if (!result.success || result.message.trim().isEmpty) return '';
    try {
      final data = jsonDecode(result.message);
      if (data is Map) {
        return (data['version'] ?? data['tag'] ?? '').toString().trim();
      }
    } catch (_) {}
    return '';
  }

  Future<bool> _pathExists(String path) async {
    final result = await connectionService.runCommand(
      'test -e ${_quote(path)} && echo EXISTS || echo MISSING',
    );
    return result.success && result.message.contains('EXISTS');
  }

  Future<_MegaVgmDriveRelease> _fetchLatestMegaVgmDriveRelease() async {
    final latestUri = Uri.parse(
      'https://github.com/$_megaVgmDriveRepo/releases/latest',
    );
    final client = http.Client();
    String version = '';

    try {
      final request = http.Request('GET', latestUri)
        ..followRedirects = false
        ..headers.addAll(const {
          'Accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'User-Agent': 'MiSTerCompanionMobile',
        });
      final response = await client.send(request);
      final location = response.headers['location'];
      final finalUrl = location == null
          ? ''
          : latestUri.resolve(location).toString();
      const marker = '/releases/tag/';
      if (finalUrl.contains(marker)) {
        version = Uri.decodeComponent(
          finalUrl.split(marker).last.split('?').first.trim(),
        );
      }
    } finally {
      client.close();
    }

    if (version.isEmpty) {
      throw Exception('Unable to determine latest MegaVGMDrive release.');
    }

    final assetsResponse = await http.get(
      Uri.parse(
        'https://github.com/$_megaVgmDriveRepo/releases/expanded_assets/$version',
      ),
      headers: const {
        'Accept': 'text/html,*/*',
        'User-Agent': 'MiSTerCompanionMobile',
      },
    );

    final hrefPattern = RegExp('href="([^"]+)"');
    for (final match in hrefPattern.allMatches(assetsResponse.body)) {
      final href = (match.group(1) ?? '').replaceAll('&amp;', '&');
      if (!href.contains('/releases/download/')) continue;
      if (!href.contains('/$_megaVgmDriveRepo/releases/download/$version/'))
        continue;

      final url = Uri.parse('https://github.com').resolve(href).toString();
      final fileName = Uri.decodeComponent(
        url.split('?').first.split('/').last,
      );
      if (fileName.toLowerCase() != _megaVgmDriveRbfName.toLowerCase())
        continue;

      return _MegaVgmDriveRelease(
        version: version,
        fileName: fileName,
        rbfUrl: url,
      );
    }

    throw Exception(
      'Unable to find $_megaVgmDriveRbfName in the latest MegaVGMDrive release.',
    );
  }

  Future<List<int>> _downloadBytes(String url) async {
    final response = await http
        .get(
          Uri.parse(url),
          headers: const {'User-Agent': 'MiSTerCompanionMobile'},
        )
        .timeout(const Duration(seconds: 90));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Download failed: HTTP ${response.statusCode}');
    }
    return response.bodyBytes;
  }

  String _quote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  String _cleanStatusText(String text) {
    return text
        .replaceAll('✓', '')
        .replaceAll('✗', '')
        .replaceAll('▲', '')
        .replaceAll('⚠', '')
        .trim();
  }

  Future<InstallCenterStatus> _checkRomStatus(InstallCenterItem item) async {
    final manifest = await _readRomManifest();
    final installedRoms = manifest['installed_roms'];
    final entry = installedRoms is Map ? installedRoms[item.id] : null;

    if (entry is! Map) {
      return const InstallCenterStatus(
        kind: InstallCenterStatusKind.notInstalled,
        installed: false,
        updateAvailable: false,
        installEnabled: true,
        uninstallEnabled: false,
        statusText: 'Not installed',
      );
    }

    final installedVersion = (entry['installed_version'] ?? '').toString();
    final latestVersion = item.version;
    final updateAvailable =
        latestVersion.isNotEmpty &&
        installedVersion.isNotEmpty &&
        latestVersion != installedVersion;

    return InstallCenterStatus(
      kind: updateAvailable
          ? InstallCenterStatusKind.updateAvailable
          : InstallCenterStatusKind.installed,
      installed: true,
      updateAvailable: updateAvailable,
      installEnabled: updateAvailable,
      uninstallEnabled: true,
      statusText: updateAvailable ? 'Update available' : 'Installed',
      installedVersion: installedVersion,
      latestVersion: latestVersion,
      installPath: (entry['install_path'] ?? '').toString(),
    );
  }

  Future<Map<String, dynamic>> _readRomManifest() async {
    try {
      final result = await connectionService.runCommand(
        'cat ${_quote(_romManifestPath)} 2>/dev/null',
      );
      final text = result.message.trim();
      if (result.success && text.isNotEmpty) {
        final data = jsonDecode(text);
        if (data is Map) {
          final manifest = Map<String, dynamic>.from(data);
          manifest['installed_roms'] ??= <String, dynamic>{};
          return manifest;
        }
      }
    } catch (_) {}

    return <String, dynamic>{
      'schema_version': 1,
      'installed_roms': <String, dynamic>{},
    };
  }

  Future<void> _writeRomManifest(Map<String, dynamic> manifest) async {
    manifest['schema_version'] ??= 1;
    manifest['installed_roms'] ??= <String, dynamic>{};

    final mkdirResult = await connectionService.runCommand(
      'mkdir -p ${_quote(_romManifestDir)}',
    );
    if (!mkdirResult.success) {
      throw Exception(
        'Could not create ROM manifest folder: ${mkdirResult.message}',
      );
    }

    final uploadResult = await connectionService.uploadBytesBatch(
      items: [
        BatchUploadItem(
          remotePath: _romManifestPath,
          bytes: utf8.encode(
            const JsonEncoder.withIndent('  ').convert(manifest),
          ),
        ),
      ],
    );
    if (!uploadResult.success) {
      throw Exception(uploadResult.errors.join('\n'));
    }
  }

  Future<StreamedCommandResult> _installRomItem(
    InstallCenterItem item,
    void Function(String line) onLogLine, {
    String? installPath,
  }) async {
    try {
      final download = item.download;
      final url = (download['url'] ?? '').toString().trim();
      if (url.isEmpty) {
        return const StreamedCommandResult(
          success: false,
          output: '',
          error: 'This ROM entry does not have a download URL.',
        );
      }

      final downloadType = (download['type'] ?? 'file')
          .toString()
          .toLowerCase();
      final targetBase = _normalizeMisterRelativePath(
        installPath ?? item.defaultInstallPath,
        defaultPath: '/games',
      );

      onLogLine('Downloading ${item.name}...');
      final data = await _downloadBytes(url);
      final uploads = <BatchUploadItem>[];
      final installedFiles = <String>[];

      if (downloadType == 'archive') {
        final allowedExts = _romInstallExtensions(download);
        final archive = ZipDecoder().decodeBytes(data);
        for (final file in archive.files) {
          if (!file.isFile) continue;
          final filename = file.name.split('/').last.split('\\').last.trim();
          if (filename.isEmpty) continue;
          final ext = _extensionOf(filename).toLowerCase();
          if (allowedExts.isNotEmpty && !allowedExts.contains(ext)) continue;

          final remoteRelative = _normalizeMisterRelativePath(
            '$targetBase/$filename',
          );
          final remotePath = _resolveMisterRelativePath(remoteRelative);
          uploads.add(
            BatchUploadItem(
              remotePath: remotePath,
              bytes: List<int>.from(file.content as List<int>),
            ),
          );
          installedFiles.add(remoteRelative);
        }
      } else {
        final filename = _romDownloadFilename(item, url);
        final remoteRelative = _normalizeMisterRelativePath(
          '$targetBase/$filename',
        );
        uploads.add(
          BatchUploadItem(
            remotePath: _resolveMisterRelativePath(remoteRelative),
            bytes: data,
          ),
        );
        installedFiles.add(remoteRelative);
      }

      if (uploads.isEmpty) {
        return const StreamedCommandResult(
          success: false,
          output: '',
          error: 'No installable ROM files were found in the download.',
        );
      }

      onLogLine('Installing ROM files to $targetBase...');
      final uploadResult = await connectionService.uploadBytesBatch(
        items: uploads,
      );
      if (!uploadResult.success) {
        return StreamedCommandResult(
          success: false,
          output: '',
          error: uploadResult.errors.join('\n'),
        );
      }

      final manifest = await _readRomManifest();
      final installedRoms = Map<String, dynamic>.from(
        manifest['installed_roms'] is Map
            ? manifest['installed_roms']
            : const {},
      );
      installedRoms[item.id] = <String, dynamic>{
        'id': item.id,
        'name': item.name,
        'system': item.system,
        'installed_version': item.version,
        'installed_at': DateTime.now().toUtc().toIso8601String(),
        'install_path': targetBase,
        'installed_files': installedFiles,
        'source_catalog_version': item.version,
      };
      manifest['installed_roms'] = installedRoms;
      await _writeRomManifest(manifest);

      for (final file in installedFiles) {
        onLogLine('Installed $file');
      }
      onLogLine('ROM install manifest updated.');
      return _successResult();
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to install ROM: $e',
      );
    }
  }

  Future<StreamedCommandResult> _uninstallRomItem(
    InstallCenterItem item,
    void Function(String line) onLogLine,
  ) async {
    try {
      final manifest = await _readRomManifest();
      final installedRoms = Map<String, dynamic>.from(
        manifest['installed_roms'] is Map
            ? manifest['installed_roms']
            : const {},
      );
      final entry = installedRoms[item.id];
      if (entry is! Map) {
        onLogLine('This ROM is not tracked as installed.');
        return _successResult();
      }

      final files = entry['installed_files'];
      if (files is List) {
        for (final value in files) {
          final relative = _normalizeMisterRelativePath(value.toString());
          final remotePath = _resolveMisterRelativePath(relative);
          final result = await connectionService.runCommand(
            'rm -f ${_quote(remotePath)}',
          );
          if (result.success) {
            onLogLine('Removed $relative');
          } else {
            onLogLine('Could not remove $relative: ${result.message}');
          }
        }
      }

      installedRoms.remove(item.id);
      manifest['installed_roms'] = installedRoms;
      await _writeRomManifest(manifest);
      onLogLine('ROM install manifest updated.');
      return _successResult();
    } catch (e) {
      return StreamedCommandResult(
        success: false,
        output: '',
        error: 'Failed to uninstall ROM: $e',
      );
    }
  }

  Set<String> _romInstallExtensions(Map<String, dynamic> download) {
    final value = download['install_extensions'];
    final items = value is List
        ? value
        : value is String
        ? <String>[value]
        : const <String>[];
    return items
        .map((e) => e.toString().toLowerCase().trim())
        .where((e) => e.startsWith('.'))
        .toSet();
  }

  String _romDownloadFilename(InstallCenterItem item, String url) {
    final explicit = (item.download['filename'] ?? '').toString().trim();
    if (explicit.isNotEmpty) return explicit;
    final uriName = Uri.parse(url).pathSegments.isEmpty
        ? ''
        : Uri.parse(url).pathSegments.last.trim();
    if (uriName.isNotEmpty) return uriName;
    return '${item.id}.rom';
  }

  String _extensionOf(String filename) {
    final dot = filename.lastIndexOf('.');
    if (dot < 0) return '';
    return filename.substring(dot);
  }

  String _normalizeMisterRelativePath(
    String? path, {
    String defaultPath = '/games',
  }) {
    var text = (path ?? '').replaceAll('\\', '/').trim();
    if (text.isEmpty) text = defaultPath;
    if (text.startsWith('/media/fat')) {
      text = text.substring('/media/fat'.length);
    }
    if (text.startsWith('/media/usb0')) {
      text = text.substring('/media/usb0'.length);
    }
    while (text.contains('//')) {
      text = text.replaceAll('//', '/');
    }
    if (!text.startsWith('/')) text = '/$text';
    if (text == '/') text = defaultPath;
    return text;
  }

  String _resolveMisterRelativePath(String relativePath) {
    return '/media/fat${_normalizeMisterRelativePath(relativePath)}';
  }

  Future<StreamedCommandResult> uploadMisterQuakePaks(
    List<String> paths,
    void Function(String line) onLogLine,
  ) {
    return _misterQuakeActions.uploadPaks(paths, onLogLine);
  }

  Future<StreamedCommandResult> uploadDreamsterBios(
    List<String> paths,
    void Function(String) log,
  ) => _dreamsterActions.uploadBios(paths, log);
  Future<StreamedCommandResult> uploadMisterDuke3dGrp(
    String path,
    void Function(String) log,
  ) => _misterDuke3dActions.uploadGrp(path, log);

  Future<void> _ensureRaMisterIni(void Function(String) log) async {
    const block = '[RA_*]\nmain=MiSTer_RA\n';
    final command =
        "touch /media/fat/MiSTer.ini; awk 'BEGIN{s=0} /^\\[/{s=(\$0==\"[RA_*]\")} !s{print}' /media/fat/MiSTer.ini > /media/fat/MiSTer.ini.tmp && mv /media/fat/MiSTer.ini.tmp /media/fat/MiSTer.ini; cat <<'__MC_RA_EOF__' >> /media/fat/MiSTer.ini\n\n${block}__MC_RA_EOF__";
    final result = await connectionService.runCommand(command);
    if (!result.success)
      throw Exception('Could not add RetroAchievement Cores to MiSTer.ini.');
    log('Ensured [RA_*] main=MiSTer_RA in MiSTer.ini.');
  }

  Future<void> _removeRaMisterIni(void Function(String) log) async {
    final result = await connectionService.runCommand(
      "test ! -f /media/fat/MiSTer.ini || { awk 'BEGIN{s=0} /^\\[/{s=(\$0==\"[RA_*]\")} !s{print}' /media/fat/MiSTer.ini > /media/fat/MiSTer.ini.tmp && mv /media/fat/MiSTer.ini.tmp /media/fat/MiSTer.ini; }",
    );
    if (!result.success)
      throw Exception(
        'Could not remove RetroAchievement Cores from MiSTer.ini.',
      );
    log('Removed [RA_*] block from MiSTer.ini.');
  }

  Future<StreamedCommandResult> disableZaparooFrontend(
    void Function(String line) onLogLine,
  ) async {
    await _desktopExtrasActions.disableZaparooFrontend(onLogLine);
    return _successResult();
  }

  Future<StreamedCommandResult> runScriptAction(
    String handler,
    String action,
    void Function(String line) onLogLine,
  ) async {
    return switch ((handler, action)) {
      ('update_all', 'run') => _updateAllActions.run(onLogLine),
      ('zaparoo', 'enable_service') => _zaparooActions.enableService(onLogLine),
      ('cifs_mount', 'mount') => _cifsMountActions.mount(onLogLine),
      ('cifs_mount', 'unmount') => _cifsMountActions.unmount(onLogLine),
      ('cifs_mount', 'remove_config') => _cifsMountActions.removeConfig(
        onLogLine,
      ),
      ('dav_browser', 'remove_config') => _davBrowserActions.removeConfig(
        onLogLine,
      ),
      ('ftp_save_sync', 'enable_service') => _ftpSaveSyncActions.enableService(
        onLogLine,
      ),
      ('ftp_save_sync', 'disable_service') =>
        _ftpSaveSyncActions.disableService(onLogLine),
      ('ftp_save_sync', 'remove_config') => _ftpSaveSyncActions.removeConfig(
        onLogLine,
      ),
      ('syncthing', 'enable_service') => _syncthingActions.enableStartOnBoot(
        onLogLine,
      ),
      ('syncthing', 'disable_service') => _syncthingActions.disableStartOnBoot(
        onLogLine,
      ),
      _ => Future.value(_unsupportedResult()),
    };
  }

  (String, String)? _managedIniForHandler(String handler) => switch (handler) {
    'mister_dvd' => ('DVD', 'MiSTer_DVDcss'),
    'dvd_player' => ('DVD-Player', 'MiSTer_DVD'),
    _ => null,
  };

  Future<String> _readMisterIni() async {
    final bytes = await connectionService.readRemoteBytes(
      '/media/fat/MiSTer.ini',
    );
    if (bytes == null || bytes.isEmpty) return '';
    return utf8.decode(bytes, allowMalformed: true).replaceAll('\r\n', '\n');
  }

  bool _iniEntryPresentInText(String text, String section, String mainValue) {
    var inSection = false;
    for (final rawLine in text.replaceAll('\r\n', '\n').split('\n')) {
      final line = rawLine.trim();
      final sectionMatch = RegExp(r'^\[([^\]]+)\]').firstMatch(line);
      if (sectionMatch != null) {
        inSection =
            sectionMatch.group(1)!.trim().toLowerCase() ==
            section.toLowerCase();
        continue;
      }
      if (!inSection) continue;
      final mainMatch = RegExp(
        r'^main\s*=\s*([^;#]+)',
        caseSensitive: false,
      ).firstMatch(line);
      if (mainMatch != null && mainMatch.group(1)!.trim() == mainValue)
        return true;
    }
    return false;
  }

  Future<bool> _managedIniEntryPresent(String section, String mainValue) async {
    return _iniEntryPresentInText(await _readMisterIni(), section, mainValue);
  }

  String _ensureManagedIniEntryText(
    String text,
    String section,
    String mainValue,
  ) {
    final normalized = text.replaceAll('\r\n', '\n');
    if (_iniEntryPresentInText(normalized, section, mainValue))
      return normalized;
    final lines = normalized.split('\n');
    final output = <String>[];
    var inTarget = false;
    var foundTarget = false;
    var wroteMain = false;
    for (final rawLine in lines) {
      final trimmed = rawLine.trim();
      final sectionMatch = RegExp(r'^\[([^\]]+)\]').firstMatch(trimmed);
      if (sectionMatch != null) {
        if (inTarget && !wroteMain) {
          output.add('main=$mainValue');
          wroteMain = true;
        }
        inTarget =
            sectionMatch.group(1)!.trim().toLowerCase() ==
            section.toLowerCase();
        if (inTarget) {
          foundTarget = true;
          wroteMain = false;
        }
        output.add(rawLine);
        continue;
      }
      if (inTarget &&
          RegExp(r'^\s*main\s*=', caseSensitive: false).hasMatch(rawLine)) {
        if (!wroteMain) {
          output.add('main=$mainValue');
          wroteMain = true;
        }
        continue;
      }
      output.add(rawLine);
    }
    if (inTarget && !wroteMain) output.add('main=$mainValue');
    if (!foundTarget) {
      while (output.isNotEmpty && output.last.isEmpty) {
        output.removeLast();
      }
      if (output.isNotEmpty) output.add('');
      output.add('[$section]');
      output.add('main=$mainValue');
    }
    return '${output.join('\n').replaceFirst(RegExp(r'\n+$'), '')}\n';
  }

  String _removeManagedIniEntryText(
    String text,
    String section,
    String mainValue,
  ) {
    final normalized = text.replaceAll('\r\n', '\n');
    final lines = normalized.split('\n');
    final output = <String>[];
    var index = 0;
    while (index < lines.length) {
      final line = lines[index];
      final match = RegExp(r'^\s*\[([^\]]+)\]').firstMatch(line);
      if (match == null ||
          match.group(1)!.trim().toLowerCase() != section.toLowerCase()) {
        output.add(line);
        index++;
        continue;
      }
      final block = <String>[line];
      index++;
      while (index < lines.length &&
          !RegExp(r'^\s*\[[^\]]+\]').hasMatch(lines[index])) {
        block.add(lines[index]);
        index++;
      }
      var removed = false;
      final keptBody = <String>[];
      for (final bodyLine in block.skip(1)) {
        final mainMatch = RegExp(
          r'^\s*main\s*=\s*([^;#]+)',
          caseSensitive: false,
        ).firstMatch(bodyLine);
        if (!removed &&
            mainMatch != null &&
            mainMatch.group(1)!.trim() == mainValue) {
          removed = true;
          continue;
        }
        keptBody.add(bodyLine);
      }
      if (!removed) {
        output.addAll(block);
      } else if (keptBody.any((line) => line.trim().isNotEmpty)) {
        output.add(block.first);
        output.addAll(keptBody);
      }
    }
    var updated = output
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .replaceFirst(RegExp(r'^\n+|\n+$'), '');
    if (updated.isNotEmpty) updated += '\n';
    return updated;
  }

  Future<void> _ensureManagedIniEntry(
    String section,
    String mainValue,
    void Function(String) log,
  ) async {
    final current = await _readMisterIni();
    final updated = _ensureManagedIniEntryText(current, section, mainValue);
    if (updated == current) return;
    final result = await connectionService.uploadText(
      text: updated,
      remotePath: '/media/fat/MiSTer.ini',
    );
    if (!result.success)
      throw Exception('Could not update MiSTer.ini: ${result.message}');
    log('Added [$section] main=$mainValue to MiSTer.ini.');
  }

  Future<void> _removeManagedIniEntry(
    String section,
    String mainValue,
    void Function(String) log,
  ) async {
    final current = await _readMisterIni();
    if (!_iniEntryPresentInText(current, section, mainValue)) return;
    final updated = _removeManagedIniEntryText(current, section, mainValue);
    final result = await connectionService.uploadText(
      text: updated,
      remotePath: '/media/fat/MiSTer.ini',
    );
    if (!result.success)
      throw Exception('Could not update MiSTer.ini: ${result.message}');
    log('Removed [$section] main=$mainValue from MiSTer.ini.');
  }

  Future<void> uploadDvdPlayerLibdvdcss(
    String localPath,
    void Function(String line) onLogLine,
  ) async {
    final database = DownloaderActions.dvdPlayer;
    final states = await _cheapDownloaderInstallationStates([database]);
    if (states[database.id]?.installed != true) {
      throw Exception('DVD-Player is not installed.');
    }
    final name = localPath.replaceAll('\\', '/').split('/').last;
    if (name != 'libdvdcss.so.2') {
      onLogLine(
        'Warning: selected file name is $name, expected libdvdcss.so.2',
      );
    }
    onLogLine('Uploading library to /media/fat/DVD/lib/libdvdcss.so.2');
    final result = await connectionService.uploadFile(
      localPath: localPath,
      remotePath: '/media/fat/DVD/lib/libdvdcss.so.2',
      createDirectories: true,
    );
    if (!result.success) throw Exception(result.message);
    onLogLine('Upload completed.');
  }

  Future<void> ensureUpdateAllBootstrap() {
    return _updateAllActions.ensureBootstrap();
  }

  Future<RaViewerConfig> loadRaViewerConfig() {
    return _raViewerActions.loadConfig();
  }

  Future<void> saveRaViewerConfig(RaViewerConfig config) {
    return _raViewerActions.saveConfig(config);
  }

  Future<RaCoresConfig> readRaCoresConfig() {
    return _desktopExtrasActions.readRaCoresConfig();
  }

  Future<void> writeRaCoresConfig(RaCoresConfig config) {
    return _desktopExtrasActions.writeRaCoresConfig(config);
  }

  Future<void> upload3sxAfs(
    String localPath,
    void Function(String line) onLogLine,
  ) {
    return _extrasActions.upload3sxAfs(localPath, onLogLine);
  }

  Future<void> uploadSonicManiaData(
    String localPath,
    void Function(String line) onLogLine,
  ) {
    return _desktopExtrasActions.uploadSonicManiaData(localPath, onLogLine);
  }

  Future<StreamedCommandResult> installWallpaperVariant(
    InstallCenterItem item,
    String? variant,
    void Function(String line) onLogLine,
  ) {
    if (item.id == 'ranny_snice_wallpapers' ||
        item.handler == 'ranny_snice_wallpapers') {
      if (variant == '169')
        return wallpapersService.installSource(
          WallpapersService.ranny169,
          onLogLine,
        );
      if (variant == '43')
        return wallpapersService.installSource(
          WallpapersService.ranny43,
          onLogLine,
        );
      return wallpapersService.installSource(
        WallpapersService.rannyAll,
        onLogLine,
      );
    }
    final source = wallpaperSourceForItem(item);
    if (source == null) return Future.value(_unsupportedResult());
    return wallpapersService.installSource(source, onLogLine);
  }

  StreamedCommandResult _successResult() {
    return const StreamedCommandResult(success: true, output: '', error: '');
  }

  StreamedCommandResult _unsupportedResult() {
    return const StreamedCommandResult(
      success: false,
      output: '',
      error: 'This Install Center action is not available on mobile yet.',
    );
  }
}

class _ScriptUpdateStatus {
  final String installedVersion;
  final String latestVersion;
  final bool updateAvailable;
  final String error;

  const _ScriptUpdateStatus({
    required this.installedVersion,
    required this.latestVersion,
    required this.updateAvailable,
    this.error = '',
  });
}

class _MegaVgmDriveRelease {
  final String version;
  final String fileName;
  final String rbfUrl;

  const _MegaVgmDriveRelease({
    required this.version,
    required this.fileName,
    required this.rbfUrl,
  });
}

const Map<String, dynamic> _fallbackCatalog = {
  'catalog_version': 'bundled-mobile',
  'updated': 'bundled',
  'categories': [
    {
      'id': 'scripts',
      'name': 'Scripts',
      'description':
          'Add extra functionality to your standard MiSTer FPGA setup through useful scripts and utilities.',
      'sort_order': 10,
    },
    {
      'id': 'cores',
      'name': 'Cores',
      'description':
          'Custom and alternative cores that add features, improve compatibility, or offer different behavior from the standard MiSTer cores.',
      'sort_order': 20,
    },
    {
      'id': 'extras',
      'name': 'Extras',
      'description':
          'MiSTer ARM ports, frontends, and additional tools that expand what your MiSTer setup can do.',
      'sort_order': 30,
    },
    {
      'id': 'wallpaper_packs',
      'name': 'Wallpaper Packs',
      'description':
          'MiSTer wallpaper packs for customizing the look of your MiSTer menu.',
      'sort_order': 50,
    },
  ],
  'items': [
    {
      'id': 'update_all',
      'category': 'scripts',
      'type': 'script',
      'handler': 'update_all',
      'name': 'update_all',
      'author': 'theypsilon',
      'description': 'update_all keeps your MiSTer FPGA setup up to date.',
    },
    {
      'id': 'zaparoo',
      'category': 'scripts',
      'type': 'script',
      'handler': 'zaparoo',
      'name': 'Zaparoo',
      'author': 'Zaparoo Project',
      'description':
          'Launch MiSTer content using NFC cards, tags, barcodes, or supported readers.',
    },
    {
      'id': 'paprium_megadrive',
      'category': 'cores',
      'type': 'core',
      'handler': 'paprium_megadrive',
      'name': 'Paprium MegaDrive',
      'author': 'Pezz82',
      'description':
          'Installs Pezz82’s customized MegaDrive core for running Paprium.',
    },
    {
      'id': 'megavgmdrive',
      'category': 'cores',
      'type': 'core',
      'handler': 'megavgmdrive',
      'name': 'MegaVGMDrive',
      'author': 'dai-VGM',
      'description':
          'Installs MegaVGMDrive, a MegaDrive/Genesis VGM playback core for MiSTer.',
    },
  ],
};
