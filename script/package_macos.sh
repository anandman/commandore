#!/usr/bin/env bash
# Produce a signed, notarized Universal DMG. Publishing is a separate step.
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
: "${COMMANDORE_MAC_SIGNING_IDENTITY:?Set a Developer ID Application signing identity}"
: "${COMMANDORE_MAC_NOTARY_PROFILE:?Set a saved notarytool Keychain profile}"
stage=$(mktemp -d /private/tmp/commandore-distribution.XXXXXX)
build_dir=${COMMANDORE_MAC_RELEASE_BUILD_DIR:-"$stage/build"}
mount="$stage/mounted"
mounted=false
cleanup() {
    if [[ "$mounted" == true ]]; then hdiutil detach "$mount" >&2 || true; fi
    printf 'Release files and logs: %s\n' "$stage"
}
trap cleanup EXIT

xcrun notarytool history --keychain-profile "$COMMANDORE_MAC_NOTARY_PROFILE" --output-format json >/dev/null
xcodegen generate --spec "$root/macos/project.yml"
xcodebuild -project "$root/macos/CommandoreMac.xcodeproj" -scheme CommandoreMac \
    -configuration Release -destination 'generic/platform=macOS' -derivedDataPath "$build_dir" \
    'ARCHS=arm64 x86_64' ONLY_ACTIVE_ARCH=NO CODE_SIGNING_ALLOWED=NO build >"$stage/build.log"

payload="$stage/payload"
app="$payload/Commandore.app"
mkdir "$payload"
ditto "$build_dir/Build/Products/Release/Commandore.app" "$app"
plist="$app/Contents/Info.plist"
version=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$plist")
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$plist")" == dev.commandore.macos ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print LSMinimumSystemVersion' "$plist")" == 14.0 ]]
architectures=$(lipo -archs "$app/Contents/MacOS/Commandore")
[[ "$architectures" == "arm64 x86_64" || "$architectures" == "x86_64 arm64" ]]
test -s "$app/Contents/Resources/Commandore.icns"
widget="$app/Contents/PlugIns/CommandoreDesktopWidget.appex"
widget_plist="$widget/Contents/Info.plist"
widget_binary=$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$widget_plist")
widget_architectures=$(lipo -archs "$widget/Contents/MacOS/$widget_binary")
[[ "$widget_architectures" == "arm64 x86_64" || "$widget_architectures" == "x86_64 arm64" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$widget_plist")" == "$version" ]]
[[ "$(/usr/libexec/PlistBuddy -c 'Print NSExtension:NSExtensionPointIdentifier' "$widget_plist")" == com.apple.widgetkit-extension ]]
cp "$root/LICENSE" "$root/THIRD_PARTY_NOTICES.md" "$app/Contents/Resources/"
"$root/script/stage_fleetbridge.sh" "$app" "$build_dir" release "$COMMANDORE_MAC_SIGNING_IDENTITY"

notarize() {
    local artifact="$1" report="$2"
    xcrun notarytool submit "$artifact" --keychain-profile "$COMMANDORE_MAC_NOTARY_PROFILE" \
        --wait --output-format json >"$report"
    python3 - "$report" <<'PY'
import json
import sys
with open(sys.argv[1]) as file:
    result = json.load(file)
print("Notarization", result.get("status"), result.get("id"))
if result.get("status") != "Accepted":
    raise SystemExit("Notarization failed. See the saved submission report.")
PY
}

"$root/script/sign_macos_app.sh" "$app" "$COMMANDORE_MAC_SIGNING_IDENTITY"
ditto -c -k --norsrc --keepParent "$app" "$stage/submission.zip"
notarize "$stage/submission.zip" "$stage/app-notarization.json"
xcrun stapler staple "$app"
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"

name="Commandore-${version}-macOS-universal"
dmg="$stage/$name.dmg"
ln -s /Applications "$payload/Applications"
hdiutil create -volname "Commandore $version" -srcfolder "$payload" -format UDZO "$dmg"
codesign --sign "$COMMANDORE_MAC_SIGNING_IDENTITY" --timestamp "$dmg"
codesign --verify --strict "$dmg"
notarize "$dmg" "$stage/dmg-notarization.json"
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"
hdiutil verify "$dmg"
spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg"

mkdir "$mount"
hdiutil attach "$dmg" -readonly -nobrowse -mountpoint "$mount"
mounted=true
codesign --verify --deep --strict "$mount/Commandore.app"
xcrun stapler validate "$mount/Commandore.app"
[[ "$(readlink "$mount/Applications")" == /Applications ]]
(cd "$stage" && shasum -a 256 "$name.dmg" > "$name-SHA256SUMS.txt")
