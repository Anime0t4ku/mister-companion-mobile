import '../../services/connection_service.dart';

class DownloaderDatabase {
  final String id;
  final String url;

  const DownloaderDatabase(this.id, this.url);
}

class DownloaderActions {
  static const String updateScript = '/media/fat/Scripts/update.sh';
  static const String downloaderIni = '/media/fat/downloader.ini';

  static const zaparoo = DownloaderDatabase(
    'ZaparooProject/Zaparoo_MiSTer',
    'https://raw.githubusercontent.com/ZaparooProject/Zaparoo_MiSTer/db/db.json.zip',
  );
  static const retroAchievements = DownloaderDatabase(
    'theypsilon/RetroAchievementsDB_MiSTer',
    'https://raw.githubusercontent.com/theypsilon/RetroAchievementsDB_MiSTer/db/db.json.zip',
  );

  final ConnectionService connectionService;

  const DownloaderActions({required this.connectionService});

  String _quote(String value) => "'${value.replaceAll("'", "'\"'\"'")}'";

  Future<bool> isConfigured(DownloaderDatabase database) async {
    final result = await connectionService.runCommand(
      "grep -Fqx ${_quote('[${database.id}]')} $downloaderIni 2>/dev/null",
    );
    return result.success;
  }

  Future<void> ensureConfigured(DownloaderDatabase database) async {
    final section = '[${database.id}]\ndb_url = ${database.url}\n';
    final command = "mkdir -p /media/fat/Scripts && touch $downloaderIni && "
        "grep -Fqx ${_quote('[${database.id}]')} $downloaderIni 2>/dev/null || "
        "cat <<'__MC_DB_EOF__' >> $downloaderIni\n\n${section}__MC_DB_EOF__";
    final result = await connectionService.runCommand(command);
    if (!result.success) {
      throw Exception('Could not add ${database.id} to downloader.ini.');
    }
  }


  Future<bool> checkForUpdate(
    DownloaderDatabase database,
    void Function(String line)? onLogLine,
  ) async {
    await ensureConfigured(database);
    final result = await connectionService.runCommandStream(
      command: '$updateScript --check 2>&1',
      onStdoutLine: onLogLine ?? (_) {},
      onStderrLine: onLogLine ?? (_) {},
    );
    if (!result.success) {
      if (_isUnsupported(result)) {
        throw Exception('The installed Update All/Downloader version does not support update checks. Run Update All once, then try again.');
      }
      throw Exception(result.error.isNotEmpty ? result.error : 'Downloader update check failed.');
    }
    final relevant = '${result.output}\n${result.error}'
        .split('\n')
        .where((line) => line.toLowerCase().contains(database.id.toLowerCase()))
        .join('\n')
        .toLowerCase();
    if (relevant.contains('update available') ||
        relevant.contains('outdated') ||
        relevant.contains('not up to date') ||
        relevant.contains('needs update')) {
      return true;
    }
    return false;
  }

  Future<StreamedCommandResult> runOnly(
    DownloaderDatabase database,
    void Function(String line) onLogLine,
  ) async {
    await ensureConfigured(database);
    final result = await connectionService.runCommandStream(
      command: '$updateScript --run-only ${_quote(database.id)} 2>&1',
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
    if (!result.success && _isUnsupported(result)) {
      return const StreamedCommandResult(
        success: false,
        output: '',
        error: 'The installed Update All/Downloader version does not support single-database execution. Run Update All once to update it, then try again.',
      );
    }
    return result;
  }

  Future<StreamedCommandResult> uninstall(
    DownloaderDatabase database,
    void Function(String line) onLogLine,
  ) async {
    await ensureConfigured(database);
    final backup = '$downloaderIni.mister_companion_backup';
    const awkDollarZero = r'$0';
    const regexEnd = r'$';
    final escapedId = database.id.replaceAll('/', r'\/');
    final script = "cp $downloaderIni $backup && "
        "awk 'BEGIN{in_target=0} /^\\[/{in_target=($awkDollarZero==\"[${database.id}]\")} {if(in_target && /^filter[[:space:]]*=/){next} print}' $backup > $downloaderIni && "
        "sed -i '/^\\[$escapedId\\]$regexEnd/a filter = !all' $downloaderIni && "
        "$updateScript --run-only ${_quote(database.id)} 2>&1";
    final result = await connectionService.runCommandStream(
      command: script,
      onStdoutLine: onLogLine,
      onStderrLine: onLogLine,
    );
    if (result.success) {
      await removeSection(database);
      await connectionService.runCommand('rm -f $backup');
    } else {
      await connectionService.runCommand('test -f $backup && mv -f $backup $downloaderIni');
      if (_isUnsupported(result)) {
        return const StreamedCommandResult(
          success: false,
          output: '',
          error: 'The installed Update All/Downloader version does not support single-database execution. Run Update All once to update it, then try again.',
        );
      }
    }
    return result;
  }

  Future<void> removeSection(DownloaderDatabase database) async {
    const awkDollarZero = r'$0';
    final command = "awk 'BEGIN{skip=0} /^\\[/{skip=($awkDollarZero==\"[${database.id}]\")} !skip{print}' $downloaderIni > $downloaderIni.tmp && mv $downloaderIni.tmp $downloaderIni";
    await connectionService.runCommand(command);
  }

  bool _isUnsupported(StreamedCommandResult result) {
    final text = '${result.output}\n${result.error}'.toLowerCase();
    return text.contains('run-only') &&
        (text.contains('unrecognized') || text.contains('unknown option') || text.contains('invalid option') || text.contains('no such option'));
  }
}
