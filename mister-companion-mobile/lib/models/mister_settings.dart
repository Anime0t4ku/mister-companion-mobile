class MiSTerSettings {
  final String hdmiMode;
  final String resolution;
  final String scaling;
  final String hdmiAudio;
  final String hdr;
  final String hdmiLimited;
  final String analogue;
  final String logo;
  final String recents;
  final String font;
  final String amigavisionPreset;
  final String menuCrtPreset;

  const MiSTerSettings({
    required this.hdmiMode,
    required this.resolution,
    required this.scaling,
    required this.hdmiAudio,
    required this.hdr,
    required this.hdmiLimited,
    required this.analogue,
    required this.logo,
    required this.recents,
    required this.font,
    required this.amigavisionPreset,
    required this.menuCrtPreset,
  });

  factory MiSTerSettings.defaults() {
    return const MiSTerSettings(
      hdmiMode: 'HD Output (Default)',
      resolution: '1920x1080@60',
      scaling: 'Exact Refresh',
      hdmiAudio: 'Enabled',
      hdr: 'Disabled',
      hdmiLimited: 'Full Range',
      analogue: 'RGBS (SCART)',
      logo: 'Enabled',
      recents: 'Off',
      font: 'Default',
      amigavisionPreset: 'Disabled',
      menuCrtPreset: 'Disabled',
    );
  }

  MiSTerSettings copyWith({
    String? hdmiMode,
    String? resolution,
    String? scaling,
    String? hdmiAudio,
    String? hdr,
    String? hdmiLimited,
    String? analogue,
    String? logo,
    String? recents,
    String? font,
    String? amigavisionPreset,
    String? menuCrtPreset,
  }) {
    return MiSTerSettings(
      hdmiMode: hdmiMode ?? this.hdmiMode,
      resolution: resolution ?? this.resolution,
      scaling: scaling ?? this.scaling,
      hdmiAudio: hdmiAudio ?? this.hdmiAudio,
      hdr: hdr ?? this.hdr,
      hdmiLimited: hdmiLimited ?? this.hdmiLimited,
      analogue: analogue ?? this.analogue,
      logo: logo ?? this.logo,
      recents: recents ?? this.recents,
      font: font ?? this.font,
      amigavisionPreset: amigavisionPreset ?? this.amigavisionPreset,
      menuCrtPreset: menuCrtPreset ?? this.menuCrtPreset,
    );
  }

  bool get isDirectVideo => hdmiMode == 'Direct Video (CRT / Scaler)';
}
