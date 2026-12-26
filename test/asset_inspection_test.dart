import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:image/image.dart' as image;
import 'package:lazy_asset_generator/src/ffi/native_bindings.dart';
import 'package:lazy_asset_generator/src/generator/asset_inspection.dart';
import 'package:lazy_asset_generator/src/generator/dart_asset_generator.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Uint8List png(int size) =>
    image.encodePng(image.Image(width: size, height: size));

void main() {
  test('reports malformed and empty content without losing accessors', () {
    final check = AssetInspection()
      ..inspect('a.json', utf8.encode('!'))
      ..inspect('b.json', utf8.encode('{\n  "x": }'))
      ..inspect('bad.json', Uint8List.fromList([255]))
      ..inspect('empty.png', Uint8List(0))
      ..inspect('bad.png', Uint8List.fromList([137, 80, 78, 71]))
      ..inspect('wrong.jpg', png(2))
      ..inspect('valid.json', utf8.encode('{"value": 42}'));
    final issues = check.warnings.join('\n');
    expect(issues, contains('a.json: invalid JSON at line 1, column 1'));
    expect(issues, contains('b.json: invalid JSON at line 2, column 8'));
    expect(issues, contains('bad.json: invalid JSON'));
    expect(issues, contains('empty.png is empty'));
    expect(issues, contains('bad.png: invalid'));
    expect(issues, contains('wrong.jpg contains PNG'));
    expect(check.warnings, hasLength(6));
  });

  test('supports common image formats with uppercase extensions', () {
    final sample = image.Image(width: 5, height: 3);
    final files = {
      'a.PNG': image.encodePng(sample),
      'b.JPEG': image.encodeJpg(sample),
      'c.GIF': image.encodeGif(sample),
      'd.bmp': image.encodeBmp(sample),
      'e.webp': base64Decode(
        'UklGRiIAAABXRUJQVlA4IBYAAAAwAQCdASoBAAEADsD+JaQAA3AAAAAA',
      ),
    };
    final check = AssetInspection();
    files.forEach(check.inspect);
    check.finish(files.keys);
    expect(check.warnings, isEmpty);
    for (final key in files.keys) {
      expect(
        check.documentation[key],
        contains(key == 'e.webp' ? '1 × 1 px' : '5 × 3 px'),
      );
    }
  });

  test(
    'variants are deterministic and only checked against an existing base',
    () {
      final files = {
        'assets/images/3.0x/logo.png': png(5),
        'assets/images/1.5x/logo.png': png(3),
        'assets/images/logo.png': png(2),
        'assets/images/2x/only.png': png(2),
      };
      final check = AssetInspection();
      files.forEach(check.inspect);
      check.finish(files.keys);
      expect(check.warnings.single, contains('Expected 6 × 6 px'));
      expect(
        check.documentation['assets/images/logo.png'],
        contains('Variants: 1.5x, 3.0x'),
      );
      expect(
        check.documentation['assets/images/only.png'],
        contains('Variants: 2x'),
      );
      expect(
        check.documentation['assets/images/only.png'],
        isNot(contains('px')),
      );
    },
  );

  test(
    'documentation cannot introduce additional lines or dartdoc directives',
    () {
      const path = 'assets/images/a\n{@macro test}.png';
      final docs = AssetInspection()..finish([path]);
      expect(docs.documentation[path], isNot(contains('\n')));
      expect(docs.documentation[path], isNot(contains('{@')));
    },
  );

  test('both renderers preserve timestamps and refresh on content changes', () {
    final root = Directory.systemTemp.createTempSync('inspection_');
    addTearDown(() => root.deleteSync(recursive: true));
    final logo = File(p.join(root.path, 'assets', 'images', 'logo.png'))
      ..createSync(recursive: true)
      ..writeAsBytesSync(png(1));
    File(p.join(logo.parent.path, 'ignored.png')).createSync();
    const config = AssetConfig(
      targetFilePath: 'lib/images.dart',
      outputFilePath: 'lib/images.g.dart',
      className: 'Images',
      folders: ['images'],
      recursive: true,
      exclude: ['images/ignored.png'],
    );
    final engine = NativeAssetEngine();
    final batch = AssetBatch();
    String generate(bool dart) => engine.generate(
      projectRoot: root.path,
      config: config,
      forceDart: dart,
      batch: batch,
    );
    final original = generate(false);
    expect(original, contains('/// `assets/images/logo.png` · 1 × 1 px'));
    expect(original, isNot(contains('ignored.png')));
    final output = File(p.join(root.path, config.outputFilePath));
    output.setLastModifiedSync(DateTime.utc(2000));
    final date = output.lastModifiedSync();
    expect(generate(true), original);
    expect(output.lastModifiedSync(), date);
    logo.writeAsBytesSync(png(3));
    expect(generate(true), contains('3 × 3 px'));
    expect(generate(false), output.readAsStringSync());
    expect(batch.warnings, isEmpty);
  });

  test('rejects non-positive maxImageSizeKB values', () {
    for (final limit in [0, -1, -100]) {
      expect(
        () => AssetInspection(maxImageSizeKB: limit),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('maxImageSizeKB'),
          ),
        ),
      );
    }
  });
}
