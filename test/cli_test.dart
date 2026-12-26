import 'dart:async';
import 'dart:io';

import 'package:image/image.dart' as image;
import 'package:lazy_asset_generator/src/cli/runner.dart';
import 'package:lazy_asset_generator/src/cli/watcher.dart';
import 'package:lazy_asset_generator/src/ffi/native_bindings.dart';
import 'package:lazy_asset_generator/src/pubspec/pubspec_assets.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Creates a project with [assets] and one recursive manager in `lib/`.
String _flutterProject(List<String> assets, String pubspec) {
  final dir = Directory.systemTemp.createTempSync('cli_pubspec_');
  addTearDown(() => dir.deleteSync(recursive: true));
  for (final asset in assets) {
    final file = File(p.join(dir.path, asset))..createSync(recursive: true);
    if (asset.endsWith('.png')) {
      final size = asset.contains('/2.0x/') ? 2 : 1;
      file.writeAsBytesSync(
        image.encodePng(image.Image(width: size, height: size)),
      );
    } else {
      file.writeAsStringSync('x');
    }
  }
  File(p.join(dir.path, 'lib', 'assets.dart'))
    ..createSync(recursive: true)
    ..writeAsStringSync("""
import 'package:lazy_asset_generator/lazy_asset_generator.dart';
part 'assets.g.dart';

@GenerateAssets(folder: 'images', recursive: true)
class Assets extends _AssetsContext {}
""");
  File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync(pubspec);
  return dir.path;
}

/// Runs the CLI executable as a separate process.
Future<ProcessResult> _runCli(List<String> args) => Process.run(
  Platform.resolvedExecutable,
  ['run', 'bin/lazy_asset_generator.dart', ...args],
);

const _images = [
  'assets/images/logo.png',
  'assets/images/2.0x/logo.png',
  'assets/images/marketing/banner.png',
];

void main() {
  group('CliRunner', () {
    test('CLI runner performs generation on target project', () async {
      final tempDir = Directory.systemTemp.createTempSync('cli_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      // Setup assets/images/logo.png
      final imgDir = Directory(p.join(tempDir.path, 'assets', 'images'))
        ..createSync(recursive: true);
      File(p.join(imgDir.path, 'logo.png')).writeAsStringSync('png');

      // Setup lib/assets.dart
      final libDir = Directory(p.join(tempDir.path, 'lib'))
        ..createSync(recursive: true);
      File(p.join(libDir.path, 'assets.dart')).writeAsStringSync('''
import 'package:lazy_asset_generator/lazy_asset_generator.dart';
part 'assets.g.dart';

@GenerateAssets(folders: ['images'], recursive: true)
class Assets extends _AssetsContext {}
''');

      final runner = CliRunner();
      final exitCode = await runner.run(['--path', tempDir.path]);
      expect(exitCode, equals(0));

      final generatedFile = File(p.join(tempDir.path, 'lib', 'assets.g.dart'));
      expect(generatedFile.existsSync(), isTrue);
      expect(
        generatedFile.readAsStringSync(),
        contains('abstract class _AssetsContext'),
      );
      expect(
        generatedFile.readAsStringSync(),
        contains('final String logo = AssetPath.images("logo.png");'),
      );
    });

    for (final forceDart in [false, true]) {
      test('CLI discovers folders when none are configured '
          '(forceDart: $forceDart)', () async {
        final tempDir = Directory.systemTemp.createTempSync('cli_discover_');
        addTearDown(() => tempDir.deleteSync(recursive: true));
        for (final file in ['images/logo.png', 'icons/home.svg']) {
          File(p.join(tempDir.path, 'assets', file))
            ..createSync(recursive: true)
            ..writeAsStringSync('x');
        }
        File(p.join(tempDir.path, 'lib', 'assets.dart'))
          ..createSync(recursive: true)
          ..writeAsStringSync('''
import 'package:lazy_asset_generator/lazy_asset_generator.dart';
part 'assets.g.dart';

@GenerateAssets()
class Assets extends _AssetsContext {}
''');

        final exitCode = await CliRunner().run([
          '--path',
          tempDir.path,
          if (forceDart) '--force-dart',
        ]);
        expect(exitCode, equals(0));

        final code = File(
          p.join(tempDir.path, 'lib', 'assets.g.dart'),
        ).readAsStringSync();
        expect(code, contains('_Icons icons = _Icons();'));
        expect(code, contains('_Images images = _Images();'));
      });
    }

    test('CLI runner handles --force-dart flag', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'cli_force_dart_test_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final imgDir = Directory(p.join(tempDir.path, 'assets', 'data'))
        ..createSync(recursive: true);
      File(p.join(imgDir.path, 'info.json')).writeAsStringSync('{}');

      final libDir = Directory(p.join(tempDir.path, 'lib'))
        ..createSync(recursive: true);
      File(p.join(libDir.path, 'data_assets.dart')).writeAsStringSync('''
import 'package:lazy_asset_generator/lazy_asset_generator.dart';
part 'data_assets.g.dart';

@GenerateAssets(folder: 'data')
class DataAssets extends _DataAssetsContext {}
''');

      final runner = CliRunner();
      final exitCode = await runner.run([
        '--path',
        tempDir.path,
        '--force-dart',
      ]);
      expect(exitCode, equals(0));

      final generatedFile = File(
        p.join(tempDir.path, 'lib', 'data_assets.g.dart'),
      );
      expect(generatedFile.existsSync(), isTrue);
      expect(
        generatedFile.readAsStringSync(),
        contains('abstract class _DataAssetsContext'),
      );
    });

    test('rejects invalid CLI arguments and missing lib directory', () async {
      final runner = CliRunner();
      expect(await runner.run(['--path']), 1);
      expect(await runner.run(['--unknown-flag']), 1);

      final emptyDir = Directory.systemTemp.createTempSync('cli_no_lib_');
      addTearDown(() => emptyDir.deleteSync(recursive: true));
      expect(await runner.run(['--path', emptyDir.path]), 1);
    });
  });

  group('asset exclusions', () {
    test('rejects unsupported or invalid patterns without generating', () async {
      final root = _flutterProject(_images, 'name: app');
      for (final value in ['myPatterns', "['../images/**']", "['[']"]) {
        File(p.join(root, 'lib', 'assets.dart')).writeAsStringSync(
          '@GenerateAssets(exclude: $value) class Assets extends _AssetsContext {}',
        );
        expect(await CliRunner().run(['--path', root]), 1);
        expect(
          File(p.join(root, 'lib', 'assets.g.dart')).existsSync(),
          isFalse,
        );
      }
    });

    test('filters discovery, values, pubspec sync and checks', () async {
      final root = _flutterProject([
        ..._images,
        'assets/images/logo.psd',
        'assets/drafts/mock.png',
      ], 'name: app\nflutter: {}\n');
      File(p.join(root, 'lib', 'assets.dart')).writeAsStringSync("""
part 'assets.g.dart';
@GenerateAssets(recursive: true, exclude: ['drafts/**', '**.psd', 'images/marketing/**'])
class Assets extends _AssetsContext {}
""");
      final runner = CliRunner();
      expect(await runner.run(['--path', root, '--sync-pubspec']), 0);
      final output = File(
        p.join(root, 'lib', 'assets.g.dart'),
      ).readAsStringSync();
      expect(output, contains('logo.png'));
      expect(output, isNot(contains('marketing')));
      expect(output, isNot(contains('drafts')));
      expect(output, isNot(contains('psd')));
      final yaml = File(p.join(root, 'pubspec.yaml')).readAsStringSync();
      expect(yaml, contains('assets/images/'));
      expect(yaml, isNot(contains('drafts')));
      expect(yaml, isNot(contains('marketing')));
      expect(await runner.run(['--path', root, '--force-dart', '--check']), 0);
    });

    test(
      'fails when exclusions empty an explicitly requested folder',
      () async {
        final root = _flutterProject(_images, 'name: app');
        File(p.join(root, 'lib', 'assets.dart')).writeAsStringSync("""
@GenerateAssets(folder: 'images', exclude: ['images/**'])
class Assets extends _AssetsContext {}
""");
        expect(await CliRunner().run(['--path', root]), 1);
        expect(
          File(p.join(root, 'lib', 'assets.g.dart')).existsSync(),
          isFalse,
        );
      },
    );
  });

  group('AssetWatcher', () {
    test('AssetWatcher detects asset additions and regenerates code', () async {
      final tempDir = Directory.systemTemp.createTempSync('watcher_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final imgDir = Directory(p.join(tempDir.path, 'assets', 'images'))
        ..createSync(recursive: true);
      File(p.join(imgDir.path, 'logo.png')).writeAsStringSync('png');

      final libDir = Directory(p.join(tempDir.path, 'lib'))
        ..createSync(recursive: true);
      File(p.join(libDir.path, 'assets.dart')).writeAsStringSync('''
import 'package:lazy_asset_generator/lazy_asset_generator.dart';
part 'assets.g.dart';

@GenerateAssets(folders: ['images'], recursive: true, exclude: ['**.psd'])
class Assets extends _AssetsContext {}
''');

      // Initial run
      final runner = CliRunner();
      await runner.run(['--path', tempDir.path]);

      final generatedFile = File(p.join(tempDir.path, 'lib', 'assets.g.dart'));
      expect(generatedFile.existsSync(), isTrue);
      expect(generatedFile.readAsStringSync(), isNot(contains('banner')));

      // Start watcher
      final watcher = AssetWatcher(
        projectRoot: tempDir.path,
        nativeEngine: NativeAssetEngine(),
        forceDart: true,
      );
      unawaited(watcher.start());
      addTearDown(() => watcher.stop());

      // Give watcher 100ms to bind to stream
      await Future<void>.delayed(const Duration(milliseconds: 100));

      File(p.join(imgDir.path, 'banner.psd')).writeAsStringSync('draft');
      // Add a new asset banner.png
      File(p.join(imgDir.path, 'banner.png')).writeAsStringSync('png');

      // Wait for debounce (250ms) + small buffer
      await Future<void>.delayed(const Duration(milliseconds: 400));

      expect(
        generatedFile.readAsStringSync(),
        contains('final String banner = AssetPath.images("banner.png");'),
      );

      // Verify modifying .g.dart directly does not trigger regeneration
      await Future<void>.delayed(const Duration(milliseconds: 50));
      generatedFile.writeAsStringSync('// modified');
      await Future<void>.delayed(const Duration(milliseconds: 350));
      // Should not have been overwritten by watcher
      expect(generatedFile.readAsStringSync(), equals('// modified'));

      watcher.stop();
    });
  });

  group('pubspec declarations', () {
    test('warns about undeclared asset directories', () async {
      final root = _flutterProject(_images, '''
name: app
flutter:
  assets:
    - assets/images/
''');
      final result = await _runCli(['--path', root, '--force-dart']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(
        result.stderr,
        contains('[WARN] pubspec.yaml is missing asset declarations'),
      );
      expect(result.stderr, contains('  - assets/images/marketing/'));
      expect(result.stderr, isNot(contains('  - assets/images/\n')));
      expect(result.stderr, isNot(contains('2.0x')));
    });

    test('stays quiet when every directory is declared', () async {
      final root = _flutterProject(_images, '''
name: app
flutter:
  assets:
    - assets/images/
    - assets/images/marketing/
''');
      final result = await _runCli(['--path', root, '--force-dart']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stderr, isNot(contains('[WARN]')));
    });

    test('skips the check for Dart-only projects', () async {
      final root = _flutterProject(_images, 'name: tool\n');
      final result = await _runCli(['--path', root, '--force-dart']);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      expect(result.stderr, isNot(contains('[WARN]')));
    });
  });

  group('--sync-pubspec and --check', () {
    String pubspecOf(String root) =>
        File(p.join(root, 'pubspec.yaml')).readAsStringSync();

    test('sync appends directories and keeps comments and entries', () async {
      final root = _flutterProject(_images, '''
name: app # the app

flutter:
  uses-material-design: true
  # Bundled assets.
  assets:
    - assets/data/
''');
      final exitCode = await CliRunner().run([
        '--path',
        root,
        '--force-dart',
        '--sync-pubspec',
      ]);
      expect(exitCode, 0);
      expect(pubspecOf(root), '''
name: app # the app

flutter:
  uses-material-design: true
  # Bundled assets.
  assets:
    - assets/data/
    - assets/images/
    - assets/images/marketing/
''');
    });

    test('sync creates flutter: assets: when it is missing', () async {
      final root = _flutterProject(_images, '''
name: app
dependencies:
  flutter:
    sdk: flutter
''');
      final exitCode = await CliRunner().run([
        '--path',
        root,
        '--force-dart',
        '--sync-pubspec',
      ]);
      expect(exitCode, 0);
      final result = PubspecAssets.check(root, [
        'assets/images/logo.png',
        'assets/images/marketing/banner.png',
      ]);
      expect(result!.isComplete, isTrue, reason: pubspecOf(root));
      expect(pubspecOf(root), contains('sdk: flutter'));
    });

    test('sync is a no-op when everything is declared', () async {
      const pubspec = '''
name: app
flutter:
  assets:
    - assets/images/
    - assets/images/marketing/
''';
      final root = _flutterProject(_images, pubspec);
      final exitCode = await CliRunner().run([
        '--path',
        root,
        '--force-dart',
        '--sync-pubspec',
      ]);
      expect(exitCode, 0);
      expect(pubspecOf(root), pubspec);
    });

    test('--check fails on missing declarations without writing', () async {
      const pubspec = '''
name: app
flutter:
  assets:
    - assets/images/
''';
      final root = _flutterProject(_images, pubspec);
      final exitCode = await CliRunner().run([
        '--path',
        root,
        '--force-dart',
        '--check',
      ]);
      expect(exitCode, 1);
      expect(pubspecOf(root), pubspec);
    });

    test('--check passes when everything is declared', () async {
      final root = _flutterProject(_images, '''
name: app
flutter:
  assets:
    - assets/images/
    - assets/images/marketing/
''');
      final exitCode = await CliRunner().run([
        '--path',
        root,
        '--force-dart',
        '--check',
      ]);
      expect(exitCode, 0);
    });

    test('--check cannot be combined with --sync-pubspec or --watch', () async {
      final root = _flutterProject(_images, 'name: app\nflutter:\n');
      for (final flag in ['--sync-pubspec', '--watch']) {
        expect(
          await CliRunner().run(['--path', root, '--check', flag]),
          1,
          reason: flag,
        );
      }
    });
  });
}
