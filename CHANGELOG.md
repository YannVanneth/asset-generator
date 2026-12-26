## 1.10.0

- The CLI now creates `lib/gen/assets.dart` in projects with asset folders and
  no annotated manager. It preserves existing annotated workflows and refuses
  to overwrite handwritten standalone output.
- Added static asset groups, constant paths, callable raster and optional SVG
  widgets, lookup and search, Flutter asset loading and image helpers.
- Standalone projects can configure aliases, package paths, variants, brand
  selection, typed enums, frame animation and a separate development gallery.
- Added configurable image size warnings (`maxImageSizeKB`), image pixel dimension
  budgets (`maxImageDimensions`), and general asset size budgets (`maxAssetSizeKB`).
  The CLI watcher caches folder scans and file metadata, and reloads options after
  pubspec changes.
- Added configurable standalone layouts (`assets_dir`, `output`, `gallery_output`,
  root-level files under `assets/`, and `collision_strategy: keep_extension`).
- Added typed font family constants (`AssetFonts` / `Assets.fonts`), fragment shader
  helpers (`AssetShader` + `flutter: shaders:` check/sync), auto-detected
  `vector_graphics` (`AssetVec` for `.vec` and `vector_graphics_compiler` transforms),
  SVG hygiene checks (`viewBox`, `<script>`, embedded raster `<image>`), `aspectRatio`
  metadata, and bounded concurrent `preload(context, concurrency: ...)`.
- Added custom extension `wrappers:` and `implements:` interface configuration in
  `pubspec.yaml` so any file type (Rive, Lottie, audio, PDF, ML models, etc.) can map
  to user-defined Dart/Flutter classes.
- Added compile-time SHA-256 `AssetHashes` constants (`hashes: true | full`),
  deterministic JSON `manifest:` output, and the read-only `--audit` command for
  byte-identical duplicates, unused asset detection, and folder size breakdowns.
- Added CI and pubspec safety tooling: `--verify` (read-only freshness check),
  `--fatal-warnings`, `--format=github|json`, `--dry-run`, broken pubspec asset/font
  diagnostics, `--flavor` / `--platform` target checks, smart `--sync-pubspec` for
  mixed included/excluded folders, `--workspace` monorepo support, and built-in
  `--generate-variants` and `--optimize` image CLI tools.

- Generate accessor documentation for asset paths, supported image dimensions,
  inspected file sizes and resolution variants. Existing string accessors keep
  their types and names.
- Warn about malformed JSON, empty inspected files, image header problems and
  incorrectly sized resolution variants during generation. Added `image` as a
  generator dependency.
- Share one asset listing between inspection, rendering and pubspec checks.
  Both CLI renderers skip unchanged writes. Older native libraries fall back
  to Dart until rebuilt. The watcher releases signal listeners on shutdown.

- Flutter projects now receive automatic warnings during code generation
  for undeclared folders, case mismatches in pubspec paths and excluded files
  that Flutter may still bundle. The builder leaves the pubspec unchanged.

- Added optional `@GenerateAssets(exclude: ['drafts/**', '**.psd'])` patterns
  for the CLI, watcher, and `build_runner`. Pubspec checks and sync use the
  filtered paths.

## 1.9.0

### Features
- The CLI now checks `flutter: assets:` in `pubspec.yaml` after generating
  and warns about asset folders Flutter would not bundle. It accepts directory,
  exact-file and flavor entries, and runs only for Flutter projects.
- Added `--sync-pubspec`, which adds the missing folders to `pubspec.yaml`,
  keeping comments and formatting. It also works with `--watch`.
- Added `--check`, which exits with code 1 when folders are missing, for CI.

### Fixes
- Resolution-variant folders such as `2.0x/` and `3.0x/` no longer generate
  their own groups (`_Images_2`). Variants share the base accessor and appear
  once in `values`, matching how Flutter loads them. Both engines apply the
  rule.

### Package
- Added pub.dev topics and a screenshot.
- The published archive no longer includes local `graphify-out/` files,
  which 1.8.1 shipped by mistake.
- Added `yaml` and `yaml_edit` as dependencies.

## 1.8.1

### Fixes
- `@GenerateAssets()` with no `folder`/`folders` now works with
  `dart run lazy_asset_generator`. It discovers folders under `assets/` the
  same way `build_runner` does. Before, both CLI engines failed with "At least
  one asset folder is required."
- The Rust engine now produces the same output and errors as the Dart
  generator. Before, it could write Dart that did not compile:
  - File names with `$`, quotes or control characters are now escaped.
  - Assets named like inherited members (`hash_code.png`, `to_string.png`) are
    rejected, not emitted as `final String hashCode`.
  - It validates `className`, rejects traversal and glob folder paths, and
    detects generated helper class collisions.
  - Files inside hidden directories (for example `assets/images/.cache/`) are
    no longer included.
  - Folders written with a trailing slash, such as `'images/'`, no longer fail.
- The pure Dart CLI engine now validates configured folders before reading the
  disk, so a path such as `'../images'` is rejected before anything outside
  `assets/` is listed.
- Added a parity test that runs both engines on the same fixtures and requires
  identical output or identical errors.

### Dependencies
- Allow `build` 5.x (`>=4.0.0 <6.0.0`), so the package works with the latest
  `build_runner`.

## 1.8.0

### Asset path lists
- Every generated group now has a `values` list with the full path of each
  asset in that group and its subgroups, sorted. Use it to precache images or
  to check in a test that every generated path is bundled.
- `values` is now a reserved accessor name. A file such as `values.json` or a
  folder named `values/` inside a scanned folder now fails generation with a
  clear error; rename it to keep generating.

### Package
- Shortened the pub.dev description to say what the package does and how it
  runs.
- The example app prints the size of `assets.images.values`.

## 1.7.0

### Standalone CLI & Instant Code Generation
- Added `bin/lazy_asset_generator.dart` executable, allowing developers to generate strongly-typed asset accessors directly with `dart run lazy_asset_generator` without the multi-second startup overhead of `build_runner`.
- Built lightweight AST annotation parser using `package:analyzer` (`parseString`) to locate and extract `@GenerateAssets` configuration (`folders`, `folder`, `recursive`, `className`) directly from Dart source files in under 2ms per file.
- Added validation in the CLI parser matching `build_runner` rules: enforces a maximum of one asset manager per library and prevents mutually exclusive `folder` and `folders` arguments.

### Continuous Watcher Daemon
- Added continuous background file watcher daemon via `dart run lazy_asset_generator --watch` (or `-w`).
- Implemented recursive directory watching across `assets/` and `lib/` with dynamic subscription for newly created folders and files across Linux, macOS, and Windows.
- Added a 250ms sliding debounce window to coalesce rapid file operations (such as batch asset imports or multi-file IDE saves) into a single generation pass.
- Added loop prevention that ignores events on generated `.g.dart` files and hidden directories (`.git`, `.dart_tool`).
- Added graceful shutdown on process signals (`SIGINT` / `SIGTERM`).

### High-Performance Rust FFI Engine
- Added native Rust engine (`lazy_asset_core`) in `native/`, compiled as a C-ABI shared library (`.so` on Linux, `.dylib` on macOS, `.dll` on Windows).
- Traverses asset folders with `walkdir` and emits deterministic Dart accessor classes in under 3ms.
- Features complete identifier sanitization matching Dart specifications: strips extensions, converts kebab/snake/space-separated names to camelCase, prepends underscores to leading digits, and appends `Asset` suffix to reserved Dart keywords.
- Generates identical class hierarchies and accessor names as the original `source_gen` builder, ensuring 100% backward compatibility for nested and recursive asset structures.
- Implemented safe C-ABI memory management with explicit deallocation (`lazy_asset_free_string` via `CString::from_raw`) and NUL-safe error handling across the FFI boundary.

### Pure Dart Fallback Engine & Auto-Compilation
- Implemented a resilient, zero-install pure Dart fallback engine (`DartAssetGenerator`) that automatically runs if the precompiled native library is absent and Cargo is not installed.
- Added automatic background compilation: when `cargo` is available on the machine, the CLI automatically compiles and caches the native release binary on first run.
- Added smart package root resolution via `.dart_tool/package_config.json` so the native binary is resolved seamlessly when invoked from external Flutter consumer projects.

### CLI Options & Flags
- `-w`, `--watch`: Start continuous file watcher daemon.
- `--force-dart`: Force using the pure Dart engine, bypassing the Rust native binary.
- `-v`, `--verbose`: Enable detailed logs displaying engine selection and generation timings.
- `--path <path>` / `--path=<path>`: Specify target project root directory (defaults to current working directory).
- `-h`, `--help`: Display usage and command options.

### Compatibility
- Existing `dart run build_runner build` and `build_runner watch` setups remain fully supported with zero breaking changes.

## 1.6.0
- Escape interpolation characters, quotes, backslashes, and control characters in generated asset paths.
- Validate folder paths before normalization and report invalid annotations at their source.
- Detect inherited-member, helper/context, and existing library declaration collisions.
- Require one annotated asset manager per library and reject non-class targets.
- Use shared-part generation so `.g.dart` outputs can coexist with other generators; keep the existing builder identifier and generated API.
- Align dependency floors with the analyzer API and require Dart 3.8 or later.
- Restore the missing example image and clarify filesystem discovery versus Flutter asset declarations.
- Add executable rendering, builder integration, and clean consumer incremental-build tests; test Dart 3.8 and stable in CI.

## 1.5.0
- Added opt-in recursive asset scanning with generated groups for nested directories.
- Added deterministic asset ordering and collision detection for sanitized identifiers.
- Added validation and actionable errors for empty asset folders, invalid folder paths, and invalid generated class names.
- Wired the `className` annotation option into generated context names.
- Added generator rendering tests and expanded usage documentation.
- Added a runnable example project, contribution guide, and GitHub Actions CI
  for formatting, analysis, tests, and package validation.

## 1.4.1
- Updated repository, homepage, and issue tracker GitHub URLs to point to `asset-generator`.
- Enhanced in-code Dart documentation comments across all package components.
- Modernized `README.md` documentation, badges, code snippets, and added Google Antigravity maintenance attribution.

## 1.4.0
- Refactored library exports to resolve Flutter `dart:mirrors` compilation error.
- Expanded asset generator to support all asset types (`.json`, `.ttf`, `.mp3`, `.rive`, `.lottie`, `.pdf`, `.svg`, `.png`, etc.).
- Upgraded dependencies (`build`, `source_gen`, `build_runner`, `flutter_lints`, `test`).
- Improved identifier sanitization for multi-dot filenames, leading numbers, and Dart keywords.

## 1.3.1
- Initial release of asset_generator.
