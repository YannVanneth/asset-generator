import 'package:lazy_asset_generator/lazy_asset_generator.dart';

part 'asset_manager.g.dart';

@GenerateAssets(
  folders: ['images', 'icons', 'data'],
  recursive: true,
  exclude: ['images/drafts/**', '**.psd'],
  maxImageSizeKB: 500,
)
class AssetManager extends _AssetManagerContext {}
