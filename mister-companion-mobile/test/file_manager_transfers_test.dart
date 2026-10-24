import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import 'package:mister_companion_mobile/services/file_manager_service.dart';
import 'package:mister_companion_mobile/services/connection_service.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryConnection implements ConnectionService {
  MemoryConnection(this.sftp);
  final SftpClient sftp;
  @override
  String? get connectedHost => 'mister';
  @override
  Future<T> withSftp<T>(Future<T> Function(SftpClient) action) => action(sftp);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class MemorySftp implements SftpClient {
  final Map<String, Uint8List?> nodes = {'/media': null, '/media/fat': null};
  void file(String path, String text) =>
      nodes[path] = Uint8List.fromList(text.codeUnits);
  String text(String path) => String.fromCharCodes(nodes[path]!);
  SftpFileAttrs attrs(String path) {
    if (!nodes.containsKey(path)) throw SftpStatusError(2, 'Missing');
    return SftpFileAttrs(
      size: nodes[path]?.length,
      mode: SftpFileMode.value(nodes[path] == null ? 0x4000 : 0x8000),
    );
  }

  @override
  dynamic noSuchMethod(Invocation i) {
    final args = i.positionalArguments;
    if (i.memberName == #stat)
      return Future<SftpFileAttrs>.sync(() => attrs(args[0] as String));
    if (i.memberName == #listdir)
      return Future<List<SftpName>>.sync(() {
        final root = '${args[0]}/';
        return [
          for (final p in nodes.keys)
            if (p.startsWith(root) && !p.substring(root.length).contains('/'))
              SftpName(
                filename: p.substring(root.length),
                longname: '',
                attr: attrs(p),
              ),
        ];
      });
    if (i.memberName == #mkdir)
      return Future<void>.sync(() {
        final path = args[0] as String;
        if (nodes.containsKey(path)) throw SftpStatusError(4, 'Exists');
        nodes[path] = null;
      });
    if (i.memberName == #remove)
      return Future<void>.sync(() {
        final path = args[0] as String;
        if (!nodes.containsKey(path)) throw SftpStatusError(2, 'Missing');
        if (nodes[path] == null) throw SftpStatusError(4, 'Directory');
        nodes.remove(path);
      });
    if (i.memberName == #rmdir)
      return Future<void>.sync(() {
        final path = args[0] as String;
        if (nodes.keys.any((p) => p.startsWith('$path/')))
          throw SftpStatusError(4, 'Not empty');
        nodes.remove(path);
      });
    if (i.memberName == #rename)
      return Future<void>.sync(() {
        final from = args[0] as String, to = args[1] as String;
        if (nodes.containsKey(to)) throw SftpStatusError(4, 'Exists');
        nodes[to] = nodes.remove(from);
      });
    if (i.memberName == #open)
      return Future<SftpFile>.sync(() {
        final path = args[0] as String;
        final mode =
            (i.namedArguments[#mode] ?? SftpFileOpenMode.read)
                as SftpFileOpenMode;
        if (mode.flag & SftpFileOpenMode.create.flag != 0)
          nodes.putIfAbsent(path, () => Uint8List(0));
        attrs(path);
        return MemoryFile(this, path);
      });
    return super.noSuchMethod(i);
  }
}

class MemoryFile implements SftpFile {
  MemoryFile(this.fs, this.path);
  final MemorySftp fs;
  final String path;
  @override
  dynamic noSuchMethod(Invocation i) {
    if (i.memberName == #close) return Future<void>.value();
    if (i.memberName == #read) return Stream<Uint8List>.value(fs.nodes[path]!);
    if (i.memberName == #write)
      return SftpFileWriter(
        this,
        i.positionalArguments.first as Stream<Uint8List>,
        i.namedArguments[#offset] as int? ?? 0,
        i.namedArguments[#onProgress] as void Function(int)?,
      );
    if (i.memberName == #writeBytes)
      return Future<void>.sync(() {
        final bytes = i.positionalArguments.first as Uint8List;
        final offset = i.namedArguments[#offset] as int? ?? 0;
        final old = fs.nodes[path]!;
        final value = Uint8List(
          offset + bytes.length > old.length
              ? offset + bytes.length
              : old.length,
        );
        value.setRange(0, old.length, old);
        value.setRange(offset, offset + bytes.length, bytes);
        fs.nodes[path] = value;
      });
    return super.noSuchMethod(i);
  }
}

void main() {
  test(
    'recursive transfers preserve skipped sources and resolve conflicts',
    () async {
      final fs = MemorySftp();
      final connection = MemoryConnection(fs);
      final service = FileManagerService(connection);
      void progress(int a, int b) {}
      fs.nodes['/media/fat/source'] = null;
      fs.nodes['/media/fat/dest'] = null;
      fs.file('/media/fat/source/a.zip', 'new a');
      fs.file('/media/fat/source/b.zip', 'new b');
      fs.file('/media/fat/dest/a.zip', 'old a');
      final conflicts = <String>[];
      service.remoteConflict = (p, d) async {
        conflicts.add(p);
        return p.endsWith('/a.zip') ? null : p;
      };
      final complete = await service.copy(
        '/media/fat/source',
        '/media/fat/dest',
        true,
        progress,
      );
      assert(!complete);
      assert(fs.text('/media/fat/dest/a.zip') == 'old a');
      assert(fs.text('/media/fat/dest/b.zip') == 'new b');
      assert(fs.text('/media/fat/source/a.zip') == 'new a');
      assert(!fs.nodes.containsKey('/media/fat/source/b.zip'));
      assert(conflicts.contains('/media/fat/dest/a.zip'));
      service.remoteConflict = (p, d) async => p;
      assert(
        await service.copy(
          '/media/fat/source',
          '/media/fat/dest',
          true,
          progress,
        ),
      );
      assert(!fs.nodes.containsKey('/media/fat/source'));
      assert(fs.text('/media/fat/dest/a.zip') == 'new a');
      service.remoteConflict = (p, d) async => '/media/fat/kept.zip';
      fs.file('/media/fat/copy.zip', 'content');
      assert(
        await service.copy(
          '/media/fat/copy.zip',
          '/media/fat/copy.zip',
          false,
          progress,
        ),
      );
      assert(fs.text('/media/fat/kept.zip') == 'content');
      service.remoteConflict = (p, d) async {
        service.cancelled = true;
        return p;
      };
      var cancelled = false;
      try {
        await service.copy(
          '/media/fat/copy.zip',
          '/media/fat/kept.zip',
          true,
          progress,
        );
      } on StateError {
        cancelled = true;
      }
      assert(cancelled && fs.text('/media/fat/copy.zip') == 'content');
      service.cancelled = false;
      final local = await Directory.systemTemp.createTemp(
        'companion-transfer-test',
      );
      try {
        final target = File('${local.path}/a.zip');
        await target.writeAsString('local original');
        service.localConflict = (p, d) async => null;
        await service.download('/media/fat/dest/a.zip', target.path, progress);
        assert(await target.readAsString() == 'local original');
        service.localConflict = (p, d) async => '${local.path}/a (2).zip';
        await service.download('/media/fat/dest/a.zip', target.path, progress);
        assert(await target.readAsString() == 'local original');
        assert(await File('${local.path}/a (2).zip').readAsString() == 'new a');
        final upload = File('${local.path}/upload.zip');
        await upload.writeAsString('uploaded');
        service.remoteConflict = (p, d) async => p;
        await service.upload(upload.path, '/media/fat/upload.zip', progress);
        assert(fs.text('/media/fat/upload.zip') == 'uploaded');
      } finally {
        await local.delete(recursive: true);
      }
      assert(!fs.nodes.keys.any((p) => p.contains('.companion-part-')));
      print(
        'Passed: nested conflict callbacks, skipped move preservation, completed move cleanup, keep-both copy, cancellation safety, local download skip/keep-both, streamed upload, temporary-file cleanup.',
      );
    },
  );
}
