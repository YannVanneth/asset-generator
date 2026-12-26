import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

/// Matches normalized project paths against globs relative to configured asset roots.
class AssetExclusions {
  final List<Glob> _patterns;
  final Set<String>? recordMatches;

  AssetExclusions(
    Iterable<String> patterns, {
    this.recordMatches,
    List<String> roots = const ['assets'],
  }) : _patterns = [
         for (final pattern in patterns) ..._compile(pattern, roots),
       ];

  static List<Glob> _compile(String pattern, List<String> roots) {
    if (pattern.trim().isEmpty ||
        pattern.startsWith('/') ||
        pattern.split('/').contains('..')) {
      throw FormatException(
        "Invalid exclude pattern '$pattern'. Use a glob relative to assets/.",
      );
    }
    final compiled = <Glob>[];
    for (final root in roots) {
      compiled.add(Glob('$root/$pattern', context: p.posix));
    }
    if (roots.any((root) => root != 'assets')) {
      compiled.add(Glob(pattern, context: p.posix));
    }
    return compiled;
  }

  bool matches(String path) {
    for (final pattern in _patterns) {
      if (pattern.matches(path)) {
        recordMatches?.add(path);
        return true;
      }
    }
    return false;
  }
}
