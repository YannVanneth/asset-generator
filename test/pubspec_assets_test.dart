import 'dart:io';

import 'package:lazy_asset_generator/src/pubspec/pubspec_assets.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

String _project(String pubspec) {
  final dir = Directory.systemTemp.createTempSync('pubspec_assets_');
  addTearDown(() => dir.deleteSync(recursive: true));
  File(p.join(dir.path, 'pubspec.yaml')).writeAsStringSync(pubspec);
  return dir.path;
}

const _assets = [
  'assets/data/config.json',
  'assets/images/2.0x/logo.png',
  'assets/images/logo.png',
  'assets/images/marketing/banner.png',
];

void main() {
  group('PubspecAssets.check', () {
    test('lists each undeclared directory once, sorted', () {
      final root = _project('''
name: app
flutter:
  assets:
    - assets/data/
''');
      final result = PubspecAssets.check(root, _assets)!;
      expect(result.missingDirectories, [
        'assets/images/',
        'assets/images/marketing/',
      ]);
      expect(result.isComplete, isFalse);
    });

    test('does not require resolution-variant directories', () {
      final root = _project('''
name: app
flutter:
  assets:
    - assets/data/
    - assets/images/
    - assets/images/marketing/
''');
      expect(PubspecAssets.check(root, _assets)!.isComplete, isTrue);
    });

    test('accepts exact files and flavor map entries', () {
      final root = _project('''
name: app
flutter:
  assets:
    - ./assets/data/config.json
    - path: assets/images/
      flavors: [prod]
    - assets/images/marketing/banner.png
''');
      expect(PubspecAssets.check(root, _assets)!.isComplete, isTrue);
    });

    test('treats a flutter sdk dependency as a Flutter project', () {
      final root = _project('''
name: app
dependencies:
  flutter:
    sdk: flutter
''');
      expect(
        PubspecAssets.check(root, _assets)!.missingDirectories,
        hasLength(3),
      );
    });

    test('skips projects that are not Flutter projects', () {
      final root = _project('''
name: tool
dependencies:
  path: ^1.9.0
''');
      expect(PubspecAssets.check(root, _assets), isNull);
    });

    test('skips projects without a pubspec', () {
      final dir = Directory.systemTemp.createTempSync('no_pubspec_');
      addTearDown(() => dir.deleteSync(recursive: true));
      expect(PubspecAssets.check(dir.path, _assets), isNull);
    });

    test('reports an unparsable pubspec as a FormatException', () {
      final root = _project('name: app\nflutter: [unclosed\n');
      expect(
        () => PubspecAssets.check(root, _assets),
        throwsA(isA<FormatException>()),
      );
    });

    test('handles a non-map pubspec root in check and addDeclarations', () {
      final root = _project('- not\n- a\n- map\n');
      expect(PubspecAssets.check(root, _assets), isNull);
      expect(
        () => PubspecAssets.addDeclarations(p.join(root, 'pubspec.yaml'), [
          'assets/images/',
        ]),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('not a YAML map'),
          ),
        ),
      );
    });
  });
}
