import Foundation
import SwiftUI
#if os(iOS)
import UIKit
public typealias PlatformImage = UIImage
#elseif os(macOS)
import AppKit
public typealias PlatformImage = NSImage
#endif

@MainActor
public final class ArtworkCache {
    public static let shared = ArtworkCache()

    private let memory = NSCache<NSURL, PlatformImage>()
    private let urlCache: URLCache
    private let session: URLSession
    private var inFlight: [URL: Task<PlatformImage?, Never>] = [:]

    private init() {
        memory.countLimit = 240
        memory.totalCostLimit = 64 * 1024 * 1024
        urlCache = URLCache(
            memoryCapacity: 16 * 1024 * 1024,
            diskCapacity: 150 * 1024 * 1024,
            diskPath: "TiTubeArtworkCache"
        )
        let config = URLSessionConfiguration.default
        config.urlCache = urlCache
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config)
    }

    public func cachedImage(for url: URL) -> PlatformImage? {
        memory.object(forKey: url as NSURL)
    }

    public func image(for url: URL) async -> PlatformImage? {
        if let hit = memory.object(forKey: url as NSURL) {
            return hit
        }
        if let existing = inFlight[url] {
            return await existing.value
        }
        let session = self.session
        let task = Task<PlatformImage?, Never> {
            do {
                let (data, response) = try await session.data(from: url)
                if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                    return nil
                }
                return await Task.detached(priority: .utility) {
                    Self.decode(data)
                }.value
            } catch {
                return nil
            }
        }
        inFlight[url] = task
        let decoded = await task.value
        inFlight.removeValue(forKey: url)
        if let decoded {
            memory.setObject(decoded, forKey: url as NSURL, cost: Self.estimatedCost(decoded))
        }
        return decoded
    }

    public func diskUsageBytes() -> Int64 {
        Int64(urlCache.currentDiskUsage)
    }

    public func clearAll() {
        memory.removeAllObjects()
        urlCache.removeAllCachedResponses()
        URLCache.shared.removeAllCachedResponses()
    }

    private nonisolated static func decode(_ data: Data) -> PlatformImage? {
        #if os(iOS)
        return UIImage(data: data)?.preparingForDisplay() ?? UIImage(data: data)
        #elseif os(macOS)
        return NSImage(data: data)
        #endif
    }

    private static func estimatedCost(_ image: PlatformImage) -> Int {
        #if os(iOS)
        let scale = image.scale
        return Int(image.size.width * scale * image.size.height * scale * 4)
        #elseif os(macOS)
        return Int(image.size.width * image.size.height * 4)
        #endif
    }
}

public struct CachedArtwork: View {
    private let url: URL?
    private let symbol: String
    @State private var loaded: PlatformImage?
    @State private var loadedURL: URL?
    @State private var appearedFromNetwork = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pureBlackDarkMode) private var pureBlack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(url: URL?, symbol: String = "play.rectangle") {
        self.url = url
        self.symbol = symbol
        if let url, let cached = ArtworkCache.shared.cachedImage(for: url) {
            _loaded = State(initialValue: cached)
            _loadedURL = State(initialValue: url)
        }
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack {
                TiTubeColors.secondarySurface(colorScheme: colorScheme, pureBlack: pureBlack)
                if let image = displayedImage {
                    swiftUIImage(image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                        .transition(appearedFromNetwork && !reduceMotion ? .opacity.animation(.easeOut(duration: 0.2)) : .identity)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: min(26, max(15, geometry.size.height * 0.28)), weight: .medium))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url else {
                loaded = nil
                loadedURL = nil
                return
            }
            if let hit = ArtworkCache.shared.cachedImage(for: url) {
                appearedFromNetwork = false
                loaded = hit
                loadedURL = url
                return
            }
            loaded = nil
            loadedURL = nil
            let fetched = await ArtworkCache.shared.image(for: url)
            guard !Task.isCancelled else { return }
            appearedFromNetwork = true
            if reduceMotion {
                loaded = fetched
                loadedURL = url
            } else {
                withAnimation(.easeOut(duration: 0.22)) {
                    loaded = fetched
                    loadedURL = url
                }
            }
        }
    }

    private var displayedImage: PlatformImage? {
        guard let url else { return nil }
        if loadedURL == url, let loaded { return loaded }
        return ArtworkCache.shared.cachedImage(for: url)
    }

    private func swiftUIImage(_ image: PlatformImage) -> Image {
        #if os(iOS)
        Image(uiImage: image)
        #elseif os(macOS)
        Image(nsImage: image)
        #endif
    }
}

public struct ChannelAvatarView: View {
    private let url: URL?
    private let name: String
    private let size: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    public init(url: URL?, name: String, size: CGFloat = 38) {
        self.url = url
        self.name = name
        self.size = size
    }

    private var initial: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.first.map { String($0).uppercased() } ?? "?"
    }

    private var monogramTint: Color {
        let palette: [Color] = [.teal, .blue, .indigo, .mint, .cyan, .orange, .pink]
        let hash = abs(name.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) })
        return palette[hash % palette.count]
    }

    public var body: some View {
        ZStack {
            if url != nil {
                CachedArtwork(url: url, symbol: "person.crop.circle")
            } else {
                Circle()
                    .fill(monogramTint.opacity(colorScheme == .dark ? 0.26 : 0.16))
                    .overlay {
                        Text(verbatim: initial)
                            .font(.system(size: size * 0.42, weight: .semibold, design: .rounded))
                            .foregroundStyle(monogramTint)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle().strokeBorder(TiTubeColors.hairline(colorScheme: colorScheme), lineWidth: 0.75)
        )
        .accessibilityHidden(true)
    }
}
