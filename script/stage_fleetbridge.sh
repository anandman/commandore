#!/usr/bin/env bash
# Package the resolved FleetBridge runtime and collector before signing Commandore.
set -euo pipefail

root=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
app=${1:?Pass the staged app bundle}
build_dir=${2:?Pass the Xcode derived data directory}
configuration=${3:?Pass debug or release}
identity=${4:--}
checkout="$build_dir/SourcePackages/checkouts/fleetbridge"
resolved="$root/macos/CommandoreMac.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
revision=$(python3 - "$resolved" <<'PY'
import json
import re
import sys
from pathlib import Path

pins = json.loads(Path(sys.argv[1]).read_text())["pins"]
[fleetbridge] = [pin for pin in pins if pin["identity"] == "fleetbridge"]
revision = fleetbridge["state"]["revision"]
if not re.fullmatch(r"[a-f0-9]{40}", revision):
    raise SystemExit("FleetBridge must be resolved to an immutable revision.")
print(revision)
PY
)
[[ "$(git -C "$checkout" rev-parse HEAD)" == "$revision" ]]
[[ -z "$(git -C "$checkout" status --porcelain)" ]]

swift_build=(swift build --package-path "$checkout" --scratch-path "$build_dir/FleetBridgeRuntime" -c "$configuration")
sign_options=(--force --sign "$identity" --identifier dev.fleetbridge.service)
case "$configuration" in
    debug) ;;
    release)
        swift_build+=(--arch arm64 --arch x86_64)
        sign_options+=(--options runtime --timestamp)
        ;;
    *) exit 2 ;;
esac
"${swift_build[@]}" --product fleetbridge
products=$("${swift_build[@]}" --show-bin-path)

resources="$app/Contents/Resources/FleetBridge"
helper="$app/Contents/Helpers/fleetbridge"
mkdir -p "$resources" "$(dirname "$helper")"
install -m 755 "$products/fleetbridge" "$helper"
install -m 644 "$checkout/collector/wokintosh_agent.py" "$resources/wokintosh_agent.py"
install -m 644 "$checkout/LICENSE" "$checkout/THIRD_PARTY_NOTICES.md" "$resources/"
if [[ "$configuration" == release ]]; then
    /usr/bin/strip -S "$helper"
    architectures=$(lipo -archs "$helper")
    [[ "$architectures" == "arm64 x86_64" || "$architectures" == "x86_64 arm64" ]]
fi
codesign "${sign_options[@]}" "$helper"
codesign --verify --strict "$helper"

# Signatures change the executable hash. Generate the manifest from the final bytes.
python3 - "$resources" "$helper" "$revision" <<'PY'
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

resources = Path(sys.argv[1])
helper = Path(sys.argv[2])
version = subprocess.check_output([str(helper), "--version"], text=True, timeout=5).strip()
match = re.fullmatch(r"FleetBridge (\d+\.\d+\.\d+) \(protocol 1\)", version)
if not match:
    raise SystemExit("Unexpected FleetBridge helper version or protocol.")

def sha256(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()

manifest = {
    "version": match[1],
    "protocolVersion": 1,
    "sourceRevision": sys.argv[3],
    "runtimeSHA256": sha256(helper),
    "collectorSHA256": sha256(resources / "wokintosh_agent.py"),
}
(resources / "manifest.json").write_text(json.dumps(manifest, indent=2) + "\n")
PY
