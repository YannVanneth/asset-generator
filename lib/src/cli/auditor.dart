import 'dart:convert';
import 'dart:io';

import 'package:lazy_asset_generator/extension/extensions.dart';
import 'package:lazy_asset_generator/src/generator/dart_asset_generator.dart';
import 'package:lazy_asset_generator/src/generator/resolution_variant.dart';
import 'package:lazy_asset_generator/src/generator/sha256.dart';
import 'package:lazy_asset_generator/src/generator/standalone_options.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';
import 'package:path/path.dart' as p;

/// Result of auditing a project's assets for duplicates, unused files, and size.
class AuditReport {
  final int totalFiles;
  final int totalBytes;
  final Map<String, int> bytesByFolder;
  final List<(String path, int bytes)> largestFiles;
  final List<List<String>> duplicates;
  final int duplicateWastedBytes;
  final List<String> unusedAssets;
  final List<String> uncertainAssets;

  const AuditReport({
    required this.totalFiles,
    required this.totalBytes,
    required this.bytesByFolder,
    required this.largestFiles,
    required this.duplicates,
    required this.duplicateWastedBytes,
    required this.unusedAssets,
    required this.uncertainAssets,
  });

  bool get hasIssues => duplicates.isNotEmpty || unusedAssets.isNotEmpty;

  Map<String, Object?> toJson() => {
    'totalFiles': totalFiles,
    'totalBytes': totalBytes,
    'bytesByFolder': bytesByFolder,
    'largestFiles': [
      for (final (path, bytes) in largestFiles) {'path': path, 'bytes': bytes},
    ],
    'duplicates': duplicates,
    'duplicateWastedBytes': duplicateWastedBytes,
    'unusedAssets': unusedAssets,
    'uncertainAssets': uncertainAssets,
  };
}

/// Read-only asset auditor: detects byte-identical duplicates, potentially
/// unused assets in `lib/`, and folder-level bundle size breakdowns.
class AssetAuditor {
  static AuditReport audit(String projectRoot, List<AssetConfig> configs) {
    final physicalPaths = <String>{};
    final ignoredDartFiles = <String>{};
    StandaloneOptions? standalone;

    for (final config in configs) {
      standalone ??= config.standalone;
      ignoredDartFiles.add(config.outputFilePath.replaceAll(r'\', '/'));
      if (config.standalone != null) {
        ignoredDartFiles.add(config.standalone!.galleryOutputPath);
      }
      final collected = DartAssetGenerator.collectAssets(
        projectRoot: projectRoot,
        config: config,
      );
      for (final files in collected.values) {
        physicalPaths.addAll(files);
      }
    }

    final sortedPhysical = physicalPaths.toList()..sort();
    final sizeByPath = <String, int>{};
    final bySize = <int, List<String>>{};
    final bytesByFolder = <String, int>{};
    var totalBytes = 0;

    for (final path in sortedPhysical) {
      final file = File(p.join(projectRoot, path));
      if (!file.existsSync()) continue;
      final size = file.lengthSync();
      sizeByPath[path] = size;
      totalBytes += size;
      if (size > 0) {
        bySize.putIfAbsent(size, () => []).add(path);
      }
      final folder = '${p.posix.dirname(path)}/';
      bytesByFolder[folder] = (bytesByFolder[folder] ?? 0) + size;
    }

    // 1. Byte-identical duplicates (only hash files that share the same size).
    final duplicates = <List<String>>[];
    var wastedBytes = 0;
    for (final entry in bySize.entries) {
      if (entry.value.length < 2) continue;
      final byHash = <String, List<String>>{};
      for (final path in entry.value) {
        final hash = sha256Hex(
          File(p.join(projectRoot, path)).readAsBytesSync(),
        );
        byHash.putIfAbsent(hash, () => []).add(path);
      }
      for (final group in byHash.values) {
        if (group.length > 1) {
          group.sort();
          duplicates.add(group);
          wastedBytes += entry.key * (group.length - 1);
        }
      }
    }
    duplicates.sort((a, b) => a.first.compareTo(b.first));

    // 2. Scan non-generated Dart files in lib/ for asset usage.
    final sourceCode = _readLibrarySources(projectRoot, ignoredDartFiles);
    final hasDynamicLookup = RegExp(
      r'\.(find|search|startsWith|byExtension|random|values|forName|animate)\b',
    ).hasMatch(sourceCode);

    // Group physical files by logical base path (so 2.0x/ variants follow base).
    final logicalAssets = <String>{
      for (final path in sortedPhysical)
        foldResolutionVariant(path.split('/')).join('/'),
    }.toList()..sort();

    final aliasByRelative = standalone?.aliases ?? const <String, String>{};
    final unused = <String>[];
    final uncertain = <String>[];

    for (final logical in logicalAssets) {
      if (_isReferenced(
        logical,
        sourceCode,
        standalone: standalone,
        aliases: aliasByRelative,
      )) {
        continue;
      }
      if (hasDynamicLookup) {
        uncertain.add(logical);
      } else {
        unused.add(logical);
      }
    }

    final largest = sizeByPath.entries.map((e) => (e.key, e.value)).toList()
      ..sort((a, b) {
        final cmp = b.$2.compareTo(a.$2);
        return cmp != 0 ? cmp : a.$1.compareTo(b.$1);
      });

    final sortedFolders = bytesByFolder.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    return AuditReport(
      totalFiles: sizeByPath.length,
      totalBytes: totalBytes,
      bytesByFolder: {for (final e in sortedFolders) e.key: e.value},
      largestFiles: largest.take(10).toList(),
      duplicates: duplicates,
      duplicateWastedBytes: wastedBytes,
      unusedAssets: unused,
      uncertainAssets: uncertain,
    );
  }

  static String _readLibrarySources(
    String projectRoot,
    Set<String> ignoredRelative,
  ) {
    final libDir = Directory(p.join(projectRoot, 'lib'));
    if (!libDir.existsSync()) return '';
    final buffer = StringBuffer();
    for (final entity in libDir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.endsWith('.g.dart')) continue;
      final rel = p
          .relative(entity.path, from: projectRoot)
          .replaceAll(r'\', '/');
      if (ignoredRelative.contains(rel)) continue;
      final String content;
      try {
        content = entity.readAsStringSync();
      } on FileSystemException catch (error) {
        stderr.writeln('[WARN] Skipped unreadable Dart file $rel: $error');
        continue;
      }
      if (content.startsWith(StandaloneOptions.marker)) continue;
      buffer.writeln(content);
    }
    return buffer.toString();
  }

  static bool _isReferenced(
    String logicalPath,
    String sourceCode, {
    required StandaloneOptions? standalone,
    required Map<String, String> aliases,
  }) {
    if (sourceCode.contains(logicalPath)) return true;
    final prefix = standalone?.prefix ?? '';
    if (prefix.isNotEmpty && sourceCode.contains('$prefix$logicalPath')) {
      return true;
    }

    final parts = logicalPath.split('/');
    final fileName = parts.last;
    final rel = parts.length > 1 ? parts.sublist(1).join('/') : logicalPath;
    final alias = aliases[rel] ?? aliases[logicalPath];
    final sanitized = alias ?? fileName.sanitizeIdentifier;
    final standaloneId = sanitized.startsWith('_')
        ? 'asset$sanitized'
        : sanitized;

    // Check getter access (e.g., `.logo`, `.imagesLogo`, `AssetPaths.imagesLogo`)
    final candidates = <String>{
      '.$sanitized',
      '.$standaloneId',
      '${standaloneId}Asset',
    };
    if (parts.length >= 2) {
      final folderParts = parts.sublist(1, parts.length - 1);
      final flat = folderParts.fold<String>('', (acc, folder) {
        final id = '$folder.dir'.sanitizeIdentifier;
        final clean = id.startsWith('_') ? 'asset$id' : id;
        return acc.isEmpty ? clean : '$acc${clean.capitalize}';
      });
      final constKey = flat.isEmpty
          ? standaloneId
          : '$flat${standaloneId.capitalize}';
      candidates.add('AssetPaths.$constKey');
      candidates.add('AssetHashes.$constKey');
    }

    for (final token in candidates) {
      final escaped = RegExp.escape(token);
      if (RegExp('$escaped(?![a-zA-Z0-9_])').hasMatch(sourceCode)) {
        return true;
      }
    }
    return false;
  }

  static void printReport(AuditReport report, {String format = 'text'}) {
    if (format == 'json') {
      stdout.writeln(
        const JsonEncoder.withIndent('  ').convert(report.toJson()),
      );
      return;
    }

    stdout.writeln(
      '[AUDIT] ${report.totalFiles} files (${_formatBytes(report.totalBytes)})',
    );
    if (report.bytesByFolder.isNotEmpty) {
      stdout.writeln('  Folder sizes:');
      for (final entry in report.bytesByFolder.entries) {
        stdout.writeln('    ${entry.key}: ${_formatBytes(entry.value)}');
      }
    }
    if (report.duplicates.isNotEmpty) {
      final header =
          'Found ${report.duplicates.length} duplicate asset group(s) (${_formatBytes(report.duplicateWastedBytes)} redundant):';
      if (format == 'github') {
        stdout.writeln('::warning ::$header');
      } else {
        stderr.writeln('[WARN] $header');
      }
      for (final group in report.duplicates) {
        stderr.writeln('  - ${group.join(' == ')}');
      }
    }
    if (report.unusedAssets.isNotEmpty) {
      final header =
          'Found ${report.unusedAssets.length} potentially unused asset(s):';
      if (format == 'github') {
        stdout.writeln('::warning ::$header');
      } else {
        stderr.writeln('[WARN] $header');
      }
      for (final path in report.unusedAssets) {
        stderr.writeln('  - $path');
      }
    }
    if (report.uncertainAssets.isNotEmpty) {
      stdout.writeln(
        '[INFO] ${report.uncertainAssets.length} asset(s) marked uncertain because dynamic lookup is used in lib/.',
      );
    }
  }

  static String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KiB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MiB';
  }
}
