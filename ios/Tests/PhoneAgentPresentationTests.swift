import FleetBridgeCore
import XCTest

final class PhoneAgentPresentationTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 2_000_000)

    func testStatusAndMachineGroupByPriorityThenRecency() {
        let agents = feed([
            row("done", host: "A", state: .finished, age: 1, unread: true),
            row("older", host: "A", state: .working, age: 20),
            row("blocked", host: "B", state: .blocked, age: 30),
            row("needs", host: "A", state: .needsAttention, age: 40),
            row("newer", host: "A", state: .working, age: 10)
        ])
        let status = PhoneAgentPresentation(agents, preferences: .init(), at: now)
        XCTAssertEqual(status.sections.compactMap(\.status), [.needsYou, .working, .done])
        XCTAssertEqual(status.sections.first?.rows.map(PhoneAgentStatus.init), [.needsYou, .blocked])
        XCTAssertEqual(status.rows.map(\.session.id), ["needs", "blocked", "newer", "older", "done"])

        let recent = PhoneAgentPresentation(agents, preferences: .init(sort: .recent), at: now)
        XCTAssertEqual(recent.rows.map(\.session.id), ["done", "newer", "older", "blocked", "needs"])
        XCTAssertEqual(recent.sections.count, 1)

        let machine = PhoneAgentPresentation(agents, preferences: .init(sort: .machine), at: now)
        XCTAssertEqual(machine.sections.compactMap(\.title), ["A", "B"])
        XCTAssertEqual(machine.rows.map(\.session.id), ["needs", "newer", "older", "done", "blocked"])
    }

    func testAttentionFilterIgnoresOfflineRequestsAndPreservesOverflow() {
        let agents = feed([
            row("offline", state: .needsAttention, connected: false),
            row("blocked", state: .blocked, connected: false),
            row("working", state: .working)
        ], extraAttention: 2)
        let presentation = PhoneAgentPresentation(agents, preferences: .init(filter: .attention), at: now)
        XCTAssertEqual(presentation.rows.map(\.session.id), ["blocked"])
        XCTAssertEqual(presentation.totalCount, 3)
        XCTAssertEqual(presentation.earlierDoneCount, 0)
    }

    func testLocalDoneAgeKeepsUnreadAndCanRestorePublishedEarlierRows() {
        let agents = feed([
            row("aged", state: .finished, age: 3600, unread: true),
            row("soon", state: .finished, age: 800, unread: true),
            row("reviewed", state: .finished, age: 3700),
            row("blocked", state: .blocked, age: 8000)
        ], earlier: [row("publisherEarlier", state: .finished, age: 5000, unread: true)], extraEarlier: 2)

        let presentation = PhoneAgentPresentation(agents, preferences: .init(retention: .minutes15), at: now)
        XCTAssertEqual(presentation.rows.map(\.session.id), ["blocked", "soon"])
        XCTAssertEqual(presentation.earlierRows.map(\.session.id), ["aged", "publisherEarlier"])
        XCTAssertEqual(presentation.earlierDoneCount, 4)
        XCTAssertEqual(presentation.totalCount, 2)
        XCTAssertEqual(presentation.doneTransitions, [now.addingTimeInterval(100)])

        let keep = PhoneAgentPresentation(agents, preferences: .init(retention: .noLimit), at: now)
        XCTAssertEqual(Set(keep.rows.map(\.session.id)), ["aged", "soon", "reviewed", "blocked", "publisherEarlier"])
        XCTAssertEqual(keep.earlierDoneCount, 2)
    }

    func testPreferencesAreScopedAndOverridesLeaveOtherChoicesIntact() throws {
        let suite = "CommandorePresentationTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let publisher = UUID(), list = UUID()
        let saved = PhoneAgentPreferences(sort: .machine, filter: .attention, retention: .day1)
        saved.save(publisher: publisher, list: list, in: defaults)
        XCTAssertEqual(PhoneAgentPreferences.load(publisher: publisher, list: list, from: defaults), saved)
        XCTAssertEqual(PhoneAgentPreferences.load(publisher: UUID(), list: list, from: defaults), .init())
        XCTAssertEqual(PhoneAgentPreferences.load(publisher: publisher, list: UUID(), from: defaults), .init())
        XCTAssertEqual(saved.overriding(sort: .recent, filter: nil), .init(sort: .recent, filter: .attention, retention: .day1))
    }

    private func row(_ id: String, host: String = "A", state: AgentState, age: TimeInterval = 0,
                     unread: Bool = false, connected: Bool = true) -> PublishedAgentRow {
        let session = AgentSession(id: id, provider: "codex", title: id, project: "Project", state: state, updatedAt: now.addingTimeInterval(-age))
        return PublishedAgentRow(row: .init(hostID: host, hostName: host, session: session, connected: connected, completionPending: unread), observedAt: now)
    }

    private func feed(_ rows: [PublishedAgentRow], earlier: [PublishedAgentRow] = [], extraAttention: Int = 0,
                      extraEarlier: Int = 0) -> PublishedAgents {
        let overflow = (0..<extraAttention).map { row("hidden-work-\($0)", state: .needsAttention) }
        let oldOverflow = (0..<extraEarlier).map { row("hidden-done-\($0)", state: .finished, unread: true) }
        func unpack(_ row: PublishedAgentRow, early: Bool) -> SessionRow {
            SessionRow(hostID: row.hostID, hostName: row.hostName, session: row.session, connected: row.connected,
                       completionPending: row.completionPending, completionObservedAt: early ? now.addingTimeInterval(-7200) : now)
        }
        var agents = PublishedAgents.make(rows: (rows + overflow).map { unpack($0, early: false) }
                                           + (earlier + oldOverflow).map { unpack($0, early: true) },
                                         sourceObservations: ["A": now], interval: .hour1, showFinished: true, at: now)
        agents.rows = rows
        agents.earlierRows = earlier
        return agents
    }
}
