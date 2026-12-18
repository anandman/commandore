import XCTest
import WidgetKit
import FleetBridgeCore

final class PhoneWidgetTests:XCTestCase {
    func testProviderArtworkResolvesInTheOwningResourceBundle() {
        for provider in ["codex", "claude", "antigravity", "opencode", "pi"] {
            XCTAssertNotNil(PhoneProviderArtwork.image(for: provider), provider)
        }
    }
    func testProviderArtworkFitsWidgetKitRasterBudgetWithoutChangingAspectRatio()throws {
        for name in ["PhoneCodex","PhoneClaude","PhoneAntigravity","PhoneOpenCode","PhonePi"] {
            let source=try XCTUnwrap(UIImage(named:name,in:Bundle(for:Self.self),compatibleWith:nil))
            let image=try XCTUnwrap(PhoneProviderArtwork.thumbnail(source))
            let raster=try XCTUnwrap(image.cgImage)
            XCTAssertLessThanOrEqual(raster.width,66)
            XCTAssertLessThanOrEqual(raster.height,66)
            XCTAssertEqual(Double(raster.width)/Double(raster.height),Double(source.size.width/source.size.height),accuracy:0.02)
        }
    }
    func testAdditionalProviderArtworkUsesDistinctDarkVariantAndNeutralUnknownFallback() throws {
        let light = try XCTUnwrap(PhoneProviderArtwork.image(for: "opencode", dark: false))
        let dark = try XCTUnwrap(PhoneProviderArtwork.image(for: "opencode", dark: true))
        XCTAssertNotEqual(light.pngData(), dark.pngData())
        XCTAssertNotNil(PhoneProviderArtwork.image(for: "antigravity"))
        XCTAssertNil(PhoneProviderArtwork.image(for: "future-provider"))
    }
    func testWideAndTallFamiliesUseTheMatchingPresentation() {
        XCTAssertEqual(AgentWidgetLayout.size(for:.systemExtraLarge),.extraLarge)
        XCTAssertTrue(AgentWidgetLayout.supportedFamilies.contains(.systemExtraLarge))
        if #available(iOS 27.0,*) {
            XCTAssertEqual(AgentWidgetLayout.size(for:.systemExtraLargePortrait),.extraLargePortrait)
            XCTAssertTrue(AgentWidgetLayout.supportedFamilies.contains(.systemExtraLargePortrait))
        }
    }
    func testSelectionIncludesPublisherAndDoesNotFallBackToAnotherWidget() {
        let feed=PhoneFixtures.feed(),snapshot=PhoneSnapshot(feed:feed,state:.current,lastFetchedAt:Date(),paired:true)
        let selected=AgentWidgetEntry.scopedID(publisher:feed.publisherID,widget:feed.widgets[0].id)
        XCTAssertEqual(AgentWidgetEntry.make(snapshot:snapshot,selection:selected,at:Date()).widget?.id,feed.widgets[0].id)
        let wrong=AgentWidgetEntry.scopedID(publisher:UUID(),widget:feed.widgets[0].id)
        XCTAssertNil(AgentWidgetEntry.make(snapshot:snapshot,selection:wrong,at:Date()).widget)
        XCTAssertEqual(AgentWidgetEntry.make(snapshot:snapshot,selection:nil,at:Date()).widget?.id,feed.widgets[0].id)
    }


    func testWidgetFollowsItsListAndCanOverrideSortAndFilter() throws {
        let suite = "CommandoreWidgetTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        var feed = PhoneFixtures.feed(at: now)
        let first = feed.widgets[0]
        let other = PublishedWidget(id: UUID(), name: "Other", agents: try XCTUnwrap(first.agents))
        feed.widgets.append(other)
        let snapshot = PhoneSnapshot(feed: feed, state: .current, lastFetchedAt: now, paired: true)
        let saved = PhoneAgentPreferences(sort: .machine, filter: .attention, retention: .day1)
        saved.save(publisher: feed.publisherID, list: other.id, in: defaults)
        let scoped = AgentWidgetEntry.scopedID(publisher: feed.publisherID, widget: other.id)

        let follows = AgentWidgetEntry.make(snapshot: snapshot, selection: scoped, at: now, defaults: defaults)
        XCTAssertEqual(follows.preferences, saved)
        let separate = AgentWidgetEntry.make(snapshot: snapshot, selection: scoped, at: now, sort: .recent, filter: .all, defaults: defaults)
        XCTAssertEqual(separate.preferences, .init(sort: .recent, filter: .all, retention: .day1))
        let defaultList = AgentWidgetEntry.make(snapshot: snapshot, selection: nil, at: now, defaults: defaults)
        XCTAssertEqual(defaultList.preferences, .init())
    }
}
