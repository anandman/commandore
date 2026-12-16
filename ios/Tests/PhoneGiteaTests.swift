import FleetBridgeCore
import XCTest

final class PhoneGiteaTests: XCTestCase {
    @MainActor func testLastTabSurvivesRelaunchAndWidgetDestinationTakesPriority() throws {
        let domain = "commandore-tab-test-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }

        let first = PhoneStore(repository: nil, tabDefaults: defaults)
        XCTAssertEqual(first.tab, .agents)
        first.tab = .usage

        let restored = PhoneStore(repository: nil, tabDefaults: defaults)
        XCTAssertEqual(restored.tab, .usage)
        let widget = try XCTUnwrap(PhoneGiteaLink(statuses: [.ready, .doing]).url)
        restored.handle(widget)
        XCTAssertEqual(restored.tab, .gitea)
        XCTAssertEqual(restored.giteaStatuses, [.ready, .doing])
        XCTAssertEqual(PhoneStore(repository: nil, tabDefaults: defaults).tab, .gitea)
    }

    func testOverflowLinkRetainsAllSelectedStatuses() throws {
        let selected: Set<GiteaIssueStatus> = [.needsAnand, .doing, .waiting]
        let url = try XCTUnwrap(PhoneGiteaLink(statuses: selected).url)
        let link = try XCTUnwrap(PhoneGiteaLink(url: url))
        XCTAssertEqual(link.statuses, selected)
        XCTAssertNil(link.issueID)
        XCTAssertNil(link.publisherID)
    }

    func testIssueLinkCarriesOnlyOpaqueIdentityAndFilter() throws {
        let publisher = UUID()
        let url = try XCTUnwrap(PhoneGiteaLink(statuses: [.ready], publisherID: publisher, issueID: 42).url)
        let link = try XCTUnwrap(PhoneGiteaLink(url: url))
        XCTAssertEqual(link.statuses, [.ready])
        XCTAssertEqual(link.issueID, 42)
        XCTAssertEqual(link.publisherID, publisher)
        XCTAssertFalse(url.absoluteString.contains("https"))
    }
}
