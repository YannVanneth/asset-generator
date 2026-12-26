import 'dart:io';

import 'package:lazy_asset_generator/src/generator/resolution_variant.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';
import 'package:yaml_edit/yaml_edit.dart';

/// Parsed entry from `flutter: assets:` in `pubspec.yaml`.
class PubspecAssetEntry {
  final String path;
  final Set<String> flavors;
  final Set<String> platforms;

  const PubspecAssetEntry(
    this.path, {
    this.flavors = const {},
    this.platforms = const {},
  });

  bool matchesTarget({String? flavor, String? platform}) {
    if (flavor != null && flavors.isNotEmpty && !flavors.contains(flavor)) {
      return false;
    }
    if (platform != null &&
        platforms.isNotEmpty &&
        !platforms.contains(platform)) {
      return false;
    }
    return true;
  }
}

/// Compares generated asset paths with the `flutter: assets:` and
/// `flutter: shaders:` declarations in a project's `pubspec.yaml`.
class PubspecAssets {
  /// Path of the `pubspec.yaml` being checked.
  final String pubspecPath;

  /// Directories (ending in `/`) or exact file entries that are undeclared. Sorted.
  final List<String> missingDirectories;

  /// Entries to add when syncing (uses exact base file paths for directories
  /// that also contain excluded files, so Flutter doesn't bundle excluded drafts).
  final List<String> syncEntries;

  /// Asset paths declared in `pubspec.yaml` but excluded by the active
  /// `--flavor` or `--platform` filter.
  final List<String> unavailableForTarget;

  /// Shader files (`.frag`) not declared under `flutter: shaders:`.
  final List<String> missingShaders;

  final List<String> warnings;

  const PubspecAssets._(
    this.pubspecPath,
    this.missingDirectories,
    this.syncEntries,
    this.unavailableForTarget,
    this.missingShaders,
    this.warnings,
  );

  /// Whether every asset and shader is declared for the active target.
  bool get isComplete =>
      missingDirectories.isEmpty &&
      unavailableForTarget.isEmpty &&
      missingShaders.isEmpty;

  /// Checks [assetPaths] against the pubspec in [projectRoot].
  ///
  /// Returns `null` when the project has no `pubspec.yaml` or is not a
  /// Flutter project, since only Flutter bundles declared assets. Throws a
  /// [FormatException] when the pubspec cannot be parsed.
  static PubspecAssets? check(
    String projectRoot,
    Iterable<String> assetPaths, {
    Iterable<String> excluded = const [],
    String? flavor,
    String? platform,
    bool checkBrokenEntries = true,
  }) {
    final file = File(p.join(projectRoot, 'pubspec.yaml'));
    if (!file.existsSync()) return null;

    return checkSource(
      file.path,
      file.readAsStringSync(),
      assetPaths,
      excluded: excluded,
      flavor: flavor,
      platform: platform,
      projectRoot: checkBrokenEntries ? projectRoot : null,
    );
  }

  /// Validate a tracked build input without reading or modifying the disk.
  static PubspecAssets? checkSource(
    String path,
    String source,
    Iterable<String> assetPaths, {
    Iterable<String> excluded = const [],
    String? flavor,
    String? platform,
    String? projectRoot,
  }) {
    final Object? document;
    try {
      document = loadYaml(source);
    } on YamlException catch (error) {
      throw FormatException('Could not parse $path: ${error.message}');
    }
    if (document is! YamlMap || !_isFlutterProject(document)) return null;

    final entries = declaredAssetEntries(document);
    final declared = {for (final e in entries) e.path};
    final activeDeclared = {
      for (final e in entries)
        if (e.matchesTarget(flavor: flavor, platform: platform)) e.path,
    };

    final declaredShaders = _declaredShaders(document);
    final missing = <String>{};
    final missingByDir = <String, Set<String>>{};
    final unavailable = <String>{};
    final missingShaders = <String>{};
    final issues = <String>{};
    final byCase = {for (final entry in declared) entry.toLowerCase(): entry};

    for (final asset in assetPaths) {
      if (asset.toLowerCase().endsWith('.frag')) {
        if (!declaredShaders.contains(asset)) {
          missingShaders.add(asset);
        }
        continue;
      }
      final base = foldResolutionVariant(asset.split('/')).join('/');
      final dirName = p.posix.dirname(base);
      final directory = dirName == '.' ? '' : '$dirName/';
      if ((directory.isNotEmpty && activeDeclared.contains(directory)) ||
          activeDeclared.contains(base)) {
        continue;
      }
      if ((directory.isNotEmpty && declared.contains(directory)) ||
          declared.contains(base)) {
        unavailable.add(base);
        issues.add(
          "Asset '$base' is restricted by flavor/platform constraints in pubspec.yaml and unavailable for target ${_targetLabel(flavor, platform)}.",
        );
        continue;
      }
      final entryToReport = directory.isNotEmpty ? directory : base;
      missing.add(entryToReport);
      missingByDir.putIfAbsent(entryToReport, () => {}).add(base);

      final target = byCase.containsKey(base.toLowerCase())
          ? base
          : entryToReport;
      final spelling = byCase[target.toLowerCase()];
      if (spelling != null) {
        issues.add(
          "pubspec.yaml case mismatch: '$spelling' should be '$target'.",
        );
      }
    }

    final excludedDirs = <String>{};
    for (final asset in excluded) {
      final base = foldResolutionVariant(asset.split('/')).join('/');
      final baseDir = '${p.posix.dirname(base)}/';
      final assetDir = '${p.posix.dirname(asset)}/';
      excludedDirs
        ..add(baseDir)
        ..add(assetDir);
      if (declared.contains(asset) ||
          declared.contains(base) ||
          declared.contains(baseDir) ||
          declared.contains(assetDir)) {
        issues.add(
          "Excluded '$asset' is covered by pubspec.yaml. Flutter may still bundle it.",
        );
      }
    }

    // Smart sync: for missing directories that also contain excluded files,
    // emit exact base file entries instead of the whole directory.
    final syncEntries = <String>{};
    for (final entry in missing) {
      if (entry.endsWith('/') && excludedDirs.contains(entry)) {
        syncEntries.addAll(missingByDir[entry] ?? const []);
      } else {
        syncEntries.add(entry);
      }
    }

    // Check broken local pubspec asset & font entries on disk when available.
    if (projectRoot != null) {
      _checkBrokenEntries(projectRoot, declared, issues);
      _checkBrokenFonts(projectRoot, document, issues);
    }

    return PubspecAssets._(
      path,
      missing.toList()..sort(),
      syncEntries.toList()..sort(),
      unavailable.toList()..sort(),
      missingShaders.toList()..sort(),
      issues.toList()..sort(),
    );
  }

  static String _targetLabel(String? flavor, String? platform) => [
    if (flavor != null) 'flavor=$flavor',
    if (platform != null) 'platform=$platform',
  ].join(', ');

  static void _checkBrokenEntries(
    String projectRoot,
    Set<String> declared,
    Set<String> issues,
  ) {
    for (final entry in declared) {
      if (entry.startsWith('packages/')) continue;
      if (entry.startsWith('/') ||
          RegExp(r'^[a-zA-Z]:').hasMatch(entry) ||
          entry.split('/').any((s) => s == '..')) {
        issues.add(
          "Broken pubspec.yaml asset entry: '$entry' must be a relative path inside the project.",
        );
        continue;
      }
      final isDir = entry.endsWith('/');
      final clean = isDir ? entry.substring(0, entry.length - 1) : entry;
      if (clean.isEmpty) continue;
      final fullPath = p.join(projectRoot, clean);
      if (isDir) {
        if (Directory(fullPath).existsSync()) continue;
        final suggestion = _suggestCaseMatch(projectRoot, clean, isDir: true);
        if (suggestion != null) {
          issues.add(
            "pubspec.yaml case mismatch: '$entry' should be '$suggestion/'.",
          );
        } else {
          issues.add(
            "Broken pubspec.yaml asset entry: directory '$entry' does not exist.",
          );
        }
      } else {
        if (File(fullPath).existsSync() ||
            _hasResolutionVariantOnDisk(projectRoot, clean)) {
          continue;
        }
        final suggestion = _suggestCaseMatch(projectRoot, clean, isDir: false);
        if (suggestion != null) {
          issues.add(
            "pubspec.yaml case mismatch: '$entry' should be '$suggestion'.",
          );
        } else {
          issues.add(
            "Broken pubspec.yaml asset entry: file '$entry' does not exist.",
          );
        }
      }
    }
  }

  static void _checkBrokenFonts(
    String projectRoot,
    YamlMap pubspec,
    Set<String> issues,
  ) {
    final flutter = pubspec['flutter'];
    if (flutter is! YamlMap) return;
    final fonts = flutter['fonts'];
    if (fonts is! YamlList) return;
    for (final group in fonts) {
      if (group is! YamlMap) continue;
      final items = group['fonts'];
      if (items is! YamlList) continue;
      for (final item in items) {
        if (item is! YamlMap || item['asset'] is! String) continue;
        final asset = _normalize(item['asset'] as String);
        if (asset.startsWith('packages/')) continue;
        final file = File(p.join(projectRoot, asset));
        if (!file.existsSync()) {
          issues.add(
            "Broken pubspec.yaml font entry: file '$asset' does not exist.",
          );
          continue;
        }
        final bytes = file.readAsBytesSync();
        if (bytes.length < 4 || !_isValidFontHeader(bytes)) {
          issues.add("$asset: invalid or unsupported font header.");
        }
      }
    }
  }

  static bool _isValidFontHeader(List<int> bytes) {
    final b0 = bytes[0], b1 = bytes[1], b2 = bytes[2], b3 = bytes[3];
    // TTF (00 01 00 00), 'true', OTF ('OTTO'), TTC ('ttcf'), WOFF/WOFF2
    final tag = String.fromCharCodes(bytes.sublist(0, 4));
    return (b0 == 0x00 && b1 == 0x01 && b2 == 0x00 && b3 == 0x00) ||
        tag == 'OTTO' ||
        tag == 'true' ||
        tag == 'ttcf' ||
        tag == 'wOFF' ||
        tag == 'wOF2';
  }

  static bool _hasResolutionVariantOnDisk(String projectRoot, String relative) {
    final dirPath = p.posix.dirname(relative);
    final fileName = p.posix.basename(relative);
    final parent = Directory(
      dirPath == '.' ? projectRoot : p.join(projectRoot, dirPath),
    );
    if (!parent.existsSync()) return false;
    for (final entity in parent.listSync(followLinks: false)) {
      if (entity is Directory &&
          isResolutionVariantFolder(p.basename(entity.path)) &&
          File(p.join(entity.path, fileName)).existsSync()) {
        return true;
      }
    }
    return false;
  }

  static String? _suggestCaseMatch(
    String projectRoot,
    String relative, {
    required bool isDir,
  }) {
    final segments = relative.split('/');
    var current = projectRoot;
    final resolved = <String>[];
    for (var i = 0; i < segments.length; i++) {
      final target = segments[i];
      final dir = Directory(current);
      if (!dir.existsSync()) return null;
      final isLast = i == segments.length - 1;
      final matches = <String>[];
      for (final entity in dir.listSync(followLinks: false)) {
        final name = p.basename(entity.path);
        if (name.toLowerCase() != target.toLowerCase()) continue;
        if (!isLast && entity is! Directory) continue;
        if (isLast && isDir && entity is! Directory) continue;
        if (isLast && !isDir && entity is! File) continue;
        matches.add(name);
      }
      if (matches.length != 1) return null;
      resolved.add(matches.single);
      current = p.join(current, matches.single);
    }
    final candidate = resolved.join('/');
    return candidate == relative ? null : candidate;
  }

  /// Appends [directories] to `flutter: assets:` in [pubspecPath], creating
  /// the `flutter` and `assets` keys when they are missing.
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

  /// Appends [shaders] to `flutter: shaders:` in [pubspecPath].
  static List<String> addShaderDeclarations(
    String pubspecPath,
    Iterable<String> shaders,
  ) {
    final file = File(pubspecPath);
    final editor = YamlEditor(file.readAsStringSync());
    final root = editor.parseAt([]);
    if (root is! YamlMap) {
      throw FormatException('$pubspecPath is not a YAML map.');
    }

    final declared = _declaredShaders(root);
    final toAdd = [
      for (final shader in shaders)
        if (!declared.contains(shader)) shader,
    ];
    if (toAdd.isEmpty) return const [];

    final flutter = root['flutter'];
    if (flutter is! YamlMap) {
      editor.update(['flutter'], {'shaders': toAdd});
    } else if (flutter['shaders'] is! YamlList) {
      editor.update(['flutter', 'shaders'], toAdd);
    } else {
      for (final shader in toAdd) {
        editor.appendToList(['flutter', 'shaders'], shader);
      }
    }
    file.writeAsStringSync(editor.toString());
    return toAdd;
  }

  /// Detailed asset entries under `flutter: assets:` in [pubspec].
  static List<PubspecAssetEntry> declaredAssetEntries(YamlMap pubspec) {
    final flutter = pubspec['flutter'];
    final assets = flutter is YamlMap ? flutter['assets'] : null;
    if (assets is! YamlList) return const [];
    final list = <PubspecAssetEntry>[];
    for (final entry in assets) {
      if (entry is String) {
        list.add(PubspecAssetEntry(_normalize(entry)));
      } else if (entry is YamlMap && entry['path'] is String) {
        final flavors = entry['flavors'] is YamlList
            ? (entry['flavors'] as YamlList).whereType<String>().toSet()
            : const <String>{};
        final platforms = entry['platforms'] is YamlList
            ? (entry['platforms'] as YamlList).whereType<String>().toSet()
            : const <String>{};
        list.add(
          PubspecAssetEntry(
            _normalize(entry['path'] as String),
            flavors: flavors,
            platforms: platforms,
          ),
        );
      }
    }
    return list;
  }

  /// The asset entries under `flutter: assets:` in [pubspec].
  static Set<String> declaredEntries(YamlMap pubspec) => {
    for (final entry in declaredAssetEntries(pubspec)) entry.path,
  };

  static Set<String> _declaredShaders(YamlMap pubspec) {
    final flutter = pubspec['flutter'];
    final shaders = flutter is YamlMap ? flutter['shaders'] : null;
    if (shaders is! YamlList) return {};
    return {
      for (final entry in shaders)
        if (entry is String) _normalize(entry),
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
