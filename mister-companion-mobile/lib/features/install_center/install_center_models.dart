class InstallCenterCategory {
  final String id;
  final String name;
  final String description;
  final int sortOrder;
  final bool hideWhenEmpty;

  const InstallCenterCategory({
    required this.id,
    required this.name,
    required this.description,
    required this.sortOrder,
    required this.hideWhenEmpty,
  });

  factory InstallCenterCategory.fromJson(Map<String, dynamic> json) {
    return InstallCenterCategory(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? json['id'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      sortOrder: _asInt(json['sort_order']),
      hideWhenEmpty: json['hide_when_empty'] == true,
    );
  }
}

class InstallCenterItem {
  final String id;
  final String category;
  final String type;
  final String handler;
  final String name;
  final String author;
  final String version;
  final String releaseDate;
  final String dateAdded;
  final String description;
  final String thumbnail;
  final String resolvedThumbnail;
  final List<String> gallery;
  final String system;
  final List<String> genres;
  final Map<String, dynamic> raw;

  const InstallCenterItem({
    required this.id,
    required this.category,
    required this.type,
    required this.handler,
    required this.name,
    required this.author,
    required this.version,
    required this.releaseDate,
    required this.dateAdded,
    required this.description,
    required this.thumbnail,
    required this.resolvedThumbnail,
    required this.gallery,
    required this.system,
    required this.genres,
    required this.raw,
  });

  factory InstallCenterItem.fromJson(Map<String, dynamic> json) {
    return InstallCenterItem(
      id: (json['id'] ?? '').toString(),
      category: (json['category'] ?? '').toString(),
      type: (json['type'] ?? '').toString(),
      handler: (json['handler'] ?? '').toString(),
      name: (json['name'] ?? json['id'] ?? '').toString(),
      author: (json['author'] ?? '').toString(),
      version: (json['version'] ?? '').toString(),
      releaseDate: (json['release_date'] ?? '').toString(),
      dateAdded: (json['date_added'] ?? '').toString(),
      description: (json['description'] ?? '').toString(),
      thumbnail: (json['thumbnail'] ?? '').toString(),
      resolvedThumbnail: (json['resolved_thumbnail'] ?? '').toString(),
      gallery: _asStringList(json['gallery']),
      system: (json['system'] ?? '').toString(),
      genres: _asStringList(json['genres']),
      raw: Map<String, dynamic>.from(json),
    );
  }

  String get displayType {
    return switch (type) {
      'script' => 'Script',
      'core' => 'Core',
      'extra' => 'Extra',
      'rom' => 'ROM',
      'wallpaper_pack' => 'Wallpaper Pack',
      _ => type.isEmpty ? 'Item' : type,
    };
  }

  String get defaultInstallPath {
    return (raw['default_install_path'] ?? '').toString();
  }

  bool get allowCustomInstallPath {
    return raw['allow_custom_install_path'] == true;
  }

  Map<String, dynamic> get download {
    final value = raw['download'];
    if (value is Map) {
      return Map<String, dynamic>.from(value);
    }
    return const <String, dynamic>{};
  }

  String get licenseName => (raw['license_name'] ?? '').toString();
  String get licenseUrl => (raw['license_url'] ?? '').toString();
  String get sourceUrl {
    if (category == 'roms' || type == 'rom') {
      return (raw['source_url'] ?? '').toString();
    }
    return (raw['project_url'] ?? '').toString();
  }
  String get officialUrl => (raw['official_url'] ?? '').toString();
  String get permissionNote => (raw['permission_note'] ?? '').toString();
  String get redistributionNotes => (raw['redistribution_notes'] ?? '').toString();
  String get redistributionStatus {
    return (raw['redistribution_status'] ?? raw['redistribution'] ?? '').toString();
  }
}



class InstallCenterCatalog {
  final String catalogVersion;
  final String updated;
  final List<InstallCenterCategory> categories;
  final List<InstallCenterItem> items;

  const InstallCenterCatalog({
    required this.catalogVersion,
    required this.updated,
    required this.categories,
    required this.items,
  });

  factory InstallCenterCatalog.fromJson(Map<String, dynamic> json) {
    final categories = (json['categories'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => InstallCenterCategory.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.id.isNotEmpty)
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    final items = (json['items'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => InstallCenterItem.fromJson(Map<String, dynamic>.from(e)))
        .where((e) => e.id.isNotEmpty && e.name.isNotEmpty)
        .toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    final visibleCategoryIds = <String>{};
    for (final category in categories) {
      if (!category.hideWhenEmpty || items.any((item) => item.category == category.id)) {
        visibleCategoryIds.add(category.id);
      }
    }

    return InstallCenterCatalog(
      catalogVersion: (json['catalog_version'] ?? '').toString(),
      updated: (json['updated'] ?? '').toString(),
      categories: categories.where((c) => visibleCategoryIds.contains(c.id)).toList(),
      items: items.where((item) => visibleCategoryIds.contains(item.category)).toList(),
    );
  }
}

enum InstallCenterStatusKind {
  installed,
  notInstalled,
  updateAvailable,
  needsConnection,
  unsupported,
  unknown,
  partial,
}

class InstallCenterStatus {
  final InstallCenterStatusKind kind;
  final bool installed;
  final bool updateAvailable;
  final bool installEnabled;
  final bool uninstallEnabled;
  final String statusText;
  final String installedVersion;
  final String latestVersion;
  final String latestError;
  final String installPath;
  final Map<String, dynamic> extra;

  const InstallCenterStatus({
    required this.kind,
    required this.installed,
    required this.updateAvailable,
    required this.installEnabled,
    required this.uninstallEnabled,
    required this.statusText,
    this.installedVersion = '',
    this.latestVersion = '',
    this.latestError = '',
    this.installPath = '',
    this.extra = const <String, dynamic>{},
  });

  const InstallCenterStatus.needsConnection()
      : kind = InstallCenterStatusKind.needsConnection,
        installed = false,
        updateAvailable = false,
        installEnabled = false,
        uninstallEnabled = false,
        statusText = 'Needs connection',
        installedVersion = '',
        latestVersion = '',
        latestError = '',
        installPath = '',
        extra = const <String, dynamic>{};

  const InstallCenterStatus.unsupported([String text = 'Not available on mobile yet'])
      : kind = InstallCenterStatusKind.unsupported,
        installed = false,
        updateAvailable = false,
        installEnabled = false,
        uninstallEnabled = false,
        statusText = text,
        installedVersion = '',
        latestVersion = '',
        latestError = '',
        installPath = '',
        extra = const <String, dynamic>{};
}

int _asInt(dynamic value) {
  if (value is int) return value;
  return int.tryParse((value ?? '').toString()) ?? 0;
}

List<String> _asStringList(dynamic value) {
  if (value is! List) return const [];
  return value.map((e) => e.toString()).where((e) => e.trim().isNotEmpty).toList();
}
