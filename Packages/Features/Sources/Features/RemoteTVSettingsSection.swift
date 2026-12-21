import Core
import DesignSystem
import SwiftUI

struct RemoteTVSettingsSection: View {
    let showIcons: Bool
    @Environment(\.remoteTVCaster) private var remoteTV
    @State private var addressInput = ""
    @State private var tokenInput = ""

    var body: some View {
        if let remoteTV {
            Section {
                if !remoteTV.devices.isEmpty {
                    ForEach(remoteTV.devices) { device in
                        Button {
                            remoteTV.selectDevice(device)
                        } label: {
                            HStack(spacing: 12) {
                                if showIcons {
                                    SettingsRowIcon(symbol: "tv.fill", color: .purple)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(device.name)
                                        .foregroundStyle(.primary)
                                    Text(device.addressDisplay)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if remoteTV.selectedDevice?.id == device.id {
                                    Label(
                                        remoteTV.isReachable ? String(localized: "Connected") : String(localized: "Offline"),
                                        systemImage: remoteTV.isReachable ? "checkmark.circle.fill" : "wifi.slash"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(remoteTV.isReachable ? .green : .secondary)
                                }
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    if showIcons {
                        SettingsRowIcon(symbol: "network", color: .indigo)
                    }
                    TextField("TV receiver address (e.g. 192.168.1.50)", text: $addressInput)
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                        .autocorrectionDisabled()
                        .onSubmit { Task { await remoteTV.setManualAddress(addressInput) } }
                    Button("Test") {
                        Task { await remoteTV.setManualAddress(addressInput) }
                    }
                    .buttonStyle(.bordered)
                }

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        if showIcons {
                            SettingsRowIcon(symbol: "key.fill", color: .gray)
                        }
                        SecureField("Access token (optional)", text: $tokenInput)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .autocorrectionDisabled()
                            .onSubmit { Task { await remoteTV.setAccessToken(tokenInput) } }
                        Button("Save") {
                            Task { await remoteTV.setAccessToken(tokenInput) }
                        }
                        .buttonStyle(.bordered)
                        .disabled(tokenInput.trimmingCharacters(in: .whitespacesAndNewlines) == remoteTV.accessToken)
                    }
                    Text("Only needed when the receiver sets TITUBE_TV_TOKEN.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if !remoteTV.manualAddress.isEmpty {
                    Button("Remove custom address") {
                        Task {
                            if await remoteTV.setManualAddress("") { addressInput = "" }
                        }
                    }
                }
                Button("Retry") { Task { await remoteTV.retryConnection() } }
                    .disabled(remoteTV.isConnecting)

                if let error = remoteTV.manualAddressError ?? remoteTV.lastError, !error.isEmpty {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("TiTube TV")
            } footer: {
                Text("Automatically discovers your TiTube TV receiver via Bonjour (_titube._tcp) or uses a manual IP address to stream media to your TV.")
            }
            .onAppear {
                addressInput = remoteTV.manualAddress
                tokenInput = remoteTV.accessToken
                remoteTV.startDiscovery()
            }
        }
    }
}
