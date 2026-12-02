#if os(iOS)
import AVFoundation
import UIKit
import SwiftUI
import Core
import Testing
@testable import PlayerUI

@MainActor @Test func renderersAndPlaybackSurviveTwentyRoundTrips() {
    let player = MockPlayerController()
    let layer = AVPlayerLayer()
    let web = UIView()
    let catalog = MockCatalog()
    let video = VideoSummary(id: "M7lc1UVf-VE", title: "Sample", duration: 240)
    let container = PlayerContainer()
    container.loadViewIfNeeded()
    container.view.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
    func refresh() {
        let input = OverlayBridge(player: player, video: player.current, presentation: player.presentation,
                                  usingFallback: player.usingFallback, playerLayer: layer, webView: web,
                                  catalog: catalog, miniBottomInset: 83, isLoading: false, playbackError: nil,
                                  channel: ChannelSummary(id: ""),
                                  onPictureInPictureChange: { _ in }, reduceMotion: true)
        container.apply(input)
        container.view.layoutIfNeeded()
    }
    player.play(video)
    player.seek(to: 32)
    let surface = container.surface
    for turn in 0..<20 {
        player.usingFallback = turn.isMultiple(of: 2)
        player.presentation = .minimized
        refresh()
        #expect(container.view.hitTest(CGPoint(x: 240, y: 690), with: nil) != nil)
        #expect(container.view.hitTest(CGPoint(x: 40, y: 690), with: nil) == nil)
        #expect(container.view.hitTest(CGPoint(x: 240, y: 580), with: nil) == nil)
        #expect(container.view.hitTest(CGPoint(x: 240, y: 780), with: nil) == nil)
        #expect(surface.bounds.size == CGSize(width: 218, height: 123))
        player.presentation = .expanded
        refresh()
        #expect(surface === container.surface && layer.superlayer === surface.layer && web.superview === surface)
        #expect(layer.frame == surface.bounds && web.frame == surface.bounds)
        #expect(surface.bounds.width == 390)
        #expect(web.isHidden != player.usingFallback)
        #expect(player.isPlaying && player.position == 32)
    }
    player.close()
    refresh()
    #expect(container.view.hitTest(CGPoint(x: 20, y: 700), with: nil) == nil)
    container.tearDown()
    #expect(layer.superlayer == nil && web.superview == nil)
}
@MainActor @Test func avPlayerKeepsDisplayingVideoDuringTwentyAnimatedRoundTrips() async throws {
    let url = try #require(Bundle.module.url(forResource: "teal", withExtension: "mp4"))
    let avPlayer = AVPlayer(url: url)
    let layer = AVPlayerLayer(player: avPlayer)
    let player = MockPlayerController()
    let video = VideoSummary(id: "local-test", duration: 24)
    let catalog = MockCatalog(videos: [video], channels: [])
    player.play(video)
    let container = PlayerContainer()
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = container
    window.isHidden = false
    defer {
        avPlayer.pause()
        window.isHidden = true
        container.tearDown()
    }

    func present(_ presentation: PlayerPresentation) {
        player.presentation = presentation
        container.apply(OverlayBridge(player: player, video: video, presentation: presentation,
                                      usingFallback: false, playerLayer: layer, webView: nil,
                                      catalog: catalog, miniBottomInset: 83, isLoading: false, playbackError: nil,
                                      channel: ChannelSummary(id: ""),
                                      onPictureInPictureChange: { _ in }, reduceMotion: false))
        container.view.layoutIfNeeded()
    }
    present(.expanded)
    avPlayer.play()
    for _ in 0..<100 {
        if layer.isReadyForDisplay && avPlayer.currentTime().seconds > 0 { break }
        try await Task.sleep(for: .milliseconds(50))
    }
    try #require(layer.isReadyForDisplay)
    for _ in 0..<20 {
        for mode in [PlayerPresentation.minimized, .expanded] {
            let before = avPlayer.currentTime()
            present(mode)
            try await Task.sleep(for: .milliseconds(175))
            try #require(layer.isReadyForDisplay && avPlayer.rate > 0)
            try await Task.sleep(for: .milliseconds(200))
            try #require(layer.isReadyForDisplay && avPlayer.currentTime() > before)
            try #require(container.surface.videoLayer === layer)
        }
    }
}

private struct TouchTarget: UIViewRepresentable {
    let target: UIView
    func makeUIView(context: Context) -> UIView { target }
    func updateUIView(_ view: UIView, context: Context) {}
}

@MainActor @Test func swiftUIOverlayLetsTouchesReachTheUnderlyingScreen() async throws {
    let player = MockPlayerController()
    let target = UIView()
    let content = ZStack {
        TouchTarget(target: target).ignoresSafeArea()
        PlayerOverlay(player: player, catalog: MockCatalog(), miniBottomInset: 83,
                      onPictureInPictureChange: { _ in })
    }
    let host = UIHostingController(rootView: content)
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }
    func reachesBackground(x: CGFloat = 240, y: CGFloat) -> Bool {
        let hit = host.view.hitTest(CGPoint(x: x, y: y), with: nil)
        return hit?.isDescendant(of: target) == true
    }
    func update() async throws {
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(450))
        host.view.layoutIfNeeded()
    }
    try await update()
    #expect(reachesBackground(y: 570))
    player.play(VideoSummary(id: "example"))
    try await update()
    #expect(!reachesBackground(y: 570))
    player.presentation = .minimized
    try await update()
    let miniSize = PlayerLayout.miniSize(for: host.view.bounds.width)
    let miniTop = host.view.bounds.height - 83 - PlayerLayout.miniFloatingGap - miniSize.height
    #expect(reachesBackground(y: miniTop - 12))
    #expect(!reachesBackground(x: 240, y: miniTop + 24))
    #expect(reachesBackground(x: 40, y: miniTop + 24))
    #expect(reachesBackground(y: miniTop + miniSize.height + 16))
    player.close()
    try await update()
    #expect(reachesBackground(y: miniTop + 24))
}
#endif
