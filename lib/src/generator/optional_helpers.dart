part of 'standalone_generator.dart';

extension _OptionalHelpers on StandaloneGenerator {
  void _renderExtras(StringBuffer out, bool images, bool svg) {
    if (options.variants && (images || svg)) {
      out.writeln('const _variants = <String, AssetGraphic>{');
      for (final path in _types.keys.where(
        (path) => _types[path] != 'String',
      )) {
        out.writeln('  ${_constants[path]}: ${_value(path)},');
      }
      out.writeln('};');
      out.writeln(variantSource);
    }
    if (options.animation && images) out.writeln(animationSource);
    if (options.brands) _renderBrands(out);
    options.enums.forEach((folder, name) {
      _validate(name);
      if (!RegExp(r'^[A-Z]').hasMatch(name)) {
        throw FormatException(
          'Enum names must start with an uppercase letter: $name.',
        );
      }
      _claim(_topLevel, name, 'enum $folder');
      final group = _groups['assets/$folder/'];
      if (group == null || group.files.isEmpty) {
        throw FormatException(
          'Enum $name needs files directly in assets/$folder/.',
        );
      }
      final graphical = group.files.values.every(
        (path) => _types[path] != 'String',
      );
      out.writeln('enum $name {');
      group.files.forEach((key, path) {
        if (const {'index', 'path', 'widget', 'asset'}.contains(key)) {
          throw FormatException(
            'Use an alias for $path to avoid an enum member collision.',
          );
        }
        out.writeln('  $key(${graphical ? _value(path) : _constants[path]}),');
      });
      if (graphical) {
        out.writeln(
          '  ;\n  const $name(this.asset);\n  final AssetGraphic asset;\n  String get path => asset.path;\n  _ui.Widget widget() => asset();',
        );
      } else {
        out.writeln('  ;\n  const $name(this.path);\n  final String path;');
      }
      out.writeln('}');
    });
  }

  void _renderBrands(StringBuffer out) {
    final root = _groups['assets/brands/'];
    final standard = _groups['assets/brands/default/'];
    if (root == null || standard == null || standard.files.isEmpty) {
      throw const FormatException(
        'Brand selection requires assets/brands/default/ with direct files.',
      );
    }
    out.writeln('class AssetBrand {');
    out.writeln(
      '  const AssetBrand(${standard.files.keys.map((key) => 'this.$key').join(', ')});',
    );
    standard.files.forEach(
      (key, path) => out.writeln('  final ${_types[path]} $key;'),
    );
    out.writeln('}\nconst _brands = <String,AssetBrand>{');
    for (final group in root.children.values) {
      final brand = group.prefix.split('/')[2];
      out.writeln('  ${_literal(brand)}: AssetBrand(');
      standard.files.forEach((key, path) {
        final other = group.files[key];
        if (other == null || _types[other] != _types[path]) {
          throw FormatException('Brand $brand requires $key matching $path.');
        }
        out.writeln('    ${_value(other)},');
      });
      out.writeln('  ),');
    }
    out.writeln('};');
    out.writeln(
      "extension BrandSelection on ${root.type} {\n  AssetBrand forName(String name) => _brands[name] ?? _brands['default']!;\n}",
    );
  }
}

extension GalleryGenerator on StandaloneGenerator {
  /// Optional, separate library. The application never imports it implicitly.
  String gallery(Map<String, String> docs) {
    final out = StringBuffer()
      ..writeln(StandaloneOptions.marker)
      ..writeln("import 'package:flutter/material.dart';")
      ..writeln("import 'package:flutter/services.dart';")
      ..writeln("import 'assets.dart' as gen;")
      ..writeln('const _items = <String, (gen.AssetGraphic, String, String)>{');
    var found = false;
    for (final group in _groups.values) {
      group.files.forEach((name, path) {
        if (_types[path] == 'String') return;
        found = true;
        final folders = group.prefix
            .split('/')
            .skip(1)
            .where((s) => s.isNotEmpty)
            .map((s) => _identifier(s, folder: true))
            .join('.');
        final getter = '${options.className}.$folders.$name';
        final ref = 'gen.${_constants[path]}';
        out.writeln(
          '  $ref: (gen.${_types[path]}($ref), ${_literal(getter)}, ${_literal(docs[path]!)}),',
        );
      });
    }
    if (!found) {
      throw const FormatException(
        'The Flutter gallery requires at least one supported image.',
      );
    }
    out.writeln('};');
    out.writeln(gallerySource);
    return out.toString();
  }
}
