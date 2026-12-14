import 'dart:io';

import 'package:lazy_asset_generator/lazy_asset_generator/lazy_asset_generator.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';
import 'package:path/path.dart' as p;

/// Pure Dart asset generator using [AssetSourceGenerator].
class DartAssetGenerator {
  /// Returns [config] with its folders filled in from disk when the
  /// annotation configured none, matching the `build_runner` discovery rules.
  ///
  /// Without [AssetConfig.recursive], a folder is discovered only when it
  /// holds a visible file directly. With it, a visible file at any depth
  /// counts. Throws a [FormatException] when nothing is found.
  static AssetConfig resolveFolders({
    required String projectRoot,
    required AssetConfig config,
  }) {
    if (config.folders.isNotEmpty) return config;

    final folders = <String>[];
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
        );
        if (files.isNotEmpty) folders.add(name);
      }
    }
    folders.sort();

    if (folders.isEmpty) {
      throw FormatException(
        "No asset folders were found for '${config.className}'. "
        'Configure folder/folders or add files under assets/.',
      );
    }
    return config.withFolders(folders);
  }

  /// Scans the folders of [config] on disk and returns their visible asset
  /// paths, keyed by normalized folder.
  ///
  /// Folders are discovered first when [config] configures none. Throws a
  /// [FormatException] for invalid or empty folders.
  static Map<String, List<String>> collectAssets({
    required String projectRoot,
    required AssetConfig config,
  }) {
    final resolved = resolveFolders(projectRoot: projectRoot, config: config);
    final assetsByFolder = <String, List<String>>{};

    for (final folder in resolved.folders) {
      final normalizedFolder = AssetSourceGenerator.normalizeFolder(folder);
      final dir = Directory(p.join(projectRoot, 'assets', normalizedFolder));
      final assets = dir.existsSync()
          ? _visibleFiles(projectRoot, dir, recursive: resolved.recursive)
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
  }) {
    final assetsByFolder = collectAssets(
      projectRoot: projectRoot,
      config: config,
    );

    final code = AssetSourceGenerator.generate(
      inputFileName: config.inputFileName,
      contextClassName: config.className,
      folders: assetsByFolder.keys,
      assetsByFolder: assetsByFolder,
      recursive: config.recursive,
    );

    if (writeToFile) {
      final outputFile = File(p.join(projectRoot, config.outputFilePath));
      outputFile.parent.createSync(recursive: true);
      outputFile.writeAsStringSync(code);
    }

    return code;
  }

  /// Visible files under [dir] as project-relative POSIX paths, sorted.
  static List<String> _visibleFiles(
    String projectRoot,
    Directory dir, {
    required bool recursive,
  }) {
    final assets = <String>[];
    for (final entity in dir.listSync(recursive: recursive)) {
      if (entity is! File) continue;
      final relative = p
          .relative(entity.path, from: projectRoot)
          .replaceAll(r'\', '/');
      if (AssetSourceGenerator.isVisibleAsset(relative)) assets.add(relative);
    }
    return assets..sort();
  }
}
