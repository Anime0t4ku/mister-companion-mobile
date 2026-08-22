import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

class ZaparooException implements Exception {
  const ZaparooException(this.message);
  final String message;
  @override
  String toString() => message;
}

class ZaparooPairingRequired extends ZaparooException {
  const ZaparooPairingRequired()
      : super('Zaparoo pairing is required before this MiSTer can accept remote commands.');
}

class ZaparooPairingCredentials {
  const ZaparooPairingCredentials({
    required this.authToken,
    required this.pairingKey,
    this.clientId = '',
  });

  final String authToken;
  final Uint8List pairingKey;
  final String clientId;

  String encode() => jsonEncode({
        'auth_token': authToken,
        'pairing_key': base64Encode(pairingKey),
        'client_id': clientId,
      });

  static ZaparooPairingCredentials decode(String raw) {
    final value = jsonDecode(raw);
    if (value is! Map) throw const FormatException();
    final token = (value['auth_token'] ?? '').toString().trim();
    final key = base64Decode((value['pairing_key'] ?? '').toString());
    if (token.isEmpty || key.length != 32) throw const FormatException();
    return ZaparooPairingCredentials(
      authToken: token,
      pairingKey: Uint8List.fromList(key),
      clientId: (value['client_id'] ?? '').toString().trim(),
    );
  }
}

class ZaparooService {
  ZaparooService({
    http.Client? httpClient,
    FlutterSecureStorage? secureStorage,
  })  : _httpClient = httpClient ?? http.Client(),
        _secureStorage = secureStorage ?? const FlutterSecureStorage();

  static const String clientName = 'MiSTer Companion';
  static const String _credentialPrefix = 'zaparoo_pairing_';

  final http.Client _httpClient;
  final FlutterSecureStorage _secureStorage;

  String _credentialKey(String host) =>
      '$_credentialPrefix${base64Url.encode(utf8.encode(host.trim().toLowerCase()))}';

  Future<ZaparooPairingCredentials?> credentials(String host) async {
    final cleanHost = host.trim();
    if (cleanHost.isEmpty) return null;
    try {
      final raw = await _secureStorage.read(key: _credentialKey(cleanHost));
      return raw == null ? null : ZaparooPairingCredentials.decode(raw);
    } catch (_) {
      return null;
    }
  }

  Future<bool> isPaired(String host) async => await credentials(host) != null;

  Future<void> removePairing(String host) async {
    if (host.trim().isEmpty) return;
    await _secureStorage.delete(key: _credentialKey(host));
  }

  Future<ZaparooPairingCredentials> pair(String host, String pin) async {
    final cleanHost = host.trim();
    final cleanPin = pin.trim();
    if (cleanHost.isEmpty) throw const ZaparooException('No MiSTer IP is available.');
    if (!RegExp(r'^\d{6}$').hasMatch(cleanPin)) {
      throw const ZaparooException('The Zaparoo pairing PIN must contain exactly 6 digits.');
    }

    final pake = _PakeClient(Uint8List.fromList(ascii.encode(cleanPin)));
    final messageA = pake.wireBytes();
    final start = await _postPairing(
      Uri.parse('http://$cleanHost:7497/api/pair/start'),
      {'pake': base64Encode(messageA), 'name': clientName},
    );
    final sessionId = (start['session'] ?? '').toString().trim();
    Uint8List messageB;
    try {
      messageB = base64Decode((start['pake'] ?? '').toString());
    } catch (_) {
      throw const ZaparooException('Zaparoo returned an invalid PAKE response.');
    }
    if (sessionId.isEmpty || messageB.isEmpty) {
      throw const ZaparooException('Zaparoo returned an incomplete pairing response.');
    }

    final sessionKey = await pake.update(messageB);
    final prk = await _hkdfExtract(sessionKey, Uint8List.fromList([...messageA, ...messageB]));
    final confirmKeyA = await _hkdfExpand(prk, utf8.encode('zaparoo-confirm-A'), 32);
    final confirmKeyB = await _hkdfExpand(prk, utf8.encode('zaparoo-confirm-B'), 32);
    final pairingKey = await _hkdfExpand(prk, utf8.encode('zaparoo-pairing-v1'), 32);
    final clientConfirm = await _hmac(
      confirmKeyA,
      _confirmTranscript('client', clientName, messageA, messageB),
    );

    await Future<void>.delayed(const Duration(milliseconds: 1100));
    final finish = await _postPairing(
      Uri.parse('http://$cleanHost:7497/api/pair/finish'),
      {'session': sessionId, 'confirm': base64Encode(clientConfirm)},
    );
    final authToken = (finish['authToken'] ?? '').toString().trim();
    final clientId = (finish['clientId'] ?? '').toString().trim();
    Uint8List serverConfirm;
    try {
      serverConfirm = base64Decode((finish['confirm'] ?? '').toString());
    } catch (_) {
      throw const ZaparooException('Zaparoo returned an invalid pairing confirmation.');
    }
    final expected = await _hmac(
      confirmKeyB,
      _confirmTranscript('server', clientName, messageA, messageB),
    );
    if (!_constantTimeEquals(serverConfirm, expected)) {
      throw const ZaparooException('Zaparoo pairing confirmation could not be verified.');
    }
    if (authToken.isEmpty) {
      throw const ZaparooException('Zaparoo did not return an authentication token.');
    }

    final result = ZaparooPairingCredentials(
      authToken: authToken,
      pairingKey: pairingKey,
      clientId: clientId,
    );
    try {
      await _secureStorage.write(key: _credentialKey(cleanHost), value: result.encode());
    } catch (_) {
      throw const ZaparooException(
        'Pairing succeeded, but the credential could not be saved securely.',
      );
    }
    return result;
  }

  Future<Map<String, dynamic>> _postPairing(
    Uri uri,
    Map<String, dynamic> payload,
  ) async {
    late http.Response response;
    try {
      response = await _httpClient
          .post(uri, headers: const {'Content-Type': 'application/json'}, body: jsonEncode(payload))
          .timeout(const Duration(seconds: 8));
    } catch (error) {
      throw ZaparooException('Could not contact Zaparoo for pairing: $error');
    }
    if (response.statusCode >= 400) {
      throw ZaparooException(switch (response.statusCode) {
        400 => 'Zaparoo rejected the pairing request.',
        401 => 'The Zaparoo pairing PIN is incorrect.',
        403 => 'Zaparoo cannot accept another pairing or the pairing attempts were exhausted.',
        404 => 'The Zaparoo pairing session is no longer available.',
        410 => 'The Zaparoo pairing PIN has expired. Generate a new PIN and try again.',
        429 => 'Zaparoo pairing was rate-limited. Wait a moment and try again.',
        _ => 'Zaparoo pairing failed with HTTP status ${response.statusCode}.',
      });
    }
    try {
      final decoded = jsonDecode(response.body);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
    } catch (_) {
      throw const ZaparooException('Zaparoo returned an invalid pairing response.');
    }
  }

  Future<Map<String, dynamic>> send(
    String host,
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final cleanHost = host.trim();
    if (cleanHost.isEmpty) throw const ZaparooException('No MiSTer IP is available.');
    final saved = await credentials(cleanHost);
    if (saved != null) {
      Map<String, dynamic>? encrypted;
      try {
        encrypted = await _sendEncrypted(cleanHost, payload, saved, timeout);
      } catch (_) {
        // Probe the unencrypted endpoint below. Older Zaparoo versions and
        // disabled PIN protection still support the normal JSON-RPC channel.
      }
      if (encrypted != null) {
        final error = _responseError(encrypted);
        if (error == null) return encrypted;
        if (error.$1 != -32001 && error.$1 != -32002) {
          throw ZaparooException(error.$2);
        }
      }
    }

    final plain = await _sendPlain(cleanHost, payload, timeout);
    final error = _responseError(plain);
    if (error != null) {
      if (error.$1 == -32002) throw const ZaparooPairingRequired();
      throw ZaparooException(error.$2);
    }
    return plain;
  }

  Future<void> runCommand(String host, String command) async {
    if (command.trim().isEmpty) throw const ZaparooException('Command is required.');
    await send(host, {
      'jsonrpc': '2.0',
      'method': 'run',
      'params': command,
      'id': 1,
    });
  }

  Future<Map<String, dynamic>> activeMedia(String host) async {
    final response = await send(
      host,
      {
        'jsonrpc': '2.0',
        'method': 'media.active',
        'params': {'slot': 'primary'},
        'id': 'mister-companion-now-playing',
      },
      timeout: const Duration(seconds: 3),
    );
    final result = response['result'];
    return result is Map ? Map<String, dynamic>.from(result) : <String, dynamic>{};
  }

  (int?, String)? _responseError(Map<String, dynamic> response) {
    final error = response['error'];
    if (error == null) return null;
    if (error is Map) {
      return (int.tryParse((error['code'] ?? '').toString()), (error['message'] ?? error).toString());
    }
    return (null, error.toString());
  }

  Future<Map<String, dynamic>> _sendPlain(
    String host,
    Map<String, dynamic> payload,
    Duration timeout,
  ) async {
    WebSocket? socket;
    try {
      socket = await WebSocket.connect('ws://$host:7497/api/v0.1').timeout(timeout);
      socket.add(jsonEncode(payload));
      return _decodeSocketResponse(await socket.first.timeout(timeout));
    } catch (error) {
      if (error is ZaparooException) rethrow;
      throw ZaparooException(error.toString());
    } finally {
      await socket?.close();
    }
  }

  Future<Map<String, dynamic>> _sendEncrypted(
    String host,
    Map<String, dynamic> payload,
    ZaparooPairingCredentials saved,
    Duration timeout,
  ) async {
    final session = await _EncryptedSession.create(saved);
    WebSocket? socket;
    try {
      socket = await WebSocket.connect('ws://$host:7497/api/v0.1').timeout(timeout);
      socket.add(jsonEncode(await session.encrypt(payload)));
      final response = _decodeSocketResponse(await socket.first.timeout(timeout));
      if (response['error'] != null && response['e'] == null) return response;
      return await session.decrypt(response);
    } finally {
      await socket?.close();
    }
  }

  Map<String, dynamic> _decodeSocketResponse(dynamic raw) {
    try {
      final text = raw is String ? raw : utf8.decode(raw as List<int>);
      final decoded = jsonDecode(text);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
    } catch (_) {}
    throw const ZaparooException('Zaparoo returned an invalid response.');
  }
}

class _EncryptedSession {
  _EncryptedSession({
    required this.credentials,
    required this.salt,
    required this.c2sKey,
    required this.s2cKey,
    required this.c2sNonce,
    required this.s2cNonce,
  });

  final ZaparooPairingCredentials credentials;
  final Uint8List salt;
  final Uint8List c2sKey;
  final Uint8List s2cKey;
  final Uint8List c2sNonce;
  final Uint8List s2cNonce;
  int sendCounter = 0;
  int receiveCounter = 0;

  static Future<_EncryptedSession> create(ZaparooPairingCredentials credentials) async {
    final salt = _randomBytes(16);
    final prk = await _hkdfExtract(credentials.pairingKey, salt);
    return _EncryptedSession(
      credentials: credentials,
      salt: salt,
      c2sKey: await _hkdfExpand(prk, utf8.encode('zaparoo-c2s-v1'), 32),
      s2cKey: await _hkdfExpand(prk, utf8.encode('zaparoo-s2c-v1'), 32),
      c2sNonce: await _hkdfExpand(prk, utf8.encode('zaparoo-c2s-nonce-v1'), 12),
      s2cNonce: await _hkdfExpand(prk, utf8.encode('zaparoo-s2c-nonce-v1'), 12),
    );
  }

  List<int> get aad => utf8.encode('${credentials.authToken}:ws');

  Future<Map<String, dynamic>> encrypt(Map<String, dynamic> payload) async {
    final nonce = _counterNonce(c2sNonce, sendCounter);
    final box = await AesGcm.with256bits().encrypt(
      utf8.encode(jsonEncode(payload)),
      secretKey: SecretKey(c2sKey),
      nonce: nonce,
      aad: aad,
    );
    final result = <String, dynamic>{
      'e': base64Encode([...box.cipherText, ...box.mac.bytes]),
    };
    if (sendCounter == 0) {
      result.addAll({'v': 1, 't': credentials.authToken, 's': base64Encode(salt)});
    }
    sendCounter++;
    return result;
  }

  Future<Map<String, dynamic>> decrypt(Map<String, dynamic> frame) async {
    try {
      final combined = base64Decode((frame['e'] ?? '').toString());
      if (combined.length < 16) throw const FormatException();
      final nonce = _counterNonce(s2cNonce, receiveCounter);
      final clear = await AesGcm.with256bits().decrypt(
        SecretBox(
          combined.sublist(0, combined.length - 16),
          nonce: nonce,
          mac: Mac(combined.sublist(combined.length - 16)),
        ),
        secretKey: SecretKey(s2cKey),
        aad: aad,
      );
      receiveCounter++;
      final value = jsonDecode(utf8.decode(clear));
      if (value is Map) return Map<String, dynamic>.from(value);
    } catch (_) {}
    throw const ZaparooException('Could not decrypt the Zaparoo response.');
  }
}

final BigInt _p = BigInt.parse('FFFFFFFF00000001000000000000000000000000FFFFFFFFFFFFFFFFFFFFFFFF', radix: 16);
final BigInt _a = (_p - BigInt.from(3)) % _p;
final BigInt _b = BigInt.parse('5AC635D8AA3A93E7B3EBBD55769886BC651D06B0CC53B0F63BCE3C3E27D2604B', radix: 16);
final BigInt _n = BigInt.parse('FFFFFFFF00000000FFFFFFFFFFFFFFFFBCE6FAADA7179E84F3B9CAC2FC632551', radix: 16);
final _Point _g = _Point(
  BigInt.parse('6B17D1F2E12C4247F8BCE6E563A440F277037D812DEB33A0F4A13945D898C296', radix: 16),
  BigInt.parse('4FE342E2FE1A7F9B8EE7EB4A7C0F9E162BCE33576B315ECECBB6406837BF51F5', radix: 16),
);
final _Point _u = _Point(
  BigInt.parse('793136080485469241208656611513609866400481671852'),
  BigInt.parse('59748757929350367369315811184980635230185250460108398961713395032485227207304'),
);
final _Point _v = _Point(
  BigInt.parse('1086685267857089638167386722555472967068468061489'),
  BigInt.parse('9157340230202296554417312816309453883742349874205386245733062928888341584123'),
);

class _Point {
  const _Point(this.x, this.y);
  final BigInt x;
  final BigInt y;
}

class _PakeClient {
  _PakeClient(this.password) {
    final passwordScalar = _bytesToInt(password);
    vpw = _scalarMultiply(_v, passwordScalar)!;
    final upw = _scalarMultiply(_u, passwordScalar)!;
    secret = _bytesToInt(_randomBytes(32)) % _n;
    if (secret == BigInt.zero) secret = BigInt.one;
    xPoint = _pointAdd(upw, _scalarMultiply(_g, secret))!;
  }

  final Uint8List password;
  late final _Point vpw;
  late BigInt secret;
  late final _Point xPoint;

  Uint8List wireBytes() => Uint8List.fromList(utf8.encode(jsonEncode({
        'role': 0,
        'ux': _u.x.toString(),
        'uy': _u.y.toString(),
        'vx': _v.x.toString(),
        'vy': _v.y.toString(),
        'xx': xPoint.x.toString(),
        'xy': xPoint.y.toString(),
        'yx': '0',
        'yy': '0',
      })));

  Future<Uint8List> update(Uint8List peerWire) async {
    late _Point yPoint;
    try {
      final peer = jsonDecode(utf8.decode(peerWire));
      if (peer is! Map || int.parse(peer['role'].toString()) != 1) throw const FormatException();
      yPoint = _Point(BigInt.parse(peer['yx'].toString()), BigInt.parse(peer['yy'].toString()));
      if (!_isOnCurve(yPoint)) throw const FormatException();
    } catch (_) {
      throw const ZaparooException('Zaparoo returned an invalid PAKE point.');
    }
    final negativeVpw = _Point(vpw.x, (-vpw.y) % _p);
    final zPoint = _scalarMultiply(_pointAdd(yPoint, negativeVpw), secret)!;
    final transcript = <int>[...password];
    for (final value in [xPoint.x, xPoint.y, yPoint.x, yPoint.y, zPoint.x, zPoint.y]) {
      transcript.addAll(_intToBytes(value));
    }
    return Uint8List.fromList((await Sha256().hash(transcript)).bytes);
  }
}

bool _isOnCurve(_Point point) =>
    (point.y * point.y - (point.x * point.x * point.x + _a * point.x + _b)) % _p == BigInt.zero;

_Point? _pointAdd(_Point? first, _Point? second) {
  if (first == null) return second;
  if (second == null) return first;
  if (first.x == second.x && (first.y + second.y) % _p == BigInt.zero) return null;
  late BigInt slope;
  if (first.x == second.x && first.y == second.y) {
    slope = ((BigInt.from(3) * first.x * first.x + _a) *
            (BigInt.from(2) * first.y).modInverse(_p)) %
        _p;
  } else {
    slope = ((second.y - first.y) * ((second.x - first.x) % _p).modInverse(_p)) % _p;
  }
  final x = (slope * slope - first.x - second.x) % _p;
  final y = (slope * (first.x - x) - first.y) % _p;
  return _Point(x, y);
}

_Point? _scalarMultiply(_Point? point, BigInt scalar) {
  var value = scalar % _n;
  _Point? result;
  var addend = point;
  while (value > BigInt.zero) {
    if (value.isOdd) result = _pointAdd(result, addend);
    addend = _pointAdd(addend, addend);
    value >>= 1;
  }
  return result;
}

Future<Uint8List> _hmac(List<int> key, List<int> value) async =>
    Uint8List.fromList((await Hmac.sha256().calculateMac(value, secretKey: SecretKey(key))).bytes);

Future<Uint8List> _hkdfExtract(List<int> ikm, List<int> salt) => _hmac(salt, ikm);

Future<Uint8List> _hkdfExpand(List<int> prk, List<int> info, int length) async {
  final output = <int>[];
  var previous = <int>[];
  var counter = 1;
  while (output.length < length) {
    previous = await _hmac(prk, [...previous, ...info, counter]);
    output.addAll(previous);
    counter++;
  }
  return Uint8List.fromList(output.sublist(0, length));
}

Uint8List _confirmTranscript(String role, String name, List<int> a, List<int> b) =>
    Uint8List.fromList([
      ..._lengthPrefixed(utf8.encode('zaparoo-v1')),
      ..._lengthPrefixed(utf8.encode('p256')),
      ..._lengthPrefixed(utf8.encode(role)),
      ..._lengthPrefixed(utf8.encode(name)),
      ..._lengthPrefixed(a),
      ..._lengthPrefixed(b),
    ]);

List<int> _lengthPrefixed(List<int> value) => [
      (value.length >> 24) & 0xff,
      (value.length >> 16) & 0xff,
      (value.length >> 8) & 0xff,
      value.length & 0xff,
      ...value,
    ];

Uint8List _counterNonce(List<int> base, int counter) {
  final counterBytes = Uint8List(8);
  var value = counter;
  for (var index = 7; index >= 0; index--) {
    counterBytes[index] = value & 0xff;
    value >>= 8;
  }
  return Uint8List.fromList([
    ...base.sublist(0, 4),
    for (var index = 0; index < 8; index++) base[index + 4] ^ counterBytes[index],
  ]);
}

Uint8List _randomBytes(int length) {
  final random = Random.secure();
  return Uint8List.fromList(List<int>.generate(length, (_) => random.nextInt(256)));
}

BigInt _bytesToInt(List<int> bytes) {
  var value = BigInt.zero;
  for (final byte in bytes) value = (value << 8) | BigInt.from(byte);
  return value;
}

Uint8List _intToBytes(BigInt value) {
  if (value == BigInt.zero) return Uint8List(0);
  final bytes = <int>[];
  var current = value;
  while (current > BigInt.zero) {
    bytes.add((current & BigInt.from(0xff)).toInt());
    current >>= 8;
  }
  return Uint8List.fromList(bytes.reversed.toList());
}

bool _constantTimeEquals(List<int> first, List<int> second) {
  if (first.length != second.length) return false;
  var difference = 0;
  for (var index = 0; index < first.length; index++) {
    difference |= first[index] ^ second[index];
  }
  return difference == 0;
}
