# lazy_asset_generator 1.10.0

One release for simpler widget calls and faster generation. This plan replaces the proposed 1.11 and 2.0 milestones. Existing 1.9 projects can upgrade without rewriting their widgets.

## Development status

### Implemented locally and awaiting release

- [x] Generate a standalone library when there are no annotations. Protect handwritten files and retain existing annotated managers.
- [x] Implement static groups, constant paths, callable raster and SVG wrappers, lookup, loading, metadata and image budgets.
- [x] Add opt-in variants, brands, typed enums, animation and a separate gallery library.
- [x] Cache watched folder listings and inspections, and reload settings on pubspec changes.

- [x] Generate Dartdoc with logical asset paths, inspected file sizes, image dimensions and variant labels.
- [x] Check JSON syntax, supported image headers, empty inspected files and resolution dimensions automatically.
- [x] Pass filtered paths and documentation to both renderers, reuse these paths for pubspec checks and skip byte-identical writes.
- [x] Clean up watcher signal subscriptions and filter hidden names relative to the project.

- [x] Filter assets with annotation-level exclusion globs.
- [x] Report missing declarations, capitalization differences and excluded files covered by pubspec entries during generation.

The tables track the implemented 1.10.0 helper scope. The separate review candidates remain proposals. See the README for configuration and usage.

## New Flutter projects

Install as a development dependency, put assets under `assets/`, and run `dart run lazy_asset_generator --watch --sync-pubspec`. Import `lib/gen/assets.dart` from the app. No annotations, manager constructors, or generator runtime imports are needed.

```dart
Assets.images.logo(width: 120)
Assets.icons.home()
Image.asset(Assets.images.logo.path)
```

- When the CLI finds no annotated manager, discover visible asset folders recursively and emit one standalone library. Refuse to replace a hand-written file at the output path.
- Generate static groups and callable raster images in Flutter apps. Emit one shared wrapper per supported image type in use. Keep group `values` as sorted paths.
- Enable callable SVGs only when the app directly depends on `flutter_svg`. Otherwise keep SVGs as strings. JSON, audio and other files stay strings. Pure Dart projects receive string paths and no Flutter imports.
- Keep `--sync-pubspec` opt-in. Preserve comments and existing declarations. Keep `--check` available for CI.

## Existing projects

Use the optional `exclude` annotation argument to skip files such as
`images/drafts/**` and `**.psd` in accessors and pubspec checks.

Keep the annotation and build_runner workflows, generated parts, string types and manager constructors unchanged. For migration, remove the annotation and part declaration, regenerate via the CLI, import the new library, and replace image strings with `.path` wherever a string is required. Include both workflows in the README.

## Helper development plan

Expose helpers through `Assets` where practical. Keep string paths available to callers and generate shared implementations once per library. Emit Flutter-specific code only for Flutter projects. Keep optional integrations behind explicit configuration or an existing app dependency.

### P0 — Short calls and automatic validation

| Task | Proposed API | Acceptance criteria |
| --- | --- | --- |
| Callable images | `Assets.images.logo(width: 120)` | Support size, fit, semantic labels, `.path` and `.provider`. Test raster assets and optional SVG support separately. |
| Constant paths | `AssetPaths.imagesLogo` | Compile a consumer with `const AssetImage(AssetPaths.imagesLogo)`. Detect collisions after combining folder and file names. |
| Image fallback | `Assets.images.avatar(fallback: Assets.images.placeholder)` | Show the fallback on load or decode failure. A broken fallback must terminate without a retry loop. |
| Lookup and groups | `Assets.images.find('logo')` | Provide nullable lookup, `exists`, `names`, `count`, `isEmpty`, `random` and `byExtension` over the generated index. Use relative keys for ambiguous nested names. Preserve sorted string `values`. |
| JSON validation (implemented) | Automatic during generation | Report malformed JSON with the file, line and column. Validate changed JSON even when the list of paths stays the same. Skip excluded files. |
| Image size warnings | `@GenerateAssets(maxImageSizeKB: 500)` | With a budget configured, report the path, actual bytes and limit without failing generation. Test below, at and above the threshold. |

### P1 — Loading, memory use and reusable packages

| Task | Proposed API | Acceptance criteria |
| --- | --- | --- |
| Asset loading | `Assets.load.json(Assets.data.config)` | Keep data accessors as strings. Support text, JSON, model decoding, bytes, Base64 and data URIs. Allow an injected asset bundle for tests. |
| Preloading | `await Assets.images.preload(context)` | Support single images and groups. Use Flutter's image cache, bound concurrent loads and skip unsupported formats. |
| Image resizing | `Assets.images.banner.thumbnail(120)` | Use device pixel ratio for raster decode dimensions, preserve aspect ratio and avoid upscaling. Keep full-resolution loading available. |
| Metadata | `Assets.images.logo.name` | Expose filename, stem and extension. Make byte size and pixel dimensions optional. Avoid reading image contents when metadata is disabled. |
| Aliases | `aliases: {'images/company_logo_v2.png': 'logo'}` | Preserve the file path. Diagnose invalid identifiers, missing targets and collisions with generated members. |
| Package assets | `DesignAssets.icons.home()` | Resolve package names in widgets, providers and bundle loads. Test a Flutter app consuming assets from a local package. |
| Network placeholders | `Assets.images.placeholder.network(url)` | Show the local placeholder while loading, allow a separate failure asset and test without live network requests. |
| Widget shortcuts | `.avatar()`, `.decoration()`, `.background()`, `.icon()`, `.button()` | Support sizing and styling. Test button callbacks, disabled state, tooltips and accessibility labels. |
| Search | `Assets.images.search('product')` | Support substring and prefix queries with deterministic ordering and no runtime directory scans. |

### P2 — Optional features for specialized projects

| Task | Proposed API | Acceptance criteria |
| --- | --- | --- |
| Theme, locale and platform | `.themed(context)`, `.localized(context)`, `.adaptive()` | Recognize configured variants, react to context changes and fall back to the base asset. Cover dark mode, Khmer and English locales, web and mobile. |
| Brand selection | `Assets.brands.forName('company_a').logo()` | Support a default brand and diagnose missing required assets. |
| Named variants and state | `.variant('active')`, `.active()`, `.toggle(selected: isFavorite)` | Keep ordinary filenames intact unless grouping is enabled. Test active, inactive and disabled states. |
| Typed enums | `AppIcon.home.widget()` | Generate enums for selected folders with stable path access and collision checks. |
| Frame animation | `Assets.loading.animate(fps: 24)` | Order numbered frames numerically, support repeat control and dispose animation resources. |
| Development gallery | `AssetGallery(assets: Assets.images.values)` | Preview images and SVGs, search, filter, switch backgrounds, inspect metadata and copy paths or accessors. Keep the gallery out of production imports. |

### Helper acceptance checks

- [x] Compile the existing 1.9 example unchanged and a new consumer using the short API. Test files named `name.png`, `find.png` and `icon.svg` so helper names cannot silently replace user accessors.
- [x] Exercise valid, malformed and corrected inputs in a single watch session. Confirm that corrected warnings clear and identical warnings do not flood the terminal.
- [x] Compare generated file size, imports and generation time with optional helpers disabled and enabled. Check that a pure Dart consumer builds without Flutter dependencies.

## Generation efficiency

- Cache manager configurations during watch mode. On changes, invalidate affected folders and managers only. Handle moves, deletions, new folders, changes to annotations and changes to dependencies. Fall back to a full scan when the event is ambiguous.
- Avoid feedback from generated output and pubspec synchronization.

## Automatic diagnostics

The CLI and build_runner already warn about missing declarations, case mismatches and excluded files still covered by the pubspec. The optional maxImageSizeKB setting adds an image size warning. Keep warnings non-blocking and preserve generation errors for invalid manager definitions. The generator runs separately from the Flutter compiler.

## Feature candidates for review

These proposals are separate from the release commitments above. Prefer the existing build and watch workflow for new checks.

1. **Report stale generated code without changing files.** The CLI currently writes generated output before checking pubspec coverage. Add an opt-in `--verify` mode for teams that commit CLI output. Render in memory, compare with disk, and report missing or outdated files and undeclared assets. Fail on invalid YAML. Print the regeneration command. Test that all files and timestamps remain unchanged, including on failure. Keep the existing `--check` workflow for projects that generate during CI.
2. **Preview what sync will bundle.** Before adding a whole folder to the pubspec, show any excluded files that the declaration would also cover. Offer exact file entries for mixed folders, grouping resolution variants under their base paths. Leave existing declarations alone. Test a folder containing `logo.png`, `2.0x/logo.png` and excluded `logo.psd`. See [Flutter asset bundling rules](https://docs.flutter.dev/ui/assets/assets-and-images).
3. **Diagnose broken pubspec paths.** Report deleted files, missing directories and case mismatches in local asset entries. Suggest the on-disk spelling only when unambiguous. Account for variant-only images, skip package references and never delete entries automatically.
4. **Check a specific build target.** Preserve [flavor and platform constraints](https://docs.flutter.dev/tools/pubspec) when reading declarations. With a target selected, list unavailable paths separately from missing declarations. Never add an unrestricted directory to bypass an intentional restriction.
5. **Find asset size savings.** Investigate incremental build warnings for large files, byte-identical duplicates and potentially unused assets. Compare sizes before reading file contents. Count physical variants separately for size estimates and group them for usage analysis. Ignore generated definitions as usage and mark dynamic paths as uncertain. Never remove files. Report source bytes, not estimated app download savings. See [a developer request for unused asset detection](https://stackoverflow.com/questions/74092167/).

## Release checks

- Compare Dart and Rust outputs on the same fixtures. Cover collisions, nested folders, resolution variants, and escaped filenames.
- Run the existing consumer tests and compile a new Flutter consumer with and without flutter_svg. Verify widget dimensions and raw paths. Check that generated output works without a runtime dependency on the generator.
- Benchmark 100, 1,000 and 10,000 assets in each engine. Separate cold startup, warm generation, no-op runs and time from a file event to updated output. Record machine details and median and p95 timings. Target zero unchanged writes, warm generation below 50 ms for 1,000 assets and watch updates below 300 ms including debounce. Report actual measurements before claiming results.
- Update the example, migration guide, changelog and package version together. Run formatting, analysis, tests, example generation and a publication dry run before publishing 1.10.0.


## Local validation

The package version is 1.10.0. No publication or tag was created. The Dart suite passed 144 tests, Rust passed 4 and the Flutter consumer checks passed 4 with and without SVG support. The annotation example built and ran. The archive dry run from a clean temporary copy reported zero warnings. The installed Flutter app also generated and analyzed successfully using the generator as a path dev dependency.

Reproduce the consumer checks with `bash tool/verify_flutter.sh` and the renderer benchmark with `dart tool/benchmark.dart`. The benchmark uses 68-byte PNG fixtures on Linux x64, Intel i7-13620H, Dart 3.13.7. Each cell is median / p95 in milliseconds across 20 cached runs with no file changes. Measurements exclude CLI startup and pubspec reporting. These numbers describe this fixture only.

| Asset count | Annotated Dart | Annotated Rust | Standalone | Standalone without metadata |
| --- | --- | --- | --- | --- |
| 100 | 1.61 / 3.72 | 0.60 / 0.95 | 1.04 / 1.67 | 0.90 / 1.56 |
| 1,000 | 6.73 / 9.19 | 3.91 / 4.97 | 7.24 / 10.04 | 5.06 / 5.56 |
| 10,000 | 77.51 / 88.77 | 48.32 / 53.49 | 80.12 / 84.07 | 65.39 / 72.31 |

At 1,000 assets the generated standalone Dart source measured 271,113 bytes with metadata and 206,005 without it. All modes preserved unchanged output timestamps. In a separate CLI watch session over 999 small PNGs and one JSON file, time from process start to watch readiness was 6.13 seconds. Twenty JSON edits took a median of 264.3 ms and p95 of 270.5 ms to appear in output, including the 250 ms debounce. The first edit took 310.6 ms. Repeated invalid JSON produced one warning until corrected, and a subsequent regression produced a fresh warning.
