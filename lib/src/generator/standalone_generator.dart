import 'dart:convert';

import 'package:lazy_asset_generator/extension/extensions.dart';
import 'package:lazy_asset_generator/src/generator/asset_inspection.dart';
import 'package:lazy_asset_generator/src/generator/optional_templates.dart';
import 'package:lazy_asset_generator/src/generator/standalone_options.dart';
import 'package:lazy_asset_generator/src/generator/standalone_templates.dart';
import 'package:path/path.dart' as p;

part 'optional_helpers.dart';

String _literal(String text) => jsonEncode(text).replaceAll(r'$', r'\$');

const _reserved = {
  'values',
  'names',
  'find',
  'fromPath',
  'exists',
  'random',
  'byExtension',
  'count',
  'isEmpty',
  'search',
  'startsWith',
  'preload',
  'animate',
  'forName',
  'hashCode',
  'runtimeType',
  'toString',
  'noSuchMethod',
  'load',
};

String _identifier(String input, {bool folder = false}) {
  final result = (folder ? '$input.dir' : input).sanitizeIdentifier;
  final name = result.startsWith('_') ? 'asset$result' : result;
  return _reserved.contains(name) ? '${name}Asset' : name;
}

void _claim(Map<String, String> used, String name, String origin) {
  final previous = used[name];
  if (previous != null && previous != origin) {
    throw FormatException(
      "Generated name '$name' conflicts between '$previous' and '$origin'. Rename one or configure aliases.",
    );
  }
  used[name] = origin;
}

void _validate(String name) {
  if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*$').hasMatch(name) ||
      SanitizeIdentifier.isDartKeyword(name) ||
      _reserved.contains(name)) {
    throw FormatException("Invalid or reserved identifier '$name'.");
  }
}

class _Group {
  final String name;
  final String prefix;
  final String type;
  final children = <String, _Group>{};
  final members = <String, String>{};
  final files = <String, String>{};
  final paths = <String>[];

  _Group(this.name, this.prefix, this.type);
}

/// Generates a self-contained library. The same source works with the CLI
/// installed as a dev dependency and with no generator dependency at runtime.
class StandaloneGenerator {
  final StandaloneOptions options;
  final _constants = <String, String>{};
  final _types = <String, String>{};
  final _groups = <String, _Group>{};
  final _topLevel = <String, String>{
    for (final type in [
      'AssetPaths',
      'AssetGroup',
      'AssetRaster',
      'AssetSvg',
      'AssetLoader',
      'AssetGraphic',
      'String',
      'List',
      'Map',
      'Set',
      'Object',
      'Future',
      'Uri',
      'RegExp',
      'ArgumentError',
      'AssetPreloading',
      'AssetGallery',
      'AssetMetadata',
      'int',
      'double',
      'bool',
      'dynamic',
      'Never',
      'Null',
      'BigInt',
      'AssetBrand',
      'AssetAnimation',
      'AssetVariants',
      'BrandSelection',
      'Duration',
      'Enum',
      'Function',
      'Type',
    ])
      type: 'reserved type',
  };

  StandaloneGenerator(this.options);

  String _kind(String path) {
    if (!options.flutter) return 'String';
    final ext = p.posix.extension(path).toLowerCase();
    if (ext == '.svg' && options.svg) return 'AssetSvg';
    return const {
          '.png',
          '.jpeg',
          '.jpg',
          '.gif',
          '.webp',
          '.bmp',
          '.wbmp',
        }.contains(ext)
        ? 'AssetRaster'
        : 'String';
  }

  String generate(AssetInspection inspection) {
    final docs = inspection.documentation;
    final root = options.className;
    _validate(root);
    if (!RegExp(r'^[A-Z]').hasMatch(root)) {
      throw const FormatException(
        'class_name must start with an uppercase letter.',
      );
    }
    _claim(_topLevel, root, 'manager');
    final constants = <String, String>{};
    final aliases = Map.of(options.aliases);
    final roots = <String, String>{};
    for (final path in docs.keys.toList()..sort()) {
      final relative = path.substring('assets/'.length);
      final parts = relative.split('/');
      if (parts.length < 2) {
        throw FormatException(
          'Place $path inside a named folder under assets/.',
        );
      }
      String prefix = 'assets/';
      String flat = '';
      _Group? parent;
      for (final folder in parts.take(parts.length - 1)) {
        prefix += '$folder/';
        final name = _identifier(folder, folder: true);
        flat += flat.isEmpty ? name : name.capitalize;
        final type = '$root${flat.capitalize}';
        _claim(_topLevel, type, prefix);
        _claim(parent?.members ?? roots, name, prefix);
        final group = _groups.putIfAbsent(
          prefix,
          () => _Group(name, prefix, type),
        );
        if (parent != null) parent.children[name] = group;
        group.paths.add(path);
        parent = group;
      }
      final alias = aliases.remove(relative);
      if (alias != null && !RegExp(r'^[a-z]').hasMatch(alias)) {
        throw FormatException(
          'Asset alias "$alias" must begin with a lowercase letter.',
        );
      }
      final name = alias ?? _identifier(parts.last);
      _validate(name);
      _claim(parent!.members, name, path);
      parent.files[name] = path;
      final key = '$flat${name.capitalize}';
      _claim(constants, key, path);
      _constants[path] = 'AssetPaths.$key';
      _types[path] = _kind(path);
    }
    if (aliases.isNotEmpty) {
      throw FormatException(
        'Unknown asset alias targets: ${aliases.keys.join(', ')}.',
      );
    }
    final raster = _types.containsValue('AssetRaster');
    final svg = _types.containsValue('AssetSvg');
    final out = StringBuffer()
      ..writeln(StandaloneOptions.marker)
      ..writeln("import 'dart:math' as _math;");
    if (options.flutter) {
      out
        ..writeln("import 'dart:convert' as _convert;")
        ..writeln("import 'dart:typed_data' as _typed;")
        ..writeln("import 'package:flutter/services.dart' as _services;");
      if (raster || svg) {
        out.writeln("import 'package:flutter/material.dart' as _ui;");
      }
      if (options.variants && (raster || svg)) {
        out.writeln("import 'package:flutter/foundation.dart' as _foundation;");
      }
      if (svg) {
        out.writeln("import 'package:flutter_svg/flutter_svg.dart' as _svg;");
      }
    }
    out.writeln('\nabstract final class $root {');
    if (options.flutter) out.writeln('  static const load = AssetLoader();');
    for (final prefix in roots.values) {
      final group = _groups[prefix]!;
      out.writeln('  static const ${group.name} = ${group.type}();');
    }
    out.writeln('}\n\nabstract final class AssetPaths {');
    constants.forEach((key, path) {
      out.writeln('  static const $key = ${_literal(options.prefix + path)};');
    });
    out.writeln('}');
    out.writeln(groupSource);
    if (options.flutter) out.writeln(loaderSource);
    if (raster || svg) {
      out.writeln(imageBaseSource);
      if (options.metadata) {
        out.writeln('const _metadata = <String, (int, int?, int?)>{');
        for (final path in _types.keys) {
          if (_types[path] == 'String') continue;
          final entry = inspection.metadata(path);
          if (entry != null) out.writeln('  ${_constants[path]}: $entry,');
        }
        out.writeln('};');
        out.writeln(metadataSource);
      }
    }
    if (raster) out.writeln(rasterSource);
    if (svg) out.writeln(svgSource);
    for (final group in _groups.values) {
      _renderGroup(out, group, docs);
    }
    _renderExtras(out, raster, svg);
    return out.toString();
  }

  String _value(String path) {
    final type = _types[path];
    final ref = _constants[path]!;
    return type == 'String' ? ref : 'const $type($ref)';
  }

  void _renderGroup(StringBuffer out, _Group group, Map<String, String> docs) {
    final kinds = group.paths.map((p) => _types[p]!).toSet();
    final type = kinds.length == 1 ? kinds.single : 'String';
    out.writeln('class ${group.type} extends AssetGroup<$type> {');
    out.writeln(
      '  const ${group.type}() : super(${_literal(options.prefix + group.prefix)}, const [',
    );
    for (final path in group.paths) {
      out.writeln('    ${_constants[path]},');
    }
    out.writeln('  ]);');
    final converter = type == 'String' ? 'path' : '$type(path)';
    out.writeln('  @override\n  $type fromPath(String path) => $converter;');
    for (final child in group.children.values) {
      out.writeln(
        '  ${child.type} get ${child.name} => const ${child.type}();',
      );
    }
    group.files.forEach((name, path) {
      out.writeln('  /// ${docs[path]}');
      out.writeln('  ${_types[path]} get $name => ${_value(path)};');
    });
    out.writeln('}\n');
  }
}
