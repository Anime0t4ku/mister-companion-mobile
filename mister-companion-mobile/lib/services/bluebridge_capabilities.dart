/// Full/Lite identity and feature decisions, independent of the shared version.
class BlueBridgeCapabilities {
  static const _liteExcluded = {
    'multi_controller_mode',
    'multi_controller_diagnostics',
    'controller_output_override',
    'native_xinput_modes',
    'turbo',
    'macros',
    'profile_tuning',
    'output_selection',
  };

  static String? edition(Map<String, dynamic> status) {
    if (status['protocol'] != 2) return null;
    final marker = '${status['firmware_id'] ?? ''}'.split('|');
    if (status['hardware'] == 'Pico W' &&
        marker.length >= 3 &&
        marker[0] == 'MCBLUEBRIDGE_LITE' &&
        marker[2] == 'PICOW' &&
        (status['edition'] == null || status['edition'] == 'lite')) {
      return 'lite';
    }
    if (status['hardware'] == 'Pico 2 W' &&
        (marker.first.isEmpty ||
            (marker.length >= 3 &&
                marker[0] == 'MCBLUEBRIDGE' &&
                marker[2] == 'PICO2W')) &&
        (status['edition'] == null || status['edition'] == 'full')) {
      // Older Full-only daemons did not forward firmware_id.
      return 'full';
    }
    return null;
  }

  static bool isLite(Map<String, dynamic> status) =>
      status['edition'] == 'lite' ||
      '${status['firmware_id'] ?? ''}'.startsWith('MCBLUEBRIDGE_LITE|');

  static String? label(Map<String, dynamic> status) =>
      switch (edition(status)) {
        'lite' => 'Pico W (Lite)',
        'full' => 'Pico 2 W (Full)',
        _ => null,
      };

  static bool supports(Map<String, dynamic> status, String feature) {
    if (isLite(status) && _liteExcluded.contains(feature)) return false;
    final capabilities = status['capabilities'];
    if (capabilities is Map && capabilities.containsKey(feature)) {
      return capabilities[feature] == true;
    }
    return edition(status) == 'full' &&
        const {
          'turbo',
          'macros',
          'profile_tuning',
          'output_selection',
        }.contains(feature);
  }

  static bool atLeast(Object? value, String minimum) {
    final pattern = RegExp(
      r'^v?(\d+)\.(\d+)\.(\d+)(-[0-9A-Za-z.-]+|\s+(?:alpha|beta|rc)[.-]?\d+)?(?:\+[0-9A-Za-z.-]+)?$',
    );
    final match = pattern.firstMatch('${value ?? ''}'.trim());
    if (match == null) return false;
    final required = minimum.split('.').map(int.parse).toList();
    for (var i = 0; i < 3; i++) {
      final part = int.parse(match.group(i + 1)!);
      if (part != required[i]) return part > required[i];
    }
    final suffix = match.group(4);
    return suffix == null || suffix.startsWith('+');
  }

  static bool canUpdate(Map<String, dynamic> status, Object? daemonVersion) =>
      status['detected'] == true &&
      edition(status) != null &&
      atLeast(daemonVersion, updateDaemonMinimum(status));

  static String updateDaemonMinimum(Map<String, dynamic> status) =>
      isLite(status) ? '4.6.0' : '4.5.0';

  static bool canChooseModel(
    Map<String, dynamic> status,
    Map<String, dynamic>? controller,
    Object? daemonVersion,
  ) =>
      status['detected'] == true &&
      edition(status) != null &&
      supports(status, 'controller_model_override') &&
      atLeast(daemonVersion, '4.6.0') &&
      controller?['model_override_available'] == true;

  static bool canUsePs3Output(Map<String, dynamic> status, Object? daemonVersion) =>
      status['detected'] == true &&
      edition(status) == 'full' &&
      supports(status, 'output_selection') &&
      atLeast(status['firmware'], '2.3.0') &&
      atLeast(daemonVersion, '4.7.0') &&
      status['ps3_output_management'] != false &&
      (status['capabilities'] is! Map ||
          (status['capabilities'] as Map)['ps3_output_management'] != false);

  static List<String> editorSections(Map<String, dynamic> status) => [
    'Mapping',
    if (supports(status, 'profile_tuning')) 'Analog',
    if (status['multi_controller'] != true && supports(status, 'turbo'))
      'Turbo',
    if (status['multi_controller'] != true && supports(status, 'macros'))
      'Macros',
    'Advanced',
  ];
}
