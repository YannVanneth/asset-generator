# Example (v1.10.0)

This example demonstrates `lazy_asset_generator` 1.10.0 with recursive asset
folders, resolution-aware variants, exclusion globs, SVG hygiene, JSON
validation, and image size budgets. Requires Dart 3.8 or later.

- `assets/images/marketing/2.0x/banner.png` folds into `banner` instead of
  creating a separate `2.0x` group.
- `assets/images/drafts/mockup.psd` is skipped via
  `exclude: ['images/drafts/**', '**.psd']`.
- `assets/icons/home.svg` includes a valid `viewBox` and passes SVG inspection.
- `assets/data/config.json` is validated as UTF-8 JSON during generation.

## Run the annotation-based example

From the repository root:

```bash
cd example
dart pub get
dart run lazy_asset_generator            # or: dart run build_runner build
dart run lazy_asset_generator --check    # verify pubspec.yaml coverage
dart run lazy_asset_generator --audit    # check duplicates, unused assets & sizes
dart run lib/main.dart
```

Generated accessors:

```dart
final assets = AssetManager();
assets.images.marketing.banner; // 'assets/images/marketing/banner.png'
assets.icons.home;              // 'assets/icons/home.svg'
assets.data.config;             // 'assets/data/config.json'
assets.images.values;           // all included image paths, variants folded in
```

## Standalone Flutter workflow (recommended for new apps)

In a Flutter app without `@GenerateAssets` managers, put `lazy_asset_generator`
under `dev_dependencies` and run:

```bash
dart run lazy_asset_generator --watch --sync-pubspec
```

Import `lib/gen/assets.dart` directly (zero runtime dependency):

```dart
import 'package:flutter/material.dart';
import 'gen/assets.dart';

Widget buildBanner(BuildContext context) => Column(
  children: [
    Assets.images.marketing.banner(width: 120),
    Assets.images.marketing.banner.thumbnail(64),
    Assets.icons.home(), // AssetSvg when flutter_svg is in pubspec.yaml
  ],
);
```

Useful 1.10.0 CLI flags for CI & asset maintenance:

```bash
dart run lazy_asset_generator --verify                  # read-only CI freshness check
dart run lazy_asset_generator --fatal-warnings          # fail CI on any warning
dart run lazy_asset_generator --audit                   # duplicates, unused & folder sizes
dart run lazy_asset_generator --workspace               # Dart Pub Workspace monorepos
dart run lazy_asset_generator --generate-variants       # downscale 3.0x/ -> 2.0x/ & 1.0x
dart run lazy_asset_generator --optimize --replace      # compress PNG/JPEG assets
```
