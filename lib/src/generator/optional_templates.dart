const variantSource = r'''
extension AssetVariants on AssetGraphic {
  AssetGraphic variant(String suffix) {
    final dot = path.lastIndexOf('.');
    final candidate = '${path.substring(0, dot)}_$suffix${path.substring(dot)}';
    return _variants[candidate] ?? this;
  }

  _ui.Widget themed(_ui.BuildContext context) =>
      variant(_ui.Theme.of(context).brightness.name)();
  _ui.Widget localized(_ui.BuildContext context) {
    final locale = _ui.Localizations.localeOf(context);
    final exact = variant(locale.toString());
    return (identical(exact, this) ? variant(locale.languageCode) : exact)();
  }
  _ui.Widget adaptive() => variant(_foundation.kIsWeb ? 'web' :
      _foundation.defaultTargetPlatform.name.toLowerCase())();
  _ui.Widget active() => variant('active')();
  _ui.Widget toggle({required bool selected}) =>
      (selected ? variant('active') : this)();
}
''';

const animationSource = r'''
extension AssetAnimation on AssetGroup<AssetRaster> {
  _ui.Widget animate({int fps = 24, bool repeat = true}) {
    if (fps <= 0 || fps > 1000) throw ArgumentError.value(fps, 'fps');
    final pattern = RegExp(r'(\d+)\.[^.]+$');
    final frames = values.where(pattern.hasMatch).toList()
      ..sort((a, b) {
        final left = BigInt.parse(pattern.firstMatch(a)![1]!);
        final right = BigInt.parse(pattern.firstMatch(b)![1]!);
        final order = left.compareTo(right);
        return order == 0 ? a.compareTo(b) : order;
      });
    if (frames.isEmpty) return const _ui.SizedBox.shrink();
    return _Frames(frames, fps, repeat);
  }
}

class _Frames extends _ui.StatefulWidget {
  const _Frames(this.paths, this.fps, this.repeat);
  final List<String> paths;
  final int fps;
  final bool repeat;

  @override
  _ui.State<_Frames> createState() => _FramesState();
}

class _FramesState extends _ui.State<_Frames> with _ui.SingleTickerProviderStateMixin {
  late final _ui.AnimationController _clock;

  void _start() {
    _clock.duration = Duration(microseconds: (1000000 * widget.paths.length / widget.fps).round());
    _clock.reset();
    if (widget.repeat) {
      _clock.repeat();
    } else {
      _clock.forward();
    }
  }

  @override
  void initState() {
    super.initState();
    _clock = _ui.AnimationController(vsync: this);
    _start();
  }

  @override
  void didUpdateWidget(_Frames oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fps != widget.fps || oldWidget.repeat != widget.repeat ||
        oldWidget.paths.length != widget.paths.length) _start();
  }

  @override
  void dispose() {
    _clock.dispose();
    super.dispose();
  }

  @override
  _ui.Widget build(_ui.BuildContext context) => _ui.AnimatedBuilder(
    animation: _clock, builder: (context, child) {
      final index = _math.min((_clock.value * widget.paths.length).floor(), widget.paths.length - 1);
      return _ui.Image.asset(widget.paths[index], gaplessPlayback: true);
    });
}
''';

const gallerySource = r'''
class AssetGallery extends StatefulWidget {
  const AssetGallery({super.key, this.assets});
  final List<String>? assets;
  @override
  State<AssetGallery> createState() => _GalleryState();
}

class _GalleryState extends State<AssetGallery> {
  String query = '';
  bool dark = false;

  @override
  Widget build(BuildContext context) {
    final paths = (widget.assets ?? _items.keys).where((path) =>
        _items.containsKey(path) && path.toLowerCase().contains(query)).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Asset gallery'), actions: [
        IconButton(tooltip: 'Switch preview background', icon: const Icon(Icons.contrast),
          onPressed: () => setState(() => dark = !dark)),
      ]),
      body: Column(children: [
        TextField(decoration: const InputDecoration(labelText: 'Filter by path or extension'),
            onChanged: (text) => setState(() => query = text.toLowerCase())),
        Expanded(child: ListView.builder(itemCount: paths.length, itemBuilder: (context, i) {
          final path = paths[i];
          final item = _items[path]!;
          return ListTile(
            leading: ColoredBox(color: dark ? Colors.black : Colors.white,
                child: SizedBox.square(dimension: 48, child: item.$1())),
            title: Text(item.$2),
            subtitle: Text(item.$3),
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              IconButton(tooltip: 'Copy path', icon: const Icon(Icons.copy),
                onPressed: () => Clipboard.setData(ClipboardData(text: path))),
              IconButton(tooltip: 'Copy accessor', icon: const Icon(Icons.code),
                onPressed: () => Clipboard.setData(ClipboardData(text: item.$2))),
            ]),
          );
        })),
      ]),
    );
  }
}
''';
