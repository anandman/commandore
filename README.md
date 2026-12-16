# Commandore Alpha

Your coding-agent fleet, within reach. Native Mac, iPhone and iPad apps, plus interactive widgets for the Mac desktop and mobile Home Screen.

<img src="docs/images/commandore-mark-source.png" alt="Commandore: a retro keyboard computer beneath rainbow lines" width="180">

Commandore shows Claude Code, Codex, Antigravity and OpenCode sessions collected by [FleetBridge](https://github.com/anandman/fleetbridge). Antigravity and OpenCode remain Untested. Review Done, manage manual Blocked status and Work/Monitor roles, and open supported sessions in their official applications.

## Current architecture

Commandore connects to the independent FleetBridge service on your Mac. It owns machine polling, Agent lists and shared review/Blocked/background-role state. Both desktop apps bundle and install FleetBridge; no dashboard Agents widget is required, and Wokintosh may close while the service keeps updating your phone/tablet.

In Wokintosh Settings → iPhone & iPad, enable publishing and choose the service-owned **Fleet** list or another Agent list. Each list has independent machine/provider/helper/inactive/Done-collapse filters. Existing Commandore pairing and list IDs survive the migration. Keep the publishing Mac awake and signed in, with Tailscale connected.

This is an **Alpha**. FleetBridge Sources provides native Music and Calendar readings on macOS. On iPhone and iPad, Commandore adds Home Screen widgets for Now Playing and System.

## Commandore for macOS

[Download Commandore for macOS](https://github.com/anandman/commandore/releases/tag/macos-v1.0.4). Open the disk image and drag **Commandore** into **Applications**. The Universal build supports Apple silicon and Intel Macs running macOS 14 or later.

On first launch, Commandore installs the bundled FleetBridge service and collector for your macOS account. If Wokintosh or Commandore already installed a compatible FleetBridge service of the same version or newer, Commandore reuses it and its saved configuration. Local collection requires Python 3.10 or later.

- **Use an existing fleet.** Open **Settings → Fleet**, then paste a pairing code or import an image of the QR code from Wokintosh’s **iPhone & iPad** settings on the publishing Mac. The Mac app uses the same private Tailscale feed and shared agent state as the mobile client. Select **This Mac** to return to local collection.
- **Host a fleet on this Mac.** In **Settings → Machines**, connect to an existing collector using a trusted SSH host and path, or install the bundled collector and connect. Machines are saved in the shared local FleetBridge configuration. Manage machines for a published fleet on its publishing Mac.

The standalone Mac app uses the same agent rows, Status/Recent/Machine sorting, Compact/Normal layouts and Earlier Done view as iPhone and iPad. Use a row’s context menu for manual Blocked status, background tasks or session details. Agent actions update FleetBridge, so they apply across clients.

FleetBridge continues collecting after either desktop app closes. The optional menu bar shortcut and the **Native app** or **Rex when available** choice are in Commandore Settings. Enable Rex Remote Control on this Mac. For a paired fleet, connect Rex to the session’s machine with a trusted SSH endpoint. Commandore matches the collector’s host identity and the active Rex pane. Paired SSH routing uses the standard `~/.local/bin/wokintosh-agent` location and falls back to the provider app if a pane can’t be verified.

- **Mac widgets.** Open Commandore and choose a fleet, then add **Commandore → Agents** from **Edit Widgets** on the desktop or in Notification Center. The medium and large widgets follow your selected list, open sessions through your preferred route, and support **Review Done** while Commandore is running. The **As of** time marks the most recent source reading.
- **Mac notifications.** Open **Settings → Notifications** to opt into **Needs You** and **Done** independently. Alerts use macOS Notification Center and the selected list. Commandore updates the widgets and observes new alerts while it runs, including with its window closed.

With Xcode and XcodeGen installed, run:

    ./script/build_and_run.sh

Use `--build-only` to produce the Mac bundle without opening it, or `--preview` to see a fictional list. Set `COMMANDORE_MAC_DEBUG_SIGNING_IDENTITY` to a Developer ID Application identity to test the signed Mac widget and its shared container locally.

For distribution, set `COMMANDORE_MAC_SIGNING_IDENTITY` to a Developer ID Application identity and `COMMANDORE_MAC_NOTARY_PROFILE` to a saved notarytool profile. Run `./script/package_macos.sh` to produce the notarized Universal DMG and checksum.

## Build for iPhone and iPad

Use Xcode 27+, XcodeGen 2.46+, an Apple Account configured for development signing, and iOS/iPadOS 17+. Now Playing and System support small, medium and large Home Screen sizes. Agents supports medium, large and full-width extra-large on iPad, plus the tall family on supported iPadOS versions. No TestFlight distribution is provided yet. See the [complete installation and widget guide](docs/INSTALL.md), including signing-account limits.

    git clone https://github.com/anandman/commandore.git
    cd commandore
    cp ios/Config/Signing.local.xcconfig.example ios/Config/Signing.local.xcconfig

Set DEVELOPMENT_TEAM in the ignored local file. The default bundle IDs are `dev.commandore.mobile`, `dev.commandore.mobile.agents` and `dev.commandore.mobile.notification-service`. The app and both extensions use the `group.dev.commandore.mobile.shared` App Group. Developers may use their own matching identifiers; update local signing settings and let Xcode provision matching capabilities.

    xcodegen generate --spec ios/project.yml
    open ios/Commandore.xcodeproj

Choose your trusted iPhone/iPad in Xcode and Run. Alternatively:

    ./script/install_ios.sh --device DEVICE_UDID
    ./script/install_ios.sh --build-only

Before installing, the script validates the signed app, widget and notification service, including the shared Keychain and App Group capabilities and the app and widget Push Notifications capabilities when enabled. Keep build products outside Dropbox. The mobile app pins an immutable FleetBridge revision and uses only FleetBridgeCore. No dashboard/backend sibling checkout is needed, and the service/collector are not bundled into the iOS app.

## Pair and add widgets

1. Keep Tailscale connected on the publishing Mac and mobile device.
2. In Wokintosh Settings → iPhone & iPad, enable publishing and choose Fleet or another Agent list. Use the existing private HTTPS/Tailscale Serve setup and show its pairing code.
3. Open Commandore Settings, choose Scan pairing code, or paste the code. Allow Agent controls on the publisher if you want review/status actions.
4. Add Commandore → Agents from the Home Screen widget gallery and select the desired published list if prompted.
5. If your app and publishing Mac are configured for push, open Commandore Settings to opt into **Needs You** or **Done** alerts for the selected Agent list. Commandore can show the agent name and a short verified status while the app is closed. The device decrypts the preview with the existing pairing key. Tap a routed alert to see that session in Commandore. Generic alerts refresh the list.

On iPhone and iPad, the **Usage** tab shows the active account’s quota windows for each enabled CodexBar provider, including any model-specific windows. Enable CodexBar usage sharing on a FleetBridge collector with `wokintosh-agent usage-source enable`, then add **AI Usage** from the Home Screen gallery. The small widget shows a selected subscription, and larger widgets can show an overview. The readings travel through the existing private pairing. See the [FleetBridge source setup](https://github.com/anandman/fleetbridge#codexbar-subscription-usage).

The **System** and **Now Playing** tabs show the same shared machine data used by their widgets. To add **Now Playing** or **System**, first select which machines to publish in Wokintosh **Settings → iPhone & iPad** on the publishing Mac. Refresh Commandore, add either widget from the Home Screen gallery, then long-press it and pick **Edit Widget → Machine**. Each widget has its own selection. Now Playing can also control a shared player when you allow playback controls on the publishing Mac and the source supports them. System shows CPU usage, RAM used and disk space free.

### Gitea Issues

Enroll your private project boards in FleetBridge, then open the **Issues** tab in Commandore. Add the **Gitea Issues** Home Screen widget and use **Edit Widget** to choose workflow statuses. The default shows open Needs Anand issues assigned to the board owner configured in FleetBridge. The count includes the whole filtered list. The overflow link opens that list in Commandore.

Tap an issue to open the configured Gitea instance in GitBoba when installed or in the browser. GitBoba needs the matching account added. Use **Open in Browser** from a row’s context menu to switch to your existing browser session. Make replies in Gitea. If the board is tailnet-only, connect the device to Tailscale.

For Lock Screen alerts on one device, enable **Needs Anand Decisions** under Commandore Settings → Notifications on that device and allow Lock Screen notifications in iOS settings. The alert contains generic text and a sealed issue reference. The widget’s status selection is independent of the alert toggle.

On iOS and iPadOS 26 or later, Commandore automatically registers its installed Agents, Now Playing, and System widgets for WidgetKit push signals when paired. Delivery requires a FleetBridge hub configured for APNs. Agent alerts have their own settings. For direct development installation, set `COMMANDORE_APNS_ENVIRONMENT = development` in the ignored local signing file and enable Push Notifications for both the app and its widget extension. Apple receives a refresh signal without readings or session details. The widget fetches data over the existing tailnet pairing. iOS and iPadOS manage when background updates are delivered.

Commandore has a different identity from the retired Wokintosh companion, so moving from that old app requires fresh pairing/widgets. Updates within Commandore retain its existing Keychain, App Group, pairing and widget selections.

## Open sessions in Rex on iPhone and iPad

In Commandore Settings → Session links, choose **Rex when available**. The preference applies to app rows, widget rows, and session alerts on that device. Direct routing requires a Rex build that registers the tab link with iOS or iPadOS, and Rex needs the source host in its saved hosts. Settings shows when the device cannot open Rex tab links. FleetBridge checks for a current match in a single-pane tab before offering the link. If the lookup is unavailable or iOS cannot open Rex, rows use the existing native provider link and alerts show session details. Tabs with splits use the existing route so a tap does not open a neighboring pane.

## Arrange the agent list

- Use **Status**, **Recent**, or **Machine** to sort. **Needs attention** limits the list to Needs You and Blocked.
- Switch between **Compact** and **Normal** in the app. Home Screen widgets always use single-line rows.
- By default a widget shares its selected list’s sort and filter in the app. Long-press it and choose **Edit Widget** to set either independently.
- Set the selected list’s **Keep Done in main list** duration in Commandore Settings. Older unread notices remain in **Earlier Done** until reviewed. **Follow FleetBridge** uses the publisher’s duration.

## Verify

    python3 -m unittest discover -s script/tests -v
    xcodebuild -project ios/Commandore.xcodeproj -scheme Commandore -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test

Use a simulator available in your Xcode installation. Source tests cover widget rendering, provider artwork, pairing/cache behavior, routes and shared controls. Widget refresh remains system-budgeted; the displayed observation time exposes stale data.

## Preview gallery

These previews use fictional sessions.

<p><img src="docs/images/ios-app.png" alt="Agent app with fictional sessions" width="250"> <img src="docs/images/ios-widget-medium.png" alt="Medium Agent widget in light mode" width="300"></p>

![Full-width iPad widget](docs/images/ios-widget-ipad.png)

## Provenance

Extracted from anandman/wokintosh at commit 8466f16b0fc8f8f3a2ae798313383f100ee82ac5. Existing behavior and provider artwork are retained; the new Commandore mark is documented in [Branding](docs/BRANDING.md). See [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
