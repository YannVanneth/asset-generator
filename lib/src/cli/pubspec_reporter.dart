import 'dart:io';

import 'package:lazy_asset_generator/src/generator/dart_asset_generator.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';
import 'package:lazy_asset_generator/src/pubspec/pubspec_assets.dart';

/// Checks generated assets against `pubspec.yaml` and reports undeclared
/// asset directories for the CLI and the watcher.
class PubspecReporter {
  final String projectRoot;

  /// Whether to add undeclared directories to `pubspec.yaml` instead of
  /// only warning about them.
  final bool syncPubspec;

  /// Missing directories printed last time, so the watcher only repeats a
  /// warning when the set changes.
  String? _lastWarning;

  PubspecReporter(this.projectRoot, {this.syncPubspec = false});

  /// Every visible asset path the [configs] generate accessors for.
  ///
  /// Configs whose folders cannot be scanned are skipped: generation has
  /// already reported those errors.
  List<String> assetPaths(List<AssetConfig> configs) {
    final paths = <String>{};
    for (final config in configs) {
      try {
        final assets = DartAssetGenerator.collectAssets(
          projectRoot: projectRoot,
          config: config,
        );
        for (final folderPaths in assets.values) {
          paths.addAll(folderPaths);
        }
      } on FormatException {
        continue;
      }
    }
    return paths.toList()..sort();
  }

  /// Checks [configs] and returns the result, or `null` for projects that
  /// are not Flutter projects.
  PubspecAssets? check(List<AssetConfig> configs) =>
      PubspecAssets.check(projectRoot, assetPaths(configs));

  /// Checks [configs] and prints any undeclared directories, or adds them to
  /// `pubspec.yaml` when [syncPubspec] is set.
  ///
  /// A pubspec that cannot be parsed or written is reported and otherwise
  /// ignored, so it never fails generation. Returns the final check result,
  /// if any.
  PubspecAssets? report(
    List<AssetConfig> configs, {
    bool onlyOnChange = false,
  }) {
    PubspecAssets? result;
    try {
      result = check(configs);
      if (syncPubspec && result != null && !result.isComplete) {
        final added = PubspecAssets.addDeclarations(
          result.pubspecPath,
          result.missingDirectories,
        );
        for (final directory in added) {
          stdout.writeln('[INFO] Added $directory to pubspec.yaml');
        }
        result = check(configs);
      }
    } on FormatException catch (error) {
      stderr.writeln('[WARN] Skipped the pubspec.yaml check: ${error.message}');
      return null;
    } on FileSystemException catch (error) {
      stderr.writeln('[WARN] Could not update pubspec.yaml: ${error.message}');
      return null;
    }
    warn(result, onlyOnChange: onlyOnChange);
    return result;
  }

  /// Prints a warning listing undeclared directories in [result].
  ///
  /// With [onlyOnChange], nothing is printed when the same directories were
  /// reported last time.
  void warn(PubspecAssets? result, {bool onlyOnChange = false}) {
    final key = result == null || result.isComplete
        ? ''
        : result.missingDirectories.join('\n');
    if (onlyOnChange && key == _lastWarning) return;
    _lastWarning = key;
    if (key.isEmpty) return;

    stderr.writeln(
      '[WARN] pubspec.yaml is missing asset declarations, '
      'so Flutter cannot load these assets:',
    );
    for (final directory in result!.missingDirectories) {
      stderr.writeln('  - $directory');
    }
    stderr.writeln(
      'Run with --sync-pubspec to add them, '
      'or add them under flutter: assets: in ${result.pubspecPath}.',
    );
  }
}
