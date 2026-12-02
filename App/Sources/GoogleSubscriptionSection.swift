import DesignSystem
import SwiftUI
import YTData

struct GoogleSubscriptionSection: View {
    let sync: YouTubeSubscriptionSync
    let connect: () -> Void

    var body: some View {
        Section {
            if let channel = sync.channel {
                HStack(spacing: 12) {
                    ChannelAvatarView(url: channel.avatarURL, name: channel.name, size: 42)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: channel.name)
                            .font(.subheadline.weight(.semibold))
                        if let updatedAt = sync.updatedAt {
                            HStack(spacing: 4) {
                                Text("Synced")
                                Text(updatedAt, style: .relative)
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        } else {
                            Text("Active Channel")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: sync.requiresSignIn ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(sync.requiresSignIn ? .orange : Color.accentColor)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Active Channel")
                .accessibilityValue(channel.name)
                .accessibilityIdentifier("youtube.activeChannel")
            }

            if sync.isConfigured {
                if sync.needsSignIn {
                    Button(action: connect) {
                        HStack(spacing: 12) {
                            SettingsRowIcon(symbol: "person.crop.circle.fill", color: .red)
                            Text(sync.requiresSignIn ? "Reconnect Your YouTube Channel" : "Connect a YouTube Channel")
                                .foregroundStyle(.primary)
                        }
                    }
                    .disabled(sync.isWorking)
                    .accessibilityIdentifier("youtube.signIn")
                }

                if sync.isConnected {
                    Button {
                        TiTubeHaptics.light()
                        Task { await sync.refresh(force: true) }
                    } label: {
                        HStack(spacing: 12) {
                            SettingsRowIcon(symbol: "arrow.clockwise", color: .teal)
                            Text("Sync Now")
                                .foregroundStyle(.primary)
                        }
                    }
                    .disabled(sync.isWorking || sync.requiresSignIn)

                    if !sync.requiresSignIn {
                        Button(action: connect) {
                            HStack(spacing: 12) {
                                SettingsRowIcon(symbol: "person.2.fill", color: .blue)
                                Text("Switch YouTube Channel")
                                    .foregroundStyle(.primary)
                            }
                        }
                        .disabled(sync.isWorking)
                    }

                    Button(role: .destructive) {
                        TiTubeHaptics.warning()
                        sync.signOut()
                    } label: {
                        Label("Sign Out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                    .disabled(sync.isWorking)
                }

                if sync.isConnected || sync.message != nil {
                    Link(destination: URL(string: "https://support.google.com/youtube/answer/6019090")!) {
                        Label("Change Default Channel on YouTube", systemImage: "arrow.up.right.square")
                            .font(.footnote)
                    }
                }
            } else {
                Text("Google sign-in must be configured for this build of TiTube.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if sync.isWorking {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Syncing…")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
            if let failure = sync.failure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
            } else if let message = sync.message {
                Label(message, systemImage: "info.circle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("YouTube Account")
        }
    }
}
