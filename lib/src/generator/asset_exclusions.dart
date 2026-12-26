import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

/// Matches normalized project paths against globs relative to assets/.
class AssetExclusions {
  final List<Glob> _patterns;
  final Set<String>? recordMatches;

  AssetExclusions(Iterable<String> patterns, {this.recordMatches})
    : _patterns = patterns.map(_compile).toList();

  static Glob _compile(String pattern) {
    if (pattern.trim().isEmpty ||
        pattern.startsWith('/') ||
        pattern.split('/').contains('..')) {
      throw FormatException(
        "Invalid exclude pattern '$pattern'. Use a glob relative to assets/.",
      );
    }
    return Glob('assets/$pattern', context: p.posix);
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
