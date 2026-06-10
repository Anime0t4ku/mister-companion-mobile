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
  static const String localDocsRoot = '/media/fat/docs';

  final ConnectionService connectionService;

  String _quote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  Future<String> _resolveDocsRoot() async {
    if (!connectionService.isConnected) return '';

    final result = await connectionService.runCommand(
      'if [ -d ${_quote(cifsDocsRoot)} ]; then '
      'printf %s ${_quote(cifsDocsRoot)}; '
      'elif [ -d ${_quote(localDocsRoot)} ]; then '
      'printf %s ${_quote(localDocsRoot)}; fi',
    );

    if (!result.success) return '';
    return result.message.trim();
  }

  Future<List<ManualSystem>> scanSystems() async {
    final root = await _resolveDocsRoot();
    if (root.isEmpty) return const <ManualSystem>[];

    final result = await connectionService.runCommand(
      "find ${_quote(root)} -mindepth 2 -type f -iname '*.pdf' -printf '%P\\n' 2>/dev/null",
    );

    if (!result.success) {
      throw Exception(result.message.isEmpty
          ? 'Unable to scan manuals.'
          : result.message);
    }

    final counts = <String, int>{};
    for (final rawLine in result.message.split('\n')) {
      final relativePath = rawLine.trim().replaceFirst(RegExp(r'^/+'), '');
      final separator = relativePath.indexOf('/');
      if (separator <= 0) continue;

      final system = relativePath.substring(0, separator).trim();
      if (system.isEmpty) continue;
      counts[system] = (counts[system] ?? 0) + 1;
    }

    final systems = counts.entries
        .map(
          (entry) => ManualSystem(
            name: entry.key,
            manualCount: entry.value,
          ),
        )
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return systems;
  }

  Future<List<ManualDocument>> scanManuals(String systemName) async {
    final root = await _resolveDocsRoot();
    if (root.isEmpty) return const <ManualDocument>[];

    final systemDirectory = '$root/$systemName';
    final result = await connectionService.runCommand(
      "find ${_quote(systemDirectory)} -type f -iname '*.pdf' -printf '%P\\n' 2>/dev/null",
    );

    if (!result.success) {
      throw Exception(result.message.isEmpty
          ? 'Unable to scan manuals.'
          : result.message);
    }

    final manuals = <ManualDocument>[];
    for (final rawLine in result.message.split('\n')) {
      final relativePath = rawLine.trim().replaceFirst(RegExp(r'^/+'), '');
      if (relativePath.isEmpty ||
          !relativePath.toLowerCase().endsWith('.pdf')) {
        continue;
      }

      final name = relativePath.split('/').last;
      manuals.add(
        ManualDocument(
          name: name,
          relativePath: relativePath,
          remotePath: '$systemDirectory/$relativePath',
        ),
      );
    }

    manuals.sort(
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
