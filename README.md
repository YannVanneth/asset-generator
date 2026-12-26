# Lazy Asset Generator

Generate typed asset accessors, callable Flutter images and Dart constants
from the files in your project.

## Quick start

Put files in named folders under `assets/`, such as `assets/images/logo.png`
and `assets/data/config.json`. In a Flutter app, run the following commands.

```sh
flutter pub add --dev lazy_asset_generator
dart run lazy_asset_generator --watch --sync-pubspec
```

Import the generated library in your widget.

```dart
import 'package:flutter/material.dart';
import 'gen/assets.dart';

class Logo extends StatelessWidget {
  const Logo({super.key});

  @override
  Widget build(BuildContext context) =>
      Assets.images.logo(width: 120, semanticLabel: 'Company logo');
}
```

Use `dart run lazy_asset_generator` for a single build. Without
`--sync-pubspec`, the generator reports missing Flutter declarations and
leaves the pubspec unchanged. The watcher tracks asset, Dart source and
pubspec changes. Stop it with Ctrl+C.

The CLI generates `lib/gen/assets.dart` when there are no annotated managers
in `lib/`. It refuses to replace a handwritten file at that path. Apps with a
direct Flutter SDK dependency get image widgets. Pure Dart projects get
string accessors and constants. Generated code has no generator imports.

### Common calls

| Task | Example |
| --- | --- |
| Image with a fallback | `Assets.images.avatar(fallback: Assets.images.logo)` |
| Raw path | `Assets.images.logo.path` |
| Compile-time constant | `const AssetImage(AssetPaths.imagesLogo)` |
| SVG with a direct dependency on flutter_svg 2.0.17 or later | `Assets.icons.home()` |
| SVG without flutter_svg | `SvgLoader.load(Assets.icons.home)` with your own loader |
| Decode JSON | `await Assets.load.json(Assets.data.config)` |
| Convert a JSON object to a model | `await Assets.load.decode(Assets.data.config, Config.fromJson)` |
| Look up a file | `Assets.images.find('logo')` |
| Search a group | `Assets.images.search('product')` |
| Preload a raster group | `await Assets.images.preload(context)` |
| Resize at decode time | `Assets.images.logo.thumbnail(80)` |
| Use a local placeholder while loading a URL | `Assets.images.logo.network(url)` |

Groups include nested files. Use `values` for sorted paths and `names` for
relative filenames. A full relative name wins in `find`. Ambiguous short
names return null. Use `find('shop/logo.png')` to disambiguate. Homogeneous
image groups return wrappers from lookup and search. Mixed groups return
paths. Groups also expose `exists`, `count`, `isEmpty`, `random()`,
`byExtension('png')` and `startsWith('shop/')`. Names reserved for helpers
get an `Asset` suffix, so `find.png` becomes `findAsset`.

Image helpers include `.name`, `.stem`, `.ext`, `.isSvg`, `.icon()` and
`.button(onPressed: ..., tooltip: ...)`. With metadata enabled, `.size`
(bytes), `.width` and `.height` are nullable when unavailable. Raster images
also support `.provider`, `.preload(context)`, `.avatar()`, `.decoration()`
and `.background(child: ...)`. The Flutter loader supports `text`, `bytes`,
`base64` and `dataUri`. Use `AssetLoader(bundle)` to inject a test bundle.

### Optional standalone configuration

Place settings at the top level of `pubspec.yaml`. All keys are optional.
Only configure aliases and enums for files and folders that exist.

```yaml
lazy_asset_generator:
  class_name: Assets
  exclude: ['images/drafts/**', '**.psd']
  aliases:
    images/company_logo_v2.png: logo
  maxImageSizeKB: 500
  enums:
    icons: AppIcon
  variants: true
```

| Setting | Default | Effect |
| --- | --- | --- |
| `assets_dir` | `assets` | String or list of root asset directories to scan (e.g., `['assets', 'res']`). Root-level files directly inside an asset dir become top-level getters on `Assets`. |
| `output` | `lib/gen/assets.dart` | Custom relative `.dart` output path. Protected against overwriting handwritten files and symlinks. |
| `gallery_output` | `lib/gen/asset_gallery.dart` | Custom relative `.dart` path for the optional debug gallery. |
| `collision_strategy` | `error` | Set to `keep_extension` to disambiguate colliding sibling files (`logo.png` + `logo.svg` → `logoPng` / `logoSvg`). |
| `metadata` | true | Set false to skip raster inspection and omit metadata getters (`.size`, `.width`, `.height`, `.aspectRatio`). |
| `maxImageSizeKB` | unset | Warn above the configured image size limit in KiB. |
| `maxImageDimensions` | unset | Warn when an image width or height exceeds the configured pixel limit. |
| `maxAssetSizeKB` | unset | Warn when any asset file exceeds the configured size limit in KiB. |
| `hashes` | false | Set `true` (`short`, 12-char SHA-256) or `full` (64-char) to emit `AssetHashes` constants and `.hash` metadata. |
| `manifest` | false | Set `true` (`asset_manifest.json`) or a custom `.json` path to emit a deterministic asset manifest. |
| `package` | false | Prefix generated paths with `packages/<pubspec name>/` for shared Flutter packages. |
| `fonts` | true | Emit `AssetFonts` (and `Assets.fonts` when no `assets/fonts/` folder exists) from `flutter: fonts:` in `pubspec.yaml`. |
| `shaders` | true | Emit `AssetShader` (`FragmentProgram.fromAsset`) for `.frag` files and check/sync `flutter: shaders:`. |
| `wrappers` | unset | Map any file extension (e.g., `.riv`, `.lottie`, `.mp3`, `.pdf`) to a custom class `{type, import, constructor, const}`. |
| `implements` | unset | Make generated `AssetGraphic` classes implement a custom interface `{type, import}`. |
| `variants` | false | Select sibling files by suffix, falling back to the original. Use `.themed(context)` for `_dark` and `_light`, `.localized(context)` for `_km`, `_en_US` and similar, and `.adaptive()` for `_web`, `_ios` or other platform names. Use `.variant('disabled')`, `.active()` or `.toggle(selected: true)` for state. |
| `brands` | false | Generate `Assets.brands.forName('other').logo()` from direct files under `assets/brands/default/` and sibling brands. Unknown brands use the default. Each brand must supply matching members. |
| `animation` | false | Play numbered files in a raster group with `Assets.loading.animate(fps: 24, repeat: true)`. |
| `gallery` | false | Generate a separate debug gallery library. Import it explicitly and use `AssetGallery()` to search, preview and copy paths and accessors. Keep that import out of production entry points. |

When `vector_graphics` (or `vector_graphics_compiler` in `flutter: assets: transformers:`) is configured, `.vec` and transformed `.svg` assets automatically emit callable `AssetVec` (`VectorGraphic` + `AssetBytesLoader`) widgets.

### CLI toolkit flags

```sh
dart run lazy_asset_generator --verify                  # Read-only CI freshness & pubspec check
dart run lazy_asset_generator --fatal-warnings          # Fail CI on any warning
dart run lazy_asset_generator --audit                   # Detect duplicates, unused assets & folder sizes
dart run lazy_asset_generator --workspace               # Run across Dart Pub Workspace packages
dart run lazy_asset_generator --sync-pubspec --dry-run  # Preview pubspec changes without writing
dart run lazy_asset_generator --check --flavor prod --platform ios
dart run lazy_asset_generator --generate-variants       # Downscale 3.0x/ -> 2.0x/ & 1.0x
dart run lazy_asset_generator --optimize --replace      # Losslessly compress PNG / re-encode JPEG
```

Enums use direct files in the chosen folder. For example, `icons/home.svg`
generates `AppIcon.home.path` and, when all members support widgets,
`AppIcon.home.widget()`.

### Migrating from 1.9

Existing annotated projects continue generating string accessors and part
files. To switch to standalone generation, remove the annotated managers
and their part directives, then run the CLI. Import the new library and use
`Assets.images.logo()` for a widget or `Assets.images.logo.path` for a string.
Move the generator to dev dependencies after removing its annotation imports.
The CLI never automatically deletes old part files.


## Requirements

Dart 3.8 or later, or a Flutter SDK that includes Dart 3.8 or later.

## Annotation-based installation

Add the annotation package as a dependency and `build_runner` as a development
dependency:

```yaml
dependencies:
  lazy_asset_generator: ^1.10.0

dev_dependencies:
  build_runner: ^2.8.0
```

Run `flutter pub get` for a Flutter project, or `dart pub get` for a Dart project.

## Annotation-based workflow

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

#### Standalone CLI

Generate accessors directly from the project root.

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

The CLI generates standalone libraries in Dart. For annotated managers it renders the collected files with
Rust through FFI when available, falling back to Dart when the library is
unavailable or incompatible. Use `--force-dart` to skip native loading.
If you previously built the native library locally, rebuild it with
`cargo build --release --manifest-path native/Cargo.toml` to use the updated
renderer. Unchanged generated files keep their modification times.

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
| `maxImageSizeKB` | unset | Warn when an inspected image exceeds the configured limit in KiB. |
| `exclude` | `[]` | Skip files matching case-sensitive globs relative to `assets/`. |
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

### Exclude draft files

Keep source artwork alongside exported images without generating duplicate
names for `logo.psd` and `logo.png`.

```dart
@GenerateAssets(
  recursive: true,
  exclude: ['images/drafts/**', '**.psd'],
)
class AssetManager extends _AssetManagerContext {}
```

Use forward slashes and a literal list of strings for CLI compatibility.
Both CLI renderers use the same glob matcher as `build_runner`. Automatic discovery skips fully excluded
folders. An explicitly requested folder must still contain a visible file.

Excluded files are omitted from accessors and `values`. The generator warns
when a pubspec entry may still bundle them.

## Accessor documentation and file checks

Hover over a generated accessor in a Dart-aware editor to see its logical
path. Generated Dartdoc can include the base file size, image dimensions
and resolution variants.

```dart
/// `assets/images/marketing/banner.png` · 1 × 1 px · 68 bytes · Variants: 2.0x
final String banner = AssetPath.images("marketing/banner.png");
```

The CLI and builder automatically inspect included PNG, JPEG, GIF, WebP,
BMP and JSON files. Warnings do not block generation.

- Images are checked for empty data, recognizable format mismatches and
  unreadable headers. Header checks do not guarantee that every pixel decodes.
- JSON must be UTF-8 and syntactically valid. Syntax warnings include a line
  and column when available.
- With `recursive: true`, scanned variants are compared with their base image.
  For example, a 100 × 50 image should have a 200 × 100 variant in `2.0x/`.
  A half-pixel rounding difference is allowed for fractional scales. When
  only variants exist, the generator lists their scales and skips comparison.
- Other formats get path documentation without content inspection.
  The generator reads supported files during generation. Large JSON files
  and image collections can increase build time and memory usage.

## Automatic build warnings

For Flutter projects, the generator checks asset declarations during
`build_runner build`, `build_runner watch`, and standalone CLI generation.
No separate diagnostic command is required. Warnings include the affected
paths and allow generation to continue.

```text
lib/asset_manager.dart: Missing asset declaration. Add '- assets/images/marketing/' under flutter.assets in pubspec.yaml.
lib/asset_manager.dart: pubspec.yaml case mismatch: 'assets/Images/' should be 'assets/images/'.
lib/asset_manager.dart: Excluded 'assets/images/logo.psd' is covered by pubspec.yaml. Flutter may still bundle it.
```

These checks run when generating code. Running `flutter build` with previously
generated files does not invoke the generator. Keep a watcher running for
feedback as assets change.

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
| *(none)* | Warn without modifying the pubspec. |
| `--sync-pubspec` | Append the missing folders to `flutter: assets:`, creating the section if needed. Comments and formatting are kept. Works with `--watch`. |
| `--check` | Generate code and exit with code 1 for missing declarations. Leave the pubspec unchanged. |

A folder counts as declared when `flutter: assets:` lists it with a trailing
`/`, lists each file exactly, or lists it as a flavor entry (`- path: ...`).
The builder reads the pubspec without editing it. Only the standalone CLI
with `--sync-pubspec` changes asset declarations.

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
