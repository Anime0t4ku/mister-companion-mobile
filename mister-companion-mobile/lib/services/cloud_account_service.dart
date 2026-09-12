import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/mister_device.dart';
import '../models/update_all_extra_source.dart';
import 'config_repository.dart';
import 'update_all_sources_repository.dart';

const String _cloudApiBaseUrl = 'https://api.mistercompanion.org';
const String _clientType = 'mobile';
// This is an official-client signature hurdle, not an account credential.
// The matching value must be configured for official_clients.mobile on the backend.
const String _officialApiSecret =
    '6db439d88aed1047c5e46b23d226e6bca8065cbf144e06858166edd86de66488';

String _uuidV4() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  String h(int value) => value.toRadixString(16).padLeft(2, '0');
  final hex = bytes.map(h).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
      '${hex.substring(16, 20)}-${hex.substring(20)}';
}

bool _isUuid(String value) => RegExp(
      r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      caseSensitive: false,
    ).hasMatch(value.trim());

String _normalizeIni(String value) {
  final lines = value
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n')
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty);
  return lines.join('\n').trim();
}

class CloudPairingSession {
  final String pairingId;
  final String deviceSecret;
  final String userCode;
  final String verificationUrl;
  final int expiresIn;

  const CloudPairingSession({
    required this.pairingId,
    required this.deviceSecret,
    required this.userCode,
    required this.verificationUrl,
    required this.expiresIn,
  });
}

class ProfileSyncConflict {
  final MiSTerDevice local;
  final MiSTerDevice cloud;
  final String reason;

  const ProfileSyncConflict({
    required this.local,
    required this.cloud,
    required this.reason,
  });
}

class ProfileConflictResolution {
  final String action; // use_local, use_cloud, keep_both
  final String localName;
  final String cloudName;

  const ProfileConflictResolution({
    required this.action,
    required this.localName,
    required this.cloudName,
  });
}

class UpdateAllSourceSyncConflict {
  final UpdateAllExtraSource local;
  final UpdateAllExtraSource cloud;
  final String reason;

  const UpdateAllSourceSyncConflict({
    required this.local,
    required this.cloud,
    required this.reason,
  });
}

class UpdateAllSourceConflictResolution {
  final String action; // keep_local, keep_cloud
  const UpdateAllSourceConflictResolution(this.action);
}

typedef ProfileConflictResolver = Future<ProfileConflictResolution?> Function(
  ProfileSyncConflict conflict,
  Set<String> reservedNames,
);
typedef UpdateAllSourceConflictResolver =
    Future<UpdateAllSourceConflictResolution?> Function(
  UpdateAllSourceSyncConflict conflict,
);

class CloudAccountService {
  static final CloudAccountService instance = CloudAccountService._();
  CloudAccountService._();

  static const _storage = FlutterSecureStorage();
  static const _accessTokenKey = 'companion_cloud_access_token';
  static const _refreshTokenKey = 'companion_cloud_refresh_token';
  static const _accessExpiryKey = 'companion_cloud_access_expiry';
  static const _refreshExpiryKey = 'companion_cloud_refresh_expiry';
  static const _linkedDeviceKey = 'companion_cloud_linked_device';
  static const _profileStateKey = 'companion_cloud_profile_sync_state';
  static const _sourceStateKey = 'companion_cloud_update_all_sync_state';

  final StreamController<void> _changes = StreamController<void>.broadcast();
  final ConfigRepository _configRepository = ConfigRepository();
  final UpdateAllSourcesRepository _sourcesRepository =
      UpdateAllSourcesRepository();

  Stream<void> get stateChanges => _changes.stream;

  bool _initialized = false;
  bool _linked = false;
  bool _syncing = false;
  bool _syncActive = false;
  String _inactiveReason = '';
  String _friendlyName = '';
  String _tier = '';
  String _appVersion = '0.0.0';
  bool _syncInProgress = false;
  Timer? _revisionTimer;
  ProfileConflictResolver? _profileResolver;
  UpdateAllSourceConflictResolver? _sourceResolver;

  bool get isLinked => _linked;
  bool get isSyncing => _syncing;
  bool get isSyncActive => _linked && _syncActive && !_syncing;
  String get inactiveReason => _inactiveReason;
  String get friendlyName => _friendlyName;
  String get tier => _tier;
  String get statusLabel => !_linked
      ? 'Inactive'
      : _syncing
          ? 'Syncing'
          : _syncActive
              ? 'Active'
              : 'Inactive';

  Future<void> initialize({
    ProfileConflictResolver? profileResolver,
    UpdateAllSourceConflictResolver? sourceResolver,
  }) async {
    if (profileResolver != null) _profileResolver = profileResolver;
    if (sourceResolver != null) _sourceResolver = sourceResolver;
    if (!_initialized) {
      final packageInfo = await PackageInfo.fromPlatform();
      _appVersion = packageInfo.version;
      final storedDevice = await _storage.read(key: _linkedDeviceKey);
      _linked = storedDevice != null && storedDevice.trim().isNotEmpty;
      if (_linked) {
        try {
          final value = jsonDecode(storedDevice!) as Map<String, dynamic>;
          _friendlyName = (value['friendly_name'] ?? '').toString();
        } catch (_) {}
      }
      _initialized = true;
      _notify();
    }

    if (_linked) {
      try {
        await connectAndSync(
          profileResolver: profileResolver,
          sourceResolver: sourceResolver,
        );
      } catch (_) {
        // Status/reason are set by connectAndSync/request handling.
      }
      _startRevisionWatcher();
    }
  }

  Future<CloudPairingSession> startLink(String friendlyName) async {
    await initialize();
    final body = await _request(
      'POST',
      '/devices/link/start',
      {
        'friendly_name': friendlyName.trim(),
        'client_type': _clientType,
        'platform': Platform.operatingSystem,
        'architecture': Abi.current().toString().split('.').last,
        'app_version': _appVersion,
      },
      authenticated: false,
      retryAuth: false,
    );
    return CloudPairingSession(
      pairingId: (body['pairing_id'] ?? '').toString(),
      deviceSecret: (body['device_secret'] ?? '').toString(),
      userCode: (body['user_code'] ?? '').toString(),
      verificationUrl: (body['verification_url'] ?? '$_cloudApiBaseUrl/account/')
          .toString(),
      expiresIn: (body['expires_in'] as num?)?.toInt() ?? 180,
    );
  }

  Future<String> pollLink(CloudPairingSession pairing) async {
    final body = await _request(
      'POST',
      '/devices/link/status',
      {
        'pairing_id': pairing.pairingId,
        'device_secret': pairing.deviceSecret,
      },
      authenticated: false,
      retryAuth: false,
      allowStatusErrors: true,
    );
    final status = (body['status'] ?? '').toString();
    if (status == 'linked') {
      final session = body['session'];
      final device = body['device'];
      if (session is Map && device is Map) {
        await _storeSession(Map<String, dynamic>.from(session));
        await _storage.write(
          key: _linkedDeviceKey,
          value: jsonEncode(Map<String, dynamic>.from(device)),
        );
        _linked = true;
        _friendlyName = (device['friendly_name'] ?? '').toString();
        _syncActive = false;
        _inactiveReason = '';
        _notify();
      }
    }
    return status;
  }

  Future<void> unlink() async {
    _stopRevisionWatcher();
    if (_linked) {
      try {
        await _request('POST', '/device/unlink', const {});
      } catch (_) {}
    }
    await _clearSession(clearDevice: true);
    await _clearSyncState();
    _linked = false;
    _syncing = false;
    _syncActive = false;
    _friendlyName = '';
    _tier = '';
    _inactiveReason = '';
    _notify();
  }

  Future<Map<String, dynamic>> connectAndSync({
    ProfileConflictResolver? profileResolver,
    UpdateAllSourceConflictResolver? sourceResolver,
  }) async {
    if (profileResolver != null) _profileResolver = profileResolver;
    if (sourceResolver != null) _sourceResolver = sourceResolver;
    if (_syncInProgress) return const {'status': 'busy'};
    if (!_linked) return const {'status': 'not_linked'};
    _syncInProgress = true;
    _setSyncing(true);
    try {
      final connect = await _request(
        'POST',
        '/device/connect',
        const {},
        allowStatusErrors: true,
      );
      if (connect['error'] != null) {
        _handleAccessError(connect);
        return connect;
      }
      final entitlement = connect['entitlement'];
      if (entitlement is Map) {
        _tier = (entitlement['tier_name'] ?? entitlement['tier'] ?? '').toString();
      }

      final profileResult = await syncProfiles(resolver: profileResolver);
      if (profileResult['status'] == 'resolution_required') {
        _setInactive('Profile sync needs attention before it can continue.');
        return profileResult;
      }
      if (profileResult['status'] == 'paused') {
        _setInactive(
          'Profile sync is paused after cloud-data deletion. Resume it from the Companion Cloud dashboard.',
        );
        return profileResult;
      }

      final sourceResult = await syncUpdateAllSources(resolver: sourceResolver);
      if (sourceResult['status'] == 'resolution_required') {
        _setInactive(
          'Update_All custom source sync needs attention before it can continue.',
        );
        return sourceResult;
      }
      if (sourceResult['status'] == 'paused') {
        _setInactive(
          'Update_All custom source sync is paused after cloud-data deletion. Resume it from the Companion Cloud dashboard.',
        );
        return sourceResult;
      }

      _syncActive = true;
      _inactiveReason = '';
      _startRevisionWatcher();
      _notify();
      return {
        'status': 'ok',
        'profiles': profileResult,
        'update_all_sources': sourceResult,
      };
    } on CloudApiException catch (error) {
      _handleAccessError(error.body);
      if (_inactiveReason.isEmpty) {
        _setInactive('Companion Cloud is temporarily unavailable.');
      }
      rethrow;
    } catch (_) {
      _setInactive('Companion Cloud is temporarily unavailable.');
      rethrow;
    } finally {
      _syncInProgress = false;
      _setSyncing(false);
    }
  }

  void _startRevisionWatcher() {
    if (!_linked || _revisionTimer != null) return;
    _revisionTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => unawaited(_checkRemoteRevisions()),
    );
  }

  void _stopRevisionWatcher() {
    _revisionTimer?.cancel();
    _revisionTimer = null;
  }

  Future<void> _checkRemoteRevisions() async {
    if (!_linked || _syncInProgress) return;
    try {
      final body = await _request('POST', '/sync/revisions', const {});
      final revisionsRaw = body['revisions'];
      if (revisionsRaw is! Map) return;
      final revisions = Map<String, dynamic>.from(revisionsRaw);
      final profileState = await _loadSyncState(_profileStateKey);
      final sourceState = await _loadSyncState(_sourceStateKey);
      final localProfile = (profileState['last_revision'] as num?)?.toInt() ?? 0;
      final localSource = (sourceState['last_revision'] as num?)?.toInt() ?? 0;
      final remoteProfile = (revisions['profile'] as num?)?.toInt() ?? 0;
      final remoteSource = (revisions['update_all_source'] as num?)?.toInt() ?? 0;
      if (remoteProfile <= localProfile && remoteSource <= localSource) return;
      await connectAndSync(
        profileResolver: _profileResolver,
        sourceResolver: _sourceResolver,
      );
    } catch (_) {
      // This watcher is a convenience layer. Normal cloud operations remain
      // authoritative and will retry later.
    }
  }

  Future<Map<String, dynamic>> syncProfiles({
    ProfileConflictResolver? resolver,
  }) async {
    var config = await _configRepository.loadConfig();
    var devices = List<MiSTerDevice>.from(config.devices);
    var changed = false;
    for (var index = 0; index < devices.length; index++) {
      if (!_isUuid(devices[index].cloudItemId)) {
        devices[index] = devices[index].copyWith(cloudItemId: _uuidV4());
        changed = true;
      }
    }
    if (changed) {
      config = AppConfig(devices: devices, lastConnected: config.lastConnected);
      await _configRepository.saveConfig(config);
    }

    final state = await _loadSyncState(_profileStateKey);
    final lastRevision = (state['last_revision'] as num?)?.toInt() ?? 0;
    if (lastRevision == 0) {
      final preview = await _request('POST', '/sync/profiles', {
        'since_revision': 0,
        'profiles': const [],
        'deletions': const [],
      });
      final result = await _prepareInitialProfileSync(
        config,
        preview,
        resolver,
      );
      if (result != null) return result;
    } else {
      final result = await _prepareIncrementalProfileSync(
        config,
        state,
        resolver,
      );
      if (result != null) return result;
    }
    return _syncProfilesNormal();
  }

  Future<Map<String, dynamic>?> _prepareInitialProfileSync(
    AppConfig config,
    Map<String, dynamic> preview,
    ProfileConflictResolver? resolver,
  ) async {
    final changes = _listOfMaps(preview['changes']);
    final cloud = changes
        .where((change) => change['deleted'] != true)
        .map(_profileFromChange)
        .whereType<MiSTerDevice>()
        .toList();
    if (cloud.isEmpty) return null;

    final devices = List<MiSTerDevice>.from(config.devices);
    final unmatchedLocal = <int>{for (var i = 0; i < devices.length; i++) i};
    final unmatchedCloud = <int>{for (var i = 0; i < cloud.length; i++) i};

    for (final li in List<int>.from(unmatchedLocal)) {
      for (final ci in List<int>.from(unmatchedCloud)) {
        if (_profileKey(devices[li]) == _profileKey(cloud[ci])) {
          devices[li] = devices[li].copyWith(cloudItemId: cloud[ci].cloudItemId);
          unmatchedLocal.remove(li);
          unmatchedCloud.remove(ci);
          break;
        }
      }
    }

    final conflicts = <(int, int, ProfileSyncConflict)>[];
    final usedLocal = <int>{};
    final usedCloud = <int>{};
    final candidates = <(int, int, int, String)>[];
    for (final li in unmatchedLocal) {
      for (final ci in unmatchedCloud) {
        final sameTarget = _profileTarget(devices[li]) == _profileTarget(cloud[ci]);
        final sameName = _norm(devices[li].name) == _norm(cloud[ci].name);
        if (sameTarget && !sameName) {
          candidates.add((2, li, ci, 'Same connection, different profile names'));
        } else if (sameName && _profileKey(devices[li]) != _profileKey(cloud[ci])) {
          candidates.add((1, li, ci, 'Same profile name, different connection details'));
        }
      }
    }
    candidates.sort((a, b) => b.$1.compareTo(a.$1));
    for (final candidate in candidates) {
      if (usedLocal.contains(candidate.$2) || usedCloud.contains(candidate.$3)) continue;
      usedLocal.add(candidate.$2);
      usedCloud.add(candidate.$3);
      unmatchedLocal.remove(candidate.$2);
      unmatchedCloud.remove(candidate.$3);
      conflicts.add((
        candidate.$2,
        candidate.$3,
        ProfileSyncConflict(
          local: devices[candidate.$2],
          cloud: cloud[candidate.$3],
          reason: candidate.$4,
        ),
      ));
    }

    if (conflicts.isNotEmpty && resolver == null) {
      return {
        'status': 'resolution_required',
        'category': 'profile',
        'conflicts': conflicts.map((value) => value.$3).toList(),
      };
    }

    var lastConnected = config.lastConnected;
    final conflictLocalIndexes = conflicts.map((entry) => entry.$1).toSet();
    final reserved = <String>{
      for (var index = 0; index < devices.length; index++)
        if (!conflictLocalIndexes.contains(index)) _norm(devices[index].name),
      for (final index in unmatchedCloud) _norm(cloud[index].name),
    };
    for (final entry in conflicts) {
      final resolution = await resolver!(entry.$3, reserved);
      if (resolution == null) {
        return {
          'status': 'resolution_required',
          'category': 'profile',
          'conflicts': conflicts.map((value) => value.$3).toList(),
        };
      }
      final current = devices[entry.$1];
      final cloudValue = cloud[entry.$2];
      if (resolution.action == 'use_local') {
        devices[entry.$1] = current.copyWith(
          name: resolution.localName.trim(),
          cloudItemId: cloudValue.cloudItemId,
        );
        if (lastConnected == current.name) lastConnected = resolution.localName.trim();
        reserved.add(_norm(resolution.localName));
      } else if (resolution.action == 'use_cloud') {
        devices[entry.$1] = cloudValue.copyWith(name: resolution.cloudName.trim());
        if (lastConnected == current.name) lastConnected = resolution.cloudName.trim();
        reserved.add(_norm(resolution.cloudName));
      } else if (resolution.action == 'keep_both') {
        devices[entry.$1] = current.copyWith(name: resolution.localName.trim());
        if (lastConnected == current.name) lastConnected = resolution.localName.trim();
        devices.add(cloudValue.copyWith(name: resolution.cloudName.trim()));
        reserved.add(_norm(resolution.localName));
        reserved.add(_norm(resolution.cloudName));
      }
    }

    final existingIds = devices.map((device) => device.cloudItemId).toSet();
    for (final ci in unmatchedCloud) {
      if (!existingIds.contains(cloud[ci].cloudItemId)) {
        devices.add(cloud[ci]);
        existingIds.add(cloud[ci].cloudItemId);
      }
    }
    _ensureUniqueProfileNames(devices);
    await _configRepository.saveConfig(
      AppConfig(devices: devices, lastConnected: lastConnected),
    );
    await _saveSyncState(_profileStateKey, {
      'last_revision': (preview['current_revision'] as num?)?.toInt() ?? 0,
      'known_item_ids': devices.map((d) => d.cloudItemId).toList(),
      'last_synced_items': const <String, dynamic>{},
    });
    return null;
  }

  Future<Map<String, dynamic>?> _prepareIncrementalProfileSync(
    AppConfig config,
    Map<String, dynamic> state,
    ProfileConflictResolver? resolver,
  ) async {
    final baseline = _mapOfMaps(state['last_synced_items']);
    if (baseline.isEmpty) return null;
    final lastRevision = (state['last_revision'] as num?)?.toInt() ?? 0;
    final preview = await _request('POST', '/sync/profiles', {
      'since_revision': lastRevision,
      'profiles': const [],
      'deletions': const [],
    });
    final changes = _listOfMaps(preview['changes']);
    var devices = List<MiSTerDevice>.from(config.devices);
    final byId = {for (final d in devices) d.cloudItemId: d};
    final conflicts = <ProfileSyncConflict>[];
    final consumedLocal = <String>{};
    final consumedCloud = <int>{};

    for (var index = 0; index < changes.length; index++) {
      final change = changes[index];
      if (change['deleted'] == true) continue;
      final cloud = _profileFromChange(change);
      if (cloud == null) continue;
      final local = byId[cloud.cloudItemId];
      final previousJson = baseline[cloud.cloudItemId];
      final previous = previousJson == null
          ? null
          : MiSTerDevice.fromJson({...previousJson, 'cloud_item_id': cloud.cloudItemId});
      if (local == null || previous == null) continue;
      final localChanged = _profileKey(local) != _profileKey(previous);
      final cloudChanged = _profileKey(cloud) != _profileKey(previous);
      if (localChanged && cloudChanged && _profileKey(local) != _profileKey(cloud)) {
        conflicts.add(ProfileSyncConflict(
          local: local,
          cloud: cloud,
          reason: 'This profile was changed locally and in the cloud since the last sync',
        ));
        consumedLocal.add(local.cloudItemId);
        consumedCloud.add(index);
      }
    }

    final newLocals = devices
        .where((device) => !baseline.containsKey(device.cloudItemId))
        .toList();
    for (var index = 0; index < changes.length; index++) {
      if (consumedCloud.contains(index)) continue;
      final change = changes[index];
      if (change['deleted'] == true) continue;
      final cloud = _profileFromChange(change);
      if (cloud == null || baseline.containsKey(cloud.cloudItemId)) continue;
      for (var local in newLocals) {
        if (consumedLocal.contains(local.cloudItemId) || local.cloudItemId == cloud.cloudItemId) continue;
        if (_profileKey(local) == _profileKey(cloud)) {
          final idx = devices.indexWhere((d) => d.cloudItemId == local.cloudItemId);
          if (idx >= 0) devices[idx] = local.copyWith(cloudItemId: cloud.cloudItemId);
          consumedLocal.add(local.cloudItemId);
          consumedCloud.add(index);
          break;
        }
        final sameTarget = _profileTarget(local) == _profileTarget(cloud);
        final sameName = _norm(local.name) == _norm(cloud.name);
        if (sameTarget || sameName) {
          conflicts.add(ProfileSyncConflict(
            local: local,
            cloud: cloud,
            reason: sameTarget
                ? 'Same connection, different profile names'
                : 'Same profile name, different connection details',
          ));
          consumedLocal.add(local.cloudItemId);
          consumedCloud.add(index);
          break;
        }
      }
    }

    if (conflicts.isEmpty) {
      final applied = _applyProfilePreviewChanges(
        devices,
        config.lastConnected,
        changes,
        const <String>{},
      );
      devices = applied.$1;
      await _configRepository.saveConfig(
        AppConfig(devices: devices, lastConnected: applied.$2),
      );
      state['last_revision'] =
          (preview['current_revision'] as num?)?.toInt() ?? lastRevision;
      state['last_synced_items'] = {
        for (final device in devices)
          if (_isUuid(device.cloudItemId))
            device.cloudItemId: _profileContent(device),
      };
      state['known_item_ids'] =
          devices.map((d) => d.cloudItemId).where(_isUuid).toList();
      await _saveSyncState(_profileStateKey, state);
      return null;
    }
    if (resolver == null) {
      return {'status': 'resolution_required', 'category': 'profile', 'conflicts': conflicts};
    }

    var lastConnected = config.lastConnected;
    final reserved = devices
        .where((device) => !conflicts.any((c) => c.local.cloudItemId == device.cloudItemId))
        .map((device) => _norm(device.name))
        .toSet();
    for (final conflict in conflicts) {
      final resolution = await resolver(conflict, reserved);
      if (resolution == null) {
        return {'status': 'resolution_required', 'category': 'profile', 'conflicts': conflicts};
      }
      final index = devices.indexWhere((d) => d.cloudItemId == conflict.local.cloudItemId);
      if (index < 0) continue;
      final current = devices[index];
      if (resolution.action == 'use_local') {
        devices[index] = current.copyWith(
          name: resolution.localName.trim(),
          cloudItemId: conflict.cloud.cloudItemId,
        );
        if (lastConnected == current.name) lastConnected = resolution.localName.trim();
        reserved.add(_norm(resolution.localName));
      } else if (resolution.action == 'use_cloud') {
        devices[index] = conflict.cloud.copyWith(name: resolution.cloudName.trim());
        if (lastConnected == current.name) lastConnected = resolution.cloudName.trim();
        reserved.add(_norm(resolution.cloudName));
      } else if (resolution.action == 'keep_both') {
        devices[index] = current.copyWith(
          name: resolution.localName.trim(),
          cloudItemId: _uuidV4(),
        );
        if (lastConnected == current.name) lastConnected = resolution.localName.trim();
        devices.add(conflict.cloud.copyWith(name: resolution.cloudName.trim()));
        reserved.add(_norm(resolution.localName));
        reserved.add(_norm(resolution.cloudName));
      }
    }
    final conflictCloudIds = conflicts.map((c) => c.cloud.cloudItemId).toSet();
    final applied = _applyProfilePreviewChanges(
      devices,
      lastConnected,
      changes,
      conflictCloudIds,
    );
    devices = applied.$1;
    lastConnected = applied.$2;
    _ensureUniqueProfileNames(devices);
    await _configRepository.saveConfig(
      AppConfig(devices: devices, lastConnected: lastConnected),
    );
    // The preview is now the baseline for the user's explicit choice. Advancing
    // revision lets a chosen local value overwrite the cloud value instead of
    // being turned into an automatic server-side conflict copy.
    state['last_revision'] =
        (preview['current_revision'] as num?)?.toInt() ?? lastRevision;
    state['last_synced_items'] = {
      for (final device in devices)
        if (_isUuid(device.cloudItemId))
          device.cloudItemId: _profileContent(device),
    };
    state['known_item_ids'] =
        devices.map((d) => d.cloudItemId).where(_isUuid).toList();
    await _saveSyncState(_profileStateKey, state);
    return null;
  }

  (List<MiSTerDevice>, String?) _applyProfilePreviewChanges(
    List<MiSTerDevice> current,
    String? lastConnected,
    List<Map<String, dynamic>> changes,
    Set<String> skipCloudIds,
  ) {
    final devices = List<MiSTerDevice>.from(current);
    var last = lastConnected;
    for (final change in changes) {
      final itemId = (change['item_id'] ?? '').toString().trim().toLowerCase();
      if (!_isUuid(itemId) || skipCloudIds.contains(itemId)) continue;
      final index = devices.indexWhere((device) => device.cloudItemId == itemId);
      if (change['deleted'] == true) {
        if (index >= 0) {
          final oldName = devices[index].name;
          devices.removeAt(index);
          if (last == oldName) last = null;
        }
        continue;
      }
      final incoming = _profileFromChange(change);
      if (incoming == null) continue;
      if (index >= 0) {
        final oldName = devices[index].name;
        devices[index] = incoming;
        if (last == oldName) last = incoming.name;
        continue;
      }
      final duplicate =
          devices.indexWhere((device) => _profileKey(device) == _profileKey(incoming));
      if (duplicate >= 0) {
        devices[duplicate] = devices[duplicate].copyWith(cloudItemId: itemId);
      } else {
        devices.add(incoming);
      }
    }
    return (devices, last);
  }

  Future<Map<String, dynamic>> _syncProfilesNormal() async {
    var config = await _configRepository.loadConfig();
    var devices = List<MiSTerDevice>.from(config.devices);
    final state = await _loadSyncState(_profileStateKey);
    final deletions = ((state['pending_deletions'] as List?) ?? const [])
        .map((value) => value.toString().trim().toLowerCase())
        .where(_isUuid)
        .toSet()
        .toList();

    final body = await _request('POST', '/sync/profiles', {
      'since_revision': (state['last_revision'] as num?)?.toInt() ?? 0,
      'profiles': [
        for (final device in devices)
          if (_isUuid(device.cloudItemId))
            {'item_id': device.cloudItemId, 'content': _profileContent(device)},
      ],
      'deletions': deletions,
    });
    if (body['paused'] == true || body['status'] == 'paused') return {'status': 'paused', ...body};

    final aliases = _stringMap(body['aliases']);
    final backendConflicts = _stringMap(body['conflicts']);
    devices = devices.map((device) {
      final replacement = aliases[device.cloudItemId] ?? backendConflicts[device.cloudItemId];
      return replacement == null ? device : device.copyWith(cloudItemId: replacement);
    }).toList();

    var lastConnected = config.lastConnected;
    for (final change in _listOfMaps(body['changes'])) {
      final itemId = (change['item_id'] ?? '').toString().trim().toLowerCase();
      if (!_isUuid(itemId)) continue;
      final index = devices.indexWhere((device) => device.cloudItemId == itemId);
      if (change['deleted'] == true) {
        if (index >= 0) {
          final oldName = devices[index].name;
          devices.removeAt(index);
          if (lastConnected == oldName) lastConnected = null;
        }
        continue;
      }
      final incoming = _profileFromChange(change);
      if (incoming == null) continue;
      if (index >= 0) {
        final oldName = devices[index].name;
        devices[index] = incoming;
        if (lastConnected == oldName) lastConnected = incoming.name;
        continue;
      }
      final duplicate = devices.indexWhere((device) => _profileKey(device) == _profileKey(incoming));
      if (duplicate >= 0) {
        devices[duplicate] = devices[duplicate].copyWith(cloudItemId: itemId);
      } else {
        devices.add(incoming);
      }
    }
    _ensureUniqueProfileNames(devices);
    await _configRepository.saveConfig(AppConfig(devices: devices, lastConnected: lastConnected));
    await _saveSyncState(_profileStateKey, {
      'last_revision': (body['current_revision'] as num?)?.toInt() ?? 0,
      'known_item_ids': devices.map((d) => d.cloudItemId).where(_isUuid).toList(),
      'last_synced_items': {
        for (final device in devices)
          if (_isUuid(device.cloudItemId)) device.cloudItemId: _profileContent(device),
      },
      'pending_deletions': <String>[],
    });
    return body;
  }

  Future<Map<String, dynamic>> syncUpdateAllSources({
    UpdateAllSourceConflictResolver? resolver,
  }) async {
    var entries = await _sourcesRepository.load();
    var changed = false;
    for (var index = 0; index < entries.length; index++) {
      if (!_isUuid(entries[index].cloudItemId)) {
        entries[index] = entries[index].copyWith(cloudItemId: _uuidV4());
        changed = true;
      }
    }
    if (changed) await _sourcesRepository.save(entries);

    final state = await _loadSyncState(_sourceStateKey);
    final lastRevision = (state['last_revision'] as num?)?.toInt() ?? 0;
    if (lastRevision == 0) {
      final preview = await _request('POST', '/sync/update-all-sources', {
        'since_revision': 0,
        'sources': const [],
        'deletions': const [],
      });
      final result = await _prepareInitialSourceSync(entries, preview, resolver);
      if (result != null) return result;
    } else {
      final result = await _prepareIncrementalSourceSync(entries, state, resolver);
      if (result != null) return result;
    }
    return _syncSourcesNormal();
  }

  Future<Map<String, dynamic>?> _prepareInitialSourceSync(
    List<UpdateAllExtraSource> localEntries,
    Map<String, dynamic> preview,
    UpdateAllSourceConflictResolver? resolver,
  ) async {
    var entries = List<UpdateAllExtraSource>.from(localEntries);
    final changes = _listOfMaps(preview['changes']);
    final deleted = changes
        .where((change) => change['deleted'] == true)
        .map((change) => (change['item_id'] ?? '').toString().toLowerCase())
        .toSet();
    entries = entries.where((entry) => !deleted.contains(entry.cloudItemId)).toList();
    final cloud = changes
        .where((change) => change['deleted'] != true)
        .map(_sourceFromChange)
        .whereType<UpdateAllExtraSource>()
        .toList();
    final unmatchedCloud = <int>{for (var i = 0; i < cloud.length; i++) i};

    for (var li = 0; li < entries.length; li++) {
      final ci = unmatchedCloud.cast<int?>().firstWhere(
            (index) => index != null && _sourceKey(entries[li]) == _sourceKey(cloud[index]),
            orElse: () => null,
          );
      if (ci != null) {
        entries[li] = entries[li].copyWith(cloudItemId: cloud[ci].cloudItemId);
        unmatchedCloud.remove(ci);
      }
    }

    final conflicts = <UpdateAllSourceSyncConflict>[];
    for (final local in entries) {
      final ci = unmatchedCloud.cast<int?>().firstWhere(
            (index) => index != null && _norm(local.databaseId) == _norm(cloud[index].databaseId),
            orElse: () => null,
          );
      if (ci == null) continue;
      if (_sourceKey(local) == _sourceKey(cloud[ci])) continue;
      conflicts.add(UpdateAllSourceSyncConflict(
        local: local,
        cloud: cloud[ci],
        reason: 'Same database ID, different custom source details',
      ));
      unmatchedCloud.remove(ci);
    }

    if (conflicts.isNotEmpty && resolver == null) {
      return {'status': 'resolution_required', 'category': 'update_all_source', 'conflicts': conflicts};
    }
    for (final conflict in conflicts) {
      final resolution = await resolver!(conflict);
      if (resolution == null) {
        return {'status': 'resolution_required', 'category': 'update_all_source', 'conflicts': conflicts};
      }
      final index = entries.indexWhere((entry) => entry.cloudItemId == conflict.local.cloudItemId);
      if (index < 0) continue;
      entries[index] = resolution.action == 'keep_local'
          ? entries[index].copyWith(cloudItemId: conflict.cloud.cloudItemId)
          : conflict.cloud;
    }
    final ids = entries.map((e) => e.cloudItemId).toSet();
    for (final ci in unmatchedCloud) {
      if (!ids.contains(cloud[ci].cloudItemId)) entries.add(cloud[ci]);
    }
    _ensureUniqueSourceDatabaseIds(entries);
    await _sourcesRepository.save(entries);
    await _saveSyncState(_sourceStateKey, {
      'last_revision': (preview['current_revision'] as num?)?.toInt() ?? 0,
      'known_item_ids': entries.map((e) => e.cloudItemId).toList(),
      'last_synced_items': const <String, dynamic>{},
    });
    return null;
  }

  Future<Map<String, dynamic>?> _prepareIncrementalSourceSync(
    List<UpdateAllExtraSource> localEntries,
    Map<String, dynamic> state,
    UpdateAllSourceConflictResolver? resolver,
  ) async {
    final baseline = _mapOfMaps(state['last_synced_items']);
    if (baseline.isEmpty) return null;
    final lastRevision = (state['last_revision'] as num?)?.toInt() ?? 0;
    final preview = await _request('POST', '/sync/update-all-sources', {
      'since_revision': lastRevision,
      'sources': const [],
      'deletions': const [],
    });
    final changes = _listOfMaps(preview['changes']);
    var entries = List<UpdateAllExtraSource>.from(localEntries);
    final byId = {for (final entry in entries) entry.cloudItemId: entry};
    final conflicts = <UpdateAllSourceSyncConflict>[];
    final consumedLocal = <String>{};
    final consumedCloud = <int>{};

    for (var index = 0; index < changes.length; index++) {
      final change = changes[index];
      if (change['deleted'] == true) continue;
      final cloud = _sourceFromChange(change);
      if (cloud == null) continue;
      final local = byId[cloud.cloudItemId];
      final previousJson = baseline[cloud.cloudItemId];
      if (local == null || previousJson == null) continue;
      final previous = UpdateAllExtraSource.fromJson({
        ...previousJson,
        'cloud_item_id': cloud.cloudItemId,
      });
      if (_sourceKey(local) != _sourceKey(previous) &&
          _sourceKey(cloud) != _sourceKey(previous) &&
          _sourceKey(local) != _sourceKey(cloud)) {
        conflicts.add(UpdateAllSourceSyncConflict(
          local: local,
          cloud: cloud,
          reason: 'This custom source was changed locally and in the cloud since the last sync',
        ));
        consumedLocal.add(local.cloudItemId);
        consumedCloud.add(index);
      }
    }

    final newLocals = entries.where((entry) => !baseline.containsKey(entry.cloudItemId)).toList();
    for (var index = 0; index < changes.length; index++) {
      if (consumedCloud.contains(index)) continue;
      final change = changes[index];
      if (change['deleted'] == true) continue;
      final cloud = _sourceFromChange(change);
      if (cloud == null || baseline.containsKey(cloud.cloudItemId)) continue;
      for (final local in newLocals) {
        if (consumedLocal.contains(local.cloudItemId) || local.cloudItemId == cloud.cloudItemId) continue;
        if (_sourceKey(local) == _sourceKey(cloud)) {
          final idx = entries.indexWhere((e) => e.cloudItemId == local.cloudItemId);
          if (idx >= 0) entries[idx] = local.copyWith(cloudItemId: cloud.cloudItemId);
          consumedLocal.add(local.cloudItemId);
          consumedCloud.add(index);
          break;
        }
        if (_norm(local.databaseId) == _norm(cloud.databaseId)) {
          conflicts.add(UpdateAllSourceSyncConflict(
            local: local,
            cloud: cloud,
            reason: 'Same database ID, different custom source details',
          ));
          consumedLocal.add(local.cloudItemId);
          consumedCloud.add(index);
          break;
        }
      }
    }

    if (conflicts.isEmpty) {
      entries = _applySourcePreviewChanges(entries, changes, const <String>{});
      _ensureUniqueSourceDatabaseIds(entries);
      await _sourcesRepository.save(entries);
      state['last_revision'] =
          (preview['current_revision'] as num?)?.toInt() ?? lastRevision;
      state['last_synced_items'] = {
        for (final entry in entries)
          if (_isUuid(entry.cloudItemId)) entry.cloudItemId: entry.cloudContent(),
      };
      state['known_item_ids'] =
          entries.map((e) => e.cloudItemId).where(_isUuid).toList();
      await _saveSyncState(_sourceStateKey, state);
      return null;
    }
    if (resolver == null) {
      return {'status': 'resolution_required', 'category': 'update_all_source', 'conflicts': conflicts};
    }
    for (final conflict in conflicts) {
      final resolution = await resolver(conflict);
      if (resolution == null) {
        return {'status': 'resolution_required', 'category': 'update_all_source', 'conflicts': conflicts};
      }
      final index = entries.indexWhere((entry) => entry.cloudItemId == conflict.local.cloudItemId);
      if (index < 0) continue;
      entries[index] = resolution.action == 'keep_local'
          ? entries[index].copyWith(cloudItemId: conflict.cloud.cloudItemId)
          : conflict.cloud;
    }
    final conflictCloudIds = conflicts.map((c) => c.cloud.cloudItemId).toSet();
    entries = _applySourcePreviewChanges(entries, changes, conflictCloudIds);
    _ensureUniqueSourceDatabaseIds(entries);
    await _sourcesRepository.save(entries);
    state['last_revision'] =
        (preview['current_revision'] as num?)?.toInt() ?? lastRevision;
    state['last_synced_items'] = {
      for (final entry in entries)
        if (_isUuid(entry.cloudItemId)) entry.cloudItemId: entry.cloudContent(),
    };
    state['known_item_ids'] =
        entries.map((e) => e.cloudItemId).where(_isUuid).toList();
    await _saveSyncState(_sourceStateKey, state);
    return null;
  }

  List<UpdateAllExtraSource> _applySourcePreviewChanges(
    List<UpdateAllExtraSource> current,
    List<Map<String, dynamic>> changes,
    Set<String> skipCloudIds,
  ) {
    final entries = List<UpdateAllExtraSource>.from(current);
    for (final change in changes) {
      final itemId = (change['item_id'] ?? '').toString().trim().toLowerCase();
      if (!_isUuid(itemId) || skipCloudIds.contains(itemId)) continue;
      final index = entries.indexWhere((entry) => entry.cloudItemId == itemId);
      if (change['deleted'] == true) {
        if (index >= 0) entries.removeAt(index);
        continue;
      }
      final incoming = _sourceFromChange(change);
      if (incoming == null) continue;
      if (index >= 0) {
        entries[index] = incoming.copyWith(enabled: entries[index].enabled);
        continue;
      }
      final sameDb = entries.indexWhere(
        (entry) => _norm(entry.databaseId) == _norm(incoming.databaseId),
      );
      if (sameDb >= 0) {
        entries[sameDb] = incoming.copyWith(enabled: entries[sameDb].enabled);
      } else {
        entries.add(incoming);
      }
    }
    return entries;
  }

  Future<Map<String, dynamic>> _syncSourcesNormal() async {
    var entries = await _sourcesRepository.load();
    final state = await _loadSyncState(_sourceStateKey);
    final deletions = ((state['pending_deletions'] as List?) ?? const [])
        .map((value) => value.toString().trim().toLowerCase())
        .where(_isUuid)
        .toSet()
        .toList();
    final body = await _request('POST', '/sync/update-all-sources', {
      'since_revision': (state['last_revision'] as num?)?.toInt() ?? 0,
      'sources': [
        for (final entry in entries)
          if (_isUuid(entry.cloudItemId))
            {'item_id': entry.cloudItemId, 'content': entry.cloudContent()},
      ],
      'deletions': deletions,
    });
    if (body['paused'] == true || body['status'] == 'paused') return {'status': 'paused', ...body};

    final aliases = _stringMap(body['aliases']);
    entries = entries
        .map((entry) => aliases[entry.cloudItemId] == null
            ? entry
            : entry.copyWith(cloudItemId: aliases[entry.cloudItemId]))
        .toList();
    for (final change in _listOfMaps(body['changes'])) {
      final itemId = (change['item_id'] ?? '').toString().trim().toLowerCase();
      if (!_isUuid(itemId)) continue;
      final index = entries.indexWhere((entry) => entry.cloudItemId == itemId);
      if (change['deleted'] == true) {
        if (index >= 0) entries.removeAt(index);
        continue;
      }
      final incoming = _sourceFromChange(change);
      if (incoming == null) continue;
      if (index >= 0) {
        final enabled = entries[index].enabled;
        entries[index] = incoming.copyWith(enabled: enabled);
      } else {
        final sameDb = entries.indexWhere((entry) => _norm(entry.databaseId) == _norm(incoming.databaseId));
        if (sameDb >= 0) {
          final enabled = entries[sameDb].enabled;
          entries[sameDb] = incoming.copyWith(enabled: enabled);
        } else {
          entries.add(incoming);
        }
      }
    }
    _ensureUniqueSourceDatabaseIds(entries);
    await _sourcesRepository.save(entries);
    await _saveSyncState(_sourceStateKey, {
      'last_revision': (body['current_revision'] as num?)?.toInt() ?? 0,
      'known_item_ids': entries.map((e) => e.cloudItemId).where(_isUuid).toList(),
      'last_synced_items': {
        for (final entry in entries)
          if (_isUuid(entry.cloudItemId)) entry.cloudItemId: entry.cloudContent(),
      },
      'pending_deletions': <String>[],
    });
    return body;
  }

  Future<void> syncAfterLocalProfileChange({
    ProfileConflictResolver? profileResolver,
    UpdateAllSourceConflictResolver? sourceResolver,
  }) async {
    if (!_linked) return;
    await connectAndSync(profileResolver: profileResolver, sourceResolver: sourceResolver);
  }

  Future<void> syncAfterLocalUpdateAllChange({
    ProfileConflictResolver? profileResolver,
    UpdateAllSourceConflictResolver? sourceResolver,
  }) async {
    if (!_linked) return;
    await connectAndSync(profileResolver: profileResolver, sourceResolver: sourceResolver);
  }

  Future<Map<String, dynamic>> _request(
    String method,
    String path,
    Map<String, dynamic> data, {
    bool authenticated = true,
    bool retryAuth = true,
    bool allowStatusErrors = false,
  }) async {
    final bodyBytes = utf8.encode(jsonEncode(data));
    final headers = await _officialHeaders(method, path, bodyBytes);
    headers['Content-Type'] = 'application/json';
    headers['Accept'] = 'application/json';
    if (authenticated) {
      final accessToken = await _storage.read(key: _accessTokenKey);
      if (accessToken == null || accessToken.isEmpty) {
        if (retryAuth && await _refreshSession()) {
          return _request(
            method,
            path,
            data,
            authenticated: authenticated,
            retryAuth: false,
            allowStatusErrors: allowStatusErrors,
          );
        }
        throw CloudApiException(401, const {'error': 'not_linked'});
      }
      headers['Authorization'] = 'Bearer $accessToken';
    }

    final response = await http
        .post(Uri.parse('$_cloudApiBaseUrl$path'), headers: headers, body: bodyBytes)
        .timeout(const Duration(seconds: 20));
    final decoded = _decodeBody(response.body);
    if (response.statusCode == 401 && authenticated && retryAuth) {
      if (await _refreshSession()) {
        return _request(
          method,
          path,
          data,
          authenticated: true,
          retryAuth: false,
          allowStatusErrors: allowStatusErrors,
        );
      }
      await _clearSession(clearDevice: true);
      await _clearSyncState();
      _linked = false;
      _syncActive = false;
      _notify();
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      if (allowStatusErrors) return decoded;
      throw CloudApiException(response.statusCode, decoded);
    }
    return decoded;
  }

  Future<bool> _refreshSession() async {
    final refreshToken = await _storage.read(key: _refreshTokenKey);
    if (refreshToken == null || refreshToken.isEmpty) return false;
    try {
      final body = await _request(
        'POST',
        '/auth/refresh',
        {'refresh_token': refreshToken},
        authenticated: false,
        retryAuth: false,
        allowStatusErrors: true,
      );
      final session = body['session'];
      if (session is! Map) return false;
      await _storeSession(Map<String, dynamic>.from(session));
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, String>> _officialHeaders(
    String method,
    String path,
    List<int> body,
  ) async {
    final timestamp = (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000).toString();
    final nonceBytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    final nonce = nonceBytes.map((value) => value.toRadixString(16).padLeft(2, '0')).join();
    final bodyHash = (await Sha256().hash(body)).bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    final canonical = [
      timestamp,
      nonce,
      method.toUpperCase(),
      path,
      _clientType,
      _appVersion,
      bodyHash,
    ].join('\n');
    final mac = await Hmac.sha256().calculateMac(
      utf8.encode(canonical),
      secretKey: SecretKey(utf8.encode(_officialApiSecret)),
    );
    final signature = mac.bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    return {
      'X-MC-Client-Type': _clientType,
      'X-MC-App-Version': _appVersion,
      'X-MC-Signature-Version': '1',
      'X-MC-Timestamp': timestamp,
      'X-MC-Nonce': nonce,
      'X-MC-Signature': signature,
    };
  }

  Future<void> _storeSession(Map<String, dynamic> session) async {
    await _storage.write(key: _accessTokenKey, value: (session['access_token'] ?? '').toString());
    await _storage.write(key: _refreshTokenKey, value: (session['refresh_token'] ?? '').toString());
    await _storage.write(key: _accessExpiryKey, value: (session['access_token_expires_at'] ?? '').toString());
    await _storage.write(key: _refreshExpiryKey, value: (session['refresh_token_expires_at'] ?? '').toString());
  }

  Future<void> _clearSession({required bool clearDevice}) async {
    await _storage.delete(key: _accessTokenKey);
    await _storage.delete(key: _refreshTokenKey);
    await _storage.delete(key: _accessExpiryKey);
    await _storage.delete(key: _refreshExpiryKey);
    if (clearDevice) await _storage.delete(key: _linkedDeviceKey);
  }

  Future<Map<String, dynamic>> _loadSyncState(String key) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(key);
    if (raw == null || raw.isEmpty) {
      return {'last_revision': 0, 'known_item_ids': <String>[], 'last_synced_items': <String, dynamic>{}, 'pending_deletions': <String>[]};
    }
    try {
      final state = Map<String, dynamic>.from(jsonDecode(raw) as Map);
      state['last_revision'] = (state['last_revision'] as num?)?.toInt() ?? 0;
      state['known_item_ids'] ??= <String>[];
      state['last_synced_items'] ??= <String, dynamic>{};
      state['pending_deletions'] ??= <String>[];
      return state;
    } catch (_) {
      return {'last_revision': 0, 'known_item_ids': <String>[], 'last_synced_items': <String, dynamic>{}, 'pending_deletions': <String>[]};
    }
  }

  Future<void> _saveSyncState(String key, Map<String, dynamic> state) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(key, jsonEncode(state));
  }

  Future<void> queueProfileDeletion(String itemId) async {
    final value = itemId.trim().toLowerCase();
    if (!_isUuid(value)) return;
    final state = await _loadSyncState(_profileStateKey);
    final pending = ((state['pending_deletions'] as List?) ?? const [])
        .map((item) => item.toString().trim().toLowerCase())
        .where(_isUuid)
        .toSet();
    pending.add(value);
    state['pending_deletions'] = pending.toList()..sort();
    await _saveSyncState(_profileStateKey, state);
  }

  Future<void> queueUpdateAllSourceDeletion(String itemId) async {
    final value = itemId.trim().toLowerCase();
    if (!_isUuid(value)) return;
    final state = await _loadSyncState(_sourceStateKey);
    final pending = ((state['pending_deletions'] as List?) ?? const [])
        .map((item) => item.toString().trim().toLowerCase())
        .where(_isUuid)
        .toSet();
    pending.add(value);
    state['pending_deletions'] = pending.toList()..sort();
    await _saveSyncState(_sourceStateKey, state);
  }

  Future<void> _clearSyncState() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_profileStateKey);
    await prefs.remove(_sourceStateKey);
  }

  void _handleAccessError(Map<String, dynamic> body) {
    final error = (body['error'] ?? '').toString();
    switch (error) {
      case 'device_inactive_over_limit':
        _setInactive('This device is inactive for your current Patreon device limit. Manage active devices from Companion Cloud.');
        break;
      case 'supporter_entitlement_required':
        _setInactive('An active eligible Patreon membership is required for Companion Cloud sync.');
        break;
      case 'device_revoked':
      case 'device_session_required':
      case 'not_linked':
        _linked = false;
        _syncActive = false;
        _inactiveReason = '';
        unawaited(_clearSession(clearDevice: true));
        unawaited(_clearSyncState());
        _notify();
        break;
      default:
        final message = (body['message'] ?? '').toString().trim();
        _setInactive(message.isEmpty ? 'Companion Cloud is temporarily unavailable.' : message);
    }
  }

  void _setSyncing(bool value) {
    _syncing = value;
    _notify();
  }

  void _setInactive(String reason) {
    _syncActive = false;
    _inactiveReason = reason;
    _notify();
  }

  void _notify() {
    if (!_changes.isClosed) _changes.add(null);
  }

  static Map<String, dynamic> _decodeBody(String body) {
    if (body.trim().isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(body);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : <String, dynamic>{};
    } catch (_) {
      return {'error': 'invalid_server_response'};
    }
  }

  static List<Map<String, dynamic>> _listOfMaps(dynamic value) {
    if (value is! List) return const [];
    return value.whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
  }

  static Map<String, Map<String, dynamic>> _mapOfMaps(dynamic value) {
    if (value is! Map) return {};
    final result = <String, Map<String, dynamic>>{};
    for (final entry in value.entries) {
      if (entry.value is Map) {
        result[entry.key.toString().toLowerCase()] = Map<String, dynamic>.from(entry.value as Map);
      }
    }
    return result;
  }

  static Map<String, String> _stringMap(dynamic value) {
    if (value is! Map) return {};
    return {
      for (final entry in value.entries)
        entry.key.toString().toLowerCase(): entry.value.toString().toLowerCase(),
    };
  }

  static String _norm(String value) => value.trim().toLowerCase();

  static Map<String, dynamic> _profileContent(MiSTerDevice device) => {
        'name': device.name.trim(),
        'ip': device.ip.trim(),
        'username': device.username.trim().isEmpty ? 'root' : device.username.trim(),
        'password': device.password,
      };

  static String _profileKey(MiSTerDevice device) => [
        _norm(device.name),
        _norm(device.ip),
        _norm(device.username.isEmpty ? 'root' : device.username),
        device.password.trim(),
      ].join('\u0000');

  static String _profileTarget(MiSTerDevice device) => [
        _norm(device.ip),
        _norm(device.username.isEmpty ? 'root' : device.username),
        device.password.trim(),
      ].join('\u0000');

  static MiSTerDevice? _profileFromChange(Map<String, dynamic> change) {
    final itemId = (change['item_id'] ?? '').toString().trim().toLowerCase();
    final content = change['content'];
    if (!_isUuid(itemId) || content is! Map) return null;
    final value = Map<String, dynamic>.from(content);
    final name = (value['name'] ?? '').toString().trim();
    final ip = (value['ip'] ?? '').toString().trim();
    if (name.isEmpty || ip.isEmpty) return null;
    return MiSTerDevice(
      name: name,
      ip: ip,
      username: (value['username'] ?? 'root').toString().trim().isEmpty
          ? 'root'
          : (value['username'] ?? 'root').toString().trim(),
      password: (value['password'] ?? '1').toString(),
      cloudItemId: itemId,
    );
  }

  static String _sourceKey(UpdateAllExtraSource source) => [
        _norm(source.displayName),
        _norm(source.databaseId),
        source.databaseUrl.trim(),
        _normalizeIni(source.iniBlock),
      ].join('\u0000');

  static UpdateAllExtraSource? _sourceFromChange(Map<String, dynamic> change) {
    final itemId = (change['item_id'] ?? '').toString().trim().toLowerCase();
    final content = change['content'];
    if (!_isUuid(itemId) || content is! Map) return null;
    final value = Map<String, dynamic>.from(content);
    final databaseId = (value['database_id'] ?? '').toString().trim();
    if (databaseId.isEmpty) return null;
    return UpdateAllExtraSource(
      displayName: (value['display_name'] ?? databaseId.replaceAll(RegExp(r'^\[|\]$'), '')).toString().trim(),
      databaseId: databaseId,
      databaseUrl: (value['db_url'] ?? '').toString().trim(),
      iniBlock: (value['ini_block'] ?? '').toString(),
      enabled: false,
      cloudItemId: itemId,
    );
  }

  static void _ensureUniqueProfileNames(List<MiSTerDevice> devices) {
    final seen = <String>{};
    for (final device in devices) {
      final name = _norm(device.name);
      if (!seen.add(name)) {
        throw StateError('Profile names must be unique after resolving cloud sync conflicts.');
      }
    }
  }

  static void _ensureUniqueSourceDatabaseIds(List<UpdateAllExtraSource> entries) {
    final seen = <String>{};
    for (final entry in entries) {
      final id = _norm(entry.databaseId);
      if (!seen.add(id)) {
        throw StateError('Custom source database IDs must be unique after resolving cloud sync conflicts.');
      }
    }
  }
}

class CloudApiException implements Exception {
  final int statusCode;
  final Map<String, dynamic> body;
  const CloudApiException(this.statusCode, this.body);

  @override
  String toString() => (body['message'] ?? body['error'] ?? 'Companion Cloud request failed.').toString();
}
