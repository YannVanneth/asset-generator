import 'dart:io';

import 'package:lazy_asset_generator/src/cli/pubspec_reporter.dart';
import 'package:lazy_asset_generator/src/cli/watcher.dart';
import 'package:lazy_asset_generator/src/ffi/native_bindings.dart';
import 'package:lazy_asset_generator/src/generator/dart_asset_generator.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';
import 'package:path/path.dart' as p;

/// Main CLI runner for `lazy_asset_generator`.
class CliRunner {
  final NativeAssetEngine _nativeEngine = NativeAssetEngine();

  /// Runs the CLI with [args]. Returns exit code (0 for success).
  Future<int> run(List<String> args) async {
    var watchMode = false;
    var forceDart = false;
    var verbose = false;
    var syncPubspec = false;
    var checkPubspec = false;
    var projectRoot = Directory.current.path;

    for (var i = 0; i < args.length; i++) {
      final arg = args[i];
      if (arg == '--watch' || arg == '-w') {
        watchMode = true;
      } else if (arg == '--force-dart') {
        forceDart = true;
      } else if (arg == '--sync-pubspec') {
        syncPubspec = true;
      } else if (arg == '--check') {
        checkPubspec = true;
      } else if (arg == '--verbose' || arg == '-v') {
        verbose = true;
      } else if (arg.startsWith('--path=')) {
        projectRoot = p.normalize(p.absolute(arg.substring('--path='.length)));
      } else if (arg == '--path') {
        if (i + 1 < args.length) {
          projectRoot = p.normalize(p.absolute(args[++i]));
        } else {
          stderr.writeln('[ERROR] Missing value for --path argument.');
          return 1;
        }
      } else if (arg == '--help' || arg == '-h') {
        _printHelp();
        return 0;
      } else {
        stderr.writeln('[ERROR] Unrecognized argument: $arg');
        _printHelp();
        return 1;
      }
    }

    if (checkPubspec && (syncPubspec || watchMode)) {
      stderr.writeln(
        '[ERROR] --check cannot be combined with --sync-pubspec or --watch.',
      );
      return 1;
    }

    final libDir = Directory(p.join(projectRoot, 'lib'));
    if (!libDir.existsSync()) {
      stderr.writeln('[ERROR] Directory "lib/" not found in $projectRoot.');
      return 1;
    }

    final List<AssetConfig> configs;
    try {
      configs = AnnotationParser.project(projectRoot);
    } on FormatException catch (error) {
      stderr.writeln('[ERROR] ${error.message}');
      return 1;
    }
    if (configs.isEmpty && !watchMode) {
      stdout.writeln('[INFO] No annotated manager or assets/ directory found.');
      return 0;
    }

    if (verbose) {
      final engineName =
          configs.any((c) => c.standalone == null) &&
              !forceDart &&
              _nativeEngine.isAvailable
          ? 'Rust Native FFI'
          : 'Pure Dart';
      stdout.writeln('[INFO] Using $engineName engine for $projectRoot');
    }

    // Perform initial generation
    final batch = AssetBatch();
    final success = _generateAll(
      projectRoot,
      configs,
      forceDart: forceDart,
      batch: batch,
    );
    if (!success && !watchMode) {
      return 1;
    }

    final pubspecReporter = PubspecReporter(
      projectRoot,
      syncPubspec: syncPubspec,
    );
    final pubspec = pubspecReporter.report(batch);
    if (checkPubspec && pubspec != null && !pubspec.isComplete) {
      return 1;
    }

    if (watchMode) {
      final watcher = AssetWatcher(
        projectRoot: projectRoot,
        nativeEngine: _nativeEngine,
        forceDart: forceDart,
        verbose: verbose,
        pubspecReporter: pubspecReporter,
      );
      await watcher.start();
    }

    return 0;
  }

  bool _generateAll(
    String projectRoot,
    List<AssetConfig> configs, {
    required bool forceDart,
    required AssetBatch batch,
  }) {
    var allSucceeded = true;
    for (final config in configs) {
      final sw = Stopwatch()..start();
      try {
        _nativeEngine.generate(
          projectRoot: projectRoot,
          config: config,
          batch: batch,
          forceDart: forceDart,
        );
        sw.stop();
        stdout.writeln(
          '[INFO] Generated ${config.outputFilePath} (${sw.elapsedMilliseconds}ms)',
        );
      } catch (e) {
        allSucceeded = false;
        stderr.writeln(
          '[ERROR] Failed to generate ${config.outputFilePath}: $e',
        );
      }
    }
    return allSucceeded;
  }

  void _printHelp() {
    stdout.writeln('''
Lazy Asset Generator CLI

Usage: dart run lazy_asset_generator [options]

Generates lib/gen/assets.dart from assets/ when no @GenerateAssets manager
is present. Annotated projects keep their existing .g.dart output.

Options:
  -w, --watch          Start continuous file watcher daemon
      --sync-pubspec   Add undeclared asset folders to pubspec.yaml
      --check          Exit with code 1 if pubspec.yaml is missing asset
                       folders (for CI; cannot be used with --watch)
      --force-dart     Force pure Dart engine (bypass Rust FFI)
  -v, --verbose        Enable detailed logs
      --path <path>    Target project root (defaults to current directory)
  -h, --help           Show this help message
''');
  }
}
