// Runtime declarations copied into the standalone output. No generator imports.
const groupSource = r'''
abstract class AssetGroup<T> {
  const AssetGroup(this._prefix, this.values);

  final String _prefix;
  final List<String> values;
  int get count => values.length;
  bool get isEmpty => values.isEmpty;
  List<String> get names => [for (final path in values) path.substring(_prefix.length)];

  T fromPath(String path);

  /// A relative path wins. An ambiguous short name returns null.
  T? find(String key) {
    String? match;
    var ambiguous = false;
    for (final path in values) {
      final relative = path.substring(_prefix.length);
      if (relative == key) return fromPath(path);
      final file = relative.split('/').last;
      final dot = file.lastIndexOf('.');
      final stem = dot <= 0 ? file : file.substring(0, dot);
      if (file == key || stem == key ||
          (dot > 0 && relative.substring(0, relative.length - file.length + dot) == key)) {
        if (match != null) ambiguous = true;
        match = path;
      }
    }
    return ambiguous || match == null ? null : fromPath(match);
  }

  bool exists(String key) => find(key) != null;
  T? random([_math.Random? generator]) => isEmpty ? null
      : fromPath(values[(generator ?? _math.Random()).nextInt(count)]);
  List<T> byExtension(String extension) {
    final suffix = '.${extension.toLowerCase().replaceFirst(RegExp(r'^\.'), '')}';
    return values.where((p) => p.toLowerCase().endsWith(suffix)).map(fromPath).toList();
  }
  List<T> search(String query) => values.where((p) =>
      p.substring(_prefix.length).toLowerCase().contains(query.toLowerCase())).map(fromPath).toList();
  List<T> startsWith(String prefix) => values.where((p) =>
      p.substring(_prefix.length).startsWith(prefix)).map(fromPath).toList();
}
''';

const loaderSource = r'''
class AssetLoader {
  const AssetLoader([this.bundle]);
  final _services.AssetBundle? bundle;
  _services.AssetBundle get _source => bundle ?? _services.rootBundle;
  Future<String> text(String path) => _source.loadString(path);
  Future<Object?> json(String path) async => _convert.jsonDecode(await text(path));
  Future<T> decode<T>(String path, T Function(Map<String, dynamic>) parse) async =>
      parse(await json(path) as Map<String, dynamic>);
  Future<_typed.Uint8List> bytes(String path) async => _typed.Uint8List.sublistView(await _source.load(path));
  Future<String> base64(String path) async => _convert.base64Encode(await bytes(path));
  Future<String> dataUri(String path, {String mimeType = 'application/octet-stream'}) async =>
      Uri.dataFromBytes(await bytes(path), mimeType: mimeType).toString();
}
''';

const imageBaseSource = r'''
abstract class AssetGraphic {
  const AssetGraphic(this.path);
  final String path;
  bool get isSvg => ext == 'svg' || ext == 'vec';
  String get name => path.split('/').last;
  String get stem => name.substring(0, name.lastIndexOf('.'));
  String get ext => name.substring(name.lastIndexOf('.') + 1).toLowerCase();

  _ui.Widget call({double? width, double? height, _ui.BoxFit fit = _ui.BoxFit.contain,
      String? semanticLabel, _ui.Color? color, AssetGraphic? fallback});

  _ui.Widget icon({double size = 24, _ui.Color? color, String? semanticLabel}) =>
      call(width: size, height: size, color: color, semanticLabel: semanticLabel);

  _ui.Widget button({required _ui.VoidCallback? onPressed, required String tooltip,
      double size = 24, _ui.Color? color}) =>
      _ui.IconButton(onPressed: onPressed, tooltip: tooltip,
        icon: icon(size: size, color: color));
}
''';

const metadataSource = r'''
extension AssetMetadata on AssetGraphic {
  int? get size => _metadata[path]?.$1;
  int? get width => _metadata[path]?.$2;
  int? get height => _metadata[path]?.$3;
  double? get aspectRatio {
    final w = width;
    final h = height;
    return w != null && h != null && h > 0 ? w / h : null;
  }
}
''';

const hashMetadataSource = r'''
extension AssetHashMetadata on AssetGraphic {
  String? get hash => _hashes[path];
}
''';

const rasterSource = r'''
class AssetRaster extends AssetGraphic {
  const AssetRaster(super.path);
  _ui.AssetImage get provider => _ui.AssetImage(path);

  @override
  _ui.Image call({double? width, double? height, _ui.BoxFit fit = _ui.BoxFit.contain,
      String? semanticLabel, _ui.Color? color, AssetGraphic? fallback}) =>
    _ui.Image(image: provider, width: width, height: height, fit: fit, color: color,
        semanticLabel: semanticLabel, errorBuilder: fallback == null ? null :
        (context, error, stack) => fallback(width: width, height: height,
          fit: fit, semanticLabel: semanticLabel, color: color));

  Future<void> preload(_ui.BuildContext context) => _ui.precacheImage(provider, context);
  _ui.CircleAvatar avatar({double? radius}) =>
      _ui.CircleAvatar(backgroundImage: provider, radius: radius);
  _ui.BoxDecoration decoration({_ui.BoxFit fit = _ui.BoxFit.cover}) =>
      _ui.BoxDecoration(image: _ui.DecorationImage(image: provider, fit: fit));
  _ui.Widget background({required _ui.Widget child, _ui.BoxFit fit = _ui.BoxFit.cover}) =>
      _ui.DecoratedBox(decoration: decoration(fit: fit), child: child);

  _ui.Widget thumbnail(double size, {String? semanticLabel}) {
    if (!size.isFinite || size <= 0) throw ArgumentError.value(size, 'size');
    return _ui.Builder(builder: (context) {
      final pixels = _math.max(1, (size * _ui.MediaQuery.devicePixelRatioOf(context)).round());
      return _ui.Image(image: _ui.ResizeImage(provider, width: pixels, height: pixels,
          policy: _ui.ResizeImagePolicy.fit, allowUpscaling: false),
          width: size, height: size, fit: _ui.BoxFit.contain, semanticLabel: semanticLabel);
    });
  }

  _ui.Widget network(String url, {AssetGraphic? error, double? width, double? height,
      _ui.BoxFit fit = _ui.BoxFit.cover, String? semanticLabel}) =>
    _ui.Image.network(url, width: width, height: height, fit: fit,
      semanticLabel: semanticLabel,
      frameBuilder: (context, child, frame, sync) => sync || frame != null ? child :
          call(width: width, height: height, fit: fit, semanticLabel: semanticLabel),
      errorBuilder: (context, exception, stack) => (error ?? this)(
          width: width, height: height, fit: fit, semanticLabel: semanticLabel));
}

extension AssetPreloading<T> on AssetGroup<T> {
  Future<void> preload(_ui.BuildContext context, {int concurrency = 4}) async {
    if (concurrency <= 0) throw ArgumentError.value(concurrency, 'concurrency');
    final rasters = values.where(_rasterPath).toList();
    for (var i = 0; i < rasters.length; i += concurrency) {
      if (!context.mounted) return;
      final end = _math.min(i + concurrency, rasters.length);
      await Future.wait([
        for (var j = i; j < end; j++)
          _ui.precacheImage(_ui.AssetImage(rasters[j]), context),
      ]);
    }
  }
}

bool _rasterPath(String path) =>
    const {'png', 'jpg', 'jpeg', 'webp', 'gif', 'bmp', 'wbmp'}.contains(path.split('.').last.toLowerCase());
''';

const svgSource = r'''
class AssetSvg extends AssetGraphic {
  const AssetSvg(super.path);

  @override
  _svg.SvgPicture call({double? width, double? height, _ui.BoxFit fit = _ui.BoxFit.contain,
      String? semanticLabel, _ui.Color? color, AssetGraphic? fallback}) =>
    _svg.SvgPicture.asset(path, width: width, height: height, fit: fit,
      semanticsLabel: semanticLabel,
      colorFilter: color == null ? null : _ui.ColorFilter.mode(color, _ui.BlendMode.srcIn),
      errorBuilder: fallback == null ? null : (context, error, stack) =>
          fallback(width: width, height: height, fit: fit, semanticLabel: semanticLabel, color: color));
}
''';

const vecSource = r'''
class AssetVec extends AssetGraphic {
  const AssetVec(super.path);

  @override
  _vg.VectorGraphic call({double? width, double? height, _ui.BoxFit fit = _ui.BoxFit.contain,
      String? semanticLabel, _ui.Color? color, AssetGraphic? fallback}) =>
    _vg.VectorGraphic(
      loader: _vg.AssetBytesLoader(path),
      width: width,
      height: height,
      fit: fit,
      semanticsLabel: semanticLabel,
      colorFilter: color == null ? null : _ui.ColorFilter.mode(color, _ui.BlendMode.srcIn),
    );
}
''';

const shaderSource = r'''
class AssetShader {
  const AssetShader(this.path);
  final String path;
  String get name => path.split('/').last;
  Future<_dartUi.FragmentProgram> load() => _dartUi.FragmentProgram.fromAsset(path);
}
''';
