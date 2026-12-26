#!/usr/bin/env bash
# Run from the repository root after dart pub get. Set PUB_OFFLINE=1 to use cached dependencies.
set -euo pipefail
root=$PWD
app=$(mktemp -d)
trap 'rm -rf -- "$app"' EXIT
mkdir -p "$app"/{lib,test,assets/{images,icons,data,brands/{default,other},loading}}
cp tool/fixtures/flutter.yaml "$app/pubspec.yaml"
cp tool/fixtures/widgets_test.dart.template "$app/test/widgets_test.dart"
cp example/assets/data/config.json "$app/assets/data/config.json"
for name in images/{logo,logo_dark,logo_km,find,name} brands/{default,other}/logo loading/{frame_10,frame_2}; do
  cp example/assets/images/marketing/banner.png "$app/assets/$name.png"
done
echo '<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24"><rect width="24" height="24"/></svg>' > "$app/assets/icons/icon.svg"
pub_args=()
if [[ ${PUB_OFFLINE:-0} == 1 ]]; then pub_args+=(--offline); fi
function verify_consumer() {
  dart bin/lazy_asset_generator.dart --path "$app"
  (cd "$app" && flutter pub get "${pub_args[@]}" && dart analyze && flutter test --no-pub -r expanded)
}
verify_consumer
# Test a separate local package and an app without the SVG dependency.
mkdir -p "$app/design/lib" "$app/design/assets/images"
cp "$app/assets/images/logo.png" "$app/design/assets/images/logo.png"
cat > "$app/design/pubspec.yaml" <<'YAML'
name: design
environment:
  sdk: ^3.8.0
dependencies:
  flutter:
    sdk: flutter
flutter:
  assets:
    - assets/images/
lazy_asset_generator:
  package: true
  class_name: DesignAssets
YAML
dart bin/lazy_asset_generator.dart --path "$app/design"
sed 's/^  flutter_svg: .*/  design: {path: design}/' "$root/tool/fixtures/flutter.yaml" > "$app/pubspec.yaml"
cat > "$app/test/widgets_test.dart" <<'DART'
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:standalone_test/gen/assets.dart';
import 'package:design/gen/assets.dart' show DesignAssets;

void main() {
  testWidgets('SVG as string and local package images', (tester) async {
    expect(Assets.icons.icon, 'assets/icons/icon.svg');
    const provider = AssetImage(AssetPaths.imagesLogo);
    expect(Assets.images.logo.provider, provider);
    final logo = DesignAssets.images.logo;
    expect(logo.path, 'packages/design/assets/images/logo.png');
    expect(await DesignAssets.load.bytes(logo.path), isNotEmpty);
    await tester.pumpWidget(MaterialApp(home: logo()));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
DART
verify_consumer
