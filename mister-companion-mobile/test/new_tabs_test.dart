import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mister_companion_mobile/main.dart';
import 'package:mister_companion_mobile/services/remote_service.dart';
import 'package:mister_companion_mobile/screens/bluebridge_screen.dart';
import 'package:mister_companion_mobile/screens/file_manager_screen.dart';
import 'package:mister_companion_mobile/services/connection_service.dart';
import 'package:mister_companion_mobile/services/bluebridge_service.dart';
import 'package:mister_companion_mobile/services/file_manager_service.dart';
import 'package:mister_companion_mobile/services/mister_emby_service.dart';

class FakeConnection implements ConnectionService {
  String? host = 'mister.local';
  @override
  bool get isConnected => host != null;
  @override
  String? get connectedHost => host;
  @override
  Stream<void> get stateChanges => const Stream.empty();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeRemoteService implements RemoteService {
  @override
  Future<RemoteDaemonStatus> getStatus() async => const RemoteDaemonStatus(
    scriptExists: true,
    configDirExists: true,
    daemonExists: true,
    processRunning: true,
    portListening: true,
    version: '4.1.0',
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class FakeFiles extends FileManagerService {
  FakeFiles(super.connection);
  @override
  Future<List<String>> roots() async => ['/media/fat', '/media/usb0'];
  @override
  Future<List<RemoteEntry>> list(String path) async => [
    const RemoteEntry('Scripts', '/media/fat/Scripts', true, false, 0, 0),
    const RemoteEntry(
      'A very long configuration filename.ini',
      '/media/fat/long.ini',
      false,
      false,
      1024,
      0,
    ),
  ];
}

void main() {
  test('storage paths and filenames cannot escape storage', () {
    expect(storagePath('/media/fat/games/../Scripts'), '/media/fat/Scripts');
    expect(storagePath('/media/usb2/games'), '/media/usb2/games');
    for (final p in ['/etc', '/media/fat/../../etc', '/media/fat-other']) {
      expect(() => storagePath(p), throwsArgumentError);
    }
    for (final p in ['..', '../bad', 'a/b', 'a\\b', '']) {
      expect(() => childPath('/media/fat', p), throwsArgumentError);
    }
    expect(
      () => FileManagerService(FakeConnection()).protectRoot('/media/fat'),
      throwsArgumentError,
    );
  });
  test(
    'server config preserves unrelated settings and rejects unsafe input',
    () {
      expect(
        validateEmbyServer(' http://192.168.1.4:8096/ '),
        'http://192.168.1.4:8096',
      );
      expect(
        updateEmbyConfig(
          '# user settings\nSERVER=http://old\nOTHER=yes\n',
          'https://emby.local:8920',
        ),
        "# user settings\nSERVER='https://emby.local:8920'\nOTHER=yes\n",
      );
      for (final v in [
        'file:///etc',
        'http://user:pw@server',
        'http://server/\$(bad)',
        'http://server\nOTHER=no',
        'http://server:99999',
      ]) {
        expect(() => validateEmbyServer(v), throwsFormatException);
      }
    },
  );
  test(
    'BlueBridge requests select the adapter and upload UF2 to the daemon',
    () async {
      final connection = FakeConnection();
      final requests = <http.Request>[];
      final client = MockClient((r) async {
        requests.add(r);
        if (r.url.path.endsWith('/status')) {
          return http.Response(
            jsonEncode({
              'ok': true,
              'version': '4.7.0',
              'status': {
                'detected': true,
                'protocol': 2,
                'hardware': 'Pico 2 W',
                'firmware': '2.2.0',
                'firmware_id': 'MCBLUEBRIDGE|2.2.0|PICO2W',
              },
            }),
            200,
          );
        }
        return http.Response('{"ok":true}', 200);
      });
      final service = BlueBridgeService(connection, client: client)
        ..adapter = 'adapter-2';
      await service.api('profile?index=3');
      await service.api('pair', payload: {'start': true});
      await service.api(
        'firmware/inspect',
        bytes: Uint8List.fromList([1, 2, 3]),
      );
      expect(
        requests.first.url.toString(),
        'http://mister.local:9191/api/bluebridge/profile?index=3',
      );
      expect(requests.first.headers['X-BlueBridge-Adapter'], 'adapter-2');
      expect(jsonDecode(requests[1].body), {'start': true});
      expect(requests[2].url.path, endsWith('/status'));
      expect(requests[3].bodyBytes, [1, 2, 3]);
      connection.host = 'other.local';
      await expectLater(
        service.api('config/reset', payload: {}),
        throwsStateError,
      );
      expect(requests.length, 4);
      service.close();
    },
  );
  test('BlueBridge surfaces daemon errors', () async {
    final service = BlueBridgeService(
      FakeConnection(),
      client: MockClient(
        (_) async =>
            http.Response('{"ok":false,"message":"Adapter disconnected"}', 409),
      ),
    );
    await expectLater(
      service.api('status'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          'Adapter disconnected',
        ),
      ),
    );
    service.close();
  });
  testWidgets('SFTP screen fits a narrow phone and permits scrolling', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final connection = FakeConnection();
    TabActivation.selectedIndex.value = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FileManagerScreen(
            connection: connection,
            service: FakeFiles(connection),
          ),
        ),
      ),
    );
    TabActivation.selectedIndex.value = 10;
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Root'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('A very long configuration filename.ini'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    TabActivation.selectedIndex.value = 0;
  });
  testWidgets('BlueBridge overview fits a phone and uses native controls', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final connection = FakeConnection();
    final client = MockClient((r) async {
      final route = r.url.path.split('/api/bluebridge/').last;
      final data = switch (route) {
        'adapters' => {
          'adapters': [
            {'id': 'test', 'name': 'MC BlueBridge adapter'},
          ],
        },
        'status' => {
          'version': '4.7.0',
          'status': {
            'detected': true,
            'protocol': 2,
            'hardware': 'Pico 2 W',
            'firmware_id': 'MCBLUEBRIDGE|1.0.0|PICO2W',
            'firmware': '1.0.0',
            'output_mode': 1,
            'multi_controller': false,
            'bt_ready': true,
            'usb_ready': true,
          },
        },
        'controllers' => {
          'controllers': {'controllers': [], 'connected_index': -1},
        },
        'blocked-devices' => {
          'blocked_devices': {'blocked_devices': []},
        },
        _ => {'ok': true},
      };
      return http.Response(jsonEncode(data), 200);
    });
    TabActivation.selectedIndex.value = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BlueBridgeScreen(
            remoteService: FakeRemoteService(),
            connection: connection,
            service: BlueBridgeService(connection, client: client),
          ),
        ),
      ),
    );
    TabActivation.selectedIndex.value = 9;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Daemon Status'), findsOneWidget);
    expect(find.text('Daemon Management'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Adapter status'),
      180,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Adapter status'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(tester.takeException(), isNull);
    expect(find.text('USB / BOOTSEL'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    TabActivation.selectedIndex.value = 0;
  });
}
