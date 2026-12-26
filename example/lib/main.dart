import 'dart:convert';
import 'dart:io';

import 'asset_manager.dart';

/// Runnable Dart example for `lazy_asset_generator` 1.10.0.
///
/// In a Flutter app without `@GenerateAssets`, run:
///   `dart run lazy_asset_generator --watch --sync-pubspec`
/// and import `lib/gen/assets.dart` for zero-boilerplate callable widgets:
///
/// ```dart
/// Assets.images.marketing.banner(width: 120);
/// Assets.icons.home(size: 24);
/// const AssetImage(AssetPaths.imagesMarketingBanner);
/// final config = await Assets.load.json(Assets.data.config);
/// ```
void main() {
  final assets = AssetManager();
  stdout.writeln(assets.images.marketing.banner);
  stdout.writeln(assets.icons.home);
  stdout.writeln(assets.data.config);
  stdout.writeln('${assets.images.values.length} image asset(s)');

  final config = jsonDecode(File(assets.data.config).readAsStringSync());
  stdout.writeln('Loaded config: $config');
}
