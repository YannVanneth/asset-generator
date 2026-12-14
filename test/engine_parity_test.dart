import 'dart:io';

import 'package:lazy_asset_generator/src/ffi/native_bindings.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Runs one engine and returns its output, or `ERROR: <message>`.
String _run(
  NativeAssetEngine engine,
  String root,
  AssetConfig config, {
  required bool forceDart,
}) {
  try {
    return engine.generate(
      projectRoot: root,
      config: config,
      writeToFile: false,
      forceDart: forceDart,
    );
  } on FormatException catch (error) {
    return 'ERROR: ${error.message}';
  }
}

class _Case {
  final String name;
  final List<String> files;
  final List<String> folders;
  final bool recursive;
  final String className;

  const _Case(
    this.name,
    this.files, {
    this.folders = const ['images'],
    this.recursive = false,
    this.className = 'Assets',
  });
}

const _cases = [
  _Case('flat folder', ['images/logo.png', 'images/banner.jpg']),
  _Case('nested recursive', [
    'images/logo.png',
    'images/marketing/banner.png',
    'images/marketing/2024/hero.png',
  ], recursive: true),
  _Case('nested ignored when not recursive', [
    'images/logo.png',
    'images/marketing/banner.png',
  ]),
  _Case('escapes dollar and quotes', [
    r'images/price$tag.png',
    "images/it's.png",
    'images/say "hi".png',
  ]),
  _Case('hidden files and directories', [
    'images/logo.png',
    'images/.DS_Store',
    'images/.cache/thumb.png',
  ], recursive: true),
  _Case('trailing slash folder', ['images/logo.png'], folders: ['images/']),
  _Case(
    'multiple folders',
    ['images/logo.png', 'icons/home.svg', 'data/config.json'],
    folders: ['icons', 'images', 'data'],
  ),
  _Case('auto-discovery', [
    'images/logo.png',
    'icons/home.svg',
    'nested/deep/only.png',
    '.hidden/secret.png',
  ], folders: []),
  _Case(
    'auto-discovery recursive',
    ['images/logo.png', 'nested/deep/only.png'],
    folders: [],
    recursive: true,
  ),
  _Case('resolution variants fold into base asset', [
    'images/logo.png',
    'images/2.0x/logo.png',
    'images/3.0x/logo.png',
  ], recursive: true),
  _Case('variant without base asset', [
    'images/1.5x/only.png',
    'images/3x/only.png',
  ], recursive: true),
  _Case('nested variants', [
    'images/icons/home.png',
    'images/icons/2.0x/home.png',
  ], recursive: true),
  _Case('non-variant numeric folders stay groups', [
    'images/v2.0/logo.png',
    'images/2.0/logo.png',
  ], recursive: true),
  _Case('variants ignored when not recursive', [
    'images/logo.png',
    'images/2.0x/logo.png',
  ]),
  _Case('rejects inherited member', ['images/hash-code.png']),
  _Case('rejects values member', ['images/values.json']),
  _Case('rejects values directory', ['images/values/a.png'], recursive: true),
  _Case('rejects sibling collision', ['images/a-b.png', 'images/a_b.png']),
  _Case(
    'rejects generated class collision',
    ['images/a_b/x.png', 'images/a/b_c.png', 'images_a/y.png'],
    folders: ['images', 'images_a'],
    recursive: true,
  ),
  _Case('rejects traversal', ['images/logo.png'], folders: ['../images']),
  _Case('rejects glob', ['images/logo.png'], folders: ['images/*']),
  _Case('rejects keyword className', ['images/logo.png'], className: 'class'),
  _Case('rejects empty folder', ['images/.gitkeep']),
  _Case('rejects missing folder', ['images/logo.png'], folders: ['icons']),
];

void main() {
  final engine = NativeAssetEngine();

  group('Rust and Dart engines produce identical results', () {
    setUpAll(() {
      if (!engine.isAvailable) {
        fail('Native engine unavailable: ${engine.loadError}');
      }
    });

    for (final c in _cases) {
      test(c.name, () {
        final root = Directory.systemTemp.createTempSync('parity_');
        addTearDown(() => root.deleteSync(recursive: true));
        for (final file in c.files) {
          File(p.join(root.path, 'assets', file))
            ..createSync(recursive: true)
            ..writeAsStringSync('x');
        }
        final config = AssetConfig(
          targetFilePath: 'lib/assets.dart',
          outputFilePath: 'lib/assets.g.dart',
          className: c.className,
          folders: c.folders,
          recursive: c.recursive,
        );

        final dart = _run(engine, root.path, config, forceDart: true);
        final rust = _run(engine, root.path, config, forceDart: false);
        expect(rust, equals(dart));
      });
    }
  });
}
