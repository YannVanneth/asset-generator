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

  /// Preview pubspec edits without modifying disk.
  final bool dryRun;

  /// Optional Flutter build flavor filter.
  final String? flavor;

  /// Optional Flutter target platform filter.
  final String? platform;

  /// Output format: `text` (default) or `github`.
  final String format;

  /// Missing directories printed last time, so the watcher only repeats a
  /// warning when the set changes.
  String? _lastWarning;

  PubspecReporter(
    this.projectRoot, {
    this.syncPubspec = false,
    this.dryRun = false,
    this.flavor,
    this.platform,
    this.format = 'text',
  });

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
      PubspecAssets? check() => PubspecAssets.check(
        projectRoot,
        paths,
        excluded: excluded,
        flavor: flavor,
        platform: platform,
      );
      result = check();
      if (syncPubspec && result != null) {
        if (result.syncEntries.isNotEmpty) {
          if (dryRun) {
            for (final entry in result.syncEntries) {
              stdout.writeln('[DRY-RUN] Would add $entry to pubspec.yaml');
            }
          } else {
            final added = PubspecAssets.addDeclarations(
              result.pubspecPath,
              result.syncEntries,
            );
            for (final entry in added) {
              stdout.writeln('[INFO] Added $entry to pubspec.yaml');
            }
          }
        }
        if (result.missingShaders.isNotEmpty) {
          if (dryRun) {
            for (final shader in result.missingShaders) {
              stdout.writeln(
                '[DRY-RUN] Would add shader $shader to pubspec.yaml',
              );
            }
          } else {
            final addedShaders = PubspecAssets.addShaderDeclarations(
              result.pubspecPath,
              result.missingShaders,
            );
            for (final shader in addedShaders) {
              stdout.writeln('[INFO] Added shader $shader to pubspec.yaml');
            }
          }
        }
        if (!dryRun &&
            (result.syncEntries.isNotEmpty ||
                result.missingShaders.isNotEmpty)) {
          result = check();
        }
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
    final key = [
      ...?result?.missingDirectories,
      ...?result?.missingShaders,
      ...warnings,
    ].join('\n');
    if (onlyOnChange && key == _lastWarning) return;
    _lastWarning = key;
    for (final warning in warnings) {
      _emitWarning(warning);
    }
    if (result == null) return;
    if (result.missingShaders.isNotEmpty) {
      stderr.writeln(
        '[WARN] pubspec.yaml is missing shader declarations under flutter: shaders::',
      );
      for (final shader in result.missingShaders) {
        stderr.writeln('  - $shader');
      }
    }
    if (result.missingDirectories.isEmpty) return;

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

  void _emitWarning(String message) {
    if (format == 'github') {
      stdout.writeln('::warning ::$message');
    } else {
      stderr.writeln('[WARN] $message');
    }
  }
}
