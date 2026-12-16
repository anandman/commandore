import AppIntents
import FleetBridgeCore
import WidgetKit

protocol DeviceWidgetConfiguration: WidgetConfigurationIntent {
    static var kind: PhoneDeviceWidgetKind { get }
    var selectedHostID: String? { get }
}

struct MusicWidgetHost: AppEntity {
    let id: String
    let name: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Music source"
    static let defaultQuery = MusicWidgetHostQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct SystemWidgetHost: AppEntity {
    let id: String
    let name: String

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "System source"
    static let defaultQuery = SystemWidgetHostQuery()
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

private enum DeviceWidgetHostPicker {
    // Publisher-scoped machine IDs begin with a UUID followed by a slash.
    static let unselectedID = "choose-machine"
    static let unselectedName = String(localized: "Choose a machine")
    static let unavailableName = String(localized: "Unavailable machine")

    static func selectionID(_ id: String?) -> String? {
        id == unselectedID ? nil : id
    }

    static func feed(for kind: PhoneDeviceWidgetKind) async -> DeviceWidgetFeed? {
        guard let repository = try? PhoneDeviceWidgetRepository.live(),
              let snapshot = try? repository.snapshot(), snapshot.generation != nil else { return nil }
        if let feed = snapshot.feed {
            let hasMachines = kind == .nowPlaying ? !feed.music.isEmpty : !feed.systems.isEmpty
            if hasMachines { return feed }
        }

        // The gallery can open before the app or a timeline has cached this kind of feed.
        // Keep the picker responsive and allow the underlying request to cancel.
        return await withTaskGroup(of: DeviceWidgetFeed?.self) { group in
            group.addTask {
                let refreshed = try? await repository.refresh()
                if refreshed?.revokedPairing == true { WidgetCenter.shared.reloadAllTimelines() }
                return refreshed?.feed
            }
            group.addTask {
                try? await Task.sleep(for: .seconds(2))
                return nil
            }
            let feed = await group.next() ?? nil
            group.cancelAll()
            return feed
        }
    }
}

struct MusicWidgetHostQuery: EntityQuery {
    private var unselected: MusicWidgetHost {
        MusicWidgetHost(id: DeviceWidgetHostPicker.unselectedID, name: DeviceWidgetHostPicker.unselectedName)
    }

    func entities(for identifiers: [String]) async throws -> [MusicWidgetHost] {
        let available = identifiers.contains { $0 != unselected.id } ? await availableHosts() : []
        return identifiers.map { id in
            if id == unselected.id { return unselected }
            return available.first { $0.id == id } ?? MusicWidgetHost(id: id, name: DeviceWidgetHostPicker.unavailableName)
        }
    }

    func suggestedEntities() async throws -> [MusicWidgetHost] { await availableHosts() }
    func defaultResult() async -> MusicWidgetHost? { await availableHosts().first ?? unselected }

    private func availableHosts() async -> [MusicWidgetHost] {
        guard let feed = await DeviceWidgetHostPicker.feed(for: .nowPlaying) else { return [] }
        return feed.music.map { MusicWidgetHost(id: DeviceWidgetHostID.make(publisherID: feed.publisherID, hostID: $0.hostID), name: $0.name) }
    }
}

struct SystemWidgetHostQuery: EntityQuery {
    private var unselected: SystemWidgetHost {
        SystemWidgetHost(id: DeviceWidgetHostPicker.unselectedID, name: DeviceWidgetHostPicker.unselectedName)
    }

    func entities(for identifiers: [String]) async throws -> [SystemWidgetHost] {
        let available = identifiers.contains { $0 != unselected.id } ? await availableHosts() : []
        return identifiers.map { id in
            if id == unselected.id { return unselected }
            return available.first { $0.id == id } ?? SystemWidgetHost(id: id, name: DeviceWidgetHostPicker.unavailableName)
        }
    }

    func suggestedEntities() async throws -> [SystemWidgetHost] { await availableHosts() }
    func defaultResult() async -> SystemWidgetHost? { await availableHosts().first ?? unselected }

    private func availableHosts() async -> [SystemWidgetHost] {
        guard let feed = await DeviceWidgetHostPicker.feed(for: .system) else { return [] }
        return feed.systems.map { SystemWidgetHost(id: DeviceWidgetHostID.make(publisherID: feed.publisherID, hostID: $0.hostID), name: $0.name) }
    }
}

struct SelectMusicWidgetHost: DeviceWidgetConfiguration {
    static let kind = PhoneDeviceWidgetKind.nowPlaying
    static let title: LocalizedStringResource = "Now Playing"
    static let description = IntentDescription("Choose a machine that shares Now Playing.")

    @Parameter(title: "Machine", requestValueDialog: "Choose a machine.") var machine: MusicWidgetHost?
    var selectedHostID: String? { DeviceWidgetHostPicker.selectionID(machine?.id) }
}

struct SelectSystemWidgetHost: DeviceWidgetConfiguration {
    static let kind = PhoneDeviceWidgetKind.system
    static let title: LocalizedStringResource = "System"
    static let description = IntentDescription("Choose a machine that shares system readings.")

    @Parameter(title: "Machine", requestValueDialog: "Choose a machine.") var machine: SystemWidgetHost?
    var selectedHostID: String? { DeviceWidgetHostPicker.selectionID(machine?.id) }
}

struct RefreshDeviceWidgetsIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Now Playing and System"
    static let openAppWhenRun = false
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        guard let repository = try? PhoneDeviceWidgetRepository.live() else { return .result() }
        let snapshot = try? await repository.refresh(acknowledgingPlaybackError: true)
        if snapshot?.revokedPairing == true {
            WidgetCenter.shared.reloadAllTimelines()
        } else {
            for kind in PhoneDeviceWidgetKind.allCases {
                WidgetCenter.shared.reloadTimelines(ofKind: kind.rawValue)
            }
        }
        return .result()
    }
}

struct PerformMusicPlaybackIntent: AppIntent {
    static let title: LocalizedStringResource = "Control playback"
    static let openAppWhenRun = false
    static let isDiscoverable = false

    @Parameter(title: "Playback request") var request: String

    init() {}

    init(request: String) { self.request = request }

    func perform() async throws -> some IntentResult {
        guard request.utf8.count <= 2048,
              let receipt = try? JSONDecoder().decode(PhoneMusicPlaybackReceipt.self, from: Data(request.utf8)),
              let repository = try? PhoneDeviceWidgetRepository.live() else { return .result() }
        do {
            try await repository.perform(receipt)
        } catch PhoneFetchError.unauthorized {
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // The matching widget renders the scoped failure from the repository.
        }
        return .result()
    }
}
