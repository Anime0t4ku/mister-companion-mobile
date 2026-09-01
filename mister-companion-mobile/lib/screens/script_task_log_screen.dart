import 'package:flutter/material.dart';

import '../services/connection_service.dart';
import '../services/foreground_connection_service.dart';

typedef ScriptTaskRunner = Future<StreamedCommandResult> Function(
  void Function(String line) onLogLine,
);

class ScriptTaskLogScreen extends StatefulWidget {
  final String title;
  final String runningLabel;
  final String completedLabel;
  final ScriptTaskRunner taskRunner;

  final bool allowReconnectAfterDisconnect;
  final String reconnectingLabel;
  final String reconnectedLabel;
  final String reconnectFailedLabel;
  final int maxReconnectAttempts;
  final Duration reconnectInitialDelay;
  final Duration reconnectRetryDelay;

  const ScriptTaskLogScreen({
    super.key,
    required this.title,
    required this.runningLabel,
    required this.completedLabel,
    required this.taskRunner,
    this.allowReconnectAfterDisconnect = false,
    this.reconnectingLabel = 'Connection lost, trying to reconnect...',
    this.reconnectedLabel = 'MiSTer reconnected.',
    this.reconnectFailedLabel = 'MiSTer did not reconnect automatically.',
    this.maxReconnectAttempts = 24,
    this.reconnectInitialDelay = const Duration(seconds: 3),
    this.reconnectRetryDelay = const Duration(seconds: 2),
  });

  @override
  State<ScriptTaskLogScreen> createState() => _ScriptTaskLogScreenState();
}

class _ScriptTaskLogScreenState extends State<ScriptTaskLogScreen> {
  final ConnectionService _connectionService = ConnectionService.instance;

  final List<String> _logLines = [];
  final ScrollController _scrollController = ScrollController();

  bool _isRunning = true;
  bool _success = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _runTask();
  }

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  void _appendLine(String line) {
    if (!mounted) return;

    setState(() {
      _logLines.add(line);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) return;

      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    });
  }

  Future<bool> _attemptReconnect() async {
    final host = _connectionService.lastHost;

    if (host == null || host.isEmpty) {
      _appendLine('No previous connection available for reconnect.');
      return false;
    }

    _appendLine(widget.reconnectingLabel);

    await Future.delayed(widget.reconnectInitialDelay);

    for (int attempt = 1; attempt <= widget.maxReconnectAttempts; attempt++) {
      if (!mounted) {
        return false;
      }

      final portOpen = await _connectionService.isPortOpen(
        host,
        timeout: const Duration(milliseconds: 1200),
      );

      if (portOpen) {
        final reconnectResult =
            await _connectionService.reconnectLastConnection();

        if (reconnectResult.success) {
          _appendLine(widget.reconnectedLabel);
          return true;
        }

        if (reconnectResult.message.trim().isNotEmpty) {
          _appendLine(reconnectResult.message.trim());
        }
      }

      _appendLine(
        'Reconnect attempt $attempt/${widget.maxReconnectAttempts} failed.',
      );

      if (attempt < widget.maxReconnectAttempts) {
        await Future.delayed(widget.reconnectRetryDelay);
      }
    }

    _appendLine(widget.reconnectFailedLabel);
    return false;
  }

  void _appendUniqueLinesFromBlock(String text) {
    final trimmedBlock = text.trim();
    if (trimmedBlock.isEmpty) {
      return;
    }

    for (final line in trimmedBlock.split('\n')) {
      final trimmed = line.trimRight();
      if (trimmed.isNotEmpty && !_logLines.contains(trimmed)) {
        _appendLine(trimmed);
      }
    }
  }

  bool _looksLikeConnectionLoss(StreamedCommandResult result) {
    final combined = '${result.output}\n${result.error}'.toLowerCase();

    return combined.contains('no active connection') ||
        combined.contains('transport is closed') ||
        combined.contains('connection closed') ||
        combined.contains('connection reset') ||
        combined.contains('broken pipe') ||
        combined.contains('socket') ||
        combined.contains('sshstateerror');
  }

  String _extractErrorText(StreamedCommandResult result) {
    if (result.error.trim().isNotEmpty) {
      return result.error.trim();
    }

    if (result.output.trim().isNotEmpty) {
      return result.output.trim();
    }

    return 'Task failed.';
  }

  Future<void> _runTask() async {
    await ForegroundConnectionService.instance.showTaskStatus(
      widget.runningLabel,
    );

    try {
      _appendLine(widget.runningLabel);

      final result = await widget.taskRunner((line) {
        final trimmed = line.trimRight();
        if (trimmed.isNotEmpty) {
          _appendLine(trimmed);
        }
      });

      if (!mounted) return;

      _appendUniqueLinesFromBlock(result.output);
      _appendUniqueLinesFromBlock(result.error);

      bool success = result.success;
      String? errorText = success ? null : _extractErrorText(result);

      final lostConnection =
          !_connectionService.isConnected || _looksLikeConnectionLoss(result);

      if (!success && widget.allowReconnectAfterDisconnect && lostConnection) {
        final reconnected = await _attemptReconnect();
        if (!mounted) return;

        if (reconnected) {
          success = true;
          errorText = null;
        }
      }

      setState(() {
        _isRunning = false;
        _success = success;
        _errorText = errorText;
      });

      if (success) {
        _appendLine(widget.completedLabel);
      } else if ((_errorText ?? '').isNotEmpty) {
        _appendLine(_errorText!);
      }
    } catch (e) {
      bool success = false;
      String errorText = 'Task failed: $e';

      final errorLower = e.toString().toLowerCase();
      final lostConnection = !_connectionService.isConnected ||
          errorLower.contains('no active connection') ||
          errorLower.contains('transport is closed') ||
          errorLower.contains('connection closed') ||
          errorLower.contains('connection reset') ||
          errorLower.contains('broken pipe') ||
          errorLower.contains('socket') ||
          errorLower.contains('sshstateerror');

      if (widget.allowReconnectAfterDisconnect && lostConnection) {
        final reconnected = await _attemptReconnect();
        if (!mounted) return;

        if (reconnected) {
          success = true;
          errorText = '';
        }
      }

      if (!mounted) return;

      setState(() {
        _isRunning = false;
        _success = success;
        _errorText = success ? null : errorText;
      });

      if (success) {
        _appendLine(widget.completedLabel);
      } else if (errorText.trim().isNotEmpty) {
        _appendLine(errorText);
      }
    } finally {
      final connectedName = _connectionService.connectedName;
      if (_connectionService.isConnected && connectedName != null) {
        await ForegroundConnectionService.instance.restoreConnectedStatus(
          name: connectedName,
        );
      } else {
        await ForegroundConnectionService.instance.stop();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusText = _isRunning
        ? 'Running'
        : _success
            ? 'Completed'
            : 'Failed';

    final isLandscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final outerPadding = isLandscape ? 8.0 : 16.0;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
      ),
      body: Column(
        children: [
          Card(
            margin: EdgeInsets.all(outerPadding),
            child: ListTile(
              dense: isLandscape,
              visualDensity: isLandscape ? VisualDensity.compact : null,
              leading: _isRunning
                  ? const SizedBox(
                      width: 24,
                      height: 24,
                      child: CircularProgressIndicator(strokeWidth: 3),
                    )
                  : Icon(
                      _success ? Icons.check_circle : Icons.error,
                    ),
              title: Text(widget.title),
              subtitle: Text(statusText),
            ),
          ),
          Expanded(
            child: Container(
              width: double.infinity,
              margin: EdgeInsets.fromLTRB(outerPadding, 0, outerPadding, outerPadding),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                border: Border.all(color: Theme.of(context).dividerColor),
                borderRadius: BorderRadius.circular(12),
              ),
              child: _logLines.isEmpty
                  ? const Center(
                      child: Text('No output yet.'),
                    )
                  : ListView.builder(
                      controller: _scrollController,
                      itemCount: _logLines.length,
                      itemBuilder: (context, index) {
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: SelectableText(_logLines[index]),
                        );
                      },
                    ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.fromLTRB(outerPadding, 0, outerPadding, outerPadding),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _isRunning
                      ? null
                      : () => Navigator.of(context).pop(_success),
                  child: const Text('Close'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}