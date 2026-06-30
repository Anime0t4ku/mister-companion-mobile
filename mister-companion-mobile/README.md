Affected files:
- lib/services/foreground_connection_service.dart
- lib/screens/app_settings_screen.dart
- ios/Runner/Info.plist
- ios/Runner/AppDelegate.swift

Notes:
- Enables the existing keep-connection-active setting on iOS as well as Android.
- Adds the iOS background fetch identifiers required by flutter_foreground_task.
- Registers flutter_foreground_task for the iOS background isolate.
- iOS background execution is limited by Apple rules, so this is not the same as Android's persistent foreground service.
