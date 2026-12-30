import 'dart:convert';

import '../../services/connection_service.dart';

class DownloaderDatabase {
  final String id;
  final String url;

  final String? presenceUrl;
  final String? filter;
  final bool batch;
  final List<String> markerPaths;
  final bool requireAllMarkers;

  const DownloaderDatabase(this.id, this.url, {this.presenceUrl, this.filter,
    this.batch = true, this.markerPaths = const [], this.requireAllMarkers = false});
}

class DownloaderInstallState {
  final bool installed;
  final bool recognized;

  const DownloaderInstallState({
    required this.installed,
    required this.recognized,
  });
}

class DownloaderConfigurationState {
  final bool configured;
  final bool duplicate;

  const DownloaderConfigurationState({
    required this.configured,
    required this.duplicate,
  });
}

class DownloaderConfigurationSnapshot {
  final String path;
  final String contents;

  const DownloaderConfigurationSnapshot(this.path, this.contents);
}

class DownloaderActions {
  static const String downloaderIni = '/media/fat/downloader.ini';
  static const String updateRequiredMessage =
      'The installed Update All/Downloader version does not support this command. Run Update All once to update it, then try again.';

  static const zaparoo = DownloaderDatabase(
    'ZaparooProject/Zaparoo_MiSTer',
    'https://raw.githubusercontent.com/ZaparooProject/Zaparoo_MiSTer/db/db.json.zip',
  );
  static const retroAchievements = DownloaderDatabase(
    'theypsilon/RetroAchievementsDB_MiSTer',
    'https://raw.githubusercontent.com/theypsilon/RetroAchievementsDB_MiSTer/db/db.json.zip',
  );
  static const threeSArm = DownloaderDatabase(
    'MultiDatabases/3s-arm',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/3s-arm/db.json',
  );
  static const dreamster = DownloaderDatabase(
    'MultiDatabases/dreamster',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/dreamster/db.json',
  );
  static const duke3d = DownloaderDatabase(
    'MultiDatabases/duke3d',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/duke3d/db.json',
  );
  static const megaVgmDrive = DownloaderDatabase(
    'MultiDatabases/megavgmdrive',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/megavgmdrive/db.json',
  );
  static const misterQuake = DownloaderDatabase(
    'MultiDatabases/mister-quake',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/mister-quake/db.json',
  );
  static const mms2Gb = DownloaderDatabase(
    'MultiDatabases/mms2-gb',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/mms2-gb/db.json',
  );
  static const paprium = DownloaderDatabase(
    'MultiDatabases/paprium',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/paprium/db.json',
  );
  static const sonicMania = DownloaderDatabase(
    'MultiDatabases/sonic-mania',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/sonic-mania/db.json',
  );
  static const physicalDisc = DownloaderDatabase(
    'MultiDatabases/physical-disc',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/physical-disc/db.json',
  );
  static const misterEmby = DownloaderDatabase(
    'freemchr/misteremby',
    'https://raw.githubusercontent.com/freemchr/MiSTerEmby/db/db.json',
  );
  static const misterFin = DownloaderDatabase(
    'MultiDatabases/misterfin',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/misterfin/db.json.zip',
  );
  static const misterMonitor = DownloaderDatabase(
    'chipster6502/MiSTer_monitor_DB',
    'https://raw.githubusercontent.com/chipster6502/MiSTer_monitor_DB/db/db.json.zip',
  );
  static const userProfiles = DownloaderDatabase(
    'BertSVG/MiSTer_FPGA_User_Profiles',
    'https://raw.githubusercontent.com/BertSVG/MiSTer_FPGA_User_Profiles/db/db.json.zip',
  );
  static const solarus = DownloaderDatabase(
    'MultiDatabases/solarus',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/solarus/db.json',
  );
  static const collectionLauncher = DownloaderDatabase(
    'MultiDatabases/collection-launcher',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/collection-launcher/db.json',
  );
  static const misterHiFi = DownloaderDatabase(
    'MultiDatabases/mister-hifi',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/mister-hifi/db.json',
  );
  static const discTools = DownloaderDatabase(
    'MultiDatabases/disc-tools',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/disc-tools/db.json',
  );
  static const misterDvd = DownloaderDatabase(
    'MultiDatabases/mister-dvd',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/mister-dvd/db.json',
  );
  static const dvdPlayer = DownloaderDatabase(
    'MultiDatabases/dvd-player',
    'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/dvd-player/db.json',
  );
  static const misterzineFrontend = DownloaderDatabase(
    'misterzine',
    'https://github.com/matijaerceg/misterzine-on-device/releases/latest/download/misterzine.json.zip',
  );

  static const managedDatabases = <DownloaderDatabase>[
    threeSArm,
    dreamster,
    duke3d,
    megaVgmDrive,
    misterQuake,
    mms2Gb,
    paprium,
    sonicMania,
    physicalDisc,
    misterFin,
    misterMonitor,
    userProfiles,
    solarus,
    misterEmby,
    collectionLauncher,
    misterHiFi,
    discTools,
    misterDvd,
    dvdPlayer,
    misterzineFrontend,
    retroAchievements,
    zaparoo,
  ];

  final ConnectionService connectionService;

  const DownloaderActions({required this.connectionService});

  String _quote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

  String _command(List<String> arguments) {
    final args = arguments.map(_quote).join(' ');
    return 'if [ -f /media/fat/Scripts/update.sh ]; then /media/fat/Scripts/update.sh $args; '
        'elif [ -f /media/fat/Scripts/downloader.sh ]; then /media/fat/Scripts/downloader.sh $args; '
        'else /media/fat/downloader.sh $args; fi';
  }

  String get _iniFiles =>
      '/media/fat/downloader.ini /media/fat/downloader_*.ini';

  Future<List<String>> _sectionLocations(DownloaderDatabase database) async {
    final header = _quote('[${database.id}]');
    final result = await connectionService.runCommand(
      "for f in $_iniFiles; do [ -f \"\$f\" ] || continue; "
      "awk -v h=$header '{ line=\$0; sub(/^[ \\t]+/,\"\",line); if (index(line,h)==1 && (length(line)==length(h) || substr(line,length(h)+1,1) ~ /[ \\t;#]/)) print FILENAME }' \"\$f\"; done",
    );
    final locations = result.message
        .split(RegExp(r'[\r\n]+'))
        .map((e) => e.trim())
        .where((e) => e.startsWith('/media/fat/'))
        .toList();
    if (locations.length > 1) {
      throw Exception(
        "The Downloader database '${database.id}' is registered more than once. Remove the duplicate section before continuing:\n${locations.map((e) => '- $e').join('\n')}",
      );
    }
    return locations;
  }

  Future<bool> isConfigured(DownloaderDatabase database) async =>
      (await _sectionLocations(database)).isNotEmpty;

  Future<Map<String, DownloaderConfigurationState>> configurationStates(
    List<DownloaderDatabase> databases,
  ) async {
    final unique = <String, DownloaderDatabase>{
      for (final database in databases) database.id: database,
    }.values.toList();
    if (unique.isEmpty) return const {};

    final commands = <String>[];
    for (final database in unique) {
      final header = _quote('[${database.id}]');
      final id = _quote(database.id);
      commands.add(
        "count=0; for f in $_iniFiles; do [ -f \"\$f\" ] || continue; "
        "n=\$(awk -v h=$header '{ line=\$0; sub(/^[ \t]+/,\"\",line); if (index(line,h)==1 && (length(line)==length(h) || substr(line,length(h)+1,1) ~ /[ \t;#]/)) c++ } END{print c+0}' \"\$f\"); "
        "count=\$((count+n)); done; printf '%s\t%s\n' $id \"\$count\"",
      );
    }

    final result = await connectionService.runCommand(commands.join('; '));
    if (!result.success) {
      throw Exception(
        result.message.isNotEmpty
            ? result.message
            : 'Unable to inspect Downloader configuration.',
      );
    }

    final counts = <String, int>{};
    for (final line in result.message.split(RegExp(r'[\r\n]+'))) {
      final parts = line.split('\t');
      if (parts.length != 2) continue;
      counts[parts[0].trim()] = int.tryParse(parts[1].trim()) ?? 0;
    }

    return {
      for (final database in unique)
        database.id: DownloaderConfigurationState(
          configured: (counts[database.id] ?? 0) > 0,
          duplicate: (counts[database.id] ?? 0) > 1,
        ),
    };
  }

  Future<void> ensureConfigured(
    DownloaderDatabase database, {
    String? filter,
  }) async {
    final locations = await _sectionLocations(database);
    final effectiveFilter = filter ?? database.filter;
    final filterLine = effectiveFilter == null ? '' : 'filter = $effectiveFilter\n';
    final section = '[${database.id}]\ndb_url = ${database.url}\n$filterLine';
    final path = locations.isEmpty ? downloaderIni : locations.single;
    final current = await _readConfigurationFile(
      path,
      allowMissing: locations.isEmpty,
    );
    await _writeConfigurationFile(
      path,
      _updateSection(current, database, section),
      database,
    );
  }

  Future<void> adoptIfMissing(DownloaderDatabase database) async {
    final locations = await _sectionLocations(database);
    if (locations.isNotEmpty) return;
    final current = await _readConfigurationFile(
      downloaderIni,
      allowMissing: true,
    );
    final filter = database.filter;
    final section = '[${database.id}]\ndb_url = ${database.url}\n${filter == null ? '' : 'filter = $filter\n'}';
    await _writeConfigurationFile(
      downloaderIni,
      _updateSection(current, database, section),
      database,
    );
  }

  Future<DownloaderConfigurationSnapshot> prepare(
    DownloaderDatabase database, {
    String? filter,
  }) async {
    final locations = await _sectionLocations(database);
    final path = locations.isEmpty ? downloaderIni : locations.single;
    final original = await _readConfigurationFile(
      path,
      allowMissing: locations.isEmpty,
    );
    final effectiveFilter = filter ?? database.filter;
    final filterLine = effectiveFilter == null ? '' : 'filter = $effectiveFilter\n';
    final section = '[${database.id}]\ndb_url = ${database.url}\n$filterLine';
    await _writeConfigurationFile(
      path,
      _updateSection(original, database, section),
      database,
    );
    return DownloaderConfigurationSnapshot(path, original);
  }

  Future<void> restore(DownloaderConfigurationSnapshot snapshot) async {
    final result = await connectionService.uploadText(
      text: snapshot.contents,
      remotePath: snapshot.path,
    );
    if (!result.success) {
      throw Exception('Could not restore ${snapshot.path}.');
    }
  }

  Future<String> _readConfigurationFile(
    String path, {
    required bool allowMissing,
  }) async {
    const presentMarker = '__MC_INI_PRESENT__';
    const missingMarker = '__MC_INI_MISSING__';
    final result = await connectionService.runCommand(
      "if [ -f ${_quote(path)} ]; then printf '$presentMarker\\n'; base64 ${_quote(path)}; "
      "else printf '$missingMarker\\n'; fi",
    );
    if (!result.success) {
      throw Exception('Could not read $path: ${result.message}');
    }

    final output = result.message.replaceAll('\r\n', '\n');
    if (output == missingMarker) {
      if (allowMissing) return '';
      throw Exception('Could not read $path because it no longer exists.');
    }
    if (output != presentMarker && !output.startsWith('$presentMarker\n')) {
      throw Exception('Could not read $path.');
    }

    final encoded = output == presentMarker
        ? ''
        : output
              .substring(presentMarker.length + 1)
              .replaceAll(RegExp(r'\s+'), '');
    try {
      return utf8.decode(base64.decode(encoded), allowMalformed: true);
    } catch (_) {
      throw Exception('Could not decode $path.');
    }
  }

  Future<void> _writeConfigurationFile(
    String path,
    String contents,
    DownloaderDatabase database,
  ) async {
    final result = await connectionService.uploadText(
      text: contents,
      remotePath: path,
    );
    if (!result.success) {
      throw Exception('Could not update ${database.id} in $path.');
    }
  }

  String _updateSection(
    String contents,
    DownloaderDatabase database,
    String section,
  ) {
    final current = contents.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = current.split('\n');
    final wanted = database.id.toLowerCase();
    int? start;
    var end = lines.length;
    for (var index = 0; index < lines.length; index++) {
      final match = RegExp(
        r'^\s*\[([^\]]+)\](?:\s*[;#].*)?$',
      ).firstMatch(lines[index]);
      if (match == null) continue;
      if (start == null && match.group(1)!.trim().toLowerCase() == wanted) {
        start = index;
      } else if (start != null) {
        end = index;
        break;
      }
    }
    final replacement = section.replaceAll(RegExp(r'\n+$'), '').split('\n');
    if (start == null) {
      final base = current.replaceFirst(RegExp(r'\n+$'), '');
      return '${base.isEmpty ? '' : '$base\n\n'}${replacement.join('\n')}\n';
    }
    lines.replaceRange(start, end, replacement);
    return '${lines.join('\n').replaceFirst(RegExp(r'\n+$'), '')}\n';
  }

  Future<String> _version() async {
    final result = await connectionService.runCommandStream(
      command: '${_command(const ['--version'])} 2>&1',
      onStdoutLine: (_) {},
      onStderrLine: (_) {},
    );
    if (!result.success || _isUnsupported(result)) {
      throw Exception(updateRequiredMessage);
    }
    return '${result.output}\n${result.error}';
  }

  bool _supportsNativeUninstall(String value) {
    final match = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(value);
    if (match == null) return false;
    final parts = [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
    return parts[0] > 2 ||
        (parts[0] == 2 && (parts[1] > 4 || (parts[1] == 4 && parts[2] >= 3)));
  }

  Future<StreamedCommandResult> _runCheck(
    List<DownloaderDatabase> databases,
  ) async {
    final unique = <String, DownloaderDatabase>{
      for (final database in databases) database.id: database,
    }.values.toList();
    final filteredArgs = <String>['--check', ...unique.map((e) => e.id)];
    final versionCommand = _command(const ['--version']);
    final filteredCommand = _command(filteredArgs);
    final unfilteredCommand = _command(const ['--check']);
    final command =
        "version_output=\$($versionCommand 2>&1); version_status=\$?; "
        "printf '%s\n' \"\$version_output\"; "
        "if [ \"\$version_status\" -ne 0 ]; then exit \"\$version_status\"; fi; "
        "if printf '%s\n' \"\$version_output\" | grep -Eq '[0-9]+\\.[0-9]+\\.[0-9]+'; "
        "then $filteredCommand 2>&1; else $unfilteredCommand 2>&1; fi";
    return connectionService.runCommandStream(
      command: command,
      onStdoutLine: (_) {},
      onStderrLine: (_) {},
    );
  }

  Future<Map<String, bool>> checkForUpdates(
    List<DownloaderDatabase> databases, {
    void Function(String line)? onProgress,
  }) async {
    final unique = <String, DownloaderDatabase>{
      for (final database in databases) database.id: database,
    }.values.toList();
    if (unique.isEmpty) return const {};

    onProgress?.call('Checking Downloader entries for updates...');
    final result = await _runCheck(unique);
    if (!result.success) {
      if (_isUnsupported(result)) throw Exception(updateRequiredMessage);
      throw Exception(
        result.error.isNotEmpty
            ? result.error
            : 'Downloader update check failed.',
      );
    }
    final output = '${result.output}\n${result.error}';
    final filteredChecks = RegExp(r'\d+\.\d+\.\d+').hasMatch(output);
    final states = <String, ({bool recognized, bool updateAvailable})>{
      for (final database in unique)
        database.id: _databaseCheckState(output, database.id),
    };
    if (filteredChecks) {
      for (final database in unique) {
        if (states[database.id]?.recognized == true) continue;
        final single = await _runCheck([database]);
        if (!single.success) {
          if (_isUnsupported(single)) throw Exception(updateRequiredMessage);
          continue;
        }
        states[database.id] = _databaseCheckState(
          '${single.output}\n${single.error}',
          database.id,
          allowUnlabelledStatus: true,
        );
      }
    }
    return {
      for (final database in unique)
        database.id: states[database.id]?.updateAvailable ?? false,
    };
  }

  Future<bool> checkForUpdate(
    DownloaderDatabase database,
    void Function(String line)? onProgress,
  ) async =>
      (await checkForUpdates([
        database,
      ], onProgress: onProgress))[database.id] ??
      false;

  Future<Map<String, DownloaderInstallState>> inspectInstallationStates(
    List<DownloaderDatabase> databases,
  ) async {
    final unique = <String, DownloaderDatabase>{
      for (final database in databases) database.id: database,
    }.values.toList();
    if (unique.isEmpty) return const {};

    final commands = <String>[];
    for (final database in unique) {
      final marker = '__MC_DB__${database.id}__';
      commands.add(
        "printf '%s\n' ${_quote(marker)}; "
        "${_command(['--check', database.id])} 2>&1; "
        "printf '%s\n' ${_quote('${marker}END')}",
      );
    }

    final result = await connectionService.runCommandStream(
      command: commands.join('; '),
      onStdoutLine: (_) {},
      onStderrLine: (_) {},
    );
    if (!result.success) {
      if (_isUnsupported(result)) throw Exception(updateRequiredMessage);
      throw Exception(
        result.error.isNotEmpty
            ? result.error
            : 'Downloader installation check failed.',
      );
    }

    final output = '${result.output}\n${result.error}';
    return {
      for (final database in unique)
        database.id: _databaseInstallState(
          _markedDatabaseOutput(output, database.id),
          database.id,
          allowUnlabelledStatus: true,
        ),
    };
  }

  String _markedDatabaseOutput(String output, String id) {
    final marker = '__MC_DB__${id}__';
    final start = output.indexOf(marker);
    if (start < 0) return '';
    final contentStart = start + marker.length;
    final end = output.indexOf('${marker}END', contentStart);
    return output.substring(contentStart, end < 0 ? output.length : end);
  }

  DownloaderInstallState _databaseInstallState(
    String output,
    String id, {
    bool allowUnlabelledStatus = false,
  }) {
    final lines = output.split(RegExp(r'\r\n|\n|\r'));
    final shortId = id.split('/').last.toLowerCase();
    final normalizedShort = shortId.replaceAll(RegExp(r'[^a-z0-9]+'), '');
    final aliases = <String>{id.toLowerCase(), shortId};
    final index = lines.indexWhere((line) {
      final lowered = line.toLowerCase();
      final normalizedLine = lowered.replaceAll(RegExp(r'[^a-z0-9]+'), '');
      return aliases.any(lowered.contains) ||
          (normalizedShort.isNotEmpty &&
              normalizedLine.contains(normalizedShort));
    });

    if (index < 0 && !allowUnlabelledStatus) {
      return const DownloaderInstallState(installed: false, recognized: false);
    }

    final text =
        (index < 0
                ? lines
                : lines.sublist(
                    index,
                    index + 8 < lines.length ? index + 8 : lines.length,
                  ))
            .join('\n')
            .toLowerCase();
    final notInstalled = [
      'not installed',
      "isn't installed",
      'is not installed',
      'missing installation',
      'no installed files',
      'installation missing',
    ].any(text.contains);
    final installed =
        !notInstalled &&
        [
          'installed',
          'up to date',
          'up-to-date',
          'up_to_date',
          'current',
          'update available',
          'update_available',
          'outdated',
          'not up to date',
          'needs update',
        ].any(text.contains);

    return DownloaderInstallState(
      installed: installed,
      recognized: text.isNotEmpty && (installed || notInstalled),
    );
  }

  ({bool recognized, bool updateAvailable}) _databaseCheckState(
    String output,
    String id, {
    bool allowUnlabelledStatus = false,
  }) {
    final lines = output.split(RegExp(r'\r\n|\n|\r'));
    final shortId = id.split('/').last.toLowerCase();
    final normalizedShort = shortId.replaceAll(RegExp(r'[^a-z0-9]+'), '');
    final aliases = <String>{id.toLowerCase(), shortId};
    final machineEvents = <String>[];
    for (final line in lines.where((line) => line.startsWith('DLP1\t'))) {
      final fields = <String, String>{};
      for (final token in line.split('\t').skip(1)) {
        final separator = token.indexOf(':');
        if (separator < 0) continue;
        fields[token.substring(0, separator).trim().toLowerCase()] = token
            .substring(separator + 1)
            .trim();
      }
      final event = (fields['event'] ?? '').toLowerCase();
      final eventDatabase = (fields['db'] ?? '').toLowerCase();
      final normalizedEventDatabase = eventDatabase
          .split('/')
          .last
          .replaceAll(RegExp(r'[^a-z0-9]+'), '');
      if (eventDatabase.isNotEmpty &&
          (aliases.contains(eventDatabase) ||
              normalizedEventDatabase == normalizedShort)) {
        machineEvents.add(event);
      }
    }
    if (machineEvents.contains('check_db_need_update')) {
      return (recognized: true, updateAvailable: true);
    }
    if (machineEvents.contains('check_db_up_to_date')) {
      return (recognized: true, updateAvailable: false);
    }
    if (machineEvents.contains('check_db_fail')) {
      return (recognized: false, updateAvailable: false);
    }
    final index = lines.indexWhere((line) {
      final lowered = line.toLowerCase();
      final normalizedLine = lowered.replaceAll(RegExp(r'[^a-z0-9]+'), '');
      return aliases.any(lowered.contains) ||
          (normalizedShort.isNotEmpty &&
              normalizedLine.contains(normalizedShort));
    });
    if (index < 0 && !allowUnlabelledStatus) {
      return (recognized: false, updateAvailable: false);
    }
    final relevant =
        (index < 0
                ? lines
                : lines.sublist(
                    index,
                    index + 8 < lines.length ? index + 8 : lines.length,
                  ))
            .join('\n')
            .toLowerCase();
    final needsUpdate = [
      'update available',
      'update_available',
      'outdated',
      'not up to date',
      'needs update',
      'needs to be updated',
      'need to be updated',
      'files to update',
    ].any(relevant.contains);
    final upToDate = [
      'up to date',
      'up-to-date',
      'up_to_date',
      'nothing to update',
      'no updates needed',
      'no files to update',
      'all files are up to date',
      'everything is up to date',
    ].any(relevant.contains);
    return (recognized: needsUpdate || upToDate, updateAvailable: needsUpdate);
  }

  Future<StreamedCommandResult> runOnly(
    DownloaderDatabase database,
    void Function(String line) onLogLine,
  ) async {
    await ensureConfigured(database);
    final result = await connectionService.runCommandStream(
      command: '${_command(['--run-only', database.id])} 2>&1',
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
    if (!result.success && _isUnsupported(result)) return _unsupportedResult();
    return result;
  }

  Future<StreamedCommandResult> runOnlyPrepared(
    DownloaderDatabase database,
    void Function(String line) onLogLine,
  ) => runOnlyManyPrepared([database], onLogLine);

  Future<StreamedCommandResult> runOnlyManyPrepared(
    List<DownloaderDatabase> databases,
    void Function(String line) onLogLine,
  ) async {
    final ids = <String>{
      for (final database in databases) database.id,
    }.toList();
    if (ids.isEmpty) {
      return const StreamedCommandResult(success: true, output: '', error: '');
    }
    final result = await connectionService.runCommandStream(
      command: '${_command(['--run-only', ...ids])} 2>&1',
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
    if (!result.success && _isUnsupported(result)) return _unsupportedResult();
    return result;
  }

  Future<StreamedCommandResult> uninstall(
    DownloaderDatabase database,
    void Function(String line) onLogLine, {
    bool force = false,
  }) async {
    await ensureConfigured(database);
    final version = await _version();
    if (_supportsNativeUninstall(version)) {
      final result = await connectionService.runCommandStream(
        command:
            '${_command(['--uninstall', database.id, if (force) '--force'])} 2>&1',
        onStdoutLine: onLogLine,
        onStderrLine: onLogLine,
      );
      if (!result.success && _isUnsupported(result))
        return _unsupportedResult();
      if (!result.success &&
          !force &&
          _missingDrives('${result.output}\n${result.error}')) {
        return const StreamedCommandResult(
          success: false,
          output: '',
          error:
              'MISSING_DRIVES: Downloader found files on a drive that is not currently connected.',
        );
      }
      return result;
    }

    // Compatibility path for Downloader releases older than 2.4.3.
    final locations = await _sectionLocations(database);
    final ini = locations.isEmpty ? downloaderIni : locations.single;
    final backup = '$ini.mister_companion_backup';
    final header = _quote('[${database.id}]');
    final script =
        "cp ${_quote(ini)} ${_quote(backup)} && awk -v h=$header 'BEGIN{t=0} /^[ \\t]*\\[/{if(t)print \"filter = !all\"; line=\$0; sub(/^[ \\t]+/,\"\",line); t=(index(line,h)==1 && (length(line)==length(h) || substr(line,length(h)+1,1) ~ /[ \\t;#]/))} !(t && /^[ \\t]*filter[ \\t]*=/){print} END{if(t)print \"filter = !all\"}' ${_quote(backup)} > ${_quote(ini)} && ${_command(['--run-only', database.id])} 2>&1";
    final result = await connectionService.runCommandStream(
      command: script,
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
    if (result.success) {
      await removeSection(database);
      await connectionService.runCommand('rm -f ${_quote(backup)}');
    } else {
      await connectionService.runCommand(
        'test -f ${_quote(backup)} && mv -f ${_quote(backup)} ${_quote(ini)}',
      );
      if (_isUnsupported(result)) return _unsupportedResult();
    }
    return result;
  }

  Future<void> removeSection(DownloaderDatabase database) async {
    final locations = await _sectionLocations(database);
    for (final path in locations.toSet()) {
      final id = database.id.replaceAll('/', r'\/');
      await connectionService.runCommand(
        "awk 'BEGIN{s=0} /^[ \\t]*\\[/{line=\$0; sub(/^[ \\t]*/,\"\",line); s=(line ~ /^\\[$id\\]([ \\t;#]|\$)/)} !s{print}' ${_quote(path)} > ${_quote('$path.tmp')} && mv ${_quote('$path.tmp')} ${_quote(path)}",
      );
    }
  }

  bool _missingDrives(String text) {
    final low = text.toLowerCase().replaceAll('_', ' ').replaceAll('-', ' ');
    return [
          'unconnected drive',
          'disconnected drive',
          'drive is not connected',
          'missing drive',
          'unavailable drive',
          'not currently connected',
        ].any(low.contains) &&
        ['drive', 'storage', 'usb', 'external'].any(low.contains);
  }

  bool _isUnsupported(StreamedCommandResult result) {
    final text = '${result.output}\n${result.error}'.toLowerCase();
    return [
          'unrecognized',
          'unknown option',
          'invalid option',
          'no such option',
          'not recognized',
        ].any(text.contains) &&
        [
          'run-only',
          '--check',
          '--version',
          '--uninstall',
          '--force',
        ].any(text.contains);
  }

  StreamedCommandResult _unsupportedResult() => const StreamedCommandResult(
    success: false,
    output: '',
    error: updateRequiredMessage,
  );
}
