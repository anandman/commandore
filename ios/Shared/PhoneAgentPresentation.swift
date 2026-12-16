import Foundation
import FleetBridgeCore

enum PhoneAgentSort: String, Codable, CaseIterable, Identifiable {
    case status, recent, machine

    var id: Self { self }
    var title: String {
        switch self {
        case .status: return "Status"
        case .recent: return "Recent"
        case .machine: return "Machine"
        }
    }
}

enum PhoneAgentFilter: String, Codable, CaseIterable, Identifiable {
    case all, attention

    var id: Self { self }
    var title: String { self == .all ? "All agents" : "Needs attention" }
}

enum PhoneDoneRetention: String, Codable, CaseIterable, Identifiable {
    case publisher, minutes15, hour1, hours4, day1, noLimit

    var id: Self { self }
    var title: String {
        switch self {
        case .publisher: return "Follow FleetBridge"
        case .minutes15: return DoneCollapseInterval.minutes15.title
        case .hour1: return DoneCollapseInterval.hour1.title
        case .hours4: return DoneCollapseInterval.hours4.title
        case .day1: return DoneCollapseInterval.day1.title
        case .noLimit: return "No time limit"
        }
    }

    var seconds: TimeInterval? { DoneCollapseInterval(rawValue: rawValue)?.seconds }
}

struct PhoneAgentPreferences: Codable, Equatable {
    var sort: PhoneAgentSort = .status
    var filter: PhoneAgentFilter = .all
    var retention: PhoneDoneRetention = .publisher

#if os(iOS)
    static var sharedDefaults: UserDefaults {
        guard let group = try? PhoneRepository.appGroupIdentifier(in: Bundle.main.infoDictionary),
              let defaults = UserDefaults(suiteName: group) else { return .standard }
        return defaults
    }

#endif

    static func load(publisher: UUID, list: UUID, from defaults: UserDefaults) -> Self {
        guard let data = defaults.data(forKey: storageKey(publisher: publisher, list: list)),
              let value = try? JSONDecoder().decode(Self.self, from: data) else { return Self() }
        return value
    }

    func save(publisher: UUID, list: UUID, in defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: Self.storageKey(publisher: publisher, list: list))
    }

    func overriding(sort: PhoneAgentSort?, filter: PhoneAgentFilter?) -> Self {
        Self(sort: sort ?? self.sort, filter: filter ?? self.filter, retention: retention)
    }

    private static func storageKey(publisher: UUID, list: UUID) -> String {
        "agentPresentation.\(publisher.uuidString).\(list.uuidString)"
    }
}

enum PhoneAgentStatus: Int, CaseIterable {
    case needsYou, blocked, working, monitoring, done, idle, unknown

    init(_ row: PublishedAgentRow) {
        let session = row.session
        if row.connected && session.state == .needsAttention { self = .needsYou }
        else if session.state == .blocked { self = .blocked }
        else if row.completionPending || session.state == .finished { self = .done }
        else if row.connected && session.state == .working { self = .working }
        else if row.connected && session.isMonitoring { self = .monitoring }
        else if row.connected && session.state == .idle { self = .idle }
        else { self = .unknown }
    }

    var isAttention: Bool { self == .needsYou || self == .blocked }

    var title: String {
        switch self {
        case .needsYou: return "Needs You"
        case .blocked: return "Blocked"
        case .working: return "Working"
        case .monitoring: return "Monitoring"
        case .done: return "Done"
        case .idle: return "Idle"
        case .unknown: return "Unknown"
        }
    }

    var symbol: String {
        switch self {
        case .needsYou: return "exclamationmark.triangle"
        case .blocked: return "octagon"
        case .working: return "waveform.path.ecg"
        case .monitoring: return "eye"
        case .done: return "checkmark.circle"
        case .idle: return "moon"
        case .unknown: return "questionmark.circle"
        }
    }
}

struct PhoneAgentSection: Identifiable {
    let id: String
    var title: String? = nil
    var status: PhoneAgentStatus? = nil
    let rows: [PublishedAgentRow]
}

struct PhoneAgentPresentation {
    let sections: [PhoneAgentSection]
    let rows: [PublishedAgentRow]
    let earlierRows: [PublishedAgentRow]
    let earlierDoneCount: Int
    let totalCount: Int
    let doneTransitions: [Date]

    var hiddenCount: Int { max(0, totalCount - rows.count) }

    init(_ agents: PublishedAgents, preferences: PhoneAgentPreferences, at now: Date) {
        var visible = [PublishedAgentRow]()
        var earlier = [PublishedAgentRow]()
        var transitions = Set<Date>()
        let publishedEarlier = agents.earlierRows ?? []
        if preferences.filter == .attention {
            visible = agents.rows.filter { PhoneAgentStatus($0).isAttention }
            earlierDoneCount = 0
            totalCount = max(agents.attentionCount, visible.count)
        } else if preferences.retention == .publisher {
            visible = agents.rows
            earlier = publishedEarlier
            earlierDoneCount = agents.earlierDoneCount
            totalCount = agents.totalCount
        } else {
            for row in agents.rows + publishedEarlier {
                if let seconds = preferences.retention.seconds, row.session.state == .finished,
                   row.session.goalBlocked != true {
                    let expires = row.session.updatedAt.addingTimeInterval(seconds)
                    if expires <= now {
                        if row.completionPending { earlier.append(row) }
                        continue
                    }
                    transitions.insert(expires)
                }
                visible.append(row)
            }
            // The feed may omit some rows. Keep their counts in the original bucket.
            earlierDoneCount = earlier.count + max(0, agents.earlierDoneCount - publishedEarlier.count)
            totalCount = visible.count + agents.hiddenCount
        }

        earlierRows = earlier.sorted(by: Self.newerFirst)
        doneTransitions = transitions.sorted()
        switch preferences.sort {
        case .status:
            let groups = Dictionary(grouping: visible) { row in
                let status = PhoneAgentStatus(row)
                return status.isAttention ? .needsYou : status
            }
            sections = PhoneAgentStatus.allCases.compactMap { status in
                groups[status].map {
                    PhoneAgentSection(id: status.title, title: status.title, status: status, rows: $0.sorted(by: Self.statusFirst))
                }
            }
        case .recent:
            sections = [PhoneAgentSection(id: "recent", rows: visible.sorted(by: Self.newerFirst))]
        case .machine:
            let groups = Dictionary(grouping: visible, by: \.hostID)
            sections = groups.map { hostID, rows in
                PhoneAgentSection(id: hostID, title: rows[0].hostName, rows: rows.sorted(by: Self.statusFirst))
            }.sorted {
                let order = ($0.title ?? "").localizedStandardCompare($1.title ?? "")
                return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
            }
        }
        rows = sections.flatMap(\.rows)
    }

    private static func statusFirst(_ lhs: PublishedAgentRow, _ rhs: PublishedAgentRow) -> Bool {
        let left = PhoneAgentStatus(lhs).rawValue
        let right = PhoneAgentStatus(rhs).rawValue
        return left == right ? newerFirst(lhs, rhs) : left < right
    }

    private static func newerFirst(_ lhs: PublishedAgentRow, _ rhs: PublishedAgentRow) -> Bool {
        lhs.session.updatedAt == rhs.session.updatedAt ? lhs.id < rhs.id : lhs.session.updatedAt > rhs.session.updatedAt
    }
}
