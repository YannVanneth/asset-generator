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

String _identifierWithExtension(String fileName) {
  final dot = fileName.lastIndexOf('.');
  if (dot <= 0 || dot == fileName.length - 1) return _identifier(fileName);
  final stem = _identifier(fileName);
  final rawExt = fileName
      .substring(dot + 1)
      .replaceAll(RegExp(r'[^a-zA-Z0-9]'), '');
  if (rawExt.isEmpty) return stem;
  final candidate = '$stem${rawExt.toLowerCase().capitalize}';
  return _reserved.contains(candidate) ? '${candidate}Asset' : candidate;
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

class _ResolvedType {
  final String dartType;
  final String? wrapperExt;
  final bool isGraphic;
  final bool isConst;
  final String? constructorName;

  const _ResolvedType(
    this.dartType, {
    this.wrapperExt,
    this.isGraphic = false,
    this.isConst = true,
    this.constructorName,
  });

  bool get isString => dartType == 'String';

  String instantiate(String ref, {bool allowConst = true}) {
    if (isString) return ref;
    final prefix = (isConst && allowConst) ? 'const ' : '';
    final ctor = constructorName == null
        ? dartType
        : '$dartType.$constructorName';
    return '$prefix$ctor($ref)';
  }
}

/// Generates a self-contained library. The same source works with the CLI
/// installed as a dev dependency and with no generator dependency at runtime.
class StandaloneGenerator {
  final StandaloneOptions options;
  final _constants = <String, String>{};
  final _types = <String, _ResolvedType>{};
  final _groups = <String, _Group>{};
  final _rootFiles = <String, String>{};
  final _wrapperImports = <String, String>{};
  final _topLevel = <String, String>{
    for (final type in [
      'AssetPaths',
      'AssetHashes',
      'AssetFonts',
      'AssetGroup',
      'AssetRaster',
      'AssetSvg',
      'AssetVec',
      'AssetShader',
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
      'AssetHashMetadata',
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

  String _wrapperPrefixFor(String importUri) => _wrapperImports.putIfAbsent(
    importUri,
    () => '_w${_wrapperImports.length}',
  );

  _ResolvedType _resolveType(String path) {
    final ext = p.posix.extension(path).toLowerCase();
    final custom = options.wrappers[ext];
    if (custom != null) {
      final alias = _wrapperPrefixFor(custom.importUri);
      return _ResolvedType(
        '$alias.${custom.type}',
        wrapperExt: ext,
        isGraphic: false,
        isConst: custom.isConst,
        constructorName: custom.constructorName,
      );
    }
    if (!options.flutter) return const _ResolvedType('String');
    if (ext == '.frag' && options.shaders) {
      return const _ResolvedType('AssetShader');
    }
    if (options.vectorGraphics &&
        (ext == '.vec' || (ext == '.svg' && options.isVectorCompiled(path)))) {
      return const _ResolvedType('AssetVec', isGraphic: true);
    }
    if (ext == '.svg' && options.svg) {
      return const _ResolvedType('AssetSvg', isGraphic: true);
    }
    if (const {
      '.png',
      '.jpeg',
      '.jpg',
      '.gif',
      '.webp',
      '.bmp',
      '.wbmp',
    }.contains(ext)) {
      return const _ResolvedType('AssetRaster', isGraphic: true);
    }
    return const _ResolvedType('String');
  }

  /// Strips the configured asset root prefix when there is only one root.
  (String rootDir, String relative) _splitRoot(String path) {
    for (final dir in options.assetsDirs) {
      if (path.startsWith('$dir/')) {
        return (dir, path.substring(dir.length + 1));
      }
    }
    return ('', path);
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
    final rootMembers = <String, String>{};

    final sortedPaths = docs.keys.toList()..sort();

    // Pre-compute sibling collisions when collision_strategy == keep_extension.
    final collidingPaths = <String>{};
    if (options.collisionStrategy == 'keep_extension') {
      final byDir = <String, Map<String, List<String>>>{};
      for (final path in sortedPaths) {
        final dir = p.posix.dirname(path);
        final stem = _identifier(p.posix.basename(path));
        byDir.putIfAbsent(dir, () => {}).putIfAbsent(stem, () => []).add(path);
      }
      for (final stems in byDir.values) {
        for (final group in stems.values) {
          if (group.length > 1) collidingPaths.addAll(group);
        }
      }
    }

    for (final path in sortedPaths) {
      final (rootDir, relWithinRoot) = _splitRoot(path);
      final multiRoot = options.assetsDirs.length > 1;
      final parts = multiRoot && rootDir.isNotEmpty
          ? [...rootDir.split('/'), ...relWithinRoot.split('/')]
          : relWithinRoot.split('/');

      // Find alias matching either relative-to-root or full path.
      final alias = aliases.remove(relWithinRoot) ?? aliases.remove(path);
      if (alias != null && !RegExp(r'^[a-z]').hasMatch(alias)) {
        throw FormatException(
          'Asset alias "$alias" must begin with a lowercase letter.',
        );
      }
      final fileName = parts.last;
      final name =
          alias ??
          (collidingPaths.contains(path)
              ? _identifierWithExtension(fileName)
              : _identifier(fileName));
      _validate(name);

      if (parts.length < 2) {
        // Direct file under assets/ (e.g., assets/robots.txt -> Assets.robots).
        _claim(rootMembers, name, path);
        _rootFiles[name] = path;
        _claim(constants, name, path);
        _constants[path] = 'AssetPaths.$name';
        _types[path] = _resolveType(path);
        continue;
      }

      var prefix = multiRoot || rootDir.isEmpty ? '' : '$rootDir/';
      var flat = '';
      _Group? parent;
      for (final folder in parts.take(parts.length - 1)) {
        prefix += '$folder/';
        final folderName = _identifier(folder, folder: true);
        flat += flat.isEmpty ? folderName : folderName.capitalize;
        final type = '$root${flat.capitalize}';
        _claim(_topLevel, type, prefix);
        if (parent == null) {
          _claim(rootMembers, folderName, prefix);
          _claim(roots, folderName, prefix);
        } else {
          _claim(parent.members, folderName, prefix);
        }
        final group = _groups.putIfAbsent(
          prefix,
          () => _Group(folderName, prefix, type),
        );
        if (parent != null) parent.children[folderName] = group;
        group.paths.add(path);
        parent = group;
      }

      _claim(parent!.members, name, path);
      parent.files[name] = path;
      final key = '$flat${name.capitalize}';
      _claim(constants, key, path);
      _constants[path] = 'AssetPaths.$key';
      _types[path] = _resolveType(path);
    }
    if (aliases.isNotEmpty) {
      throw FormatException(
        'Unknown asset alias targets: ${aliases.keys.join(', ')}.',
      );
    }

    final raster = _types.values.any((t) => t.dartType == 'AssetRaster');
    final svg = _types.values.any((t) => t.dartType == 'AssetSvg');
    final vec = _types.values.any((t) => t.dartType == 'AssetVec');
    final shader = _types.values.any((t) => t.dartType == 'AssetShader');
    final hasGraphics = raster || svg || vec;
    final hasFonts =
        options.flutter && options.fonts && options.declaredFonts.isNotEmpty;
    final hasGroups = _groups.isNotEmpty;
    final emitHashes = options.hashes != null;
    final fullHash = options.hashes == 'full';

    final out = StringBuffer()..writeln(StandaloneOptions.marker);
    if (hasGroups || raster || options.animation) {
      out.writeln("import 'dart:math' as _math;");
    }
    if (options.flutter) {
      out
        ..writeln("import 'dart:convert' as _convert;")
        ..writeln("import 'dart:typed_data' as _typed;")
        ..writeln("import 'package:flutter/services.dart' as _services;");
      if (shader) {
        out.writeln("import 'dart:ui' as _dartUi;");
      }
      if (hasGraphics) {
        out.writeln("import 'package:flutter/material.dart' as _ui;");
      }
      if (options.variants && hasGraphics) {
        out.writeln("import 'package:flutter/foundation.dart' as _foundation;");
      }
      if (svg) {
        out.writeln("import 'package:flutter_svg/flutter_svg.dart' as _svg;");
      }
      if (vec) {
        out.writeln(
          "import 'package:vector_graphics/vector_graphics.dart' as _vg;",
        );
      }
    }
    if (options.implementsInterface != null && hasGraphics) {
      out.writeln("import '${options.implementsInterface!.importUri}' as _i0;");
    }
    for (final entry in _wrapperImports.entries) {
      out.writeln("import '${entry.key}' as ${entry.value};");
    }

    final exposeFontsOnRoot = hasFonts && !rootMembers.containsKey('fonts');
    if (exposeFontsOnRoot) {
      _claim(_topLevel, '${root}Fonts', 'fonts');
    }

    out.writeln('\nabstract final class $root {');
    if (options.flutter) out.writeln('  static const load = AssetLoader();');
    for (final prefix in roots.values) {
      final group = _groups[prefix]!;
      out.writeln('  static const ${group.name} = ${group.type}();');
    }
    if (exposeFontsOnRoot) {
      out.writeln('  static const fonts = ${root}Fonts();');
    }
    _rootFiles.forEach((name, path) {
      out.writeln('  /// ${docs[path]}');
      final resolved = _types[path]!;
      final expr = resolved.instantiate(_constants[path]!);
      if (resolved.isConst) {
        out.writeln('  static const ${resolved.dartType} $name = $expr;');
      } else {
        out.writeln('  static ${resolved.dartType} get $name => $expr;');
      }
    });
    out.writeln('}\n\nabstract final class AssetPaths {');
    constants.forEach((key, path) {
      out.writeln('  static const $key = ${_literal(options.prefix + path)};');
    });
    out.writeln('}');

    if (emitHashes) {
      out.writeln('\nabstract final class AssetHashes {');
      constants.forEach((key, path) {
        final digest = inspection.hashOf(path, full: fullHash) ?? '';
        out.writeln('  static const $key = ${_literal(digest)};');
      });
      out.writeln('}');
    }

    if (hasFonts) {
      _renderFonts(out, root, exposeFontsOnRoot);
    }

    if (hasGroups) out.writeln(groupSource);
    if (options.flutter) out.writeln(loaderSource);
    if (hasGraphics) {
      final base = options.implementsInterface == null
          ? imageBaseSource
          : imageBaseSource.replaceFirst(
              'abstract class AssetGraphic {',
              'abstract class AssetGraphic implements _i0.${options.implementsInterface!.type} {',
            );
      out.writeln(base);
      if (options.metadata) {
        out.writeln('const _metadata = <String, (int, int?, int?)>{');
        for (final path in _types.keys) {
          if (!_types[path]!.isGraphic) continue;
          final entry = inspection.metadata(path);
          if (entry != null) out.writeln('  ${_constants[path]}: $entry,');
        }
        out.writeln('};');
        out.writeln(metadataSource);
      }
      if (emitHashes) {
        out.writeln('const _hashes = <String, String>{');
        for (final path in _types.keys) {
          if (!_types[path]!.isGraphic) continue;
          final digest = inspection.hashOf(path, full: fullHash);
          if (digest != null) {
            out.writeln('  ${_constants[path]}: ${_literal(digest)},');
          }
        }
        out.writeln('};');
        out.writeln(hashMetadataSource);
      }
    }
    if (raster) out.writeln(rasterSource);
    if (svg) out.writeln(svgSource);
    if (vec) out.writeln(vecSource);
    if (shader) out.writeln(shaderSource);
    for (final group in _groups.values) {
      _renderGroup(out, group, docs);
    }
    _renderExtras(out, raster, svg || vec);
    return out.toString();
  }

  void _renderFonts(StringBuffer out, String root, bool exposeOnRoot) {
    final used = <String, String>{};
    final entries = <(String, String)>[];
    for (final spec in options.declaredFonts) {
      final name = _identifier(spec.family, folder: true);
      _validate(name);
      _claim(used, name, 'font ${spec.family}');
      entries.add((name, spec.family));
    }
    out.writeln('\nabstract final class AssetFonts {');
    for (final (name, family) in entries) {
      out.writeln('  static const String $name = ${_literal(family)};');
    }
    out.writeln(
      '  static const List<String> values = [${entries.map((e) => e.$1).join(', ')}];',
    );
    out.writeln('}');
    if (exposeOnRoot) {
      out.writeln('\nclass ${root}Fonts {');
      out.writeln('  const ${root}Fonts();');
      for (final (name, _) in entries) {
        out.writeln('  String get $name => AssetFonts.$name;');
      }
      out.writeln('  List<String> get values => AssetFonts.values;');
      out.writeln('}');
    }
  }

  String _value(String path, {bool allowConst = true}) =>
      _types[path]!.instantiate(_constants[path]!, allowConst: allowConst);

  void _renderGroup(StringBuffer out, _Group group, Map<String, String> docs) {
    final kinds = group.paths.map((p) => _types[p]!.dartType).toSet();
    final homogeneous = kinds.length == 1;
    final sample = homogeneous ? _types[group.paths.first]! : null;
    final type = homogeneous ? kinds.single : 'String';
    out.writeln('class ${group.type} extends AssetGroup<$type> {');
    out.writeln(
      '  const ${group.type}() : super(${_literal(options.prefix + group.prefix)}, const [',
    );
    for (final path in group.paths) {
      out.writeln('    ${_constants[path]},');
    }
    out.writeln('  ]);');
    final converter = sample == null || sample.isString
        ? 'path'
        : sample.instantiate('path', allowConst: false);
    out.writeln('  @override\n  $type fromPath(String path) => $converter;');
    for (final child in group.children.values) {
      out.writeln(
        '  ${child.type} get ${child.name} => const ${child.type}();',
      );
    }
    group.files.forEach((name, path) {
      out.writeln('  /// ${docs[path]}');
      out.writeln('  ${_types[path]!.dartType} get $name => ${_value(path)};');
    });
    out.writeln('}\n');
  }
}
