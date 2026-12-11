import Foundation
import Observation
import RemoteCodeKit
import RemoteDisplayClient
import RemoteDisplayKit
import SwiftUI

/// Remote Display on the Mac (the plugin `remoteDisplay`, D-121).
///
/// Pairing goes through Remote Code's encrypted channel: `POST /v1/pair` on Remote Display's
/// hub answers the same payload as its QR code. The picture then comes straight from Remote
/// Display on the Mac, over its own Noise-encrypted connection, so this tab needs the Mac on
/// the same network or on Tailscale.
@MainActor
@Observable
final class DisplayStore {
    private struct InstallStatus: Decodable {
        var installed: Bool
    }

    struct HubStatus: Decodable, Equatable {
        var version: String
        var macName: String
        var macId: String
        var port: Int?
        var screenRecording: Bool
        var accessibility: Bool
        var devices: Int
    }

    enum Phase: Equatable {
        case idle, opening, pairing, ready
        case failed(String)
    }

    private(set) var isAvailable = false
    private(set) var hub: HubStatus?
    private(set) var phase: Phase = .idle
    let model: DisplayModel

    @ObservationIgnored private weak var connection: MacConnection?
    @ObservationIgnored private var opening = false

    init() {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        model = DisplayModel(
            store: PairingStore(defaultsKey: "remoteCode.display.macs", keychainService: "com.ardasenturk.Pilothouse.display"),
            device: DisplayModel.defaultDevice(appVersion: version)
        )
    }

    func attach(_ connection: MacConnection) {
        self.connection = connection
    }

    func connected(capabilities: Set<String>) async {
        guard capabilities.contains(HostCapability.remoteDisplay),
              let status: InstallStatus = try? await json("GET", "/host/status") else {
            isAvailable = false
            return
        }
        isAvailable = status.installed
    }

    var needsPermissions: Bool {
        if let status = model.status { return !status.screenRecording || !status.accessibility }
        if let hub { return !hub.screenRecording || !hub.accessibility }
        return false
    }

    /// Opens Remote Display on the Mac if it isn't running, pairs once, and connects.
    func open() async {
        guard !opening, !model.isConnected else { return }
        opening = true
        defer { opening = false }
        phase = .opening
        do {
            // Remote Code opens the app when its hub doesn't answer.
            let hub: HubStatus = try await json("GET", "/v1/status", timeout: 30)
            self.hub = hub
            if let mac = model.store.macs().first(where: { $0.id == hub.macId }) {
                await model.connect(mac)
                if model.failureCode == .deviceRevoked || model.failureCode == .unauthorized {
                    try await pair()
                }
            } else {
                try await pair()
            }
            if case .failed(let message) = model.state, model.mac == nil {
                phase = .failed(message)
            } else {
                phase = .ready
            }
        } catch {
            phase = .failed((error as? ErrorPayload)?.message ?? error.localizedDescription)
        }
    }

    private func pair() async throws {
        phase = .pairing
        let pairing: RemoteDisplayKit.PairingPayload = try await json("POST", "/v1/pair")
        await model.pair(pairing)
    }

    /// Asks the Mac to show the next missing permission in System Settings.
    func requestPermissions() async {
        let _: [String: Bool]? = try? await json("POST", "/v1/permissions")
    }

    private func json<T: Decodable>(_ method: String, _ path: String, timeout: Int = 20) async throws -> T {
        guard let client = connection?.client else { throw MacClientError.notConnected }
        let request = PluginRequest(plugin: PluginID.remoteDisplay, method: method, path: path, timeout: timeout)
        guard case .pluginResponse(let result) = try await client.request(.plugin(request), timeout: Double(timeout + 10)) else {
            throw MacClientError.unexpectedResponse("plugin")
        }
        return try JSONDecoder().decode(T.self, from: result.body)
    }
}

/// The Display tab: Remote Display's overview and windows inside Remote Code.
struct DisplayHomeView: View {
    let store: DisplayStore

    var body: some View {
        Group {
            switch store.phase {
            case .ready:
                DisplayRootView(model: store.model, accessory: store.needsPermissions ? AnyView(permissionsButton) : nil)
            case .failed(let message):
                NavigationStack {
                    ContentUnavailableView {
                        Label("Remote Display isn't answering", systemImage: "macwindow.badge.plus")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try Again") { Task { await store.open() } }
                            .buttonStyle(.borderedProminent)
                    }
                    .navigationTitle("Display")
                }
            case .idle, .opening, .pairing:
                NavigationStack {
                    ProgressView(store.phase == .pairing ? String(localized: "Pairing with Remote Display…") : String(localized: "Opening Remote Display on your Mac…"))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .navigationTitle("Display")
                }
            }
        }
        .task { await store.open() }
    }

    private var permissionsButton: some View {
        Button {
            Task { await store.requestPermissions() }
        } label: {
            Label("Ask the Mac for Permission", systemImage: "lock.shield")
        }
    }
}
