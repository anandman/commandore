#!/usr/bin/env bash
# Sign nested code first and derive the Mac widget app group from the signer.
set -euo pipefail

app=${1:?Pass the Mac app bundle}
identity=${2:--}
widget="$app/Contents/PlugIns/CommandoreDesktopWidget.appex"
helper="$app/Contents/Helpers/fleetbridge"
test -d "$widget"
codesign --verify --strict "$helper"

temporary=$(mktemp -d /private/tmp/commandore-mac-entitlements.XXXXXX)
trap 'rm -rf "$temporary"' EXIT
team=""
sign_options=()
if [[ "$identity" != - ]]; then
    team=$(codesign -d --verbose=4 "$helper" 2>&1 | awk -F= '$1=="TeamIdentifier"{print $2}')
    [[ "$team" =~ ^[A-Z0-9]{10}$ ]]
    sign_options=(--options runtime --timestamp)
fi

python3 - "$app" "$widget" "$team" "$temporary" <<'PY'
import plistlib
import sys
from pathlib import Path

app, widget, team, output = sys.argv[1:]
app_entitlements = {}
widget_entitlements = {"com.apple.security.app-sandbox": True}
group = f"{team}.dev.commandore.macos.widgets" if team else None
if group:
    app_entitlements["com.apple.security.application-groups"] = [group]
    widget_entitlements["com.apple.security.application-groups"] = [group]
for bundle in (app, widget):
    info = Path(bundle) / "Contents/Info.plist"
    values = plistlib.loads(info.read_bytes())
    if group:
        values["CommandoreWidgetAppGroup"] = group
    else:
        values.pop("CommandoreWidgetAppGroup", None)
    info.write_bytes(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))
Path(output, "app.plist").write_bytes(plistlib.dumps(app_entitlements))
Path(output, "widget.plist").write_bytes(plistlib.dumps(widget_entitlements))
PY

codesign --force --sign "$identity" ${sign_options[@]+"${sign_options[@]}"} --entitlements "$temporary/widget.plist" "$widget"
codesign --force --sign "$identity" ${sign_options[@]+"${sign_options[@]}"} --entitlements "$temporary/app.plist" "$app"
codesign --verify --deep --strict "$app"
