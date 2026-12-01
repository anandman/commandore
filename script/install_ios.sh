#!/bin/bash
set -euo pipefail

usage() {
    cat <<'HELP'
Usage: script/install_ios.sh --device DEVICE_UDID [--team TEAM_ID] [--dry-run]
       script/install_ios.sh --build-only [--team TEAM_ID] [--dry-run]

Requires Xcode iOS/iPadOS development signing and a trusted device. Uses only the
explicitly chosen iPhone or iPad; builds stay under /private/tmp by default.
HELP
}
commandore_ios_device=""
commandore_ios_team=""
commandore_ios_build_only=false
commandore_ios_dry_run=false
while [ "$#" -gt 0 ]; do
    case "$1" in
        --device|--team)
            [ "$#" -ge 2 ] || { usage >&2; exit 2; }
            if [ "$1" = --device ]; then commandore_ios_device=$2; else commandore_ios_team=$2; fi
            shift 2 ;;
        --build-only) commandore_ios_build_only=true; shift ;;
        --dry-run) commandore_ios_dry_run=true; shift ;;
        --help|-h) usage; exit 0 ;;
        *) usage >&2; exit 2 ;;
    esac
done
if ! $commandore_ios_build_only && [ -z "$commandore_ios_device" ]; then usage >&2; exit 2; fi
if [ -n "$commandore_ios_device" ] && ! [[ "$commandore_ios_device" =~ ^[A-Fa-f0-9-]{8,64}$ ]]; then
    printf '%s\n' 'Use the iPhone or iPad UDID from Xcode Devices and Simulators.' >&2; exit 2
fi
if [ -n "$commandore_ios_team" ] && ! [[ "$commandore_ios_team" =~ ^[A-Z0-9]{10}$ ]]; then
    printf '%s\n' 'Use the ten-character Apple developer team ID.' >&2; exit 2
fi
commandore_ios_root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
# Asset thinning changes the signed resources for each device. Keep incremental
# products separate so switching between iPhone and iPad cannot reuse a stale seal.
commandore_ios_default_build=/private/tmp/commandore-ios-device
if [ -n "$commandore_ios_device" ]; then commandore_ios_default_build+="-$commandore_ios_device"; fi
commandore_ios_build=${COMMANDORE_BUILD_DIR:-$commandore_ios_default_build}
python3 - "$commandore_ios_root" "$commandore_ios_build" <<'PY'
import os,sys
source,build=map(os.path.realpath,sys.argv[1:])
if not os.path.isabs(sys.argv[2]) or os.path.commonpath([source,build])==source or 'Dropbox' in build.split(os.sep):
    raise SystemExit('Choose an absolute build directory outside Dropbox.')
PY
commandore_ios_destination='generic/platform=iOS'
if [ -n "$commandore_ios_device" ]; then commandore_ios_destination="platform=iOS,id=$commandore_ios_device"; fi
commandore_ios_command=(xcodebuild -project "$commandore_ios_root/ios/Commandore.xcodeproj" -scheme Commandore -configuration Debug -destination "$commandore_ios_destination" -derivedDataPath "$commandore_ios_build" -allowProvisioningUpdates)
if [ -n "$commandore_ios_device" ]; then commandore_ios_command+=(-allowProvisioningDeviceRegistration); fi
if [ -n "$commandore_ios_team" ]; then commandore_ios_command+=("DEVELOPMENT_TEAM=$commandore_ios_team"); fi
commandore_ios_command+=(build)
commandore_ios_app="$commandore_ios_build/Build/Products/Debug-iphoneos/Commandore.app"
if $commandore_ios_dry_run; then
    printf '%q ' "${commandore_ios_command[@]}"; printf '\n'
    if ! $commandore_ios_build_only; then printf '%q ' xcrun devicectl device install app --device "$commandore_ios_device" "$commandore_ios_app"; printf '\n'; fi
    exit 0
fi
"${commandore_ios_command[@]}"
[ -d "$commandore_ios_app/PlugIns/CommandoreAgentWidget.appex" ] || { printf '%s\n' 'The app is missing its Agent widget.' >&2; exit 1; }
/usr/bin/codesign --verify --deep --strict "$commandore_ios_app"
# An archive can be signed successfully while missing the capabilities shared by
# the app and extension. Refuse installation until both signed bundles have them.
python3 "$commandore_ios_root/script/validate_ios.py" "$commandore_ios_app"
if $commandore_ios_build_only; then
    printf 'Prepared %s\n' "$commandore_ios_app"
else
    xcrun devicectl device install app --device "$commandore_ios_device" "$commandore_ios_app"
    printf '%s\n' 'Installed. Open Commandore on your iPhone or iPad to pair it with your Mac.'
fi
