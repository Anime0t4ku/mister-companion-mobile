# App Settings platform-specific background toggle text

Affected file:

- `lib/screens/app_settings_screen.dart`

Changes:

- Android keeps the Android wording: `Keep the connection active in the background`.
- iOS uses: `Keep it running in the background as long as iOS allows it`.
- Removed the helper text underneath the toggle for Android/iOS.
