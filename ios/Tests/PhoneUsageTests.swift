import XCTest

final class PhoneUsageTests: XCTestCase {
    func testReadsIndependentQuotaWindowsAndPreservesKnownZero() throws {
        let publisher = UUID()
        let json = """
        {"version":1,"publisherID":"\(publisher)","sources":[{"id":"source","name":"Studio","unavailable":false,
          "providers":[{"provider":"claude","name":"Claude","observedAt":1000,"unavailable":false,"windows":[
            {"kind":"session","label":"5-hour","remaining":0,"resetsAt":1300},
            {"kind":"weekly","label":"Weekly","remaining":70,"resetsAt":1500},
            {"kind":"opus-only","label":"Opus only","remaining":30,"resetsAt":1800}
          ]}]}]}
        """
        let feed = try JSONDecoder().decode(PhoneUsageFeed.self, from: Data(json.utf8))
        let choice = try XCTUnwrap(feed.selections.first)
        XCTAssertEqual(choice.id, "\(publisher)/source/claude")
        XCTAssertEqual(choice.provider.windows.map(\.label), ["5-hour", "Weekly", "Opus only"])
        XCTAssertEqual(choice.provider.windows.map(\.remaining), [0, 70, 30])
        XCTAssertFalse(choice.provider.stale(at: Date(timeIntervalSince1970: 1299)))
        XCTAssertTrue(choice.provider.stale(at: Date(timeIntervalSince1970: 1300)))
    }
}
