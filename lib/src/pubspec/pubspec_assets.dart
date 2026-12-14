import 'dart:io';

import 'package:lazy_asset_generator/lazy_asset_generator/lazy_asset_generator.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

/// Compares generated asset paths with the `flutter: assets:` declarations
/// in a project's `pubspec.yaml`.
///
/// Flutter only bundles assets that are declared, either as a directory
/// entry ending in `/` (which covers the files directly inside it and their
/// resolution variants such as `2.0x/`) or as an exact file path.
class PubspecAssets {
  /// Path of the `pubspec.yaml` being checked.
  final String pubspecPath;

  /// Directories, each ending in `/`, that hold undeclared assets. Sorted.
  final List<String> missingDirectories;

  const PubspecAssets._(this.pubspecPath, this.missingDirectories);

  /// Whether every asset is declared.
  bool get isComplete => missingDirectories.isEmpty;

  /// Checks [assetPaths] against the pubspec in [projectRoot].
  ///
  /// Returns `null` when the project has no `pubspec.yaml` or is not a
  /// Flutter project, since only Flutter bundles declared assets. Throws a
  /// [FormatException] when the pubspec cannot be parsed.
  static PubspecAssets? check(String projectRoot, Iterable<String> assetPaths) {
    final file = File(p.join(projectRoot, 'pubspec.yaml'));
    if (!file.existsSync()) return null;

    final Object? document;
    try {
      document = loadYaml(file.readAsStringSync());
    } on YamlException catch (error) {
      throw FormatException('Could not parse ${file.path}: ${error.message}');
    }
    if (document is! YamlMap || !_isFlutterProject(document)) return null;

    final declared = declaredEntries(document);
    final missing = <String>{};
    for (final path in assetPaths) {
      final base = AssetSourceGenerator.baseAssetPath(path);
      final directory = '${p.posix.dirname(base)}/';
      if (!declared.contains(directory) && !declared.contains(base)) {
        missing.add(directory);
      }
    }
    return PubspecAssets._(file.path, missing.toList()..sort());
  }

  /// Appends [directories] to `flutter: assets:` in [pubspecPath], creating
  /// the `flutter` and `assets` keys when they are missing.
  ///
  /// Uses `yaml_edit`, so existing entries, comments and formatting are
  /// kept. Directories already declared are skipped. Returns the
  /// directories that were added.
  static List<String> addDeclarations(
    String pubspecPath,
    Iterable<String> directories,
  ) {
    final file = File(pubspecPath);
    final editor = YamlEditor(file.readAsStringSync());
    final root = editor.parseAt([]);
    if (root is! YamlMap) {
      throw FormatException('$pubspecPath is not a YAML map.');
    }

    final declared = declaredEntries(root);
    final toAdd = [
      for (final directory in directories)
        if (!declared.contains(directory)) directory,
    ];
    if (toAdd.isEmpty) return const [];

    final flutter = root['flutter'];
    if (flutter is! YamlMap) {
      editor.update(['flutter'], {'assets': toAdd});
    } else if (flutter['assets'] is! YamlList) {
      editor.update(['flutter', 'assets'], toAdd);
    } else {
      for (final directory in toAdd) {
        editor.appendToList(['flutter', 'assets'], directory);
      }
    }
    file.writeAsStringSync(editor.toString());
    return toAdd;
  }

  /// The asset entries under `flutter: assets:` in [pubspec].
  ///
  /// Entries may be plain strings or maps with a `path` key, the form
  /// Flutter uses for flavor-specific assets.
  static Set<String> declaredEntries(YamlMap pubspec) {
    final flutter = pubspec['flutter'];
    final assets = flutter is YamlMap ? flutter['assets'] : null;
    if (assets is! YamlList) return {};
    return {
      for (final entry in assets)
        if (entry is String)
          _normalize(entry)
        else if (entry is YamlMap && entry['path'] is String)
          _normalize(entry['path'] as String),
    };
  }

  static String _normalize(String entry) {
    final trimmed = entry.trim().replaceAll(r'\', '/');
    return trimmed.startsWith('./') ? trimmed.substring(2) : trimmed;
  }

  static bool _isFlutterProject(YamlMap pubspec) {
    if (pubspec.containsKey('flutter')) return true;
    final dependencies = pubspec['dependencies'];
    if (dependencies is! YamlMap) return false;
    final flutter = dependencies['flutter'];
    return flutter is YamlMap && flutter['sdk'] == 'flutter';
  }
}
