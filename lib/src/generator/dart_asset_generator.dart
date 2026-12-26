import 'dart:convert';
import 'dart:io';

import 'package:lazy_asset_generator/lazy_asset_generator/lazy_asset_generator.dart';
import 'package:lazy_asset_generator/src/generator/asset_exclusions.dart';
import 'package:lazy_asset_generator/src/generator/asset_inspection.dart';
import 'package:lazy_asset_generator/src/generator/standalone_generator.dart';
import 'package:lazy_asset_generator/src/generator/standalone_options.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';
import 'package:path/path.dart' as p;

/// Shared by all managers in a single CLI pass.
class AssetBatch {
  final AssetScanCache? cache;
  AssetBatch({this.cache});

  final paths = <String>{};
  final excluded = <String>{};
  final warnings = <String>{};
}

/// One cache per watched manager. Paths are project-relative POSIX keys.
class AssetScanCache {
  final _folders = <String, List<String>>{};
  final _metadata = <String, AssetInspection>{};

  void invalidate(Set<String> changed) {
    _folders.removeWhere(
      (folder, _) => changed.any(
        (path) =>
            folder == path ||
            path.startsWith('$folder/') ||
            folder.startsWith('$path/'),
      ),
    );
    _metadata.removeWhere(
      (file, _) =>
          changed.contains(file) ||
          changed.any((path) => file.startsWith('$path/')),
    );
  }
}

typedef AssetRenderer =
    String Function(
      AssetConfig config,
      Map<String, List<String>> assets,
      Map<String, String> documentation,
    );

/// Pure Dart asset generator using [AssetSourceGenerator].
class DartAssetGenerator {
  static Map<String, List<String>> _discover(
    String projectRoot,
    AssetConfig config,
    AssetExclusions exclusions,
    AssetScanCache? cache,
  ) {
    final folders = <String, List<String>>{};
    final assetsDir = Directory(p.join(projectRoot, 'assets'));
    if (assetsDir.existsSync()) {
      for (final entity in assetsDir.listSync(followLinks: false)) {
        if (entity is! Directory) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        final files = _visibleFiles(
          projectRoot,
          entity,
          recursive: config.recursive,
          cache: cache,
          exclusions: exclusions,
        );
        if (files.isNotEmpty) folders[name] = files;
      }
    }

    if (folders.isEmpty && config.standalone == null) {
      throw FormatException(
        "No asset folders were found for '${config.className}'. "
        'Configure folder/folders or add files under assets/.',
      );
    }
    return {
      for (final name in folders.keys.toList()..sort())
        AssetSourceGenerator.normalizeFolder(name): folders[name]!,
    };
  }

  /// Scans the folders of [config] on disk and returns their visible asset
  /// paths, keyed by normalized folder.
  ///
  /// Folders are discovered first when [config] configures none. Throws a
  /// [FormatException] for invalid or empty folders.
  static Map<String, List<String>> collectAssets({
    required String projectRoot,
    required AssetConfig config,
    Set<String>? excluded,
    AssetScanCache? cache,
  }) {
    final exclusions = AssetExclusions(config.exclude, recordMatches: excluded);
    if (config.folders.isEmpty) {
      return _discover(projectRoot, config, exclusions, cache);
    }
    final assetsByFolder = <String, List<String>>{};

    for (final folder in config.folders) {
      final normalizedFolder = AssetSourceGenerator.normalizeFolder(folder);
      final dir = Directory(p.join(projectRoot, 'assets', normalizedFolder));
      final assets = dir.existsSync()
          ? _visibleFiles(
              projectRoot,
              dir,
              recursive: config.recursive,
              cache: cache,
              exclusions: exclusions,
            )
          : <String>[];
      if (assets.isEmpty) {
        throw FormatException(
          "No visible assets were found in 'assets/$normalizedFolder/'.",
        );
      }
      assetsByFolder[normalizedFolder] = assets;
    }
    return assetsByFolder;
  }

  /// Scans assets on disk and generates the `.g.dart` file for [config].
  static String generate({
    required String projectRoot,
    required AssetConfig config,
    bool writeToFile = true,
    AssetBatch? batch,
    AssetRenderer? render,
  }) {
    final assets = collectAssets(
      projectRoot: projectRoot,
      config: config,
      excluded: batch?.excluded,
      cache: batch?.cache,
    );
    final paths = assets.values.expand((files) => files).toSet();
    final standalone = config.standalone;
    final inspection = AssetInspection(maxImageSizeKB: config.maxImageSizeKB);
    for (final path in paths.where(AssetInspection.needsContent)) {
      if (standalone?.metadata == false &&
          config.maxImageSizeKB == null &&
          !path.toLowerCase().endsWith('.json')) {
        continue;
      }
      final cache = batch?.cache;
      if (cache == null) {
        inspection.inspect(
          path,
          File(p.join(projectRoot, path)).readAsBytesSync(),
        );
      } else {
        inspection.include(
          cache._metadata.putIfAbsent(
            path,
            () => AssetInspection(
              maxImageSizeKB: config.maxImageSizeKB,
            )..inspect(path, File(p.join(projectRoot, path)).readAsBytesSync()),
          ),
        );
      }
    }
    inspection.finish(paths);
    final library = standalone == null ? null : StandaloneGenerator(standalone);
    final code = library != null
        ? library.generate(inspection)
        : (render ?? renderDart)(config, assets, inspection.documentation);
    if (writeToFile) {
      if (standalone != null) {
        StandaloneOptions.checkOutput(projectRoot, StandaloneOptions.output);
        if (standalone.gallery) {
          StandaloneOptions.checkOutput(
            projectRoot,
            StandaloneOptions.galleryOutput,
          );
          _writeIfChanged(
            File(p.join(projectRoot, StandaloneOptions.galleryOutput)),
            library!.gallery(inspection.documentation),
          );
        }
      }
      _writeIfChanged(File(p.join(projectRoot, config.outputFilePath)), code);
    }
    batch?.paths.addAll(paths);
    batch?.warnings.addAll(inspection.warnings);
    return code;
  }

  static String renderDart(
    AssetConfig config,
    Map<String, List<String>> assets,
    Map<String, String> documentation,
  ) => AssetSourceGenerator.generate(
    inputFileName: config.inputFileName,
    contextClassName: config.className,
    folders: assets.keys,
    assetsByFolder: assets,
    recursive: config.recursive,
    documentation: documentation,
  );

  static void _writeIfChanged(File output, String code) {
    final bytes = utf8.encode(code);
    if (output.existsSync() && output.lengthSync() == bytes.length) {
      final previous = output.readAsBytesSync();
      if (previous.length == bytes.length) {
        var index = 0;
        while (index < bytes.length && previous[index] == bytes[index]) {
          index++;
        }
        if (index == bytes.length) return;
      }
    }
    output.parent.createSync(recursive: true);
    output.writeAsBytesSync(bytes);
  }

  /// Visible files under [dir] as project-relative POSIX paths, sorted.
  static List<String> _visibleFiles(
    String projectRoot,
    Directory dir, {
    required bool recursive,
    required AssetExclusions exclusions,
    required AssetScanCache? cache,
  }) {
    String relative(String path) =>
        p.relative(path, from: projectRoot).replaceAll(r'\', '/');
    List<String> scan() {
      final assets = <String>[];
      for (final entity in dir.listSync(
        recursive: recursive,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final path = relative(entity.path);
        if (AssetSourceGenerator.isVisibleAsset(path)) assets.add(path);
      }
      return assets..sort();
    }

    final paths =
        cache?._folders.putIfAbsent(relative(dir.path), scan) ?? scan();
    return paths.where((path) => !exclusions.matches(path)).toList();
  }
}
