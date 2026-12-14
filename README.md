# Lazy Asset Generator

A Dart code generator for Flutter asset paths. It turns files under `assets/`
into typed string accessors with IDE autocomplete, so asset names are checked
at compile time.

```dart
final assets = AssetManager();
Image.asset(assets.images.marketing.banner);
```

The generator supports any file format, including images, SVGs, JSON, fonts,
audio, video, animations, and documents. It ignores hidden files and directories,
sorts output deterministically, and reports naming collisions instead of
silently overwriting accessors. Annotation imports are safe for Flutter mobile,
web, and desktop applications.

## Requirements

Dart 3.8 or later, or a Flutter SDK that includes Dart 3.8 or later.

## Installation

Add the annotation package as a dependency and `build_runner` as a development
dependency:

```yaml
dependencies:
  lazy_asset_generator: ^1.9.0

dev_dependencies:
  build_runner: ^2.8.0
```

Run `flutter pub get` for a Flutter project, or `dart pub get` for a Dart project.

## Quick start

### 1. Add assets

For this example, create these files:

```text
assets/
  images/
    logo.png
    2.0x/
      logo.png
    marketing/
      banner.png
  data/
    config.json
```

Flutter only bundles assets declared under `flutter: assets:` in
`pubspec.yaml`. You don't have to write those entries yourself: the CLI
reports undeclared folders after every run, and `--sync-pubspec` adds them
(see [Keeping pubspec.yaml in sync](#keeping-pubspecyaml-in-sync)).

### 2. Create an asset manager

Create `lib/asset_manager.dart`:

```dart
import 'package:lazy_asset_generator/lazy_asset_generator.dart';

part 'asset_manager.g.dart';

@GenerateAssets(folders: ['images', 'data'], recursive: true)
class AssetManager extends _AssetManagerContext {}
```

Use one annotated manager per Dart library. Put additional managers in separate
libraries.

### 3. Generate the accessors

#### Instant Standalone CLI (Recommended)

Generate your asset accessors in milliseconds (< 5ms) without waiting for `build_runner`:

```bash
dart run lazy_asset_generator
```

For continuous, automatic regeneration whenever assets or managers are added, renamed, or deleted:

```bash
dart run lazy_asset_generator --watch
```

Add `--sync-pubspec` to either command to declare new asset folders in
`pubspec.yaml` as well:

```bash
dart run lazy_asset_generator --watch --sync-pubspec
```

> **Performance & Portability**: Powered by a native Rust engine via Dart FFI with native OS file events. If the native binary is not present and Cargo is not installed, it automatically and seamlessly falls back to the pure Dart generator with zero configuration.

#### Using `build_runner` (Alternative)

If your project already runs `build_runner` for other code generators:

```bash
dart run build_runner build --delete-conflicting-outputs
```

Or for watch mode:

```bash
dart run build_runner watch
```

### 4. Use the generated paths

```dart
final assets = AssetManager();

Image.asset(assets.images.logo);
Image.asset(assets.images.marketing.banner);
final configPath = assets.data.config;
```

Accessors return `String` paths, so they work with `Image.asset`, SVG packages,
asset bundle loaders, audio players, and other APIs that accept asset paths.

Every group also has a `values` list holding the full path of each asset in
that group and its subgroups, sorted. Use it to warm the image cache at startup
or to check in a test that every generated path is bundled:

```dart
for (final path in assets.images.values) {
  await precacheImage(AssetImage(path), context);
}

// assets.images.marketing.values holds only the marketing/ subfolder.
```

## Configuration

| Option | Default | Behavior |
| --- | --- | --- |
| `folder` | `''` | Scan one relative directory under `assets/`. |
| `folders` | `[]` | Scan multiple relative directories; cannot be combined with `folder`. |
| `recursive` | `false` | Include nested files and generate groups matching their directory structure. |
| `className` | Annotated class name | Override the name used in `_<Name>Context`. |

For one folder:

```dart
@GenerateAssets(folder: 'images')
class AssetManager extends _AssetManagerContext {}
```

To discover folders automatically:

```dart
@GenerateAssets(recursive: true)
class AssetManager extends _AssetManagerContext {}
```

Automatic discovery groups visible directories immediately under `assets/`.
Without recursion, only roots with top-level files are included. With recursion,
roots containing only nested files are included too. Files directly under
`assets/` are not generated.

To override the context name, extend the corresponding generated context:

```dart
@GenerateAssets(folder: 'images', className: 'AppAssets')
class AssetManager extends _AppAssetsContext {}
```

Nested relative folders such as `images/marketing`, Windows separators, and
trailing slashes are supported. Absolute paths, `.` or `..` segments, and glob
patterns are rejected. Empty configured roots and empty entries in `folders`
produce generation errors.

## Keeping pubspec.yaml in sync

A file Flutter doesn't bundle fails at runtime with "Unable to load asset",
even though its accessor compiles. After generating, the CLI compares every
generated path with `flutter: assets:` and lists the folders that are missing:

```text
[WARN] pubspec.yaml is missing asset declarations, so Flutter cannot load these assets:
  - assets/images/marketing/
Run with --sync-pubspec to add them, or add them under flutter: assets: in /path/to/app/pubspec.yaml.
```

| Flag | Behavior |
| --- | --- |
| *(none)* | Print the warning above. Nothing is written. |
| `--sync-pubspec` | Append the missing folders to `flutter: assets:`, creating the section if needed. Comments and formatting are kept. Works with `--watch`. |
| `--check` | Exit with code 1 if any folder is missing, without writing. Use it in CI. |

A folder counts as declared when `flutter: assets:` lists it with a trailing
`/`, lists each file exactly, or lists it as a flavor entry (`- path: ...`).
The check runs only for Flutter projects. `build_runner` doesn't run it,
because builders can't write outside their own outputs.

To catch missing declarations in CI:

```yaml
# .github/workflows/ci.yml
- run: dart run lazy_asset_generator --check
```

## Resolution-aware images

Flutter picks the best match from `2.0x/`, `3.0x/` and other resolution
folders when you load the base file. The generator does the same: variants
share the base accessor and appear once in `values`.

```text
assets/images/logo.png        ┐
assets/images/2.0x/logo.png   ├─▶ assets.images.logo == 'assets/images/logo.png'
assets/images/3.0x/logo.png   ┘
```

Resolution folders don't need their own `pubspec.yaml` entry; declaring
`assets/images/` covers them. A folder counts as a resolution variant when its
name is a number followed by `x`, such as `2x` or `1.5x`.

## Naming and validation

Filenames become Dart identifiers after removing the final extension:

| Filename | Accessor |
| --- | --- |
| `home_icon.png` | `homeIcon` |
| `theme.dark.json` | `themeDark` |
| `24_hours.svg` | `_24Hours` |
| `default.json` | `defaultAsset` |

The current naming algorithm lowercases the first filename segment. For
predictable names, use separators such as underscores or hyphens between words.
Accessors beginning with `_` are private to the Dart library; use a letter at
the start of filenames when access is needed from other libraries.

Generation fails when files or folders produce the same accessor. For example,
`logo.png` and `logo.svg` in the same directory both produce `logo`. Rename one
of them, such as `logo_vector.svg`.

`values` is reserved in every group for the generated list, so a file such as
`values.json` or a folder named `values/` produces an error. The top-level
folder passed to `folder`/`folders` may still be called `values`.

Names that conflict with inherited Dart members, generated helper/context
classes, or existing declarations in the manager's library also produce errors.
Avoid configuring overlapping roots when recursion is enabled, since they can
produce duplicate helper classes. Errors identify the conflicting name and source. Rename the asset, folder, or
existing declaration rather than editing generated files.

## Updating an existing project

The builder uses `source_gen` shared parts so other shared-part generators can
contribute to the same `.g.dart` file. Existing annotations, accessors, and
`part 'asset_manager.g.dart';` declarations stay the same.

After updating, regenerate old outputs:

```bash
dart run build_runner build --delete-conflicting-outputs
```

If you configure the builder explicitly, its identifier remains
`lazy_asset_generator:asset_builder`. Intermediate
`.lazy_asset_generator.g.part` files stay in the build cache; the combining
builder writes the final `.g.dart` file. Newer `build_runner` versions may report
that `--delete-conflicting-outputs` is ignored; the command still builds normally.

## Example and contributing

The [example project](example/) demonstrates recursive generation with included
assets. To run it:

```bash
cd example
dart pub get
dart run build_runner build --delete-conflicting-outputs
dart analyze
dart run lib/main.dart
```

See [CONTRIBUTING.md](CONTRIBUTING.md) for development checks and the integration
test workflow. Report bugs or request features in
[GitHub issues](https://github.com/YannVanneth/asset-generator/issues).

## License

[MIT](LICENSE).
