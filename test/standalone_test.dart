import 'dart:io';
import 'dart:typed_data';

import 'package:lazy_asset_generator/src/cli/runner.dart';
import 'package:lazy_asset_generator/src/cli/watcher.dart';
import 'package:lazy_asset_generator/src/ffi/native_bindings.dart';
import 'package:lazy_asset_generator/src/generator/asset_inspection.dart';
import 'package:lazy_asset_generator/src/generator/standalone_generator.dart';
import 'package:lazy_asset_generator/src/generator/standalone_options.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  File file(String relative) => File(p.join(root.path, relative));
  void write(String path, String text) {
    file(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  Future<int> run() => CliRunner().run(['--path', root.path]);
  String output() => file('lib/gen/assets.dart').readAsStringSync();

  setUp(() {
    root = Directory.systemTemp.createTempSync('.standalone_');
    addTearDown(() => root.deleteSync(recursive: true));
    write('lib/main.dart', '');
    write('pubspec.yaml', 'name: consumer');
    write('assets/data/config.json', '{}');
  });

  test(
    'standalone pure Dart compiles and resolves ambiguous and reserved names',
    () async {
      for (final path in [
        'a/logo.txt',
        'b/logo.txt',
        'name.txt',
        'find.txt',
        'values.txt',
        '001.txt',
        r"it's$.txt",
        '.cache/old.txt',
      ]) {
        write('assets/data/$path', 'x');
      }
      expect(await run(), 0);
      expect(output(), isNot(contains('package:')));
      expect(output(), isNot(contains('old.txt')));
      write('lib/main.dart', """
import 'gen/assets.dart';
void main() {
  const key = AssetPaths.dataConfig;
  const group = Assets.data;
  assert(group.config == key);
  assert(group.find('logo') == null);
  assert(group.find('a/logo') == 'assets/data/a/logo.txt');
  assert(group.find('name.txt') == group.name);
  assert(group.findAsset == 'assets/data/find.txt');
  assert(group.valuesAsset == 'assets/data/values.txt');
  assert(group.asset_001 == 'assets/data/001.txt');
  assert(group.exists('config'));
  assert(!group.isEmpty && group.count == 8);
  assert(group.byExtension('.TXT').length == 7);
  assert(group.names.contains('b/logo.txt'));
  assert(group.search('LOGO').length == 2);
  assert(group.startsWith('a/').length == 1);
  assert(group.values.contains(group.random()));
}
""");
      final result = await Process.run(Platform.resolvedExecutable, [
        '--enable-asserts',
        'lib/main.dart',
      ], workingDirectory: root.path);
      expect(result.exitCode, 0, reason: result.stderr.toString());
      final generated = file('lib/gen/assets.dart');
      generated.setLastModifiedSync(DateTime.utc(2001));
      final before = generated.lastModifiedSync();
      expect(await run(), 0);
      expect(generated.lastModifiedSync(), before);
    },
  );

  test(
    'preserves handwritten code and honors an existing annotation',
    () async {
      write('lib/gen/assets.dart', '// handwritten');
      expect(await run(), 1);
      expect(output(), '// handwritten');
      write(
        'lib/manager.dart',
        """@GenerateAssets(folder: 'data', maxImageSizeKB: 20)
class Manager extends _ManagerContext {}""",
      );
      expect(AnnotationParser.project(root.path).single.maxImageSizeKB, 20);
      expect(await run(), 0);
      expect(file('lib/manager.g.dart').existsSync(), isTrue);
      expect(output(), '// handwritten');
    },
  );

  test(
    'rejects ambiguous constants, handles aliases, and excludes paths',
    () async {
      write('assets/data/user_info.txt', '');
      write('assets/data/user/info.txt', '');
      expect(await run(), 1);
      write('pubspec.yaml', """
name: test_app
lazy_asset_generator:
  aliases:
    data/user_info.txt: summary
  exclude: ['data/config.json']
  enums:
    data: Doc
""");
      expect(await run(), 0);
      expect(output(), contains('String get summary'));
      expect(output(), contains('assets/data/user_info.txt'));
      expect(output(), contains('enum Doc'));
      expect(output(), isNot(contains('config.json')));
      for (final alias in [
        'missing.txt: a',
        'data/user_info.txt: values',
        'data/user_info.txt: config',
      ]) {
        write(
          'pubspec.yaml',
          'name: app\nlazy_asset_generator:\n  aliases: {$alias}',
        );
        expect(await run(), 1);
        expect(output(), contains('String get summary'));
      }
    },
  );

  test('raster and SVG helpers follow dependencies', () async {
    write('assets/icons/home.svg', '<svg/>');
    write('assets/images/test.png', '');
    write(
      'pubspec.yaml',
      'name: app\ndependencies:\n  flutter: {sdk: flutter}',
    );
    expect(await run(), 0);
    expect(output(), contains('AssetRaster get test'));
    expect(output(), contains('String get home'));
    expect(output(), isNot(contains('flutter_svg')));
    expect(output(), isNot(contains('AssetAnimation')));
    write(
      'pubspec.yaml',
      'name: app\ndependencies:\n  flutter: {sdk: flutter}\n  flutter_svg: ^2.2.0',
    );
    expect(await run(), 0);
    expect(output(), contains('AssetSvg get home'));
    expect(output(), contains('String get config'));
  });

  test('image budgets apply above the exact KiB boundary', () {
    for (final bytes in [1023, 1024, 1025]) {
      final check = AssetInspection(maxImageSizeKB: 1)
        ..inspect('assets/images/logo.png', Uint8List(bytes));
      expect(check.warnings.any((w) => w.contains('exceeds')), bytes > 1024);
    }
  });

  test(
    'watch refreshes paths, metadata, renames and project settings',
    () async {
      expect(await run(), 0);
      final watcher = AssetWatcher(
        projectRoot: root.path,
        nativeEngine: NativeAssetEngine(),
      );
      final done = watcher.start();
      addTearDown(() async {
        watcher.stop();
        await done;
      });
      Future<void> waitFor(String pattern) async {
        for (var i = 0; i < 60; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
          if (output().contains(pattern)) return;
        }
        fail('Missing $pattern after filesystem update');
      }

      write('assets/data/extra.json', '{');
      await waitFor('get extra');
      write('assets/data/extra.json', '{"ok":true}');
      await waitFor('11 bytes');
      file(
        'assets/data/extra.json',
      ).renameSync(file('assets/data/renamed.json').path);
      await waitFor('get renamed');
      expect(output(), isNot(contains('get extra')));
      write(
        'pubspec.yaml',
        'name: app\nlazy_asset_generator:\n  class_name: UpdatedAssets',
      );
      await waitFor('class UpdatedAssets');
      file('assets/data/renamed.json').deleteSync();
      write('assets/data/new.json', '{}');
      await waitFor('get newAsset');
      expect(output(), isNot(contains('get renamed')));
    },
  );

  group('standalone configuration and helper errors', () {
    test('rejects invalid lazy_asset_generator pubspec settings', () async {
      final invalidPubspecs = <String, String>{
        'unknown option key': '''
name: consumer
lazy_asset_generator:
  unknown_flag: true
''',
        'non-boolean package': '''
name: consumer
lazy_asset_generator:
  package: 'yes'
''',
        'package without valid package name': '''
name: 123-invalid
lazy_asset_generator:
  package: true
''',
        'package without name': '''
lazy_asset_generator:
  package: true
''',
        'zero maxImageSizeKB': '''
name: consumer
lazy_asset_generator:
  maxImageSizeKB: 0
''',
        'negative maxImageSizeKB': '''
name: consumer
lazy_asset_generator:
  maxImageSizeKB: -10
''',
        'malformed yaml': 'name: consumer\nlazy_asset_generator: [unclosed\n',
        'wrong option type': '''
name: consumer
lazy_asset_generator:
  exclude: 123
''',
        'non-map pubspec root': '- item1\n- item2\n',
      };

      for (final entry in invalidPubspecs.entries) {
        write('pubspec.yaml', entry.value);
        expect(
          () => StandaloneOptions.read(root.path),
          throwsA(isA<FormatException>()),
          reason: entry.key,
        );
        expect(await run(), 1, reason: entry.key);
      }
    });

    test(
      'refuses to overwrite symlinked output or handwritten gallery',
      () async {
        final outside = File(p.join(root.path, 'outside.dart'))
          ..writeAsStringSync('// outside');
        Directory(p.join(root.path, 'lib', 'gen')).createSync(recursive: true);
        final fileLink = Link(p.join(root.path, 'lib', 'gen', 'assets.dart'))
          ..createSync(outside.path);
        expect(await run(), 1);
        expect(outside.readAsStringSync(), '// outside');
        fileLink.deleteSync();

        // Symlinked lib/gen directory
        Directory(p.join(root.path, 'lib', 'gen')).deleteSync();
        final targetDir = Directory(p.join(root.path, 'outside_gen'))
          ..createSync();
        final dirLink = Link(p.join(root.path, 'lib', 'gen'))
          ..createSync(targetDir.path);
        expect(await run(), 1);
        dirLink.deleteSync();

        // Handwritten gallery file
        write('pubspec.yaml', '''
name: consumer
dependencies:
  flutter: {sdk: flutter}
lazy_asset_generator:
  gallery: true
''');
        write('assets/images/logo.png', '');
        write('lib/gen/asset_gallery.dart', '// handwritten gallery');
        expect(await run(), 1);
        expect(
          file('lib/gen/asset_gallery.dart').readAsStringSync(),
          '// handwritten gallery',
        );
      },
    );

    test('rejects invalid class_name, root-level assets, and bad aliases', () {
      for (final badClass in ['assets', 'class', 'AssetPaths', '1Assets']) {
        write(
          'pubspec.yaml',
          'name: consumer\nlazy_asset_generator:\n  class_name: $badClass\n',
        );
        final inspection = AssetInspection()..finish(['assets/data/a.txt']);
        expect(
          () => StandaloneGenerator(
            StandaloneOptions.read(root.path),
          ).generate(inspection),
          throwsA(isA<FormatException>()),
          reason: 'class_name: $badClass',
        );
      }

      write('pubspec.yaml', 'name: consumer\n');
      final rootAssetInspection = AssetInspection()
        ..finish(['assets/root_file.txt']);
      final rootCode = StandaloneGenerator(
        StandaloneOptions.read(root.path),
      ).generate(rootAssetInspection);
      expect(
        rootCode,
        contains('static const String rootFile = AssetPaths.rootFile;'),
      );

      // Root-level file colliding with a folder name is still rejected.
      final rootCollision = AssetInspection()
        ..finish(['assets/data.txt', 'assets/data/config.json']);
      expect(
        () => StandaloneGenerator(
          StandaloneOptions.read(root.path),
        ).generate(rootCollision),
        throwsA(isA<FormatException>()),
      );

      for (final badAlias in ['Uppercase', '1invalid', 'class']) {
        write('pubspec.yaml', '''
name: consumer
lazy_asset_generator:
  aliases:
    data/config.json: $badAlias
''');
        final inspection = AssetInspection()
          ..finish(['assets/data/config.json']);
        expect(
          () => StandaloneGenerator(
            StandaloneOptions.read(root.path),
          ).generate(inspection),
          throwsA(isA<FormatException>()),
          reason: 'alias: $badAlias',
        );
      }
    });

    test('rejects invalid enum configurations and member collisions', () async {
      final invalidEnumCases = <String, String>{
        'lowercase enum name': '''
name: consumer
lazy_asset_generator:
  enums:
    data: docEnum
''',
        'keyword enum name': '''
name: consumer
lazy_asset_generator:
  enums:
    data: class
''',
        'reserved type enum name': '''
name: consumer
lazy_asset_generator:
  enums:
    data: AssetPaths
''',
        'enum name colliding with root class': '''
name: consumer
lazy_asset_generator:
  enums:
    data: Assets
''',
        'enum targeting missing folder': '''
name: consumer
lazy_asset_generator:
  enums:
    missing: MissingIcon
''',
      };

      for (final entry in invalidEnumCases.entries) {
        write('pubspec.yaml', entry.value);
        expect(await run(), 1, reason: entry.key);
      }

      // Folder with only nested files (no direct files)
      write('assets/nested/sub/item.txt', 'x');
      write('pubspec.yaml', '''
name: consumer
lazy_asset_generator:
  enums:
    nested: NestedEnum
''');
      expect(await run(), 1);

      // Enum member colliding with index / path / widget / asset
      for (final reservedMember in ['index', 'path', 'widget', 'asset']) {
        final folder = 'enum_$reservedMember';
        write('assets/$folder/$reservedMember.txt', 'x');
        write('pubspec.yaml', '''
name: consumer
lazy_asset_generator:
  enums:
    $folder: MyEnum
''');
        expect(await run(), 1, reason: 'enum member: $reservedMember');
      }
    });

    test(
      'rejects missing default brand, missing brand asset, and type mismatch',
      () async {
        write('pubspec.yaml', '''
name: consumer
dependencies:
  flutter: {sdk: flutter}
lazy_asset_generator:
  brands: true
''');
        // No assets/brands/ folder at all
        expect(await run(), 1);

        // Default brand exists but has only nested files, no direct files
        write('assets/brands/default/nested/logo.png', '');
        expect(await run(), 1);

        // Default brand has logo.png, other brand is missing logo
        write('assets/brands/default/logo.png', '');
        write('assets/brands/other/banner.png', '');
        expect(await run(), 1);

        // Other brand has logo.txt (String) instead of raster image (AssetRaster)
        write('assets/brands/other/logo.txt', 'not an image');
        expect(await run(), 1);
      },
    );

    test('rejects gallery when no supported images exist', () async {
      write('pubspec.yaml', '''
name: consumer
dependencies:
  flutter: {sdk: flutter}
lazy_asset_generator:
  gallery: true
''');
      // Only assets/data/config.json exists (no raster or enabled SVG images)
      expect(await run(), 1);
    });
  });
}
