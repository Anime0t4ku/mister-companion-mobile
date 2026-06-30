import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'screens/app_settings_screen.dart';
import 'screens/connection_screen.dart';
import 'screens/device_screen.dart';
import 'screens/install_center_screen.dart';
import 'screens/manual_reader_screen.dart';
import 'screens/mister_settings_screen.dart';
import 'screens/remote_screen.dart';
import 'screens/retroachievements_screen.dart';
import 'services/connection_service.dart';
import 'services/foreground_connection_service.dart';

const _brandPurple = Color(0xFF6750A4);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
    final scheme = ColorScheme.fromSeed(
      seedColor: _brandPurple,
      brightness: brightness,
    ).copyWith(
      primary: _brandPurple,
    );

    return ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      appBarTheme: const AppBarTheme(
        backgroundColor: _brandPurple,
        foregroundColor: Colors.white,
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: _brandPurple,
          foregroundColor: Colors.white,
          disabledBackgroundColor: _brandPurple.withValues(alpha: 0.35),
          disabledForegroundColor: Colors.white70,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: _brandPurple,
          foregroundColor: Colors.white,
          disabledBackgroundColor: _brandPurple.withValues(alpha: 0.35),
          disabledForegroundColor: Colors.white70,
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor:
              brightness == Brightness.dark ? Colors.white : _brandPurple,
          disabledForegroundColor: brightness == Brightness.dark
              ? Colors.white38
              : _brandPurple.withValues(alpha: 0.45),
          side: BorderSide(
            color:
                brightness == Brightness.dark ? Colors.white70 : _brandPurple,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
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

  const _NavItem({
    required this.title,
    required this.icon,
  });
}

class MainNavigationScreen extends StatefulWidget {
  const MainNavigationScreen({super.key});

  @override
  State<MainNavigationScreen> createState() => _MainNavigationScreenState();
}

class _MainNavigationScreenState extends State<MainNavigationScreen>
    with SingleTickerProviderStateMixin {
  static const double _menuWidth = 240;
  static const double _edgeSwipeWidth = 24;
  static const double _velocityThreshold = 700;

  int _selectedIndex = 0;
  String _versionLabel = '';

  late final AnimationController _menuController;
  Animation<double>? _backdropAnimation;

  static const List<String> _titles = [
    'Connection',
    'Device',
    'Install Center',
    'MiSTer Settings',
    'Remote',
    'Manual Reader',
    'RetroAchievements',
    'App Settings',
  ];

  static const List<_NavItem> _navItems = [
    _NavItem(title: 'Connection', icon: Icons.link),
    _NavItem(title: 'Device', icon: Icons.memory),
    _NavItem(title: 'Install Center', icon: Icons.apps),
    _NavItem(title: 'MiSTer Settings', icon: Icons.tune),
    _NavItem(title: 'Remote', icon: Icons.gamepad),
    _NavItem(title: 'Manual Reader', icon: Icons.menu_book),
    _NavItem(title: 'RetroAchievements', icon: Icons.emoji_events),
    _NavItem(title: 'App Settings', icon: Icons.settings),
  ];

  final List<Widget> _screens = const [
    ConnectionScreen(),
    DeviceScreen(),
    InstallCenterScreen(),
    MiSTerSettingsScreen(),
    RemoteScreen(),
    ManualReaderScreen(),
    RetroAchievementsScreen(),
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

  @override
  void initState() {
    super.initState();
    TabActivation.selectedIndex.value = _selectedIndex;

    TabActions.toggleMenu = _toggleMenu;

    _menuController = AnimationController(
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

    _loadVersion();
  }

  @override
  void dispose() {
    TabActions.toggleMenu = null;
    _menuController.dispose();
    super.dispose();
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
        _versionLabel = 'v1.3.0';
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
    _menuController.value =
        (_menuController.value + (delta / _menuWidth)).clamp(0.0, 1.0);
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
    _menuController.value =
        (_menuController.value + (delta / _menuWidth)).clamp(0.0, 1.0);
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
                      icon: const Icon(
                        Icons.chevron_left,
                        color: menuForeground,
                      ),
                    ),
                  ],
                ),
              ),
              Divider(
                height: 1,
                color: Colors.white.withValues(alpha: 0.18),
              ),
              Expanded(
                child: ListView.builder(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _navItems.length,
                  itemBuilder: (context, index) {
                    final item = _navItems[index];
                    final selected = _selectedIndex == index;

                    return Padding(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      child: ListTile(
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                        tileColor: selected
                            ? Colors.white.withValues(alpha: 0.16)
                            : null,
                        leading: Icon(
                          item.icon,
                          color: menuForeground,
                        ),
                        title: Text(
                          item.title,
                          style: const TextStyle(color: menuForeground),
                        ),
                        selected: selected,
                        onTap: () => _onItemTapped(index),
                      ),
                    );
                  },
                ),
              ),
              Divider(
                height: 1,
                color: Colors.white.withValues(alpha: 0.18),
              ),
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
              Divider(
                height: 1,
                color: Colors.white.withValues(alpha: 0.18),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    _versionLabel.isEmpty ? 'Loading version...' : _versionLabel,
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
                backgroundColor: theme.colorScheme.primary,
                foregroundColor: Colors.white,
                leading: _isMenuFullyOpen
                    ? null
                    : IconButton(
                        tooltip: 'Show menu',
                        onPressed: _toggleMenu,
                        icon: const Icon(
                          Icons.chevron_right,
                          color: Colors.white,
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
                child: IndexedStack(
                  index: _selectedIndex,
                  children: _screens,
                ),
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