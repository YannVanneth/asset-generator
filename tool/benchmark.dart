import 'dart:io';

import 'package:lazy_asset_generator/src/ffi/native_bindings.dart';
import 'package:lazy_asset_generator/src/generator/dart_asset_generator.dart';
import 'package:lazy_asset_generator/src/parser/annotation_parser.dart';

void main() {
  final engine = NativeAssetEngine();
  final root = Directory.systemTemp.createTempSync('lazy_benchmark_');
  final path = root.path;
  final images = Directory('$path/assets/images')..createSync(recursive: true);
  final logo = File(
    'example/assets/images/marketing/banner.png',
  ).readAsBytesSync();
  final yaml = File('$path/pubspec.yaml');
  Directory('$path/lib').createSync();
  stdout.writeln('${Platform.operatingSystem} / Dart ${Platform.version}');
  stdout.writeln(
    'count mode first_ms warm_median_ms warm_p95_ms generated_bytes',
  );
  try {
    var created = 0;
    for (final count in [100, 1000, 10000]) {
      while (created < count) {
        File('${images.path}/item_${created++}.png').writeAsBytesSync(logo);
      }
      for (final mode in ['dart', 'rust', 'standalone', 'minimal']) {
        if (mode == 'rust' && !engine.isAvailable) {
          throw StateError('Missing native renderer: ${engine.loadError}');
        }
        yaml.writeAsStringSync(
          'name: bench\ndependencies:\n  flutter: {sdk: flutter}\nlazy_asset_generator:\n  metadata: ${mode != 'minimal'}\n',
        );
        final config = mode == 'dart' || mode == 'rust'
            ? const AssetConfig(
                targetFilePath: 'lib/a.dart',
                outputFilePath: 'lib/a.g.dart',
                className: 'Manager',
                folders: ['images'],
                recursive: true,
              )
            : AnnotationParser.project(path).single;
        final output = File('$path/${config.outputFilePath}');
        if (output.existsSync()) output.deleteSync();
        final cache = AssetScanCache();
        double timed() {
          final timer = Stopwatch()..start();
          engine.generate(
            projectRoot: path,
            config: config,
            forceDart: mode == 'dart',
            batch: AssetBatch(cache: cache),
          );
          return timer.elapsedMicroseconds / 1000;
        }

        final first = timed();
        output.setLastModifiedSync(DateTime.utc(2000));
        final previous = output.lastModifiedSync();
        final times = List.generate(20, (_) => timed())..sort();
        if (previous != output.lastModifiedSync()) {
          throw StateError('Unnecessary write');
        }
        stdout.writeln(
          '$count $mode $first ${(times[9] + times[10]) / 2} ${times[18]} ${output.lengthSync()}',
        );
      }
    }
  } finally {
    root.deleteSync(recursive: true);
  }
}
