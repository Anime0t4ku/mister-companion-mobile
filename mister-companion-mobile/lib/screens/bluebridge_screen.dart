import '../widgets/remote_daemon_panels.dart';
import 'script_task_log_screen.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';

import '../main.dart';
import '../services/connection_service.dart';
import '../services/bluebridge_service.dart';
import '../services/bluebridge_capabilities.dart';
import '../services/remote_service.dart';

class BlueBridgeScreen extends StatefulWidget {
  const BlueBridgeScreen({
    super.key,
    this.connection,
    this.service,
    this.remoteService,
  });
  final ConnectionService? connection;
  final BlueBridgeService? service;
  final RemoteService? remoteService;
  @override
  State<BlueBridgeScreen> createState() => _BlueBridgeScreenState();
}

class _BlueBridgeScreenState extends State<BlueBridgeScreen>
    with WidgetsBindingObserver {
  late final connection = widget.connection ?? ConnectionService.instance;
  late BlueBridgeService service =
      widget.service ?? BlueBridgeService(connection);
  late final RemoteService remote =
      widget.remoteService ?? RemoteService(connectionService: connection);
  RemoteDaemonStatus? daemonStatus;
  bool daemonChecking = false, daemonCommand = false;
  StreamSubscription<void>? subscription;
  Timer? timer;
  DateTime lastPoll = DateTime.fromMillisecondsSinceEpoch(0);
  String? connectionIssue;
  bool backgroundBusy = false;
  Completer<void>? backgroundDone;
  final statusView = ValueNotifier<Map<String, dynamic>>({});
  final captureView = ValueNotifier<Map<String, dynamic>>({});
  final diagnosticsView = ValueNotifier<Map<String, dynamic>>({});
  bool explicitlySelectedController = false;
  String editorSection = 'Mapping';
  String controllerSearch = '';
  int? mappingFocus;
  final mappingKeys = <int, GlobalKey>{};
  final scroll = ScrollController();
  bool busy = false,
      dirty = false,
      foreground = true,
      testing = false,
      diagnosticsVisible = false;
  String message = '', section = 'Overview', configuration = 'preserve';
  List<Map<String, dynamic>> adapters = [],
      controllers = [],
      profiles = [],
      blocked = [];
  Map<String, dynamic> status = {},
      profile = {},
      profileMeta = {},
      capture = {},
      diagnostics = {},
      release = {};
  int controller = -1,
      profileIndex = 0,
      identityTarget = -1,
      rumbleStrength = 128,
      overridePickerRevision = 0,
      modelPickerRevision = 0;
  final name = TextEditingController();
  static const baseOutputGroups = {
    'MiSTer': {1: 'MiSTer'},
    'Computer': {
      2: 'X-Input (BlueBridge)',
      7: 'X-Input (X360)',
      3: 'Generic HID',
      6: 'DualSense',
    },
    'Console': {4: 'Nintendo Switch', 5: 'Xbox 360'},
  };
  bool get ps3OutputAvailable =>
      BlueBridgeCapabilities.canUsePs3Output(status, firmwareDaemonVersion);

  Map<String, Map<int, String>> get outputGroups => {
    ...baseOutputGroups,
    'Console': {
      ...baseOutputGroups['Console']!,
      if (ps3OutputAvailable) 8: 'PS3 (DualShock 3)',
    },
  };

  static const ps3ManagementWarning =
      'PS3 (DualShock 3) is a single-controller console output. USB management '
      'is unavailable in this mode. Configure and pair the adapter before switching. '
      'Hold BOOTSEL for 5 seconds to disconnect '
      'controllers and return to MiSTer mode. Saved controller overrides are preserved.';

  bool _meetsVersion(Object? version, String minimum) =>
      BlueBridgeCapabilities.atLeast(version, minimum);

  bool feature(String name) => BlueBridgeCapabilities.supports(status, name);
  bool get lite => BlueBridgeCapabilities.isLite(status);
  Object? get firmwareDaemonVersion =>
      status['remote_daemon_version'] ?? daemonStatus?.version;
  bool get firmwareReady =>
      connection.isConnected &&
      service.adapter.isNotEmpty &&
      BlueBridgeCapabilities.canUpdate(status, firmwareDaemonVersion);
  List<String> get editorSections =>
      BlueBridgeCapabilities.editorSections(status);

  String? get dualSenseRequirement {
    if (!_meetsVersion(status['firmware'], '1.1.0')) {
      return 'Requires BlueBridge firmware v1.1.0 or later.';
    }
    if (!_meetsVersion(daemonStatus?.version, '4.2.0')) {
      return 'Requires Companion Remote v4.2.0 or later.';
    }
    return null;
  }

  static const managementWarning =
      'On some devices, this mode may lose the USB serial connection, so '
      'BlueBridge management will be unavailable. Hold BOOTSEL for 5 seconds '
      'to disconnect all controllers and return to MiSTer mode. Saved output '
      'overrides are preserved and apply again when the controller reconnects.';

  String? get newOutputDaemonRequirement =>
      _meetsVersion(daemonStatus?.version, '4.4.0')
      ? null
      : 'Requires Companion Remote v4.4.0 or later.';

  String? get rightClickDaemonRequirement =>
      _meetsVersion(daemonStatus?.version, '4.3.2')
      ? null
      : 'Requires Companion Remote v4.3.2 or later.';

  String? outputRequirement(int mode) {
    if (lite && mode != 1)
      return 'BlueBridge Lite supports MiSTer output only.';
    if (mode == 8 && !ps3OutputAvailable) {
      return 'Requires BlueBridge Full firmware v2.3.0 and Companion Remote v4.7.0 or later.';
    }
    if (mode == 6) return dualSenseRequirement;
    if (mode == 7) {
      if (bbMap(status['capabilities'])['native_xinput_modes'] != true) {
        return 'Requires BlueBridge firmware v2.0.0 or later.';
      }
      return newOutputDaemonRequirement;
    }
    return null;
  }

  bool get dynamicOutput => feature('controller_output_override');
  bool get multiEnabled =>
      (status['multi_controller_enabled'] ?? status['multi_controller']) ==
      true;

  String outputLabel(int mode) {
    if (mode == 0) return 'Default (adapter output)';
    if (mode == 8) return ps3OutputAvailable ? 'PS3 (DualShock 3)' : 'Unavailable output (8)';
    for (final outputs in outputGroups.values) {
      if (outputs.containsKey(mode)) return outputs[mode]!;
    }
    return 'Unknown';
  }

  List<String> get labels =>
      ((profileMeta['labels'] as List?) ??
              List.generate(26, (i) => 'Button ${i + 1}'))
          .map((e) => '$e')
          .toList();
  bool get active => TabActivation.selectedIndex.value == 9 && foreground;
  bool get multi => status['multi_controller'] == true;
  bool get live => controllers.any(
    (c) => c['index'] == controller && c['connected'] == true,
  );
  List<int> get physical {
    var mask =
        (bbMap(profileMeta['capabilities'])['buttons'] as num?)?.toInt() ??
        67108863;
    if (live && status['button_capabilities'] is num)
      mask &= (status['button_capabilities'] as num).toInt();
    return [
      for (var i = 0; i < labels.length; i++)
        if (mask & (1 << i) != 0) i,
    ];
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    TabActivation.selectedIndex.addListener(activated);
    subscription = connection.stateChanges.listen((_) {
      if (!mounted) return;
      stopCapture();
      service.close();
      if (!busy) service = BlueBridgeService(connection);
      setState(() {
        adapters = [];
        controllers = [];
        profiles = [];
        profile = {};
        status = {};
        statusView.value = {};
        daemonStatus = null;
        section = 'Overview';
        release = {};
        dirty = false;
        controller = -1;
        explicitlySelectedController = false;
      });
      if (active && connection.isConnected && !busy) unawaited(refresh());
    });
    timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
      if (active &&
          connection.isConnected &&
          !busy &&
          !backgroundBusy &&
          !daemonChecking &&
          !daemonCommand &&
          daemonStatus?.ready == true) {
        if (testing) {
          unawaited(pollTester());
        } else if (DateTime.now().difference(lastPoll).inMilliseconds >= 2000) {
          lastPoll = DateTime.now();
          if (diagnosticsVisible) {
            unawaited(pollDiagnostics());
          } else {
            unawaited(poll());
          }
        }
      }
    });
  }

  @override
  void dispose() {
    final closingService = service;
    if (testing) {
      testing = false;
      unawaited(
        closingService
            .api('capture/stop', payload: {})
            .catchError((Object _) => <String, dynamic>{})
            .whenComplete(closingService.close),
      );
    } else {
      closingService.close();
    }
    timer?.cancel();
    subscription?.cancel();
    TabActivation.selectedIndex.removeListener(activated);
    WidgetsBinding.instance.removeObserver(this);
    name.dispose();
    scroll.dispose();
    statusView.dispose();
    captureView.dispose();
    diagnosticsView.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (!foreground)
      stopCapture();
    else
      activated();
  }

  void activated() {
    if (!active) {
      stopCapture();
      return;
    }
    if (connection.isConnected && !busy) unawaited(refresh());
  }

  void stopCapture() {
    if (!testing) return;
    testing = false;
    final current = service;
    unawaited(
      current
          .api('capture/stop', payload: {})
          .catchError((Object _) => <String, dynamic>{}),
    );
  }

  Future<void> run(Future<void> Function() work, {bool quiet = false}) async {
    if (!mounted || !connection.isConnected) return;
    if (quiet) {
      if (busy || backgroundBusy) return;
      backgroundBusy = true;
      backgroundDone = Completer<void>();
    } else {
      if (backgroundBusy) await backgroundDone?.future;
      if (!mounted || busy || !connection.isConnected) return;
      setState(() {
        busy = true;
        message = '';
      });
    }
    try {
      await work();
      if (mounted && quiet && connectionIssue != null)
        setState(() => connectionIssue = null);
    } catch (e) {
      if (mounted && quiet && connectionIssue != e.toString())
        setState(() => connectionIssue = e.toString());
      if (mounted && !quiet) setState(() => message = e.toString());
    } finally {
      if (quiet) {
        backgroundBusy = false;
        backgroundDone?.complete();
        backgroundDone = null;
      }
      if (mounted) {
        if (service.host != connection.connectedHost) {
          service.close();
          service = BlueBridgeService(connection);
        }
        if (!quiet) setState(() => busy = false);
      }
    }
  }

  Future<bool> confirm(String text) async =>
      await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('MC BlueBridge'),
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      ) ??
      false;
  Future<String?> ask(String title, {String value = '', int limit = 23}) async {
    final input = TextEditingController(text: value);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: input,
          maxLength: limit,
          autofocus: true,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final v = input.text.trim();
              if (RegExp(r'^[A-Za-z0-9 _.-]+$').hasMatch(v))
                Navigator.pop(ctx, v);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    input.dispose();
    return result;
  }

  Future<void> load({bool reset = false}) async {
    if (service.adapter.isEmpty) return;
    final selectedAdapter = service.adapter;
    final s = bbMap((await service.api('status'))['status']);
    if (!mounted || service.adapter != selectedAdapter) return;
    if (s['detected'] != true) {
      setState(() {
        status = s;
        statusView.value = s;
        profile = {};
        release = {};
        dirty = false;
        section = 'Overview';
      });
      return;
    }
    if (BlueBridgeCapabilities.edition(s) !=
        BlueBridgeCapabilities.edition(status)) {
      reset = true;
      dirty = false;
      release = {};
      editorSection = 'Mapping';
    }
    final c = bbMap((await service.api('controllers'))['controllers']);
    final all = bbList(c['controllers']);
    if (!all.any(
      (e) =>
          e['index'] == controller &&
          (e['connected'] == true || explicitlySelectedController),
    )) {
      controller = (c['connected_index'] as num?)?.toInt() ?? -1;
      explicitlySelectedController = false;
    }
    Map<String, dynamic> meta = {}, draft = {};
    if (controller >= 0) {
      meta = bbMap((await service.api('profiles'))['profiles']);
      if (meta['controller_index'] != controller) {
        await service.api('controllers/select', payload: {'index': controller});
        meta = bbMap((await service.api('profiles'))['profiles']);
        reset = true;
      }
      final items = bbList(meta['profiles']);
      if (reset || !items.any((p) => p['index'] == profileIndex))
        profileIndex = (meta['active'] as num?)?.toInt() ?? 0;
      if (!dirty || reset)
        draft = bbMap(
          (await service.api('profile?index=$profileIndex'))['profile'],
        );
    }
    final b = bbMap((await service.api('blocked-devices'))['blocked_devices']);
    if (!mounted || service.adapter != selectedAdapter) return;
    setState(() {
      status = s;
      statusView.value = s;
      if (!editorSections.contains(editorSection)) editorSection = 'Mapping';
      controllers = all;
      profileMeta = meta;
      profiles = bbList(meta['profiles']);
      blocked = bbList(b['blocked_devices']);
      if (draft.isNotEmpty) {
        profile = Map<String, dynamic>.from(jsonDecode(jsonEncode(draft)));
        name.text = '${profile['name'] ?? ''}';
        identityTarget = profile['mapping_mode'] == 'shared'
            ? (profile['shared_with'] as num?)?.toInt() ?? -1
            : -1;
        dirty = false;
      }
      if (controller < 0) {
        profile = {};
        dirty = false;
      }
    });
  }

  Future<void> refresh() => run(() async {
    setState(() => daemonChecking = true);
    final startHost = connection.connectedHost;
    RemoteDaemonStatus latest;
    try {
      latest = await remote.getStatus();
    } finally {
      if (mounted) setState(() => daemonChecking = false);
    }
    if (!mounted || startHost != connection.connectedHost) return;
    setState(() => daemonStatus = latest);
    if (!latest.ready) {
      stopCapture();
      setState(() {
        adapters = [];
        status = {};
        statusView.value = {};
      });
      return;
    }

    final found = bbList((await service.api('adapters'))['adapters']);
    if (!mounted) return;
    if (!found.any((a) => a['id'] == service.adapter)) {
      stopCapture();
      service.adapter = found.isEmpty ? '' : '${found.first['id']}';
      controller = -1;
      explicitlySelectedController = false;
      dirty = false;
      profile = {};
      release = {};
    }
    setState(() => adapters = found);
    if (service.adapter.isEmpty) {
      setState(() {
        status = {};
        statusView.value = {};
        profile = {};
        message =
            'No BlueBridge adapters found. Connect an adapter to MiSTer and refresh.';
      });
      return;
    }
    await load();
  });
  Future<void> poll() => run(() async {
    final found = bbList((await service.api('adapters'))['adapters']);
    if (!mounted) return;
    if (!found.any((a) => a['id'] == service.adapter)) {
      stopCapture();
      service.adapter = found.isEmpty ? '' : '${found.first['id']}';
      controller = -1;
      explicitlySelectedController = false;
      dirty = false;
      profile = {};
      release = {};
      setState(() {
        adapters = found;
        status = {};
        statusView.value = {};
      });
      if (service.adapter.isNotEmpty) await load(reset: true);
      return;
    }
    if (jsonEncode(found) != jsonEncode(adapters))
      setState(() => adapters = found);
    if (service.adapter.isEmpty) return;
    final latest = bbMap((await service.api('status'))['status']);
    if (!mounted) return;
    if (latest['detected'] != true) {
      setState(() {
        status = latest;
        statusView.value = latest;
        profile = {};
        release = {};
        dirty = false;
        section = 'Overview';
      });
      return;
    }
    final contextChanged =
        BlueBridgeCapabilities.edition(latest) !=
            BlueBridgeCapabilities.edition(status) ||
        jsonEncode(latest['capabilities']) !=
            jsonEncode(status['capabilities']);
    if (contextChanged) {
      setState(() {
        status = latest;
        statusView.value = latest;
        dirty = false;
        release = {};
        editorSection = 'Mapping';
      });
      await load(reset: true);
      return;
    }
    final roster = bbList(
      bbMap((await service.api('controllers'))['controllers'])['controllers'],
    );
    if (!mounted) return;
    status = latest;
    statusView.value = latest;
    if (jsonEncode(roster) != jsonEncode(controllers)) {
      setState(() => controllers = roster);
      if (!controllers.any(
        (c) =>
            c['index'] == controller &&
            (c['connected'] == true || explicitlySelectedController),
      )) {
        controller = -1;
        explicitlySelectedController = false;
        dirty = false;
        await load(reset: true);
      } else {
        await load();
      }
    }
  }, quiet: true);
  Future<void> command(
    String route,
    Map<String, dynamic> data, {
    bool reset = false,
  }) => run(() async {
    await service.api(route, payload: data);
    await load(reset: reset);
  });
  Future<bool> discard() async =>
      !dirty || await confirm('Discard unsaved profile changes?');
  Future<void> chooseAdapter(String id) async {
    if (!await discard() || !mounted) return;
    stopCapture();
    await run(() async {
      service.adapter = id;
      controller = -1;
      explicitlySelectedController = false;
      dirty = false;
      release = {};
      await load(reset: true);
    });
  }

  Future<void> selectController(int index) async {
    if (!await discard() || !mounted) return;
    stopCapture();
    await run(() async {
      controller = index;
      explicitlySelectedController = true;
      dirty = false;
      await load(reset: true);
    });
  }

  void change(String key, dynamic value) => setState(() {
    profile[key] = value;
    dirty = true;
  });
  Future<void> save() async {
    final value = name.text.trim();
    if (!RegExp(r'^[A-Za-z0-9 _.-]{1,23}$').hasMatch(value)) {
      setState(
        () => message =
            'Use 1–23 letters, numbers, spaces, underscores, dots or hyphens.',
      );
      return;
    }
    await run(() async {
      final index = profileIndex;
      await service.api(
        'profiles/rename',
        payload: {'index': index, 'name': value},
      );
      final mapping = List<int>.from(profile['map'] as List? ?? []);
      for (var i = 0; i < mapping.length; i++) {
        await service.api(
          'profile/map',
          payload: {'profile': index, 'input': i, 'output': mapping[i]},
        );
      }
      if (feature('profile_tuning'))
        await service.api(
          'profile/tuning',
          payload: {
            'profile': index,
            for (final key in [
              'invert_x',
              'invert_y',
              'invert_rx',
              'invert_ry',
            ])
              key: profile[key] ?? false,
            for (final key in [
              'deadzone_left',
              'deadzone_right',
              'trigger_deadzone',
              'turbo_rate_hz',
              'turbo_mask',
              'turbo_modifier',
              'turbo_enabled',
              'turbo_control_mode',
              'turbo_control_button',
            ])
              key: profile[key] ?? 0,
          },
        );
      if (!multi && feature('macros')) {
        final macros = bbList(profile['macros']);
        for (var i = 0; i < macros.length; i++) {
          await service.api(
            'profile/macro',
            payload: {'profile': index, 'macro': i, ...macros[i]},
          );
        }
      }
      if (!multi && status['output_mode'] == 1)
        await service.api(
          'profile/mister-mapping',
          payload: {
            'profile': index,
            'mode': identityTarget < 0 ? 'separate' : 'share',
            'target': identityTarget,
          },
        );
      dirty = false;
      await load(reset: true);
      if (mounted) setState(() => message = 'Profile saved.');
    });
  }

  Future<void> profileAction(String action) async {
    if (!await discard() || !mounted) return;
    final data = <String, dynamic>{'index': profileIndex};
    if (action == 'delete' && !await confirm('Delete this profile?')) return;
    if (action == 'create' || action == 'duplicate') {
      final v = await ask(
        '${action == 'create' ? 'Create' : 'Duplicate'} profile',
        value: action == 'duplicate' ? '${name.text} Copy' : '',
      );
      if (v == null) return;
      data['name'] = v;
    }
    await command('profiles/$action', data, reset: true);
  }

  Future<void> captureButton(
    void Function(int) assign, {
    bool edit = true,
  }) async {
    if (!live || busy) return;
    await run(() async {
      await service.api('capture/start', payload: {'mode': 'ONCE'});
      if (!mounted) return;
      setState(() => message = 'Press a controller button within 8 seconds.');
      try {
        final deadline = DateTime.now().add(const Duration(seconds: 8));
        while (active && DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 120));
          final data = bbMap((await service.api('capture/status'))['capture']);
          final input = data['button'] ?? data['input'];
          if (data['ready'] == true &&
              input is num &&
              input >= 0 &&
              input < labels.length) {
            if (mounted)
              setState(() {
                assign(input.toInt());
                dirty = dirty || edit;
                if (edit) message = 'Button captured.';
              });
            return;
          }
        }
      } finally {
        await service.api('capture/stop', payload: {});
      }
    });
  }

  Future<void> startTester() async {
    await run(() async {
      await service.api('capture/start', payload: {'mode': 'TESTER'});
      if (mounted)
        setState(() {
          testing = true;
          section = 'Tester';
        });
    });
  }

  Future<void> pollTester() => run(() async {
    final data = bbMap((await service.api('capture/status'))['capture']);
    if (mounted) {
      capture = data;
      captureView.value = data;
    }
  }, quiet: true);
  Future<void> pollDiagnostics() => run(() async {
    final data = bbMap((await service.api('diagnostics'))['diagnostics']);
    if (mounted) {
      diagnostics = data;
      diagnosticsView.value = data;
    }
  }, quiet: true);
  Future<void> export(String route, String filename, String key) async {
    await run(() async {
      final result = await service.api(route);
      final bytes = Uint8List.fromList(
        utf8.encode(
          const JsonEncoder.withIndent(
            '  ',
          ).convert(key.isEmpty ? result : result[key]),
        ),
      );
      await FilePicker.platform.saveFile(
        dialogTitle: 'Save $filename',
        fileName: filename,
        bytes: bytes,
      );
    });
  }

  Future<void> importConfig() async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['bbconfig', 'json'],
      withData: true,
    );
    if (result == null || !mounted) return;
    final bytes =
        result.files.single.bytes ??
        await File(result.files.single.path!).readAsBytes();
    final data = bbMap(jsonDecode(utf8.decode(bytes)));
    if (!mounted ||
        !await confirm('Replace the adapter configuration with this backup?'))
      return;
    await command('config/import', data, reset: true);
  }

  Future<void> firmware(bool online) async {
    if (!firmwareReady) {
      if (mounted)
        setState(
          () => message =
              'Connect an adapter and update Companion Remote to v${BlueBridgeCapabilities.updateDaemonMinimum(status)} before installing firmware.',
        );
      return;
    }
    final targetService = service;
    final targetAdapter = service.adapter;
    final targetEdition = BlueBridgeCapabilities.edition(status);
    bool sameTarget() =>
        identical(service, targetService) &&
        service.adapter == targetAdapter &&
        targetService.host == connection.connectedHost &&
        connection.isConnected;

    Uint8List? data;
    if (online) {
      if (release['available'] != true || release['edition'] != targetEdition)
        return;
    } else {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['uf2'],
        withData: true,
      );
      if (result == null) return;
      data =
          result.files.single.bytes ??
          await File(result.files.single.path!).readAsBytes();
      if (data.length > 8 * 1024 * 1024) {
        if (mounted) setState(() => message = 'Firmware file is too large.');
        return;
      }
    }
    await run(() async {
      if (!sameTarget())
        throw StateError(
          'Adapter selection changed. Select the firmware again.',
        );
      final info = bbMap(
        (await service.api(
          online ? 'firmware/download' : 'firmware/inspect',
          payload: online ? {} : null,
          bytes: data,
        ))['firmware'],
      );
      if (!mounted) return;
      if (!sameTarget() ||
          info['edition'] != targetEdition ||
          info['family'] != (targetEdition == 'lite' ? 'RP2040' : 'RP2350')) {
        if (sameTarget()) {
          await targetService.api('firmware/cancel', payload: {});
        }
        throw StateError(
          'Firmware does not match the selected BlueBridge adapter.',
        );
      }
      final ok = await confirm(
        'Install firmware v${info['version']} over v${info['current_version']}?\n${info['relation'] == 'same'
            ? 'This is the same version.\n'
            : info['relation'] == 'older'
            ? 'This is older firmware; newer settings may be incompatible.\n'
            : ''}${configuration == 'preserve' ? 'Preserve' : 'Reset'} configuration. Keep the adapter connected while it restarts.',
      );
      if (!ok) {
        await service.api('firmware/cancel', payload: {});
        return;
      }
      if (!sameTarget())
        throw StateError(
          'Adapter selection changed. Firmware was not installed.',
        );
      if (mounted)
        setState(
          () => message = 'Installing firmware. Keep the adapter connected…',
        );
      final result = await service.api(
        'firmware/install',
        payload: {'configuration': configuration},
      );
      release = {};
      await load(reset: true);
      if (mounted)
        setState(
          () => message =
              '${bbMap(result['firmware'])['message'] ?? 'Firmware installed.'}',
        );
    });
  }

  Widget action(String label, VoidCallback callback, {bool enabled = true}) =>
      OutlinedButton(
        onPressed: busy || !enabled ? null : callback,
        child: Text(label),
      );
  Widget card(String title, List<Widget> children) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          ...children,
        ],
      ),
    ),
  );
  Widget pick(
    String title,
    int value,
    Map<int, String> items,
    void Function(int) changed,
  ) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: DropdownButtonFormField<int>(
      initialValue: items.containsKey(value) ? value : items.keys.first,
      key: ValueKey('$title:$value:${items.keys.join(',')}'),
      isExpanded: true,
      decoration: InputDecoration(labelText: title),
      items: items.entries
          .map(
            (e) => DropdownMenuItem(
              value: e.key,
              child: Text(e.value, overflow: TextOverflow.ellipsis),
            ),
          )
          .toList(),
      onChanged: busy
          ? null
          : (v) {
              if (v != null) changed(v);
            },
    ),
  );
  Widget toggle(String title, String key) => SwitchListTile(
    contentPadding: EdgeInsets.zero,
    title: Text(title),
    value: profile[key] == true || profile[key] == 1,
    onChanged: busy ? null : (v) => change(key, v),
  );
  Widget slider(String title, String key, int low, int high) {
    final value = (profile[key] as num?)?.toInt() ?? low;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$title: $value'),
        Slider(
          value: value.clamp(low, high).toDouble(),
          min: low.toDouble(),
          max: high.toDouble(),
          divisions: high - low,
          onChanged: busy ? null : (v) => change(key, v.round()),
        ),
      ],
    );
  }

  Map<int, String> get physicalChoices => {
    255: 'Unassigned',
    for (final i in physical) i: labels[i],
  };
  Widget mask(String title, int value, void Function(int) changed) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title),
      Wrap(
        spacing: 6,
        children: [
          for (var i = 0; i < 16 && i < labels.length; i++)
            FilterChip(
              label: Text(labels[i]),
              selected: value & (1 << i) != 0,
              onSelected: busy
                  ? null
                  : (v) => changed(v ? value | (1 << i) : value & ~(1 << i)),
            ),
        ],
      ),
    ],
  );
  Widget menuEntry(
    String title,
    String subtitle,
    IconData icon,
    String target,
  ) => Card(
    child: ListTile(
      leading: Icon(icon),
      title: Text(title),
      subtitle: Text(subtitle),
      trailing: const Icon(Icons.chevron_right),
      onTap: busy ? null : () => navigate(target),
    ),
  );
  void navigate(String target) {
    if (target.startsWith('Controller:')) {
      final index = int.parse(target.split(':').last);
      unawaited(
        selectController(index).then((_) {
          if (mounted) navigate('Controller');
        }),
      );
      return;
    }
    if (target != 'Tester') stopCapture();
    setState(() {
      section = target;
      diagnosticsVisible = target == 'Diagnostics';
    });
    if (scroll.hasClients) scroll.jumpTo(0);
    if (target == 'Diagnostics') pollDiagnostics();
  }

  Future<int?> pickOutput(
    int current, {
    bool forController = false,
  }) => showDialog<int>(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(forController ? 'Controller output override' : 'USB output'),
      children: [
        if (forController)
          ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 24),
            title: Text(outputLabel(0)),
            selected: current == 0,
            onTap: () => Navigator.pop(ctx, 0),
          ),
        for (final group in outputGroups.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
            child: Text(group.key, style: Theme.of(ctx).textTheme.labelLarge),
          ),
          for (final output in group.value.entries)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(output.value),
              subtitle: outputRequirement(output.key) == null
                  ? null
                  : Text(outputRequirement(output.key)!),
              selected: output.key == current,
              enabled: outputRequirement(output.key) == null,
              onTap: outputRequirement(output.key) == null
                  ? () => Navigator.pop(ctx, output.key)
                  : null,
            ),
        ],
      ],
    ),
  );

  Future<void> chooseOutput(int current) async {
    final target = service;
    final adapter = service.adapter;
    final mode = await pickOutput(current);
    if (!mounted || mode == null || mode == current) return;
    final note = switch (mode) {
      5 || 7 => ' $managementWarning',
      8 => ' $ps3ManagementWarning',
      6 =>
        ' BlueBridge presents your paired controller as a wired DualSense '
            'for compatible computer games and apps. PS5 console support is '
            'unavailable.',
      _ => '',
    };
    if (!await confirm('Switch output to ${outputLabel(mode)}?$note') ||
        !mounted ||
        service != target ||
        service.adapter != adapter ||
        status['detected'] != true ||
        (multi && !dynamicOutput) ||
        outputRequirement(mode) != null) {
      return;
    }
    await run(() async {
      if (service != target || service.adapter != adapter) {
        throw StateError('Adapter selection changed. Choose the output again.');
      }
      await target.api('output', payload: {'mode': mode});
      if (mode == 8) {
        if (mounted) setState(() => message = ps3ManagementWarning);
      } else {
        await load();
      }
    });
  }

  Map<String, dynamic>? get selectedOutputController =>
      controllers.where((item) => item['index'] == controller).firstOrNull;

  bool get modelSelectionAvailable => BlueBridgeCapabilities.canChooseModel(
    status,
    selectedOutputController,
    firmwareDaemonVersion,
  );

  Widget controllerModelSetting() {
    final selected = selectedOutputController;
    if (!modelSelectionAvailable || selected == null) {
      return const SizedBox.shrink();
    }
    final model = (selected['model_override'] as num?)?.toInt() ?? 0;
    final automatic = selected['automatic_kind'] == 32
        ? 'Xbox Controller'
        : 'Generic Gamepad';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<int>(
            initialValue: model,
            key: ValueKey(
              'controllerModel:${selected['id']}:$model:$modelPickerRevision',
            ),
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Controller Model'),
            items: [
              DropdownMenuItem(value: 0, child: Text('Automatic ($automatic)')),
              const DropdownMenuItem(
                value: 1,
                child: Text('Brawler64 NSO Edition'),
              ),
            ],
            onChanged: busy
                ? null
                : (value) async {
                    if (value == null) return;
                    await chooseControllerModel(selected, model: value);
                    if (mounted) setState(() => modelPickerRevision++);
                  },
          ),
          const SizedBox(height: 8),
          const Text(
            'Automatic keeps the default mapping. Select a preset to use a different controller layout. Saving a changed preset disconnects this controller. Turn it back on to apply the change.',
          ),
        ],
      ),
    );
  }

  Future<void> chooseControllerModel(
    Map<String, dynamic> selected, {
    required int model,
  }) async {
    final target = service;
    final adapter = target.adapter;
    final index = selected['index'];
    final id = selected['id'];
    final current = (selected['model_override'] as num?)?.toInt() ?? 0;
    if (!mounted || current == model || !modelSelectionAvailable) return;
    if (!await discard() || !mounted) return;
    if (!await confirm(
          'Save the selected controller preset? A connected controller will disconnect automatically. Turn it back on to apply the layout.',
        ) ||
        !mounted ||
        service != target ||
        target.adapter != adapter) {
      return;
    }
    await run(() async {
      final live = selectedOutputController;
      if (service != target ||
          service.adapter != adapter ||
          live == null ||
          live['index'] != index ||
          live['id'] != id ||
          !modelSelectionAvailable) {
        throw StateError(
          'Controller selection changed. Reopen its preset settings.',
        );
      }
      final result = await target.api(
        'controllers/model',
        payload: {'index': index, 'id': id, 'model': model},
      );
      if (!mounted || service != target || target.adapter != adapter) return;
      stopCapture();
      // Keep the selected offline controller visible after the firmware disconnects it.
      explicitlySelectedController = true;
      dirty = false;
      await load(reset: true);
      if (!mounted || service != target || target.adapter != adapter) return;
      final requested =
          bbMap(result['settings'])['disconnect_requested'] == true;
      final notice = requested
          ? 'Controller preset saved. Disconnecting controller; turn it back on to apply the layout.'
          : 'Controller preset saved. It will apply on the next controller connection.';
      setState(() => message = notice);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(notice)));
    });
  }

  Widget outputOverrideSetting() {
    final selected = selectedOutputController;
    if (!dynamicOutput || selected == null) return const SizedBox.shrink();
    final mode = (selected['output_override'] as num?)?.toInt() ?? 0;
    final requirement = newOutputDaemonRequirement;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: DropdownButtonFormField<int>(
        initialValue: mode == 0 || outputGroups.values.any((group) => group.containsKey(mode)) ? mode : null,
        hint: Text(outputLabel(mode)),
        key: ValueKey(
          'outputOverride:${selected['id']}:$mode:$overridePickerRevision:$ps3OutputAvailable',
        ),
        isExpanded: true,
        decoration: const InputDecoration(
          labelText: 'Controller USB output override',
        ),
        items: [
          DropdownMenuItem(value: 0, child: Text(outputLabel(0))),
          for (final group in outputGroups.entries) ...[
            DropdownMenuItem<int>(
              enabled: false,
              child: Text(
                group.key,
                style: Theme.of(context).textTheme.labelLarge,
              ),
            ),
            for (final output in group.value.entries)
              DropdownMenuItem(
                value: output.key,
                enabled: outputRequirement(output.key) == null,
                child: Text(output.value, overflow: TextOverflow.ellipsis),
              ),
          ],
        ],
        onChanged: busy || requirement != null
            ? null
            : (value) async {
                if (value == null) return;
                await chooseOutputOverride(selected, mode: value);
                if (mounted) setState(() => overridePickerRevision++);
              },
      ),
    );
  }

  Future<void> chooseOutputOverride(
    Map<String, dynamic> selected, {
    required int mode,
  }) async {
    final target = service;
    final adapter = target.adapter;
    final index = selected['index'];
    final id = selected['id'];
    final current = (selected['output_override'] as num?)?.toInt() ?? 0;
    if (!mounted || mode == current) return;
    final warning = switch (mode) {
      5 || 7 => '\n\n$managementWarning',
      8 => '\n\n$ps3ManagementWarning',
      _ => '',
    };
    if (!await confirm(
          'Save ${outputLabel(mode)} for ${selected['name']}? '
          'This applies on the next controller connection.$warning',
        ) ||
        !mounted ||
        service != target ||
        service.adapter != adapter ||
        !dynamicOutput ||
        newOutputDaemonRequirement != null ||
        outputRequirement(mode) != null) {
      return;
    }
    await run(() async {
      final current = selectedOutputController;
      if (service != target ||
          service.adapter != adapter ||
          current == null ||
          current['index'] != index ||
          current['id'] != id) {
        throw StateError(
          'Controller selection changed. Reopen its output override.',
        );
      }
      await target.api(
        'controllers/output',
        payload: {'index': index, 'id': id, 'mode': mode},
      );
      await load();
    });
  }

  Widget outputSetting() {
    final current = (status['output_mode'] as num?)?.toInt() ?? 1;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: const Text('USB output'),
      subtitle: Text(outputLabel(current)),
      trailing: const Icon(Icons.arrow_drop_down),
      enabled: !busy && status['detected'] == true,
      onTap: busy || status['detected'] != true
          ? null
          : () => chooseOutput(current),
    );
  }

  Widget adapterSettings() => card('Adapter Settings', [
    if (feature('multi_controller_mode') && status['multi_controller'] is bool)
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Two-controller mode'),
        subtitle: const Text(
          'MiSTer only. Turbo and macros are disabled. Changing mode restarts the adapter.',
        ),
        value: multiEnabled,
        onChanged: busy
            ? null
            : (v) async {
                if (!await discard() ||
                    !mounted ||
                    !await confirm(
                      'Switch controller mode and restart the adapter?',
                    ))
                  return;
                await command('mode', {'multi_controller': v}, reset: true);
              },
      ),
    if (feature('output_selection') && (!multi || dynamicOutput))
      outputSetting(),
    if (lite)
      const ListTile(
        contentPadding: EdgeInsets.zero,
        title: Text('USB output'),
        subtitle: Text('MiSTer'),
      ),
  ]);
  Widget overview() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ValueListenableBuilder<Map<String, dynamic>>(
        valueListenable: statusView,
        builder: (context, value, child) => card('Adapter status', [
          Text(
            '${status['adapter_name'] ?? 'MC BlueBridge adapter'} · Firmware v${status['firmware'] ?? '?'}',
          ),
          Text(
            'Controller: ${status['controller'] ?? 'None'}\nProfile: ${status['profile'] ?? '-'}\nBattery: ${status['battery_supported'] == true ? '${status['battery_percent']}%' : 'Unavailable'}\nBluetooth: ${status['bt_ready'] == true ? 'Ready' : 'Not ready'} · USB: ${status['usb_ready'] == true ? 'Ready' : 'Not ready'}',
          ),
          if (lite) const Text('USB output: MiSTer'),
          Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              action(
                status['pairing'] == true ? 'Stop Pairing' : 'Start Pairing',
                () => command('pair', {'start': status['pairing'] != true}),
                enabled:
                    status['pairing'] == true ||
                    controllers.where((c) => c['connected'] == true).length <
                        ((status['max_connected'] as num?)?.toInt() ?? 1),
              ),
            ],
          ),
        ]),
      ),
      const SizedBox(height: 12),
      for (final c in controllers.where((c) => c['connected'] == true))
        menuEntry(
          '${c['name']}',
          'Connected · Profiles and settings',
          Icons.sports_esports,
          'Controller:${c['index']}',
        ),
      menuEntry(
        'Paired Controllers',
        'Manage connected and remembered controllers',
        Icons.gamepad,
        'Paired Controllers',
      ),
      menuEntry(
        'Blocked Devices',
        'Manage the pairing blocklist',
        Icons.block,
        'Blocked Devices',
      ),
      if (feature('output_selection') || feature('multi_controller_mode'))
        menuEntry(
          'Adapter Settings',
          'USB output and controller mode',
          Icons.tune,
          'Adapter Settings',
        ),
      menuEntry(
        'Firmware & Backup',
        'Firmware updates, adapter name and configuration',
        Icons.system_update,
        'Firmware & Configuration',
      ),
      menuEntry(
        'Diagnostics',
        'Capture and export connection diagnostics',
        Icons.monitor_heart,
        'Diagnostics',
      ),
    ],
  );
  Map<String, dynamic>? get selectedDs4 {
    if (status['detected'] != true) return null;
    for (final item in controllers) {
      if (item['index'] == controller &&
          item['kind'] == 4 &&
          (item['connected'] == true || explicitlySelectedController)) {
        return item;
      }
    }
    return null;
  }

  Widget ds4Settings() {
    final selected = selectedDs4;
    final caps = bbMap(status['capabilities']);
    if (selected == null ||
        (caps['touch_mouse'] != true &&
            caps['ds4_lightbar'] != true &&
            caps['ds4_right_click'] != true)) {
      return const SizedBox.shrink();
    }
    final mouse = bbMap(status['touch_mouse']);
    final aim = bbMap(status['ds4_aim']);
    final rightClick = bbMap(status['ds4_mouse']);
    final lightbar = bbMap(status['lightbar']);
    final controllerColour = bbList(lightbar['controllers'])
        .where(
          (item) =>
              item['index'] == selected['index'] &&
              item['id'] == selected['id'],
        )
        .firstOrNull;
    final pointerReady =
        mouse.isNotEmpty && (caps['ds4_gyro'] != true || aim.isNotEmpty);
    return card('DualShock 4', [
      if (caps['touch_mouse'] == true)
        action(
          'Touchpad and Gyro',
          () => editDs4('touch-mouse', selected, mouse, aim),
          enabled: pointerReady,
        ),
      if (caps['ds4_right_click'] == true) ...[
        action(
          'Touchpad Right-click',
          () => editDs4RightClick(selected, rightClick),
          enabled: rightClick.isNotEmpty && rightClickDaemonRequirement == null,
        ),
        if (rightClickDaemonRequirement != null || rightClick.isEmpty)
          Text(
            rightClickDaemonRequirement ??
                'Refresh to read the right-click setting.',
          ),
      ],
      if (caps['ds4_lightbar'] == true)
        action(
          'Light Bar Palette',
          () => editDs4('lightbar/palette', selected, lightbar),
          enabled: lightbar.isNotEmpty,
        ),
      if (controllerColour != null)
        action(
          'Controller Light Bar',
          () => editDs4('lightbar/controller', selected, controllerColour),
        ),
      if ((caps['touch_mouse'] == true && !pointerReady) ||
          (caps['ds4_lightbar'] == true && lightbar.isEmpty))
        Text(
          !_meetsVersion(daemonStatus?.version, '4.3.0')
              ? 'Update Companion Remote to v4.3.0 or later.'
              : 'Refresh to read the latest controller settings.',
        ),
    ]);
  }

  Future<void> editDs4RightClick(
    Map<String, dynamic> selected,
    Map<String, dynamic> settings,
  ) async {
    final target = service;
    final adapter = target.adapter;
    final index = selected['index'];
    final id = selected['id'];
    var enabled = settings['right_click'] == true;
    final value = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) => AlertDialog(
          title: const Text('DS4 Touchpad Right-click'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    'Right-click on the right half of the touchpad',
                  ),
                  value: enabled,
                  onChanged: (v) => update(() => enabled = v),
                ),
                const Text(
                  'This setting applies to the adapter. Off: the whole touchpad '
                  'clicks left. On: the left half clicks '
                  'left and the right half clicks right. A held click keeps its '
                  'button until release. Mouse output must also be enabled. '
                  'Saving does not restart the adapter.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, enabled),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (value == null || !mounted) return;
    await run(() async {
      final current = selectedDs4;
      if (service != target ||
          service.adapter != adapter ||
          current == null ||
          current['index'] != index ||
          current['id'] != id) {
        throw StateError(
          'Controller selection changed. Reopen DualShock 4 settings.',
        );
      }
      await target.api('ds4-mouse', payload: {'right_click': value});
      await load();
    });
  }

  Future<void> editDs4(
    String route,
    Map<String, dynamic> selected,
    Map<String, dynamic> settings, [
    Map<String, dynamic> aim = const {},
  ]) async {
    final target = service;
    final adapter = target.adapter;
    final pointer = route == 'touch-mouse';
    final palette = route == 'lightbar/palette';
    final title = pointer
        ? 'Touchpad and Gyro'
        : palette
        ? 'Light Bar Palette'
        : 'Controller Light Bar';
    bool enabled = settings['enabled'] == true;
    bool gyro = aim['enabled'] == true || aim['enabled'] == 1;
    int sensitivity = (aim['sensitivity'] as int? ?? 100).clamp(1, 200).toInt();
    int activation = aim['activation'] as int? ?? 0;
    int flags = aim['flags'] as int? ?? 0;
    int pause = aim['pause_button'] as int? ?? 255;
    int theme = settings['theme'] as int? ?? 0;
    int player = settings['player'] as int? ?? 0;
    bool custom = settings['custom_enabled'] == true;

    String hex(dynamic rgb) => (rgb as List)
        .map((channel) => (channel as int).toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    final colours = palette
        ? (settings['players'] as List).map(hex).toList()
        : pointer
        ? <String>[]
        : [hex(settings['rgb'])];
    final form = GlobalKey<FormState>();
    int paletteRevision = 0;
    final payload = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, update) {
          Widget toggle(String label, bool value, ValueChanged<bool> change) =>
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(label),
                value: value,
                onChanged: (v) => update(() => change(v)),
              );
          Widget choice(
            String label,
            int value,
            Map<int, String> options,
            ValueChanged<int> change,
          ) => DropdownButtonFormField<int>(
            key: ValueKey('$label:$value'),
            isExpanded: true,
            initialValue: options.containsKey(value)
                ? value
                : options.keys.first,
            decoration: InputDecoration(labelText: label),
            items: options.entries
                .map(
                  (item) => DropdownMenuItem(
                    value: item.key,
                    child: Text(item.value),
                  ),
                )
                .toList(),
            onChanged: (v) {
              if (v != null) update(() => change(v));
            },
          );
          Widget colourField(int index) => TextFormField(
            key: ValueKey('colour:$index:$paletteRevision'),
            initialValue: colours[index],
            decoration: InputDecoration(
              labelText: palette ? 'Player ${index + 1} color' : 'Custom color',
              prefixText: '#',
            ),
            maxLength: 6,
            validator: (value) =>
                RegExp(r'^[0-9A-Fa-f]{6}$').hasMatch(value ?? '')
                ? null
                : 'Enter six hex digits.',
            onChanged: (value) {
              colours[index] = value;
              if (palette && index < 2 && theme != 0) update(() => theme = 0);
            },
          );
          final buttons = [
            'Cross',
            'Circle',
            'Square',
            'Triangle',
            'L1',
            'R1',
            'L2',
            'R2',
            'Share',
            'Options',
            'L3',
            'R3',
            'PS',
            'Touchpad click',
          ];
          List<int> rgb(String value) => [
            for (final offset in [0, 2, 4])
              int.parse(value.substring(offset, offset + 2), radix: 16),
          ];
          return AlertDialog(
            title: Text(title),
            scrollable: true,
            content: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (pointer) ...[
                    const Text(
                      'These settings apply to the adapter. Mouse output requires single-controller MiSTer mode. Changes may restart the adapter.',
                    ),
                    toggle(
                      'Use touchpad as a USB mouse',
                      enabled,
                      (value) => enabled = value,
                    ),
                    if (aim.isNotEmpty) ...[
                      toggle(
                        'Experimental gyro mouse',
                        gyro,
                        (value) => gyro = value,
                      ),
                      Text('Sensitivity: $sensitivity%'),
                      Slider(
                        value: sensitivity.toDouble(),
                        min: 1,
                        max: 200,
                        divisions: 199,
                        onChanged: (value) =>
                            update(() => sensitivity = value.round()),
                      ),
                      choice('Activation', activation, {
                        0: 'Always',
                        1: 'Touchpad contact',
                        2: 'Hold L2',
                      }, (v) => activation = v),
                      choice('Hold to pause and recenter', pause, {
                        255: 'None',
                        for (var i = 0; i < buttons.length; i++) i: buttons[i],
                      }, (v) => pause = v),
                      for (final entry in {
                        1: 'Invert horizontal movement',
                        2: 'Invert vertical movement',
                        4: 'Use R2 for mouse click',
                      }.entries)
                        toggle(entry.value, flags & entry.key != 0, (value) {
                          flags = value
                              ? flags | entry.key
                              : flags & ~entry.key;
                        }),
                      const Text(
                        'Enable USB mouse output to use gyro. Hold pause while the controller is still to zero drift. R2 mouse click replaces gamepad R2.',
                      ),
                    ],
                  ] else if (palette) ...[
                    const Text('This palette applies to the adapter.'),
                    choice(
                      'Theme',
                      theme,
                      {0: 'Custom', 1: 'Sega', 2: 'Nintendo'},
                      (value) {
                        theme = value;
                        if (value == 0) return;
                        colours[0] = value == 1 ? '000040' : '400000';
                        colours[1] = value == 1 ? '402000' : '004000';
                        paletteRevision++;
                      },
                    ),
                    for (var i = 0; i < colours.length; i++) colourField(i),
                  ] else ...[
                    Text('${selected['name'] ?? 'DualShock 4'}'),
                    toggle(
                      'Override with a custom color',
                      custom,
                      (value) => custom = value,
                    ),
                    if (custom)
                      colourField(0)
                    else
                      choice('Player color', player, {
                        0: 'Automatic',
                        for (var i = 1; i <= 4; i++) i: 'Player $i',
                      }, (v) => player = v),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () {
                  if (form.currentState?.validate() != true) return;
                  Navigator.pop(ctx, <String, dynamic>{
                    if (pointer) 'enabled': enabled,
                    if (pointer && aim.isNotEmpty)
                      'ds4_aim': {
                        'enabled': gyro,
                        'sensitivity': sensitivity,
                        'activation': activation,
                        'flags': flags,
                        'pause_button': pause,
                      },
                    if (palette) 'theme': theme,
                    if (palette) 'players': colours.map(rgb).toList(),
                    if (!pointer && !palette) ...{
                      'index': selected['index'],
                      'id': selected['id'],
                      'player': player,
                      'custom_enabled': custom,
                      'rgb': custom ? rgb(colours.single) : settings['rgb'],
                    },
                  });
                },
                child: const Text('Save'),
              ),
            ],
          );
        },
      ),
    );
    if (payload == null || !mounted) return;
    await run(() async {
      final current = selectedDs4;
      if (service != target ||
          service.adapter != adapter ||
          current == null ||
          current['index'] != selected['index'] ||
          current['id'] != selected['id']) {
        throw StateError(
          'Controller selection changed. Reopen DualShock 4 settings.',
        );
      }
      final result = await target.api(route, payload: payload);
      if (bbMap(result['mouse'])['restart_required'] == true) {
        for (var attempt = 0; attempt < 4; attempt++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          if (!mounted || service != target || service.adapter != adapter)
            return;
          Map<String, dynamic> latest;
          try {
            latest = bbMap((await target.api('status'))['status']);
          } catch (_) {
            continue;
          }
          if (latest['detected'] == true &&
              bbMap(latest['touch_mouse'])['active'] == payload['enabled'] &&
              bbMap(latest['ds4_aim'])['restart_required'] != true) {
            await load();
            return;
          }
        }
        if (mounted)
          setState(
            () =>
                message = 'Settings saved. Refresh after the adapter restarts.',
          );
      } else {
        await load();
      }
    });
  }

  Widget controllerDetails() => card('Controllers and profiles', [
    pick('Controller', controller, {
      for (final c in controllers)
        c['index'] as int:
            '${c['name']} · ${c['connected'] == true ? 'Connected' : 'Offline'}',
    }, selectController),
    controllerModelSetting(),
    outputOverrideSetting(),
    if (profiles.isNotEmpty)
      pick(
        'Profile',
        profileIndex,
        {for (final p in profiles) p['index'] as int: '${p['name']}'},
        (i) async {
          if (!await discard() || !mounted) return;
          await run(() async {
            profileIndex = i;
            dirty = false;
            await load();
          });
        },
      ),
    Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        action('Create', () => profileAction('create')),
        action(
          'Duplicate',
          () => profileAction('duplicate'),
          enabled: profile.isNotEmpty,
        ),
        action(
          'Activate',
          () => profileAction('select'),
          enabled: live && profile.isNotEmpty,
        ),
        action(
          'Delete',
          () => profileAction('delete'),
          enabled: profileIndex != 0 && profile.isNotEmpty,
        ),
      ],
    ),

    if (profile.isNotEmpty) ...[
      Text(live ? 'Connected controller' : 'Stored controller · Offline'),
      for (final edit in editorSections)
        ListTile(
          title: Text(edit),
          trailing: const Icon(Icons.chevron_right),
          onTap: busy
              ? null
              : () {
                  editorSection = edit;
                  navigate('Profile Editor');
                },
        ),
      action('Controller Tester', startTester, enabled: live),
      action('Disconnect Controller', () async {
        if (await confirm('Disconnect this controller?'))
          await command('controllers/disconnect', {});
      }, enabled: live),
    ],
  ]);
  String macroLabel(int slot) {
    final macro = bbList(profile['macros']).elementAtOrNull(slot) ?? {};
    final title = '${macro['name'] ?? ''}'.isEmpty
        ? 'Macro ${slot + 1}'
        : '${macro['name']}';
    return '$title${macro['enabled'] == true || macro['enabled'] == 1 ? '' : ' (disabled)'}';
  }

  void setTurboMode(int mode) {
    final mapping = List<int>.from(profile['map'] as List? ?? []);
    for (var i = 0; i < mapping.length; i++) {
      if (mapping[i] == 20 || mapping[i] == 21)
        mapping[i] = mode == 2 ? 21 : 20;
    }
    setState(() {
      profile['map'] = mapping;
      profile['turbo_control_mode'] = mode;
      dirty = true;
    });
  }

  Widget profileEditor() => card('${name.text} · $editorSection', [
    Text(
      live
          ? 'Editing connected controller'
          : 'Editing stored settings for an offline controller',
    ),
    if (editorSection == 'Advanced') ...[
      TextField(
        controller: name,
        maxLength: 23,
        enabled: !busy,
        decoration: const InputDecoration(labelText: 'Profile name'),
        onChanged: (_) => setState(() => dirty = true),
      ),
    ],
    if (editorSection == 'Mapping') ...[
      Wrap(
        spacing: 8,
        children: [
          action(
            'Reset Mapping',
            () => change(
              'map',
              List.generate(
                (profile['map'] as List?)?.length ?? 26,
                (i) => i < 16 ? i : 22,
              ),
            ),
          ),
          action(
            'Identify Button',
            () => captureButton((i) {
              message = 'Pressed: ${labels[i]}';
              mappingFocus = i;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final ctx = mappingKeys[i]?.currentContext;
                if (ctx != null)
                  Scrollable.ensureVisible(
                    ctx,
                    duration: const Duration(milliseconds: 250),
                    alignment: 0.2,
                  );
              });
            }, edit: false),
            enabled: live,
          ),
        ],
      ),
      for (final input in physical)
        KeyedSubtree(
          key: mappingKeys.putIfAbsent(input, () => GlobalKey()),
          child: Row(
            children: [
              Expanded(
                child: pick(
                  labels[input],
                  ((profile['map'] as List?)?.elementAtOrNull(input) as num?)
                          ?.toInt() ??
                      input,
                  {
                    for (var i = 0; i < 16 && i < labels.length; i++)
                      i: labels[i],
                    if (!multi && feature('macros'))
                      for (var i = 0; i < 4; i++) 16 + i: macroLabel(i),
                    if (!multi && feature('turbo'))
                      (profile['turbo_control_mode'] == 2 ? 21 : 20):
                          'Turbo control',
                    if (!lite &&
                        multi &&
                        ((profile['map'] as List?)?.elementAtOrNull(input)
                                    as num? ??
                                0) >=
                            16 &&
                        ((profile['map'] as List?)?.elementAtOrNull(input)
                                    as num? ??
                                0) <=
                            21)
                      ((profile['map'] as List)[input] as num).toInt():
                          'Saved special mapping (inactive)',
                    22: 'Disabled',
                  },
                  (v) {
                    final mapping = List<int>.from(
                      profile['map'] as List? ?? List.generate(26, (i) => i),
                    );
                    mapping[input] = v;
                    change('map', mapping);
                  },
                ),
              ),
              IconButton(
                tooltip: 'Capture destination for ${labels[input]}',
                onPressed: busy || !live
                    ? null
                    : () => captureButton((button) {
                        if (button >= 16) {
                          message =
                              'This extended input cannot be a direct output.';
                          return;
                        }
                        final mapping = List<int>.from(profile['map'] as List);
                        mapping[input] = button;
                        profile['map'] = mapping;
                      }),
                icon: Icon(
                  mappingFocus == input
                      ? Icons.touch_app
                      : Icons.gamepad_outlined,
                ),
              ),
            ],
          ),
        ),
    ],
    if (feature('profile_tuning') && editorSection == 'Analog') ...[
      for (final item in [
        ('Invert Left X', 'invert_x'),
        ('Invert Left Y', 'invert_y'),
        ('Invert Right X', 'invert_rx'),
        ('Invert Right Y', 'invert_ry'),
      ])
        if (bbMap(profileMeta['capabilities'])[item.$2.contains('rx') ||
                    item.$2.contains('ry')
                ? 'right_stick'
                : 'left_stick'] !=
            false)
          toggle(item.$1, item.$2),
      if (bbMap(profileMeta['capabilities'])['left_stick'] != false)
        slider('Left stick deadzone (%)', 'deadzone_left', 0, 50),
      if (bbMap(profileMeta['capabilities'])['right_stick'] != false)
        slider('Right stick deadzone (%)', 'deadzone_right', 0, 50),
      if (bbMap(profileMeta['capabilities'])['left_trigger'] != false ||
          bbMap(profileMeta['capabilities'])['right_trigger'] != false)
        slider('Trigger deadzone (%)', 'trigger_deadzone', 0, 50),
    ],
    if (!multi && feature('turbo') && editorSection == 'Turbo') ...[
      toggle('Enable Turbo', 'turbo_enabled'),
      pick(
        'Control mode',
        (profile['turbo_control_mode'] as num?)?.toInt() ?? 0,
        {
          0: 'Modifier + target button',
          1: 'Dedicated button: toggle',
          2: 'Dedicated button: hold',
        },
        setTurboMode,
      ),
      pick(
        'Shortcut modifier',
        (profile['turbo_modifier'] as num?)?.toInt() ?? 255,
        physicalChoices,
        (v) => change('turbo_modifier', v),
      ),
      action(
        'Capture Modifier',
        () => captureButton((i) {
          profile['turbo_modifier'] = i;
        }),
        enabled: live,
      ),
      pick(
        'Dedicated control button',
        (profile['turbo_control_button'] as num?)?.toInt() ?? 255,
        physicalChoices,
        (v) => change('turbo_control_button', v),
      ),
      action(
        'Capture Control Button',
        () => captureButton((i) {
          profile['turbo_control_button'] = i;
        }),
        enabled: live,
      ),
      slider('Turbo rate (Hz)', 'turbo_rate_hz', 1, 30),
      mask(
        'Turbo outputs',
        (profile['turbo_mask'] as num?)?.toInt() ?? 0,
        (v) => change('turbo_mask', v),
      ),
    ],
    if (!multi && feature('macros') && editorSection == 'Macros') ...[
      for (var i = 0; i < 4; i++) macroEditor(i),
    ],
    if (editorSection == 'Advanced' && !multi && status['output_mode'] == 1)
      pick(
        'MiSTer mapping identity',
        identityTarget,
        {
          -1: 'Separate mapping',
          for (final p in profiles)
            if (p['index'] != profileIndex)
              p['index'] as int: 'Share with ${p['name']}',
        },
        (v) => setState(() {
          identityTarget = v;
          dirty = true;
        }),
      ),
    if (editorSection == 'Advanced')
      SelectableText(
        'Bluetooth ID: ${controllers.firstWhere((c) => c['index'] == controller, orElse: () => {})['bluetooth_id'] ?? '-'}\nMiSTer virtual PID: ${profile['mister_identity'] ?? '-'}',
      ),
  ]);
  Widget macroEditor(int slot) {
    final macros = bbList(profile['macros']);
    while (macros.length < 4) {
      macros.add({'enabled': false, 'name': '', 'output_mask': 0});
    }
    final macro = macros[slot];
    void changed(String key, dynamic value) {
      macro[key] = value;
      change('macros', macros);
    }

    final mapping = List<int>.from(profile['map'] as List? ?? []);
    final assigned = mapping.indexOf(16 + slot);
    void assign(int input) {
      for (var i = 0; i < mapping.length; i++) {
        if (mapping[i] == 16 + slot) mapping[i] = i < 16 ? i : 22;
      }
      if (input != 255 && input < mapping.length) mapping[input] = 16 + slot;
      change('map', mapping);
    }

    return Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Macro ${slot + 1}',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          TextFormField(
            key: ValueKey('macro:$controller:$profileIndex:$slot'),
            initialValue: '${macro['name'] ?? ''}',
            maxLength: 15,
            enabled: !busy,
            decoration: const InputDecoration(labelText: 'Macro name'),
            onChanged: (v) => changed('name', v),
          ),
          SwitchListTile(
            title: const Text('Enabled'),
            value: macro['enabled'] == true || macro['enabled'] == 1,
            onChanged: busy ? null : (v) => changed('enabled', v),
          ),
          pick(
            'Activation button',
            assigned < 0 ? 255 : assigned,
            physicalChoices,
            assign,
          ),
          action(
            'Capture Activation',
            () => captureButton(assign),
            enabled: live,
          ),
          mask(
            'Output buttons',
            (macro['output_mask'] as num?)?.toInt() ?? 0,
            (v) => changed('output_mask', v),
          ),
        ],
      ),
    );
  }

  Future<void> controllerMenu(Map<String, dynamic> c) async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('${c['name']}'),
              subtitle: Text('${c['bluetooth_id'] ?? '-'}'),
            ),
            for (final action in [
              'Manage Profiles',
              'Rename',
              'Forget',
              if ('${c['bluetooth_id'] ?? ''}'.isNotEmpty) 'Block Device',
            ])
              ListTile(
                title: Text(action),
                onTap: () => Navigator.pop(ctx, action),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (choice == 'Manage Profiles') navigate('Controller:${c['index']}');
    if (choice == 'Rename') {
      final value = await ask('Rename controller', value: '${c['name']}');
      if (value != null)
        await command('controllers/rename', {
          'index': c['index'],
          'name': value,
        });
    }
    if (choice == 'Forget' &&
        await confirm('Forget ${c['name']} and its profiles?'))
      await command('controllers/forget', {'index': c['index']}, reset: true);
    if (choice == 'Block Device' &&
        await confirm('Forget and block ${c['name']} until it is unblocked?'))
      await command('blocked-devices/block', {
        'id': c['bluetooth_id'],
        'name': c['name'],
      }, reset: true);
  }

  Widget controllerPage() => Column(
    children: [
      TextField(
        decoration: const InputDecoration(
          labelText: 'Search paired controllers',
          prefixIcon: Icon(Icons.search),
        ),
        onChanged: (v) => setState(() => controllerSearch = v),
      ),
      const SizedBox(height: 12),
      for (final c in controllers.where(
        (c) => '${c['name']} ${c['bluetooth_id'] ?? ''}'.toLowerCase().contains(
          controllerSearch.toLowerCase(),
        ),
      ))
        Card(
          child: ListTile(
            leading: Icon(
              c['connected'] == true
                  ? Icons.sports_esports
                  : Icons.gamepad_outlined,
            ),
            title: Text('${c['name']}'),
            subtitle: Text(
              '${c['connected'] == true ? 'Connected' : 'Offline'} · ${c['bluetooth_id'] ?? ''}',
            ),
            onTap: busy ? null : () => navigate('Controller:${c['index']}'),
            trailing: IconButton(
              tooltip: 'Controller actions',
              onPressed: busy ? null : () => controllerMenu(c),
              icon: const Icon(Icons.more_vert),
            ),
          ),
        ),
    ],
  );
  Widget blockedPage() => card('Blocked Devices', [
    const Text('Blocked devices cannot pair or occupy a controller slot.'),
    for (final b in blocked)
      ListTile(
        title: Text('${b['name'] ?? 'Bluetooth Device'}'),
        subtitle: Text('${b['id'] ?? ''}'),
        trailing: action('Unblock', () async {
          if (await confirm('Allow this device to pair again?'))
            await command('blocked-devices/unblock', {'id': b['id']});
        }),
      ),
    if (blocked.isEmpty) const Text('No blocked devices.'),
  ]);
  Widget tester() => card('Controller Tester', [
    Text('Rumble strength: $rumbleStrength'),
    Slider(
      value: rumbleStrength.toDouble(),
      min: 0,
      max: 255,
      divisions: 255,
      onChanged: busy
          ? null
          : (v) => setState(() => rumbleStrength = v.round()),
    ),
    const Text(
      'Physical inputs and remapped output are shown below. Testing stops when you leave this tab.',
    ),
    Wrap(
      spacing: 8,
      children: [
        action(testing ? 'Stop Tester' : 'Start Tester', () {
          if (testing) {
            setState(stopCapture);
          } else {
            startTester();
          }
        }, enabled: live),
        action(
          'Test Rumble',
          () =>
              command('rumble', {'strength': rumbleStrength, 'duration': 500}),
          enabled: capture['rumble_supported'] == true,
        ),
      ],
    ),
    Text(
      'Battery: ${capture['battery_supported'] == true ? '${capture['battery_percent']}%' : 'Unavailable'}',
    ),
    for (final view in ['Physical', 'Remapped']) ...[
      const Divider(),
      Text(view, style: Theme.of(context).textTheme.titleSmall),
      Builder(
        builder: (ctx) {
          final data = view == 'Physical' ? capture : bbMap(capture['output']);
          final buttons = (data['buttons'] as num?)?.toInt() ?? 0;
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 6,
                children: [
                  for (final i
                      in view == 'Physical'
                          ? physical
                          : List.generate(16, (i) => i))
                    Chip(
                      label: Text(
                        i < labels.length ? labels[i] : 'Button ${i + 1}',
                      ),
                      backgroundColor: buttons & (1 << i) != 0
                          ? Theme.of(context).colorScheme.primaryContainer
                          : null,
                    ),
                ],
              ),
              Text(
                'D-pad: ${data['dpad'] ?? data['hat'] ?? 0}\nLeft: ${data['x'] ?? 0}, ${data['y'] ?? 0} · Right: ${data['rx'] ?? 0}, ${data['ry'] ?? 0}\nTriggers: ${data['lt'] ?? 0} / ${data['rt'] ?? 0}',
              ),
            ],
          );
        },
      ),
    ],
  ]);
  Widget firmwarePage() => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      card('Adapter and Firmware', [
        if (status['detected'] == true && !firmwareReady)
          Text(
            'Update Companion Remote to v${BlueBridgeCapabilities.updateDaemonMinimum(status)} to install firmware with device verification.',
          ),
        Text(
          '${status['adapter_name'] ?? 'MC BlueBridge adapter'}\nFirmware v${status['firmware'] ?? '?'} · Schema ${status['config_schema'] ?? '?'}',
        ),
        Wrap(
          spacing: 8,
          children: [
            action('Rename Adapter', () async {
              final v = await ask(
                'Rename adapter',
                value: '${status['adapter_name'] ?? ''}',
                limit: 31,
              );
              if (v != null) await command('adapter/rename', {'name': v});
            }),
            action(
              'Reset Adapter Name',
              () => command('adapter/rename', {'name': ''}),
            ),
          ],
        ),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: configuration,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Configuration after update',
          ),
          items: const [
            DropdownMenuItem(
              value: 'preserve',
              child: Text('Preserve Configuration'),
            ),
            DropdownMenuItem(
              value: 'reset',
              child: Text('Reset Configuration'),
            ),
          ],
          onChanged: busy ? null : (v) => setState(() => configuration = v!),
        ),
        const SizedBox(height: 12),
        Text(
          release['available'] == true
              ? 'Available firmware: v${release['version']}'
              : '${release['message'] ?? 'Check for an online firmware update.'}',
        ),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            action(
              'Check for Updates',
              () => run(() async {
                final result = bbMap(
                  (await service.api('firmware/releases?force=1'))['release'],
                );
                if (mounted) setState(() => release = result);
              }),
              enabled: firmwareReady,
            ),
            action(
              'Download & Update',
              () => firmware(true),
              enabled:
                  firmwareReady &&
                  release['edition'] ==
                      BlueBridgeCapabilities.edition(status) &&
                  release['available'] == true &&
                  release['update_available'] == true,
            ),
            action(
              'Choose UF2 & Update',
              () => firmware(false),
              enabled: firmwareReady,
            ),
          ],
        ),
      ]),
      const SizedBox(height: 12),
      card('Configuration Backup', [
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            action(
              'Export Configuration',
              () =>
                  export('config/export', 'MC-BlueBridge-Backup.bbconfig', ''),
            ),
            action('Import Configuration', importConfig),
            action('Reset Configuration', () async {
              if (await confirm(
                'Reset settings and forget all controllers? Export a backup first.',
              ))
                await command('config/reset', {}, reset: true);
            }),
          ],
        ),
      ]),
    ],
  );
  Widget diagnosticsPage() => card('Diagnostics', [
    Text(
      '${diagnostics['capturing'] == true ? 'Capturing' : 'Capture stopped'} · ${diagnostics['event_count'] ?? 0} events',
    ),
    Wrap(
      spacing: 8,
      runSpacing: 4,
      children: [
        action(
          'Start Capture',
          () => run(() async {
            final d = bbMap(
              (await service.api(
                'diagnostics/start',
                payload: {},
              ))['diagnostics'],
            );
            if (mounted) setState(() => diagnostics = d);
          }),
          enabled: diagnostics['capturing'] != true,
        ),
        action(
          'Stop Capture',
          () => run(() async {
            final d = bbMap(
              (await service.api(
                'diagnostics/stop',
                payload: {},
              ))['diagnostics'],
            );
            if (mounted) setState(() => diagnostics = d);
          }),
          enabled: diagnostics['capturing'] == true,
        ),
        action(
          'Export Report',
          () => export(
            'diagnostics/report',
            'BlueBridge-Diagnostics.json',
            'report',
          ),
        ),
      ],
    ),
    SelectableText(const JsonEncoder.withIndent('  ').convert(diagnostics)),
  ]);
  Future<void> runDaemon(String command) async {
    if (busy || daemonCommand || !connection.isConnected) return;
    if (backgroundBusy) await backgroundDone?.future;
    if (!mounted) return;
    stopCapture();
    setState(() => daemonCommand = true);
    final title = switch (command) {
      'install' =>
        daemonStatus?.installed == true
            ? 'Update Remote Daemon'
            : 'Install Remote Daemon',
      'uninstall' => 'Uninstall Remote Daemon',
      'start-stop' =>
        daemonStatus?.running == true
            ? 'Stop Remote Daemon'
            : 'Start Remote Daemon',
      'toggle-boot' =>
        daemonStatus?.startupEnabled == true
            ? 'Disable Remote Start on Boot'
            : 'Enable Remote Start on Boot',
      _ => 'Remote Daemon',
    };
    try {
      final success =
          await Navigator.of(context).push<bool>(
            MaterialPageRoute(
              builder: (_) => ScriptTaskLogScreen(
                title: title,
                runningLabel: 'Running $title...',
                completedLabel: '$title completed.',
                taskRunner: (onLogLine) => remote.runDaemonCommandStream(
                  command,
                  onLogLine: onLogLine,
                ),
              ),
            ),
          ) ??
          false;
      if (!mounted) return;
      await refresh();
      if (!success && mounted)
        setState(() => message = '$title finished with errors.');
    } finally {
      if (mounted) setState(() => daemonCommand = false);
    }
  }

  Future<void> uninstallDaemon() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Uninstall Remote Daemon'),
        content: const Text(
          'This will stop Companion Remote, disable start on boot, remove the daemon files, and remove the script from the MiSTer.\n\nContinue?',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Uninstall'),
          ),
        ],
      ),
    );
    if (approved == true) await runDaemon('uninstall');
  }

  List<Widget> daemonPanels() {
    final d = daemonStatus;
    final checking = daemonChecking;
    return [
      RemoteDaemonStatusPanel(
        installed: checking
            ? 'Checking...'
            : d?.installed == true
            ? 'Installed'
            : 'Not Installed',
        running: checking
            ? 'Checking...'
            : d?.running == true
            ? 'Running'
            : 'Not Running',
        startup: checking
            ? 'Checking...'
            : d?.startupEnabled == true
            ? 'Enabled'
            : 'Disabled',
        version: checking
            ? 'Checking...'
            : d == null
            ? 'Unknown'
            : formatRemoteDaemonVersion(d),
      ),
      const SizedBox(height: 12),
      RemoteDaemonManagementPanel(
        status: d,
        connected: connection.isConnected,
        busy: busy || daemonCommand || checking,
        onRefresh: refresh,
        onCommand: runDaemon,
        onUninstall: uninstallDaemon,
      ),
      if (d?.error.isNotEmpty == true)
        Padding(padding: const EdgeInsets.only(top: 8), child: Text(d!.error)),
      const SizedBox(height: 16),
    ];
  }

  Widget deviceIndicator(Map<String, dynamic> current) {
    final label = BlueBridgeCapabilities.label(current);
    if (!connection.isConnected ||
        connectionIssue != null ||
        current['detected'] != true ||
        label == null) {
      return const SizedBox.shrink();
    }
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Align(
        alignment: AlignmentDirectional.centerStart,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: colors.secondaryContainer,
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.memory, size: 18, color: colors.onSecondaryContainer),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    color: colors.onSecondaryContainer,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: section == 'Overview',
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) back();
      },
      child: SafeArea(
        top: false,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
              child: Row(
                children: [
                  if (section != 'Overview')
                    IconButton(
                      tooltip: 'Back',
                      onPressed: busy ? null : back,
                      icon: const Icon(Icons.arrow_back),
                    ),
                  Expanded(
                    child: Text(
                      section == 'Overview'
                          ? 'MC BlueBridge'
                          : section == 'Profile Editor'
                          ? editorSection
                          : section,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh',
                    onPressed: busy || daemonCommand || !connection.isConnected
                        ? null
                        : refresh,
                    icon: const Icon(Icons.refresh),
                  ),
                ],
              ),
            ),
            ValueListenableBuilder<Map<String, dynamic>>(
              valueListenable: statusView,
              builder: (context, current, child) => deviceIndicator(current),
            ),
            if (busy) const LinearProgressIndicator(),
            if (connectionIssue != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Text(
                  'Connection interrupted. Refresh to reconnect. $connectionIssue',
                ),
              ),
            if (message.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 6,
                ),
                child: Text(message),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: refresh,
                child: ListView(
                  controller: scroll,
                  key: PageStorageKey('bluebridge:$section:$editorSection'),
                  padding: const EdgeInsets.all(12),
                  children: [
                    if (section == 'Overview') ...[
                      ...daemonPanels(),
                      if (adapters.isNotEmpty)
                        DropdownButtonFormField<String>(
                          initialValue: service.adapter,
                          key: ValueKey(service.adapter),
                          isExpanded: true,
                          decoration: const InputDecoration(
                            labelText: 'Adapter',
                          ),
                          items: adapters
                              .map(
                                (a) => DropdownMenuItem(
                                  value: '${a['id']}',
                                  child: Text(
                                    '${a['name'] ?? 'MC BlueBridge adapter'}',
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              )
                              .toList(),
                          onChanged: busy
                              ? null
                              : (id) {
                                  if (id != null) chooseAdapter(id);
                                },
                        ),
                      const SizedBox(height: 12),
                      if (adapters.isEmpty) ...[
                        Text(
                          connection.isConnected
                              ? 'No adapters detected. Connect BlueBridge to your MiSTer, then refresh.'
                              : 'Connect to MiSTer to manage MC BlueBridge.',
                        ),
                      ] else
                        overview(),
                    ],
                    if (section == 'Controller') ...[
                      controllerDetails(),
                      ValueListenableBuilder<Map<String, dynamic>>(
                        valueListenable: statusView,
                        builder: (context, value, child) => ds4Settings(),
                      ),
                    ],
                    if (section == 'Adapter Settings')
                      ValueListenableBuilder<Map<String, dynamic>>(
                        valueListenable: statusView,
                        builder: (context, value, child) => adapterSettings(),
                      ),
                    if (section == 'Profile Editor' && profile.isNotEmpty)
                      profileEditor(),
                    if (section == 'Paired Controllers') controllerPage(),
                    if (section == 'Blocked Devices') blockedPage(),
                    if (section == 'Firmware & Configuration') firmwarePage(),

                    if (section == 'Tester')
                      ValueListenableBuilder<Map<String, dynamic>>(
                        valueListenable: captureView,
                        builder: (context, value, child) => tester(),
                      ),
                    if (section == 'Diagnostics')
                      ValueListenableBuilder<Map<String, dynamic>>(
                        valueListenable: diagnosticsView,
                        builder: (context, value, child) => diagnosticsPage(),
                      ),
                  ],
                ),
              ),
            ),
            if (section == 'Profile Editor')
              Padding(
                padding: const EdgeInsets.all(12),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        dirty ? 'Unsaved changes' : 'All changes saved',
                      ),
                    ),
                    FilledButton(
                      onPressed: busy || !dirty ? null : save,
                      child: const Text('Save Profile'),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  void back() {
    navigate(
      section == 'Profile Editor' || section == 'Tester'
          ? 'Controller'
          : 'Overview',
    );
  }
}
