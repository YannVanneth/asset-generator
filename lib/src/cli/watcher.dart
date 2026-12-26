import 'dart:async';
import 'dart:io';

import 'package:lazy_asset_generator/src/cli/pubspec_reporter.dart';
import 'package:lazy_asset_generator/src/ffi/native_bindings.dart';
import 'package:lazy_asset_generator/src/generator/dart_asset_generator.dart';
import 'package:lazy_asset_generator/src/generator/standalone_options.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';
import 'package:path/path.dart' as p;

/// Continuous filesystem watcher for assets and annotations.
class AssetWatcher {
  final String projectRoot;
  final NativeAssetEngine nativeEngine;
  final bool forceDart;
  final bool verbose;

  /// Reports undeclared asset folders after each regeneration, if set.
  final PubspecReporter? pubspecReporter;

  final _changed = <String>{};
  final _watched = <String>{};
  final _results = <AssetConfig, AssetBatch>{};
  List<AssetConfig>? _configs;
  List<String> _assetRoots = const ['assets'];
  Set<String> _ignoredOutputs = const {
    StandaloneOptions.defaultOutput,
    StandaloneOptions.defaultGalleryOutput,
  };
  Timer? _debounceTimer;
  final Completer<void> _doneCompleter = Completer<void>();
  final List<StreamSubscription> _subscriptions = [];

  AssetWatcher({
    required this.projectRoot,
    required this.nativeEngine,
    this.forceDart = false,
    this.verbose = false,
    this.pubspecReporter,
  });

  void _refreshWatchMetadata() {
    try {
      final options = StandaloneOptions.read(projectRoot);
      _assetRoots = options.assetsDirs;
      _ignoredOutputs = {
        options.outputPath,
        options.galleryOutputPath,
        if (options.manifestPath != null) options.manifestPath!,
      };
    } catch (_) {
      _assetRoots = const ['assets'];
      _ignoredOutputs = const {
        StandaloneOptions.defaultOutput,
        StandaloneOptions.defaultGalleryOutput,
      };
    }
  }

  /// Starts watching configured asset roots and `lib/`.
  Future<void> start() async {
    _refreshWatchMetadata();
    final rootLabel = _assetRoots.map((d) => '$d/').join(', ');
    stdout.writeln(
      '[WATCH] Watching $rootLabel and lib/ for changes... (Press Ctrl+C to stop)',
    );

    _subscriptions.add(
      Directory(projectRoot).watch().listen((event) {
        final name = p.basename(event.path);
        final target = event is FileSystemMoveEvent ? event.destination : null;
        final topRoots = {
          'pubspec.yaml',
          for (final dir in _assetRoots) dir.split('/').first,
        };
        if (topRoots.contains(name) ||
            (target != null && topRoots.contains(p.basename(target)))) {
          _onFileSystemEvent(event);
        }
      }),
    );

    var foundAny = false;
    for (final dirName in _assetRoots) {
      final assetsDir = Directory(p.join(projectRoot, dirName));
      if (assetsDir.existsSync()) {
        foundAny = true;
        _watchRecursively(assetsDir);
      }
    }
    if (!foundAny) {
      stdout.writeln(
        '[WATCH WARNING] $rootLabel directory not found in $projectRoot.',
      );
    }

    final libDir = Directory(p.join(projectRoot, 'lib'));
    if (libDir.existsSync()) {
      _watchRecursively(libDir);
    }

    // Handle process signals for graceful exit
    _subscriptions.add(ProcessSignal.sigint.watch().listen((_) => stop()));
    if (!Platform.isWindows) {
      _subscriptions.add(ProcessSignal.sigterm.watch().listen((_) => stop()));
    }

    await _doneCompleter.future;
  }

  void _watchRecursively(Directory dir) {
    if (!_watched.add(dir.path)) return;
    _subscriptions.add(
      dir.watch().listen(
        _onFileSystemEvent,
        onError: (Object error) {
          stderr.writeln('[WATCH ERROR] $error');
          _watched.remove(dir.path);
        },
        onDone: () => _watched.remove(dir.path),
      ),
    );
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        if (entity is Directory) {
          final name = p.basename(entity.path);
          if (!name.startsWith('.')) {
            _watchRecursively(entity);
          }
        }
      }
    } catch (_) {}
  }

  void _onFileSystemEvent(FileSystemEvent event) {
    if (event is FileSystemMoveEvent && event.destination != null) {
      _queue(event.destination!, true);
    }
    _queue(event.path, event.type == FileSystemEvent.create);
  }

  bool _isUnderAssetRoot(String relative) =>
      _assetRoots.any((dir) => relative == dir || relative.startsWith('$dir/'));

  void _queue(String path, bool created) {
    final eventPath = p.normalize(path);
    final relative = p
        .relative(eventPath, from: projectRoot)
        .replaceAll(r'\', '/');
    if (relative.split('/').any((segment) => segment.startsWith('.'))) return;
    if (created &&
        FileSystemEntity.typeSync(eventPath, followLinks: false) ==
            FileSystemEntityType.directory) {
      _watchRecursively(Directory(eventPath));
    }
    if (_ignoredOutputs.contains(relative)) {
      return;
    }
    if (relative.startsWith('lib/') &&
        (!relative.endsWith('.dart') || relative.endsWith('.g.dart'))) {
      return;
    }
    _changed.add(relative);

    // Debounce to batch multiple rapid operations (e.g. multi-file drops)
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 250), () {
      _regenerate(eventPath);
    });
  }

  void _regenerate(String triggerPath) {
    final relPath = p.relative(triggerPath, from: projectRoot);
    final sw = Stopwatch()..start();
    final changed = Set<String>.of(_changed);
    _changed.clear();

    try {
      if (changed.any((path) => !_isUnderAssetRoot(path))) {
        _configs = null;
        _results.clear();
        _refreshWatchMetadata();
        for (final dirName in _assetRoots) {
          final dir = Directory(p.join(projectRoot, dirName));
          if (dir.existsSync()) _watchRecursively(dir);
        }
      }
      final configs = _configs ??= AnnotationParser.project(projectRoot);
      final batch = AssetBatch();
      for (final config in configs) {
        final previous = _results[config];
        final cache = previous?.cache ?? AssetScanCache();
        cache.invalidate(changed);
        final relevant =
            config.folders.isEmpty ||
            config.folders.any((folder) {
              final root = p.posix.normalize(
                "assets/${folder.replaceAll(r'\', '/')}",
              );
              return changed.any(
                (path) =>
                    path == root ||
                    path.startsWith('$root/') ||
                    root.startsWith('$path/'),
              );
            });
        if (previous == null || relevant) {
          final next = AssetBatch(cache: cache);
          nativeEngine.generate(
            projectRoot: projectRoot,
            config: config,
            batch: next,
            forceDart: forceDart,
          );
          _results[config] = next;
        }
        final result = _results[config]!;
        batch.paths.addAll(result.paths);
        batch.excluded.addAll(result.excluded);
        batch.warnings.addAll(result.warnings);
      }
      sw.stop();
      stdout.writeln(
        '[WATCH] $relPath changed -> Regenerated in ${sw.elapsedMilliseconds}ms',
      );
      pubspecReporter?.report(batch, onlyOnChange: true);
    } catch (e) {
      _configs = null;
      _results.clear();
      stderr.writeln(
        '[WATCH ERROR] Failed to regenerate on $relPath change: $e',
      );
    }
  }

  /// Stops the watcher.
  void stop() {
    if (_doneCompleter.isCompleted) return;
    _debounceTimer?.cancel();
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _subscriptions.clear();
    stdout.writeln('\n[WATCH] Stopped.');
    _doneCompleter.complete();
  }
}
