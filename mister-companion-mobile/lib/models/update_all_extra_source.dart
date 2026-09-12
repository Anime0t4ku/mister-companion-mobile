class UpdateAllExtraSource {
  final String displayName;
  final String databaseId;
  final String databaseUrl;
  final String iniBlock;
  final bool enabled;
  final String cloudItemId;

  const UpdateAllExtraSource({
    required this.displayName,
    required this.databaseId,
    required this.databaseUrl,
    this.iniBlock = '',
    required this.enabled,
    this.cloudItemId = '',
  });

  UpdateAllExtraSource copyWith({
    String? displayName,
    String? databaseId,
    String? databaseUrl,
    String? iniBlock,
    bool? enabled,
    String? cloudItemId,
  }) =>
      UpdateAllExtraSource(
        displayName: displayName ?? this.displayName,
        databaseId: databaseId ?? this.databaseId,
        databaseUrl: databaseUrl ?? this.databaseUrl,
        iniBlock: iniBlock ?? this.iniBlock,
        enabled: enabled ?? this.enabled,
        cloudItemId: cloudItemId ?? this.cloudItemId,
      );

  Map<String, dynamic> toJson() => {
        'display_name': displayName,
        'database_id': databaseId,
        'db_url': databaseUrl,
        'ini_block': iniBlock,
        if (cloudItemId.isNotEmpty) 'cloud_item_id': cloudItemId,
      };

  factory UpdateAllExtraSource.fromJson(Map<String, dynamic> json) =>
      UpdateAllExtraSource(
        displayName: (json['display_name'] ?? '').toString(),
        databaseId: (json['database_id'] ?? '').toString(),
        databaseUrl: (json['db_url'] ?? '').toString(),
        iniBlock: (json['ini_block'] ?? '').toString(),
        enabled: json['enabled'] == true,
        cloudItemId: (json['cloud_item_id'] ?? '').toString().trim().toLowerCase(),
      );

  Map<String, dynamic> cloudContent() => {
        'display_name': displayName.trim(),
        'database_id': databaseId.trim(),
        'db_url': databaseUrl.trim(),
        'ini_block': iniBlock.replaceAll('\r\n', '\n').replaceAll('\r', '\n').replaceFirst(RegExp(r'\n+$'), ''),
      };
}
