import FleetBridgeCore
import XCTest

final class DesktopSessionLauncherTests: XCTestCase {
    @MainActor func testNativeOpensOnlyTheMacSessionLink() async throws {
        var urls = [URL]()
        let launcher = DesktopSessionLauncher(
            openRex: { _, _, _ in XCTFail("Native should bypass Rex"); return false },
            openURL: { urls.append($0); return true },
            openApp: { _ in XCTFail("Use the exact link first"); return false }
        )
        let row = fixture(primary: "codex://threads/fixture")
        let result = await launcher.open(row, prefer: .native, snapshot: nil, clientLabel: "")
        XCTAssertEqual(result, .native)
        XCTAssertEqual(urls.map(\.absoluteString), ["codex://threads/fixture"])
    }

    @MainActor func testVerifiedRexRouteSkipsTheProvider() async throws {
        let row = fixture(primary: "codex://threads/fixture")
        let snapshot = inventory(row)
        let launcher = DesktopSessionLauncher(
            openRex: { target, _, label in
                XCTAssertEqual(target.id, row.id)
                XCTAssertEqual(label, "Fixture Mac")
                return true
            },
            openURL: { _ in XCTFail("A successful Rex route should be final"); return false },
            openApp: { _ in XCTFail("A successful Rex route should be final"); return false }
        )
        let result = await launcher.open(row, prefer: .rex, snapshot: snapshot, clientLabel: "Fixture Mac")
        XCTAssertEqual(result, .rex)
    }

    @MainActor func testRexFallbackTriesVerifiedLinksBeforeTheProviderApp() async {
        var calls = [String]()
        let launcher = DesktopSessionLauncher(
            openRex: { _, _, _ in calls.append("rex"); return false },
            openURL: { calls.append($0.absoluteString); return $0.scheme == "https" },
            openApp: { _ in XCTFail("The session fallback should succeed"); return false }
        )
        let row = fixture(primary: "codex://threads/fixture", fallback: "https://fixture.example/session")
        let result = await launcher.open(row, prefer: .rex, snapshot: inventory(row), clientLabel: "")
        XCTAssertEqual(result, .nativeFallback)
        XCTAssertEqual(calls, ["rex", "codex://threads/fixture", "https://fixture.example/session"])
    }

    @MainActor func testPairedFleetCanUseRexWithoutALocalInventory() async {
        let hostID = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
        let row = fixture(hostID: hostID.uuidString)
        let launcher = DesktopSessionLauncher(
            openRex: { target, source, label in
                XCTAssertEqual(target.id, row.id)
                XCTAssertEqual(source, .paired(hostID))
                XCTAssertEqual(label, "Fixture Mac")
                return true
            },
            openURL: { _ in XCTFail("A successful Rex route should be final"); return false },
            openApp: { _ in XCTFail("A successful Rex route should be final"); return false }
        )
        let result = await launcher.open(row, prefer: .rex, snapshot: nil, paired: true, clientLabel: "Fixture Mac")
        XCTAssertEqual(result, .rex)
    }

    @MainActor func testPairedFleetWithUnverifiedHostIdentityFallsBackToTheProvider() async {
        let launcher = DesktopSessionLauncher(
            openRex: { _, _, _ in XCTFail("A hostname cannot identify a collector"); return false },
            openURL: { $0.absoluteString == "codex://threads/fixture" },
            openApp: { _ in XCTFail("The session link should succeed"); return false }
        )
        let row = fixture(primary: "codex://threads/fixture", hostID: "ssh://fixture.example")
        let result = await launcher.open(row, prefer: .rex, snapshot: nil, paired: true, clientLabel: "")
        XCTAssertEqual(result, .nativeFallback)
    }

    @MainActor func testNativeWithNoExactLinkDoesNotGuessASessionURL() async {
        let launcher = DesktopSessionLauncher(
            openRex: { _, _, _ in XCTFail("Native should bypass Rex"); return false },
            openURL: { _ in XCTFail("The absent session link cannot be reconstructed"); return false },
            openApp: { XCTAssertEqual($0, "com.openai.codex"); return true }
        )
        let result = await launcher.open(fixture(), prefer: .native, snapshot: nil, clientLabel: "")
        XCTAssertEqual(result, .native)
    }

    func testRexRequiresAUniqueConnectedSourceAndValidProviderIdentity() {
        let row = fixture()
        let snapshot = inventory(row)
        XCTAssertEqual(DesktopRexSource.resolve(row, in: snapshot), .local)

        var duplicate = snapshot.state
        duplicate.feeds["duplicate"] = duplicate.feeds["local"]
        XCTAssertNil(DesktopRexSource.resolve(row, in: FleetBridgeSnapshot(state: duplicate, epoch: UUID())))

        let helper = fixture(helper: true)
        XCTAssertNil(DesktopRexSource.resolve(helper, in: inventory(helper)))
        let offline = fixture(connected: false)
        XCTAssertNil(DesktopRexSource.resolve(offline, in: inventory(offline)))
    }

    func testPiRexTargetUsesThePublishedCollector() {
        let row = fixture(provider: "pi")
        XCTAssertEqual(DesktopRexSource.resolve(row, in: inventory(row)), .local)
        XCTAssertNil(row.session.openURLs?.macOS)
    }

    func testRexUsesTheMatchingConfiguredRemoteHost() {
        let row = fixture()
        let snapshot = inventory(row)
        var state = snapshot.state
        let machine = RemoteHost(name: "Fixture host", destination: "fixture-host",
                                 collectorPath: "~/.local/bin/wokintosh-agent")
        state.feeds[machine.id.uuidString] = state.feeds.removeValue(forKey: "local")
        state.configuration.machines = [machine]
        XCTAssertEqual(DesktopRexSource.resolve(row, in: FleetBridgeSnapshot(state: state, epoch: UUID())),
                       .remote(machine))

        state.configuration.machines[0].enabled = false
        XCTAssertNil(DesktopRexSource.resolve(row, in: FleetBridgeSnapshot(state: state, epoch: UUID())))
    }

    private func fixture(primary: String? = nil, fallback: String? = nil, helper: Bool = false,
                         connected: Bool = true, hostID: String = "fixture", provider: String = "codex") -> PublishedAgentRow {
        let session = AgentSession(id: "00000000-0000-4000-8000-000000000001", provider: provider,
                                   title: "Fixture", project: "Example", state: .working, updatedAt: Date(),
                                   isHelper: helper, openURLs: .init(macOS: primary.map {
            SessionOpenTarget(primary: $0, fallback: fallback)
        }, iOS: .init(primary: "codex://threads/mobile-fixture")))
        return PublishedAgentRow(row: SessionRow(hostID: hostID, hostName: "Fixture Mac",
                                                  session: session, connected: connected), observedAt: Date())
    }

    private func inventory(_ row: PublishedAgentRow) -> FleetBridgeSnapshot {
        let host = HostInfo(id: row.hostID, name: row.hostName, platform: "macos")
        let source = Snapshot(schemaVersion: 1, host: host, generatedAt: Date(), sessions: [row.session], system: SystemReading())
        var state = FleetBridgeState()
        state.feeds["local"] = FeedStatus(name: row.hostName, snapshot: source, refreshedAt: Date())
        return FleetBridgeSnapshot(state: state, epoch: UUID())
    }
}
