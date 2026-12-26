import 'dart:io';
import 'dart:typed_data';

import 'package:lazy_asset_generator/src/cli/runner.dart';
import 'package:lazy_asset_generator/src/cli/watcher.dart';
import 'package:lazy_asset_generator/src/ffi/native_bindings.dart';
import 'package:lazy_asset_generator/src/generator/asset_inspection.dart';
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
}
