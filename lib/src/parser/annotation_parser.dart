import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:lazy_asset_generator/src/generator/standalone_options.dart';
import 'package:path/path.dart' as p;

/// Configuration extracted from an `@GenerateAssets` annotation.
class AssetConfig {
  final String targetFilePath;
  final String outputFilePath;
  final String className;
  final List<String> folders;
  final bool recursive;
  final List<String> exclude;
  final int? maxImageSizeKB;
  final StandaloneOptions? standalone;

  const AssetConfig({
    required this.targetFilePath,
    required this.outputFilePath,
    required this.className,
    required this.folders,
    required this.recursive,
    this.exclude = const [],
    this.maxImageSizeKB,
    this.standalone,
  });

  String get inputFileName => p.basename(targetFilePath);

  /// Returns a copy of this config that scans [folders] instead.
  AssetConfig withFolders(List<String> folders) => AssetConfig(
    targetFilePath: targetFilePath,
    outputFilePath: outputFilePath,
    className: className,
    folders: folders,
    recursive: recursive,
    exclude: exclude,
    maxImageSizeKB: maxImageSizeKB,
    standalone: standalone,
  );

  Map<String, dynamic> toJson() => {
    'input_file_name': inputFileName,
    'context_class_name': className,
    'folders': folders,
    'recursive': recursive,
    'include_part': true,
  };
}

/// AST parser that scans Dart source files for `@GenerateAssets` annotations.
class AnnotationParser {
  /// Scans a Dart file at [path] and extracts all [AssetConfig] declarations.
  static List<AssetConfig> parseFile(String path) {
    final file = File(path);
    if (!file.existsSync()) return const [];
    final String text;
    try {
      text = file.readAsStringSync();
    } on FileSystemException {
      return const [];
    }
    if (!text.contains('GenerateAssets') ||
        text.startsWith(StandaloneOptions.marker)) {
      return const [];
    }
    return parseSource(text, path);
  }

  /// Parses Dart [source] string and extracts all [AssetConfig] declarations.
  static List<AssetConfig> parseSource(String source, String filePath) {
    final configs = <AssetConfig>[];
    try {
      final result = parseString(
        content: source,
        path: filePath,
        throwIfDiagnostics: false,
      );
      final unit = result.unit;

      for (final declaration in unit.declarations) {
        if (declaration is! ClassDeclaration) continue;

        for (final metadata in declaration.metadata) {
          if (metadata.name.name != 'GenerateAssets') continue;

          final config = _extractConfig(declaration, metadata, filePath);
          if (config != null) {
            configs.add(config);
          }
        }
      }

      if (configs.length > 1) {
        throw FormatException(
          'Only one @GenerateAssets manager is supported per library ($filePath). '
          'Move each manager to a separate library.',
        );
      }
    } on FormatException {
      rethrow;
    } catch (_) {
      // Ignored for malformed files
    }
    return configs;
  }

  static List<AssetConfig> project(String root) {
    final managers = scanDirectory(p.join(root, 'lib'));
    if (managers.isNotEmpty) {
      return managers;
    }
    final hasPubspec = File(p.join(root, 'pubspec.yaml')).existsSync();
    final hasDefaultAssets = Directory(p.join(root, 'assets')).existsSync();
    if (!hasPubspec && !hasDefaultAssets) {
      return const [];
    }
    final options = StandaloneOptions.read(root);
    final hasAnyRoot = options.assetsDirs.any(
      (dir) => Directory(p.join(root, dir)).existsSync(),
    );
    final hasFonts =
        options.flutter && options.fonts && options.declaredFonts.isNotEmpty;
    if (!hasAnyRoot && !hasFonts) {
      return const [];
    }
    return [
      AssetConfig(
        targetFilePath: options.outputPath,
        outputFilePath: options.outputPath,
        className: options.className,
        folders: const [],
        recursive: true,
        exclude: options.exclude,
        maxImageSizeKB: options.maxImageSizeKB,
        standalone: options,
      ),
    ];
  }

  /// Scans a directory (e.g. `lib/`) for all Dart files containing `@GenerateAssets`.
  static List<AssetConfig> scanDirectory(String dirPath) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return const [];

    final configs = <AssetConfig>[];
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is File &&
          entity.path.endsWith('.dart') &&
          !entity.path.endsWith('.g.dart')) {
        configs.addAll(parseFile(entity.path));
      }
    }
    return configs;
  }

  static AssetConfig? _extractConfig(
    ClassDeclaration classDecl,
    Annotation annotation,
    String targetFilePath,
  ) {
    final args = annotation.arguments?.arguments;
    var folderName = '';
    var folders = <String>[];
    var exclude = <String>[];
    var recursive = false;
    int? maxImageSizeKB;
    var configuredClassName = '';

    if (args != null) {
      for (final dynamic arg in args) {
        final typeName = arg.runtimeType.toString();
        if (!typeName.startsWith('NamedArgument') &&
            !typeName.startsWith('NamedExpression')) {
          continue;
        }

        String? name;
        Expression? expression;

        try {
          final dynamic argName = arg.name;
          if (argName != null) {
            try {
              final dynamic label = argName.label;
              name = label is SimpleIdentifier ? label.name : label?.toString();
            } catch (_) {}
            name ??= (argName.lexeme as String?);
          }
        } catch (_) {}

        try {
          final dynamic expr = arg.argumentExpression;
          if (expr is Expression) {
            expression = expr;
          }
        } catch (_) {}
        if (expression == null) {
          try {
            final dynamic expr = arg.expression;
            if (expr is Expression) {
              expression = expr;
            }
          } catch (_) {}
        }

        if (name == null || expression == null) continue;

        switch (name) {
          case 'folder':
            if (expression is SimpleStringLiteral) {
              folderName = expression.value;
            }
          case 'folders':
            if (expression is ListLiteral) {
              folders = expression.elements
                  .whereType<SimpleStringLiteral>()
                  .map((e) => e.value)
                  .toList();
            }
          case 'exclude':
            if (expression is! ListLiteral ||
                expression.elements.any((e) => e is! SimpleStringLiteral)) {
              throw const FormatException(
                'The CLI requires exclude to be a literal list of strings.',
              );
            }
            exclude = expression.elements
                .cast<SimpleStringLiteral>()
                .map((e) => e.value)
                .toList();
          case 'maxImageSizeKB':
            if (expression is NullLiteral) break;
            if (expression is! IntegerLiteral || (expression.value ?? 0) <= 0) {
              throw const FormatException(
                'maxImageSizeKB must be a positive integer literal.',
              );
            }
            maxImageSizeKB = expression.value;
          case 'recursive':
            if (expression is BooleanLiteral) {
              recursive = expression.value;
            }
          case 'className':
            if (expression is SimpleStringLiteral) {
              configuredClassName = expression.value;
            }
        }
      }
    }

    String className = configuredClassName;
    if (className.isEmpty) {
      final dynamic dynClass = classDecl;
      try {
        final dynamic namePart = dynClass.namePart;
        className = (namePart?.typeName?.lexeme as String?) ?? '';
      } catch (_) {}

      if (className.isEmpty) {
        try {
          final dynamic nameToken = dynClass.name;
          className = (nameToken?.lexeme as String?) ?? '';
        } catch (_) {}
      }
    }

    if (folderName.isNotEmpty && folders.isNotEmpty) {
      throw FormatException(
        "Invalid @GenerateAssets usage on '$className': "
        "both 'folder' and 'folders' are provided. Use only one.",
      );
    }

    final targetFolders = folderName.isNotEmpty
        ? [folderName]
        : (folders.isNotEmpty ? folders : <String>[]);

    final outputFilePath = p.setExtension(targetFilePath, '.g.dart');

    return AssetConfig(
      targetFilePath: targetFilePath,
      outputFilePath: outputFilePath,
      className: className,
      folders: targetFolders,
      recursive: recursive,
      exclude: exclude,
      maxImageSizeKB: maxImageSizeKB,
    );
  }
}
