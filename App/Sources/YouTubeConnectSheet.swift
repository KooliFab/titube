import DesignSystem
import SwiftUI
import YTData

/// Focused modal sheet for connecting/switching the Google OAuth account used to sync subscriptions (0 `#if os`).
struct YouTubeConnectSheet: View {
    let sync: YouTubeSubscriptionSync
    let onConnected: (String) -> Void
    let onSkip: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.platformPolicy) private var policy
    @State private var isSigningIn = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.badge.checkmark")
                            .font(.system(size: 38, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 76, height: 76)
                            .background(Color.accentColor.gradient, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .shadow(color: Color.accentColor.opacity(0.28), radius: 14, y: 6)

                        Text("Connect Your YouTube Channel")
                            .font(.title2.weight(.bold))
                            .multilineTextAlignment(.center)
                            .accessibilityAddTraits(.isHeader)

                        Text("Sync your subscriptions and browse your recommendations directly in TiTube.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.top, 16)

                    VStack(alignment: .leading, spacing: 12) {
                        stepCard(
                            number: "1",
                            title: "Authorize Google",
                            detail: "TiTube only reads your subscriptions list to populate the Subscriptions feed."
                        )
                        stepCard(
                            number: "2",
                            title: "Browse YouTube directly",
                            detail: "Every video you select opens automatically in the native media player."
                        )
                    }

                    if let failure = sync.failure {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(failure)
                                .font(.footnote)
                                .foregroundStyle(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(14)
                        .background(
                            Color.red.opacity(colorScheme == .dark ? 0.16 : 0.1),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                    }
                }
                .padding(20)
            }
            .titubeCanvasBackground()
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 10) {
                    Button {
                        guard !isSigningIn, !sync.isWorking else { return }
                        TiTubeHaptics.light()
                        isSigningIn = true
                        Task {
                            defer { isSigningIn = false }
                            if let channel = await sync.signIn() {
                                TiTubeHaptics.success()
                                onConnected(channel.name)
                            }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if isSigningIn { ProgressView().tint(.white) }
                            Text(isSigningIn ? "Signing in…" : "Continue with Google")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 40)
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.roundedRectangle(radius: 14))
                    .disabled(isSigningIn || sync.isWorking)
                    .accessibilityIdentifier("youtube.connection.continue")

                    Button {
                        TiTubeHaptics.light()
                        onSkip()
                    } label: {
                        Text("Open YouTube Without Syncing")
                            .font(.subheadline.weight(.medium))
                            .frame(maxWidth: .infinity, minHeight: 36)
                    }
                    .disabled(isSigningIn)
                    .accessibilityIdentifier("youtube.connection.skip")
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
                .background(.regularMaterial)
            }
            .navigationTitle("YouTube Account")
            .titubeInlineNavigationTitle()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .disabled(isSigningIn)
                }
            }
        }
        .frame(
            minWidth: policy.isDesktop ? 440 : nil,
            minHeight: policy.isDesktop ? 480 : nil
        )
        .interactiveDismissDisabled(isSigningIn)
    }

    private func stepCard(number: String, title: LocalizedStringKey, detail: LocalizedStringKey) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return HStack(alignment: .top, spacing: 12) {
            Text(verbatim: number)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(Color.accentColor, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
        .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
    }
}
