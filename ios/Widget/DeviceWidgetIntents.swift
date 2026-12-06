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

struct MusicWidgetHostQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [MusicWidgetHost] {
        let available = availableHosts()
        return identifiers.map { id in available.first { $0.id == id } ?? MusicWidgetHost(id: id, name: "Unavailable machine") }
    }

    func suggestedEntities() async throws -> [MusicWidgetHost] { availableHosts() }
    func defaultResult() async -> MusicWidgetHost? { availableHosts().first }

    private func availableHosts() -> [MusicWidgetHost] {
        guard let feed = try? PhoneDeviceWidgetRepository.live().snapshot().feed else { return [] }
        return feed.music.map { MusicWidgetHost(id: DeviceWidgetHostID.make(publisherID: feed.publisherID, hostID: $0.hostID), name: $0.name) }
    }
}

struct SystemWidgetHostQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [SystemWidgetHost] {
        let available = availableHosts()
        return identifiers.map { id in available.first { $0.id == id } ?? SystemWidgetHost(id: id, name: "Unavailable machine") }
    }

    func suggestedEntities() async throws -> [SystemWidgetHost] { availableHosts() }
    func defaultResult() async -> SystemWidgetHost? { availableHosts().first }

    private func availableHosts() -> [SystemWidgetHost] {
        guard let feed = try? PhoneDeviceWidgetRepository.live().snapshot().feed else { return [] }
        return feed.systems.map { SystemWidgetHost(id: DeviceWidgetHostID.make(publisherID: feed.publisherID, hostID: $0.hostID), name: $0.name) }
    }
}

struct SelectMusicWidgetHost: DeviceWidgetConfiguration {
    static let kind = PhoneDeviceWidgetKind.nowPlaying
    static let title: LocalizedStringResource = "Now Playing"
    static let description = IntentDescription("Choose a machine that shares Now Playing.")

    @Parameter(title: "Machine") var machine: MusicWidgetHost?
    var selectedHostID: String? { machine?.id }
}

struct SelectSystemWidgetHost: DeviceWidgetConfiguration {
    static let kind = PhoneDeviceWidgetKind.system
    static let title: LocalizedStringResource = "System"
    static let description = IntentDescription("Choose a machine that shares system readings.")

    @Parameter(title: "Machine") var machine: SystemWidgetHost?
    var selectedHostID: String? { machine?.id }
}

struct PerformMusicPlaybackIntent: AppIntent {
    static let title: LocalizedStringResource = "Control playback"
    static let openAppWhenRun = false
    static let isDiscoverable = false

    @Parameter(title: "Playback request") var request: String

    init() {}

    init(request: String) { self.request = request }

    func perform() async throws -> some IntentResult {
        defer { WidgetCenter.shared.reloadTimelines(ofKind: PhoneDeviceWidgetKind.nowPlaying.rawValue) }
        guard request.utf8.count <= 2048,
              let receipt = try? JSONDecoder().decode(PhoneMusicPlaybackReceipt.self, from: Data(request.utf8)),
              let repository = try? PhoneDeviceWidgetRepository.live() else { return .result() }
        do {
            try await repository.perform(receipt)
            // A successful command can reach the player before its next FleetBridge observation.
            try? await Task.sleep(for: .seconds(8))
        } catch PhoneFetchError.unauthorized {
            WidgetCenter.shared.reloadAllTimelines()
        } catch {
            // The matching widget renders the scoped failure from the repository.
        }
        return .result()
    }
}
