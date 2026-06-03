class ScriptStatus {
  final Map<String, bool> installedStates;
  final bool updateAllInitialized;
  final bool zaparooServiceEnabled;
  final bool cifsMountConfigured;
  final bool davBrowserConfigured;
  final bool ftpSaveSyncConfigured;
  final bool ftpSaveSyncServiceEnabled;
  final bool staticWallpaperSaved;
  final bool staticWallpaperActive;
  final bool syncthingStartOnBootEnabled;
  final bool syncthingRunning;
  final bool raViewerConfigured;

  const ScriptStatus({
    required this.installedStates,
    required this.updateAllInitialized,
    required this.zaparooServiceEnabled,
    required this.cifsMountConfigured,
    required this.davBrowserConfigured,
    required this.ftpSaveSyncConfigured,
    required this.ftpSaveSyncServiceEnabled,
    required this.staticWallpaperSaved,
    required this.staticWallpaperActive,
    required this.syncthingStartOnBootEnabled,
    required this.syncthingRunning,
    required this.raViewerConfigured,
  });

  factory ScriptStatus.initial() {
    return const ScriptStatus(
      installedStates: {
        'update_all': false,
        'zaparoo': false,
        'migrate_sd': false,
        'cifs_mount': false,
        'auto_time': false,
        'cd_game_organizer': false,
        'dav_browser': false,
        'ftp_save_sync': false,
        'syncthing': false,
        'ra_viewer': false,
        'static_wallpaper': false,
      },
      updateAllInitialized: false,
      zaparooServiceEnabled: false,
      cifsMountConfigured: false,
      davBrowserConfigured: false,
      ftpSaveSyncConfigured: false,
      ftpSaveSyncServiceEnabled: false,
      staticWallpaperSaved: false,
      staticWallpaperActive: false,
      syncthingStartOnBootEnabled: false,
      syncthingRunning: false,
      raViewerConfigured: false,
    );
  }

  ScriptStatus copyWith({
    Map<String, bool>? installedStates,
    bool? updateAllInitialized,
    bool? zaparooServiceEnabled,
    bool? cifsMountConfigured,
    bool? davBrowserConfigured,
    bool? ftpSaveSyncConfigured,
    bool? ftpSaveSyncServiceEnabled,
    bool? staticWallpaperSaved,
    bool? staticWallpaperActive,
    bool? syncthingStartOnBootEnabled,
    bool? syncthingRunning,
    bool? raViewerConfigured,
  }) {
    return ScriptStatus(
      installedStates: installedStates ?? this.installedStates,
      updateAllInitialized:
          updateAllInitialized ?? this.updateAllInitialized,
      zaparooServiceEnabled:
          zaparooServiceEnabled ?? this.zaparooServiceEnabled,
      cifsMountConfigured:
          cifsMountConfigured ?? this.cifsMountConfigured,
      davBrowserConfigured:
          davBrowserConfigured ?? this.davBrowserConfigured,
      ftpSaveSyncConfigured:
          ftpSaveSyncConfigured ?? this.ftpSaveSyncConfigured,
      ftpSaveSyncServiceEnabled:
          ftpSaveSyncServiceEnabled ?? this.ftpSaveSyncServiceEnabled,
      staticWallpaperSaved:
          staticWallpaperSaved ?? this.staticWallpaperSaved,
      staticWallpaperActive:
          staticWallpaperActive ?? this.staticWallpaperActive,
      syncthingStartOnBootEnabled:
          syncthingStartOnBootEnabled ?? this.syncthingStartOnBootEnabled,
      syncthingRunning: syncthingRunning ?? this.syncthingRunning,
      raViewerConfigured: raViewerConfigured ?? this.raViewerConfigured,
    );
  }
}