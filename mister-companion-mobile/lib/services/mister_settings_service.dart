import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/mister_settings.dart';
import 'connection_service.dart';

class MiSTerSettingsLoadResult {
  final MiSTerSettings settings;
  final List<String> fonts;
  final List<String> iniFiles;
  final String selectedIniFile;
  final String notice;
  final String iniText;

  const MiSTerSettingsLoadResult({
    required this.settings,
    required this.fonts,
    required this.iniFiles,
    required this.selectedIniFile,
    required this.iniText,
    this.notice = '',
  });
}

class MiSTerIniNotFoundException implements Exception {
  const MiSTerIniNotFoundException();

  @override
  String toString() => 'No MiSTer.ini or MiSTer_*.ini files found.';
}

class MiSTerSettingsService {
  MiSTerSettingsService({
    required ConnectionService connectionService,
  }) : _connectionService = connectionService;

  final ConnectionService _connectionService;

  static const String misterIniPath = '/media/fat/MiSTer.ini';
  static const String misterExampleIniPath = '/media/fat/MiSTer_example.ini';
  static const String defaultMisterIniUrl =
      'https://raw.githubusercontent.com/Anime0t4ku/mister-companion/main/assets/MiSTer_example.ini';
  static const String defaultFontLine = ';font=font/myfont.pf';
  static const String amigavisionPresetKey = '__amigavision_preset';
  static const String menuCrtPresetKey = '__menu_crt_preset';

  static const List<String> amigavisionPresetHeaderLines = [
    '[Amiga',
    '+Amiga500',
    '+Amiga500HD',
    '+Amiga600HD',
    '+AmigaCD32]',
  ];

  static const List<String> amigavisionPresetBodyLines = [
    'video_mode_ntsc=8 ; These two use the recommended setting of 1080p60 and',
    'video_mode_pal=9  ; 1080p50, adjust if you want a different resolution',
    'vscale_mode=0',
    'vsync_adjust=1 ; You can set this to 2 if your display can handle it',
    'custom_aspect_ratio_1=40:27',
    'bootscreen=0',
  ];

  static const Map<String, List<String>> menuCrtPresets = {
    'NTSC, Large Text': [
      '[Menu]',
      'vga_scaler=1',
      'video_mode=384,16,37,63,224,10,3,24,7830',
    ],
    'NTSC, Small Text': [
      '[Menu]',
      'vga_scaler=1',
      'video_mode=640,30,60,70,240,4,4,14,12587',
    ],
    'PAL, Large Text': [
      '[Menu]',
      'vga_scaler=1',
      'video_mode=320,13,31,52,288,4,3,18,6510',
    ],
    'PAL, Small Text': [
      '[Menu]',
      'vga_scaler=1',
      'video_mode=640,30,60,70,288,6,4,14,12587',
    ],
  };

  static const String customResolutionLabel = 'Custom Resolution';
  static const String notSetLabel = 'Not Set';

  static const Map<String, String> resolutionMap = {
    '0': '1280x720@60',
    '1': '1024x768@60',
    '2': '720x480@60',
    '3': '720x576@50',
    '4': '1280x1024@60',
    '5': '800x600@60',
    '6': '640x480@60',
    '7': '1280x720@50',
    '8': '1920x1080@60',
    '9': '1920x1080@50',
    '10': '1366x768@60',
    '11': '1024x600@60',
    '12': '1920x1440@60',
    '13': '2048x1536@60',
    '14': '2560x1440@60',
  };

  static final Map<String, String> resolutionReverseMap = {
    for (final entry in resolutionMap.entries) entry.value: entry.key,
  };

  static const Map<String, String> scalingMap = {
    '0': 'Compatible Mode (Triple Buffering)',
    '1': 'Low Latency (1 Frame)',
    '2': 'Exact Refresh (Original Core Rate)',
  };

  static final Map<String, String> scalingReverseMap = {
    for (final entry in scalingMap.entries) entry.value: entry.key,
  };

  Future<MiSTerSettingsLoadResult> loadSettings({
    String? preferredIniFile,
  }) async {
    final iniFiles = await scanRemoteIniFiles();
    if (iniFiles.isEmpty) {
      throw const MiSTerIniNotFoundException();
    }

    final selectedIniFile = chooseSelectedIniFile(
      iniFiles,
      preferredIniFile: preferredIniFile,
    );

    final iniText = await _readMisterIniText(selectedIniFile);
    if (iniText == null) {
      throw Exception('Unable to read /media/fat/$selectedIniFile.');
    }

    final parsed = parseMisterIni(iniText);
    final settings = easyModeValuesFromIniSettings(parsed).copyWith(
      font: extractFontSelectionFromIniText(iniText),
    );

    final fonts = await scanRemoteFonts();

    return MiSTerSettingsLoadResult(
      settings: settings,
      fonts: fonts,
      iniFiles: iniFiles,
      selectedIniFile: selectedIniFile,
      iniText: iniText.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
      notice: '',
    );
  }

  Future<void> createMisterIni({required bool fromTemplate}) async {
    if (!_connectionService.isConnected) {
      throw Exception('No active connection.');
    }

    final existing = await scanRemoteIniFiles();
    if (existing.isNotEmpty) {
      return;
    }

    final text = fromTemplate ? await downloadDefaultMisterIni() : '[MiSTer]\n';
    final result = await _connectionService.uploadText(
      text: text,
      remotePath: misterIniPath,
      createDirectories: false,
    );
    if (!result.success) {
      throw Exception(result.message);
    }
  }

  Future<ConnectionResult> ensureMisterIniExists() async {
    if (!_connectionService.isConnected) {
      return const ConnectionResult(
        success: false,
        message: 'No active connection.',
      );
    }

    final files = await scanRemoteIniFiles();
    if (files.contains('MiSTer.ini')) {
      return const ConnectionResult(success: true, message: '');
    }

    // Never create or replace MiSTer.ini as a side effect of a status/read
    // operation. Android can briefly retain a stale SSH connection while the
    // app resumes, which may produce an empty directory listing. Treat that as
    // a read failure; defaults may only be written by restoreDefaults() after
    // explicit user confirmation.
    return const ConnectionResult(
      success: false,
      message: 'MiSTer.ini was not found. It was not created automatically.',
    );
  }

  Future<List<String>> scanRemoteIniFiles() async {
    if (!_connectionService.isConnected) {
      return const [];
    }

    ConnectionResult? result;
    for (var attempt = 0; attempt < 3; attempt++) {
      result = await _connectionService.runCommand(
        'cd /media/fat 2>/dev/null || exit 0; for f in MiSTer.ini MiSTer_*.ini; do [ -f "\$f" ] && echo "\$f"; done',
      );
      if (result.success && result.message.trim().isNotEmpty) break;
      if (attempt < 2) {
        await Future<void>.delayed(Duration(milliseconds: 300 * (attempt + 1)));
      }
    }

    if (result == null || !result.success || result.message.trim().isEmpty) return const [];

    final files = <String>[];
    for (final rawLine in result.message.split('\n')) {
      final name = normalizeIniFilename(rawLine);
      if (name.isNotEmpty && !files.contains(name)) {
        files.add(name);
      }
    }

    files.sort((a, b) {
      if (a == 'MiSTer.ini' && b != 'MiSTer.ini') return -1;
      if (b == 'MiSTer.ini' && a != 'MiSTer.ini') return 1;
      return a.toLowerCase().compareTo(b.toLowerCase());
    });

    return files;
  }

  String normalizeIniFilename(String filename) {
    final name = filename.trim().split('/').last;

    if (name == 'MiSTer.ini') {
      return name;
    }

    if (name.startsWith('MiSTer_') && name.endsWith('.ini')) {
      return name;
    }

    return '';
  }

  String chooseSelectedIniFile(
    List<String> iniFiles, {
    String? preferredIniFile,
  }) {
    final preferred = normalizeIniFilename(preferredIniFile ?? '');

    if (preferred.isNotEmpty && iniFiles.contains(preferred)) {
      return preferred;
    }

    if (iniFiles.contains('MiSTer.ini')) {
      return 'MiSTer.ini';
    }

    return iniFiles.first;
  }

  String remoteIniPath(String iniFile) {
    final filename = normalizeIniFilename(iniFile);
    if (filename.isEmpty) {
      throw Exception('Invalid INI filename.');
    }
    return '/media/fat/$filename';
  }

  Future<String> downloadDefaultMisterIni() async {
    final response = await http.get(
      Uri.parse(defaultMisterIniUrl),
      headers: const {'User-Agent': 'MiSTer-Companion'},
    ).timeout(const Duration(seconds: 15));

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw Exception('Unable to download default MiSTer.ini. HTTP ${response.statusCode}.');
    }

    final text = normalizeIniText(response.body);
    if (!text.contains('[MiSTer]')) {
      throw Exception('Downloaded default ini does not look valid.');
    }

    return text;
  }

  String normalizeIniText(String text) {
    var normalized = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n').map((line) => line.trimRight()).toList();
    normalized = lines.join('\n');
    normalized = normalized.replaceAll(RegExp(r'\n{3,}'), '\n\n');
    normalized = normalized.replaceFirst(RegExp(r'\n+$'), '');
    return '$normalized\n';
  }

  Future<String?> _readMisterIniText(String iniFile) async {
    final bytes = await _connectionService.readRemoteBytes(remoteIniPath(iniFile));
    if (bytes == null) {
      return null;
    }

    return utf8.decode(bytes, allowMalformed: true);
  }

  Future<void> saveIniText(
    String iniText, {
    required String iniFile,
  }) async {
    final filename = normalizeIniFilename(iniFile);
    if (filename.isEmpty) {
      throw Exception('Invalid INI filename.');
    }

    var newIniText = iniText.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (newIniText.trim().isEmpty) {
      throw Exception('The INI document is empty.');
    }
    if (!newIniText.endsWith('\n')) {
      newIniText = '$newIniText\n';
    }

    final writeResult = await _connectionService.uploadText(
      text: newIniText,
      remotePath: remoteIniPath(filename),
      createDirectories: false,
    );

    if (!writeResult.success) {
      throw Exception(writeResult.message);
    }
  }

  Future<void> restoreDefaults({required String iniFile}) async {
    if (!_connectionService.isConnected) {
      throw Exception('No active connection.');
    }

    final filename = normalizeIniFilename(iniFile);
    if (filename.isEmpty) {
      throw Exception('Invalid INI filename.');
    }

    final defaultText = await downloadDefaultMisterIni();
    final result = await _connectionService.uploadText(
      text: defaultText,
      remotePath: remoteIniPath(filename),
      createDirectories: false,
    );

    if (!result.success) {
      throw Exception(result.message);
    }
  }

  Future<List<String>> scanRemoteFonts() async {
    if (!_connectionService.isConnected) {
      return const [];
    }

    final result = await _connectionService.runCommand(
      r'if [ -d /media/fat/font ]; then for f in /media/fat/font/*.pf /media/fat/font/*.PF; do [ -e "$f" ] || continue; basename "$f"; done; fi',
    );

    if (!result.success || result.message.trim().isEmpty) {
      return const [];
    }

    final fonts = <String>[];

    for (final rawLine in result.message.split('\n')) {
      final name = rawLine.trim();
      if (name.isEmpty) continue;
      if (!name.toLowerCase().endsWith('.pf')) continue;
      if (!fonts.contains(name)) {
        fonts.add(name);
      }
    }

    fonts.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return fonts;
  }

  String _normalizedLine(String line) {
    return line.trim();
  }

  String _lineWithoutComment(String line) {
    var clean = line.trim();
    final index = clean.indexOf(';');
    if (index != -1) {
      clean = clean.substring(0, index).trim();
    }
    return clean;
  }

  bool _isSectionStart(String line) {
    return _normalizedLine(line).startsWith('[');
  }

  bool _isSingleLineSection(String line) {
    final stripped = _normalizedLine(line);
    return stripped.startsWith('[') && stripped.endsWith(']');
  }

  bool _isMisterSectionHeader(String line) {
    return _normalizedLine(line) == '[MiSTer]';
  }

  bool _isMenuSectionHeader(String line) {
    return _normalizedLine(line) == '[Menu]';
  }

  bool _isAmigavisionHeaderAt(List<String> lines, int index) {
    if (index < 0 || index >= lines.length) {
      return false;
    }

    if (index + amigavisionPresetHeaderLines.length > lines.length) {
      return false;
    }

    for (var offset = 0; offset < amigavisionPresetHeaderLines.length; offset++) {
      if (_normalizedLine(lines[index + offset]) != amigavisionPresetHeaderLines[offset]) {
        return false;
      }
    }

    return true;
  }

  int _amigavisionBlockEndIndex(List<String> lines, int startIndex) {
    var index = startIndex + amigavisionPresetHeaderLines.length;

    while (index < lines.length) {
      final stripped = _normalizedLine(lines[index]);

      if (index > startIndex + amigavisionPresetHeaderLines.length &&
          _isSectionStart(lines[index])) {
        break;
      }

      index += 1;

      if (_lineWithoutComment(stripped) == 'bootscreen=0') {
        break;
      }
    }

    return index;
  }

  bool _hasAmigavisionPreset(String text) {
    final lines = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');

    var index = 0;
    while (index < lines.length) {
      if (_isAmigavisionHeaderAt(lines, index)) {
        final blockEnd = _amigavisionBlockEndIndex(lines, index);
        final blockLines = lines.sublist(index, blockEnd);

        const requiredSettings = {
          'video_mode_ntsc': '8',
          'video_mode_pal': '9',
          'vscale_mode': '0',
          'vsync_adjust': '1',
          'custom_aspect_ratio_1': '40:27',
          'bootscreen': '0',
        };

        final foundSettings = <String, String>{};

        for (final line in blockLines) {
          final clean = _lineWithoutComment(line);
          final equalsIndex = clean.indexOf('=');
          if (equalsIndex == -1) continue;

          final key = clean.substring(0, equalsIndex).trim();
          final value = clean.substring(equalsIndex + 1).trim();
          foundSettings[key] = value;
        }

        var allFound = true;
        for (final entry in requiredSettings.entries) {
          if (foundSettings[entry.key] != entry.value) {
            allFound = false;
            break;
          }
        }

        if (allFound) {
          return true;
        }
      }

      index += 1;
    }

    return false;
  }

  List<String> _removeExistingAmigavisionPresetBlocks(List<String> lines) {
    final cleanedLines = <String>[];
    var index = 0;

    while (index < lines.length) {
      if (_isAmigavisionHeaderAt(lines, index)) {
        index = _amigavisionBlockEndIndex(lines, index);

        while (cleanedLines.isNotEmpty && cleanedLines.last.trim().isEmpty) {
          cleanedLines.removeLast();
        }

        while (index < lines.length && lines[index].trim().isEmpty) {
          index += 1;
        }

        continue;
      }

      cleanedLines.add(lines[index]);
      index += 1;
    }

    return cleanedLines;
  }

  ({int? start, int? end}) _menuSectionBounds(List<String> lines) {
    var index = 0;

    while (index < lines.length) {
      if (_isMenuSectionHeader(lines[index])) {
        final start = index;
        index += 1;

        while (index < lines.length) {
          if (_isSectionStart(lines[index])) {
            break;
          }
          index += 1;
        }

        return (start: start, end: index);
      }

      index += 1;
    }

    return (start: null, end: null);
  }

  Map<String, String> _readSectionSettings(
    List<String> lines,
    int? start,
    int? end,
  ) {
    final settings = <String, String>{};

    if (start == null || end == null) {
      return settings;
    }

    for (var i = start + 1; i < end; i++) {
      final clean = _lineWithoutComment(lines[i]);
      final equalsIndex = clean.indexOf('=');
      if (equalsIndex == -1) continue;

      final key = clean.substring(0, equalsIndex).trim();
      final value = clean.substring(equalsIndex + 1).trim();
      settings[key] = value;
    }

    return settings;
  }

  String _detectMenuCrtPreset(String text) {
    final lines = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    final bounds = _menuSectionBounds(lines);

    if (bounds.start == null || bounds.end == null) {
      return 'Disabled';
    }

    final settings = _readSectionSettings(lines, bounds.start, bounds.end);
    if (settings['vga_scaler'] != '1') {
      return 'Disabled';
    }

    final videoMode = settings['video_mode'] ?? '';

    for (final entry in menuCrtPresets.entries) {
      var expectedVideoMode = '';

      for (final line in entry.value) {
        final clean = _lineWithoutComment(line);
        if (clean.startsWith('video_mode=')) {
          expectedVideoMode = clean.split('=')[1].trim();
          break;
        }
      }

      if (videoMode == expectedVideoMode) {
        return entry.key;
      }
    }

    return 'Disabled';
  }

  List<String> _removeExistingMenuSection(List<String> lines) {
    final bounds = _menuSectionBounds(lines);

    if (bounds.start == null || bounds.end == null) {
      return lines;
    }

    final cleanedLines = <String>[
      ...lines.sublist(0, bounds.start!),
      ...lines.sublist(bounds.end!),
    ];

    while (cleanedLines.isNotEmpty && cleanedLines.last.trim().isEmpty) {
      cleanedLines.removeLast();
    }

    return cleanedLines;
  }

  Map<String, String> parseMisterIni(String text) {
    final settings = <String, String>{};
    final source = text;

    settings['amigavision_preset'] = _hasAmigavisionPreset(source) ? 'Enabled' : 'Disabled';
    settings['menu_crt_preset'] = _detectMenuCrtPreset(source);

    String? currentSection;

    for (final rawLine in const LineSplitter().convert(source)) {
      var line = rawLine.trim();

      if (line.isEmpty) {
        continue;
      }

      if (_isSectionStart(line)) {
        if (_isMisterSectionHeader(line)) {
          currentSection = 'MiSTer';
        } else if (_isSingleLineSection(line)) {
          currentSection = line.substring(1, line.length - 1).trim();
        } else {
          currentSection = null;
        }
        continue;
      }

      if (currentSection != 'MiSTer') {
        continue;
      }

      if (line.startsWith(';')) {
        final commentBody = line.substring(1).trim();
        final index = commentBody.indexOf('=');
        if (index != -1) {
          final key = commentBody.substring(0, index).trim();
          final value = commentBody.substring(index + 1).trim();
          if (key == 'font') {
            settings['font_commented'] = value;
          }
        }
        continue;
      }

      final semicolonIndex = line.indexOf(';');
      if (semicolonIndex != -1) {
        line = line.substring(0, semicolonIndex).trim();
      }

      final equalsIndex = line.indexOf('=');
      if (equalsIndex == -1) {
        continue;
      }

      final key = line.substring(0, equalsIndex).trim();
      final value = line.substring(equalsIndex + 1).trim();
      settings[key] = value;
    }

    return settings;
  }

  MiSTerSettings easyModeValuesFromIniSettings(Map<String, String> settings) {
    final directVideo = (settings['direct_video'] ?? '').trim();
    final hdmiMode = directVideo.isEmpty
        ? notSetLabel
        : (directVideo == '1' || directVideo == '2')
            ? 'Direct Video (CRT / Scaler)'
            : 'HD Output (Default)';

    final videoMode = (settings['video_mode'] ?? '').trim();
    final resolution = videoMode.isNotEmpty && !resolutionMap.containsKey(videoMode)
        ? customResolutionLabel
        : resolutionMap[videoMode] ?? notSetLabel;

    final scaling = scalingMap[(settings['vsync_adjust'] ?? '').trim()] ??
        notSetLabel;

    final dvi = (settings['dvi_mode'] ?? '').trim();
    final hdmiAudio = dvi.isEmpty
        ? notSetLabel
        : dvi == '1' ? 'Disabled (DVI Mode)' : 'Enabled';

    final hdrValue = (settings['hdr'] ?? '').trim();
    final hdr = hdrValue.isEmpty
        ? notSetLabel
        : hdrValue == '1' ? 'Enabled' : 'Disabled';

    final limitedValue = (settings['hdmi_limited'] ?? '').trim();
    final hdmiLimited = limitedValue.isEmpty
        ? notSetLabel
        : limitedValue == '1' ? 'Limited Range' : 'Full Range';

    final vgaMode = (settings['vga_mode'] ?? '').trim().toLowerCase();
    final compositeSync = (settings['composite_sync'] ?? '').trim();
    final vgaSog = (settings['vga_sog'] ?? '').trim();
    final vgaScaler = (settings['vga_scaler'] ?? '').trim();
    final forcedScandoubler = (settings['forced_scandoubler'] ?? '').trim();

    String analogue;
    if ([vgaMode, compositeSync, vgaSog, vgaScaler, forcedScandoubler]
        .any((value) => value.isEmpty)) {
      analogue = notSetLabel;
    } else if (vgaMode == 'rgb' &&
        compositeSync == '1' &&
        vgaSog == '0' &&
        vgaScaler == '0' &&
        forcedScandoubler == '0') {
      analogue = 'RGBS (SCART)';
    } else if (vgaMode == 'rgb' &&
        compositeSync == '0' &&
        vgaSog == '0' &&
        vgaScaler == '0' &&
        forcedScandoubler == '0') {
      analogue = 'RGBHV (VGA 15 kHz)';
    } else if (vgaMode == 'rgb' &&
        compositeSync == '1' &&
        vgaSog == '1' &&
        vgaScaler == '0' &&
        forcedScandoubler == '0') {
      analogue = 'RGsB (Sync-on-Green)';
    } else if (vgaMode == 'ypbpr' &&
        compositeSync == '0' &&
        vgaSog == '1' &&
        vgaScaler == '0' &&
        forcedScandoubler == '0') {
      analogue = 'YPbPr (Component)';
    } else if (vgaMode == 'svideo' &&
        compositeSync == '1' &&
        vgaSog == '0' &&
        vgaScaler == '0' &&
        forcedScandoubler == '0') {
      analogue = 'S-Video';
    } else if (vgaMode == 'cvbs' &&
        compositeSync == '1' &&
        vgaSog == '0' &&
        vgaScaler == '0' &&
        forcedScandoubler == '0') {
      analogue = 'Composite (CVBS)';
    } else if (vgaMode == 'rgb' &&
        compositeSync == '0' &&
        vgaSog == '0' &&
        vgaScaler == '1' &&
        forcedScandoubler == '0') {
      analogue = 'VGA Scaler (31 kHz+)';
    } else {
      analogue = 'Custom';
    }

    final logoValue = (settings['logo'] ?? '').trim();
    final logo = logoValue.isEmpty
        ? notSetLabel
        : logoValue == '0' ? 'Disabled' : 'Enabled';

    final recentsValue = (settings['recents'] ?? '').trim();
    final recents = recentsValue.isEmpty
        ? notSetLabel
        : recentsValue == '1' ? 'On' : 'Off';

    final fontValue = (settings['font'] ?? '').trim();
    final font = fontValue.startsWith('font/')
        ? fontValue.split('/').last.trim()
        : notSetLabel;

    return MiSTerSettings(
      hdmiMode: hdmiMode,
      resolution: resolution,
      scaling: scaling,
      hdmiAudio: hdmiAudio,
      hdr: hdr,
      hdmiLimited: hdmiLimited,
      analogue: analogue,
      logo: logo,
      recents: recents,
      font: font,
      amigavisionPreset: settings['amigavision_preset'] ?? 'Disabled',
      menuCrtPreset: settings['menu_crt_preset'] ?? 'Disabled',
    );
  }

  Map<String, String> buildEasyModeSettings(MiSTerSettings easyValues) {
    final settings = <String, String>{};

    if (easyValues.hdmiMode == notSetLabel) {
      settings['direct_video_commented'] = '0';
    } else {
      settings['direct_video'] =
          easyValues.hdmiMode == 'Direct Video (CRT / Scaler)' ? '1' : '0';
    }

    final resolution = easyValues.resolution.trim();
    if (resolutionReverseMap.containsKey(resolution)) {
      settings['video_mode'] = resolutionReverseMap[resolution]!;
    } else if (resolution == notSetLabel) {
      settings['video_mode_commented'] = '8';
    }

    if (easyValues.scaling == notSetLabel) {
      settings['vsync_adjust_commented'] = '1';
    } else {
      settings['vsync_adjust'] =
          scalingReverseMap[easyValues.scaling.trim()] ?? '1';
    }

    if (easyValues.hdmiAudio == notSetLabel) {
      settings['dvi_mode_commented'] = '0';
    } else {
      settings['dvi_mode'] =
          easyValues.hdmiAudio.trim() == 'Enabled' ? '0' : '1';
    }

    if (easyValues.hdr == notSetLabel) {
      settings['hdr_commented'] = '0';
    } else {
      settings['hdr'] = easyValues.hdr.trim() == 'Enabled' ? '1' : '0';
    }

    if (easyValues.hdmiLimited == notSetLabel) {
      settings['hdmi_limited_commented'] = '0';
    } else {
      settings['hdmi_limited'] =
          easyValues.hdmiLimited.trim() == 'Limited Range' ? '1' : '0';
    }

    final analogue = easyValues.analogue.trim();
    if (analogue == notSetLabel) {
      settings.addAll({
        'vga_mode_commented': 'rgb',
        'composite_sync_commented': '1',
        'vga_sog_commented': '0',
        'vga_scaler_commented': '0',
        'forced_scandoubler_commented': '0',
      });
    } else if (analogue == 'RGBS (SCART)') {
      settings['vga_mode'] = 'rgb';
      settings['composite_sync'] = '1';
      settings['vga_sog'] = '0';
      settings['vga_scaler'] = '0';
      settings['forced_scandoubler'] = '0';
    } else if (analogue == 'RGBHV (VGA 15 kHz)') {
      settings['vga_mode'] = 'rgb';
      settings['composite_sync'] = '0';
      settings['vga_sog'] = '0';
      settings['vga_scaler'] = '0';
      settings['forced_scandoubler'] = '0';
    } else if (analogue == 'RGsB (Sync-on-Green)') {
      settings['vga_mode'] = 'rgb';
      settings['composite_sync'] = '1';
      settings['vga_sog'] = '1';
      settings['vga_scaler'] = '0';
      settings['forced_scandoubler'] = '0';
    } else if (analogue == 'YPbPr (Component)') {
      settings['vga_mode'] = 'ypbpr';
      settings['composite_sync'] = '0';
      settings['vga_sog'] = '1';
      settings['vga_scaler'] = '0';
      settings['forced_scandoubler'] = '0';
    } else if (analogue == 'S-Video') {
      settings['vga_mode'] = 'svideo';
      settings['composite_sync'] = '1';
      settings['vga_sog'] = '0';
      settings['vga_scaler'] = '0';
      settings['forced_scandoubler'] = '0';
    } else if (analogue == 'Composite (CVBS)') {
      settings['vga_mode'] = 'cvbs';
      settings['composite_sync'] = '1';
      settings['vga_sog'] = '0';
      settings['vga_scaler'] = '0';
      settings['forced_scandoubler'] = '0';
    } else if (analogue == 'VGA Scaler (31 kHz+)') {
      settings['vga_mode'] = 'rgb';
      settings['composite_sync'] = '0';
      settings['vga_sog'] = '0';
      settings['vga_scaler'] = '1';
      settings['forced_scandoubler'] = '0';
    }

    if (easyValues.logo == notSetLabel) {
      settings['logo_commented'] = '1';
    } else {
      settings['logo'] = easyValues.logo.trim() == 'Enabled' ? '1' : '0';
    }
    if (easyValues.recents == notSetLabel) {
      settings['recents_commented'] = '0';
    } else {
      settings['recents'] = easyValues.recents.trim() == 'On' ? '1' : '0';
    }

    final font = easyValues.font.trim();
    if (font.isNotEmpty && font != 'Default' && font != notSetLabel) {
      settings['font'] = 'font/$font';
    } else {
      settings['font_commented'] = 'font/myfont.pf';
    }

    settings[amigavisionPresetKey] =
        easyValues.amigavisionPreset.trim() == 'Enabled' ? 'Enabled' : 'Disabled';

    final menuCrtPreset = easyValues.menuCrtPreset.trim();
    settings[menuCrtPresetKey] = menuCrtPresets.containsKey(menuCrtPreset)
        ? menuCrtPreset
        : 'Disabled';

    return settings;
  }

  String applyEasyModeChanges(
    String iniText,
    MiSTerSettings settings,
    Set<String> settingKeys,
  ) {
    final allSettings = buildEasyModeSettings(settings);
    final changes = <String, String>{};

    for (final entry in allSettings.entries) {
      final baseKey = entry.key.endsWith('_commented')
          ? entry.key.substring(0, entry.key.length - '_commented'.length)
          : entry.key;
      if (settingKeys.contains(entry.key) || settingKeys.contains(baseKey)) {
        changes[entry.key] = entry.value;
      }
    }

    if (changes.isEmpty) return iniText;
    return updateMisterIniText(iniText, changes);
  }

  ({String key, String value, bool commented}) _splitAssignmentLine(String line) {
    var stripped = line.trim();
    var commented = false;

    if (stripped.startsWith(';')) {
      commented = true;
      stripped = stripped.substring(1).trim();
    }

    final equalsIndex = stripped.indexOf('=');
    if (equalsIndex == -1) {
      return (key: '', value: '', commented: commented);
    }

    return (
      key: stripped.substring(0, equalsIndex).trim(),
      value: stripped.substring(equalsIndex + 1).trim(),
      commented: commented,
    );
  }

  String _assignmentValueWithoutComment(String value) {
    final commentIndex = value.indexOf(';');
    return (commentIndex == -1 ? value : value.substring(0, commentIndex)).trim();
  }

  String _lineIndent(String line) {
    final trimmedLeft = line.trimLeft();
    return line.substring(0, line.length - trimmedLeft.length);
  }

  String _formatSettingLine(
    String existingLine,
    String key,
    String value, {
    bool commented = false,
  }) {
    final match = RegExp(
      r'^(\s*);?\s*([^=;\s]+)(\s*=\s*)([^;]*?)(\s*)(;.*)?$',
    ).firstMatch(existingLine);
    if (match == null) {
      final indent = _lineIndent(existingLine);
      return '$indent${commented ? ';' : ''}$key=$value';
    }

    final indent = match.group(1) ?? '';
    final equals = match.group(3) ?? '=';
    final valueSpacing = match.group(5) ?? '';
    final inlineComment = match.group(6) ?? '';
    return '$indent${commented ? ';' : ''}$key$equals$value$valueSpacing$inlineComment';
  }

  void _appendMissingSettings(
    List<String> newLines,
    Map<String, String> updatedSettings,
    Set<String> replacedKeys,
  ) {
    final additions = <String>[];

    for (final entry in updatedSettings.entries) {
      final key = entry.key;
      final value = entry.value;

      if (key.startsWith('__')) {
        continue;
      }

      if (key.endsWith('_commented')) {
        continue;
      }

      if (replacedKeys.contains(key)) {
        continue;
      }

      additions.add('$key=$value');
      replacedKeys.add(key);
    }

    if (additions.isEmpty) return;

    final trailingBlankLines = <String>[];
    while (newLines.isNotEmpty && newLines.last.trim().isEmpty) {
      trailingBlankLines.insert(0, newLines.removeLast());
    }

    newLines.addAll(additions);
    newLines.addAll(trailingBlankLines);
  }

  void _appendAmigavisionPresetBlock(
    List<String> newLines,
    Map<String, String> updatedSettings,
  ) {
    if (updatedSettings[amigavisionPresetKey] != 'Enabled') {
      return;
    }

    if (newLines.isNotEmpty && newLines.last.trim().isNotEmpty) {
      newLines.add('');
    }

    newLines.addAll([
      ...amigavisionPresetHeaderLines,
      ...amigavisionPresetBodyLines,
    ]);
  }

  void _appendMenuCrtPresetBlock(
    List<String> newLines,
    Map<String, String> updatedSettings,
  ) {
    final presetName = updatedSettings[menuCrtPresetKey];

    if (!menuCrtPresets.containsKey(presetName)) {
      return;
    }

    if (newLines.isNotEmpty && newLines.last.trim().isNotEmpty) {
      newLines.add('');
    }

    newLines.addAll(menuCrtPresets[presetName]!);
  }

  String updateMisterIniText(
    String iniText,
    Map<String, String> updatedSettings,
  ) {
    var text = iniText.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final hadTrailingNewline = text.endsWith('\n');

    var lines = text.split('\n');
    if (hadTrailingNewline && lines.isNotEmpty && lines.last == '') {
      lines = lines.sublist(0, lines.length - 1);
    }

    if (updatedSettings.containsKey(amigavisionPresetKey)) {
      lines = _removeExistingAmigavisionPresetBlocks(lines);
    }

    if (updatedSettings.containsKey(menuCrtPresetKey)) {
      lines = _removeExistingMenuSection(lines);
    }

    final newLines = <String>[];
    var inMisterSection = false;
    var foundMisterSection = false;
    final replacedKeys = <String>{};
    var postMisterBlocksInserted = false;

    for (final line in lines) {
      final stripped = line.trim();

      if (_isSectionStart(stripped)) {
        if (inMisterSection && !_isMisterSectionHeader(stripped)) {
          _appendMissingSettings(newLines, updatedSettings, replacedKeys);

          if (!postMisterBlocksInserted) {
            _appendAmigavisionPresetBlock(newLines, updatedSettings);
            _appendMenuCrtPresetBlock(newLines, updatedSettings);
            postMisterBlocksInserted = true;
          }

        }

        inMisterSection = _isMisterSectionHeader(stripped);

        if (inMisterSection) {
          foundMisterSection = true;
        }

        newLines.add(line);
        continue;
      }

      if (inMisterSection) {
        final assignment = _splitAssignmentLine(line);
        final key = assignment.key;

        if (key.isNotEmpty) {
          if (key == 'font') {
            if (updatedSettings.containsKey('font')) {
              newLines.add(
                _formatSettingLine(
                  line,
                  'font',
                  updatedSettings['font']!,
                ),
              );
              replacedKeys.add('font');
              replacedKeys.add('font_commented');
              continue;
            }

            if (updatedSettings.containsKey('font_commented')) {
              newLines.add(
                _formatSettingLine(
                  line,
                  'font',
                  assignment.value.isNotEmpty
                      ? _assignmentValueWithoutComment(assignment.value)
                      : updatedSettings['font_commented']!,
                  commented: true,
                ),
              );
              replacedKeys.add('font');
              replacedKeys.add('font_commented');
              continue;
            }
          }

          final commentedKey = '${key}_commented';
          if (updatedSettings.containsKey(commentedKey)) {
            newLines.add(
              _formatSettingLine(
                line,
                key,
                assignment.value.isNotEmpty
                    ? _assignmentValueWithoutComment(assignment.value)
                    : updatedSettings[commentedKey]!,
                commented: true,
              ),
            );
            replacedKeys.add(key);
            replacedKeys.add(commentedKey);
            continue;
          }

          if (updatedSettings.containsKey(key) && key != 'font_commented') {
            newLines.add(
              _formatSettingLine(
                line,
                key,
                updatedSettings[key]!,
              ),
            );
            replacedKeys.add(key);
            continue;
          }
        }
      }

      newLines.add(line);
    }

    if (!foundMisterSection) {
      if (newLines.isNotEmpty && newLines.last.trim().isNotEmpty) {
        newLines.add('');
      }

      newLines.add('[MiSTer]');
      _appendMissingSettings(newLines, updatedSettings, replacedKeys);
      _appendAmigavisionPresetBlock(newLines, updatedSettings);
      _appendMenuCrtPresetBlock(newLines, updatedSettings);
    } else if (inMisterSection) {
      _appendMissingSettings(newLines, updatedSettings, replacedKeys);

      if (!postMisterBlocksInserted) {
        _appendAmigavisionPresetBlock(newLines, updatedSettings);
        _appendMenuCrtPresetBlock(newLines, updatedSettings);
      }
    }

    return '${newLines.join('\n').replaceFirst(RegExp(r'\n+$'), '')}\n';
  }

  String extractFontSelectionFromIniText(String iniText) {
    if (iniText.isEmpty) {
      return notSetLabel;
    }

    final regex = RegExp(
      r'^(?!\s*;)\s*font\s*=\s*font/([^\r\n/]+\.pf)\s*(?:;.*)?$',
      caseSensitive: false,
      multiLine: true,
    );

    final match = regex.firstMatch(iniText);
    if (match != null) {
      return match.group(1)?.trim() ?? notSetLabel;
    }

    return notSetLabel;
  }

  String applyFontSettingToIniText(String iniText, String selectedFont) {
    final text = iniText.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    var fontLine = defaultFontLine;

    final cleanFont = selectedFont.trim();
    if (cleanFont.isNotEmpty && cleanFont != 'Default') {
      fontLine = 'font=font/$cleanFont';
    }

    final lines = const LineSplitter().convert(text).toList();
    if (lines.isEmpty) {
      lines.add('[MiSTer]');
    }

    int? misterStart;
    var misterEnd = lines.length;

    for (var i = 0; i < lines.length; i++) {
      if (lines[i].trim().toLowerCase() == '[mister]') {
        misterStart = i;
        break;
      }
    }

    if (misterStart == null) {
      lines.add('[MiSTer]');
      lines.add(fontLine);
      return '${lines.join('\n').replaceFirst(RegExp(r'\n+$'), '')}\n';
    }

    for (var i = misterStart + 1; i < lines.length; i++) {
      final stripped = lines[i].trim();
      if (stripped.startsWith('[') && stripped.endsWith(']')) {
        misterEnd = i;
        break;
      }
    }

    var fontReplaced = false;
    final fontRegex = RegExp(r'^\s*;?\s*font\s*=', caseSensitive: false);

    for (var i = misterStart + 1; i < misterEnd; i++) {
      if (fontRegex.hasMatch(lines[i])) {
        lines[i] = fontLine;
        fontReplaced = true;
        break;
      }
    }

    if (!fontReplaced) {
      lines.insert(misterEnd, fontLine);
    }

    return '${lines.join('\n').replaceFirst(RegExp(r'\n+$'), '')}\n';
  }
}
