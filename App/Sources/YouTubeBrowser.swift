import DesignSystem
import SwiftUI
import YTData

/// Embedded YouTube home feed view: mounts `EmbeddedYouTubePage`, channel switcher bar, sync banner, and adaptive navigation toolbar.
struct YouTubeHomeView: View {
    let useTestPage: Bool
    let bottomInset: CGFloat
    let resetTrigger: Int
    let preferDesktop: Bool
    let showNavigationToolbar: Bool
    var hideNavigationBar: Bool = false
    let controller: YouTubeBrowserController
    @Binding var channelToConfirm: String?
    let onOpenDirectLink: (() -> Void)?
    let onVideo: (SharedVideoLink) -> Void
    var onWatchLater: ((HomeWatchLaterAction) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @State private var failed = false
    @State private var revision = 0
    @State private var watchLaterToast: (message: String, symbol: String, id: UUID)?
    @State private var toastTask: Task<Void, Never>?

    private var showsChannelStrip: Bool {
        if useTestPage { return false }
        if controller.channels.count > 1 { return true }
        if showNavigationToolbar { return false }
        if controller.isOnAccountFlowPage { return true }
        return controller.hasCheckedAccount
    }

    var body: some View {
        VStack(spacing: 0) {
            if let channel = channelToConfirm {
                syncConfirmationBanner(channel: channel)
                Divider()
            }

            if showsChannelStrip {
                channelSwitcherStrip
                Divider()
            }

            EmbeddedYouTubePage(
                useTestPage: useTestPage,
                preferDesktop: preferDesktop,
                bottomInset: bottomInset,
                isDarkMode: colorScheme == .dark,
                pureBlackDarkMode: pureBlack,
                controller: controller,
                onVideo: onVideo,
                onWatchLater: { action in
                    onWatchLater?(action)
                    showWatchLaterToast(saved: action.saved)
                },
                onLoaded: { failed = false },
                onFailure: { failed = true }
            )
            .id(revision)
            .overlay(alignment: .top) {
                if controller.estimatedProgress > 0 && controller.estimatedProgress < 1 {
                    ProgressView(value: controller.estimatedProgress)
                        .progressViewStyle(.linear)
                        .tint(Color.accentColor)
                        .frame(height: 2)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                if let toast = watchLaterToast {
                    Label(toast.message, systemImage: toast.symbol)
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .titubeGlass(cornerRadius: 20)
                        .shadow(color: .black.opacity(0.18), radius: 10, y: 4)
                        .padding(.top, 12)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .overlay {
                if failed {
                    ContentUnavailableView {
                        Label("Unable to Load YouTube", systemImage: "wifi.exclamationmark")
                    } description: {
                        Text("Check your internet connection and try again.")
                    } actions: {
                        Button("Try Again") {
                            TiTubeHaptics.light()
                            failed = false
                            revision += 1
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .titubeCanvasBackground()
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showsChannelStrip)
        .titubeCanvasBackground()
        #if os(iOS)
        .toolbar(hideNavigationBar ? .hidden : .visible, for: .navigationBar)
        #endif
        .toolbar {
            if showNavigationToolbar {
                ToolbarItemGroup(placement: .navigation) {
                    Button {
                        controller.goBack()
                    } label: {
                        Image(systemName: "chevron.backward")
                    }
                    .disabled(!controller.canGoBack)
                    .help("Back (⌘[)")
                    .accessibilityLabel("Back")

                    Button {
                        controller.goForward()
                    } label: {
                        Image(systemName: "chevron.forward")
                    }
                    .disabled(!controller.canGoForward)
                    .help("Forward (⌘])")
                    .accessibilityLabel("Forward")
                }

                ToolbarItemGroup(placement: .primaryAction) {
                    toolbarChannelMenu

                    Button {
                        controller.returnHomeOrScrollTop()
                    } label: {
                        Image(systemName: "house")
                    }
                    .help("YouTube Home")
                    .accessibilityLabel("YouTube Home")

                    Button {
                        controller.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .help("Reload (⌘R)")
                    .accessibilityLabel("Reload")

                    if let onOpenDirectLink {
                        Button(action: onOpenDirectLink) {
                            Image(systemName: "link.badge.plus")
                        }
                        .help("Open YouTube Link (⌘L)")
                        .accessibilityLabel("Open YouTube Link")
                    }
                }
            }
        }
        .onChange(of: resetTrigger) { _, _ in
            controller.returnHomeOrScrollTop()
        }
        .onChange(of: preferDesktop) { _, next in
            controller.preferDesktop = next
        }
        .onDisappear {
            toastTask?.cancel()
            toastTask = nil
            watchLaterToast = nil
        }
    }

    @ViewBuilder
    private var channelSwitcherStrip: some View {
        if controller.isOnAccountFlowPage && !showNavigationToolbar {
            HStack(spacing: 10) {
                Button {
                    TiTubeHaptics.light()
                    controller.goHome()
                } label: {
                    Label("Back to Home", systemImage: "chevron.backward")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(TiTubeColors.canvas(colorScheme: colorScheme, pureBlack: pureBlack))
        } else if controller.channels.count > 1 {
            HStack(spacing: 6) {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(controller.channels) { channel in
                                channelChip(channel)
                                    .id(channel.id)
                            }
                        }
                        .padding(.leading, 12)
                        .padding(.trailing, 4)
                        .padding(.vertical, 7)
                    }
                    .onChange(of: controller.activeChannel?.id) { _, activeID in
                        guard let activeID else { return }
                        withAnimation(.easeInOut(duration: 0.25)) {
                            proxy.scrollTo(activeID, anchor: .center)
                        }
                    }
                }

                Menu {
                    channelMenuContent
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Circle())
                }
                .titubeMenuControl()
                .padding(.trailing, 8)
                .help("YouTube Channel Options")
                .accessibilityLabel("YouTube Channel Options")
                .accessibilityIdentifier("home.channelSwitcher.more")
            }
            .background(TiTubeColors.canvas(colorScheme: colorScheme, pureBlack: pureBlack))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.channelSwitcher")
        } else if !controller.isSignedIn {
            HStack(spacing: 10) {
                Label("Sign in to access your channels", systemImage: "person.crop.circle")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    TiTubeHaptics.light()
                    controller.openYouTubeSignIn()
                } label: {
                    Text("Sign In")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .accessibilityIdentifier("home.signIn")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(TiTubeColors.canvas(colorScheme: colorScheme, pureBlack: pureBlack))
        } else if let active = controller.activeChannel {
            HStack(spacing: 8) {
                ChannelAvatarView(url: active.avatarURL, name: active.name, size: 20)
                Text(verbatim: active.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Menu {
                    channelMenuContent
                } label: {
                    Label("Switch", systemImage: "chevron.down")
                        .font(.caption.weight(.semibold))
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .accessibilityIdentifier("home.channelSwitcher.single")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(TiTubeColors.canvas(colorScheme: colorScheme, pureBlack: pureBlack))
        } else {
            HStack(spacing: 10) {
                Label("Switch YouTube Channel", systemImage: "person.2")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button {
                    TiTubeHaptics.light()
                    controller.refreshChannels(force: true)
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(controller.isLoadingChannels)
                .accessibilityLabel("Refresh Channels")

                Button("Switcher") {
                    TiTubeHaptics.light()
                    controller.openYouTubeChannelSwitcher()
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(TiTubeColors.canvas(colorScheme: colorScheme, pureBlack: pureBlack))
        }
    }

    private func channelChip(_ channel: YouTubeWebChannel) -> some View {
        let isSwitchingThis = controller.switchingChannelID == channel.id
        let isSelected = channel.isSelected
        let isDisabled = controller.switchingChannelID != nil && !isSwitchingThis

        return Button {
            TiTubeHaptics.selection()
            controller.switchChannel(channel)
        } label: {
            HStack(spacing: 6) {
                if isSwitchingThis {
                    ProgressView()
                        .controlSize(.mini)
                        .tint(isSelected ? .white : .accentColor)
                        .frame(width: 20, height: 20)
                } else {
                    ChannelAvatarView(url: channel.avatarURL, name: channel.name, size: 20)
                }
                Text(verbatim: channel.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .padding(.leading, 6)
            .padding(.trailing, 11)
            .padding(.vertical, 5)
            .background(
                isSelected
                    ? Color.accentColor
                    : TiTubeColors.surface(colorScheme: colorScheme, pureBlack: pureBlack),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .overlay(
                Capsule().strokeBorder(
                    isSelected ? Color.clear : TiTubeColors.hairline(colorScheme: colorScheme),
                    lineWidth: 0.5
                )
            )
        }
        .buttonStyle(TiTubePressStyle(scale: 0.96))
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.6 : 1)
        .help(channel.handle ?? channel.byline ?? channel.name)
        .accessibilityLabel("Channel \(channel.name)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("home.channel.\(channel.id)")
    }

    private var toolbarChannelMenu: some View {
        Menu {
            channelMenuContent
        } label: {
            if let active = controller.activeChannel {
                HStack(spacing: 6) {
                    if controller.switchingChannelID != nil {
                        ProgressView()
                            .controlSize(.mini)
                            .frame(width: 18, height: 18)
                    } else {
                        ChannelAvatarView(url: active.avatarURL, name: active.name, size: 18)
                    }
                    Text(verbatim: active.name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .frame(maxWidth: 140)
                }
            } else {
                Image(systemName: controller.isSignedIn ? "person.2" : "person.crop.circle")
            }
        }
        .help("Switch YouTube Channel")
        .accessibilityLabel("Switch YouTube Channel")
        .accessibilityIdentifier("home.toolbar.channelMenu")
    }

    @ViewBuilder
    private var channelMenuContent: some View {
        if let email = controller.activeChannel?.accountEmail ?? controller.channels.first?.accountEmail {
            Text(verbatim: email)
        }

        if !controller.channels.isEmpty {
            Section("Channels") {
                ForEach(controller.channels) { channel in
                    Button {
                        TiTubeHaptics.selection()
                        controller.switchChannel(channel)
                    } label: {
                        let subtitle = channel.handle ?? channel.byline
                        let title = subtitle.map { "\(channel.name) · \($0)" } ?? channel.name
                        if channel.isSelected {
                            Label(title, systemImage: "checkmark")
                        } else {
                            Text(verbatim: title)
                        }
                    }
                    .disabled(controller.switchingChannelID != nil)
                }
            }
        }

        Divider()

        Button {
            TiTubeHaptics.light()
            controller.refreshChannels(force: true)
        } label: {
            Label("Refresh Channels", systemImage: "arrow.clockwise")
        }
        .disabled(controller.isLoadingChannels)

        if controller.isSignedIn {
            Button {
                TiTubeHaptics.light()
                controller.openYouTubeChannelSwitcher()
            } label: {
                Label("Manage YouTube Accounts…", systemImage: "person.2")
            }
        } else {
            Button {
                TiTubeHaptics.light()
                controller.openYouTubeSignIn()
            } label: {
                Label("Sign In to YouTube…", systemImage: "person.crop.circle.badge.plus")
            }
        }
    }

    private func showWatchLaterToast(saved: Bool) {
        toastTask?.cancel()
        let entry = (
            message: saved ? String(localized: "Added to Watch Later") : String(localized: "Removed from Watch Later"),
            symbol: saved ? "bookmark.fill" : "bookmark.slash",
            id: UUID()
        )
        withAnimation(.easeOut(duration: 0.2)) {
            watchLaterToast = entry
        }
        toastTask = Task {
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled, watchLaterToast?.id == entry.id else { return }
            withAnimation(.easeIn(duration: 0.2)) {
                watchLaterToast = nil
            }
            toastTask = nil
        }
    }

    private func syncConfirmationBanner(channel: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.accentColor)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                Text("Subscriptions Synced")
                    .font(.subheadline.weight(.semibold))
                Text("In YouTube, sign in with the same Google account and select \"\(channel)\".")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                withAnimation(.easeOut(duration: 0.2)) {
                    channelToConfirm = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.semibold))
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Dismiss sign-in hint")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 10)
        .background(.thinMaterial)
    }
}
