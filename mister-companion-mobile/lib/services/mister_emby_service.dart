import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';

import 'connection_service.dart';

String validateEmbyServer(String value) {
  value = value.trim().replaceFirst(RegExp(r'/+$'), '');
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      uri.hasFragment ||
      !RegExp(r'^[A-Za-z0-9:/._%?=&+@\[\]~-]+$').hasMatch(value)) {
    throw const FormatException(
      'Enter an HTTP or HTTPS server URL, for example http://192.168.1.10:8096.',
    );
  }
  if (uri.port < 1 || uri.port > 65535)
    throw const FormatException('Enter a valid server port.');
  return value;
}

String updateEmbyConfig(String previous, String server) {
  server = validateEmbyServer(server);
  final line = "SERVER='$server'";
  final pattern = RegExp(r'^SERVER=.*$', multiLine: true);
  return pattern.hasMatch(previous)
      ? previous.replaceAll(pattern, line)
      : '$previous${previous.isNotEmpty && !previous.endsWith('\n') ? '\n' : ''}$line\n';
}

class MisterEmbyService {
  MisterEmbyService(this.connection);
  final ConnectionService connection;
  static const path = '/media/fat/misteremby/emby.conf';
  Future<String> read() => connection.withSftp((sftp) async {
    try {
      final file = await sftp.open(path);
      try {
        return utf8.decode(await file.readBytes());
      } finally {
        await file.close();
      }
    } on SftpStatusError catch (e) {
      if (e.code == 2) return '';
      rethrow;
    }
  });
  Future<void> save(String previous, String server) =>
      connection.withSftp((sftp) async {
        final text = updateEmbyConfig(previous, server);
        final out = await sftp.open(
          path,
          mode:
              SftpFileOpenMode.create |
              SftpFileOpenMode.write |
              SftpFileOpenMode.truncate,
        );
        try {
          await out.writeBytes(Uint8List.fromList(utf8.encode(text)));
        } finally {
          await out.close();
        }
      });
}
