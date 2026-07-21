import '../../services/connection_service.dart';

class DownloaderDatabase {
  final String id;
  final String url;

  const DownloaderDatabase(this.id, this.url);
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
  static const threeSArm = DownloaderDatabase('MultiDatabases/3s-arm', 'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/3s-arm/db.json');
  static const dreamster = DownloaderDatabase('MultiDatabases/dreamster', 'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/dreamster/db.json');
  static const duke3d = DownloaderDatabase('MultiDatabases/duke3d', 'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/duke3d/db.json');
  static const megaVgmDrive = DownloaderDatabase('MultiDatabases/megavgmdrive', 'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/megavgmdrive/db.json');
  static const misterQuake = DownloaderDatabase('MultiDatabases/mister-quake', 'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/mister-quake/db.json');
  static const mms2Gb = DownloaderDatabase('MultiDatabases/mms2-gb', 'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/mms2-gb/db.json');
  static const paprium = DownloaderDatabase('MultiDatabases/paprium', 'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/paprium/db.json');
  static const sonicMania = DownloaderDatabase('MultiDatabases/sonic-mania', 'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/sonic-mania/db.json');
  static const physicalDisc = DownloaderDatabase('MultiDatabases/physical-disc', 'https://raw.githubusercontent.com/theypsilon/MultiDatabases_MiSTer/db/physical-disc/db.json');

  static const managedDatabases = <DownloaderDatabase>[
    threeSArm, dreamster, duke3d, megaVgmDrive, misterQuake, mms2Gb,
    paprium, sonicMania, physicalDisc, retroAchievements, zaparoo,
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

  String get _iniFiles => '/media/fat/downloader.ini /media/fat/downloader_*.ini';

  Future<List<String>> _sectionLocations(DownloaderDatabase database) async {
    final header = _quote('[${database.id}]');
    final result = await connectionService.runCommand(
      "for f in $_iniFiles; do [ -f \"\$f\" ] || continue; "
      "awk -v h=$header '{ line=\$0; sub(/^[ \\t]+/,\"\",line); if (index(line,h)==1 && (length(line)==length(h) || substr(line,length(h)+1,1) ~ /[ \\t;#]/)) print FILENAME }' \"\$f\"; done",
    );
    final locations = result.message.split(RegExp(r'[\r\n]+')).map((e) => e.trim()).where((e) => e.startsWith('/media/fat/')).toList();
    if (locations.length > 1) {
      throw Exception("The Downloader database '${database.id}' is registered more than once. Remove the duplicate section before continuing:\n${locations.map((e) => '- $e').join('\n')}");
    }
    return locations;
  }

  Future<bool> isConfigured(DownloaderDatabase database) async => (await _sectionLocations(database)).isNotEmpty;

  Future<void> ensureConfigured(DownloaderDatabase database, {String? filter}) async {
    final locations = await _sectionLocations(database);
    if (locations.isNotEmpty) return;
    final filterLine = filter == null ? '' : 'filter = $filter\n';
    final section = '\n[${database.id}]\ndb_url = ${database.url}\n$filterLine';
    final result = await connectionService.runCommand(
      "touch $downloaderIni && cat <<'__MC_DB_EOF__' >> $downloaderIni\n$section\n__MC_DB_EOF__",
    );
    if (!result.success) throw Exception('Could not add ${database.id} to downloader.ini.');
  }

  Future<String> _version() async {
    final result = await connectionService.runCommandStream(
      command: '${_command(const ['--version'])} 2>&1',
      onStdoutLine: (_) {}, onStderrLine: (_) {},
    );
    if (!result.success || _isUnsupported(result)) throw Exception(updateRequiredMessage);
    return '${result.output}\n${result.error}';
  }

  bool _hasPatchVersion(String value) => RegExp(r'\d+\.\d+\.\d+').hasMatch(value);
  bool _supportsNativeUninstall(String value) {
    final match = RegExp(r'(\d+)\.(\d+)\.(\d+)').firstMatch(value);
    if (match == null) return false;
    final parts = [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
    return parts[0] > 2 || (parts[0] == 2 && (parts[1] > 4 || (parts[1] == 4 && parts[2] >= 3)));
  }

  Future<Map<String, bool>> checkForUpdates(
    List<DownloaderDatabase> databases, {
    void Function(String line)? onProgress,
  }) async {
    final filtered = _hasPatchVersion(await _version());
    onProgress?.call('Checking Downloader entries for updates...');
    final args = <String>['--check', if (filtered) ...databases.map((e) => e.id)];
    final result = await connectionService.runCommandStream(
      command: '${_command(args)} 2>&1',
      onStdoutLine: (_) {}, onStderrLine: (_) {},
    );
    if (!result.success) {
      if (_isUnsupported(result)) throw Exception(updateRequiredMessage);
      throw Exception(result.error.isNotEmpty ? result.error : 'Downloader update check failed.');
    }
    final output = '${result.output}\n${result.error}'.toLowerCase();
    return {for (final database in databases) database.id: _databaseNeedsUpdate(output, database.id)};
  }

  Future<bool> checkForUpdate(DownloaderDatabase database, void Function(String line)? onProgress) async =>
      (await checkForUpdates([database], onProgress: onProgress))[database.id] ?? false;

  bool _databaseNeedsUpdate(String output, String id) {
    final lines = output.split('\n');
    final index = lines.indexWhere((line) => line.contains(id.toLowerCase()));
    if (index < 0) return false;
    final end = index + 8 < lines.length ? index + 8 : lines.length;
    final relevant = lines.sublist(index, end).join('\n');
    return ['update available', 'outdated', 'not up to date', 'needs update'].any(relevant.contains);
  }

  Future<StreamedCommandResult> runOnly(DownloaderDatabase database, void Function(String line) onLogLine) async {
    await ensureConfigured(database);
    final result = await connectionService.runCommandStream(
      command: '${_command(['--run-only', database.id])} 2>&1',
      onStdoutLine: onLogLine, onStderrLine: onLogLine,
    );
    if (!result.success && _isUnsupported(result)) return _unsupportedResult();
    return result;
  }

  Future<StreamedCommandResult> uninstall(
    DownloaderDatabase database,
    void Function(String line) onLogLine, {
    bool force = false,
  }
  ) async {
    await ensureConfigured(database);
    final version = await _version();
    if (_supportsNativeUninstall(version)) {
      final result = await connectionService.runCommandStream(
        command: '${_command(['--uninstall', database.id, if (force) '--force'])} 2>&1',
        onStdoutLine: onLogLine, onStderrLine: onLogLine,
      );
      if (!result.success && _isUnsupported(result)) return _unsupportedResult();
      if (!result.success && !force && _missingDrives('${result.output}\n${result.error}')) {
        return const StreamedCommandResult(success: false, output: '', error: 'MISSING_DRIVES: Downloader found files on a drive that is not currently connected.');
      }
      return result;
    }

    // Compatibility path for Downloader releases older than 2.4.3.
    final locations = await _sectionLocations(database);
    final ini = locations.isEmpty ? downloaderIni : locations.single;
    final backup = '$ini.mister_companion_backup';
    final header = _quote('[${database.id}]');
    final script = "cp ${_quote(ini)} ${_quote(backup)} && awk -v h=$header 'BEGIN{t=0} /^[ \\t]*\\[/{if(t)print \"filter = !all\"; line=\$0; sub(/^[ \\t]+/,\"\",line); t=(index(line,h)==1 && (length(line)==length(h) || substr(line,length(h)+1,1) ~ /[ \\t;#]/))} !(t && /^[ \\t]*filter[ \\t]*=/){print} END{if(t)print \"filter = !all\"}' ${_quote(backup)} > ${_quote(ini)} && ${_command(['--run-only', database.id])} 2>&1";
    final result = await connectionService.runCommandStream(command: script, onStdoutLine: onLogLine, onStderrLine: onLogLine);
    if (result.success) {
      await removeSection(database);
      await connectionService.runCommand('rm -f ${_quote(backup)}');
    } else {
      await connectionService.runCommand('test -f ${_quote(backup)} && mv -f ${_quote(backup)} ${_quote(ini)}');
      if (_isUnsupported(result)) return _unsupportedResult();
    }
    return result;
  }

  Future<void> removeSection(DownloaderDatabase database) async {
    final locations = await _sectionLocations(database);
    for (final path in locations.toSet()) {
      final id = database.id.replaceAll('/', r'\/');
      await connectionService.runCommand("awk 'BEGIN{s=0} /^[ \\t]*\\[/{line=\$0; sub(/^[ \\t]*/,\"\",line); s=(line ~ /^\\[$id\\]([ \\t;#]|\$)/)} !s{print}' ${_quote(path)} > ${_quote('$path.tmp')} && mv ${_quote('$path.tmp')} ${_quote(path)}");
    }
  }

  bool _missingDrives(String text) {
    final low = text.toLowerCase().replaceAll('_', ' ').replaceAll('-', ' ');
    return ['unconnected drive', 'disconnected drive', 'drive is not connected', 'missing drive', 'unavailable drive', 'not currently connected'].any(low.contains) &&
        ['drive', 'storage', 'usb', 'external'].any(low.contains);
  }

  bool _isUnsupported(StreamedCommandResult result) {
    final text = '${result.output}\n${result.error}'.toLowerCase();
    return ['unrecognized', 'unknown option', 'invalid option', 'no such option', 'not recognized'].any(text.contains) &&
        ['run-only', '--check', '--version', '--uninstall', '--force'].any(text.contains);
  }

  StreamedCommandResult _unsupportedResult() => const StreamedCommandResult(success: false, output: '', error: updateRequiredMessage);
}
