import FleetBridgeCore
import XCTest

final class DesktopWidgetExchangeTests: XCTestCase {
    func testLinkRequiresOneExactFleetListAndRow() throws {
        let link = DesktopAgentLink(publisherID: UUID(), listID: UUID(), rowID: "host:claude:a/b?c#d")
        XCTAssertEqual(DesktopAgentLink(url: link.url), link)
        XCTAssertNil(DesktopAgentLink(url: try XCTUnwrap(URL(string: link.url.absoluteString + "&row=other"))))
        XCTAssertNil(DesktopAgentLink(url: try XCTUnwrap(URL(string: "commandore-mac://dashboard"))))
    }

    func testSnapshotAndReviewReceiptRoundTripInPrivateStorage() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let exchange = DesktopWidgetExchange(directory: folder)
        let now = Date()
        let feed = PhoneFixtures.feed(at: now, includeControls: true)
        let widget = try XCTUnwrap(feed.widgets.first)
        let agents = try XCTUnwrap(widget.agents)
        let snapshot = DesktopWidgetSnapshot(publisherID: feed.publisherID, listID: widget.id, name: widget.name,
                                             rows: agents.rows, totalCount: agents.totalCount, observedAt: agents.asOf,
                                             cachedAt: now, offline: false)
        try exchange.write(snapshot)
        let saved = try XCTUnwrap(exchange.read())
        XCTAssertTrue(saved.hasSamePresentation(as: snapshot))
        let row = try XCTUnwrap(saved.rows.first(where: \.completionPending))
        XCTAssertNil(saved.review(for: row, at: now.addingTimeInterval(21)))
        let receipt = try XCTUnwrap(saved.review(for: row, at: now))
        try exchange.submit(receipt)
        XCTAssertEqual(try exchange.pending(at: now).first?.id, receipt.id)
        try exchange.complete(receipt.id, success: true)
        XCTAssertEqual(try exchange.result(for: receipt.id), true)
        XCTAssertNil(try exchange.result(for: receipt.id))
        XCTAssertTrue(try exchange.pending(at: now).isEmpty)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent("snapshot.json").path)[.posixPermissions] as? Int, 0o600)
        try exchange.write(nil)
        XCTAssertNil(try exchange.read())
    }

    func testOldReviewReceiptsCannotBeApplied() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let exchange = DesktopWidgetExchange(directory: folder)
        let request = AgentControlCommand(publisherID: UUID(), widgetID: UUID(), rowID: "opaque-agent-id",
                                          action: .reviewDone, revision: String(repeating: "a", count: 64))
        try exchange.submit(request)
        XCTAssertTrue(try exchange.pending(at: Date().addingTimeInterval(30)).isEmpty)
        XCTAssertTrue(try exchange.pending(at: Date()).isEmpty)
    }
}
