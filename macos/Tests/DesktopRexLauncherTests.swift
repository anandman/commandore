import XCTest

final class DesktopRexLauncherTests: XCTestCase {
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
}
