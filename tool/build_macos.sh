#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
if [[ "$(uname -s)" != Darwin || "$(uname -m)" != arm64 ]]; then
  echo 'Building DiPlayer.app requires an Apple silicon Mac with Xcode.' >&2
  exit 1
fi

flutter pub get
flutter build macos --release --config-only
output="$PWD/build/macos"
xcodebuild -workspace macos/Runner.xcworkspace -scheme Runner -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath "$output" \
  "OBJROOT=$output/Build/Intermediates.noindex" "SYMROOT=$output/Build/Products" \
  ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- \
  COMPILER_INDEX_STORE_ENABLE=NO build

app="$output/Build/Products/Release/DiPlayer.app"
while IFS= read -r -d '' binary; do
  if ! file -b "$binary" | grep -q 'Mach-O'; then
    continue
  fi
  archs="$(lipo -archs "$binary")"
  if [[ "$archs" != arm64 ]]; then
    lipo "$binary" -thin arm64 -output "$binary.arm64"
    chmod "$(stat -f '%Lp' "$binary")" "$binary.arm64"
    mv "$binary.arm64" "$binary"
  fi
  [[ "$(lipo -archs "$binary")" == arm64 ]]
done < <(find "$app/Contents" -type f -print0)

while IFS= read -r -d '' framework; do
  codesign --force --sign - "$framework"
done < <(find "$app/Contents/Frameworks" -depth -type d -name '*.framework' -print0)
codesign --force --sign - --entitlements macos/Runner/Release.entitlements "$app"
codesign --verify --deep --strict "$app"
[[ "$(lipo -archs "$app/Contents/MacOS/DiPlayer")" == arm64 ]]

mkdir -p "$output/artifacts"
ditto -c -k --keepParent "$app" "$output/artifacts/DiPlayer-macOS-arm64.zip"
printf 'Built %s\n' "$app"
if [[ "${1:-}" == --run ]]; then open -n "$app"; fi
