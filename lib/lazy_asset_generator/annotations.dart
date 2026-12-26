/// An annotation used to generate a strongly-typed asset access class.
///
/// Apply this annotation to one class (or abstract class) per library to generate a
/// `.g.dart` file containing a strongly-typed asset context based on your project's
/// asset directories. The generated class follow the pattern:
///
///   `_<ClassName>Context`
///
/// Simply extend your annotated class with the generated context class to gain
/// auto-completed, strongly-typed accessors to all your assets.
///
/// ---
///
/// ### How It Works
///
/// When `build_runner` executes, the generator:
/// - Reads the specified target folder(s) from [folder] or [folders], or discovers
///   directories under `assets/` when neither option is supplied.
/// - Scans files directly; Flutter asset declarations in pubspec.yaml must be
///   maintained separately by the application.
/// - Scans those directories for any asset files (images `.png`, `.svg`, data `.json`,
///   fonts `.ttf`, audio `.mp3`, animations `.rive`/`.lottie`, etc.).
/// - Sanitizes asset filenames into valid Dart identifiers (`theme.dark.json` -> `themeDark`,
///   `24_hours.svg` -> `_24Hours`, `default.json` -> `defaultAsset`).
/// - Excludes hidden system files (e.g. `.DS_Store`, `.gitkeep`).
/// - Outputs a strongly-typed context class with instant IDE auto-completion.
///
/// ---
///
/// ### Example Usage
///
/// ```dart
/// import 'package:lazy_asset_generator/lazy_asset_generator.dart';
///
/// part 'asset_manager.g.dart';
///
/// @GenerateAssets(folders: ["Icons", "images", "json"])
/// class AssetManager extends _AssetManagerContext {}
/// ```
///
/// Access your assets anywhere safely:
/// ```dart
/// Image.asset(AssetManager().icons.home);
/// String jsonPath = AssetManager().json.configDark;
/// ```
class GenerateAssets {
  /// The target folder name under `assets/` to scan for assets (e.g. `"icons"`).
  final String folder;

  /// A list of folder names under `assets/` to scan (e.g. `["icons", "images", "json"]`).
  final List<String> folders;

  /// Case-sensitive file globs relative to `assets/`, such as
  /// `['images/drafts/**', '**.psd']`. Use forward slashes on all platforms.
  final List<String> exclude;

  /// Warn for raster images above this size in KiB during generation.
  final int? maxImageSizeKB;

  /// Optional override for the generated context class name.
  final String className;

  /// Whether to include assets in nested directories.
  ///
  /// When enabled, generated helper groups mirror the directory structure
  /// below each configured asset folder. The default preserves the original
  /// top-level-only behavior.
  final bool recursive;

  /// Creates a new [@GenerateAssets] annotation.
  ///
  /// Specify either [folder] for a single directory or [folders] for multiple
  /// directories. With neither, visible directories under `assets/` are discovered.
  /// Paths must be relative to `assets/`, without traversal or glob patterns.
  /// Empty configured folders and colliding generated identifiers are errors.
  const GenerateAssets({
    this.folder = '',
    this.folders = const [],
    this.exclude = const [],
    this.maxImageSizeKB,
    this.className = '',
    this.recursive = false,
  });
}
