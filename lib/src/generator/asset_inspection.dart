import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:lazy_asset_generator/src/generator/resolution_variant.dart';
import 'package:path/path.dart' as p;

/// Metadata for one generation. Never retains image buffers or decoded JSON.
class AssetInspection {
  final int? maxImageSizeKB;
  AssetInspection({this.maxImageSizeKB}) {
    if ((maxImageSizeKB ?? 1) <= 0) {
      throw const FormatException('maxImageSizeKB must be a positive integer.');
    }
  }

  final _entries = <String, _Info>{};
  final warnings = <String>{};
  final documentation = <String, String>{};

  (int, int?, int?)? metadata(String path) {
    final info = _entries[path];
    if (info == null) return null;
    return (info.length, info.dimensions?.$1, info.dimensions?.$2);
  }

  /// Merge a single file inspection before comparing resolution variants.
  void include(AssetInspection file) {
    _entries.addAll(file._entries);
    warnings.addAll(file.warnings);
  }

  static const _formats = {
    '.png': 'PNG',
    '.jpg': 'JPEG',
    '.jpeg': 'JPEG',
    '.gif': 'GIF',
    '.webp': 'WebP',
    '.bmp': 'BMP',
  };

  static bool needsContent(String path) {
    final ext = p.posix.extension(path).toLowerCase();
    return ext == '.json' || _formats.containsKey(ext);
  }

  void inspect(String path, Uint8List bytes) {
    final ext = p.posix.extension(path).toLowerCase();
    final format = _formats[ext];
    final info = _entries[path] = _Info(bytes.length);
    final limit = maxImageSizeKB;
    if (format != null && limit != null && bytes.length > limit * 1024) {
      warnings.add(
        '$path is ${bytes.length} bytes and exceeds the $limit KiB image limit.',
      );
    }
    if (bytes.isEmpty) {
      warnings.add('$path is empty.');
      return;
    }
    if (ext == '.json') {
      try {
        jsonDecode(utf8.decode(bytes));
      } on FormatException catch (error) {
        final source = error.source;
        final offset = error.offset;
        var line = '';
        if (source is String && offset != null) {
          final prefix = source.substring(0, offset);
          final number = '\n'.allMatches(prefix).length + 1;
          final column = offset - prefix.lastIndexOf('\n');
          line = ' at line $number, column $column';
        }
        warnings.add('$path: invalid JSON$line. ${error.message}');
      }
      return;
    }
    if (format == null) return;
    final actual = _signature(bytes);
    if (actual != null && actual != format) {
      warnings.add('$path contains $actual data but has a $format extension.');
      return;
    }
    try {
      final header = image.findDecoderForNamedImage(path)?.startDecode(bytes);
      if (header != null && header.width > 0 && header.height > 0) {
        info.dimensions = (header.width, header.height);
        return;
      }
    } on image.ImageException {
      // Use a consistent diagnostic for invalid and truncated headers.
    }
    warnings.add('$path: invalid or unsupported $format header.');
  }

  static String? _signature(Uint8List bytes) {
    if (bytes.length < 4) return null;
    if (bytes[0] == 0xff && bytes[1] == 0xd8 && bytes[2] == 0xff) return 'JPEG';
    final tag = String.fromCharCodes(bytes, 0, 4);
    if (tag == '\x89PNG') return 'PNG';
    if (tag == 'GIF8') return 'GIF';
    if (tag.startsWith('BM')) return 'BMP';
    if (tag == 'RIFF' &&
        bytes.length >= 12 &&
        String.fromCharCodes(bytes, 8, 12) == 'WEBP') {
      return 'WebP';
    }
    return null;
  }

  /// Group physical paths by Flutter's logical key, including variant-only sets.
  void finish(Iterable<String> paths) {
    final groups = <String, List<String>>{};
    for (final path in paths.toSet().toList()..sort()) {
      final base = foldResolutionVariant(path.split('/')).join('/');
      final variants = groups.putIfAbsent(base, () => []);
      if (path != base) variants.add(path);
    }

    for (final MapEntry(key: base, value: variants) in groups.entries) {
      final entry = _entries[base];
      final dimensions = entry?.dimensions;
      final labels = <String>[];
      for (final path in variants) {
        final label = p.posix.basename(p.posix.dirname(path));
        labels.add(label);
        final scale = double.parse(label.substring(0, label.length - 1));
        final size = _entries[path]?.dimensions;
        if (dimensions == null ||
            size == null ||
            scale <= 0 ||
            !scale.isFinite) {
          continue;
        }
        final width = dimensions.$1 * scale;
        final height = dimensions.$2 * scale;
        if (!width.isFinite || !height.isFinite) continue;
        if ((width - size.$1).abs() > .5 || (height - size.$2).abs() > .5) {
          warnings.add(
            '$path is ${size.$1} × ${size.$2} px. Expected ${width.round()} × ${height.round()} px for $label of $base.',
          );
        }
      }
      // Keep user-controlled filenames inside a single Dartdoc line.
      final safe = base.replaceAll(
        RegExp(r'[\x00-\x1f\x7f\u2028\u2029`{}]'),
        '_',
      );
      documentation[base] = [
        '`$safe`',
        if (dimensions != null) '${dimensions.$1} × ${dimensions.$2} px',
        if (entry != null) '${entry.length} bytes',
        if (labels.isNotEmpty) 'Variants: ${labels.join(', ')}',
      ].join(' · ');
    }
  }
}

class _Info {
  final int length;
  (int, int)? dimensions;
  _Info(this.length);
}
