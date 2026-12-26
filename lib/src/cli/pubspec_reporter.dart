import 'dart:io';

import 'package:lazy_asset_generator/src/generator/dart_asset_generator.dart';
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

  /// Check the same paths used for generation, without rescanning the tree.
  ///
  /// A pubspec that cannot be parsed or written is reported and otherwise
  /// ignored, so it never fails generation. Returns the final check result,
  /// if any.
  PubspecAssets? report(AssetBatch batch, {bool onlyOnChange = false}) {
    PubspecAssets? result;
    try {
      final paths = batch.paths;
      final excluded = batch.excluded.difference(paths);
      PubspecAssets? check() =>
          PubspecAssets.check(projectRoot, paths, excluded: excluded);
      result = check();
      if (syncPubspec && result != null && !result.isComplete) {
        final added = PubspecAssets.addDeclarations(
          result.pubspecPath,
          result.missingDirectories,
        );
        for (final directory in added) {
          stdout.writeln('[INFO] Added $directory to pubspec.yaml');
        }
        result = check();
      }
    } on FormatException catch (error) {
      stderr.writeln('[WARN] Skipped the pubspec.yaml check: ${error.message}');
    } on FileSystemException catch (error) {
      stderr.writeln('[WARN] Could not update pubspec.yaml: ${error.message}');
    }
    warn(result, batch.warnings, onlyOnChange: onlyOnChange);
    return result;
  }

  /// Prints a warning listing undeclared directories in [result].
  ///
  /// With [onlyOnChange], nothing is printed when the same directories were
  /// reported last time.
  void warn(
    PubspecAssets? result,
    Set<String> diagnostics, {
    bool onlyOnChange = false,
  }) {
    final warnings = {...diagnostics, ...?result?.warnings}.toList()..sort();
    final key = [...?result?.missingDirectories, ...warnings].join('\n');
    if (onlyOnChange && key == _lastWarning) return;
    _lastWarning = key;
    for (final warning in warnings) {
      stderr.writeln('[WARN] $warning');
    }
    if (result == null || result.isComplete) return;

    stderr.writeln(
      '[WARN] pubspec.yaml is missing asset declarations, '
      'so Flutter cannot load these assets:',
    );
    for (final directory in result.missingDirectories) {
      stderr.writeln('  - $directory');
    }
    stderr.writeln(
      'Run with --sync-pubspec to add them, '
      'or add them under flutter: assets: in ${result.pubspecPath}.',
    );
  }
}
