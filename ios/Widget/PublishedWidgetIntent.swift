import AppIntents
import FleetBridgeCore

struct PublishedWidgetEntity:AppEntity {
    let id:String
    let name:String
    static var typeDisplayRepresentation:TypeDisplayRepresentation="Agent widget"
    static var defaultQuery=PublishedWidgetQuery()
    var displayRepresentation:DisplayRepresentation {DisplayRepresentation(title:"\(name)")}
}

struct PublishedWidgetQuery:EntityQuery {
    private func available()->[PublishedWidgetEntity] {
        guard let repository=try? PhoneRepository.live(),let snapshot=try? repository.snapshot(),let feed=snapshot.feed else {return []}
        return feed.widgets.map {PublishedWidgetEntity(id:AgentWidgetEntry.scopedID(publisher:feed.publisherID,widget:$0.id),name:$0.name)}
    }
    func entities(for identifiers:[String])async throws->[PublishedWidgetEntity] {
        let requested=Set(identifiers);return available().filter{requested.contains($0.id)}
    }
    func suggestedEntities()async throws->[PublishedWidgetEntity] {available()}
    func defaultResult()async->PublishedWidgetEntity? {available().first}
}

struct SelectAgentWidgetIntent:WidgetConfigurationIntent {
    static var title:LocalizedStringResource="Agent widget"
    static var description=IntentDescription("Choose an Agent widget published by your Mac.")
    @Parameter(title:"Published widget") var widget:PublishedWidgetEntity?
    @Parameter(title: "Sort", default: .followApp) var sort: AgentWidgetSort
    @Parameter(title: "Filter", default: .followApp) var filter: AgentWidgetFilter
}

enum AgentWidgetSort: String, AppEnum {
    case followApp, status, recent, machine

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Sort"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .followApp: "Follow App", .status: "Status", .recent: "Recent", .machine: "Machine"
    ]

    var override: PhoneAgentSort? { PhoneAgentSort(rawValue: rawValue) }
}

enum AgentWidgetFilter: String, AppEnum {
    case followApp, all, attention

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Filter"
    static let caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .followApp: "Follow App", .all: "All agents", .attention: "Needs attention"
    ]

    var override: PhoneAgentFilter? { PhoneAgentFilter(rawValue: rawValue) }
}
