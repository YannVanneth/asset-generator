import 'dart:io';

import 'package:lazy_asset_generator/src/cli/auditor.dart';
import 'package:lazy_asset_generator/src/cli/image_tools.dart';
import 'package:lazy_asset_generator/src/cli/pubspec_reporter.dart';
import 'package:lazy_asset_generator/src/cli/watcher.dart';
import 'package:lazy_asset_generator/src/cli/workspace.dart';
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
    var verifyMode = false;
    var fatalWarnings = false;
    var dryRun = false;
    var auditMode = false;
    var workspaceMode = false;
    var generateVariants = false;
    var overwrite = false;
    var optimizeImages = false;
    var replaceImages = false;
    String? flavor;
    String? platform;
    var format = 'text';
    var projectRoot = Directory.current.path;

    String? readOptionValue(String flag, int index) {
      if (index + 1 < args.length && args[index + 1].trim().isNotEmpty) {
        return args[index + 1];
      }
      stderr.writeln('[ERROR] Missing value for $flag argument.');
      return null;
    }

    String? readInlineValue(String flag, String raw) {
      final value = raw.substring('$flag='.length);
      if (value.trim().isNotEmpty) return value;
      stderr.writeln('[ERROR] Missing value for $flag argument.');
      return null;
    }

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
      } else if (arg == '--verify') {
        verifyMode = true;
      } else if (arg == '--fatal-warnings') {
        fatalWarnings = true;
      } else if (arg == '--dry-run') {
        dryRun = true;
      } else if (arg == '--audit') {
        auditMode = true;
      } else if (arg == '--workspace') {
        workspaceMode = true;
      } else if (arg == '--generate-variants') {
        generateVariants = true;
      } else if (arg == '--overwrite') {
        overwrite = true;
      } else if (arg == '--optimize') {
        optimizeImages = true;
      } else if (arg == '--replace') {
        replaceImages = true;
      } else if (arg == '--verbose' || arg == '-v') {
        verbose = true;
      } else if (arg.startsWith('--path=')) {
        final value = readInlineValue('--path', arg);
        if (value == null) return 1;
        projectRoot = p.normalize(p.absolute(value));
      } else if (arg == '--path') {
        final value = readOptionValue('--path', i);
        if (value == null) return 1;
        i++;
        projectRoot = p.normalize(p.absolute(value));
      } else if (arg.startsWith('--flavor=')) {
        final value = readInlineValue('--flavor', arg);
        if (value == null) return 1;
        flavor = value;
      } else if (arg == '--flavor') {
        final value = readOptionValue('--flavor', i);
        if (value == null) return 1;
        i++;
        flavor = value;
      } else if (arg.startsWith('--platform=')) {
        final value = readInlineValue('--platform', arg);
        if (value == null) return 1;
        platform = value;
      } else if (arg == '--platform') {
        final value = readOptionValue('--platform', i);
        if (value == null) return 1;
        i++;
        platform = value;
      } else if (arg.startsWith('--format=')) {
        final value = readInlineValue('--format', arg);
        if (value == null) return 1;
        format = value;
      } else if (arg == '--format') {
        final value = readOptionValue('--format', i);
        if (value == null) return 1;
        i++;
        format = value;
      } else if (arg == '--help' || arg == '-h') {
        _printHelp();
        return 0;
      } else {
        stderr.writeln('[ERROR] Unrecognized argument: $arg');
        _printHelp();
        return 1;
      }
    }

    if (format != 'text' && format != 'github' && format != 'json') {
      stderr.writeln(
        "[ERROR] Invalid --format '$format'. Use 'text', 'github', or 'json'.",
      );
      return 1;
    }

    if (checkPubspec && (syncPubspec || watchMode)) {
      stderr.writeln(
        '[ERROR] --check cannot be combined with --sync-pubspec or --watch.',
      );
      return 1;
    }
    if (verifyMode &&
        (syncPubspec || watchMode || generateVariants || optimizeImages)) {
      stderr.writeln(
        '[ERROR] --verify cannot be combined with --watch, --sync-pubspec, --generate-variants, or --optimize.',
      );
      return 1;
    }
    if (auditMode && watchMode) {
      stderr.writeln('[ERROR] --audit cannot be combined with --watch.');
      return 1;
    }

    if (workspaceMode) {
      return _runWorkspace(
        workspaceRoot: projectRoot,
        watchMode: watchMode,
        forceDart: forceDart,
        verbose: verbose,
        syncPubspec: syncPubspec,
        checkPubspec: checkPubspec,
        verifyMode: verifyMode,
        fatalWarnings: fatalWarnings,
        dryRun: dryRun,
        auditMode: auditMode,
        generateVariants: generateVariants,
        overwrite: overwrite,
        optimizeImages: optimizeImages,
        replaceImages: replaceImages,
        flavor: flavor,
        platform: platform,
        format: format,
      );
    }

    return _runProject(
      projectRoot: projectRoot,
      watchMode: watchMode,
      forceDart: forceDart,
      verbose: verbose,
      syncPubspec: syncPubspec,
      checkPubspec: checkPubspec,
      verifyMode: verifyMode,
      fatalWarnings: fatalWarnings,
      dryRun: dryRun,
      auditMode: auditMode,
      generateVariants: generateVariants,
      overwrite: overwrite,
      optimizeImages: optimizeImages,
      replaceImages: replaceImages,
      flavor: flavor,
      platform: platform,
      format: format,
    );
  }

  Future<int> _runWorkspace({
    required String workspaceRoot,
    required bool watchMode,
    required bool forceDart,
    required bool verbose,
    required bool syncPubspec,
    required bool checkPubspec,
    required bool verifyMode,
    required bool fatalWarnings,
    required bool dryRun,
    required bool auditMode,
    required bool generateVariants,
    required bool overwrite,
    required bool optimizeImages,
    required bool replaceImages,
    required String? flavor,
    required String? platform,
    required String format,
  }) async {
    final List<String> packages;
    try {
      packages = WorkspaceResolver.resolvePackages(workspaceRoot);
    } on FormatException catch (error) {
      stderr.writeln('[ERROR] ${error.message}');
      return 1;
    }
    if (packages.isEmpty) {
      stdout.writeln(
        '[INFO] No workspace packages found under $workspaceRoot.',
      );
      return 0;
    }

    var exitCode = 0;
    final watchers = <AssetWatcher>[];
    for (final pkg in packages) {
      if (!Directory(p.join(pkg, 'lib')).existsSync()) continue;
      final rel = p.relative(pkg, from: workspaceRoot);
      stdout.writeln('[WORKSPACE] $rel');
      final code = await _runProject(
        projectRoot: pkg,
        watchMode: false,
        forceDart: forceDart,
        verbose: verbose,
        syncPubspec: syncPubspec,
        checkPubspec: checkPubspec,
        verifyMode: verifyMode,
        fatalWarnings: fatalWarnings,
        dryRun: dryRun,
        auditMode: auditMode,
        generateVariants: generateVariants,
        overwrite: overwrite,
        optimizeImages: optimizeImages,
        replaceImages: replaceImages,
        flavor: flavor,
        platform: platform,
        format: format,
      );
      if (code != 0) exitCode = 1;
      if (watchMode) {
        watchers.add(
          AssetWatcher(
            projectRoot: pkg,
            nativeEngine: _nativeEngine,
            forceDart: forceDart,
            verbose: verbose,
            pubspecReporter: PubspecReporter(
              pkg,
              syncPubspec: syncPubspec,
              dryRun: dryRun,
              flavor: flavor,
              platform: platform,
              format: format,
            ),
          ),
        );
      }
    }

    if (watchMode && watchers.isNotEmpty) {
      await Future.wait(watchers.map((w) => w.start()));
    }
    return exitCode;
  }

  Future<int> _runProject({
    required String projectRoot,
    required bool watchMode,
    required bool forceDart,
    required bool verbose,
    required bool syncPubspec,
    required bool checkPubspec,
    required bool verifyMode,
    required bool fatalWarnings,
    required bool dryRun,
    required bool auditMode,
    required bool generateVariants,
    required bool overwrite,
    required bool optimizeImages,
    required bool replaceImages,
    required String? flavor,
    required String? platform,
    required String format,
  }) async {
    final libDir = Directory(p.join(projectRoot, 'lib'));
    if (!libDir.existsSync()) {
      stderr.writeln('[ERROR] Directory "lib/" not found in $projectRoot.');
      return 1;
    }

    if (generateVariants) {
      try {
        final result = ImageTools.generateVariants(
          projectRoot,
          dryRun: dryRun,
          overwrite: overwrite,
        );
        stdout.writeln(
          '[INFO] Variants: ${result.created.length} ${dryRun ? 'planned' : 'generated'}, ${result.skipped.length} skipped.',
        );
        if (dryRun && !optimizeImages) return 0;
      } on FormatException catch (error) {
        stderr.writeln('[ERROR] ${error.message}');
        return 1;
      }
    }

    if (optimizeImages) {
      try {
        final result = ImageTools.optimizeImages(
          projectRoot,
          dryRun: dryRun,
          replace: replaceImages,
        );
        stdout.writeln(
          '[INFO] Optimization scanned ${result.scannedFiles} file(s); ${result.optimizedFiles} improvable (${result.bytesSaved} bytes saved).',
        );
        if (dryRun || !replaceImages) return 0;
      } on FormatException catch (error) {
        stderr.writeln('[ERROR] ${error.message}');
        return 1;
      }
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

    if (auditMode) {
      try {
        final report = AssetAuditor.audit(projectRoot, configs);
        AssetAuditor.printReport(report, format: format);
        if (fatalWarnings && report.hasIssues) return 1;
        return 0;
      } on FormatException catch (error) {
        stderr.writeln('[ERROR] ${error.message}');
        return 1;
      }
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

    // Perform generation or read-only verification
    final batch = AssetBatch();
    final success = _generateAll(
      projectRoot,
      configs,
      forceDart: forceDart,
      verify: verifyMode,
      batch: batch,
    );
    if (!success && !watchMode) {
      return 1;
    }

    final pubspecReporter = PubspecReporter(
      projectRoot,
      syncPubspec: verifyMode ? false : syncPubspec,
      dryRun: dryRun,
      flavor: flavor,
      platform: platform,
      format: format,
    );
    final pubspec = pubspecReporter.report(batch);

    if (verifyMode) {
      var failed = false;
      if (batch.staleOutputs.isNotEmpty) {
        failed = true;
        stderr.writeln(
          '[ERROR] Generated asset files are missing or out of date:',
        );
        for (final path in batch.staleOutputs) {
          stderr.writeln('  - $path');
        }
        stderr.writeln(
          'Run `dart run lazy_asset_generator` to regenerate them.',
        );
      }
      if (pubspec != null && !pubspec.isComplete) {
        failed = true;
      }
      if (fatalWarnings && _hasWarnings(batch, pubspec)) {
        failed = true;
      }
      if (failed) return 1;
      stdout.writeln(
        '[INFO] All generated assets and pubspec declarations are up to date.',
      );
      return 0;
    }

    if (checkPubspec && pubspec != null && !pubspec.isComplete) {
      return 1;
    }
    if (fatalWarnings && _hasWarnings(batch, pubspec)) {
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

  bool _hasWarnings(AssetBatch batch, dynamic pubspec) =>
      batch.warnings.isNotEmpty ||
      (pubspec != null && (pubspec.warnings as List).isNotEmpty);

  bool _generateAll(
    String projectRoot,
    List<AssetConfig> configs, {
    required bool forceDart,
    required bool verify,
    required AssetBatch batch,
  }) {
    var allSucceeded = true;
    for (final config in configs) {
      final sw = Stopwatch()..start();
      try {
        _nativeEngine.generate(
          projectRoot: projectRoot,
          config: config,
          writeToFile: !verify,
          verify: verify,
          batch: batch,
          forceDart: forceDart,
        );
        sw.stop();
        if (!verify) {
          stdout.writeln(
            '[INFO] Generated ${config.outputFilePath} (${sw.elapsedMilliseconds}ms)',
          );
        }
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
  -w, --watch              Start continuous file watcher daemon
      --sync-pubspec       Add undeclared asset/shader entries to pubspec.yaml
      --dry-run            Preview changes for --sync-pubspec, --generate-variants,
                           or --optimize without writing to disk
      --check              Exit with code 1 if pubspec.yaml is missing asset
                           or shader declarations (for CI)
      --verify             Read-only CI check: fail if generated files are
                           missing/stale or pubspec declarations are missing
      --fatal-warnings     Exit with code 1 on any inspection, pubspec, or audit warning
      --audit              Inspect assets for duplicates, unused files, and sizes
      --workspace          Run across all Dart Pub Workspace packages
      --flavor <name>      Check pubspec declarations for a specific Flutter flavor
      --platform <name>    Check pubspec declarations for a specific Flutter platform
      --format <mode>      Output format: text (default), github, or json (--audit)
      --generate-variants  Downscale 3.0x/ (or 2.0x/) raster images to lower scales
      --overwrite          Overwrite existing variants with --generate-variants
      --optimize           Analyze/compress PNG and JPEG assets (dry-run unless --replace)
      --replace            Write smaller optimized images in place with --optimize
      --force-dart         Force pure Dart engine (bypass Rust FFI)
  -v, --verbose            Enable detailed logs
      --path <path>        Target project root (defaults to current directory)
  -h, --help               Show this help message
''');
  }
}
