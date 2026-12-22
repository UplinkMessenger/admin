import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

/// Uplink Admin draws Uplink's own screens, which draw with Uplink's assets, shaders and fonts.
///
/// Rather than comparing the raw text of `flutter:`, this validates `shaders`, `assets`, `fonts`, and `hooks` as parsed
/// YAML against the root app's `pubspec.yaml` with explicit exceptions, and verifies that every declared entry exists on
/// disk through `apps/admin`'s asset/shader links.

/// Root app assets intentionally omitted from Uplink Admin.
const excludedAppAssets = <String>{
  // Uplink's developer-mode E2E & Unit Tests pane; Admin never renders it.
  'assets/dev/test_status.json',
};

/// Admin-only assets not declared in the root app.
const extraAdminAssets = <String>{};

/// Root app shaders intentionally omitted from Uplink Admin.
const excludedAppShaders = <String>{};

/// Admin-only shaders not declared in the root app.
const extraAdminShaders = <String>{};

/// Root app font families intentionally omitted from Uplink Admin.
const excludedAppFonts = <String>{};

/// Admin-only font families not declared in the root app.
const extraAdminFonts = <String>{};

YamlMap _loadPubspec(String path) {
  final doc = loadYaml(File(path).readAsStringSync());
  expect(doc, isA<YamlMap>(), reason: '$path must parse as a YAML map');
  return doc as YamlMap;
}

YamlMap _flutterSection(YamlMap doc, String label) {
  final section = doc['flutter'];
  expect(section, isA<YamlMap>(), reason: '$label must contain a flutter: map');
  return section as YamlMap;
}

List<String> _stringList(YamlMap section, String key, String label) {
  final raw = section[key];
  if (raw == null) return const [];
  expect(raw, isA<YamlList>(), reason: '$label flutter.$key must be a YAML list');
  final out = <String>[];
  for (final item in raw as YamlList) {
    if (item is String) {
      out.add(item);
    } else if (item is YamlMap && item['path'] is String) {
      out.add(item['path'] as String);
    } else {
      fail('Unexpected entry in $label flutter.$key: $item');
    }
  }
  expect(out.toSet().length, out.length, reason: '$label flutter.$key contains duplicate entries');
  return out;
}

Map<String, List<Map<String, Object?>>> _fontFamilies(YamlMap section, String label) {
  final raw = section['fonts'];
  if (raw == null) return const {};
  expect(raw, isA<YamlList>(), reason: '$label flutter.fonts must be a YAML list');
  final families = <String, List<Map<String, Object?>>>{};
  for (final entry in raw as YamlList) {
    expect(entry, isA<YamlMap>(), reason: 'Font entry in $label must be a map');
    final map = entry as YamlMap;
    final family = map['family'];
    expect(family, isA<String>(), reason: 'Font family name in $label must be a string');
    expect(families.containsKey(family), isFalse, reason: 'Duplicate font family "$family" in $label');
    final descriptors = map['fonts'];
    expect(descriptors, isA<YamlList>(), reason: 'Font "$family" in $label must have a fonts list');
    families[family as String] = [
      for (final d in descriptors as YamlList)
        {
          for (final kv in (d as YamlMap).entries) '${kv.key}': kv.value,
        },
    ];
  }
  return families;
}

Object? _toPlain(Object? value) {
  if (value is YamlMap) {
    return {for (final e in value.entries) '${e.key}': _toPlain(e.value)};
  }
  if (value is YamlList) {
    return [for (final item in value) _toPlain(item)];
  }
  return value;
}

void main() {
  late YamlMap adminDoc, appDoc, adminFlutter, appFlutter;

  setUpAll(() {
    adminDoc = _loadPubspec('pubspec.yaml');
    appDoc = _loadPubspec('../uplink/pubspec.yaml');
    adminFlutter = _flutterSection(adminDoc, 'apps/admin/pubspec.yaml');
    appFlutter = _flutterSection(appDoc, 'pubspec.yaml');
  });

  test('uses-material-design matches the root app', () {
    expect(adminFlutter['uses-material-design'], appFlutter['uses-material-design']);
  });

  test('shaders match the root app (with explicit exceptions) and exist on disk', () {
    final appShaders = _stringList(appFlutter, 'shaders', 'pubspec.yaml');
    final adminShaders = _stringList(adminFlutter, 'shaders', 'apps/admin/pubspec.yaml');

    for (final omitted in excludedAppShaders) {
      expect(appShaders, contains(omitted), reason: 'Stale excludedAppShaders entry: $omitted');
    }
    final expected = [
      for (final s in appShaders)
        if (!excludedAppShaders.contains(s)) s,
      ...extraAdminShaders,
    ];
    expect(adminShaders, unorderedEquals(expected));

    for (final shader in adminShaders) {
      expect(File(shader).existsSync(), isTrue, reason: 'Declared shader missing on disk: $shader');
    }
  });

  test('assets match the root app (with explicit exceptions) and exist on disk', () {
    final appAssets = _stringList(appFlutter, 'assets', 'pubspec.yaml');
    final adminAssets = _stringList(adminFlutter, 'assets', 'apps/admin/pubspec.yaml');

    for (final omitted in excludedAppAssets) {
      expect(appAssets, contains(omitted), reason: 'Stale excludedAppAssets entry: $omitted');
    }
    final expected = [
      for (final a in appAssets)
        if (!excludedAppAssets.contains(a)) a,
      ...extraAdminAssets,
    ];
    expect(adminAssets, unorderedEquals(expected));

    for (final asset in adminAssets) {
      final exists = asset.endsWith('/') ? Directory(asset).existsSync() : File(asset).existsSync();
      expect(exists, isTrue, reason: 'Declared asset missing on disk: $asset');
    }
  });

  // The Orbit scene's pictures (lib/ui/orbit), nearly four megabytes: what a copy for each platform carries of them. Only
  // this says so: Flutter takes the folder's entry beside its files' own without a word and then carries them all
  // everywhere, and a build for a test has every picture whatever its platforms.
  test('each platform\'s copy carries the Orbit scene\'s pictures it draws', () {
    const platforms = ['android', 'ios', 'macos', 'windows', 'linux', 'web'];
    const folder = 'assets/art/orbit/';
    Set<String> named(List<String> pictures) => {for (final picture in pictures) '$folder$picture.webp'};
    final scene = named(['cirrus', 'crystal-lake', 'east', 'havens', 'island', 'peaks']);
    // As a computer's app starts, and an iPhone's paired with a phone; and outside the page, in a Mac's window.
    final splash = named(['launch-cloudbank', 'launch-sky']), outside = named(['debris', 'launch-islands', 'shore']);
    final pictures = [for (final f in Directory(folder).listSync()) if (f.path.endsWith('.webp')) '$folder${f.uri.pathSegments.last}'];
    for (final (name, flutter) in [('Uplink', appFlutter), ('Uplink Admin', adminFlutter)]) {
      final listed = <String>[];
      final carried = <String, Set<String>>{for (final p in platforms) p: {}};
      for (final entry in flutter['assets'] as YamlList) {
        final path = '${entry is YamlMap ? entry['path'] : entry}';
        if (!path.startsWith(folder)) continue;
        listed.add(path);
        for (final p in (entry is YamlMap ? entry['platforms'] as YamlList? : null) ?? platforms) {
          carried['$p']!.addAll(path == folder ? pictures : [path]);
        }
      }
      for (final p in platforms) {
        final bytes = carried[p]!.fold(0, (sum, file) => sum + File(file).lengthSync());
        // ignore: avoid_print
        print('PERF|web6|the Orbit scene\'s pictures in $name for $p|$bytes|bytes');
      }
      expect(listed, unorderedEquals(pictures), reason: '$name lists each picture once, and not their folder');
      for (final p in platforms) {
        final computer = const {'macos', 'windows', 'linux'}.contains(p);
        expect(carried[p], {...scene, if (computer || p == 'ios') ...splash, if (p == 'macos') ...outside}, reason: '$name for $p');
      }
    }
  });

  test('fonts match the root app (with explicit exceptions) and every font file exists on disk', () {
    final appFonts = _fontFamilies(appFlutter, 'pubspec.yaml');
    final adminFonts = _fontFamilies(adminFlutter, 'apps/admin/pubspec.yaml');

    for (final omitted in excludedAppFonts) {
      expect(appFonts.keys, contains(omitted), reason: 'Stale excludedAppFonts entry: $omitted');
    }
    final expectedFamilies = {
      for (final f in appFonts.keys)
        if (!excludedAppFonts.contains(f)) f,
      ...extraAdminFonts,
    };
    expect(adminFonts.keys.toSet(), expectedFamilies);

    for (final entry in adminFonts.entries) {
      if (appFonts.containsKey(entry.key)) {
        expect(entry.value, appFonts[entry.key], reason: 'Font descriptors drifted for family "${entry.key}"');
      }
      for (final descriptor in entry.value) {
        final assetPath = descriptor['asset'];
        expect(assetPath, isA<String>(), reason: 'Font descriptor in "${entry.key}" must specify an asset path');
        expect(File(assetPath as String).existsSync(), isTrue, reason: 'Declared font asset missing on disk: $assetPath');
      }
    }
  });

  test('hooks configuration matches the root app as YAML data', () {
    expect(_toPlain(adminDoc['hooks']), _toPlain(appDoc['hooks']));
  });
}
