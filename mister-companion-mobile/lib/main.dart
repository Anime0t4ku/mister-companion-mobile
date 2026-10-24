import 'screens/bluebridge_screen.dart';
import 'screens/file_manager_screen.dart';

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/app_settings_screen.dart';
import 'screens/connection_screen.dart';
import 'screens/device_screen.dart';
import 'screens/install_center_screen.dart';
import 'screens/manual_reader_screen.dart';
import 'screens/misterzine_screen.dart';
import 'screens/mister_settings_screen.dart';
import 'screens/remote_screen.dart';
import 'screens/retroachievements_screen.dart';
import 'screens/zapscripts_screen.dart';
import 'models/mister_device.dart';
import 'services/config_repository.dart';
import 'services/connection_service.dart';
import 'services/cloud_account_service.dart';
import 'screens/cloud_profile_conflict_dialog.dart';
import 'screens/cloud_update_all_source_conflict_dialog.dart';
import 'services/foreground_connection_service.dart';

const _brandPurple = Color(0xFF6750A4);
final GlobalKey<NavigatorState> rootNavigatorKey = GlobalKey<NavigatorState>();

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // Android 15+ enforces edge-to-edge for apps targeting API 35+. Opt in
  // explicitly so behavior is consistent on supported Android versions.
  // Keep this Android-only so iOS system UI behavior is unchanged.
  if (Platform.isAndroid) {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  FlutterForegroundTask.initCommunicationPort();
  runApp(const MiSTerCompanionApp());
}

class TabActivation {
  static final ValueNotifier<int> selectedIndex = ValueNotifier<int>(0);
}

class TabActions {
  static Future<void> Function(ThemeMode mode)? setThemeMode;
  static ThemeMode Function()? getThemeMode;
  static VoidCallback? toggleMenu;
}

class MiSTerCompanionApp extends StatefulWidget {
  const MiSTerCompanionApp({super.key});

  @override
  State<MiSTerCompanionApp> createState() => _MiSTerCompanionAppState();
}

class _MiSTerCompanionAppState extends State<MiSTerCompanionApp>
    with WidgetsBindingObserver {
  static const String _themeModeKey = 'theme_mode';

  final ConnectionService _connectionService = ConnectionService.instance;

  bool _wasConnectedBeforeBackground = false;
  bool _didEnterBackground = false;
  bool _isReconnectInProgress = false;

  ThemeMode _themeMode = ThemeMode.system;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _connectionService.setAppInBackground(false);
    unawaited(ForegroundConnectionService.instance.initialize());
    _loadThemeMode();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = rootNavigatorKey.currentContext;
      unawaited(
        CloudAccountService.instance.initialize(
          profileResolver: context == null
              ? null
              : (conflict, reservedNames) => showProfileSyncConflictDialog(
                  context,
                  conflict,
                  reservedNames,
                ),
          sourceResolver: context == null
              ? null
              : (conflict) =>
                    showUpdateAllSourceSyncConflictDialog(context, conflict),
        ),
      );
    });

    TabActions.setThemeMode = _setThemeMode;
    TabActions.getThemeMode = () => _themeMode;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    TabActions.setThemeMode = null;
    TabActions.getThemeMode = null;
    super.dispose();
  }

  Future<void> _loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_themeModeKey) ?? 'system';

    if (!mounted) return;

    setState(() {
      switch (saved) {
        case 'light':
          _themeMode = ThemeMode.light;
          break;
        case 'dark':
          _themeMode = ThemeMode.dark;
          break;
        default:
          _themeMode = ThemeMode.system;
      }
    });
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();

    final value = switch (mode) {
      ThemeMode.light => 'light',
      ThemeMode.dark => 'dark',
      ThemeMode.system => 'system',
    };

    await prefs.setString(_themeModeKey, value);

    if (!mounted) return;

    setState(() {
      _themeMode = mode;
    });
  }

  Future<void> _handleResume() async {
    _connectionService.setAppInBackground(false);

    final shouldTryReconnect =
        _didEnterBackground &&
        _wasConnectedBeforeBackground &&
        !_isReconnectInProgress;

    _didEnterBackground = false;
    _wasConnectedBeforeBackground = false;

    if (!shouldTryReconnect) {
      return;
    }

    _isReconnectInProgress = true;
    try {
      await _connectionService.validateOrReconnect();
    } finally {
      _isReconnectInProgress = false;
    }
  }

  void _handleBackgroundTransition() {
    _didEnterBackground = true;
    _wasConnectedBeforeBackground = _connectionService.isConnected;
    _connectionService.setAppInBackground(true);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(_handleResume());
        break;

      case AppLifecycleState.inactive:
        break;

      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        _handleBackgroundTransition();
        break;

      case AppLifecycleState.detached:
        _didEnterBackground = true;
        _wasConnectedBeforeBackground = _connectionService.isConnected;
        _connectionService.setAppInBackground(true);
        break;
    }
  }

  ThemeData _buildTheme(Brightness brightness) {
    final isDark = brightness == Brightness.dark;
    final scheme =
        ColorScheme.fromSeed(
          seedColor: _brandPurple,
          brightness: brightness,
        ).copyWith(
          primary: _brandPurple,
          surface: isDark ? const Color(0xFF17151B) : const Color(0xFFFFFFFF),
          surfaceContainerLow: isDark
              ? const Color(0xFF211E27)
              : const Color(0xFFFFFFFF),
          surfaceContainer: isDark
              ? const Color(0xFF28242F)
              : const Color(0xFFF0EEF5),
          surfaceContainerHigh: isDark
              ? const Color(0xFF302B39)
              : const Color(0xFFE8E5EF),
          outlineVariant: isDark
              ? const Color(0xFF47414F)
              : const Color(0xFFD8D3E0),
        );

    final roundedCard = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(20),
      side: BorderSide(
        color: isDark
            ? scheme.outlineVariant.withValues(alpha: 0.65)
            : const Color(0xFFE2DEE8),
      ),
    );

    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      scaffoldBackgroundColor: isDark
          ? const Color(0xFF111014)
          : const Color(0xFFF5F3F8),
      appBarTheme: AppBarTheme(
        backgroundColor: isDark
            ? const Color(0xFF111014)
            : const Color(0xFFF5F3F8),
        foregroundColor: scheme.onSurface,
        elevation: 0,
        scrolledUnderElevation: 0,
        surfaceTintColor: Colors.transparent,
        centerTitle: false,
        titleSpacing: 16,
        titleTextStyle: TextStyle(
          color: scheme.onSurface,
          fontSize: 21,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.3,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: roundedCard,
      ),
      listTileTheme: ListTileThemeData(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        iconColor: scheme.primary,
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surface,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 15,
        ),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outlineVariant),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 1.6),
        ),
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outlineVariant.withValues(alpha: 0.8),
        space: 1,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: _brandPurple,
          foregroundColor: Colors.white,
          disabledBackgroundColor: _brandPurple.withValues(alpha: 0.28),
          disabledForegroundColor: Colors.white60,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: scheme.surface,
          foregroundColor: scheme.primary,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: scheme.primary,
          minimumSize: const Size(48, 48),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          side: BorderSide(color: scheme.outlineVariant, width: 1.2),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(15),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: scheme.primary,
          minimumSize: const Size(44, 44),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          textStyle: const TextStyle(fontWeight: FontWeight.w700),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(44, 44),
          backgroundColor: scheme.surface,
          foregroundColor: scheme.onSurfaceVariant,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: scheme.outlineVariant),
          ),
        ),
      ),
      segmentedButtonTheme: SegmentedButtonThemeData(
        style: ButtonStyle(
          minimumSize: const WidgetStatePropertyAll(Size(44, 44)),
          padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          ),
          shape: WidgetStatePropertyAll(
            RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          side: WidgetStatePropertyAll(
            BorderSide(color: scheme.outlineVariant),
          ),
          textStyle: const WidgetStatePropertyAll(
            TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
      ),
      chipTheme: ChipThemeData(
        backgroundColor: scheme.surface,
        selectedColor: scheme.primaryContainer,
        side: BorderSide(color: scheme.outlineVariant),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        labelStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(
        color: scheme.primary,
        linearTrackColor: scheme.surfaceContainerHigh,
        linearMinHeight: 7,
        borderRadius: BorderRadius.circular(99),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: scheme.surface,
        indicatorColor: scheme.primaryContainer,
        elevation: 0,
        labelTextStyle: const WidgetStatePropertyAll(
          TextStyle(fontWeight: FontWeight.w600),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: rootNavigatorKey,
      title: 'MiSTer Companion Mobile',
      debugShowCheckedModeBanner: false,
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      themeMode: _themeMode,
      home: const MainNavigationScreen(),
    );
  }
}

class _NavItem {
  final String title;
  final IconData icon;

  const _NavItem({required this.title, required this.icon});
}

class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen>
    with SingleTickerProviderStateMixin {
  static const double _menuWidth = 288;
  static const double _edgeSwipeWidth = 24;
  static const double _velocityThreshold = 700;
  static const double _windowedIPadLeadingInset = 148;

  int _selectedIndex = 0;
  String _versionLabel = '';

  final ConnectionService _connectionService = ConnectionService.instance;
  final ConfigRepository _configRepository = ConfigRepository();
  StreamSubscription<void>? _connectionStateSubscription;
  MiSTerDevice? _lastSuccessfulConnection;
  bool _connectionActionBusy = false;

  late final AnimationController _menuController;
  Animation<double>? _backdropAnimation;

  static const List<String> _titles = [
    'Connection',
    'Device',
    'Install Center',
    'MiSTer Settings',
    'Remote',
    'Manual Reader',
    'MiSTerZine',
    'RetroAchievements',
    'ZapScripts',
    'MC BlueBridge',
    'File Manager',
    'App Settings',
  ];

  static const List<_NavItem> _navItems = [
    _NavItem(title: 'Connection', icon: Icons.link),
    _NavItem(title: 'Device', icon: Icons.memory),
    _NavItem(title: 'Install Center', icon: Icons.apps),
    _NavItem(title: 'MiSTer Settings', icon: Icons.tune),
    _NavItem(title: 'Remote', icon: Icons.gamepad),
    _NavItem(title: 'Manual Reader', icon: Icons.menu_book),
    _NavItem(title: 'MiSTerZine', icon: Icons.newspaper_rounded),
    _NavItem(title: 'RetroAchievements', icon: Icons.emoji_events),
    _NavItem(title: 'ZapScripts', icon: Icons.bolt),
    _NavItem(title: 'MC BlueBridge', icon: Icons.bluetooth_connected),
    _NavItem(title: 'File Manager', icon: Icons.folder_open),
    _NavItem(title: 'App Settings', icon: Icons.settings),
  ];

  final List<Widget> _screens = const [
    ConnectionScreen(),
    DeviceScreen(),
    InstallCenterScreen(),
    MiSTerSettingsScreen(),
    RemoteScreen(),
    ManualReaderScreen(),
    MiSTerZineScreen(),
    RetroAchievementsScreen(),
    ZapScriptsScreen(),
    BlueBridgeScreen(),
    FileManagerScreen(),
    AppSettingsScreen(),
  ];

  bool get _isMenuVisible =>
      _menuController.value > 0.0 || _menuController.isAnimating;

  bool get _isMenuFullyOpen => _menuController.value >= 1.0;

  ThemeMode get _themeMode =>
      TabActions.getThemeMode?.call() ?? ThemeMode.system;

  bool get _currentScreenOwnsAppBar =>
      _titles[_selectedIndex] == 'Install Center' ||
      _titles[_selectedIndex] == 'Remote';

  bool _isWindowedIPad(BuildContext context) {
    if (!Platform.isIOS) {
      return false;
    }

    final windowSize = MediaQuery.sizeOf(context);
    if (windowSize.shortestSide < 600) {
      return false;
    }

    final display = View.of(context).display;
    final displaySize = Size(
      display.size.width / display.devicePixelRatio,
      display.size.height / display.devicePixelRatio,
    );

    final windowShortSide = windowSize.shortestSide;
    final windowLongSide = windowSize.longestSide;
    final displayShortSide = displaySize.shortestSide;
    final displayLongSide = displaySize.longestSide;

    // iPadOS does not currently expose the window-control cluster as normal
    // Flutter safe-area padding. Detect a genuinely windowed iPad by comparing
    // the Flutter window with the physical display and reserve the top-left
    // area only in that case. A small tolerance avoids treating ordinary
    // fullscreen system insets as windowed mode.
    return windowShortSide < displayShortSide * 0.97 ||
        windowLongSide < displayLongSide * 0.97;
  }

  @override
  void initState() {
    super.initState();
    TabActivation.selectedIndex.value = _selectedIndex;

    TabActions.toggleMenu = _toggleMenu;

    _menuController =
        AnimationController(
          vsync: this,
          duration: const Duration(milliseconds: 220),
          value: 0,
        )..addListener(() {
          if (mounted) {
            setState(() {});
          }
        });

    _backdropAnimation = CurvedAnimation(
      parent: _menuController,
      curve: Curves.easeOut,
    );

    _connectionStateSubscription = _connectionService.stateChanges.listen(
      _handleConnectionStateChanged,
    );

    _loadLastSuccessfulConnection();
    _loadVersion();
  }

  @override
  void dispose() {
    TabActions.toggleMenu = null;
    _connectionStateSubscription?.cancel();
    _menuController.dispose();
    super.dispose();
  }

  Future<void> _loadLastSuccessfulConnection() async {
    final device = await _configRepository.loadLastSuccessfulConnection();
    if (!mounted) return;

    setState(() {
      _lastSuccessfulConnection = device;
    });
  }

  void _handleConnectionStateChanged(_) {
    if (!mounted) return;

    if (_connectionService.isConnected) {
      final host = _connectionService.lastHost;
      final name = _connectionService.lastName;
      final username = _connectionService.lastUsername;
      final password = _connectionService.lastPassword;

      if (host != null &&
          name != null &&
          username != null &&
          password != null) {
        final device = MiSTerDevice(
          name: name,
          ip: host,
          username: username,
          password: password,
        );
        _lastSuccessfulConnection = device;
        unawaited(_configRepository.saveLastSuccessfulConnection(device));
      }
    }

    setState(() {});
  }

  Future<void> _handleConnectionMenuAction() async {
    if (_connectionActionBusy) return;

    if (_connectionService.isConnected) {
      setState(() {
        _connectionActionBusy = true;
      });
      await _connectionService.disconnect();
      if (!mounted) return;
      setState(() {
        _connectionActionBusy = false;
      });
      return;
    }

    final device = _lastSuccessfulConnection;
    if (device == null) return;

    setState(() {
      _connectionActionBusy = true;
    });

    final result = await _connectionService.connect(
      name: device.name,
      host: device.ip,
      username: device.username,
      password: device.password,
    );

    if (!mounted) return;
    setState(() {
      _connectionActionBusy = false;
    });

    if (!result.success) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(result.message)));
    }
  }

  Future<void> _loadVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (!mounted) return;
      setState(() {
        _versionLabel = 'v${info.version}';
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _versionLabel = 'v4.0.1';
      });
    }
  }

  void _onItemTapped(int index) {
    if (_selectedIndex == index) {
      TabActivation.selectedIndex.value = index;
      _closeMenu();
      return;
    }

    setState(() {
      _selectedIndex = index;
    });

    TabActivation.selectedIndex.value = index;
    _closeMenu();
  }

  void _openMenu() {
    _menuController.fling(velocity: 1.0);
  }

  void _closeMenu() {
    _menuController.fling(velocity: -1.0);
  }

  void _toggleMenu() {
    if (_menuController.value >= 0.5) {
      _closeMenu();
    } else {
      _openMenu();
    }
  }

  void _handleOpenDragUpdate(DragUpdateDetails details) {
    final delta = details.primaryDelta ?? 0;
    _menuController.value = (_menuController.value + (delta / _menuWidth))
        .clamp(0.0, 1.0);
  }

  void _handleOpenDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;

    if (velocity > _velocityThreshold) {
      _openMenu();
      return;
    }

    if (_menuController.value > 0.5) {
      _openMenu();
    } else {
      _closeMenu();
    }
  }

  void _handleCloseDragUpdate(DragUpdateDetails details) {
    final delta = details.primaryDelta ?? 0;
    _menuController.value = (_menuController.value + (delta / _menuWidth))
        .clamp(0.0, 1.0);
  }

  void _handleCloseDragEnd(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;

    if (velocity < -_velocityThreshold) {
      _closeMenu();
      return;
    }

    if (_menuController.value >= 0.5) {
      _openMenu();
    } else {
      _closeMenu();
    }
  }

  void _goToHomeTab() {
    if (_isMenuVisible) {
      _closeMenu();
      return;
    }

    if (_selectedIndex == 0) {
      return;
    }

    setState(() {
      _selectedIndex = 0;
    });

    TabActivation.selectedIndex.value = 0;
  }

  Future<void> _setThemeMode(ThemeMode mode) async {
    await TabActions.setThemeMode?.call(mode);
    if (!mounted) return;
    setState(() {});
  }

  String _themeLabel(ThemeMode mode) {
    return switch (mode) {
      ThemeMode.system => 'Automatic',
      ThemeMode.light => 'Light',
      ThemeMode.dark => 'Dark',
    };
  }

  Widget _buildConnectionStatus(BuildContext context) {
    final theme = Theme.of(context);
    final isOnline = _connectionService.isConnected;
    final deviceName =
        _connectionService.connectedName ?? _connectionService.connectedHost;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
      ),
      child: Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(
              color: isOnline ? const Color(0xFF69F0AE) : Colors.white54,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  isOnline ? 'Online' : 'Offline',
                  style: theme.textTheme.labelLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (isOnline && deviceName != null) ...[
                  const SizedBox(height: 1),
                  Text(
                    deviceName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Colors.white70,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Icon(
            isOnline ? Icons.link_rounded : Icons.link_off_rounded,
            size: 20,
            color: Colors.white70,
          ),
        ],
      ),
    );
  }

  Widget _buildMenuPanel(BuildContext context) {
    final theme = Theme.of(context);
    const menuForeground = Colors.white;

    return Material(
      elevation: 8,
      color: theme.colorScheme.primary,
      child: SafeArea(
        right: false,
        bottom: Platform.isAndroid,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragUpdate: _handleCloseDragUpdate,
          onHorizontalDragEnd: _handleCloseDragEnd,
          child: SingleChildScrollView(
            primary: false,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 8, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'MiSTer Companion',
                          style: theme.textTheme.titleMedium?.copyWith(
                            color: menuForeground,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        tooltip: 'Hide menu',
                        onPressed: _toggleMenu,
                        style: IconButton.styleFrom(
                          backgroundColor: const Color(0xFF8069B7),
                          foregroundColor: const Color(0xFFD0BCFF),
                        ),
                        icon: const Icon(Icons.chevron_left),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                  child: _buildConnectionStatus(context),
                ),
                if (_connectionService.isConnected ||
                    _lastSuccessfulConnection != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    child: ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      leading: _connectionActionBusy
                          ? const SizedBox(
                              width: 24,
                              height: 24,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: menuForeground,
                              ),
                            )
                          : Icon(
                              _connectionService.isConnected
                                  ? Icons.link_off_rounded
                                  : Icons.link_rounded,
                              color: menuForeground,
                            ),
                      title: Text(
                        _connectionService.isConnected
                            ? 'Disconnect'
                            : 'Connect',
                        style: const TextStyle(color: menuForeground),
                      ),
                      enabled: !_connectionActionBusy,
                      onTap: _connectionActionBusy
                          ? null
                          : _handleConnectionMenuAction,
                    ),
                  ),
                Divider(height: 1, color: Colors.white.withValues(alpha: 0.18)),
                ListView.builder(
                  shrinkWrap: true,
                  primary: false,
                  physics: const NeverScrollableScrollPhysics(),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _navItems.length,
                  itemBuilder: (context, index) {
                    final item = _navItems[index];
                    final selected = _selectedIndex == index;

                    return Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      child: ListTile(
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                        ),
                        horizontalTitleGap: 12,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        tileColor: selected
                            ? Colors.white.withValues(alpha: 0.16)
                            : null,
                        leading: Icon(item.icon, color: menuForeground),
                        title: Text(
                          item.title,
                          maxLines: 2,
                          softWrap: true,
                          overflow: TextOverflow.visible,
                          style: const TextStyle(color: menuForeground),
                        ),
                        selected: selected,
                        onTap: () => _onItemTapped(index),
                      ),
                    );
                  },
                ),
                Divider(height: 1, color: Colors.white.withValues(alpha: 0.18)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      'Theme',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.16),
                      ),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<ThemeMode>(
                        value: _themeMode,
                        isExpanded: true,
                        dropdownColor: theme.colorScheme.primary,
                        iconEnabledColor: menuForeground,
                        style: const TextStyle(color: menuForeground),
                        items: const [
                          DropdownMenuItem(
                            value: ThemeMode.system,
                            child: Text(
                              'Automatic',
                              style: TextStyle(color: menuForeground),
                            ),
                          ),
                          DropdownMenuItem(
                            value: ThemeMode.light,
                            child: Text(
                              'Light',
                              style: TextStyle(color: menuForeground),
                            ),
                          ),
                          DropdownMenuItem(
                            value: ThemeMode.dark,
                            child: Text(
                              'Dark',
                              style: TextStyle(color: menuForeground),
                            ),
                          ),
                        ],
                        selectedItemBuilder: (context) => [
                          for (final mode in const [
                            ThemeMode.system,
                            ThemeMode.light,
                            ThemeMode.dark,
                          ])
                            Align(
                              alignment: Alignment.centerLeft,
                              child: Text(
                                _themeLabel(mode),
                                style: const TextStyle(color: menuForeground),
                              ),
                            ),
                        ],
                        onChanged: (value) {
                          if (value != null) {
                            _setThemeMode(value);
                          }
                        },
                      ),
                    ),
                  ),
                ),
                Divider(height: 1, color: Colors.white.withValues(alpha: 0.18)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      _versionLabel.isEmpty
                          ? 'Loading version...'
                          : _versionLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLeftEdgeSwipeZone() {
    return Positioned(
      left: 0,
      top: 0,
      bottom: 0,
      width: _edgeSwipeWidth,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragUpdate: _handleOpenDragUpdate,
        onHorizontalDragEnd: _handleOpenDragEnd,
        child: const SizedBox.expand(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final menuLeft = -_menuWidth + (_menuWidth * _menuController.value);
    final backdropOpacity = (_backdropAnimation?.value ?? 0) * 0.18;
    final hideGlobalAppBar = _currentScreenOwnsAppBar;
    final windowedIPad = _isWindowedIPad(context);
    final appBarLeadingWidth = windowedIPad
        ? kToolbarHeight + _windowedIPadLeadingInset
        : null;

    return PopScope(
      canPop: _selectedIndex == 0 && !_isMenuVisible,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) {
          return;
        }

        _goToHomeTab();
      },
      child: Scaffold(
        appBar: hideGlobalAppBar
            ? null
            : AppBar(
                backgroundColor: theme.colorScheme.surface,
                foregroundColor: theme.colorScheme.onSurface,
                leadingWidth: appBarLeadingWidth,
                leading: _isMenuFullyOpen
                    ? (windowedIPad ? const SizedBox.shrink() : null)
                    : Padding(
                        padding: EdgeInsets.only(
                          left: windowedIPad ? _windowedIPadLeadingInset : 0,
                        ),
                        child: IconButton(
                          tooltip: 'Show menu',
                          onPressed: _toggleMenu,
                          icon: Icon(
                            Icons.chevron_right,
                            color: theme.colorScheme.onSurface,
                          ),
                        ),
                      ),
                title: Text(_titles[_selectedIndex]),
              ),
        body: SafeArea(
          top: false,
          left: false,
          right: false,
          bottom: Platform.isAndroid,
          child: Stack(
            children: [
              Positioned.fill(
                child: IndexedStack(index: _selectedIndex, children: _screens),
              ),
              if (_menuController.value == 0) _buildLeftEdgeSwipeZone(),
              if (_menuController.value > 0)
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.translucent,
                    onTap: _closeMenu,
                    onHorizontalDragUpdate: _handleCloseDragUpdate,
                    onHorizontalDragEnd: _handleCloseDragEnd,
                    child: Container(
                      color: Colors.black.withValues(alpha: backdropOpacity),
                    ),
                  ),
                ),
              Positioned(
                left: menuLeft,
                top: 0,
                bottom: 0,
                width: _menuWidth,
                child: _buildMenuPanel(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
