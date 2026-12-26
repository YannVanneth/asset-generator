import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:lazy_asset_generator/src/cli/auditor.dart';
import 'package:lazy_asset_generator/src/cli/image_tools.dart';
import 'package:lazy_asset_generator/src/cli/runner.dart';
import 'package:lazy_asset_generator/src/cli/workspace.dart';
import 'package:lazy_asset_generator/src/generator/asset_inspection.dart';
import 'package:lazy_asset_generator/src/generator/sha256.dart';
import 'package:lazy_asset_generator/src/generator/standalone_options.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';
import 'package:lazy_asset_generator/src/pubspec/pubspec_assets.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Uint8List _png(int width, int height, {int level = 6}) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      image.setPixelRgba(x, y, (x * 13) % 255, (y * 29) % 255, 128, 255);
    }
  }
  return img.encodePng(image, level: level);
}

void main() {
  late Directory root;
  File file(String relative) => File(p.join(root.path, relative));
  void write(String path, String text) {
    file(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(text);
  }

  void writeBytes(String path, List<int> bytes) {
    file(path)
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  }

  Future<int> run([List<String> extra = const []]) =>
      CliRunner().run(['--path', root.path, ...extra]);

  setUp(() {
    root = Directory.systemTemp.createTempSync('.toolkit_');
    addTearDown(() => root.deleteSync(recursive: true));
    write('lib/main.dart', '');
    write('pubspec.yaml', 'name: consumer\n');
  });

  group('Phase 1: Custom layouts, --verify, --fatal-warnings, pubspec safety', () {
    test(
      'supports custom assets_dir, output, gallery_output and multi-roots',
      () async {
        write('pubspec.yaml', '''
name: consumer
dependencies:
  flutter: {sdk: flutter}
lazy_asset_generator:
  assets_dir: [res, extra]
  output: lib/core/gen/app_assets.dart
  gallery_output: lib/core/gen/app_gallery.dart
  gallery: true
''');
        writeBytes('res/images/logo.png', _png(4, 2));
        write('extra/data/config.json', '{"ok":true}');

        expect(await run(), 0);
        final generated = file(
          'lib/core/gen/app_assets.dart',
        ).readAsStringSync();
        expect(generated, contains('static const res = AssetsRes();'));
        expect(generated, contains('static const extra = AssetsExtra();'));
        expect(generated, contains('"res/images/logo.png"'));
        expect(generated, contains('"extra/data/config.json"'));

        final gallery = file(
          'lib/core/gen/app_gallery.dart',
        ).readAsStringSync();
        expect(gallery, contains("import 'app_assets.dart' as gen;"));
        expect(gallery, contains('Assets.res.images.logo'));
      },
    );

    test(
      'rejects invalid assets_dir, output, gallery_output and collision_strategy',
      () {
        final cases = <String, String>{
          'traversal assets_dir': 'assets_dir: ../outside',
          'empty assets_dir list': 'assets_dir: []',
          'non-dart output': 'output: lib/gen/assets.txt',
          'traversal output': 'output: ../assets.dart',
          'same output and gallery_output':
              'output: lib/gen/a.dart\n  gallery_output: lib/gen/a.dart',
          'invalid collision_strategy': 'collision_strategy: overwrite',
        };
        for (final entry in cases.entries) {
          write(
            'pubspec.yaml',
            'name: consumer\nlazy_asset_generator:\n  ${entry.value}\n',
          );
          expect(
            () => StandaloneOptions.read(root.path),
            throwsA(isA<FormatException>()),
            reason: entry.key,
          );
        }
      },
    );

    test(
      'collision_strategy: keep_extension disambiguates sibling extensions',
      () async {
        write('pubspec.yaml', '''
name: consumer
lazy_asset_generator:
  collision_strategy: keep_extension
''');
        writeBytes('assets/images/logo.png', _png(2, 2));
        write(
          'assets/images/logo.svg',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"/>',
        );
        expect(await run(), 0);
        final out = file('lib/gen/assets.dart').readAsStringSync();
        expect(out, contains('String get logoPng'));
        expect(out, contains('String get logoSvg'));
      },
    );

    test(
      '--verify checks freshness without touching disk or timestamps',
      () async {
        write('assets/data/config.json', '{}');
        write('pubspec.yaml', '''
name: consumer
flutter:
  assets:
    - assets/data/
''');
        // Fails before initial generation and creates nothing.
        expect(await run(['--verify']), 1);
        expect(file('lib/gen/assets.dart').existsSync(), isFalse);

        // Generate, freeze mtime, verify passes without changing mtime.
        expect(await run(), 0);
        final out = file('lib/gen/assets.dart');
        out.setLastModifiedSync(DateTime.utc(2005));
        final stamp = out.lastModifiedSync();
        expect(await run(['--verify']), 0);
        expect(out.lastModifiedSync(), stamp);

        // Add a new asset -> verify fails and does NOT overwrite output.
        write('assets/data/extra.json', '{"a":1}');
        expect(await run(['--verify']), 1);
        expect(out.lastModifiedSync(), stamp);
        expect(out.readAsStringSync(), isNot(contains('extra')));

        // Cannot combine --verify with --sync-pubspec or --watch.
        expect(await run(['--verify', '--sync-pubspec']), 1);
        expect(await run(['--verify', '--watch']), 1);
      },
    );

    test(
      '--fatal-warnings fails on warnings and --format validates input',
      () async {
        write('assets/data/bad.json', '{');
        expect(await run(), 0);
        expect(await run(['--fatal-warnings']), 1);
        expect(await run(['--format=github']), 0);
        expect(await run(['--format=invalid']), 1);
      },
    );

    test(
      'detects broken pubspec entries, flavor/platform restrictions, and smart --dry-run sync',
      () async {
        writeBytes('assets/images/logo.png', _png(2, 2));
        write('assets/images/logo.psd', 'draft');
        writeBytes('assets/dev_only/banner.png', _png(2, 2));
        write('pubspec.yaml', '''
name: consumer
flutter:
  assets:
    - assets/missing_dir/
    - assets/deleted.png
    - packages/external/assets/ok.png
    - path: assets/dev_only/
      flavors: [dev]
      platforms: [android]
lazy_asset_generator:
  exclude: ['**.psd']
''');

        final checkProd = PubspecAssets.check(
          root.path,
          ['assets/images/logo.png', 'assets/dev_only/banner.png'],
          excluded: ['assets/images/logo.psd'],
          flavor: 'prod',
        )!;
        expect(checkProd.unavailableForTarget, ['assets/dev_only/banner.png']);
        expect(checkProd.syncEntries, ['assets/images/logo.png']);
        expect(
          checkProd.warnings.join('\n'),
          allOf(
            contains("directory 'assets/missing_dir/' does not exist"),
            contains("file 'assets/deleted.png' does not exist"),
            isNot(contains('packages/external')),
          ),
        );

        // Flavor mismatch fails --check with --flavor=prod
        expect(await run(['--check', '--flavor=prod']), 1);
        // Platform mismatch fails --check with --platform=ios
        expect(await run(['--check', '--platform=ios']), 1);

        // --sync-pubspec --dry-run leaves pubspec.yaml unchanged
        final beforeYaml = file('pubspec.yaml').readAsStringSync();
        expect(await run(['--sync-pubspec', '--dry-run']), 0);
        expect(file('pubspec.yaml').readAsStringSync(), beforeYaml);

        // Real --sync-pubspec adds exact file entry for mixed folder (not assets/images/)
        expect(await run(['--sync-pubspec']), 0);
        final afterYaml = file('pubspec.yaml').readAsStringSync();
        expect(afterYaml, contains('assets/images/logo.png'));
        expect(afterYaml, isNot(contains('- assets/images/\n')));
      },
    );
  });

  group('Phase 2: Fonts, Shaders, vector_graphics, and SVG hygiene', () {
    test(
      'generates AssetFonts, Assets.fonts, AssetShader, and AssetVec',
      () async {
        writeBytes('fonts/Inter-Regular.ttf', [0x00, 0x01, 0x00, 0x00, 0, 0]);
        write('assets/shaders/blur.frag', 'void main() {}');
        write('assets/vectors/badge.vec', 'vec');
        write(
          'assets/compiled/hero.svg',
          '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 10 10"/>',
        );
        write('pubspec.yaml', '''
name: consumer
dependencies:
  flutter: {sdk: flutter}
  vector_graphics: ^1.1.0
flutter:
  assets:
    - assets/vectors/
    - path: assets/compiled/
      transformers:
        - package: vector_graphics_compiler
  fonts:
    - family: Inter
      fonts:
        - asset: fonts/Inter-Regular.ttf
''');

        expect(await run(['--sync-pubspec']), 0);
        final out = file('lib/gen/assets.dart').readAsStringSync();
        expect(out, contains('abstract final class AssetFonts'));
        expect(out, contains('static const String inter = "Inter";'));
        expect(out, contains('static const fonts = AssetsFonts();'));
        expect(out, contains('class AssetShader'));
        expect(out, contains('AssetShader get blur'));
        expect(out, contains('class AssetVec extends AssetGraphic'));
        expect(out, contains('AssetVec get badge'));
        expect(out, contains('AssetVec get hero'));
        expect(
          out,
          contains(
            "import 'package:vector_graphics/vector_graphics.dart' as _vg;",
          ),
        );

        // Shader was synced under flutter: shaders:
        final yaml = file('pubspec.yaml').readAsStringSync();
        expect(yaml, contains('shaders:'));
        expect(yaml, contains('assets/shaders/blur.frag'));
        expect(await run(['--check']), 0);
      },
    );

    test('reports missing or invalid font files declared in pubspec.yaml', () {
      write('fonts/bad.ttf', 'not a font');
      write('pubspec.yaml', '''
name: consumer
flutter:
  fonts:
    - family: Broken
      fonts:
        - asset: fonts/missing.ttf
        - asset: fonts/bad.ttf
''');
      final check = PubspecAssets.check(root.path, const [])!;
      expect(
        check.warnings.join('\n'),
        allOf(
          contains("Broken pubspec.yaml font entry: file 'fonts/missing.ttf'"),
          contains('fonts/bad.ttf: invalid or unsupported font header'),
        ),
      );
    });

    test('inspects SVG hygiene without false positives on valid SVGs', () {
      final inspection = AssetInspection()
        ..inspect(
          'assets/icons/good.svg',
          utf8.encode(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><rect/></svg>',
          ),
        )
        ..inspect(
          'assets/icons/no_vb.svg',
          utf8.encode('<svg xmlns="http://www.w3.org/2000/svg"><rect/></svg>'),
        )
        ..inspect(
          'assets/icons/script.svg',
          utf8.encode(
            '<svg viewBox="0 0 10 10"><script>alert(1)</script></svg>',
          ),
        )
        ..inspect(
          'assets/icons/bitmap.svg',
          utf8.encode(
            '<svg viewBox="0 0 10 10"><image href="data:image/png;base64,AA=="/></svg>',
          ),
        )
        ..inspect('assets/icons/broken.svg', utf8.encode('<not-svg>'));

      final joined = inspection.warnings.join('\n');
      expect(joined, isNot(contains('good.svg')));
      expect(joined, contains('no_vb.svg: SVG is missing a viewBox'));
      expect(joined, contains('script.svg: SVG contains a <script> tag'));
      expect(joined, contains('bitmap.svg: SVG embeds a raster bitmap'));
      expect(joined, contains('broken.svg: invalid or malformed SVG'));
    });
  });

  group('Phase 3: Custom extension wrappers and implements interface', () {
    test(
      'generates, compiles, and runs custom wrappers and implements interface',
      () async {
        write('lib/custom_wrappers.dart', '''
class RiveAsset {
  const RiveAsset(this.path);
  final String path;
}

class AudioAsset {
  final String path;
  AudioAsset.fromPath(this.path);
}
''');
        write('assets/anims/hero.riv', 'RIVE');
        write('assets/audio/click.mp3', 'ID3');
        write('pubspec.yaml', '''
name: consumer
lazy_asset_generator:
  wrappers:
    .riv:
      type: RiveAsset
      import: ../custom_wrappers.dart
    .mp3:
      type: AudioAsset
      import: ../custom_wrappers.dart
      constructor: fromPath
      const: false
''');
        expect(await run(), 0);
        final out = file('lib/gen/assets.dart').readAsStringSync();
        expect(out, contains('AssetGroup<_w0.RiveAsset>'));
        expect(out, contains('const _w0.RiveAsset(AssetPaths.animsHero)'));
        expect(out, contains('_w0.AudioAsset.fromPath(AssetPaths.audioClick)'));

        write('lib/main.dart', '''
import 'gen/assets.dart';
void main() {
  final hero = Assets.anims.hero;
  assert(hero.path == 'assets/anims/hero.riv');
  assert(Assets.anims.find('hero')?.path == 'assets/anims/hero.riv');
  final click = Assets.audio.click;
  assert(click.path == 'assets/audio/click.mp3');
}
''');
        final result = await Process.run(Platform.resolvedExecutable, [
          '--enable-asserts',
          'lib/main.dart',
        ], workingDirectory: root.path);
        expect(result.exitCode, 0, reason: '${result.stderr}');
      },
    );

    test('emits implements clause on AssetGraphic when configured', () async {
      writeBytes('assets/images/logo.png', _png(2, 2));
      write('pubspec.yaml', '''
name: consumer
dependencies:
  flutter: {sdk: flutter}
lazy_asset_generator:
  implements:
    type: DesignAsset
    import: package:consumer/design_asset.dart
''');
      expect(await run(), 0);
      final out = file('lib/gen/assets.dart').readAsStringSync();
      expect(
        out,
        contains("import 'package:consumer/design_asset.dart' as _i0;"),
      );
      expect(
        out,
        contains('abstract class AssetGraphic implements _i0.DesignAsset'),
      );
    });

    test('rejects invalid wrapper and implements configurations', () async {
      final invalidConfigs = <String, String>{
        'bad extension':
            'wrappers:\n    "bad ext": {type: Foo, import: a.dart}',
        'duplicate extension':
            'wrappers:\n    .RIV: {type: Foo, import: a.dart}\n    riv: {type: Bar, import: b.dart}',
        'lowercase type': 'wrappers:\n    .riv: {type: foo, import: a.dart}',
        'unsafe import':
            'wrappers:\n    .riv: {type: Foo, import: "a.dart; evil"}',
        'invalid constructor':
            'wrappers:\n    .riv: {type: Foo, import: a.dart, constructor: class}',
        'non-bool const':
            'wrappers:\n    .riv: {type: Foo, import: a.dart, const: "yes"}',
        'invalid implements type':
            'implements:\n    type: badName\n    import: a.dart',
        'unsafe implements import':
            'implements:\n    type: GoodName\n    import: "a\'b.dart"',
      };
      for (final entry in invalidConfigs.entries) {
        write(
          'pubspec.yaml',
          'name: consumer\nlazy_asset_generator:\n  ${entry.value}\n',
        );
        expect(
          () => StandaloneOptions.read(root.path),
          throwsA(isA<FormatException>()),
          reason: entry.key,
        );
      }

      // Non-const wrapper cannot be used in an enum
      write('assets/audio/click.mp3', 'ID3');
      write('pubspec.yaml', '''
name: consumer
lazy_asset_generator:
  wrappers:
    .mp3:
      type: AudioAsset
      import: ../audio.dart
      const: false
  enums:
    audio: Sound
''');
      expect(await run(), 1);
    });
  });

  group(
    'Phase 4: SHA-256 hashes, manifest, dimension/size budgets, and --audit',
    () {
      test('sha256Hex matches official NIST test vectors', () {
        expect(
          sha256Hex(utf8.encode('')),
          'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
        );
        expect(
          sha256Hex(utf8.encode('abc')),
          'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
        );
        expect(
          sha256Hex(
            utf8.encode(
              'abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq',
            ),
          ),
          '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
        );
      });

      test(
        'generates AssetHashes and deterministic asset_manifest.json',
        () async {
          write('assets/data/config.json', '{"n":1}');
          writeBytes('assets/images/logo.png', _png(4, 2));
          writeBytes('assets/images/2.0x/logo.png', _png(8, 4));
          write('pubspec.yaml', '''
name: consumer
dependencies:
  flutter: {sdk: flutter}
lazy_asset_generator:
  hashes: true
  manifest: true
''');
          expect(await run(), 0);
          final out = file('lib/gen/assets.dart').readAsStringSync();
          expect(out, contains('abstract final class AssetHashes'));
          expect(out, contains('extension AssetHashMetadata on AssetGraphic'));
          final expectedShort = sha256Hex(
            utf8.encode('{"n":1}'),
          ).substring(0, 12);
          expect(out, contains('static const dataConfig = "$expectedShort";'));

          final manifest =
              jsonDecode(file('asset_manifest.json').readAsStringSync())
                  as Map<String, dynamic>;
          expect(manifest['assets/data/config.json']['hash'], expectedShort);
          expect(manifest['assets/images/logo.png']['width'], 4);
          expect(manifest['assets/images/logo.png']['height'], 2);
          expect(
            manifest['assets/images/logo.png']['variants']['2.0x']['width'],
            8,
          );
        },
      );

      test('enforces maxImageDimensions and maxAssetSizeKB budgets', () {
        final inspection =
            AssetInspection(maxImageDimensions: 4, maxAssetSizeKB: 1)
              ..inspect('assets/images/ok.png', _png(4, 4))
              ..inspect('assets/images/huge.png', _png(5, 4))
              ..inspect('assets/data/big.bin', Uint8List(1025));

        final warnings = inspection.warnings.join('\n');
        expect(warnings, isNot(contains('ok.png')));
        expect(warnings, contains('huge.png is 5 × 4 px and exceeds the 4 px'));
        expect(
          warnings,
          contains('big.bin is 1025 bytes and exceeds the 1 KiB asset limit'),
        );
      });

      test(
        '--audit detects duplicates, unused assets, and dynamic uncertain lookups',
        () async {
          final samePng = _png(6, 6);
          writeBytes('assets/images/used.png', samePng);
          writeBytes('assets/images/dup_copy.png', samePng);
          write('assets/data/unused.json', '{"dead":true}');
          write('lib/main.dart', 'final x = Assets.images.used;');

          final configs = AnnotationParser.project(root.path);
          final report = AssetAuditor.audit(root.path, configs);
          expect(report.duplicates, [
            ['assets/images/dup_copy.png', 'assets/images/used.png'],
          ]);
          expect(report.duplicateWastedBytes, samePng.length);
          expect(report.unusedAssets, [
            'assets/data/unused.json',
            'assets/images/dup_copy.png',
          ]);
          expect(await run(['--audit']), 0);
          expect(await run(['--audit', '--fatal-warnings']), 1);
          expect(await run(['--audit', '--format=json']), 0);

          // When lib/ uses dynamic lookup, non-direct assets are marked uncertain.
          write('lib/main.dart', "final x = Assets.images.find(key);");
          final dynamicReport = AssetAuditor.audit(root.path, configs);
          expect(dynamicReport.unusedAssets, isEmpty);
          expect(dynamicReport.uncertainAssets, isNotEmpty);
        },
      );
    },
  );

  group('Phase 5: Monorepo workspace support', () {
    test(
      'resolves workspace members and runs generate and --verify across packages',
      () async {
        write('pubspec.yaml', '''
name: monorepo
workspace:
  - apps/mobile
  - packages/*
''');
        write('apps/mobile/pubspec.yaml', 'name: mobile\n');
        write('apps/mobile/lib/main.dart', '');
        write('apps/mobile/assets/data/app.json', '{}');

        write('packages/design/pubspec.yaml', '''
name: design
lazy_asset_generator:
  package: true
''');
        write('packages/design/lib/design.dart', '');
        writeBytes('packages/design/assets/images/icon.png', _png(2, 2));

        final members = WorkspaceResolver.resolvePackages(root.path);
        expect(members, hasLength(2));

        expect(await run(['--workspace']), 0);
        expect(file('apps/mobile/lib/gen/assets.dart').existsSync(), isTrue);
        expect(
          file('packages/design/lib/gen/assets.dart').readAsStringSync(),
          contains('packages/design/assets/images/icon.png'),
        );
        expect(await run(['--workspace', '--verify']), 0);
      },
    );
  });

  group('Phase 6: Image variant generation and optimization CLI', () {
    test(
      '--generate-variants downscales 3.0x to 2.0x and 1.0x cleanly',
      () async {
        writeBytes('assets/images/3.0x/hero.png', _png(30, 15));

        // Dry run creates nothing
        expect(await run(['--generate-variants', '--dry-run']), 0);
        expect(file('assets/images/2.0x/hero.png').existsSync(), isFalse);
        expect(file('assets/images/hero.png').existsSync(), isFalse);

        // Real run creates 2.0x (20x10) and 1.0x (10x5)
        expect(await run(['--generate-variants']), 0);
        final img2x = img.decodePng(
          file('assets/images/2.0x/hero.png').readAsBytesSync(),
        )!;
        final img1x = img.decodePng(
          file('assets/images/hero.png').readAsBytesSync(),
        )!;
        expect((img2x.width, img2x.height), (20, 10));
        expect((img1x.width, img1x.height), (10, 5));

        // AssetInspection sees zero variant dimension warnings now!
        final check = AssetInspection()
          ..inspect(
            'assets/images/hero.png',
            file('assets/images/hero.png').readAsBytesSync(),
          )
          ..inspect(
            'assets/images/2.0x/hero.png',
            file('assets/images/2.0x/hero.png').readAsBytesSync(),
          )
          ..inspect(
            'assets/images/3.0x/hero.png',
            file('assets/images/3.0x/hero.png').readAsBytesSync(),
          )
          ..finish([
            'assets/images/hero.png',
            'assets/images/2.0x/hero.png',
            'assets/images/3.0x/hero.png',
          ]);
        expect(check.warnings, isEmpty);
      },
    );

    test(
      '--optimize reports savings in dry-run and shrinks with --replace',
      () async {
        // Write an uncompressed (level: 0) PNG that level: 9 shrinks dramatically.
        final uncompressed = _png(64, 64, level: 0);
        writeBytes('assets/images/heavy.png', uncompressed);

        final dry = ImageTools.optimizeImages(
          root.path,
          dryRun: true,
          replace: false,
        );
        expect(dry.optimizedFiles, 1);
        expect(dry.bytesSaved, greaterThan(0));
        expect(
          file('assets/images/heavy.png').lengthSync(),
          uncompressed.length,
        );

        expect(await run(['--optimize', '--replace']), 0);
        expect(
          file('assets/images/heavy.png').lengthSync(),
          lessThan(uncompressed.length),
        );
      },
    );
  });

  group('Real-world error and adversarial scenarios', () {
    test(
      'rejects missing/empty flag values and invalid flag combinations',
      () async {
        write('assets/data/a.json', '{}');
        final badInvocations = <List<String>>[
          ['--flavor'],
          ['--platform'],
          ['--format'],
          ['--path='],
          ['--flavor='],
          ['--platform='],
          ['--format='],
          ['--audit', '--watch'],
          ['--verify', '--generate-variants'],
          ['--verify', '--optimize'],
        ];
        for (final args in badInvocations) {
          expect(
            await CliRunner().run(['--path', root.path, ...args]),
            1,
            reason: 'args: $args',
          );
        }
        expect(await CliRunner().run(['--path']), 1);
      },
    );

    test(
      'handles binary files at output path and non-UTF8 files in lib/ and assets/',
      () async {
        write('assets/data/config.json', '{}');
        final binaryBytes = [0xff, 0xfe, 0x00, 0x01, 0x80];
        writeBytes('lib/gen/assets.dart', binaryBytes);
        expect(await run(), 1);
        expect(file('lib/gen/assets.dart').readAsBytesSync(), binaryBytes);
        file('lib/gen/assets.dart').deleteSync();

        writeBytes('lib/bad_encoding.dart', [0xff, 0xfe, 0xfd]);
        expect(await run(['--audit']), 0);

        writeBytes('assets/icons/bad_utf8.svg', [0xff, 0xfe, 0x80]);
        expect(await run(), 0);
        expect(await run(['--fatal-warnings']), 1);
      },
    );

    test(
      'corrupt images and symlink targets do not crash --generate-variants or --optimize',
      () async {
        writeBytes('assets/images/3.0x/corrupt.png', [
          137,
          80,
          78,
          71,
          0,
          1,
          2,
        ]);
        writeBytes('assets/images/3.0x/valid.png', _png(30, 15));

        final outside = File(p.join(root.path, 'outside_target.png'))
          ..writeAsBytesSync([1, 2, 3]);
        Link(
          p.join(root.path, 'assets', 'images', 'valid.png'),
        ).createSync(outside.path);

        expect(await run(['--generate-variants', '--overwrite']), 0);
        expect(outside.readAsBytesSync(), [1, 2, 3]);
        expect(file('assets/images/2.0x/valid.png').existsSync(), isTrue);

        expect(await run(['--optimize', '--replace']), 0);
      },
    );

    test(
      'rejects invalid hashes, manifest, dimension/size limits, wrappers, implements, brands, and colliding fonts',
      () async {
        final invalidOptionCases = <String, String>{
          'invalid hashes value': 'hashes: md5',
          'non-json manifest': 'manifest: asset_manifest.txt',
          'traversal manifest': 'manifest: ../escape.json',
          'zero maxImageDimensions': 'maxImageDimensions: 0',
          'negative maxImageDimensions': 'maxImageDimensions: -4',
          'zero maxAssetSizeKB': 'maxAssetSizeKB: 0',
          'negative maxAssetSizeKB': 'maxAssetSizeKB: -2',
          'non-map wrappers': 'wrappers: [RiveAsset]',
          'non-map wrapper value': 'wrappers:\n    .riv: RiveAsset',
          'unknown wrapper key':
              'wrappers:\n    .riv: {type: RiveAsset, import: a.dart, extra: true}',
          'non-map implements': 'implements: MyAsset',
          'unknown implements key':
              'implements: {type: MyAsset, import: a.dart, extra: true}',
        };
        for (final entry in invalidOptionCases.entries) {
          write(
            'pubspec.yaml',
            'name: consumer\nlazy_asset_generator:\n  ${entry.value}\n',
          );
          expect(
            () => StandaloneOptions.read(root.path),
            throwsA(isA<FormatException>()),
            reason: entry.key,
          );
        }

        expect(
          () => AssetInspection(maxImageDimensions: 0),
          throwsA(isA<FormatException>()),
        );
        expect(
          () => AssetInspection(maxAssetSizeKB: -1),
          throwsA(isA<FormatException>()),
        );

        write('assets/data/a.json', '{}');
        write(
          'pubspec.yaml',
          'name: consumer\nlazy_asset_generator:\n  manifest: true\n',
        );
        final outsideManifest = File(p.join(root.path, 'outside.json'))
          ..writeAsStringSync('{"keep":true}');
        Link(
          p.join(root.path, 'asset_manifest.json'),
        ).createSync(outsideManifest.path);
        expect(await run(), 1);
        expect(outsideManifest.readAsStringSync(), '{"keep":true}');
        Link(p.join(root.path, 'asset_manifest.json')).deleteSync();

        write('assets/brands/default/sound.mp3', 'ID3');
        write('pubspec.yaml', '''
name: consumer
lazy_asset_generator:
  brands: true
  wrappers:
    .mp3:
      type: AudioAsset
      import: ../audio.dart
      const: false
''');
        expect(await run(), 1);

        write('pubspec.yaml', '''
name: consumer
dependencies:
  flutter: {sdk: flutter}
flutter:
  fonts:
    - family: Open Sans
      fonts: []
    - family: open_sans
      fonts: []
''');
        expect(await run(), 1);
      },
    );

    test(
      'reports absolute or traversing pubspec asset entries safely without probing outside root',
      () {
        write('pubspec.yaml', '''
name: consumer
flutter:
  assets:
    - /etc/passwd
    - ../outside_dir/
''');
        final check = PubspecAssets.check(root.path, const [])!;
        expect(
          check.warnings.join('\n'),
          allOf(
            contains("'/etc/passwd' must be a relative path"),
            contains("'../outside_dir/' must be a relative path"),
          ),
        );
      },
    );

    test(
      'workspace rejects missing pubspec, missing workspace key, invalid YAML, traversal, and propagates member errors',
      () async {
        write('pubspec.yaml', 'name: mono\n');
        expect(await run(['--workspace']), 1);

        write('pubspec.yaml', 'name: mono\nworkspace: [unclosed\n');
        expect(await run(['--workspace']), 1);

        for (final badEntry in ['../escape', '/tmp/other']) {
          write('pubspec.yaml', 'name: mono\nworkspace:\n  - $badEntry\n');
          expect(
            () => WorkspaceResolver.resolvePackages(root.path),
            throwsA(isA<FormatException>()),
            reason: badEntry,
          );
          expect(await run(['--workspace']), 1, reason: badEntry);
        }

        write(
          'pubspec.yaml',
          'name: mono\nworkspace:\n  - packages/good\n  - packages/bad\n',
        );
        write('packages/good/pubspec.yaml', 'name: good\n');
        write('packages/good/lib/good.dart', '');
        write('packages/good/assets/data/ok.json', '{}');

        write(
          'packages/bad/pubspec.yaml',
          'name: bad\nlazy_asset_generator:\n  unknown_key: true\n',
        );
        write('packages/bad/lib/bad.dart', '');
        write('packages/bad/assets/data/a.json', '{}');

        expect(await run(['--workspace']), 1);
        expect(file('packages/good/lib/gen/assets.dart').existsSync(), isTrue);
      },
    );
  });
}
