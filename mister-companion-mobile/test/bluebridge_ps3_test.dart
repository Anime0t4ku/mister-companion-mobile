import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mister_companion_mobile/services/bluebridge_capabilities.dart';
import 'package:mister_companion_mobile/services/bluebridge_service.dart';
import 'package:mister_companion_mobile/services/connection_service.dart';

class TestConnection implements ConnectionService {
  @override
  bool get isConnected => true;
  @override
  String? get connectedHost => 'mister.local';
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Map<String, dynamic> full(String firmware) => {
  'detected': true,
  'protocol': 2,
  'hardware': 'Pico 2 W',
  'edition': 'full',
  'firmware_id': 'MCBLUEBRIDGE|$firmware|PICO2W',
  'firmware': firmware,
  'capabilities': {
    'output_selection': true,
    'controller_output_override': true,
  },
};

void main() {
  test('PS3 requires detected Full firmware and updated daemon', () {
    for (final firmware in ['2.2.0', '2.3.0-beta.1', 'unknown']) {
      expect(
        BlueBridgeCapabilities.canUsePs3Output(full(firmware), '4.7.0'),
        isFalse,
      );
    }
    expect(
      BlueBridgeCapabilities.canUsePs3Output(full('2.3.0'), '4.6.0'),
      isFalse,
    );
    expect(
      BlueBridgeCapabilities.canUsePs3Output(full('2.3.0'), '4.7.0'),
      isTrue,
    );
    expect(
      BlueBridgeCapabilities.canUsePs3Output(full('2.4.0'), '4.8.0'),
      isTrue,
    );
    expect(
      BlueBridgeCapabilities.canUsePs3Output({
        ...full('2.3.0'),
        'detected': false,
      }, '4.7.0'),
      isFalse,
    );
    expect(
      BlueBridgeCapabilities.canUsePs3Output({
        ...full('2.3.0'),
        'ps3_output_management': false,
      }, '4.7.0'),
      isFalse,
    );
    expect(
      BlueBridgeCapabilities.canUsePs3Output({
        ...full('2.3.0'),
        'edition': 'lite',
        'hardware': 'Pico W',
        'firmware_id': 'MCBLUEBRIDGE_LITE|2.3.0|PICOW',
      }, '4.7.0'),
      isFalse,
    );
  });

  test(
    'both output endpoints verify fresh adapter and daemon support',
    () async {
      var firmware = '2.2.0';
      var version = '4.7.0';
      var posts = 0;
      final service = BlueBridgeService(
        TestConnection(),
        client: MockClient((request) async {
          if (request.url.path.endsWith('/status')) {
            return http.Response(
              jsonEncode({
                'ok': true,
                'version': version,
                'status': full(firmware),
              }),
              200,
            );
          }
          posts++;
          expect(jsonDecode(request.body)['mode'], 8);
          return http.Response('{"ok":true}', 200);
        }),
      )..adapter = 'test';
      addTearDown(service.close);
      await expectLater(
        service.api('output', payload: {'mode': 8}),
        throwsStateError,
      );
      firmware = '2.3.0';
      version = '4.6.0';
      await expectLater(
        service.api(
          'controllers/output',
          payload: {'index': 0, 'id': 1, 'mode': 8},
        ),
        throwsStateError,
      );
      expect(posts, 0);
      version = '4.7.0';
      await service.api('output', payload: {'mode': 8});
      await service.api(
        'controllers/output',
        payload: {'index': 0, 'id': 1, 'mode': 8},
      );
      expect(posts, 2);
    },
  );
}
