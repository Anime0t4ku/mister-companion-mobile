import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import 'foreground_connection_service.dart';

class ConnectionResult {
  final bool success;
  final String message;

  const ConnectionResult({required this.success, required this.message});
}

class StreamedCommandResult {
  final bool success;
  final String output;
  final String error;

  const StreamedCommandResult({
    required this.success,
    required this.output,
    required this.error,
  });
}

class BatchUploadItem {
  final String remotePath;
  final List<int> bytes;

  const BatchUploadItem({required this.remotePath, required this.bytes});
}

class BatchUploadResult {
  final int uploadedCount;
  final List<String> failedPaths;
  final List<String> errors;

  const BatchUploadResult({
    required this.uploadedCount,
    required this.failedPaths,
    required this.errors,
  });

  bool get success => failedPaths.isEmpty && errors.isEmpty;
}

class ConnectionService {
  ConnectionService._internal() {
    _startConnectionMonitor();
  }

  static final ConnectionService instance = ConnectionService._internal();

  SSHClient? _client;
  bool _connected = false;

  String? _connectedHost;
  String? _connectedName;

  String? _lastHost;
  String? _lastName;
  String? _lastUsername;
  String? _lastPassword;

  final StreamController<void> _stateController =
      StreamController<void>.broadcast();

  Timer? _monitorTimer;
  bool _monitorCheckInProgress = false;

  bool _appInBackground = false;
  int _monitorFailureCount = 0;
  static const int _maxMonitorFailuresBeforeDisconnect = 4;

  DateTime? _lastBackgroundAt;
  DateTime? _lastResumeAt;

  static const Duration _foregroundMonitorInterval = Duration(seconds: 3);
  static const Duration _backgroundMonitorInterval = Duration(seconds: 15);

  static const Duration _resumeGracePeriod = Duration(seconds: 30);
  static const Duration _backgroundDisconnectGracePeriod = Duration(
    minutes: 15,
  );

  int _activeOperations = 0;

  bool get isConnected => _connected;
  String? get connectedHost => _connectedHost;
  String? get connectedName => _connectedName;

  String? get lastHost => _lastHost;
  String? get lastName => _lastName;
  String? get lastUsername => _lastUsername;
  String? get lastPassword => _lastPassword;

  Stream<void> get stateChanges => _stateController.stream;

  void _notifyStateChanged() {
    if (!_stateController.isClosed) {
      _stateController.add(null);
    }
  }

  void _setConnected({
    required SSHClient client,
    required String host,
    required String name,
  }) {
    _client = client;
    _connected = true;
    _connectedHost = host;
    _connectedName = name;
    _monitorFailureCount = 0;
    _notifyStateChanged();
  }

  void _markDisconnected({bool stopForegroundService = true}) {
    _connected = false;
    _client = null;
    _connectedHost = null;
    _connectedName = null;
    _monitorFailureCount = 0;
    _activeOperations = 0;
    _notifyStateChanged();

    if (stopForegroundService) {
      unawaited(ForegroundConnectionService.instance.stop());
    }
  }

  Future<void> _cleanupClient(SSHClient? client) async {
    if (client == null) return;

    try {
      client.close();
    } catch (_) {}

    try {
      await client.done.timeout(const Duration(milliseconds: 500));
    } catch (_) {}
  }

  bool _isClosedTransportError(Object error) {
    final text = error.toString().toLowerCase();

    return text.contains('transport is closed') ||
        text.contains('sshstateerror') ||
        text.contains('socket') ||
        text.contains('connection reset') ||
        text.contains('broken pipe') ||
        text.contains('connection aborted') ||
        text.contains('connection closed');
  }

  bool _isIosNoRouteToHost(Object error) {
    return Platform.isIOS &&
        error is SocketException &&
        error.osError?.errorCode == 65;
  }

  Future<SSHSocket> _connectSshSocket(String host) async {
    try {
      return await SSHSocket.connect(host, 22);
    } catch (error) {
      if (!_isIosNoRouteToHost(error)) {
        rethrow;
      }

      // iOS can briefly report EHOSTUNREACH while Local Network access is
      // being established. Retry this one specific transient failure once.
      await Future.delayed(const Duration(milliseconds: 800));
      return SSHSocket.connect(host, 22);
    }
  }

  bool _isClientStillUsable(SSHClient? client) {
    if (!_connected || client == null) {
      return false;
    }

    try {
      return !client.isClosed;
    } catch (_) {
      return false;
    }
  }

  bool _isWithinResumeGracePeriod() {
    final resumedAt = _lastResumeAt;
    if (resumedAt == null) {
      return false;
    }

    return DateTime.now().difference(resumedAt) < _resumeGracePeriod;
  }

  bool _isWithinBackgroundGracePeriod() {
    final backgroundAt = _lastBackgroundAt;
    if (backgroundAt == null) {
      return false;
    }

    return DateTime.now().difference(backgroundAt) <
        _backgroundDisconnectGracePeriod;
  }

  bool _shouldAvoidDisconnectingRightNow() {
    if (_activeOperations > 0) {
      return true;
    }

    if (_appInBackground) {
      return _isWithinBackgroundGracePeriod();
    }

    return _isWithinResumeGracePeriod();
  }

  SSHClient? _requireUsableClient() {
    final client = _client;
    if (!_isClientStillUsable(client)) {
      _markDisconnected();
      return null;
    }
    return client;
  }

  void _handleClientError(Object error, SSHClient? client) {
    if (_isClosedTransportError(error)) {
      _markDisconnected();
      unawaited(_cleanupClient(client));
    }
  }

  void _beginOperation() {
    _activeOperations += 1;
  }

  void _endOperation() {
    if (_activeOperations > 0) {
      _activeOperations -= 1;
    }
  }

  /// Dedicated, tracked job session; file browsing never owns the control connection.
  Future<T> withSftp<T>(
    Future<T> Function(SftpClient sftp) action, {
    Future<void>? cancellation,
  }) {
    return _runTrackedOperation(() async {
      const setupTimeout = Duration(seconds: 15);
      var abandoned = false;
      Future<R> interruptible<R>(Future<R> pending) => cancellation == null
          ? pending
          : Future.any<R>([
              pending,
              cancellation.then<R>(
                (_) => throw StateError('Transfer cancelled.'),
              ),
            ]);

      final opening = _openJobClient(timeout: setupTimeout).then((
        client,
      ) async {
        if (abandoned) {
          await _cleanupClient(client);
          return null;
        }
        return client;
      });
      SSHClient? client;
      try {
        client = await interruptible(opening.timeout(setupTimeout));
        if (client == null) throw StateError('Connect to MiSTer first.');
        final sftp = await interruptible(client.sftp().timeout(setupTimeout));
        return await interruptible(action(sftp));
      } finally {
        abandoned = true;
        if (client != null) {
          // Closing the dedicated transport also unblocks pending SFTP requests.
          await _cleanupClient(client);
        }
      }
    });
  }

  Future<T> _runTrackedOperation<T>(Future<T> Function() action) async {
    _beginOperation();
    try {
      return await action();
    } finally {
      _endOperation();
    }
  }

  Future<void> _closeSftpSafely(dynamic sftp) async {
    if (sftp == null) return;

    try {
      final result = sftp.close();
      if (result is Future) {
        await result;
      }
    } catch (_) {}
  }

  String _quote(String value) {
    return "'${value.replaceAll("'", "'\"'\"'")}'";
  }

  Future<SSHClient?> _openJobClient({Duration? timeout}) async {
    final host = _connectedHost ?? _lastHost;
    final username = _lastUsername;
    final password = _lastPassword;

    if (!_connected || host == null || username == null || password == null) {
      return null;
    }

    final socket = await SSHSocket.connect(host, 22, timeout: timeout);

    final client = SSHClient(
      socket,
      username: username,
      onPasswordRequest: () => password,
      keepAliveInterval: const Duration(seconds: 10),
    );

    try {
      final ready = client.run('echo connected');
      await (timeout == null ? ready : ready.timeout(timeout));
      return client;
    } catch (_) {
      await _cleanupClient(client);
      rethrow;
    }
  }

  Future<ConnectionResult> _ensureRemoteDirectoryOnClient(
    SSHClient client,
    String remotePath,
  ) async {
    final remoteDir = _dirname(remotePath);

    if (remoteDir.isEmpty || remoteDir == '/') {
      return const ConnectionResult(success: true, message: '');
    }

    try {
      await client.run('mkdir -p ${_quote(remoteDir)}');

      return const ConnectionResult(success: true, message: '');
    } catch (e) {
      return ConnectionResult(
        success: false,
        message: 'Could not create remote directory: $e',
      );
    }
  }

  void setAppInBackground(bool value) {
    if (_appInBackground == value) {
      return;
    }

    _appInBackground = value;

    if (value) {
      _lastBackgroundAt = DateTime.now();
      _monitorFailureCount = 0;
    } else {
      _lastResumeAt = DateTime.now();
      _monitorFailureCount = 0;
    }

    _startConnectionMonitor();
    _notifyStateChanged();
  }

  void _startConnectionMonitor() {
    _monitorTimer?.cancel();

    _monitorTimer = Timer.periodic(
      _appInBackground
          ? _backgroundMonitorInterval
          : _foregroundMonitorInterval,
      (_) async {
        if (_monitorCheckInProgress) return;
        if (!_connected) return;
        if (_activeOperations > 0) return;

        final host = _connectedHost;
        final client = _client;

        if (host == null || client == null) {
          _markDisconnected();
          return;
        }

        if (_appInBackground) {
          if (!_isClientStillUsable(client)) {
            if (!_isWithinBackgroundGracePeriod()) {
              _markDisconnected();
              unawaited(_cleanupClient(client));
            }
          }
          return;
        }

        if (!_isClientStillUsable(client)) {
          if (_shouldAvoidDisconnectingRightNow()) {
            return;
          }

          _markDisconnected();
          unawaited(_cleanupClient(client));
          return;
        }

        _monitorCheckInProgress = true;

        try {
          final open = await isPortOpen(
            host,
            timeout: const Duration(milliseconds: 800),
          );

          if (open) {
            _monitorFailureCount = 0;
            return;
          }

          _monitorFailureCount += 1;

          if (_shouldAvoidDisconnectingRightNow()) {
            return;
          }

          if (_monitorFailureCount >= _maxMonitorFailuresBeforeDisconnect) {
            _markDisconnected();
            unawaited(_cleanupClient(client));
          }
        } catch (_) {
          _monitorFailureCount += 1;

          if (_shouldAvoidDisconnectingRightNow()) {
            return;
          }

          if (_monitorFailureCount >= _maxMonitorFailuresBeforeDisconnect) {
            _markDisconnected();
            unawaited(_cleanupClient(client));
          }
        } finally {
          _monitorCheckInProgress = false;
        }
      },
    );
  }

  Future<ConnectionResult> connect({
    required String name,
    required String host,
    required String username,
    required String password,
  }) async {
    await disconnect(stopForegroundService: false);

    try {
      final socket = await _connectSshSocket(host);

      final client = SSHClient(
        socket,
        username: username,
        onPasswordRequest: () => password,
        keepAliveInterval: const Duration(seconds: 10),
      );

      final result = await client.run('echo connected');
      final output = utf8.decode(result).trim();

      _lastHost = host;
      _lastName = name;
      _lastUsername = username;
      _lastPassword = password;

      _setConnected(client: client, host: host, name: name);

      unawaited(syncForegroundConnection());

      return ConnectionResult(
        success: true,
        message: output.isEmpty ? 'Connected successfully.' : output,
      );
    } catch (e) {
      await disconnect();

      if (_isIosNoRouteToHost(e)) {
        return const ConnectionResult(
          success: false,
          message:
              'Unable to reach your MiSTer. Make sure MiSTer Companion '
              'has Local Network access enabled in iOS Settings and that your '
              'iPhone and MiSTer are on the same network.',
        );
      }

      return ConnectionResult(success: false, message: 'Connection failed: $e');
    }
  }

  Future<void> disconnect({bool stopForegroundService = true}) async {
    final client = _client;
    _markDisconnected(stopForegroundService: false);
    await _cleanupClient(client);

    if (stopForegroundService) {
      await ForegroundConnectionService.instance.stop();
    }
  }

  Future<void> syncForegroundConnection() async {
    final host = _connectedHost ?? _lastHost;
    final name = _connectedName ?? _lastName;
    final username = _lastUsername;
    final password = _lastPassword;

    if (!_connected ||
        host == null ||
        name == null ||
        username == null ||
        password == null) {
      return;
    }

    await ForegroundConnectionService.instance.syncConnectedSession(
      host: host,
      name: name,
      username: username,
      password: password,
    );
  }

  Future<ConnectionResult> runCommand(String command) async {
    return _runTrackedOperation(() async {
      final client = _requireUsableClient();

      if (client == null) {
        return const ConnectionResult(
          success: false,
          message: 'No active connection.',
        );
      }

      try {
        final result = await client.run(command);
        final output = utf8.decode(result).trim();

        return ConnectionResult(success: true, message: output);
      } catch (e) {
        _handleClientError(e, client);

        return ConnectionResult(success: false, message: 'Command failed: $e');
      }
    });
  }

  Future<StreamedCommandResult> runCommandStream({
    required String command,
    void Function(String line)? onStdoutLine,
    void Function(String line)? onStderrLine,
    void Function(String chunk)? onStdoutChunk,
    void Function(String chunk)? onStderrChunk,
  }) async {
    return _runTrackedOperation(() async {
      final client = _requireUsableClient();

      if (client == null) {
        return const StreamedCommandResult(
          success: false,
          output: '',
          error: 'No active connection.',
        );
      }

      final stdoutBuffer = StringBuffer();
      final stderrBuffer = StringBuffer();
      final stdoutLineBuffer = StringBuffer();
      final stderrLineBuffer = StringBuffer();

      void emitLines(
        String chunk,
        StringBuffer lineBuffer,
        void Function(String line)? callback,
      ) {
        lineBuffer.write(chunk);

        var text = lineBuffer.toString();
        var newlineIndex = text.indexOf('\n');

        while (newlineIndex != -1) {
          final line = text.substring(0, newlineIndex).replaceAll('\r', '');
          callback?.call(line);
          text = text.substring(newlineIndex + 1);
          newlineIndex = text.indexOf('\n');
        }

        lineBuffer
          ..clear()
          ..write(text);
      }

      try {
        final session = await client.execute(command);

        final stdoutDone = Completer<void>();
        final stderrDone = Completer<void>();

        late final StreamSubscription<List<int>> stdoutSub;
        late final StreamSubscription<List<int>> stderrSub;

        stdoutSub = session.stdout.listen(
          (data) {
            final chunk = utf8.decode(data, allowMalformed: true);
            stdoutBuffer.write(chunk);
            onStdoutChunk?.call(chunk);
            emitLines(chunk, stdoutLineBuffer, onStdoutLine);
          },
          onError: (error) {
            if (!stdoutDone.isCompleted) {
              stdoutDone.completeError(error);
            }
          },
          onDone: () {
            if (!stdoutDone.isCompleted) {
              stdoutDone.complete();
            }
          },
          cancelOnError: false,
        );

        stderrSub = session.stderr.listen(
          (data) {
            final chunk = utf8.decode(data, allowMalformed: true);
            stderrBuffer.write(chunk);
            onStderrChunk?.call(chunk);
            emitLines(chunk, stderrLineBuffer, onStderrLine);
          },
          onError: (error) {
            if (!stderrDone.isCompleted) {
              stderrDone.completeError(error);
            }
          },
          onDone: () {
            if (!stderrDone.isCompleted) {
              stderrDone.complete();
            }
          },
          cancelOnError: false,
        );

        await session.done;
        await stdoutDone.future;
        await stderrDone.future;

        await stdoutSub.cancel();
        await stderrSub.cancel();

        if (stdoutLineBuffer.isNotEmpty) {
          final tail = stdoutLineBuffer
              .toString()
              .replaceAll('\r', '')
              .trimRight();
          if (tail.isNotEmpty) {
            onStdoutLine?.call(tail);
          }
        }

        if (stderrLineBuffer.isNotEmpty) {
          final tail = stderrLineBuffer
              .toString()
              .replaceAll('\r', '')
              .trimRight();
          if (tail.isNotEmpty) {
            onStderrLine?.call(tail);
          }
        }

        final exitCode = session.exitCode;
        final exitSignal = session.exitSignal;

        return StreamedCommandResult(
          success: exitCode == 0,
          output: stdoutBuffer.toString().trim(),
          error: stderrBuffer.toString().trim().isNotEmpty
              ? stderrBuffer.toString().trim()
              : (exitCode == null && exitSignal != null
                    ? 'Process ended with signal: ${exitSignal.signalName}'
                    : ''),
        );
      } catch (e) {
        _handleClientError(e, client);

        return StreamedCommandResult(
          success: false,
          output: stdoutBuffer.toString().trim(),
          error: stderrBuffer.isNotEmpty
              ? stderrBuffer.toString().trim()
              : 'Command stream failed: $e',
        );
      }
    });
  }

  Future<ConnectionResult> reboot() async {
    return _runTrackedOperation(() async {
      final client = _requireUsableClient();

      if (client == null) {
        return const ConnectionResult(
          success: false,
          message: 'No active connection.',
        );
      }

      try {
        await client.run('nohup /sbin/reboot >/dev/null 2>&1 &');
        _markDisconnected();
        unawaited(_cleanupClient(client));

        return const ConnectionResult(
          success: true,
          message: 'Reboot command sent.',
        );
      } catch (e) {
        _handleClientError(e, client);

        return ConnectionResult(success: false, message: 'Reboot failed: $e');
      }
    });
  }

  Future<ConnectionResult> uploadFile({
    required String localPath,
    required String remotePath,
    bool createDirectories = true,
  }) async {
    return _runTrackedOperation(() async {
      final localFile = File(localPath);

      if (!await localFile.exists()) {
        return ConnectionResult(
          success: false,
          message: 'Local file not found: $localPath',
        );
      }

      SSHClient? jobClient;
      dynamic sftp;

      try {
        jobClient = await _openJobClient();

        if (jobClient == null) {
          return const ConnectionResult(
            success: false,
            message: 'No active connection.',
          );
        }

        if (createDirectories) {
          final mkdirResult = await _ensureRemoteDirectoryOnClient(
            jobClient,
            remotePath,
          );

          if (!mkdirResult.success) {
            return mkdirResult;
          }
        }

        sftp = await jobClient.sftp();

        final remoteFile = await sftp.open(
          remotePath,
          mode:
              SftpFileOpenMode.create |
              SftpFileOpenMode.truncate |
              SftpFileOpenMode.write,
        );

        try {
          await remoteFile.write(
            localFile.openRead().map((chunk) => Uint8List.fromList(chunk)),
          );
        } finally {
          try {
            await remoteFile.close();
          } catch (_) {}
        }

        return ConnectionResult(
          success: true,
          message: 'Uploaded to $remotePath',
        );
      } catch (e) {
        return ConnectionResult(success: false, message: 'Upload failed: $e');
      } finally {
        await _closeSftpSafely(sftp);
        await _cleanupClient(jobClient);
      }
    });
  }

  Future<ConnectionResult> uploadBytes({
    required List<int> bytes,
    required String remotePath,
    bool createDirectories = true,
  }) async {
    return _runTrackedOperation(() async {
      SSHClient? jobClient;
      dynamic sftp;

      try {
        jobClient = await _openJobClient();

        if (jobClient == null) {
          return const ConnectionResult(
            success: false,
            message: 'No active connection.',
          );
        }

        if (createDirectories) {
          final mkdirResult = await _ensureRemoteDirectoryOnClient(
            jobClient,
            remotePath,
          );

          if (!mkdirResult.success) {
            return mkdirResult;
          }
        }

        sftp = await jobClient.sftp();

        final remoteFile = await sftp.open(
          remotePath,
          mode:
              SftpFileOpenMode.create |
              SftpFileOpenMode.truncate |
              SftpFileOpenMode.write,
        );

        try {
          await remoteFile.writeBytes(Uint8List.fromList(bytes));
        } finally {
          try {
            await remoteFile.close();
          } catch (_) {}
        }

        return ConnectionResult(
          success: true,
          message: 'Uploaded to $remotePath',
        );
      } catch (e) {
        return ConnectionResult(success: false, message: 'Upload failed: $e');
      } finally {
        await _closeSftpSafely(sftp);
        await _cleanupClient(jobClient);
      }
    });
  }

  Future<BatchUploadResult> uploadBytesBatch({
    required List<BatchUploadItem> items,
    bool createDirectories = true,
  }) async {
    return _runTrackedOperation(() async {
      if (items.isEmpty) {
        return const BatchUploadResult(
          uploadedCount: 0,
          failedPaths: <String>[],
          errors: <String>[],
        );
      }

      SSHClient? jobClient;
      dynamic sftp;

      int uploadedCount = 0;
      final failedPaths = <String>[];
      final errors = <String>[];

      try {
        jobClient = await _openJobClient();

        if (jobClient == null) {
          return const BatchUploadResult(
            uploadedCount: 0,
            failedPaths: <String>[],
            errors: <String>['No active connection.'],
          );
        }

        if (createDirectories) {
          final seenDirs = <String>{};

          for (final item in items) {
            final remoteDir = _dirname(item.remotePath);

            if (remoteDir.isEmpty ||
                remoteDir == '/' ||
                seenDirs.contains(remoteDir)) {
              continue;
            }

            seenDirs.add(remoteDir);

            try {
              await jobClient.run('mkdir -p ${_quote(remoteDir)}');
            } catch (e) {
              failedPaths.add(item.remotePath);
              errors.add(
                'Could not create remote directory for ${item.remotePath}: $e',
              );
            }
          }

          if (errors.isNotEmpty && failedPaths.length == items.length) {
            return BatchUploadResult(
              uploadedCount: 0,
              failedPaths: failedPaths,
              errors: errors,
            );
          }
        }

        sftp = await jobClient.sftp();

        for (final item in items) {
          if (failedPaths.contains(item.remotePath)) {
            continue;
          }

          dynamic remoteFile;

          try {
            remoteFile = await sftp.open(
              item.remotePath,
              mode:
                  SftpFileOpenMode.create |
                  SftpFileOpenMode.truncate |
                  SftpFileOpenMode.write,
            );

            await remoteFile.writeBytes(Uint8List.fromList(item.bytes));
            uploadedCount += 1;
          } catch (e) {
            failedPaths.add(item.remotePath);
            errors.add('Upload failed for ${item.remotePath}: $e');
          } finally {
            try {
              await remoteFile?.close();
            } catch (_) {}
          }
        }

        return BatchUploadResult(
          uploadedCount: uploadedCount,
          failedPaths: failedPaths,
          errors: errors,
        );
      } catch (e) {
        return BatchUploadResult(
          uploadedCount: uploadedCount,
          failedPaths: failedPaths.isNotEmpty
              ? failedPaths
              : items.map((item) => item.remotePath).toList(),
          errors: <String>['Batch upload failed: $e'],
        );
      } finally {
        await _closeSftpSafely(sftp);
        await _cleanupClient(jobClient);
      }
    });
  }

  Future<ConnectionResult> uploadText({
    required String text,
    required String remotePath,
    bool createDirectories = true,
  }) {
    return uploadBytes(
      bytes: utf8.encode(text),
      remotePath: remotePath,
      createDirectories: createDirectories,
    );
  }

  Future<ConnectionResult> removeRemoteFile(String remotePath) async {
    return _runTrackedOperation(() async {
      final client = _requireUsableClient();

      if (client == null) {
        return const ConnectionResult(
          success: false,
          message: 'No active connection.',
        );
      }

      dynamic sftp;

      try {
        sftp = await client.sftp();
        await sftp.remove(remotePath);

        return ConnectionResult(success: true, message: 'Removed $remotePath');
      } catch (e) {
        _handleClientError(e, client);
        return ConnectionResult(success: false, message: 'Remove failed: $e');
      } finally {
        await _closeSftpSafely(sftp);
      }
    });
  }

  Future<Uint8List?> readRemoteBytes(String remotePath) async {
    return _runTrackedOperation(() async {
      final client = _requireUsableClient();

      if (client == null) {
        return null;
      }

      dynamic sftp;

      try {
        sftp = await client.sftp();
        final remoteFile = await sftp.open(
          remotePath,
          mode: SftpFileOpenMode.read,
        );

        try {
          final chunks = <int>[];
          await for (final chunk in remoteFile.read()) {
            chunks.addAll(chunk);
          }
          return Uint8List.fromList(chunks);
        } finally {
          try {
            await remoteFile.close();
          } catch (_) {}
        }
      } catch (e) {
        _handleClientError(e, client);
        return null;
      } finally {
        await _closeSftpSafely(sftp);
      }
    });
  }

  Future<List<String>> listRemoteFiles(
    String remoteDirectory, {
    List<String>? allowedExtensions,
  }) async {
    return _runTrackedOperation(() async {
      final client = _requireUsableClient();

      if (client == null) {
        return const <String>[];
      }

      dynamic sftp;

      try {
        sftp = await client.sftp();
        final entries = await sftp.listdir(remoteDirectory);

        final normalizedExtensions = allowedExtensions
            ?.map((e) => e.toLowerCase())
            .toList();

        final results = <String>[];

        for (final entry in entries) {
          final name = entry.filename;
          if (name == '.' || name == '..') continue;

          final lowerName = name.toLowerCase();

          if (normalizedExtensions != null &&
              normalizedExtensions.isNotEmpty &&
              !normalizedExtensions.any(lowerName.endsWith)) {
            continue;
          }

          results.add('$remoteDirectory/$name');
        }

        results.sort();
        return results;
      } catch (e) {
        _handleClientError(e, client);
        return const <String>[];
      } finally {
        await _closeSftpSafely(sftp);
      }
    });
  }

  String _dirname(String path) {
    final normalized = path.replaceAll('\\', '/').trim();
    if (normalized.isEmpty || normalized == '/') {
      return '';
    }

    final lastSlash = normalized.lastIndexOf('/');
    if (lastSlash <= 0) {
      return '';
    }

    return normalized.substring(0, lastSlash);
  }

  Future<bool> isPortOpen(
    String host, {
    int port = 22,
    Duration timeout = const Duration(milliseconds: 800),
  }) async {
    Socket? socket;

    try {
      socket = await Socket.connect(host, port, timeout: timeout);
      return true;
    } catch (_) {
      return false;
    } finally {
      try {
        socket?.destroy();
      } catch (_) {}
    }
  }

  Future<ConnectionResult> validateOrReconnect() async {
    final client = _client;

    if (_isClientStillUsable(client)) {
      try {
        await client!.run('true').timeout(const Duration(seconds: 3));
        await syncForegroundConnection();
        return const ConnectionResult(
          success: true,
          message: 'Connection restored.',
        );
      } catch (_) {
        await _cleanupClient(client);
        _markDisconnected();
      }
    } else {
      await _cleanupClient(client);
      _markDisconnected();
    }

    return reconnectLastConnection();
  }

  Future<ConnectionResult> reconnectLastConnection() async {
    if (_lastHost == null || _lastName == null) {
      return const ConnectionResult(
        success: false,
        message: 'No previous connection available.',
      );
    }

    if (_lastUsername == null || _lastPassword == null) {
      return const ConnectionResult(
        success: false,
        message: 'Missing saved credentials for reconnect.',
      );
    }

    return connect(
      name: _lastName!,
      host: _lastHost!,
      username: _lastUsername!,
      password: _lastPassword!,
    );
  }

  Future<void> dispose() async {
    _monitorTimer?.cancel();
    await disconnect();
    await _stateController.close();
  }
}
