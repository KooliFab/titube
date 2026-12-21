import Core
import DesignSystem
import SwiftUI

/// The receiver owns playback and queue order. Local playback changes only on an explicit handoff.
public struct TVSessionView: View {
    let caster: any RemoteTVCasting
    let player: any PlayerControlling
    let settings: PlaybackSettings
    let videos: [VideoSummary]
    let fromPlayer: Bool
    let presented: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var showDevices = false
    @State private var seekDraft: Double?
    @State private var volumeDraft: Double?
    @State private var working = false
    @State private var feedback = ""
    @State private var confirmed = 0
    @State private var batchDevice: String?
    @State private var uncertain = false
    @State private var finished = false

    public init(caster: any RemoteTVCasting, player: any PlayerControlling, settings: PlaybackSettings,
                videos: [VideoSummary] = [], fromPlayer: Bool = false, presented: Bool = false) {
        self.caster = caster
        self.player = player
        self.settings = settings
        self.videos = videos
        self.fromPlayer = fromPlayer
        self.presented = presented
    }

    private var active: RemoteTVStatus? { caster.hasActiveSession ? caster.status : nil }

    public var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    if !videos.isEmpty { selection }
                    if !caster.isReachable || !caster.hasReceiverActivity {
                        connectionStatus
                    }
                    if let status = caster.status, caster.hasReceiverActivity {
                        if geometry.size.width >= 720 {
                            HStack(alignment: .top, spacing: 32) {
                                currentPlayback(status).frame(maxWidth: .infinity)
                                queue(status).frame(maxWidth: .infinity)
                            }
                        } else {
                            currentPlayback(status)
                            queue(status)
                        }
                    }
                    if let error = caster.lastError { Label(error, systemImage: "exclamationmark.triangle") }
                    DisclosureGroup(isExpanded: $showDevices) {
                        VStack(alignment: .leading, spacing: 12) {
                            ForEach(caster.devices) { device in
                                Button { caster.selectDevice(device) } label: {
                                    Label(device.name, systemImage: caster.selectedDevice?.id == device.id && caster.isReachable ? "checkmark.circle.fill" : "tv")
                                }
                            }
                            TextField("TV IP address or hostname", text: $address)
                                .textFieldStyle(.roundedBorder)
                                .autocorrectionDisabled()
                                .onSubmit(connect)
                            Button("Connect", action: connect)
                                .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || caster.isConnecting)
                            if let error = caster.manualAddressError {
                                Label(error, systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.secondary)
                            }
                            if !caster.manualAddress.isEmpty {
                                Button("Remove custom address") {
                                    Task { if await caster.setManualAddress("") { address = "" } }
                                }
                                .disabled(caster.isConnecting)
                            }
                        }.padding(.top, 12)
                    } label: { Label(caster.selectedDevice?.name ?? String(localized: "Choose a device"), systemImage: "network") }
                    .disabled(working)
                }
                .frame(maxWidth: 1040, alignment: .leading)
                .padding()
                .frame(maxWidth: .infinity)
            }
        }
        .navigationTitle("TiTube TV")
        .titubeInlineNavigationTitle()
        .interactiveDismissDisabled(working)
        .onChange(of: feedback) { _, message in
            if !message.isEmpty && (!working || finished || uncertain) {
                AccessibilityNotification.Announcement(message).post()
            }
        }
        .toolbar {
            if presented {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Close") { dismiss() }.disabled(working)
                }
            }
        }
        .task {
            address = caster.manualAddress
            caster.startDiscovery()
            await caster.refreshStatus()
            showDevices = !caster.isReachable
        }
    }

    private func connect() {
        guard !address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        Task { _ = await caster.setManualAddress(address) }
    }

    private var connectionStatus: some View {
        let title: LocalizedStringKey
        let message: LocalizedStringKey
        if caster.isReachable {
            title = "TV is idle"
            message = "Choose a video or playlist in TiTube to play it here."
        } else if caster.hasReceiverActivity && caster.lastError == nil {
            title = "Reconnecting to TV…"
            message = "The last known queue stays visible while reconnecting."
        } else if caster.isConnecting {
            title = "Connecting to TV…"
            message = "Checking for the receiver on the local network."
        } else if caster.lastError != nil {
            title = "Unable to connect to TV"
            message = "Check your local network or enter the receiver address."
        } else {
            title = "Searching for TV…"
            message = "Connect devices to the same network or enter the receiver address."
        }
        return ContentUnavailableView {
            Label(title, systemImage: caster.isReachable ? "tv" : "wifi")
        } description: {
            Text(message)
        } actions: {
            if !caster.isReachable {
                Button("Retry") { Task { await caster.retryConnection() } }
                    .disabled(caster.isConnecting)
            }
        }
    }

    @ViewBuilder private var selection: some View {
        VStack(alignment: .leading, spacing: 12) {
            if videos.count == 1 {
                WithOriginalVideoTitle(videos[0]) { Text(verbatim: $0.title) }.font(.headline)
            } else {
                Text("Playlist · \(videos.count) tracks").font(.headline)
            }
            if !finished {
                if let active, videos.count == 1, !active.title.isEmpty {
                    WithOriginalVideoTitle(VideoSummary(id: active.videoID ?? "", title: active.title)) { video in
                        Text("On TV · \(video.title)").font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if videos.count > 1 && active == nil {
                    Text(caster.status?.queue?.isEmpty == false
                         ? "The first item starts on TV. The rest are added to the existing queue."
                         : "The first item starts on TV. The rest are queued in order.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                if uncertain {
                    let video = videos[confirmed]
                    WithOriginalVideoTitle(video) { item in
                        Text("Check whether “\(item.title)” appears in the queue or is playing.").font(.callout)
                    }
                    if caster.isReachable, let status = caster.status {
                        let occurrences = status.queue?.filter { $0.videoID == video.id }.count ?? 0
                        if status.videoID == video.id {
                            Label("This item is currently playing on TV.", systemImage: "play.tv")
                        }
                        if occurrences > 0 {
                            Label("In queue · \(occurrences)", systemImage: "text.badge.checkmark")
                        }
                    }
                    Button("Already received · continue") { run { confirmed += 1; await sendQueue() } }
                    Button("Resend this item") { run { await sendQueue() } }
                } else {
                    if videos.count == 1, let video = videos.first {
                        let seconds = fromPlayer && player.current?.id == video.id ? player.position : 0
                        Button(seconds > 0 ? "Continue on TV at \(clock(seconds))" : "Play on TV",
                               systemImage: "play.tv.fill") { run { await playNow(video, at: seconds) } }
                        .buttonStyle(.borderedProminent)
                    }
                    if videos.count > 1 || active != nil {
                        Button(active == nil ? "Play playlist on TV" : "Add to end of queue",
                               systemImage: "text.badge.plus") { run { await sendQueue() } }
                        .buttonStyle(.bordered)
                    }
                }
            }
            if working { ProgressView() }
            if !feedback.isEmpty { Text(feedback).font(.callout) }
        }
        .disabled(working || caster.isSending || !caster.isReachable || (batchDevice != nil && batchDevice != caster.selectedDevice?.id))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(.quaternary.opacity(0.55), in: RoundedRectangle(cornerRadius: 16))
    }

    @ViewBuilder private func currentPlayback(_ status: RemoteTVStatus) -> some View {
        if status.isActive {
            transport(status)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                Text("Playback stopped").font(.title2.bold())
                Button("Resume queue", systemImage: "play.fill") {
                    Task { await caster.next() }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!caster.isReachable || working || caster.isSending)
            }
        }
    }

    private func transport(_ status: RemoteTVStatus) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let id = status.videoID {
                VideoThumbnailView(video: VideoSummary(id: id, title: status.title, thumbnailURL: YouTubeID.defaultThumbnailURL(videoID: id)))
                    .accessibilityHidden(true)
            }
            Label(status.isBuffering ? "Loading on TV" : status.isPaused ? "Paused on TV" : "Playing on TV", systemImage: "tv.fill")
                .font(.subheadline).foregroundStyle(.secondary)
            WithOriginalVideoTitle(VideoSummary(id: status.videoID ?? "", title: status.title)) { video in
                Text(verbatim: video.title.isEmpty ? String(localized: "YouTube Video") : video.title).font(.title2.bold())
            }
            if status.duration > 0 {
                Slider(value: Binding(get: { seekDraft ?? min(status.duration, max(0, status.position)) }, set: { seekDraft = $0 }),
                       in: 0...status.duration, onEditingChanged: { editing in
                    if !editing, let target = seekDraft { Task { await caster.seek(to: target); seekDraft = nil } }
                }).accessibilityLabel("TV playback position")
                HStack { Text(clock(seekDraft ?? status.position)); Spacer(); Text(clock(status.duration)) }
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            HStack {
                control("Back 15 seconds", "gobackward.15") { await caster.seek(delta: -15) }
                control(status.isPlaying ? "Pause on TV" : "Play on TV", status.isPlaying ? "pause.fill" : "play.fill") { await caster.togglePlayPause() }
                control("Forward 15 seconds", "goforward.15") { await caster.seek(delta: 15) }
                control("Next", "forward.end.fill") { await caster.next() }.disabled(status.queue?.isEmpty != false)
                control("Stop", "stop.fill") { await caster.stop() }
            }.buttonStyle(.bordered)
            HStack {
                control(status.muted ? "Unmute" : "Mute", status.muted ? "speaker.slash.fill" : "speaker.wave.2.fill") { await caster.setMuted(!status.muted) }
                Slider(value: Binding(get: { volumeDraft ?? status.volume }, set: { volumeDraft = $0 }),
                       in: 0...1, onEditingChanged: { editing in
                    if !editing, let target = volumeDraft { Task { await caster.setVolume(target); volumeDraft = nil } }
                }).accessibilityLabel("TV volume")
            }
            if let id = status.videoID {
                Button("Resume on this device", systemImage: "play.rectangle") {
                    let video = VideoSummary(id: id, title: status.title, thumbnailURL: YouTubeID.defaultThumbnailURL(videoID: id), duration: status.duration)
                    if presented { dismiss() }
                    player.play(video)
                    player.seek(to: status.position)
                }.buttonStyle(.bordered)
            }
        }.disabled(!caster.isReachable || working || caster.isSending)
    }

    private func queue(_ status: RemoteTVStatus) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Up Next").font(.title3.bold())
            if let items = status.queue, !items.isEmpty {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("\(index + 1)").foregroundStyle(.secondary).monospacedDigit()
                        WithOriginalVideoTitle(VideoSummary(id: item.videoID, title: item.title)) { video in
                            Text(verbatim: video.title.isEmpty ? video.id : video.title)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("tv.queue.\(index)")
                    Divider()
                }
            } else {
                Text(status.queue == nil ? "Queue unavailable on this receiver." : "No items queued.").foregroundStyle(.secondary)
            }
        }
    }

    private func control(_ title: LocalizedStringKey, _ symbol: String, action: @escaping @MainActor () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Image(systemName: symbol).frame(minWidth: 28, minHeight: 32)
        }.accessibilityLabel(title).help(title)
    }

    private func run(_ action: @escaping @MainActor () async -> Void) {
        guard !working else { return }
        working = true
        Task { await action(); working = false }
    }

    private func playNow(_ video: VideoSummary, at seconds: Double) async {
        let device = caster.selectedDevice?.id
        guard await caster.play(video: video, startSeconds: seconds, maxHeight: settings.maxHeight, sponsorBlock: settings.sponsorBlockEnabled) else {
            feedback = caster.lastError ?? String(localized: "Send interrupted.")
            return
        }
        let session = caster.status?.playbackID
        if fromPlayer {
            for _ in 0..<30 {
                guard caster.selectedDevice?.id == device, caster.status?.playbackID == session,
                      caster.status?.videoID == video.id, caster.status?.error == nil, caster.isReachable else { break }
                if caster.status?.isPlaying == true {
                    if player.current?.id == video.id { player.pause() }
                    finished = true
                    feedback = String(localized: "Playback started on TV.")
                    return
                }
                try? await Task.sleep(for: .milliseconds(500))
            }
            feedback = String(localized: "TV playback was not confirmed.")
        } else {
            finished = true
            feedback = String(localized: "Video sent to TV.")
        }
    }

    private func sendQueue() async {
        let device = batchDevice ?? caster.selectedDevice?.id
        batchDevice = device
        uncertain = false
        while confirmed < videos.count {
            guard caster.selectedDevice?.id == device, caster.isReachable else { break }
            let video = videos[confirmed]
            guard await caster.enqueue(video: video, maxHeight: settings.maxHeight, sponsorBlock: settings.sponsorBlockEnabled) else {
                await caster.refreshStatus()
                uncertain = true
                break
            }
            confirmed += 1
            feedback = String(localized: "\(confirmed) of \(videos.count) received.")
        }
        finished = confirmed == videos.count
        if !finished { feedback = String(localized: "Send interrupted · \(confirmed) of \(videos.count) confirmed.") }
        else if videos.count == 1 { feedback = caster.status?.enqueued == false ? String(localized: "Playback started on TV.") : String(localized: "Added to TV queue.") }
    }

    private func clock(_ seconds: Double) -> String {
        Duration.seconds(seconds.isFinite ? max(0, seconds) : 0).formatted(.time(pattern: .minuteSecond))
    }
}
