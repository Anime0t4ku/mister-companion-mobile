class ScriptDefinition {
  final String key;
  final String title;
  final String description;
  final String checkCommand;

  const ScriptDefinition({
    required this.key,
    required this.title,
    required this.description,
    required this.checkCommand,
  });
}

const List<ScriptDefinition> scriptDefinitions = [
  ScriptDefinition(
    key: 'update_all',
    title: 'update_all',
    description: 'Install, run, and configure update_all.',
    checkCommand:
        'test -f /media/fat/Scripts/update_all.sh && echo installed || echo missing',
  ),
  ScriptDefinition(
    key: 'zaparoo',
    title: 'zaparoo',
    description: 'Install and manage Zaparoo integration.',
    checkCommand:
        'test -f /media/fat/Scripts/zaparoo.sh && echo installed || echo missing',
  ),
  ScriptDefinition(
    key: 'migrate_sd',
    title: 'migrate_sd',
    description: 'Install and manage SD migration support.',
    checkCommand:
        'test -f /media/fat/Scripts/migrate_sd.sh && echo installed || echo missing',
  ),
  ScriptDefinition(
    key: 'cifs_mount',
    title: 'cifs_mount',
    description: 'Manage CIFS network mount support.',
    checkCommand:
        'test -f /media/fat/Scripts/cifs_mount.sh && echo installed || echo missing',
  ),
  ScriptDefinition(
    key: 'auto_time',
    title: 'auto_time',
    description: 'Install and manage automatic time sync.',
    checkCommand:
        'test -f /media/fat/Scripts/auto_time.sh && echo installed || echo missing',
  ),
  ScriptDefinition(
    key: 'cd_game_organizer',
    title: 'cd_game_organizer',
    description:
        'Organizes CD-based games into their own folders, helping keep virtual memory cards separated per game.',
    checkCommand:
        'test -f /media/fat/Scripts/cd_game_organizer.sh && echo installed || echo missing',
  ),
  ScriptDefinition(
    key: 'dav_browser',
    title: 'dav_browser',
    description: 'Install and manage WebDAV browser support.',
    checkCommand:
        'test -f /media/fat/Scripts/dav_browser.sh && test -x /media/fat/Scripts/.config/dav_browser/rclone && echo installed || echo missing',
  ),
  ScriptDefinition(
    key: 'ftp_save_sync',
    title: 'ftp_save_sync',
    description: 'Install and manage FTP save sync support.',
    checkCommand:
        'test -f /media/fat/Scripts/ftp_save_sync.sh && test -x /media/fat/Scripts/.config/ftp_save_sync/rclone && test -x /media/fat/Scripts/.config/ftp_save_sync/ftp_save_sync_daemon.sh && echo installed || echo missing',
  ),
  ScriptDefinition(
    key: 'syncthing',
    title: 'Syncthing',
    description:
        'Install and manage Syncthing for peer-to-peer file synchronization.',
    checkCommand:
        'test -f /media/fat/Scripts/syncthing.sh && test -x /media/fat/Scripts/.config/syncthing/bin/syncthing && test -x /media/fat/Scripts/.config/syncthing/syncthing_service.sh && echo installed || echo missing',
  ),
  ScriptDefinition(
    key: 'ra_viewer',
    title: 'RA Viewer',
    description:
        'Shows your RetroAchievements progress directly on the MiSTer.',
    checkCommand:
        'test -f /media/fat/Scripts/ra_viewer.sh && test -f /media/fat/Scripts/.config/ra_viewer/ra_viewer.py && echo installed || echo missing',
  ),
  ScriptDefinition(
    key: 'static_wallpaper',
    title: 'static_wallpaper',
    description:
        'Install and manage static_wallpaper script support. Setting and removing the active wallpaper is handled from the Wallpapers tab.',
    checkCommand:
        'test -f /media/fat/Scripts/static_wallpaper.sh && echo installed || echo missing',
  ),
];