# Example

This example demonstrates recursive generation across multiple asset folders.
Use Dart 3.8 or later. The included banner is a small PNG fixture.

`assets/images/marketing/2.0x/banner.png` is a resolution variant: it shares
the `banner` accessor instead of creating a group of its own.

The example declares its folders under `flutter: assets:` in `pubspec.yaml`.
In your own app, `dart run lazy_asset_generator --sync-pubspec` writes those
entries for you.

From the repository root, run:

```bash
cd example
dart pub get
dart run lazy_asset_generator   # or: dart run build_runner build
dart run lib/main.dart
```

The generated API includes:

```dart
AssetManager().images.marketing.banner;
AssetManager().data.config;
AssetManager().images.values; // every image path, variants folded in
```

## Standalone Flutter example

In a Flutter app without annotated managers, copy this example’s asset folders
and run `dart run lazy_asset_generator --sync-pubspec`. In `lib/main.dart`,
import `gen/assets.dart` to use `Assets.images.marketing.banner(width: 120)`
and `await Assets.load.json(Assets.data.config)`. The existing example above
continues to exercise the annotation-based workflow.
