import '../services/update_all_source_definitions.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../features/scripts/actions/retroaccount_actions.dart';
import '../services/connection_service.dart';
import '../services/update_all_sources_repository.dart';
import '../models/update_all_extra_source.dart';
import 'update_all_extra_sources_screen.dart';

class UpdateAllConfigScreen extends StatefulWidget {
  const UpdateAllConfigScreen({super.key});

  @override
  State<UpdateAllConfigScreen> createState() => _UpdateAllConfigScreenState();
}

class _UpdateAllConfigScreenState extends State<UpdateAllConfigScreen> {
  final ConnectionService _connectionService = ConnectionService.instance;
  late final RetroAccountActions _retroAccountActions;

  static const String _mainDownloaderPath = '/media/fat/downloader.ini';
  static const String _misterIniPath = '/media/fat/MiSTer.ini';
  static const String _fallbackMisterIniUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/mister-companion/main/assets/MiSTer_example.ini';
  static const String _arcadeDownloaderPath =
      '/media/fat/downloader_arcade_roms_db.ini';
  static const String _biosDownloaderPath = '/media/fat/downloader_bios_db.ini';
  static const String _manualsDbDownloaderPath =
      '/media/fat/downloader_ajgowans_manualsdb.ini';
  static const String _artworkDbDownloaderPath =
      '/media/fat/downloader_chipster6502_artworkdb.ini';
  static const String _customSourcesDownloaderPath =
      '/media/fat/downloader_custom_sources.ini';
  static const String _updateAllJsonPath =
      '/media/fat/Scripts/.config/update_all/update_all.json';
  static const String _arcadeOrganizerIniPath =
      '/media/fat/Scripts/update_arcade-organizer.ini';

  static const String _defaultUpdateAllJson =
      '{"migration_version": 6, "theme": "Blue Installer", "mirror": "", "countdown_time": 15, "log_viewer": true, "use_settings_screen_theme_in_log_viewer": true, "autoreboot": true, "download_beta_cores": false, "names_region": "JP", "names_char_code": "CHAR18", "names_sort_code": "Common", "introduced_arcade_names_txt": true, "pocket_firmware_update": false, "pocket_backup": false, "timeline_after_logs": true, "overscan": "medium", "monochrome_ui": false}';

  static const String _defaultDownloaderIni = '''
[distribution_mister]
db_url = https://raw.githubusercontent.com/MiSTer-devel/Distribution_MiSTer/main/db.json.zip

[jtcores]
db_url = https://raw.githubusercontent.com/jotego/jtcores_mister/main/jtbindb.json.zip

[Coin-OpCollection/Distribution-MiSTerFPGA]
db_url = https://raw.githubusercontent.com/Coin-OpCollection/Distribution-MiSTerFPGA/db/db.json.zip

[update_all_mister]
db_url = https://raw.githubusercontent.com/theypsilon/Update_All_MiSTer/db/update_all_db.json
''';

  bool _isLoading = true;
  bool _isSaving = false;
  bool _isRetroAccountBusy = false;

  bool _mainCoresEnabled = true;
  String _mainSource = 'MiSTer-devel (Stable Linux)';

  bool _jtcoresEnabled = true;
  bool _jtBetaCoresEnabled = false;

  bool _coinOpCollectionEnabled = false;
  bool _arcadeOffsetEnabled = false;
  bool _llapiEnabled = false;
  bool _unofficialDistributionEnabled = false;
  bool _ycBuildsEnabled = false;
  String _coinOpReleases = 'Auto';
  String _coinOpEffectiveRelease = 'Public';
  bool _altCoresEnabled = false;
  bool _dualRamEnabled = false;
  bool _misterFrontierEnabled = false;
  bool _retroAchievementCoresEnabled = false;
  bool _physicalDiscEnabled = false;
  bool _papriumMegaDriveEnabled = false;
  bool _mms2GbCoreEnabled = false;
  bool _megaVgmDriveEnabled = false;
  bool _dreamsterEnabled = false;
  bool _sonicManiaMisterEnabled = false;
  bool _misterDuke3dEnabled = false;
  bool _misterQuakeEnabled = false;
  bool _solarusMisterEnabled = false;
  bool _threeSArmEnabled = false;
  bool _malditaCastillaEnabled = false;
  bool _nbloodEnabled = false;
  bool _diabloEnabled = false,
      _shmupDeckEnabled = false,
      _cifsScriptsEnabled = false;
  String _misterFrontierSource = 'All Frontier Cores';

  bool _arcadeOrganizerEnabled = false;

  bool _mrExtEnabled = false;
  bool _samEnabled = false;
  bool _tty2OledEnabled = false;
  bool _i2c2OledEnabled = false;
  bool _retroSpyEnabled = false;
  bool _biosDbEnabled = false;
  bool _arcadeRomsDbEnabled = false;
  bool _uberyojiBootRomsEnabled = false;
  bool _gbaBordersEnabled = false;
  bool _anime0t4kuWallpapersEnabled = false;
  bool _pcnChallengeWallpapersEnabled = false;
  bool _anime0t4kuScriptsEnabled = false;
  bool _testSuite240pEnabled = false;
  bool _misterHifiEnabled = false;
  bool _misterFinEnabled = false;
  bool _degaussEnabled = false;
  bool _misterMonitorEnabled = false;
  bool _discToolsEnabled = false;
  bool _misterDvdEnabled = false;
  bool _zaparooEnabled = false;
  bool _zaparooFrontendEnabled = false;
  bool _rannySniceWallpapersEnabled = false;
  String _rannySniceMode = 'All Wallpapers';

  bool _manualsDbEnabled = false;
  List<String> _manualsDbSelected = [];
  bool _artworkDbEnabled = false;
  List<String> _artworkDbSelected = [];
  bool _screenshotDbEnabled = false, _titleScreenDbEnabled = false;
  List<String> _screenshotDbSelected = [], _titleScreenDbSelected = [];
  List<UpdateAllExtraSource> _extraSources = [];
  String _extraSourcesUnmanagedText = '';
  static const String _extraSourcesPreference = 'update_all_extra_sources';

  bool _retroAccountLoggedIn = false;
  String _retroAccountDeviceId = '';
  String _retroAccountUserCode = '';
  String _retroAccountUrl = '';
  String _retroAccountPendingDeviceCode = '';
  Timer? _retroAccountPollTimer;

  static const List<String> _mainSourceOptions = [
    'MiSTer-devel (Stable Linux)',
    'MiSTer-devel (Edge Linux)',
    'DB9 / SNAC8 forks with ENCC',
    'AitorGomez fork',
  ];

  static const List<String> _rannySniceModeOptions = [
    '16:9 Wallpapers',
    '4:3 Wallpapers',
    'All Wallpapers',
  ];

  static const _misterFrontierFilters = updateAllFrontierFilters;
  static const _manualsDbSources = updateAllManualSources;
  static const _artworkDbSources = updateAllBoxartSources;
  static const _screenshotDbSources = updateAllScreenshotSources;
  static const _titleScreenDbSources = updateAllTitleScreenSources;

  @override
  void initState() {
    super.initState();
    _retroAccountActions = RetroAccountActions(
      connectionService: _connectionService,
    );
    _loadConfig();
  }

  @override
  void dispose() {
    _retroAccountPollTimer?.cancel();
    super.dispose();
  }

  bool get _isBusy => _isLoading || _isSaving || _isRetroAccountBusy;

  String _shellSingleQuote(String value) {
    return value.replaceAll("'", "'\"'\"'");
  }

  Future<String> _readRemoteFile(String path) async {
    final escaped = _shellSingleQuote(path);
    final result = await _connectionService.runCommand(
      "if [ -f '$escaped' ]; then cat '$escaped'; fi",
    );
    if (!result.success) {
      return '';
    }
    return result.message;
  }

  Future<void> _writeRemoteFile(String path, String content) async {
    final escapedPath = _shellSingleQuote(path);

    final result = await _connectionService.runCommand(
      "mkdir -p \"\$(dirname '$escapedPath')\" && cat <<'__OAI_EOF__' > '$escapedPath'\n$content\n__OAI_EOF__",
    );

    if (!result.success) {
      throw Exception('Failed to write $path');
    }
  }

  Future<void> _removeRemoteFile(String path) async {
    final escaped = _shellSingleQuote(path);
    final result = await _connectionService.runCommand("rm -f '$escaped'");
    if (!result.success) {
      throw Exception('Failed to remove $path');
    }
  }

  Future<void> _ensureBootstrap() async {
    final mkdirResult = await _connectionService.runCommand(
      'mkdir -p /media/fat/Scripts /media/fat/Scripts/.config/update_all',
    );
    if (!mkdirResult.success) {
      throw Exception('Could not prepare update_all folders.');
    }

    final jsonQuoted = _shellSingleQuote(_defaultUpdateAllJson);
    final iniQuoted = _shellSingleQuote(_defaultDownloaderIni);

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

  bool _sectionEnabledInText(String text, String section) {
    final pattern = RegExp(
      r'^\[' + RegExp.escape(section) + r'\]\s*$',
      multiLine: true,
    );
    return pattern.hasMatch(text);
  }

  (List<UpdateAllExtraSource>, String) _parseCustomSourcesIni(String text) {
    final sources = <UpdateAllExtraSource>[];
    final unmanaged = <String>[];
    var current = <String>[];

    void finish() {
      if (current.isEmpty) return;
      final header = current.first.trim();
      final validHeader = header.startsWith('[') && header.endsWith(']');
      var databaseUrl = '';
      var description = '';
      if (validHeader) {
        for (final line in current.skip(1)) {
          final entry = _lineKeyValue(line);
          if (entry == null) continue;
          if (databaseUrl.isEmpty && entry.key == 'db_url') {
            databaseUrl = entry.value;
          } else if (description.isEmpty && entry.key == 'description') {
            description = entry.value;
          }
        }
      }
      if (validHeader && databaseUrl.isNotEmpty) {
        final databaseId = header;
        sources.add(
          UpdateAllExtraSource(
            displayName: description.isEmpty
                ? databaseId.substring(1, databaseId.length - 1)
                : description,
            databaseId: databaseId,
            databaseUrl: databaseUrl,
            iniBlock: current.join('\n').trimRight(),
            enabled: true,
          ),
        );
      } else {
        unmanaged.addAll(current);
      }
      current = <String>[];
    }

    for (final line in const LineSplitter().convert(text)) {
      final trimmed = line.trim();
      if (trimmed.startsWith('[') && trimmed.endsWith(']')) {
        finish();
      }
      current.add(line);
    }
    finish();
    return (sources, unmanaged.join('\n').trim());
  }

  String _customSourceBlock(UpdateAllExtraSource source) {
    final lines = source.iniBlock.trim().isEmpty
        ? <String>[]
        : const LineSplitter().convert(source.iniBlock).toList();
    if (lines.isEmpty) {
      return '${source.databaseId}\n'
          'db_url = ${source.databaseUrl}\n'
          'description = ${source.displayName}';
    }

    lines[0] = source.databaseId;
    var urlReplaced = false;
    var descriptionReplaced = false;
    for (var index = 1; index < lines.length; index++) {
      final entry = _lineKeyValue(lines[index]);
      if (entry == null) continue;
      final indent = lines[index].substring(
        0,
        lines[index].length - lines[index].trimLeft().length,
      );
      if (!urlReplaced && entry.key == 'db_url') {
        lines[index] = '${indent}db_url = ${source.databaseUrl}';
        urlReplaced = true;
      } else if (!descriptionReplaced && entry.key == 'description') {
        lines[index] = '${indent}description = ${source.displayName}';
        descriptionReplaced = true;
      }
    }
    if (!urlReplaced) lines.insert(1, 'db_url = ${source.databaseUrl}');
    if (!descriptionReplaced) {
      final urlIndex = lines.indexWhere(
        (line) => _lineKeyValue(line)?.key == 'db_url',
      );
      lines.insert(
        urlIndex < 0 ? 1 : urlIndex + 1,
        'description = ${source.displayName}',
      );
    }
    return lines.join('\n').trimRight();
  }

  String _sectionValueInText(String text, String section, String key) {
    final lines = LineSplitter.split(text).toList();
    var capturing = false;

    for (final line in lines) {
      final trimmed = line.trim();
      final isHeader = trimmed.startsWith('[') && trimmed.endsWith(']');

      if (isHeader) {
        final current = trimmed.substring(1, trimmed.length - 1);
        capturing = current == section;
        continue;
      }

      if (!capturing ||
          trimmed.isEmpty ||
          trimmed.startsWith('#') ||
          trimmed.startsWith(';')) {
        continue;
      }

      final equalsIndex = trimmed.indexOf('=');
      if (equalsIndex < 0) {
        continue;
      }

      final name = trimmed.substring(0, equalsIndex).trim();
      if (name != key) {
        continue;
      }

      return trimmed.substring(equalsIndex + 1).trim();
    }

    return '';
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

  List<String> _stripZaparooFrontendEntriesFromSectionBody(
    List<String> sectionBody,
  ) {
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

        final blockText = blockLines
            .join('\n')
            .replaceAll('\r\n', '\n')
            .replaceAll('\r', '\n');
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

  String _patchMisterIniTextForZaparooFrontend(String text) {
    final normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    if (lines.isNotEmpty && lines.last.isEmpty) {
      lines.removeLast();
    }

    final start = lines.indexWhere(
      (line) => line.trim().toLowerCase() == '[mister]',
    );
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
    final cleanedBody = _stripZaparooFrontendEntriesFromSectionBody(
      sectionBody,
    );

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

    final start = lines.indexWhere(
      (line) => line.trim().toLowerCase() == '[mister]',
    );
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
    final cleanedBody = _stripZaparooFrontendEntriesFromSectionBody(
      sectionBody,
    );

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

  Future<void> _ensureMisterIniExists() async {
    final current = await _readRemoteFile(_misterIniPath);
    if (current.trim().isNotEmpty) return;

    try {
      final response = await http.get(Uri.parse(_fallbackMisterIniUrl));
      if (response.statusCode == 200 && response.body.trim().isNotEmpty) {
        await _writeRemoteFile(_misterIniPath, response.body);
      }
    } catch (_) {
      await _writeRemoteFile(_misterIniPath, '[MiSTer]\n');
    }
  }

  Future<void> _saveZaparooFrontendEnabledState() async {
    if (_zaparooFrontendEnabled) {
      await _ensureMisterIniExists();
      final current = await _readRemoteFile(_misterIniPath);
      final patched = _patchMisterIniTextForZaparooFrontend(current);
      await _writeRemoteFile(_misterIniPath, patched);
      return;
    }

    final current = await _readRemoteFile(_misterIniPath);
    if (current.trim().isEmpty) return;

    final updated = _removeZaparooFrontendEntriesFromMisterIniText(current);
    await _writeRemoteFile(_misterIniPath, updated);
  }

  List<String> _parseManualsDbSelected(String text) {
    final selected = <String>[];

    for (final source in _manualsDbSources) {
      final section = 'ajgowans/manualsdb-${source.key}';
      if (_sectionEnabledInText(text, section)) {
        selected.add(source.key);
      }
    }

    return selected;
  }

  String _buildManualsDbIni(List<String> selectedIds) {
    final validIds = _manualsDbSources.map((source) => source.key).toSet();
    final ids = selectedIds
        .where((id) => validIds.contains(id))
        .toSet()
        .toList();

    if (ids.isEmpty) {
      return '';
    }

    final lines = <String>[];
    for (final source in _manualsDbSources) {
      if (!ids.contains(source.key)) {
        continue;
      }

      if (lines.isNotEmpty) {
        lines.add('');
      }

      lines.add('[ajgowans/manualsdb-${source.key}]');
      lines.add(
        'db_url = https://raw.githubusercontent.com/ajgowans/manualsdb-${source.key}/db/db.json.zip',
      );
    }

    return '${lines.join('\n')}\n';
  }

  List<String> _parseArtworkDbSelected(String text) {
    return _artworkDbSources
        .where((source) => _sectionEnabledInText(text, source.id))
        .map((source) => source.id)
        .toList();
  }

  List<String> _removeSectionFromLines(List<String> lines, String section) {
    final out = <String>[];
    var skipping = false;

    for (final line in lines) {
      final trimmed = line.trim();
      final isHeader = trimmed.startsWith('[') && trimmed.endsWith(']');

      if (isHeader) {
        final current = trimmed.substring(1, trimmed.length - 1);
        skipping = current == section;
      }

      if (!skipping) {
        out.add(line);
      }
    }

    return out;
  }

  List<String> _upsertSectionLines(
    List<String> lines,
    String section,
    List<String> newSectionLines,
  ) {
    final cleaned = _removeSectionFromLines(lines, section);

    while (cleaned.isNotEmpty && cleaned.first.trim().isEmpty) {
      cleaned.removeAt(0);
    }
    while (cleaned.isNotEmpty && cleaned.last.trim().isEmpty) {
      cleaned.removeLast();
    }

    if (newSectionLines.isNotEmpty) {
      if (cleaned.isNotEmpty) {
        cleaned.add('');
      }
      cleaned.addAll(newSectionLines);
    }

    return cleaned;
  }

  String _normalizeIniText(String text) {
    final lines = LineSplitter.split(text).toList();

    while (lines.isNotEmpty && lines.first.trim().isEmpty) {
      lines.removeAt(0);
    }
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }

    final out = <String>[];
    var previousBlank = false;

    for (final line in lines) {
      final blank = line.trim().isEmpty;
      if (blank && previousBlank) continue;
      out.add(line);
      previousBlank = blank;
    }

    return out.isEmpty ? '' : '${out.join('\n')}\n';
  }

  List<String> _sectionLines(String section, List<String> contentLines) {
    return ['[$section]', ...contentLines];
  }

  Future<void> _loadRetroAccountStatus() async {
    final status = await _retroAccountActions.getStatus();
    if (!mounted) return;

    setState(() {
      _retroAccountLoggedIn = status.loggedIn;
      _retroAccountDeviceId = status.deviceId;
      if (!_retroAccountLoggedIn) {
        _retroAccountUserCode = '';
        _retroAccountUrl = '';
      }
    });
  }

  Future<bool> _ensureRetroAccountConnection() async {
    if (_connectionService.isConnected) {
      return true;
    }

    final reconnectResult = await _connectionService.reconnectLastConnection();
    return reconnectResult.success && _connectionService.isConnected;
  }

  Future<void> _openRetroAccountUrl() async {
    if (_retroAccountUrl.isEmpty) {
      return;
    }

    final uri = Uri.tryParse(_retroAccountUrl);
    if (uri == null) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid RetroAccount link.')),
      );
      return;
    }

    final launched = await launchUrl(uri, mode: LaunchMode.externalApplication);

    if (!launched && mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Could not open browser.')));
    }
  }

  Future<void> _loadConfig() async {
    setState(() {
      _isLoading = true;
    });

    try {
      await _ensureBootstrap();

      final mainText = await _readRemoteFile(_mainDownloaderPath);
      final arcadeText = await _readRemoteFile(_arcadeDownloaderPath);
      final biosText = await _readRemoteFile(_biosDownloaderPath);
      final manualsDbText = await _readRemoteFile(_manualsDbDownloaderPath);
      final artworkDbText = await _readRemoteFile(_artworkDbDownloaderPath);
      final customSourcesText = await _readRemoteFile(
        _customSourcesDownloaderPath,
      );
      final arcadeOrganizerText = await _readRemoteFile(
        _arcadeOrganizerIniPath,
      );
      final misterIniText = await _readRemoteFile(_misterIniPath);
      final jsonText = await _readRemoteFile(_updateAllJsonPath);

      final mergedIni = [
        mainText,
        arcadeText,
        biosText,
        manualsDbText,
        artworkDbText,
      ].where((part) => part.trim().isNotEmpty).join('\n');

      Map<String, dynamic> jsonData = {};
      if (jsonText.trim().isNotEmpty) {
        try {
          jsonData = json.decode(jsonText) as Map<String, dynamic>;
        } catch (_) {
          jsonData = {};
        }
      }

      final retroStatus = await _retroAccountActions.getStatus();
      final preferences = await SharedPreferences.getInstance();
      final storedExtraSources = preferences.getString(_extraSourcesPreference);
      final extraSources = <UpdateAllExtraSource>[];
      final extraSourcesById = <String, UpdateAllExtraSource>{};
      if (storedExtraSources != null) {
        try {
          final decoded = json.decode(storedExtraSources);
          if (decoded is List) {
            for (final value in decoded.whereType<Map>()) {
              final source = UpdateAllExtraSource.fromJson(
                Map<String, dynamic>.from(value),
              );
              if (source.databaseId.isEmpty || source.databaseUrl.isEmpty)
                continue;
              final disabled = source.copyWith(enabled: false);
              extraSources.add(disabled);
              extraSourcesById[source.databaseId.toLowerCase()] = disabled;
            }
          }
        } catch (_) {}
      }
      final parsedCustomSources = _parseCustomSourcesIni(customSourcesText);
      for (final active in parsedCustomSources.$1) {
        final key = active.databaseId.toLowerCase();
        final stored = extraSourcesById[key];
        if (stored == null) {
          extraSources.add(active);
          extraSourcesById[key] = active;
        } else {
          final merged = stored.copyWith(
            iniBlock: active.iniBlock,
            enabled: true,
          );
          final index = extraSources.indexOf(stored);
          extraSources[index] = merged;
          extraSourcesById[key] = merged;
        }
      }

      if (!mounted) return;

      setState(() {
        _extraSources = extraSources;
        _extraSourcesUnmanagedText = parsedCustomSources.$2;
        _mainCoresEnabled = _sectionEnabledInText(
          mergedIni,
          'distribution_mister',
        );
        _mainSource = updateAllMainSourceLabel(
          _sectionValueInText(mergedIni, 'distribution_mister', 'db_url'),
        );

        _jtcoresEnabled = _sectionEnabledInText(mergedIni, 'jtcores');
        _jtBetaCoresEnabled = jsonData['download_beta_cores'] == true;

        _coinOpCollectionEnabled = _sectionEnabledInText(
          mergedIni,
          'Coin-OpCollection/Distribution-MiSTerFPGA',
        );
        _arcadeOffsetEnabled = _sectionEnabledInText(
          mergedIni,
          'arcade_offset_folder',
        );
        _llapiEnabled = _sectionEnabledInText(mergedIni, 'llapi_folder');
        _unofficialDistributionEnabled = _sectionEnabledInText(
          mergedIni,
          'theypsilon_unofficial_distribution',
        );
        _ycBuildsEnabled = _sectionEnabledInText(
          mergedIni,
          'MikeS11/YC_Builds-MiSTer',
        );

        _altCoresEnabled = _sectionEnabledInText(
          mergedIni,
          'ajgowans/alt-cores',
        );
        _dualRamEnabled = _sectionEnabledInText(
          mergedIni,
          'TheJesusFish/Dual-Ram-Console-Cores',
        );
        _misterFrontierEnabled = _sectionEnabledInText(
          mergedIni,
          'MiSTerOrganize/MiSTer_Frontier',
        );
        _retroAchievementCoresEnabled = _sectionEnabledInText(
          mergedIni,
          'theypsilon/RetroAchievementsDB_MiSTer',
        );
        _physicalDiscEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/physical-disc',
        );
        _papriumMegaDriveEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/paprium',
        );
        _mms2GbCoreEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/mms2-gb',
        );
        _megaVgmDriveEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/megavgmdrive',
        );
        _dreamsterEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/dreamster',
        );
        _sonicManiaMisterEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/sonic-mania',
        );
        _misterDuke3dEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/duke3d',
        );
        _misterQuakeEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/mister-quake',
        );
        _solarusMisterEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/solarus',
        );
        _threeSArmEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/3s-arm',
        );
        _malditaCastillaEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/maldita-castilla',
        );
        _diabloEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/diablo',
        );
        _shmupDeckEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/shmup-deck',
        );
        _cifsScriptsEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/cifs-scripts',
        );
        _coinOpEffectiveRelease = updateAllCoinOpEffectiveRelease(
          _sectionValueInText(
            mergedIni,
            'Coin-OpCollection/Distribution-MiSTerFPGA',
            'filter',
          ),
        );
        _coinOpReleases = jsonData['coin_op_collection_releases_auto'] != false
            ? 'Auto'
            : _coinOpEffectiveRelease;
        _nbloodEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/nblood',
        );
        _misterFrontierSource = 'All Frontier Cores';
        if (_misterFrontierEnabled) {
          final filter = _sectionValueInText(
            mergedIni,
            'MiSTerOrganize/MiSTer_Frontier',
            'filter',
          );
          _misterFrontierSource = _misterFrontierFilters.entries
              .firstWhere(
                (entry) => entry.value == filter,
                orElse: () => const MapEntry('All Frontier Cores', ''),
              )
              .key;
        }

        _arcadeOrganizerEnabled =
            arcadeOrganizerText.contains('ARCADE_ORGANIZER=true') ||
            jsonData['introduced_arcade_names_txt'] == true;

        _mrExtEnabled = _sectionEnabledInText(mergedIni, 'mrext/all');
        _samEnabled = _sectionEnabledInText(mergedIni, 'MiSTer_SAM_files');
        _tty2OledEnabled = _sectionEnabledInText(mergedIni, 'tty2oled_files');
        _i2c2OledEnabled = _sectionEnabledInText(mergedIni, 'i2c2oled_files');
        _retroSpyEnabled = _sectionEnabledInText(
          mergedIni,
          'retrospy/retrospy-MiSTer',
        );
        _testSuite240pEnabled = _sectionEnabledInText(
          mergedIni,
          'ajgowans/240p',
        );
        _misterHifiEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/mister-hifi',
        );
        _misterFinEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/misterfin',
        );
        _degaussEnabled = _sectionEnabledInText(mergedIni, 'degauss');
        _misterMonitorEnabled = _sectionEnabledInText(
          mergedIni,
          'chipster6502/MiSTer_monitor_DB',
        );
        _discToolsEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/disc-tools',
        );
        _misterDvdEnabled = _sectionEnabledInText(
          mergedIni,
          'MultiDatabases/mister-dvd',
        );

        _biosDbEnabled = _sectionEnabledInText(mergedIni, 'bios_db');
        _arcadeRomsDbEnabled = _sectionEnabledInText(
          mergedIni,
          'arcade_roms_db',
        );
        _uberyojiBootRomsEnabled = _sectionEnabledInText(
          mergedIni,
          'uberyoji_mister_boot_roms_mgl',
        );
        _gbaBordersEnabled = _sectionEnabledInText(
          mergedIni,
          'Dinierto/MiSTer-GBA-Borders',
        );
        _anime0t4kuWallpapersEnabled = _sectionEnabledInText(
          mergedIni,
          'anime0t4ku_wallpapers',
        );
        _pcnChallengeWallpapersEnabled = _sectionEnabledInText(
          mergedIni,
          'pcn_challenge_wallpapers',
        );
        _anime0t4kuScriptsEnabled = _sectionEnabledInText(
          mergedIni,
          'anime0t4ku_mister_scripts',
        );
        _zaparooEnabled = _sectionEnabledInText(
          mergedIni,
          'ZaparooProject/Zaparoo_MiSTer',
        );
        _zaparooFrontendEnabled = _misterIniTextHasZaparooFrontendEntry(
          misterIniText,
        );
        _rannySniceWallpapersEnabled = _sectionEnabledInText(
          mergedIni,
          'Ranny-Snice/Ranny-Snice-Wallpapers',
        );

        _rannySniceMode = 'All Wallpapers';
        if (mergedIni.contains('filter = ar16-9')) {
          _rannySniceMode = '16:9 Wallpapers';
        } else if (mergedIni.contains('filter = ar4-3')) {
          _rannySniceMode = '4:3 Wallpapers';
        }

        _manualsDbSelected = _parseManualsDbSelected(manualsDbText);
        _manualsDbEnabled = _manualsDbSelected.isNotEmpty;
        _artworkDbSelected = _parseArtworkDbSelected(artworkDbText);
        _artworkDbEnabled = _artworkDbSelected.isNotEmpty;
        _screenshotDbSelected = _screenshotDbSources
            .where((s) => _sectionEnabledInText(artworkDbText, s.id))
            .map((s) => s.id)
            .toList();
        _screenshotDbEnabled = _screenshotDbSelected.isNotEmpty;
        _titleScreenDbSelected = _titleScreenDbSources
            .where((s) => _sectionEnabledInText(artworkDbText, s.id))
            .map((s) => s.id)
            .toList();
        _titleScreenDbEnabled = _titleScreenDbSelected.isNotEmpty;

        _retroAccountLoggedIn = retroStatus.loggedIn;
        _retroAccountDeviceId = retroStatus.deviceId;
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to load update_all config: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  String _mainSourceDbUrl() => updateAllMainSources[_mainSource]!;

  Future<void> _startRetroAccountLogin() async {
    if (_isBusy) return;

    setState(() {
      _isRetroAccountBusy = true;
      _retroAccountUserCode = '';
      _retroAccountUrl = '';
      _retroAccountPendingDeviceCode = '';
    });

    try {
      final result = await _retroAccountActions.startLogin();

      if (!mounted) return;

      setState(() {
        _retroAccountUserCode = result.userCode;
        _retroAccountUrl = result.url;
        _retroAccountPendingDeviceCode = result.deviceCode;
        _isRetroAccountBusy = false;
      });

      _startRetroAccountPolling();
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isRetroAccountBusy = false;
      });

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('RetroAccount login failed: $e')));
    }
  }

  void _startRetroAccountPolling() {
    _retroAccountPollTimer?.cancel();

    if (_retroAccountPendingDeviceCode.isEmpty) {
      return;
    }

    _retroAccountPollTimer = Timer.periodic(const Duration(seconds: 5), (
      timer,
    ) async {
      if (!mounted) {
        timer.cancel();
        return;
      }

      if (_isRetroAccountBusy) {
        return;
      }

      setState(() {
        _isRetroAccountBusy = true;
      });

      try {
        final connected = await _ensureRetroAccountConnection();

        if (!mounted) {
          timer.cancel();
          return;
        }

        if (!connected) {
          setState(() {
            _isRetroAccountBusy = false;
          });
          return;
        }

        final result = await _retroAccountActions.pollLogin(
          _retroAccountPendingDeviceCode,
        );

        if (!mounted) {
          timer.cancel();
          return;
        }

        if (result.isPending) {
          setState(() {
            _isRetroAccountBusy = false;
          });
          return;
        }

        if (result.isLoggedIn) {
          timer.cancel();

          setState(() {
            _retroAccountLoggedIn = true;
            _retroAccountDeviceId = result.deviceId;
            _retroAccountPendingDeviceCode = '';
            _retroAccountUserCode = '';
            _retroAccountUrl = '';
            _isRetroAccountBusy = false;
          });

          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('RetroAccount linked successfully.')),
          );
          return;
        }

        setState(() {
          _isRetroAccountBusy = false;
        });
      } catch (e) {
        if (!mounted) {
          timer.cancel();
          return;
        }

        final message = e.toString().toLowerCase();
        final looksTemporary =
            message.contains('not connected') ||
            message.contains('no active connection') ||
            message.contains('transport is closed') ||
            message.contains('connection closed') ||
            message.contains('connection reset') ||
            message.contains('broken pipe') ||
            message.contains('socket') ||
            message.contains('sshstateerror');

        if (looksTemporary) {
          setState(() {
            _isRetroAccountBusy = false;
          });
          return;
        }

        timer.cancel();

        setState(() {
          _retroAccountPendingDeviceCode = '';
          _isRetroAccountBusy = false;
        });

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('RetroAccount polling failed: $e')),
        );
      }
    });
  }

  Future<void> _refreshRetroAccountStatus() async {
    if (_isBusy) return;

    setState(() {
      _isRetroAccountBusy = true;
    });

    try {
      await _loadRetroAccountStatus();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to refresh RetroAccount: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isRetroAccountBusy = false;
        });
      }
    }
  }

  Future<void> _saveConfig() async {
    setState(() {
      _isSaving = true;
    });

    try {
      await _ensureBootstrap();

      final mainText = await _readRemoteFile(_mainDownloaderPath);
      final arcadeText = await _readRemoteFile(_arcadeDownloaderPath);
      final biosText = await _readRemoteFile(_biosDownloaderPath);
      final jsonText = await _readRemoteFile(_updateAllJsonPath);

      Map<String, dynamic> jsonData = {};
      if (jsonText.trim().isNotEmpty) {
        try {
          jsonData = json.decode(jsonText) as Map<String, dynamic>;
        } catch (_) {
          jsonData = {};
        }
      }

      jsonData['coin_op_collection_releases_auto'] = _coinOpReleases == 'Auto';
      jsonData['download_beta_cores'] = _jtBetaCoresEnabled;
      jsonData['introduced_arcade_names_txt'] = _arcadeOrganizerEnabled;

      var mainLines = LineSplitter.split(mainText).toList();
      var arcadeLines = LineSplitter.split(arcadeText).toList();
      var biosLines = LineSplitter.split(biosText).toList();

      void setMainSection(
        String section,
        bool enabled,
        List<String> contentLines,
      ) {
        mainLines = _removeSectionFromLines(mainLines, section);
        if (enabled) {
          mainLines = _upsertSectionLines(
            mainLines,
            section,
            _sectionLines(section, contentLines),
          );
        }
      }

      void setArcadeSection(
        String section,
        bool enabled,
        List<String> contentLines,
      ) {
        arcadeLines = _removeSectionFromLines(arcadeLines, section);
        if (enabled) {
          arcadeLines = _upsertSectionLines(
            arcadeLines,
            section,
            _sectionLines(section, contentLines),
          );
        }
      }

      void setBiosSection(
        String section,
        bool enabled,
        List<String> contentLines,
      ) {
        biosLines = _removeSectionFromLines(biosLines, section);
        if (enabled) {
          biosLines = _upsertSectionLines(
            biosLines,
            section,
            _sectionLines(section, contentLines),
          );
        }
      }

      setMainSection('distribution_mister', _mainCoresEnabled, [
        'db_url = ${_mainSourceDbUrl()}',
      ]);
      setMainSection('jtcores', _jtcoresEnabled, [
        'db_url = https://raw.githubusercontent.com/jotego/jtcores_mister/main/jtbindb.json.zip',
        'filter = [MiSTer]',
      ]);
      setMainSection(
        'Coin-OpCollection/Distribution-MiSTerFPGA',
        _coinOpCollectionEnabled,
        [
          'db_url = https://raw.githubusercontent.com/Coin-OpCollection/Distribution-MiSTerFPGA/db/db.json.zip',
          if (updateAllCoinOpFilter(
            _coinOpReleases,
            _coinOpEffectiveRelease,
          ).isNotEmpty)
            'filter = ${updateAllCoinOpFilter(_coinOpReleases, _coinOpEffectiveRelease)}',
        ],
      );
      setMainSection('arcade_offset_folder', _arcadeOffsetEnabled, [
        'db_url = https://raw.githubusercontent.com/Toryalai1/Arcade_Offset/db/arcadeoffsetdb.json.zip',
      ]);
      setMainSection('llapi_folder', _llapiEnabled, [
        'db_url = https://raw.githubusercontent.com/MiSTer-LLAPI/LLAPI_folder_MiSTer/main/llapidb.json.zip',
      ]);
      setMainSection(
        'theypsilon_unofficial_distribution',
        _unofficialDistributionEnabled,
        [
          'db_url = https://raw.githubusercontent.com/theypsilon/Distribution_Unofficial_MiSTer/main/unofficialdb.json.zip',
        ],
      );
      setMainSection('MikeS11/YC_Builds-MiSTer', _ycBuildsEnabled, [
        'db_url = https://raw.githubusercontent.com/MikeS11/YC_Builds-MiSTer/db/db.json.zip',
      ]);
      mainLines = _removeSectionFromLines(mainLines, 'agg23_db');
      setMainSection('ajgowans/alt-cores', _altCoresEnabled, [
        'db_url = https://raw.githubusercontent.com/ajgowans/alt-cores/db/db.json.zip',
      ]);
      setMainSection('TheJesusFish/Dual-Ram-Console-Cores', _dualRamEnabled, [
        'db_url = https://raw.githubusercontent.com/TheJesusFish/Dual-Ram-Console-Cores/db/db.json.zip',
      ]);
      setMainSection('MultiDatabases/physical-disc', _physicalDiscEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/physical-disc/db.json',
      ]);
      setMainSection('MultiDatabases/paprium', _papriumMegaDriveEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/paprium/db.json',
      ]);
      setMainSection('MultiDatabases/mms2-gb', _mms2GbCoreEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/mms2-gb/db.json',
      ]);
      setMainSection('MultiDatabases/megavgmdrive', _megaVgmDriveEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/megavgmdrive/db.json',
      ]);
      setMainSection('MultiDatabases/dreamster', _dreamsterEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/dreamster/db.json',
      ]);
      setMainSection('MultiDatabases/sonic-mania', _sonicManiaMisterEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/sonic-mania/db.json',
      ]);
      setMainSection('MultiDatabases/duke3d', _misterDuke3dEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/duke3d/db.json',
      ]);
      setMainSection('MultiDatabases/mister-quake', _misterQuakeEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/mister-quake/db.json',
      ]);
      setMainSection('MultiDatabases/solarus', _solarusMisterEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/solarus/db.json',
      ]);
      setMainSection('MultiDatabases/3s-arm', _threeSArmEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/3s-arm/db.json',
      ]);
      setMainSection('MultiDatabases/maldita-castilla', _malditaCastillaEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/maldita-castilla/db.json',
      ]);
      for (final entry in [
        ('MultiDatabases/diablo', _diabloEnabled),
        ('MultiDatabases/shmup-deck', _shmupDeckEnabled),
        ('MultiDatabases/cifs-scripts', _cifsScriptsEnabled),
      ]) {
        setMainSection(entry.$1, entry.$2, [
          'db_url = ${updateAllAdditionalDatabases[entry.$1]}',
        ]);
      }
      setMainSection('MultiDatabases/nblood', _nbloodEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/nblood/db.json',
      ]);
      setMainSection('MiSTerOrganize/MiSTer_Frontier', _misterFrontierEnabled, [
        'db_url = https://raw.githubusercontent.com/MiSTerOrganize/MiSTer_Frontier/db/db.json.zip',
        if ((_misterFrontierFilters[_misterFrontierSource] ?? '').isNotEmpty)
          'filter = ${_misterFrontierFilters[_misterFrontierSource]}',
      ]);
      setMainSection(
        'theypsilon/RetroAchievementsDB_MiSTer',
        _retroAchievementCoresEnabled,
        [
          'db_url = https://raw.githubusercontent.com/theypsilon/RetroAchievementsDB_MiSTer/db/db.json.zip',
        ],
      );

      setMainSection('mrext/all', _mrExtEnabled, [
        'db_url = https://raw.githubusercontent.com/wizzomafizzo/mrext/main/releases/all.json',
      ]);
      setMainSection('MiSTer_SAM_files', _samEnabled, [
        'db_url = https://raw.githubusercontent.com/mrchrisster/MiSTer_SAM/db/db.json.zip',
      ]);
      setMainSection('tty2oled_files', _tty2OledEnabled, [
        'db_url = https://raw.githubusercontent.com/venice1200/MiSTer_tty2oled/main/tty2oleddb.json',
      ]);
      setMainSection('i2c2oled_files', _i2c2OledEnabled, [
        'db_url = https://raw.githubusercontent.com/venice1200/MiSTer_i2c2oled/main/i2c2oleddb.json',
      ]);
      setMainSection('retrospy/retrospy-MiSTer', _retroSpyEnabled, [
        'db_url = https://raw.githubusercontent.com/retrospy/retrospy-MiSTer/db/db.json.zip',
      ]);
      setMainSection('uberyoji_mister_boot_roms_mgl', _uberyojiBootRomsEnabled, [
        'db_url = https://raw.githubusercontent.com/uberyoji/mister-boot-roms/main/db/uberyoji_mister_boot_roms_mgl.json',
      ]);
      setMainSection('Dinierto/MiSTer-GBA-Borders', _gbaBordersEnabled, [
        'db_url = https://raw.githubusercontent.com/Dinierto/MiSTer-GBA-Borders/db/db.json.zip',
      ]);
      setMainSection('anime0t4ku_wallpapers', _anime0t4kuWallpapersEnabled, [
        'db_url = https://raw.githubusercontent.com/Anime0t4ku/MiSTerWallpapers/db/db/0t4kuwallpapers.json.zip',
      ]);
      setMainSection('pcn_challenge_wallpapers', _pcnChallengeWallpapersEnabled, [
        'db_url = https://raw.githubusercontent.com/Anime0t4ku/MiSTerWallpapers/db/db/pcnchallenge.json.zip',
      ]);
      setMainSection('anime0t4ku_mister_scripts', _anime0t4kuScriptsEnabled, [
        'db_url = https://raw.githubusercontent.com/Anime0t4ku/0t4ku-mister-scripts/db/db/scripts.json.zip',
      ]);
      setMainSection('ZaparooProject/Zaparoo_MiSTer', _zaparooEnabled, [
        'db_url = https://raw.githubusercontent.com/ZaparooProject/Zaparoo_MiSTer/db/db.json.zip',
      ]);
      setMainSection('ajgowans/240p', _testSuite240pEnabled, [
        'db_url = https://raw.githubusercontent.com/ajgowans/240p/db/db.json.zip',
      ]);
      setMainSection('MultiDatabases/mister-hifi', _misterHifiEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/mister-hifi/db.json',
      ]);
      setMainSection('MultiDatabases/misterfin', _misterFinEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/misterfin/db.json.zip',
      ]);
      setMainSection('degauss', _degaussEnabled, [
        'db_url = https://github.com/giancarloerra/Degauss/releases/latest/download/degauss.json.zip',
      ]);
      setMainSection('chipster6502/MiSTer_monitor_DB', _misterMonitorEnabled, [
        'db_url = https://raw.githubusercontent.com/chipster6502/MiSTer_monitor_DB/db/db.json.zip',
      ]);
      setMainSection('MultiDatabases/disc-tools', _discToolsEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/disc-tools/db.json',
      ]);
      setMainSection('MultiDatabases/mister-dvd', _misterDvdEnabled, [
        'db_url = https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/mister-dvd/db.json',
      ]);
      setMainSection(
        'Ranny-Snice/Ranny-Snice-Wallpapers',
        _rannySniceWallpapersEnabled,
        _rannySniceMode == '16:9 Wallpapers'
            ? [
                'db_url = https://raw.githubusercontent.com/Ranny-Snice/Ranny-Snice-Wallpapers/db/db.json.zip',
                'filter = ar16-9',
              ]
            : _rannySniceMode == '4:3 Wallpapers'
            ? [
                'db_url = https://raw.githubusercontent.com/Ranny-Snice/Ranny-Snice-Wallpapers/db/db.json.zip',
                'filter = ar4-3',
              ]
            : [
                'db_url = https://raw.githubusercontent.com/Ranny-Snice/Ranny-Snice-Wallpapers/db/db.json.zip',
                'filter = all',
              ],
      );

      setArcadeSection('arcade_roms_db', _arcadeRomsDbEnabled, [
        'db_url = https://raw.githubusercontent.com/zakk4223/ArcadeROMsDB_MiSTer/db/arcade_roms_db.json.zip',
      ]);
      setBiosSection('bios_db', _biosDbEnabled, [
        'db_url = https://raw.githubusercontent.com/ajgowans/BiosDB_MiSTer/db/bios_db.json.zip',
      ]);

      final normalizedMain = _normalizeIniText(mainLines.join('\n'));
      final normalizedArcade = _normalizeIniText(arcadeLines.join('\n'));
      final normalizedBios = _normalizeIniText(biosLines.join('\n'));
      final normalizedManualsDb = _manualsDbEnabled
          ? _buildManualsDbIni(
              _manualsDbSelected.isEmpty
                  ? _manualsDbSources.map((source) => source.key).toList()
                  : _manualsDbSelected,
            )
          : '';
      final normalizedArtworkDb = buildUpdateAllArtworkIni([
        if (_artworkDbEnabled)
          ...(_artworkDbSelected.isEmpty
              ? _artworkDbSources.map((s) => s.id)
              : _artworkDbSelected),
        if (_screenshotDbEnabled)
          ...(_screenshotDbSelected.isEmpty
              ? _screenshotDbSources.map((s) => s.id)
              : _screenshotDbSelected),
        if (_titleScreenDbEnabled)
          ...(_titleScreenDbSelected.isEmpty
              ? _titleScreenDbSources.map((s) => s.id)
              : _titleScreenDbSelected),
      ]);

      await _writeRemoteFile(_mainDownloaderPath, normalizedMain);
      // Source definitions are persisted immediately from the Extra Sources
      // manager. Reload the repository here so Save Configuration only applies
      // the latest selections to this MiSTer instead of overwriting cloud/local
      // source state with a stale screen snapshot.
      _extraSources = await UpdateAllSourcesRepository().load();
      final customSourceParts = <String>[
        if (_extraSourcesUnmanagedText.trim().isNotEmpty)
          _extraSourcesUnmanagedText.trim(),
        ..._extraSources
            .where((source) => source.enabled)
            .map(_customSourceBlock),
      ];
      final customSourcesIni = customSourceParts.join('\n\n').trim();
      if (customSourcesIni.isEmpty) {
        await _removeRemoteFile(_customSourcesDownloaderPath);
      } else {
        await _writeRemoteFile(
          _customSourcesDownloaderPath,
          '$customSourcesIni\n',
        );
      }
      await _writeRemoteFile(_arcadeDownloaderPath, normalizedArcade);
      await _writeRemoteFile(_biosDownloaderPath, normalizedBios);
      if (normalizedManualsDb.isNotEmpty) {
        await _writeRemoteFile(_manualsDbDownloaderPath, normalizedManualsDb);
      } else {
        await _removeRemoteFile(_manualsDbDownloaderPath);
      }
      if (normalizedArtworkDb.isNotEmpty) {
        await _writeRemoteFile(_artworkDbDownloaderPath, normalizedArtworkDb);
      } else {
        await _removeRemoteFile(_artworkDbDownloaderPath);
      }
      await _writeRemoteFile(
        _updateAllJsonPath,
        const JsonEncoder.withIndent('  ').convert(jsonData),
      );

      if (_arcadeOrganizerEnabled) {
        await _writeRemoteFile(
          _arcadeOrganizerIniPath,
          'ARCADE_ORGANIZER=true\nSKIPALTS=false\n',
        );
      } else {
        await _removeRemoteFile(_arcadeOrganizerIniPath);
      }

      await _saveZaparooFrontendEnabledState();

      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('update_all configuration saved.')),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed to save update_all config: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
        });
      }
    }
  }

  String _artworkDbSubtitle() {
    if (!_artworkDbEnabled) return 'Disabled';
    final count = _artworkDbSelected.isEmpty
        ? _artworkDbSources.length
        : _artworkDbSelected.length;
    return '$count of ${_artworkDbSources.length} selected';
  }

  Future<void> _configureArtworkDb() async {
    final selected = _artworkDbSelected.toSet();

    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text("Game Boxart DBs"),
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        TextButton(
                          onPressed: () {
                            setDialogState(() {
                              selected
                                ..clear()
                                ..addAll(
                                  _artworkDbSources.map((source) => source.id),
                                );
                            });
                          },
                          child: const Text('Select All'),
                        ),
                        TextButton(
                          onPressed: () => setDialogState(selected.clear),
                          child: const Text('Clear'),
                        ),
                      ],
                    ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _artworkDbSources.length,
                        itemBuilder: (context, index) {
                          final source = _artworkDbSources[index];
                          return CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: selected.contains(source.id),
                            title: Text(source.label),
                            onChanged: (value) {
                              setDialogState(() {
                                if (value == true) {
                                  selected.add(source.id);
                                } else {
                                  selected.remove(source.id);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(selected.toList()),
                  child: const Text('OK'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result == null || !mounted) return;
    setState(() {
      _artworkDbSelected = result;
      _artworkDbEnabled = result.isNotEmpty;
    });
  }

  String _screenshotDbSubtitle() {
    if (!_screenshotDbEnabled) return 'Disabled';
    final count = _screenshotDbSelected.isEmpty
        ? _screenshotDbSources.length
        : _screenshotDbSelected.length;
    return '$count of ${_screenshotDbSources.length} selected';
  }

  Future<void> _configureScreenshotDb() async {
    final selected = _screenshotDbSelected.toSet();

    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text("Game Screenshot DBs"),
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        TextButton(
                          onPressed: () {
                            setDialogState(() {
                              selected
                                ..clear()
                                ..addAll(
                                  _screenshotDbSources.map(
                                    (source) => source.id,
                                  ),
                                );
                            });
                          },
                          child: const Text('Select All'),
                        ),
                        TextButton(
                          onPressed: () => setDialogState(selected.clear),
                          child: const Text('Clear'),
                        ),
                      ],
                    ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _screenshotDbSources.length,
                        itemBuilder: (context, index) {
                          final source = _screenshotDbSources[index];
                          return CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: selected.contains(source.id),
                            title: Text(source.label),
                            onChanged: (value) {
                              setDialogState(() {
                                if (value == true) {
                                  selected.add(source.id);
                                } else {
                                  selected.remove(source.id);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(selected.toList()),
                  child: const Text('OK'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result == null || !mounted) return;
    setState(() {
      _screenshotDbSelected = result;
      _screenshotDbEnabled = result.isNotEmpty;
    });
  }

  String _titleScreenDbSubtitle() {
    if (!_titleScreenDbEnabled) return 'Disabled';
    final count = _titleScreenDbSelected.isEmpty
        ? _titleScreenDbSources.length
        : _titleScreenDbSelected.length;
    return '$count of ${_titleScreenDbSources.length} selected';
  }

  Future<void> _configureTitleScreenDb() async {
    final selected = _titleScreenDbSelected.toSet();

    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text("Game Title Screen DBs"),
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        TextButton(
                          onPressed: () {
                            setDialogState(() {
                              selected
                                ..clear()
                                ..addAll(
                                  _titleScreenDbSources.map(
                                    (source) => source.id,
                                  ),
                                );
                            });
                          },
                          child: const Text('Select All'),
                        ),
                        TextButton(
                          onPressed: () => setDialogState(selected.clear),
                          child: const Text('Clear'),
                        ),
                      ],
                    ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _titleScreenDbSources.length,
                        itemBuilder: (context, index) {
                          final source = _titleScreenDbSources[index];
                          return CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: selected.contains(source.id),
                            title: Text(source.label),
                            onChanged: (value) {
                              setDialogState(() {
                                if (value == true) {
                                  selected.add(source.id);
                                } else {
                                  selected.remove(source.id);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(selected.toList()),
                  child: const Text('OK'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result == null || !mounted) return;
    setState(() {
      _titleScreenDbSelected = result;
      _titleScreenDbEnabled = result.isNotEmpty;
    });
  }

  Future<void> _configureExtraSources() async {
    await Navigator.of(context).push<List<UpdateAllExtraSource>>(
      MaterialPageRoute(
        builder: (_) => UpdateAllExtraSourcesScreen(sources: _extraSources),
      ),
    );
    if (!mounted) return;
    final persisted = await UpdateAllSourcesRepository().load();
    if (mounted) setState(() => _extraSources = persisted);
  }

  Widget _buildSectionCard({
    required IconData icon,
    required String title,
    String? subtitle,
    required List<Widget> children,
  }) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    title,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 8),
              Text(subtitle),
            ],
            const SizedBox(height: 12),
            ...children,
          ],
        ),
      ),
    );
  }

  Widget _buildSwitchTile({
    required bool value,
    required ValueChanged<bool> onChanged,
    required String title,
    String? subtitle,
  }) {
    return SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: value,
      onChanged: _isBusy ? null : onChanged,
      title: Text(title),
      subtitle: subtitle != null ? Text(subtitle) : null,
    );
  }

  Future<void> _configureManualsDb() async {
    final selected = _manualsDbSelected.toSet();

    final result = await showDialog<List<String>>(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('Game Manuals (EN) DB\'s'),
              content: SizedBox(
                width: double.maxFinite,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        TextButton(
                          onPressed: () {
                            setDialogState(() {
                              selected
                                ..clear()
                                ..addAll(
                                  _manualsDbSources.map((source) => source.key),
                                );
                            });
                          },
                          child: const Text('Select All'),
                        ),
                        TextButton(
                          onPressed: () {
                            setDialogState(selected.clear);
                          },
                          child: const Text('Clear'),
                        ),
                      ],
                    ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _manualsDbSources.length,
                        itemBuilder: (context, index) {
                          final source = _manualsDbSources[index];
                          return CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: selected.contains(source.key),
                            title: Text(source.value),
                            onChanged: (value) {
                              setDialogState(() {
                                if (value == true) {
                                  selected.add(source.key);
                                } else {
                                  selected.remove(source.key);
                                }
                              });
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.of(context).pop(selected.toList()),
                  child: const Text('Apply'),
                ),
              ],
            );
          },
        );
      },
    );

    if (result == null || !mounted) {
      return;
    }

    setState(() {
      _manualsDbSelected = result;
      _manualsDbEnabled = result.isNotEmpty;
    });
  }

  String _manualsDbSubtitle() {
    if (!_manualsDbEnabled) {
      return 'Disabled';
    }

    if (_manualsDbSelected.isEmpty ||
        _manualsDbSelected.length == _manualsDbSources.length) {
      return 'All manuals databases selected';
    }

    return '${_manualsDbSelected.length} manuals databases selected';
  }

  Widget _buildRetroAccountCard() {
    final hasPendingCode =
        _retroAccountUserCode.isNotEmpty &&
        _retroAccountUrl.isNotEmpty &&
        _retroAccountPendingDeviceCode.isNotEmpty;

    return _buildSectionCard(
      icon: Icons.link,
      title: 'RetroAccount',
      subtitle:
          'Link this MiSTer to RetroAccount for premium update_all features.',
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            _retroAccountLoggedIn ? Icons.check_circle : Icons.link_off,
            color: _retroAccountLoggedIn ? Colors.green : null,
          ),
          title: Text(_retroAccountLoggedIn ? 'Linked' : 'Not linked'),
          subtitle: _retroAccountLoggedIn
              ? Text(
                  _retroAccountDeviceId.isEmpty
                      ? 'RetroAccount is linked on this MiSTer.'
                      : 'Device ID: $_retroAccountDeviceId',
                )
              : const Text(
                  'This MiSTer is not currently linked to RetroAccount.',
                ),
        ),
        if (hasPendingCode) ...[
          const SizedBox(height: 8),
          SelectableText(
            'Code: $_retroAccountUserCode',
            style: const TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          SelectableText(_retroAccountUrl),
          const SizedBox(height: 8),
          const Text(
            'Open the browser, complete the login, and this screen will continue automatically when you return.',
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _isBusy ? null : _openRetroAccountUrl,
            icon: const Icon(Icons.open_in_browser),
            label: const Text('Open in Browser'),
          ),
        ],
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(
              onPressed: _isBusy || _retroAccountLoggedIn
                  ? null
                  : _startRetroAccountLogin,
              child: Text(
                _retroAccountLoggedIn
                    ? 'Linked'
                    : hasPendingCode
                    ? 'Waiting for login...'
                    : _isRetroAccountBusy
                    ? 'Starting...'
                    : 'Link RetroAccount',
              ),
            ),
            OutlinedButton(
              onPressed: _isBusy ? null : _refreshRetroAccountStatus,
              child: const Text('Refresh Status'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewPadding.bottom;

    return Scaffold(
      appBar: AppBar(
        title: const Text('update_all Configuration'),
        actions: [
          IconButton(
            onPressed: _isBusy ? null : _loadConfig,
            icon: const Icon(Icons.refresh),
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: SafeArea(
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : Column(
                children: [
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.all(16.0),
                      children: [
                        Card(
                          child: ListTile(
                            leading: const Icon(Icons.tune),
                            title: const Text('update_all Settings'),
                            subtitle: const Text(
                              'This page manages downloader.ini, split downloader config files, update_all.json, and Arcade Organizer state.',
                            ),
                            trailing: _isSaving
                                ? const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 3,
                                    ),
                                  )
                                : const Chip(label: Text('Ready')),
                          ),
                        ),
                        const SizedBox(height: 12),

                        _buildSectionCard(
                          icon: Icons.memory,
                          title: 'Main Cores',
                          subtitle:
                              'Enable main cores and choose the active source.',
                          children: [
                            _buildSwitchTile(
                              value: _mainCoresEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _mainCoresEnabled = value;
                                });
                              },
                              title: 'Enable Main Cores',
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<String>(
                              initialValue: _mainSource,
                              decoration: const InputDecoration(
                                labelText: 'Source',
                                border: OutlineInputBorder(),
                              ),
                              items: _mainSourceOptions
                                  .map(
                                    (value) => DropdownMenuItem(
                                      value: value,
                                      child: Text(value),
                                    ),
                                  )
                                  .toList(),
                              onChanged: _isBusy
                                  ? null
                                  : (value) {
                                      if (value == null) return;
                                      setState(() {
                                        _mainSource = value;
                                      });
                                    },
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        _buildSectionCard(
                          icon: Icons.sports_esports,
                          title: 'JTCores',
                          subtitle:
                              'Manage JTCores enable state and beta cores option.',
                          children: [
                            _buildSwitchTile(
                              value: _jtcoresEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _jtcoresEnabled = value;
                                });
                              },
                              title: 'Enable JTCores',
                            ),
                            _buildSwitchTile(
                              value: _jtBetaCoresEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _jtBetaCoresEnabled = value;
                                });
                              },
                              title: 'Enable Beta Cores',
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        _buildSectionCard(
                          icon: Icons.extension,
                          title: 'Other Cores',
                          subtitle:
                              'Additional core sources and optional core folders.',
                          children: [
                            _buildSwitchTile(
                              value: _coinOpCollectionEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _coinOpCollectionEnabled = value;
                                });
                              },
                              title: 'Coin-Op Collection',
                            ),
                            DropdownButtonFormField<String>(
                              initialValue: _coinOpReleases,
                              decoration: const InputDecoration(
                                labelText: 'Coin-Op releases',
                              ),
                              items: [
                                for (final release in [
                                  'Auto',
                                  'Public',
                                  'Beta',
                                  'Alpha',
                                ])
                                  DropdownMenuItem(
                                    value: release,
                                    child: Text(release),
                                  ),
                              ],
                              onChanged: _isBusy || !_coinOpCollectionEnabled
                                  ? null
                                  : (v) {
                                      if (v != null)
                                        setState(() => _coinOpReleases = v);
                                    },
                            ),
                            const Text(
                              'Auto follows your linked RetroAccount membership. Private releases require the appropriate Coin-Op license.',
                            ),

                            _buildSwitchTile(
                              value: _arcadeOffsetEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _arcadeOffsetEnabled = value;
                                });
                              },
                              title: 'Arcade Offset Folder',
                            ),
                            _buildSwitchTile(
                              value: _llapiEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _llapiEnabled = value;
                                });
                              },
                              title: 'LLAPI Forks Folder',
                            ),
                            _buildSwitchTile(
                              value: _unofficialDistributionEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _unofficialDistributionEnabled = value;
                                });
                              },
                              title: 'Unofficial Distribution',
                            ),
                            _buildSwitchTile(
                              value: _ycBuildsEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _ycBuildsEnabled = value;
                                });
                              },
                              title: 'Y/C Builds',
                            ),
                            _buildSwitchTile(
                              value: _altCoresEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _altCoresEnabled = value;
                                });
                              },
                              title: 'Alt Cores',
                            ),
                            _buildSwitchTile(
                              value: _dualRamEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _dualRamEnabled = value;
                                });
                              },
                              title: 'Dual RAM Console Cores',
                            ),
                            _buildSwitchTile(
                              value: _retroAchievementCoresEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _retroAchievementCoresEnabled = value;
                                });
                              },
                              title: 'RetroAchievement Cores',
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        _buildSectionCard(
                          icon: Icons.album_outlined,
                          title: 'Extra Cores',
                          subtitle:
                              'Additional core databases also available in Desktop Update All.',
                          children: [
                            _buildSwitchTile(
                              value: _physicalDiscEnabled,
                              onChanged: (value) =>
                                  setState(() => _physicalDiscEnabled = value),
                              title: 'Physical CD Support',
                            ),
                            _buildSwitchTile(
                              value: _papriumMegaDriveEnabled,
                              onChanged: (value) => setState(
                                () => _papriumMegaDriveEnabled = value,
                              ),
                              title: 'Paprium MegaDrive',
                            ),
                            _buildSwitchTile(
                              value: _mms2GbCoreEnabled,
                              onChanged: (value) =>
                                  setState(() => _mms2GbCoreEnabled = value),
                              title: 'MMS2 GB Core',
                            ),
                            _buildSwitchTile(
                              value: _megaVgmDriveEnabled,
                              onChanged: (value) =>
                                  setState(() => _megaVgmDriveEnabled = value),
                              title: 'MegaVGMDrive',
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        _buildSectionCard(
                          icon: Icons.layers_outlined,
                          title: 'Hybrid Cores',
                          subtitle: 'Hybrid and Linux-assisted core sources.',
                          children: [
                            _buildSwitchTile(
                              value: _dreamsterEnabled,
                              onChanged: (value) =>
                                  setState(() => _dreamsterEnabled = value),
                              title: 'DreamSTer',
                            ),
                            _buildSwitchTile(
                              value: _sonicManiaMisterEnabled,
                              onChanged: (value) => setState(
                                () => _sonicManiaMisterEnabled = value,
                              ),
                              title: 'Sonic Mania MiSTer',
                            ),
                            _buildSwitchTile(
                              value: _misterDuke3dEnabled,
                              onChanged: (value) =>
                                  setState(() => _misterDuke3dEnabled = value),
                              title: 'MiSTer Duke3D',
                            ),
                            _buildSwitchTile(
                              value: _misterQuakeEnabled,
                              onChanged: (value) =>
                                  setState(() => _misterQuakeEnabled = value),
                              title: 'MiSTer Quake',
                            ),
                            _buildSwitchTile(
                              value: _solarusMisterEnabled,
                              onChanged: (value) =>
                                  setState(() => _solarusMisterEnabled = value),
                              title: 'Solarus MiSTer',
                            ),
                            _buildSwitchTile(
                              value: _threeSArmEnabled,
                              onChanged: (value) =>
                                  setState(() => _threeSArmEnabled = value),
                              title: '3S-ARM',
                            ),
                            _buildSwitchTile(
                              value: _misterFrontierEnabled,
                              onChanged: (value) => setState(
                                () => _misterFrontierEnabled = value,
                              ),
                              title: 'MiSTer Frontier',
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<String>(
                              initialValue: _misterFrontierSource,
                              decoration: const InputDecoration(
                                labelText: 'Filter',
                                border: OutlineInputBorder(),
                              ),
                              items: _misterFrontierFilters.keys
                                  .map(
                                    (value) => DropdownMenuItem(
                                      value: value,
                                      child: Text(value),
                                    ),
                                  )
                                  .toList(),
                              onChanged: _isBusy || !_misterFrontierEnabled
                                  ? null
                                  : (value) {
                                      if (value == null) return;
                                      setState(
                                        () => _misterFrontierSource = value,
                                      );
                                    },
                            ),
                            const SizedBox(height: 8),
                            _buildSwitchTile(
                              value: _malditaCastillaEnabled,
                              onChanged: (value) => setState(
                                () => _malditaCastillaEnabled = value,
                              ),
                              title: 'Maldita Castilla MiSTer',
                            ),
                            _buildSwitchTile(
                              value: _diabloEnabled,
                              onChanged: (value) =>
                                  setState(() => _diabloEnabled = value),
                              title: "Diablo MiSTer",
                            ),
                            _buildSwitchTile(
                              value: _nbloodEnabled,
                              onChanged: (value) =>
                                  setState(() => _nbloodEnabled = value),
                              title: 'NBlood',
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        _buildSectionCard(
                          icon: Icons.build,
                          title: 'Tools & Scripts',
                          subtitle:
                              'Utility scripts, helper tools, and add-ons.',
                          children: [
                            _buildSwitchTile(
                              value: _arcadeOrganizerEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _arcadeOrganizerEnabled = value;
                                });
                              },
                              title: 'Arcade Organizer',
                            ),
                            _buildSwitchTile(
                              value: _mrExtEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _mrExtEnabled = value;
                                });
                              },
                              title: 'MiSTer Extensions (Wizzo Scripts)',
                            ),
                            _buildSwitchTile(
                              value: _samEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _samEnabled = value;
                                });
                              },
                              title: 'MiSTer Super Attract Mode',
                            ),
                            _buildSwitchTile(
                              value: _tty2OledEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _tty2OledEnabled = value;
                                });
                              },
                              title: 'tty2oled Add-on Script',
                            ),
                            _buildSwitchTile(
                              value: _i2c2OledEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _i2c2OledEnabled = value;
                                });
                              },
                              title: 'i2c2oled Add-on Script',
                            ),
                            _buildSwitchTile(
                              value: _retroSpyEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _retroSpyEnabled = value;
                                });
                              },
                              title: 'RetroSpy Utility',
                            ),
                            _buildSwitchTile(
                              value: _zaparooEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _zaparooEnabled = value;
                                });
                              },
                              title: 'Zaparoo',
                            ),
                            Padding(
                              padding: const EdgeInsets.only(left: 24.0),
                              child: _buildSwitchTile(
                                value: _zaparooFrontendEnabled,
                                onChanged: (value) {
                                  setState(() {
                                    _zaparooFrontendEnabled = value;
                                  });
                                },
                                title: 'Enable Zaparoo Frontend',
                              ),
                            ),
                            _buildSwitchTile(
                              value: _degaussEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _degaussEnabled = value;
                                });
                              },
                              title: 'Degauss',
                            ),
                            _buildSwitchTile(
                              value: _anime0t4kuScriptsEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _anime0t4kuScriptsEnabled = value;
                                });
                              },
                              title: 'Anime0t4ku MiSTer Scripts',
                            ),
                            _buildSwitchTile(
                              value: _testSuite240pEnabled,
                              onChanged: (value) =>
                                  setState(() => _testSuite240pEnabled = value),
                              title: '240P Test Suites',
                            ),
                            _buildSwitchTile(
                              value: _misterHifiEnabled,
                              onChanged: (value) =>
                                  setState(() => _misterHifiEnabled = value),
                              title: 'MiSTer Hi-Fi',
                            ),
                            _buildSwitchTile(
                              value: _misterFinEnabled,
                              onChanged: (value) =>
                                  setState(() => _misterFinEnabled = value),
                              title: 'MiSTerFin',
                            ),
                            _buildSwitchTile(
                              value: _misterMonitorEnabled,
                              onChanged: (value) =>
                                  setState(() => _misterMonitorEnabled = value),
                              title: 'MiSTer Monitor',
                            ),
                            _buildSwitchTile(
                              value: _shmupDeckEnabled,
                              onChanged: (value) =>
                                  setState(() => _shmupDeckEnabled = value),
                              title: "Shmup Deck",
                            ),
                            _buildSwitchTile(
                              value: _cifsScriptsEnabled,
                              onChanged: (value) =>
                                  setState(() => _cifsScriptsEnabled = value),
                              title: "CIFS Scripts",
                            ),
                            _buildSwitchTile(
                              value: _discToolsEnabled,
                              onChanged: (value) =>
                                  setState(() => _discToolsEnabled = value),
                              title: 'Disc Tools',
                            ),
                            _buildSwitchTile(
                              value: _misterDvdEnabled,
                              onChanged: (value) =>
                                  setState(() => _misterDvdEnabled = value),
                              title: 'MiSTer DVD',
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        _buildSectionCard(
                          icon: Icons.add_box,
                          title: 'Extra Content',
                          subtitle:
                              'Optional databases, ROM content, and wallpaper feeds.',
                          children: [
                            _buildSwitchTile(
                              value: _biosDbEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _biosDbEnabled = value;
                                });
                              },
                              title: 'BIOS Database',
                            ),
                            _buildSwitchTile(
                              value: _arcadeRomsDbEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _arcadeRomsDbEnabled = value;
                                });
                              },
                              title: 'Arcade ROMs Database',
                            ),
                            _buildSwitchTile(
                              value: _uberyojiBootRomsEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _uberyojiBootRomsEnabled = value;
                                });
                              },
                              title: 'Uberyoji Boot ROMs',
                            ),
                            _buildSwitchTile(
                              value: _gbaBordersEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _gbaBordersEnabled = value;
                                });
                              },
                              title: 'Dinierto GBA Borders',
                            ),
                            _buildSwitchTile(
                              value: _anime0t4kuWallpapersEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _anime0t4kuWallpapersEnabled = value;
                                });
                              },
                              title: 'Anime0t4ku Wallpapers',
                            ),
                            _buildSwitchTile(
                              value: _pcnChallengeWallpapersEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _pcnChallengeWallpapersEnabled = value;
                                });
                              },
                              title: 'PCN Challenge Wallpapers',
                            ),
                            _buildSwitchTile(
                              value: _rannySniceWallpapersEnabled,
                              onChanged: (value) {
                                setState(() {
                                  _rannySniceWallpapersEnabled = value;
                                });
                              },
                              title: 'Ranny Snice Wallpapers',
                            ),
                            const SizedBox(height: 8),
                            DropdownButtonFormField<String>(
                              initialValue: _rannySniceMode,
                              decoration: const InputDecoration(
                                labelText: 'Source',
                                border: OutlineInputBorder(),
                              ),
                              items: _rannySniceModeOptions
                                  .map(
                                    (value) => DropdownMenuItem(
                                      value: value,
                                      child: Text(value),
                                    ),
                                  )
                                  .toList(),
                              onChanged:
                                  _isBusy || !_rannySniceWallpapersEnabled
                                  ? null
                                  : (value) {
                                      if (value == null) return;
                                      setState(() {
                                        _rannySniceMode = value;
                                      });
                                    },
                            ),
                            const SizedBox(height: 8),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              value: _manualsDbEnabled,
                              onChanged: _isBusy
                                  ? null
                                  : (bool value) {
                                      setState(() {
                                        _manualsDbEnabled = value;
                                        if (value &&
                                            _manualsDbSelected.isEmpty) {
                                          _manualsDbSelected = _manualsDbSources
                                              .map((source) => source.key)
                                              .toList();
                                        }
                                      });
                                    },
                              title: const Text("Game Manuals (EN) DB's"),
                              subtitle: Text(_manualsDbSubtitle()),
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                onPressed: _isBusy || !_manualsDbEnabled
                                    ? null
                                    : _configureManualsDb,
                                icon: const Icon(Icons.tune),
                                label: const Text('Configure Manuals'),
                              ),
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              value: _artworkDbEnabled,
                              onChanged: _isBusy
                                  ? null
                                  : (bool value) {
                                      setState(() {
                                        _artworkDbEnabled = value;
                                        if (value &&
                                            _artworkDbSelected.isEmpty) {
                                          _artworkDbSelected = _artworkDbSources
                                              .map((source) => source.id)
                                              .toList();
                                        }
                                      });
                                    },
                              title: const Text("Game Boxart DBs"),
                              subtitle: Text(_artworkDbSubtitle()),
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                onPressed: _isBusy || !_artworkDbEnabled
                                    ? null
                                    : _configureArtworkDb,
                                icon: const Icon(Icons.tune),
                                label: const Text('Configure Artwork'),
                              ),
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              value: _screenshotDbEnabled,
                              onChanged: _isBusy
                                  ? null
                                  : (bool value) {
                                      setState(() {
                                        _screenshotDbEnabled = value;
                                        if (value &&
                                            _screenshotDbSelected.isEmpty) {
                                          _screenshotDbSelected =
                                              _screenshotDbSources
                                                  .map((source) => source.id)
                                                  .toList();
                                        }
                                      });
                                    },
                              title: const Text("Game Screenshot DBs"),
                              subtitle: Text(_screenshotDbSubtitle()),
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                onPressed: _isBusy || !_screenshotDbEnabled
                                    ? null
                                    : _configureScreenshotDb,
                                icon: const Icon(Icons.tune),
                                label: const Text('Configure Screenshots'),
                              ),
                            ),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              value: _titleScreenDbEnabled,
                              onChanged: _isBusy
                                  ? null
                                  : (bool value) {
                                      setState(() {
                                        _titleScreenDbEnabled = value;
                                        if (value &&
                                            _titleScreenDbSelected.isEmpty) {
                                          _titleScreenDbSelected =
                                              _titleScreenDbSources
                                                  .map((source) => source.id)
                                                  .toList();
                                        }
                                      });
                                    },
                              title: const Text("Game Title Screen DBs"),
                              subtitle: Text(_titleScreenDbSubtitle()),
                            ),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: OutlinedButton.icon(
                                onPressed: _isBusy || !_titleScreenDbEnabled
                                    ? null
                                    : _configureTitleScreenDb,
                                icon: const Icon(Icons.tune),
                                label: const Text('Configure Title Screens'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        _buildSectionCard(
                          icon: Icons.storage_outlined,
                          title: 'Extra Sources',
                          subtitle:
                              'Manage custom Downloader databases. The source list is shared, while selections are saved per MiSTer.',
                          children: [
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Manage Extra Sources'),
                              subtitle: Text(
                                _extraSources.isEmpty
                                    ? 'No custom sources added'
                                    : '${_extraSources.where((source) => source.enabled).length} of ${_extraSources.length} enabled',
                              ),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: _isBusy ? null : _configureExtraSources,
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),

                        _buildRetroAccountCard(),
                      ],
                    ),
                  ),
                  Padding(
                    padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + bottomInset),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: _isBusy ? null : _saveConfig,
                        icon: _isSaving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.save),
                        label: Text(
                          _isSaving ? 'Saving...' : 'Save Configuration',
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}
