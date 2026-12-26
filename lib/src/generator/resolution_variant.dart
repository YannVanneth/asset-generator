/// Directory names Flutter treats as resolution variants, such as `2.0x`.
final _resolutionVariant = RegExp(r'^\d+(\.\d+)?x$');

List<String> foldResolutionVariant(List<String> segments) {
  if (segments.length < 2 ||
      !_resolutionVariant.hasMatch(segments[segments.length - 2])) {
    return segments;
  }
  return [...segments.take(segments.length - 2), segments.last];
}
