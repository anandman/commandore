import Foundation
import Combine
import UIKit
import UserNotifications
import FleetBridgeCore

@MainActor final class PhoneNotifications: ObservableObject {
    enum Kind { case needsYou, done, decision }

    struct Preferences: Codable, Equatable {
        var needsYou = false
        var done = false
        var decisions: Bool?
        var enabled: Bool { needsYou || done || decisions == true }
    }

    struct Context: Equatable {
        let pairing: PhonePairing
        let publisherID: UUID?
        let viewID: UUID?
    }

    enum Status {
        case off, needsAgentList, systemPermissionRequired, registrationFailed, buildUnavailable
        case saving, ready, deliveryUnavailable, syncPending, removalPending, storageFailed
    }

    private struct State: Codable {
        var deviceID = UUID()
        var revision: UInt64 = 0
        var preferences = Preferences()
        // A lost HTTP response can still mean the Mac saved the registration.
        var possiblePublisherID: UUID?
        // Keep the wider registration from outliving a local opt-out if APNs cannot supply a token.
        var needsReplacement = false
    }

    private struct Subscription: Equatable {
        let publisherID: UUID
        let viewID: UUID
        let token: String
        let environment: AgentPushEnvironment
        let preferences: Preferences

        var options: AgentNotificationOptions {
            AgentNotificationOptions(deviceToken: token, environment: environment, viewID: viewID,
                                     needsYou: preferences.needsYou, done: preferences.done, decisions: preferences.decisions)
        }
    }

    @Published private(set) var preferences = Preferences()
    @Published private(set) var status: Status = .off
    @Published private(set) var requestingPermission = false
    @Published private(set) var removingBeforeUnpair = false

    let environment: AgentPushEnvironment?
    var hasRegistration: Bool { state.possiblePublisherID != nil }

    private let stateURL: URL
    private var state = State()
    private var storageReadable = true
    private let authorization: () async -> UNAuthorizationStatus
    private let requestPermission: () async throws -> Bool
    private let registerForAPNs: () -> Void
    private let update: (AgentNotificationRegistration, PhonePairing) async throws -> AgentNotificationReceipt

    private var context: Context?
    private var pairingEpoch = UUID()
    private var deviceToken: String?
    private var requestedAPNs = false
    private var failedAPNs = false
    private var confirmedSubscription: Subscription?
    private var lastConfirmation: Date?
    private var syncTask: Task<Void, Never>?
    private var syncAgain = false

    static func live() -> PhoneNotifications {
        let environment: AgentPushEnvironment?
        switch Bundle.main.object(forInfoDictionaryKey: "CommandoreAPNSEnvironment") as? String {
        case "development": environment = .sandbox
        case "production": environment = .production
        default: environment = nil
        }
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AgentNotifications", isDirectory: true)
        let center = UNUserNotificationCenter.current()
        let client = PhoneFeedClient()
        return PhoneNotifications(
            environment: environment,
            stateURL: directory.appendingPathComponent("state.json"),
            authorization: { await center.notificationSettings().authorizationStatus },
            requestPermission: { try await center.requestAuthorization(options: [.alert, .sound]) },
            registerForAPNs: { UIApplication.shared.registerForRemoteNotifications() },
            update: { try await client.updateNotifications($0, pairing: $1) }
        )
    }

    init(environment: AgentPushEnvironment?, stateURL: URL,
         authorization: @escaping () async -> UNAuthorizationStatus,
         requestPermission: @escaping () async throws -> Bool,
         registerForAPNs: @escaping () -> Void,
         update: @escaping (AgentNotificationRegistration, PhonePairing) async throws -> AgentNotificationReceipt) {
        self.environment = environment
        self.stateURL = stateURL
        self.authorization = authorization
        self.requestPermission = requestPermission
        self.registerForAPNs = registerForAPNs
        self.update = update

        do {
            let data = try Data(contentsOf: stateURL)
            state = try JSONDecoder().decode(State.self, from: data)
            preferences = state.preferences
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            status = environment == nil ? .buildUnavailable : .off
        } catch {
            storageReadable = false
            status = .storageFailed
        }
    }

    func setContext(_ context: Context?) {
        guard self.context != context else { return }
        if self.context?.pairing != context?.pairing { pairingEpoch = UUID() }
        self.context = context
        confirmedSubscription = nil
        scheduleSync()
    }

    func resetPairing() {
        pairingEpoch = UUID()
        setContext(nil)
        guard state.preferences.enabled || hasRegistration else { return }
        var next = state
        next.preferences = .init()
        next.possiblePublisherID = nil
        next.needsReplacement = false
        if save(next) { status = environment == nil ? .buildUnavailable : .off }
    }

    func set(_ kind: Kind, enabled: Bool) async {
        guard context != nil, environment != nil, storageReadable,
              !requestingPermission, !removingBeforeUnpair else { return }

        if enabled {
            let epoch = pairingEpoch
            requestingPermission = true
            defer { requestingPermission = false }
            do {
                let permission = await authorization()
                let allowed = permission == .notDetermined ? try await requestPermission() : Self.allowsAlerts(permission)
                guard epoch == pairingEpoch else { return }
                guard allowed else { status = .systemPermissionRequired; return }
            } catch {
                if epoch == pairingEpoch { status = .registrationFailed }
                return
            }
        }

        var next = state
        switch kind {
        case .needsYou: next.preferences.needsYou = enabled
        case .done: next.preferences.done = enabled
        case .decision: next.preferences.decisions = enabled
        }
        guard next.preferences != preferences else { return }
        if !enabled && hasRegistration { next.needsReplacement = true }
        guard save(next) else { return }
        if enabled && !requestedAPNs { failedAPNs = false }
        scheduleSync()
    }

    func activate() {
        if let lastConfirmation, !(0..<(24 * 3600)).contains(Date().timeIntervalSince(lastConfirmation)) {
            confirmedSubscription = nil
        }
        if deviceToken == nil {
            requestedAPNs = false
            failedAPNs = false
        }
        scheduleSync()
    }

    func publisherReachable(afterReconnect: Bool) {
        if status == .syncPending || status == .removalPending || (afterReconnect && status == .saving) {
            scheduleSync()
        }
    }

    func retry() async {
        confirmedSubscription = nil
        activate()
        await syncTask?.value
    }

    func receivedDeviceToken(_ data: Data) {
        let token = data.map { String(format: "%02x", $0) }.joined()
        guard !token.isEmpty else { return }
        failedAPNs = false
        if deviceToken != token {
            deviceToken = token
            scheduleSync()
        }
    }

    func failedToRegisterWithAPNs() {
        deviceToken = nil
        failedAPNs = true
        scheduleSync()
    }

    func removeBeforeUnpair() async -> Bool {
        guard !removingBeforeUnpair, storageReadable else { return false }
        removingBeforeUnpair = true
        pairingEpoch = UUID()
        defer { removingBeforeUnpair = false }

        var next = state
        next.preferences = .init()
        guard save(next) else { return false }
        scheduleSync()
        await syncTask?.value
        return !hasRegistration
    }

    private func scheduleSync() {
        syncAgain = true
        guard syncTask == nil else { return }
        syncTask = Task { [weak self] in
            guard let self else { return }
            while self.syncAgain {
                self.syncAgain = false
                await self.reconcile()
            }
            self.syncTask = nil
        }
    }

    private func reconcile() async {
        guard storageReadable else { return }
        guard let context else {
            if hasRegistration { status = .removalPending }
            return
        }

        let desired = preferences
        let permission = await authorization()
        guard self.context == context, desired == preferences else { return }
        let allowed = Self.allowsAlerts(permission)
        let unavailable: Status
        if environment == nil {
            unavailable = .buildUnavailable
        } else if !allowed && (desired.enabled || permission == .denied) {
            unavailable = .systemPermissionRequired
        } else {
            unavailable = desired.enabled ? .needsAgentList : .off
        }

        let needsRemovalBeforeReplacing = state.needsReplacement && (deviceToken == nil || context.viewID == nil)
        // A pending opt-out takes effect even while waiting for a token to register the remaining alerts.
        if let previous = state.possiblePublisherID,
           !desired.enabled || !allowed || environment == nil || needsRemovalBeforeReplacing ||
           (context.publisherID != nil && context.publisherID != previous) {
            guard await remove(previous, pairing: context.pairing) else { return }
            guard self.context == context, desired == preferences else { return }
        }
        guard desired.enabled, allowed, let environment, let publisherID = context.publisherID,
              let viewID = context.viewID else { status = unavailable; return }

        if !requestedAPNs {
            requestedAPNs = true
            registerForAPNs()
        }
        guard let deviceToken else {
            status = failedAPNs ? .registrationFailed : .saving
            return
        }
        let subscription = Subscription(publisherID: publisherID, viewID: viewID, token: deviceToken,
                                        environment: environment, preferences: desired)
        guard subscription != confirmedSubscription else { return }

        guard let registration = makeRegistration(publisherID: publisherID, options: subscription.options) else { return }
        status = .saving
        do {
            let receipt = try await update(registration, context.pairing)
            if receipt.registered {
                if state.needsReplacement, self.context == context, preferences == desired {
                    var next = state
                    next.needsReplacement = false
                    guard save(next) else { return }
                }
                if receipt.deliveryConfigured {
                    confirmedSubscription = subscription
                    lastConfirmation = .now
                }
            }
            status = !receipt.deliveryConfigured ? .deliveryUnavailable : receipt.registered ? .ready : .syncPending
        } catch {
            status = .syncPending
        }
    }

    private func remove(_ publisherID: UUID, pairing: PhonePairing) async -> Bool {
        guard let registration = makeRegistration(publisherID: publisherID, options: nil) else { return false }
        status = .saving
        do {
            let receipt = try await update(registration, pairing)
            guard !receipt.registered else { status = .removalPending; return false }
        } catch PhoneFetchError.unauthorized {
            // Rotation and disabled publishing revoke subscriptions for the old pairing.
        } catch {
            status = .removalPending
            return false
        }
        var next = state
        next.possiblePublisherID = nil
        next.needsReplacement = false
        confirmedSubscription = nil
        return save(next)
    }

    private func makeRegistration(publisherID: UUID, options: AgentNotificationOptions?) -> AgentNotificationRegistration? {
        var next = state
        guard next.revision < UInt64.max else { status = .storageFailed; return nil }
        next.revision += 1
        if options != nil { next.possiblePublisherID = publisherID }
        // Keep the revision and possible registration together before any request leaves the device.
        guard save(next) else { return nil }
        return AgentNotificationRegistration(publisherID: publisherID, deviceID: next.deviceID, revision: next.revision, options: options)
    }

    private func save(_ next: State) -> Bool {
        do {
            var directory = stateURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            try JSONEncoder().encode(next).write(to: stateURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            state = next
            preferences = next.preferences
            return true
        } catch {
            status = .storageFailed
            return false
        }
    }

    private static func allowsAlerts(_ permission: UNAuthorizationStatus) -> Bool {
        permission == .authorized || permission == .provisional || permission == .ephemeral
    }
}
