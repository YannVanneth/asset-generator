import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Discovers member packages in a Dart Pub Workspace (`workspace:` in `pubspec.yaml`).
class WorkspaceResolver {
  static List<String> resolvePackages(String workspaceRoot) {
    final pubspecFile = File(p.join(workspaceRoot, 'pubspec.yaml'));
    if (!pubspecFile.existsSync()) {
      throw FormatException(
        'No pubspec.yaml found in workspace root $workspaceRoot.',
      );
    }
    final Object? doc;
    try {
      doc = loadYaml(pubspecFile.readAsStringSync());
    } on YamlException catch (error) {
      throw FormatException('Invalid pubspec.yaml: ${error.message}');
    }
    if (doc is! YamlMap || doc['workspace'] is! YamlList) {
      throw FormatException(
        'No "workspace:" list found in ${pubspecFile.path}.',
      );
    }
    final entries = (doc['workspace'] as YamlList).whereType<String>();
    final packages = <String>{};
    for (final raw in entries) {
      var clean = raw.trim().replaceAll(r'\', '/');
      if (clean.startsWith('./')) clean = clean.substring(2);
      if (clean.isEmpty ||
          clean.startsWith('/') ||
          RegExp(r'^[a-zA-Z]:').hasMatch(clean) ||
          clean.split('/').any((s) => s == '..')) {
        throw FormatException(
          "Invalid workspace entry '$raw' in ${pubspecFile.path}.",
        );
      }
      if (clean.endsWith('/*')) {
        final parentRel = clean.substring(0, clean.length - 2);
        final parent = Directory(
          parentRel.isEmpty ? workspaceRoot : p.join(workspaceRoot, parentRel),
        );
        if (!parent.existsSync()) continue;
        for (final entity in parent.listSync(followLinks: false)) {
          if (entity is Directory &&
              File(p.join(entity.path, 'pubspec.yaml')).existsSync()) {
            packages.add(p.normalize(entity.path));
          }
        }
      } else {
        final dir = Directory(p.join(workspaceRoot, clean));
        if (dir.existsSync() &&
            File(p.join(dir.path, 'pubspec.yaml')).existsSync()) {
          packages.add(p.normalize(dir.path));
        }
      }
    }
    return packages.toList()..sort();
  }
}
