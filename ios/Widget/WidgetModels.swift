import Foundation
import WidgetKit
import FleetBridgeCore

struct AgentWidgetEntry:TimelineEntry {
    var date:Date
    let publisherID:UUID?
    let widget:PublishedWidget?
    let connection:PhoneConnectionState
    let paired:Bool
    var sample=false
    static func scopedID(publisher:UUID,widget:UUID)->String {publisher.uuidString+"/"+widget.uuidString}
    var actionMessage:String?=nil
    var preferences = PhoneAgentPreferences()
    static func make(snapshot:PhoneSnapshot,selection:String?,at now:Date,sample:Bool=false,
                     sort: PhoneAgentSort? = nil, filter: PhoneAgentFilter? = nil,
                     defaults: UserDefaults = PhoneAgentPreferences.sharedDefaults)->AgentWidgetEntry {
        let feed=snapshot.feed
        let widget:PublishedWidget?
        if let selection,let feed {
            widget=feed.widgets.first{scopedID(publisher:feed.publisherID,widget:$0.id)==selection}
        } else {widget=feed?.widgets.first}
        var preferences = PhoneAgentPreferences()
        if !sample, let publisher = feed?.publisherID, let widget {
            preferences = .load(publisher: publisher, list: widget.id, from: defaults)
        }
        return AgentWidgetEntry(date:now,publisherID:feed?.publisherID,widget:widget,connection:snapshot.state,
                                paired:snapshot.paired,sample:sample,actionMessage:snapshot.actionMessage,
                                preferences: preferences.overriding(sort: sort, filter: filter))
    }
    static func example(at now:Date=Date())->AgentWidgetEntry {
        make(snapshot:PhoneSnapshot(feed:PhoneFixtures.feed(at:now,includeControls:true),state:.current,lastFetchedAt:now,paired:true),selection:nil,at:now,sample:true)
    }
}

/// Keep family interpretation identical for rendering and future stale entries.
enum AgentWidgetLayout {
    static func size(for family:WidgetFamily)->PhoneWidgetSize {
        if family == .systemExtraLarge {return .extraLarge}
        if #available(iOS 27.0,*),family == .systemExtraLargePortrait {return .extraLargePortrait}
        return family == .systemLarge ? .large : .medium
    }
    static func capacity(for family: WidgetFamily, accessibility: Bool) -> Int {
        if accessibility { return size(for: family).capacity(accessibility: true) }
        switch size(for: family) {
        case .medium: return 3
        case .large: return 8
        case .extraLarge, .extraLargePortrait: return 12
        }
    }
    static var supportedFamilies:[WidgetFamily] {
        var families:[WidgetFamily]=[.systemMedium,.systemLarge,.systemExtraLarge]
        if #available(iOS 27.0,*) {families.append(.systemExtraLargePortrait)}
        return families
    }
}
