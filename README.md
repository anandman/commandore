# Commandore

Your coding-agent fleet, within reach. Native iPhone/iPad app and interactive Home Screen widgets, with a classic Mac-inspired appearance.

<img src="docs/images/commandore-mark-source.png" alt="Commandore: a retro keyboard computer beneath rainbow lines" width="180">

Commandore shows Claude Code, Codex, Antigravity and OpenCode sessions collected by [Commandore Core](https://github.com/anandman/commandore-core). Antigravity and OpenCode remain Untested. Review Done, manage manual Blocked status and Work/Monitor roles, and open supported sessions in their official applications.

## Current architecture

This first extracted release connects to [Wokintosh](https://github.com/anandman/wokintosh)'s existing private publisher. Wokintosh remains the collection and shared-state authority; enable selected Agent widgets in Settings → iPhone & iPad. The dashboard window may be closed, but the Mac app and machine must stay running.

Publishing remains tied to selected dashboard widgets in this milestone. A standalone shared service, independent publication, a native Mac agent app, OSC 7501, notifications and in-app conversations are later work.

## Build your own

Use Xcode 27+, XcodeGen 2.46+, an Apple Account configured for development signing, and iOS/iPadOS 17+. The universal app includes medium/large widgets and full-width extra-large iPad sizes, plus the tall family on supported iPadOS versions. No TestFlight distribution is provided yet. See the [complete installation and widget guide](docs/INSTALL.md), including signing-account limits.

    git clone https://github.com/anandman/commandore.git
    cd commandore
    cp ios/Config/Signing.local.xcconfig.example ios/Config/Signing.local.xcconfig

Set DEVELOPMENT_TEAM in the ignored local file. Default identifiers are dev.commandore.mobile, dev.commandore.mobile.agents and group.dev.commandore.mobile.shared. Developers may use their own matching identifiers; update local signing settings and let Xcode provision matching capabilities.

    xcodegen generate --spec ios/project.yml
    open ios/Commandore.xcodeproj

Choose your trusted iPhone/iPad in Xcode and Run. Alternatively:

    ./script/install_ios.sh --device DEVICE_UDID
    ./script/install_ios.sh --build-only

The install script validates signed App Group and Keychain Sharing capabilities before installing. Keep build products outside Dropbox. The app pins Commandore Core 0.1.0 from GitHub; no dashboard checkout is needed.

## Pair and add widgets

1. Keep Tailscale connected on the publishing Mac and mobile device.
2. In Wokintosh Settings → iPhone & iPad, enable publishing and choose an Agents widget. Use the existing private HTTPS/Tailscale Serve setup and show its pairing code.
3. Open Commandore Settings, choose Scan pairing code, or paste the code. Allow Agent controls on the publisher if you want review/status actions.
4. Add Commandore → Agents from the Home Screen widget gallery and select the desired published list if prompted.

This is a new app identity. It installs alongside the old Wokintosh companion, and needs fresh pairing and fresh widgets. It does not inherit the old app's Keychain or App Group contents.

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
