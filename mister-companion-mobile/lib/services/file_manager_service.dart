import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import 'connection_service.dart';

class RemoteEntry {
  final String name, path;
  final bool directory, link;
  final int size, modified;
  const RemoteEntry(
    this.name,
    this.path,
    this.directory,
    this.link,
    this.size,
    this.modified,
  );
}

String storagePath(String path) {
  final parts = <String>[];
  for (final part in path.split('/')) {
    if (part.isEmpty || part == '.') continue;
    if (part == '..') {
      if (parts.isNotEmpty) parts.removeLast();
    } else {
      parts.add(part);
    }
  }
  final normalized = '/${parts.join('/')}';
  if (!RegExp(r'^/media/(fat|usb[0-9]+)(/|$)').hasMatch(normalized)) {
    throw ArgumentError('Choose a path inside the SD card or a USB drive.');
  }
  return normalized;
}

String remoteParent(String path) => path.substring(0, path.lastIndexOf('/'));
String remoteName(String path) => path.split('/').last;
String childPath(String parent, String name) {
  if (name.isEmpty ||
      name == '.' ||
      name == '..' ||
      name.contains('/') ||
      name.contains('\\') ||
      name.contains('\x00')) {
    throw ArgumentError('Enter a filename without path separators.');
  }
  return storagePath('$parent/$name');
}

class FileManagerService {
  FileManagerService(this.connection);
  final ConnectionService connection;
  Future<String?> Function(String path, bool directory)? remoteConflict;
  Future<String?> Function(String path, bool directory)? localConflict;
  void Function(String)? onActivity;
  static const _cancelKey = #fileManagerCancellation;
  static const _downloadTimeout = Duration(seconds: 30);
  Completer<void> _cancellation = Completer<void>();
  bool get cancelled => _cancellation.isCompleted;
  Future<void> get cancellation => _cancellation.future;
  set cancelled(bool value) {
    if (value && !cancelled) _cancellation.complete();
    if (!value) _cancellation = Completer<void>();
  }

  String? expectedHost;
  void check() {
    final token = Zone.current[_cancelKey] as Completer<void>? ?? _cancellation;
    if (token.isCompleted) throw StateError('Transfer cancelled.');
  }

  void protectRoot(String path) {
    if (RegExp(r'^/media/(fat|usb[0-9]+)$').hasMatch(storagePath(path))) {
      throw ArgumentError('The storage root cannot be changed.');
    }
  }

  Future<T> session<T>(
    Future<T> Function(SftpClient) action, {
    bool interruptible = false,
  }) {
    check();
    if (expectedHost != null && expectedHost != connection.connectedHost)
      throw StateError('MiSTer connection changed.');
    final token = _cancellation;
    return connection.withSftp(
      (sftp) => runZoned(() async {
        check();
        return action(sftp);
      }, zoneValues: {_cancelKey: token}),
      cancellation: interruptible ? token.future : null,
    );
  }

  Future<List<String>> roots() => session((sftp) async {
    final paths = <String>['/media/fat'];
    for (final entry in await sftp.listdir('/media')) {
      if (RegExp(r'^usb[0-9]+$').hasMatch(entry.filename)) {
        final p = '/media/${entry.filename}';
        try {
          if ((await sftp.stat(p)).isDirectory) paths.add(p);
        } catch (_) {}
      }
    }
    return paths..sort();
  }, interruptible: true);
  Future<List<RemoteEntry>> list(String path) => session((sftp) async {
    path = storagePath(path);
    final result = <RemoteEntry>[];
    for (final e in await sftp.listdir(path)) {
      if (e.filename == '.' || e.filename == '..') continue;
      var attrs = e.attr;
      final link = attrs.isSymbolicLink;
      if (link) {
        try {
          attrs = await sftp.stat('$path/${e.filename}');
        } catch (_) {}
      }
      result.add(
        RemoteEntry(
          e.filename,
          '$path/${e.filename}',
          attrs.isDirectory,
          link,
          attrs.size ?? 0,
          attrs.modifyTime ?? 0,
        ),
      );
    }
    return result;
  }, interruptible: true);
  Future<void> mkdir(String path) =>
      session((sftp) => sftp.mkdir(storagePath(path)));
  Future<void> rename(String from, String to) => session((sftp) async {
    protectRoot(from);
    from = storagePath(from);
    to = storagePath(to);
    if (to.startsWith('$from/'))
      throw ArgumentError('Choose a different destination.');
    await sftp.rename(from, to);
  });
  Future<void> delete(String path) =>
      session((sftp) => _delete(sftp, storagePath(path)));
  Future<void> _delete(SftpClient sftp, String path) async {
    check();
    protectRoot(path);
    final attrs = await sftp.stat(path, followLink: false);
    if (attrs.isDirectory && !attrs.isSymbolicLink) {
      for (final e in await sftp.listdir(path)) {
        if (e.filename != '.' && e.filename != '..')
          await _delete(sftp, '$path/${e.filename}');
      }
      await sftp.rmdir(path);
    } else {
      await sftp.remove(path);
    }
  }

  Future<bool> exists(String path) => session((sftp) async {
    try {
      await sftp.stat(storagePath(path), followLink: false);
      return true;
    } on SftpStatusError catch (e) {
      if (e.code == 2) return false;
      rethrow;
    }
  });
  Future<String?> _remoteTarget(
    SftpClient sftp,
    String path,
    bool directory,
  ) async {
    SftpFileAttrs existing;
    try {
      existing = await sftp.stat(path, followLink: false);
    } on SftpStatusError catch (e) {
      if (e.code == 2) return path;
      rethrow;
    }
    final resolved = remoteConflict == null
        ? path
        : await remoteConflict!(path, directory);
    check();
    if (resolved == path &&
        (existing.isSymbolicLink || existing.isDirectory != directory))
      await _delete(sftp, path);
    return resolved == null ? null : storagePath(resolved);
  }

  Future<void> upload(
    String local,
    String remote,
    void Function(int, int) progress,
  ) => session((sftp) => _upload(sftp, local, remote, progress));
  Future<void> _upload(
    SftpClient sftp,
    String local,
    String remote,
    void Function(int, int) progress,
  ) async {
    check();
    remote = storagePath(remote);
    final resolved = await _remoteTarget(
      sftp,
      remote,
      FileSystemEntity.isDirectorySync(local),
    );
    if (resolved == null) return;
    remote = resolved;
    onActivity?.call('Uploading ${remoteName(remote)}');
    if (FileSystemEntity.isDirectorySync(local)) {
      try {
        await sftp.mkdir(remote);
      } on SftpStatusError {
        if (!(await sftp.stat(remote)).isDirectory) rethrow;
      }
      for (final child in Directory(local).listSync(followLinks: false)) {
        await _upload(
          sftp,
          child.path,
          childPath(
            remote,
            child.uri.pathSegments.where((s) => s.isNotEmpty).last,
          ),
          progress,
        );
      }
      return;
    }
    if (FileSystemEntity.typeSync(local, followLinks: false) !=
        FileSystemEntityType.file) {
      throw ArgumentError('Symbolic links are not uploaded.');
    }
    final file = File(local);
    final total = await file.length();
    var sent = 0;
    final temp =
        '$remote.companion-part-${DateTime.now().microsecondsSinceEpoch}';
    final out = await sftp.open(
      temp,
      mode:
          SftpFileOpenMode.create |
          SftpFileOpenMode.write |
          SftpFileOpenMode.exclusive,
    );
    try {
      await out.write(
        file.openRead().map((chunk) {
          check();
          sent += chunk.length;
          progress(sent, total);
          return Uint8List.fromList(chunk);
        }),
      );
      await out.close();
      check();
      // Caller has resolved overwrite conflicts. Rename only after complete upload.
      try {
        await sftp.remove(remote);
      } on SftpStatusError catch (e) {
        if (e.code != 2) rethrow;
      }
      await sftp.rename(temp, remote);
    } finally {
      try {
        await out.close();
      } catch (_) {}
      try {
        await sftp.remove(temp);
      } catch (_) {}
    }
  }

  Future<void> download(
    String remote,
    String local,
    void Function(int, int) progress,
  ) => session(
    (sftp) => _download(sftp, storagePath(remote), local, progress),
    interruptible: true,
  );
  Future<void> _download(
    SftpClient sftp,
    String remote,
    String local,
    void Function(int, int) progress,
  ) async {
    check();
    final attrs = await sftp
        .stat(remote, followLink: false)
        .timeout(_downloadTimeout);
    check();
    if (attrs.isSymbolicLink) {
      throw ArgumentError('Download the link target directly.');
    }
    if (await FileSystemEntity.type(local) != FileSystemEntityType.notFound &&
        localConflict != null) {
      final resolved = await localConflict!(local, attrs.isDirectory);
      check();
      if (resolved == null) return;
      if (resolved == local) {
        final type = await FileSystemEntity.type(local, followLinks: false);
        if (type == FileSystemEntityType.link) {
          await Link(local).delete();
        } else if (attrs.isDirectory && type == FileSystemEntityType.file) {
          await File(local).delete();
        } else if (!attrs.isDirectory &&
            type == FileSystemEntityType.directory) {
          await Directory(local).delete(recursive: true);
        }
      }
      local = resolved;
    }
    check();
    onActivity?.call('Downloading ${remoteName(remote)}');
    if (attrs.isDirectory) {
      await Directory(local).create(recursive: true);
      for (final e in await sftp.listdir(remote).timeout(_downloadTimeout)) {
        if (e.filename == '.' || e.filename == '..') continue;
        childPath(
          remote,
          e.filename,
        ); // Validate remote names before creating local files.
        await _download(
          sftp,
          '$remote/${e.filename}',
          '$local/${e.filename}',
          progress,
        );
      }
      return;
    }
    final temp = File(
      '$local.companion-part-${DateTime.now().microsecondsSinceEpoch}',
    );
    final input = await sftp.open(remote).timeout(_downloadTimeout);
    RandomAccessFile? output;
    StreamIterator<Uint8List>? chunks;
    var received = 0;
    try {
      check();
      await temp.parent.create(recursive: true);
      check();
      final sink = output = await temp.open(mode: FileMode.write);
      final incoming = chunks = StreamIterator(input.read(length: attrs.size));
      while (await incoming.moveNext().timeout(_downloadTimeout)) {
        check();
        final chunk = incoming.current;
        await sink.writeFrom(chunk);
        check();
        received += chunk.length;
        progress(received, attrs.size ?? 0);
      }
      if (attrs.size != null && received != attrs.size) {
        throw StateError('The download ended before all bytes arrived.');
      }
      await sink.close();
      output = null;
      check();
      await temp.rename(local);
    } finally {
      if (chunks != null) {
        // An outstanding read may only unblock once withSftp closes the transport.
        unawaited(chunks.cancel().then<void>((_) {}, onError: (Object _) {}));
      }
      try {
        await output?.close();
      } catch (_) {}
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
      try {
        await input.close().timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
  }

  Future<bool> copy(
    String from,
    String to,
    bool move,
    void Function(int, int) progress,
  ) => session((sftp) async {
    from = storagePath(from);
    to = storagePath(to);
    protectRoot(from);
    if (to.startsWith('$from/'))
      throw ArgumentError('Cannot copy a folder into itself.');
    final complete = await _copy(sftp, from, to, progress, move: move);
    if (move && !complete)
      onActivity?.call('Skipped files retained in ${remoteName(from)}');
    return complete;
  });
  Future<bool> _copy(
    SftpClient sftp,
    String from,
    String to,
    void Function(int, int) progress, {
    bool move = false,
  }) async {
    check();
    final attrs = await sftp.stat(from, followLink: false);
    if (attrs.isSymbolicLink)
      throw ArgumentError('Copy the link target directly.');
    final resolved = await _remoteTarget(sftp, to, attrs.isDirectory);
    if (resolved == null) return false;
    to = resolved;
    if (to == from || to.startsWith('$from/'))
      throw ArgumentError('Cannot copy a folder into itself.');
    onActivity?.call('Copying ${remoteName(from)}');
    var complete = true;
    if (attrs.isDirectory) {
      try {
        await sftp.mkdir(to);
      } on SftpStatusError {
        if (!(await sftp.stat(to)).isDirectory) rethrow;
      }
      for (final e in await sftp.listdir(from)) {
        if (e.filename != '.' && e.filename != '..')
          complete =
              await _copy(
                sftp,
                childPath(from, e.filename),
                childPath(to, e.filename),
                progress,
                move: move,
              ) &&
              complete;
      }
    } else {
      final input = await sftp.open(from);
      final temp =
          '$to.companion-part-${DateTime.now().microsecondsSinceEpoch}';
      final output = await sftp.open(
        temp,
        mode:
            SftpFileOpenMode.create |
            SftpFileOpenMode.write |
            SftpFileOpenMode.exclusive,
      );
      var count = 0;
      try {
        await output.write(
          input.read().map((chunk) {
            check();
            count += chunk.length;
            progress(count, attrs.size ?? 0);
            return chunk;
          }),
        );
        await output.close();
        check();
        try {
          await sftp.remove(to);
        } on SftpStatusError catch (e) {
          if (e.code != 2) rethrow;
        }
        await sftp.rename(temp, to);
        if (move) await sftp.remove(from);
      } finally {
        await input.close();
        try {
          await output.close();
        } catch (_) {}
        try {
          await sftp.remove(temp);
        } catch (_) {}
      }
    }
    if (move && attrs.isDirectory && complete) await sftp.rmdir(from);
    return complete;
  }
}
