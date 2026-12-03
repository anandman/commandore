# Commandore Alpha

Your coding-agent fleet, within reach. Native iPhone/iPad app and interactive Home Screen widgets, with a classic Mac-inspired appearance.

<img src="docs/images/commandore-mark-source.png" alt="Commandore: a retro keyboard computer beneath rainbow lines" width="180">

Commandore shows Claude Code, Codex, Antigravity and OpenCode sessions collected by [FleetBridge](https://github.com/anandman/fleetbridge). Antigravity and OpenCode remain Untested. Review Done, manage manual Blocked status and Work/Monitor roles, and open supported sessions in their official applications.

## Current architecture

Commandore connects to the independent FleetBridge service on your Mac. It owns machine polling, Agent lists and shared review/Blocked/background-role state. Wokintosh installs/configures it automatically; no dashboard Agents widget is required, and Wokintosh may close while the service keeps updating your phone/tablet.

In Wokintosh Settings → iPhone & iPad, enable publishing and choose the service-owned **Fleet** list or another Agent list. Each list has independent machine/provider/helper/inactive/Done-collapse filters. Existing Commandore pairing and list IDs survive the migration. Keep the publishing Mac awake and signed in, with Tailscale connected.

This remains an **Alpha**, not a finished 1.0 product. The existing presentation stays for this service milestone. Native source-side Music/Calendar readers remain in Wokintosh; compact/native presentation changes, mobile machine/music views, OSC 7501 and in-app conversations are later work.

## Build your own

Use Xcode 27+, XcodeGen 2.46+, an Apple Account configured for development signing, and iOS/iPadOS 17+. The universal app includes medium/large widgets and full-width extra-large iPad sizes, plus the tall family on supported iPadOS versions. No TestFlight distribution is provided yet. See the [complete installation and widget guide](docs/INSTALL.md), including signing-account limits.

    git clone https://github.com/anandman/commandore.git
    cd commandore
    cp ios/Config/Signing.local.xcconfig.example ios/Config/Signing.local.xcconfig

Set DEVELOPMENT_TEAM in the ignored local file. The default bundle IDs are `dev.commandore.mobile`, `dev.commandore.mobile.agents` and `dev.commandore.mobile.notification-service`. The app and both extensions use the `group.dev.commandore.mobile.shared` App Group. Developers may use their own matching identifiers; update local signing settings and let Xcode provision matching capabilities.

    xcodegen generate --spec ios/project.yml
    open ios/Commandore.xcodeproj

Choose your trusted iPhone/iPad in Xcode and Run. Alternatively:

    ./script/install_ios.sh --device DEVICE_UDID
    ./script/install_ios.sh --build-only

Before installing, the script validates the signed app, widget and notification service, including the shared Keychain and App Group capabilities and any app Push Notifications capability. Keep build products outside Dropbox. The app pins the same immutable FleetBridge revision as Wokintosh, using only FleetBridgeCore. No dashboard/backend sibling checkout is needed, and the service/collector are not bundled into the iOS app.

## Pair and add widgets

1. Keep Tailscale connected on the publishing Mac and mobile device.
2. In Wokintosh Settings → iPhone & iPad, enable publishing and choose Fleet or another Agent list. Use the existing private HTTPS/Tailscale Serve setup and show its pairing code.
3. Open Commandore Settings, choose Scan pairing code, or paste the code. Allow Agent controls on the publisher if you want review/status actions.
4. Add Commandore → Agents from the Home Screen widget gallery and select the desired published list if prompted.
5. If your app and publishing Mac are configured for push, open Commandore Settings to opt into **Needs You** or **Done** alerts for the selected Agent list. Commandore 1.0.3 Alpha (build 4) can show the agent name and a short verified status while the app is closed. The device decrypts the preview with the existing pairing key. When a preview cannot be decrypted, the generic alert still appears.

Commandore has a different identity from the retired Wokintosh companion, so moving from that old app requires fresh pairing/widgets. Updates within Commandore retain its existing Keychain, App Group, pairing and widget selections.

## Verify

    python3 -m unittest discover -s script/tests -v
    xcodebuild -project ios/Commandore.xcodeproj -scheme Commandore -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test

Use a simulator available in your Xcode installation. Source tests cover widget rendering, provider artwork, pairing/cache behavior, routes and shared controls. Widget refresh remains system-budgeted; the displayed observation time exposes stale data.

## Preview gallery

These existing interface previews use fictional sessions. Commandore retains these layouts and provider icons, with the new application name and mark.

<p><img src="docs/images/ios-app.png" alt="Agent app with fictional sessions" width="250"> <img src="docs/images/ios-widget-large.png" alt="Large Agent widget" width="300"></p>

![Full-width iPad widget](docs/images/ios-widget-ipad.png)

## Provenance

Extracted from anandman/wokintosh at commit 8466f16b0fc8f8f3a2ae798313383f100ee82ac5. Existing behavior and provider artwork are retained; the new Commandore mark is documented in [Branding](docs/BRANDING.md). See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
