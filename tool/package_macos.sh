#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."
: "${MACOS_APPLICATION_IDENTITY:?A Developer ID Application identity is required}"
: "${MACOS_INSTALLER_IDENTITY:?A Developer ID Installer identity is required}"
: "${MACOS_NOTARY_PROFILE:?A notarytool keychain profile is required}"
output="$PWD/build/macos"
app="$output/Build/Products/Release/DiPlayer.app"
package="$output/artifacts/DiPlayer-macOS-arm64.pkg"
signature=(--force --timestamp --options runtime --sign "$MACOS_APPLICATION_IDENTITY")
[[ "$(lipo -archs "$app/Contents/MacOS/DiPlayer")" == arm64 ]]

while IFS= read -r -d '' framework; do
  codesign "${signature[@]}" "$framework"
done < <(find "$app/Contents/Frameworks" -depth -type d -name '*.framework' -print0)
codesign "${signature[@]}" --entitlements macos/Runner/Release.entitlements "$app"
codesign --verify --deep --strict "$app"
productbuild --component "$app" /Applications --sign "$MACOS_INSTALLER_IDENTITY" "$package"
notary=(--keychain-profile "$MACOS_NOTARY_PROFILE")
if [[ -n "${MACOS_NOTARY_KEYCHAIN:-}" ]]; then notary+=(--keychain "$MACOS_NOTARY_KEYCHAIN"); fi
xcrun notarytool submit "$package" "${notary[@]}" --wait
xcrun stapler staple "$package"
xcrun stapler validate "$package"
pkgutil --check-signature "$package"
plutil -extract CFBundleShortVersionString raw -o "$output/artifacts/macos.version" "$app/Contents/Info.plist"
plutil -extract CFBundleVersion raw -o "$output/artifacts/macos.build" "$app/Contents/Info.plist"
