import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const _raApiBase = 'https://retroachievements.org/API';
const _raSiteBase = 'https://retroachievements.org';

class RetroAchievementsCredentials {
  final String username;
  final String apiKey;

  const RetroAchievementsCredentials({
    required this.username,
    required this.apiKey,
  });

  bool get isComplete => username.trim().isNotEmpty && apiKey.trim().isNotEmpty;
}

class RaProfile {
  final String username;
  final String avatarUrl;
  final int points;
  final int truePoints;
  final int rank;
  final String status;
  final String lastGame;

  const RaProfile({
    required this.username,
    required this.avatarUrl,
    required this.points,
    required this.truePoints,
    required this.rank,
    required this.status,
    required this.lastGame,
  });
}

class RaGame {
  final String id;
  final String title;
  final String console;
  final String iconUrl;
  final int achieved;
  final int hardcore;
  final int total;
  final int consoleId;
  final String lastPlayed;

  const RaGame({
    required this.id,
    required this.title,
    required this.console,
    required this.iconUrl,
    required this.achieved,
    required this.hardcore,
    required this.total,
    required this.consoleId,
    required this.lastPlayed,
  });

  int get percent => total <= 0
      ? 0
      : ((achieved / total) * 100).round().clamp(0, 100).toInt();
}

class RaAchievement {
  final String id;
  final String gameTitle;
  final String console;
  final String title;
  final String description;
  final int points;
  final String trueRatio;
  final String badgeUrl;
  final String dateEarned;
  final String dateEarnedHardcore;

  const RaAchievement({
    required this.id,
    required this.gameTitle,
    required this.console,
    required this.title,
    required this.description,
    required this.points,
    required this.trueRatio,
    required this.badgeUrl,
    required this.dateEarned,
    required this.dateEarnedHardcore,
  });

  bool get hardcoreUnlocked => dateEarnedHardcore.isNotEmpty;
  bool get softcoreUnlocked => dateEarned.isNotEmpty || hardcoreUnlocked;
  bool get unlocked => softcoreUnlocked || hardcoreUnlocked;
}

class RaSetOption {
  final String id;
  final String title;
  final String type;
  final String imageUrl;

  const RaSetOption({
    required this.id,
    required this.title,
    required this.type,
    required this.imageUrl,
  });

  String get displayTitle {
    if (type.isEmpty || title.toLowerCase().contains(type.toLowerCase())) {
      return title;
    }
    return '$type: $title';
  }
}

class RaGameDetails {
  final RaGame game;
  final List<RaAchievement> achievements;
  final List<RaSetOption> sets;

  const RaGameDetails({
    required this.game,
    required this.achievements,
    required this.sets,
  });
}

class RaDashboard {
  final RaProfile profile;
  final List<RaGame> recentGames;
  final List<RaGame> allGames;

  const RaDashboard({
    required this.profile,
    required this.recentGames,
    required this.allGames,
  });
}

class RetroAchievementsService {
  static const _usernameKey = 'retroachievements_username';
  static const _apiKeyKey = 'retroachievements_api_key';

  final http.Client _client;
  final Map<int, List<Map<String, dynamic>>> _consoleGamesCache = {};

  RetroAchievementsService({http.Client? client}) : _client = client ?? http.Client();

  Future<RetroAchievementsCredentials> loadCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    return RetroAchievementsCredentials(
      username: prefs.getString(_usernameKey) ?? '',
      apiKey: prefs.getString(_apiKeyKey) ?? '',
    );
  }

  Future<void> saveCredentials(RetroAchievementsCredentials credentials) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_usernameKey, credentials.username.trim());
    await prefs.setString(_apiKeyKey, credentials.apiKey.trim());
  }

  Future<RaDashboard> loadDashboard(RetroAchievementsCredentials credentials) async {
    final summary = await _getJson(
      'API_GetUserSummary.php',
      {'y': credentials.apiKey, 'u': credentials.username, 'g': '10', 'a': '10'},
    );
    final completion = await _getCompletion(credentials);
    final summaryMap = _asMap(summary);

    final allGames = completion.map(_gameFromCompletion).where((game) => game.id.isNotEmpty).toList()
      ..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));

    final completionById = {for (final game in allGames) game.id: game};
    final recentRaw = summaryMap['RecentlyPlayed'] ?? summaryMap['recentlyPlayed'];
    final recentGames = <RaGame>[];
    if (recentRaw is List) {
      for (final raw in recentRaw) {
        final map = _asMap(raw);
        final id = _string(map['GameID'] ?? map['gameId']);
        final known = completionById[id];
        recentGames.add(
          known ??
              RaGame(
                id: id,
                title: _string(map['Title'] ?? map['title']),
                console: _string(map['ConsoleName'] ?? map['consoleName']),
                iconUrl: _imageUrl(map['ImageIcon'] ?? map['imageIcon']),
                achieved: 0,
                hardcore: 0,
                total: _int(map['AchievementsTotal'] ?? map['achievementsTotal']),
                consoleId: _int(map['ConsoleID'] ?? map['consoleId']),
                lastPlayed: _string(map['LastPlayed'] ?? map['lastPlayed']),
              ),
        );
      }
    }

    final username = _string(summaryMap['User'] ?? summaryMap['Username'] ?? credentials.username);
    final lastGameMap = _asMap(summaryMap['LastGame']);
    final profile = RaProfile(
      username: username,
      avatarUrl: _imageUrl(summaryMap['UserPic'] ?? summaryMap['Avatar'] ?? '/UserPic/$username.png'),
      points: _int(summaryMap['TotalPoints'] ?? summaryMap['Points']),
      truePoints: _int(summaryMap['TotalTruePoints'] ?? summaryMap['TruePoints']),
      rank: _int(summaryMap['Rank']),
      status: _string(summaryMap['Status'] ?? summaryMap['AccountType']),
      lastGame: _string(lastGameMap['Title'] ?? summaryMap['LastGameTitle']),
    );

    return RaDashboard(profile: profile, recentGames: recentGames, allGames: allGames);
  }

  Future<RaGameDetails> loadGameDetails(
    RetroAchievementsCredentials credentials,
    RaGame game,
  ) async {
    final data = _asMap(await _getJson(
      'API_GetGameInfoAndUserProgress.php',
      {'u': credentials.username, 'y': credentials.apiKey, 'g': game.id},
    ));

    final actualGame = RaGame(
      id: _string(data['ID'] ?? data['GameID'] ?? game.id),
      title: _string(data['Title'] ?? game.title),
      console: _string(data['ConsoleName'] ?? game.console),
      iconUrl: _imageUrl(data['ImageIcon'] ?? game.iconUrl),
      achieved: game.achieved,
      hardcore: game.hardcore,
      total: game.total,
      consoleId: _int(data['ConsoleID'] ?? game.consoleId),
      lastPlayed: game.lastPlayed,
    );

    final achievements = <RaAchievement>[];
    final rawAchievements = data['Achievements'] ?? data['achievements'];
    if (rawAchievements is Map) {
      for (final entry in rawAchievements.entries) {
        final raw = _asMap(entry.value);
        final badge = _string(raw['BadgeName'] ?? raw['badgeName']);
        achievements.add(
          RaAchievement(
            id: _string(raw['ID'] ?? entry.key),
            gameTitle: actualGame.title,
            console: actualGame.console,
            title: _string(raw['Title'] ?? raw['title']),
            description: _string(raw['Description'] ?? raw['description']),
            points: _int(raw['Points'] ?? raw['points']),
            trueRatio: _string(raw['TrueRatio'] ?? raw['trueRatio']),
            badgeUrl: badge.isEmpty ? '' : _imageUrl('/Badge/$badge.png'),
            dateEarned: _string(raw['DateEarned'] ?? raw['DateAwarded']),
            dateEarnedHardcore: _string(raw['DateEarnedHardcore']),
          ),
        );
      }
    }

    achievements.sort((a, b) {
      if (a.unlocked != b.unlocked) return a.unlocked ? -1 : 1;
      return a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });

    final sets = await _getSetOptions(credentials.apiKey, data, actualGame);
    return RaGameDetails(game: actualGame, achievements: achievements, sets: sets);
  }

  Future<List<dynamic>> _getCompletion(RetroAchievementsCredentials credentials) async {
    final results = <dynamic>[];
    var offset = 0;
    const count = 500;
    while (true) {
      final data = await _getJson('API_GetUserCompletionProgress.php', {
        'u': credentials.username,
        'y': credentials.apiKey,
        'c': '$count',
        'o': '$offset',
      });
      final map = _asMap(data);
      final raw = data is List ? data : (map['Results'] ?? map['UserCompletionProgress'] ?? const []);
      final page = raw is List ? raw : raw is Map ? raw.values.toList() : const <dynamic>[];
      results.addAll(page);
      if (page.length < count) break;
      final total = _int(map['Total']);
      if (total > 0 && results.length >= total) break;
      offset += count;
    }
    return results;
  }

  Future<List<RaSetOption>> _getSetOptions(String apiKey, Map<String, dynamic> data, RaGame game) async {
    final consoleId = _int(data['ConsoleID'] ?? game.consoleId);
    if (consoleId <= 0) {
      return [RaSetOption(id: game.id, title: 'Base Set', type: 'Base', imageUrl: game.iconUrl)];
    }
    final games = await _getConsoleGames(apiKey, consoleId);
    final key = _matchTitle(data['Title'] ?? game.title);
    final related = games.where((item) => _matchTitle(item['Title'] ?? item['title']) == key).toList();
    Map<String, dynamic>? base;
    for (final candidate in related) {
      if (!_hasSetHint(candidate['Title'])) {
        base = candidate;
        break;
      }
    }
    base ??= data;
    final baseId = _string(base['ID'] ?? base['GameID'] ?? game.id);
    final options = <RaSetOption>[
      RaSetOption(
        id: baseId,
        title: 'Base Set',
        type: 'Base',
        imageUrl: _imageUrl(base['ImageIcon'] ?? game.iconUrl),
      ),
    ];
    final seen = <String>{baseId};
    for (final candidate in related) {
      final id = _string(candidate['ID'] ?? candidate['GameID']);
      final title = _string(candidate['Title']);
      if (id.isEmpty || seen.contains(id) || !_hasSetHint(title)) continue;
      seen.add(id);
      final type = _setType(title);
      options.add(RaSetOption(
        id: id,
        title: _setLabel(title, type),
        type: type,
        imageUrl: _imageUrl(candidate['ImageIcon']),
      ));
    }
    const order = {'Base': 0, 'Bonus': 1, 'Challenge': 2, 'Specialty': 3, 'Exclusive': 4, 'Subset': 5, 'Set': 6};
    options.sort((a, b) {
      final compare = (order[a.type] ?? 99).compareTo(order[b.type] ?? 99);
      return compare != 0 ? compare : a.title.toLowerCase().compareTo(b.title.toLowerCase());
    });
    return options;
  }

  Future<List<Map<String, dynamic>>> _getConsoleGames(String apiKey, int consoleId) async {
    final cached = _consoleGamesCache[consoleId];
    if (cached != null) return cached;
    final data = await _getJson('API_GetGameList.php', {'y': apiKey, 'i': '$consoleId', 'f': '1', 'h': '0'});
    final raw = data is List ? data : (_asMap(data)['Results'] ?? _asMap(data)['Games'] ?? const []);
    final games = raw is List
        ? raw.map(_asMap).toList()
        : raw is Map
            ? raw.values.map(_asMap).toList()
            : <Map<String, dynamic>>[];
    _consoleGamesCache[consoleId] = games;
    return games;
  }

  Future<dynamic> _getJson(String endpoint, Map<String, String> params) async {
    final uri = Uri.parse('$_raApiBase/$endpoint').replace(queryParameters: params);
    final response = await _client.get(uri).timeout(const Duration(seconds: 25));
    if (response.statusCode != 200) {
      throw Exception('RetroAchievements request failed (${response.statusCode}).');
    }
    final data = jsonDecode(response.body);
    if (data is Map && (data['Error'] ?? data['error']) != null) {
      throw Exception(_string(data['Error'] ?? data['error']));
    }
    return data;
  }

  RaGame _gameFromCompletion(dynamic rawValue) {
    final raw = _asMap(rawValue);
    return RaGame(
      id: _string(raw['GameID'] ?? raw['gameId'] ?? raw['ID']),
      title: _string(raw['Title'] ?? raw['title']),
      console: _string(raw['ConsoleName'] ?? raw['consoleName']),
      iconUrl: _imageUrl(raw['ImageIcon'] ?? raw['imageIcon']),
      achieved: _int(raw['NumAwarded'] ?? raw['NumAchieved']),
      hardcore: _int(raw['NumAwardedHardcore'] ?? raw['NumAchievedHardcore']),
      total: _int(raw['MaxPossible'] ?? raw['NumPossibleAchievements'] ?? raw['AchievementsTotal']),
      consoleId: _int(raw['ConsoleID'] ?? raw['consoleId']),
      lastPlayed: _string(raw['LastPlayed'] ?? raw['lastPlayed']),
    );
  }

  static Map<String, dynamic> _asMap(dynamic value) {
    if (value is Map<String, dynamic>) return value;
    if (value is Map) return value.map((key, item) => MapEntry('$key', item));
    return <String, dynamic>{};
  }

  static String _string(dynamic value) => value?.toString().trim() ?? '';
  static int _int(dynamic value) => int.tryParse(_string(value)) ?? 0;
  static String _imageUrl(dynamic value) {
    final path = _string(value);
    if (path.isEmpty) return '';
    if (path.startsWith('http://') || path.startsWith('https://')) return path;
    return path.startsWith('/') ? '$_raSiteBase$path' : '$_raSiteBase/$path';
  }

  static String _stripSetMarker(dynamic value) {
    var text = _string(value);
    text = text.replaceAll(RegExp(r'\s*\[\s*subset\s*-\s*[^\]]+\]\s*', caseSensitive: false), ' ');
    text = text.replaceAll(RegExp(r'\s*\[\s*subset\s*\]\s*', caseSensitive: false), ' ');
    text = text.replaceAll(RegExp(r'\s*~\s*(bonus|challenge|specialty|exclusive|subset)\s*~\s*', caseSensitive: false), ' ');
    return text.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  static String _matchTitle(dynamic value) => _stripSetMarker(value)
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  static bool _hasSetHint(dynamic value) {
    final text = _string(value).toLowerCase();
    return ['[subset', 'subset -', '~ bonus ~', '~ challenge ~', '~ specialty ~', '~ exclusive ~']
        .any(text.contains);
  }

  static String _setType(String title) {
    final text = title.toLowerCase();
    if (text.contains('bonus')) return 'Bonus';
    if (text.contains('challenge')) return 'Challenge';
    if (text.contains('special')) return 'Specialty';
    if (text.contains('exclusive')) return 'Exclusive';
    if (text.contains('subset')) return 'Subset';
    return 'Set';
  }

  static String _setLabel(String title, String type) {
    final match = RegExp(r'\[\s*subset\s*-\s*([^\]]+)\]', caseSensitive: false).firstMatch(title);
    if (match != null && (match.group(1) ?? '').trim().isNotEmpty) return match.group(1)!.trim();
    final tilde = RegExp(r'~\s*(bonus|challenge|specialty|exclusive|subset)\s*~\s*(.*)$', caseSensitive: false).firstMatch(title);
    if (tilde != null && (tilde.group(2) ?? '').trim().isNotEmpty) return tilde.group(2)!.trim();
    final stripped = _stripSetMarker(title);
    return stripped.isEmpty ? '$type Set' : stripped;
  }
}
