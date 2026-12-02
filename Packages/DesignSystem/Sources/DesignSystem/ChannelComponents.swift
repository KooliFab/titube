import Core
import SwiftUI

/// Single source of truth for subscription status & toggle across ChannelView, SubscriptionsView, and PlayerUI.
public struct SubscribeButton: View {
    private let channel: ChannelSummary
    private let library: any SubscriptionStore
    private let controlSize: ControlSize
    private let syncedLabel: String
    private let accessibilityID: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.platformPolicy) private var policy

    public init(
        channel: ChannelSummary,
        library: any SubscriptionStore,
        controlSize: ControlSize = .small,
        syncedLabel: String = String(localized: "Subscribed"),
        accessibilityID: String? = nil
    ) {
        self.channel = channel
        self.library = library
        self.controlSize = controlSize
        self.syncedLabel = syncedLabel
        self.accessibilityID = accessibilityID
    }

    public var body: some View {
        if !channel.id.isEmpty {
            if library.isYouTubeSubscription(channelID: channel.id) {
                Label(syncedLabel, systemImage: "checkmark.circle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(TiTubeColors.accentTint(colorScheme: colorScheme), in: Capsule())
            } else {
                let subscribed = library.isSubscribed(channelID: channel.id)
                let button = Button {
                    TiTubeHaptics.medium()
                    library.toggleSubscription(channel)
                } label: {
                    Label(subscribed ? "Subscribed" : "Subscribe", systemImage: subscribed ? "checkmark" : "plus")
                        .font(.subheadline.weight(.semibold))
                        .contentTransition(.symbolEffect(.replace))
                        .padding(.horizontal, policy.isDesktop ? 14 : 0)
                        .padding(.vertical, policy.isDesktop ? 7 : 0)
                        .background {
                            if policy.isDesktop {
                                Capsule().fill(
                                    subscribed
                                        ? TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack)
                                        : Color.accentColor
                                )
                            }
                        }
                        .foregroundStyle(subscribed ? Color.primary : Color.white)
                        .contentShape(Capsule())
                }
                .subscribePlatformButtonStyle(
                    isDesktop: policy.isDesktop,
                    subscribed: subscribed,
                    controlSize: controlSize,
                    colorScheme: colorScheme,
                    pureBlack: pureBlack
                )
                .accessibilityLabel(subscribed ? "Unsubscribe" : "Subscribe")

                if let accessibilityID {
                    button.accessibilityIdentifier(accessibilityID)
                } else {
                    button
                }
            }
        }
    }
}

private extension View {
    @ViewBuilder
    func subscribePlatformButtonStyle(
        isDesktop: Bool,
        subscribed: Bool,
        controlSize: ControlSize,
        colorScheme: ColorScheme,
        pureBlack: Bool
    ) -> some View {
        if isDesktop {
            self.buttonStyle(TiTubePressStyle(scale: 0.96))
        } else {
            self
                .buttonStyle(.borderedProminent)
                .tint(subscribed ? TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack) : .accentColor)
                .foregroundStyle(subscribed ? Color.primary : Color.white)
                .buttonBorderShape(.capsule)
                .controlSize(controlSize)
        }
    }
}

public struct ChannelIdentityRow: View {
    private let channel: ChannelSummary
    private let subtitle: String?
    private let avatarSize: CGFloat
    private let onOpen: (() -> Void)?

    public init(
        channel: ChannelSummary,
        subtitle: String? = nil,
        avatarSize: CGFloat = 38,
        onOpen: (() -> Void)? = nil
    ) {
        self.channel = channel
        self.subtitle = subtitle
        self.avatarSize = avatarSize
        self.onOpen = onOpen
    }

    private var displayName: String {
        channel.name.isEmpty ? (channel.id.isEmpty ? String(localized: "YouTube Channel") : channel.id) : channel.name
    }

    public var body: some View {
        if let onOpen, !channel.id.isEmpty {
            Button {
                TiTubeHaptics.light()
                onOpen()
            } label: {
                content
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open channel \(displayName)")
        } else {
            content
        }
    }

    private var content: some View {
        HStack(spacing: 10) {
            ChannelAvatarView(url: channel.avatarURL, name: displayName, size: avatarSize)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: displayName)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(verbatim: subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .contentShape(Rectangle())
    }
}

/// Reusable channel card with optional subscription button (used in PlayerDetailsView and Search).
public struct ChannelActionCard: View {
    private let channel: ChannelSummary
    private let library: (any SubscriptionStore)?
    private let onOpenChannel: ((ChannelSummary) -> Void)?
    private let subscribeAccessibilityID: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.platformPolicy) private var policy

    public init(
        channel: ChannelSummary,
        library: (any SubscriptionStore)?,
        onOpenChannel: ((ChannelSummary) -> Void)? = nil,
        subscribeAccessibilityID: String? = nil
    ) {
        self.channel = channel
        self.library = library
        self.onOpenChannel = onOpenChannel
        self.subscribeAccessibilityID = subscribeAccessibilityID
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let canOpen = onOpenChannel != nil && !channel.id.isEmpty
        HStack(spacing: 12) {
            ChannelIdentityRow(
                channel: channel,
                subtitle: canOpen ? String(localized: "View channel") : nil,
                avatarSize: 38,
                onOpen: canOpen ? { onOpenChannel?(channel) } : nil
            )

            Spacer(minLength: 8)

            if let library {
                SubscribeButton(
                    channel: channel,
                    library: library,
                    controlSize: .small,
                    accessibilityID: subscribeAccessibilityID
                )
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
        .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
    }
}

/// Reusable channel tile for multi-column grids (SubscriptionsView & SearchView).
public struct ChannelGridCard: View {
    private let channel: ChannelSummary
    private let badgeText: String?
    private let subtitle: String?
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.platformPolicy) private var policy

    public init(channel: ChannelSummary, badgeText: String? = nil, subtitle: String? = nil) {
        self.channel = channel
        self.badgeText = badgeText
        self.subtitle = subtitle
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: TiTubeRadius.card, style: .continuous)
        let name = channel.name.isEmpty ? channel.id : channel.name
        HStack(spacing: 12) {
            ChannelAvatarView(url: channel.avatarURL, name: name, size: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: name)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if let badgeText {
                    Text(verbatim: badgeText)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(
                            TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack),
                            in: Capsule()
                        )
                } else if let subtitle {
                    Text(verbatim: subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 4)
        }
        .padding(12)
        .background(TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack), in: shape)
        .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
        .titubeHoverSurface(cornerRadius: TiTubeRadius.card)
    }
}

/// Adaptive channel header banner (centered vertical on compact, horizontal banner on wide).
public struct ChannelHeroBanner: View {
    private let channel: ChannelSummary
    private let library: any SubscriptionStore
    private let subtitle: String?
    private let isWide: Bool
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.platformPolicy) private var policy

    public init(
        channel: ChannelSummary,
        library: any SubscriptionStore,
        subtitle: String? = nil,
        isWide: Bool
    ) {
        self.channel = channel
        self.library = library
        self.subtitle = subtitle
        self.isWide = isWide
    }

    private var displayName: String {
        channel.name.isEmpty ? channel.id : channel.name
    }

    private var heroGradient: LinearGradient {
        LinearGradient(
            colors: [
                Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.1),
                TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    public var body: some View {
        if isWide {
            let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
            HStack(spacing: 18) {
                ChannelAvatarView(url: channel.avatarURL, name: displayName, size: 78)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.1), radius: 12, y: 5)

                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: displayName)
                        .font(.title.weight(.bold))
                        .lineLimit(2)
                    if let subtitle {
                        Text(verbatim: subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer(minLength: 12)

                SubscribeButton(
                    channel: channel,
                    library: library,
                    controlSize: .regular,
                    syncedLabel: String(localized: "Subscribed on YouTube")
                )
            }
            .padding(20)
            .background(heroGradient, in: shape)
            .overlay(shape.strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.5))
        } else {
            VStack(spacing: 14) {
                ChannelAvatarView(url: channel.avatarURL, name: displayName, size: 84)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.1), radius: 12, y: 5)

                Text(verbatim: displayName)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)

                SubscribeButton(
                    channel: channel,
                    library: library,
                    controlSize: .regular,
                    syncedLabel: String(localized: "Subscribed on YouTube")
                )
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .padding(.horizontal, 12)
            .background(heroGradient)
        }
    }
}
