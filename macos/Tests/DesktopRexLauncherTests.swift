import XCTest

final class DesktopRexLauncherTests: XCTestCase {
    func testPairedDiscoveryUsesOnlyExistingSSHHostsWithMatchingCollectorID() async throws {
        let targetID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        let otherID = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
        let inventory = Data("""
        {"hosts":[
          {"held":false,"host":{"endpoints":["ssh://known@fixture.example:2222","https://wrong.example","ssh://wrong.example/path"]}},
          {"held":false,"host":{"endpoints":["ssh://unrelated.example"]}},
          {"held":true,"host":{"endpoints":["ssh://pending.example"]}}
        ]}
        """.utf8)

        let source = try await DesktopRexLauncher.pairedCollector(hostID: targetID, localHostID: nil, inventory: inventory) { host in
            switch host.endpoint {
            case "ssh://known@fixture.example:2222":
                XCTAssertEqual(Array(host.arguments(command: "fixture").suffix(3)), ["--", "known@fixture.example", "fixture"])
                XCTAssertEqual(Array(host.arguments(command: "fixture").prefix(2)), ["-p", "2222"])
                return targetID
            case "ssh://unrelated.example": return otherID
            default: XCTFail("Only configured SSH addresses should be probed"); return nil
            }
        }
        guard case .remote(let host) = source else { return XCTFail("The verified remote collector should be selected") }
        XCTAssertEqual(host.endpoint, "ssh://known@fixture.example:2222")
    }

    func testPairedDiscoveryCanSelectTheMatchingLocalCollector() async throws {
        let hostID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        let inventory = Data(#"{"hosts":[]}"#.utf8)
        let source = try await DesktopRexLauncher.pairedCollector(hostID: hostID, localHostID: hostID, inventory: inventory) { _ in
            XCTFail("No remote collector is configured")
            return nil
        }
        XCTAssertEqual(source, .local)
    }

    func testPairedDiscoveryRejectsTwoCollectorsWithTheSameHostIdentity() async throws {
        let hostID = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
        let inventory = Data(#"{"hosts":[{"held":false,"host":{"endpoints":["ssh://other.example"]}}]}"#.utf8)
        do {
            _ = try await DesktopRexLauncher.pairedCollector(hostID: hostID, localHostID: hostID, inventory: inventory) { _ in hostID }
            XCTFail("Two matching collectors should be rejected")
        } catch {}
    }

    func testSelectsOnlyTheVerifiedPaneWithJSONArguments() throws {
        let session = "session:00000000-0000-4000-8000-000000000001"
        let block = "block:00000000-0000-4000-8000-000000000002"
        let window = "window:00000000-0000-4000-8000-000000000003"
        let client = "client:00000000-0000-4000-8000-000000000004"
        let target = DesktopRexLauncher.Target(sessionID: session, blockID: block, foregroundPID: 42)
        var commands = [[String]]()
        try DesktopRexLauncher.select(target, clientLabel: "Test Mac") { arguments in
            commands.append(arguments)
            switch arguments.first {
            case "client":
                return Data(#"{"clients":[{"client_id":"\#(client)","info":{"kind":"app","platform":"macos","label":"Test Mac"}}]}"#.utf8)
            case "block" where arguments.contains("ls"):
                return Data(#"{"blocks":[{"block_id":"\#(block)","window_id":"\#(window)"}]}"#.utf8)
            case "block":
                return Data(#"{"foreground":{"pid":42}}"#.utf8)
            default:
                return Data()
            }
        }
        XCTAssertEqual(commands.count, 5)
        XCTAssertEqual(commands.dropLast().last, ["-C", client, "do", "session.select",
                                                   "session_id=" + session, "window_id=" + window])
        let focus = try XCTUnwrap(commands.last)
        XCTAssertEqual(Array(focus.dropLast()), ["api", "call", "-s", session, "session.focus_block"])
        let arguments = try JSONDecoder().decode([String: String].self, from: Data(try XCTUnwrap(focus.last).utf8))
        XCTAssertEqual(arguments, ["block_id": block])
    }

    func testRexRefusesToSelectAPaneWhenTheForegroundProcessHasChanged() throws {
        let target = DesktopRexLauncher.Target(sessionID: "session:00000000-0000-4000-8000-000000000001",
                                                blockID: "block:00000000-0000-4000-8000-000000000002",
                                                foregroundPID: 42)
        XCTAssertThrowsError(try DesktopRexLauncher.select(target, clientLabel: "Test Mac") { arguments in
            switch arguments.first {
            case "client":
                return Data(#"{"clients":[{"client_id":"client:00000000-0000-4000-8000-000000000004","info":{"kind":"app","platform":"macos","label":"Test Mac"}}]}"#.utf8)
            case "block" where arguments.contains("ls"):
                return Data(#"{"blocks":[{"block_id":"block:00000000-0000-4000-8000-000000000002","window_id":"window:00000000-0000-4000-8000-000000000003"}]}"#.utf8)
            case "block":
                return Data(#"{"foreground":{"pid":43}}"#.utf8)
            default:
                XCTFail("A stale verification cannot select or focus a pane")
                return Data()
            }
        })
    }
}
