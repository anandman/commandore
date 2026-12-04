import AppKit
import SwiftUI
import UniformTypeIdentifiers
import Vision

struct DesktopFleetSettings: View {
    @ObservedObject var store: DesktopFleetStore
    @State private var code = ""
    @State private var message: String?
    @State private var choosingImage = false

    var body: some View {
        Form {
            Section("Fleet source") {
                Picker("Connect to", selection: Binding(get: { store.source }, set: store.selectSource)) {
                    Text("This Mac").tag(DesktopFleetSource.local)
                    if store.pairedHost != nil || store.source == .published {
                        Text(store.publishedFeed?.publisherName ?? store.pairedHost ?? "Published Fleet").tag(DesktopFleetSource.published)
                    }
                }
                .disabled(!store.canSwitchFleet)
                Text("Choose this Mac’s FleetBridge service or pair with a publishing Mac to share its lists and agent state.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Pair with a publishing Mac") {
                SecureField("Pairing code", text: $code)
                    .onSubmit { if !code.isEmpty { connect(code) } }
                HStack {
                    Button("Pair", action: { connect(code) }).disabled(code.isEmpty)
                    Button("Import QR Image…") { choosingImage = true }
                    if store.connecting { ProgressView().controlSize(.small) }
                }
                .disabled(!store.canSwitchFleet)
                Text("Use the pairing code from Wokintosh → Settings → iPhone & iPad on the publishing Mac. Both Macs need access to its private Tailscale address.")
                    .font(.caption).foregroundStyle(.secondary)
                if store.pairedHost != nil {
                    Button("Forget Published Fleet") {
                        do { try store.forgetFleet(); message = nil }
                        catch { message = error.localizedDescription }
                    }.disabled(!store.canSwitchFleet)
                }
                if store.localConfiguration?.publishing.enabled == true {
                    Button("Copy This Mac’s Pairing Code") {
                        Task {
                            do {
                                let value = try await store.localPairingCode()
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(value, forType: .string)
                                message = "Pairing code copied. Share it only with devices you trust."
                            } catch { message = error.localizedDescription }
                        }
                    }
                }
            }
            if let detail = message ?? store.connectionError {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .fileImporter(isPresented: $choosingImage, allowedContentTypes: [.image]) { result in
            Task {
                do {
                    let url = try result.get()
                    let value = try await Task.detached(priority: .userInitiated) {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        let request = VNDetectBarcodesRequest()
                        request.symbologies = [.qr]
                        try VNImageRequestHandler(url: url).perform([request])
                        let codes = (request.results ?? []).compactMap(\.payloadStringValue)
                        guard codes.count == 1, let value = codes.first else { throw DesktopFleetError.invalidPairing }
                        return value
                    }.value
                    await pair(value)
                } catch { message = error.localizedDescription }
            }
        }
    }

    private func connect(_ value: String) {
        Task { await pair(value) }
    }

    private func pair(_ value: String) async {
        message = nil
        do {
            try await store.pair(value)
            code = ""
        } catch { message = error.localizedDescription }
    }
}
