import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:lazy_asset_generator/src/generator/standalone_options.dart';
import 'package:path/path.dart' as p;

/// Result of generating downscaled resolution variants.
class VariantGenerationResult {
  final List<String> created;
  final List<String> skipped;

  const VariantGenerationResult(this.created, this.skipped);
}

/// Result of optimizing raster image assets.
class ImageOptimizationResult {
  final int scannedFiles;
  final int optimizedFiles;
  final int bytesBefore;
  final int bytesAfter;
  final List<(String path, int before, int after)> changes;

  const ImageOptimizationResult({
    required this.scannedFiles,
    required this.optimizedFiles,
    required this.bytesBefore,
    required this.bytesAfter,
    required this.changes,
  });

  int get bytesSaved => bytesBefore - bytesAfter;
}

/// Built-in image automation powered by `package:image` (zero extra deps).
class ImageTools {
  static const _supportedExts = {'.png', '.jpg', '.jpeg', '.gif', '.bmp'};

  /// Generates missing `2.0x/` and base (`1.0x`) raster images from `3.0x/`
  /// (or base `1.0x` from `2.0x/`) under the project's configured asset dirs.
  static VariantGenerationResult generateVariants(
    String projectRoot, {
    bool dryRun = false,
    bool overwrite = false,
  }) {
    final options = StandaloneOptions.read(projectRoot);
    final created = <String>[];
    final skipped = <String>[];

    for (final rootDirName in options.assetsDirs) {
      final rootDir = Directory(p.join(projectRoot, rootDirName));
      if (!rootDir.existsSync()) continue;

      final variantDirs = <Directory>[];
      for (final entity in rootDir.listSync(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is Directory) {
          final name = p.basename(entity.path);
          if (name == '3.0x' || name == '2.0x') {
            variantDirs.add(entity);
          }
        }
      }
      // Process 3.0x before 2.0x so 3.0x generates both 2.0x and 1.0x cleanly.
      variantDirs.sort((a, b) {
        final aIs3 = p.basename(a.path) == '3.0x' ? 0 : 1;
        final bIs3 = p.basename(b.path) == '3.0x' ? 0 : 1;
        final cmp = aIs3.compareTo(bIs3);
        return cmp != 0 ? cmp : a.path.compareTo(b.path);
      });

      for (final dir in variantDirs) {
        final scale = p.basename(dir.path) == '3.0x' ? 3.0 : 2.0;
        final baseDir = dir.parent;
        final targets = scale == 3.0
            ? <(double, Directory)>[
                (2.0, Directory(p.join(baseDir.path, '2.0x'))),
                (1.0, baseDir),
              ]
            : <(double, Directory)>[(1.0, baseDir)];

        for (final entity in dir.listSync(followLinks: false)) {
          if (entity is! File) continue;
          final fileName = p.basename(entity.path);
          if (fileName.startsWith('.')) continue;
          final ext = p.extension(fileName).toLowerCase();
          if (!_supportedExts.contains(ext)) continue;

          img.Image? decoded;
          for (final (targetScale, targetDir) in targets) {
            final outFile = File(p.join(targetDir.path, fileName));
            final relOut = p
                .relative(outFile.path, from: projectRoot)
                .replaceAll(r'\', '/');
            if (Link(outFile.path).existsSync() ||
                Link(outFile.parent.path).existsSync()) {
              stderr.writeln(
                '[WARN] Refusing to write variant through symlink: $relOut',
              );
              skipped.add(relOut);
              continue;
            }
            if (outFile.existsSync() && !overwrite) {
              skipped.add(relOut);
              continue;
            }
            if (decoded == null) {
              try {
                decoded = img.decodeImage(entity.readAsBytesSync());
              } catch (error) {
                stderr.writeln(
                  '[WARN] Skipped unreadable source image ${p.relative(entity.path, from: projectRoot)}: $error',
                );
                break;
              }
            }
            if (decoded == null) break;
            final ratio = targetScale / scale;
            final width = math.max(1, (decoded.width * ratio).round());
            final height = math.max(1, (decoded.height * ratio).round());
            if (dryRun) {
              stdout.writeln(
                '[DRY-RUN] Would generate $relOut ($width × $height px)',
              );
              created.add(relOut);
              continue;
            }
            final resized = img.copyResize(
              decoded,
              width: width,
              height: height,
              interpolation: img.Interpolation.cubic,
            );
            final encoded = _encodeForExtension(resized, ext);
            outFile.parent.createSync(recursive: true);
            outFile.writeAsBytesSync(encoded);
            stdout.writeln(
              '[INFO] Generated variant $relOut ($width × $height px)',
            );
            created.add(relOut);
          }
        }
      }
    }
    return VariantGenerationResult(created, skipped);
  }

  /// Re-encodes PNG (level 9 compression) and JPEG assets when output is smaller.
  /// Leaves files untouched unless [replace] is true and [dryRun] is false.
  static ImageOptimizationResult optimizeImages(
    String projectRoot, {
    bool dryRun = true,
    bool replace = false,
    int jpegQuality = 85,
  }) {
    final options = StandaloneOptions.read(projectRoot);
    var scanned = 0;
    var optimized = 0;
    var bytesBefore = 0;
    var bytesAfter = 0;
    final changes = <(String, int, int)>[];

    for (final rootDirName in options.assetsDirs) {
      final rootDir = Directory(p.join(projectRoot, rootDirName));
      if (!rootDir.existsSync()) continue;
      for (final entity in rootDir.listSync(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('.')) continue;
        final ext = p.extension(name).toLowerCase();
        if (ext != '.png' && ext != '.jpg' && ext != '.jpeg') continue;

        final original = entity.readAsBytesSync();
        if (original.isEmpty) continue;
        scanned++;
        bytesBefore += original.length;

        img.Image? decoded;
        try {
          decoded = img.decodeImage(original);
        } catch (error) {
          stderr.writeln(
            '[WARN] Skipped unreadable image ${p.relative(entity.path, from: projectRoot)}: $error',
          );
          bytesAfter += original.length;
          continue;
        }
        if (decoded == null) {
          bytesAfter += original.length;
          continue;
        }
        final candidate = ext == '.png'
            ? img.encodePng(decoded, level: 9)
            : img.encodeJpg(decoded, quality: jpegQuality);
        if (candidate.length >= original.length) {
          bytesAfter += original.length;
          continue;
        }

        optimized++;
        bytesAfter += candidate.length;
        final rel = p
            .relative(entity.path, from: projectRoot)
            .replaceAll(r'\', '/');
        changes.add((rel, original.length, candidate.length));
        if (replace && !dryRun) {
          entity.writeAsBytesSync(candidate);
          stdout.writeln(
            '[INFO] Optimized $rel: ${original.length} B -> ${candidate.length} B',
          );
        } else {
          stdout.writeln(
            '[DRY-RUN] Could optimize $rel: ${original.length} B -> ${candidate.length} B',
          );
        }
      }
    }

    return ImageOptimizationResult(
      scannedFiles: scanned,
      optimizedFiles: optimized,
      bytesBefore: bytesBefore,
      bytesAfter: bytesAfter,
      changes: changes,
    );
  }

  static Uint8List _encodeForExtension(img.Image image, String ext) =>
      switch (ext) {
        '.png' => img.encodePng(image, level: 6),
        '.jpg' || '.jpeg' => img.encodeJpg(image, quality: 90),
        '.gif' => img.encodeGif(image),
        '.bmp' => img.encodeBmp(image),
        _ => img.encodePng(image),
      };
}
