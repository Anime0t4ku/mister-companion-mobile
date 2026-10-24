import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:mister_companion_mobile/services/update_all_source_definitions.dart';

void main() {
  test('update_all definitions match Desktop sources and filters', () {
    final expected =
        jsonDecode(
              File(
                'test/fixtures/update_all_desktop_sources.json',
              ).readAsStringSync(),
            )
            as Map;
    final groups = {
      'ARTWORKDB_SOURCES': updateAllBoxartSources,
      'SCREENSHOTDB_SOURCES': updateAllScreenshotSources,
      'TITLESCREENDB_SOURCES': updateAllTitleScreenSources,
    };
    for (final entry in groups.entries) {
      final actual = entry.value.map((s) => [s.id, s.label, s.url]).toList();
      assert(jsonEncode(actual) == jsonEncode(expected[entry.key]), entry.key);
    }
    assert(
      jsonEncode(
            updateAllManualSources.map((s) => [s.key, s.value]).toList(),
          ) ==
          jsonEncode(expected['MANUALSDB_SOURCES']),
    );
    assert(
      jsonEncode(updateAllFrontierFilters) ==
          jsonEncode(expected['MISTER_FRONTIER_FILTERS']),
    );
    assert(updateAllArtworkSources.map((s) => s.id).toSet().length == 117);
    final ini = buildUpdateAllArtworkIni(
      updateAllArtworkSources.map((s) => s.id),
    );
    for (final source in updateAllArtworkSources) {
      assert(ini.contains('[${source.id}]\ndb_url = ${source.url}\n'));
    }
    assert(buildUpdateAllArtworkIni([]).isEmpty);
    final screenshotOnly = buildUpdateAllArtworkIni(
      updateAllScreenshotSources.map((s) => s.id),
    );
    assert(!screenshotOnly.contains('_box2d'));
    assert(!screenshotOnly.contains('_titles'));
    for (final pair in updateAllMainSources.entries) {
      assert(updateAllMainSourceLabel(pair.value) == pair.key);
    }
    assert(updateAllMainSourceLabel('') == 'MiSTer-devel (Stable Linux)');
    assert(
      updateAllCoinOpFilter('Auto', 'Beta') ==
          '[MiSTer] !coinop-collection-alpha',
    );
    assert(updateAllCoinOpFilter('Public', 'Alpha').isEmpty);
    assert(updateAllCoinOpFilter('Alpha', 'Public') == '[MiSTer]');
    assert(updateAllCoinOpEffectiveRelease('') == 'Public');
    assert(
      updateAllCoinOpEffectiveRelease('[MiSTer] !coinop-collection-alpha') ==
          'Beta',
    );
    assert(updateAllCoinOpEffectiveRelease('[MiSTer]') == 'Alpha');
    print(
      'Passed: exact Desktop parity for 117 artwork databases, 52 manuals sources, 7 Frontier filters; main-source round trips; Coin-Op filters; combined/independent artwork output.',
    );
  });
}
