#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
build_dir=${COMMANDORE_MAC_BUILD_DIR:-/private/tmp/commandore-macos-$(id -u)}
case "$build_dir" in
    /*) ;;
    *) printf '%s\n' 'Use an absolute macOS build directory.' >&2; exit 2 ;;
esac
app="$build_dir/Build/Products/Debug/Commandore.app"
mode=${1:-}
case "$mode" in
    ""|--build-only|--preview|--verify) ;;
    *) printf '%s\n' 'Usage: script/build_and_run.sh [--build-only|--preview|--verify]' >&2; exit 2 ;;
esac

if [[ "$mode" != --build-only ]]; then
    while read -r pid; do
        [[ -n "$pid" ]] || continue
        path=$(ps -p "$pid" -o comm=)
        if [[ "$path" == "$app/Contents/MacOS/Commandore" ]]; then
            kill -TERM "$pid"
        fi
    done < <(pgrep -x Commandore || true)
fi

xcodegen generate --spec "$root/macos/project.yml"
xcodebuild -project "$root/macos/CommandoreMac.xcodeproj" -scheme CommandoreMac \
    -destination 'platform=macOS' -derivedDataPath "$build_dir" CODE_SIGNING_ALLOWED=NO build
identity=${COMMANDORE_MAC_DEBUG_SIGNING_IDENTITY:--}
"$root/script/stage_fleetbridge.sh" "$app" "$build_dir" debug "$identity"
"$root/script/sign_macos_app.sh" "$app" "$identity"
printf 'Built %s\n' "$app"

case "$mode" in
    --build-only) ;;
    --preview) open -n "$app" --args --preview ;;
    --verify)
        open -n "$app"
        for _ in {1..20}; do
            if pgrep -f "$app/Contents/MacOS/Commandore" >/dev/null; then exit 0; fi
            sleep 0.25
        done
        printf '%s\n' 'Commandore did not remain running.' >&2
        exit 1 ;;
    "") open -n "$app" ;;
esac
