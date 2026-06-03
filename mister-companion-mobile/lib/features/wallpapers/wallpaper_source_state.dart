class WallpaperSourceState {
  final String key;
  final String title;
  final bool hasInstalled;
  final bool hasMissing;
  final bool isInstallEnabled;
  final bool isRemoveEnabled;
  final String installLabel;

  const WallpaperSourceState({
    required this.key,
    required this.title,
    required this.hasInstalled,
    required this.hasMissing,
    required this.isInstallEnabled,
    required this.isRemoveEnabled,
    required this.installLabel,
  });
}