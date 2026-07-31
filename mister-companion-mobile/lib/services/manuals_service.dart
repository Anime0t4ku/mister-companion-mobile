import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'connection_service.dart';

class ManualSystem {
  final String name;
  final int manualCount;

  const ManualSystem({
    required this.name,
    required this.manualCount,
  });
}

class ManualDocument {
  final String name;
  final String relativePath;
  final String remotePath;

  const ManualDocument({
    required this.name,
    required this.relativePath,
    required this.remotePath,
  });

  String get folderPath {
    final index = relativePath.lastIndexOf('/');
    if (index <= 0) return '';
    return relativePath.substring(0, index);
  }
}

class ManualsService {
  ManualsService({ConnectionService? connectionService})
      : connectionService = connectionService ?? ConnectionService.instance;

  static const String cifsDocsRoot = '/media/fat/cifs/docs';
  static const String usbDocsRoot = '/media/usb0/docs';
  static const String localDocsRoot = '/media/fat/docs';

  static const List<String> _docsRoots = <String>[
    cifsDocsRoot,
    usbDocsRoot,
    localDocsRoot,
  ];

  final ConnectionService connectionService;

  String _quote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  String _scanCommand({String? systemName}) {
    final commands = <String>[];
    for (var index = 0; index < _docsRoots.length; index++) {
      final root = _docsRoots[index];
      final directory = systemName == null ? root : '$root/$systemName';
      final minDepth = systemName == null ? 2 : 1;
      commands.add(
        'if [ -d ${_quote(directory)} ]; then '
        "find ${_quote(directory)} -mindepth $minDepth -type f -iname '*.pdf' "
        "-printf '$index\t%P\n' 2>/dev/null; fi",
      );
    }
    return commands.join('; ');
  }

  Future<List<ManualSystem>> scanSystems() async {
    if (!connectionService.isConnected) return const <ManualSystem>[];

    final result = await connectionService.runCommand(_scanCommand());
    if (!result.success) {
      throw Exception(result.message.isEmpty
          ? 'Unable to scan manuals.'
          : result.message);
    }

    final manualsByKey = <String, String>{};
    for (final rawLine in result.message.split(RegExp(r'\r\n|\n|\r'))) {
      final separator = rawLine.indexOf('\t');
      if (separator <= 0) continue;

      final sourceIndex = int.tryParse(rawLine.substring(0, separator));
      if (sourceIndex == null || sourceIndex >= _docsRoots.length) continue;

      final relativePath = rawLine
          .substring(separator + 1)
          .trim()
          .replaceFirst(RegExp(r'^/+'), '');
      final systemSeparator = relativePath.indexOf('/');
      if (systemSeparator <= 0) continue;

      final system = relativePath.substring(0, systemSeparator).trim();
      final manualPath = relativePath.substring(systemSeparator + 1).trim();
      if (system.isEmpty || manualPath.isEmpty) continue;

      final key = '${system.toLowerCase()}/${manualPath.toLowerCase()}';
      manualsByKey.putIfAbsent(key, () => system);
    }

    final counts = <String, int>{};
    final displayNames = <String, String>{};
    for (final system in manualsByKey.values) {
      final key = system.toLowerCase();
      displayNames.putIfAbsent(key, () => system);
      counts[key] = (counts[key] ?? 0) + 1;
    }

    final systems = counts.entries
        .map(
          (entry) => ManualSystem(
            name: displayNames[entry.key]!,
            manualCount: entry.value,
          ),
        )
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return systems;
  }

  Future<List<ManualDocument>> scanManuals(String systemName) async {
    if (!connectionService.isConnected) return const <ManualDocument>[];

    final result = await connectionService.runCommand(
      _scanCommand(systemName: systemName),
    );
    if (!result.success) {
      throw Exception(result.message.isEmpty
          ? 'Unable to scan manuals.'
          : result.message);
    }

    final manualsByPath = <String, ManualDocument>{};
    for (final rawLine in result.message.split(RegExp(r'\r\n|\n|\r'))) {
      final separator = rawLine.indexOf('\t');
      if (separator <= 0) continue;

      final sourceIndex = int.tryParse(rawLine.substring(0, separator));
      if (sourceIndex == null || sourceIndex >= _docsRoots.length) continue;

      final relativePath = rawLine
          .substring(separator + 1)
          .trim()
          .replaceFirst(RegExp(r'^/+'), '');
      if (relativePath.isEmpty ||
          !relativePath.toLowerCase().endsWith('.pdf')) {
        continue;
      }

      final key = relativePath.toLowerCase();
      manualsByPath.putIfAbsent(
        key,
        () => ManualDocument(
          name: relativePath.split('/').last,
          relativePath: relativePath,
          remotePath: '${_docsRoots[sourceIndex]}/$systemName/$relativePath',
        ),
      );
    }

    final manuals = manualsByPath.values.toList()
      ..sort(
        (a, b) => a.relativePath
            .toLowerCase()
            .compareTo(b.relativePath.toLowerCase()),
      );
    return manuals;
  }

  Future<File> downloadTemporaryManual(ManualDocument manual) async {
    final bytes = await connectionService.readRemoteBytes(manual.remotePath);
    if (bytes == null || bytes.isEmpty) {
      throw Exception('Unable to download ${manual.name}.');
    }

    final tempDirectory = await getTemporaryDirectory();
    final manualsDirectory = Directory('${tempDirectory.path}/manual_reader');
    await manualsDirectory.create(recursive: true);

    final safeName = manual.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final file = File(
      '${manualsDirectory.path}/${DateTime.now().microsecondsSinceEpoch}_$safeName',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }
}
