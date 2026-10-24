import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mister_companion_mobile/services/remote_service.dart';
import 'package:mister_companion_mobile/widgets/remote_daemon_panels.dart';

void main() {
  Future<void> panel(
    WidgetTester tester,
    RemoteDaemonStatus? status, {
    bool connected = true,
    bool busy = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RemoteDaemonManagementPanel(
            status: status,
            connected: connected,
            busy: busy,
            onRefresh: () {},
            onCommand: (_) {},
            onUninstall: () {},
          ),
        ),
      ),
    );
  }

  bool enabled(WidgetTester tester, String text) =>
      tester
          .widget<ButtonStyleButton>(
            find.widgetWithText(ButtonStyleButton, text),
          )
          .onPressed !=
      null;
  testWidgets(
    'fresh installation allows install but disables service controls',
    (tester) async {
      await panel(tester, const RemoteDaemonStatus());
      expect(enabled(tester, 'Install'), isTrue);
      expect(enabled(tester, 'Start Daemon'), isFalse);
      expect(enabled(tester, 'Enable Start on Boot'), isFalse);
      expect(enabled(tester, 'Uninstall'), isFalse);
    },
  );
  testWidgets('installed daemon toggles running and boot labels', (
    tester,
  ) async {
    await panel(
      tester,
      const RemoteDaemonStatus(
        scriptExists: true,
        configDirExists: true,
        daemonExists: true,
        processRunning: true,
        startupEnabled: true,
      ),
    );
    expect(enabled(tester, 'Update'), isFalse);
    expect(enabled(tester, 'Stop Daemon'), isTrue);
    expect(enabled(tester, 'Disable Start on Boot'), isTrue);
    expect(enabled(tester, 'Uninstall'), isTrue);
  });
  testWidgets('required update prevents managing outdated daemon', (
    tester,
  ) async {
    await panel(
      tester,
      const RemoteDaemonStatus(
        scriptExists: true,
        configDirExists: true,
        daemonExists: true,
        updateAvailable: true,
      ),
    );
    expect(enabled(tester, 'Update'), isTrue);
    expect(enabled(tester, 'Start Daemon'), isFalse);
    expect(enabled(tester, 'Enable Start on Boot'), isFalse);
  });
  testWidgets('disconnected or busy disables actions', (tester) async {
    await panel(tester, const RemoteDaemonStatus(), connected: false);
    expect(enabled(tester, 'Install'), isFalse);
    expect(enabled(tester, 'Refresh'), isFalse);
    await panel(tester, const RemoteDaemonStatus(), busy: true);
    expect(enabled(tester, 'Install'), isFalse);
    expect(enabled(tester, 'Refresh'), isFalse);
  });
}
