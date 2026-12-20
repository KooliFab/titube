import Foundation
import Observation

public enum YouTubeID {
    public static func isValidVideo(_ value: String) -> Bool {
        value.utf8.count == 11 && value.utf8.allSatisfy(isTokenByte)
    }

    public static func isValidChannel(_ value: String) -> Bool {
        value.utf8.count == 24 && value.hasPrefix("UC") && value.utf8.allSatisfy(isTokenByte)
    }

    public static func defaultThumbnailURL(videoID: String) -> URL? {
        guard isValidVideo(videoID) else { return nil }
        return URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg")
    }

    private static func isTokenByte(_ byte: UInt8) -> Bool {
        (65...90).contains(byte) || (97...122).contains(byte)
            || (48...57).contains(byte) || byte == 45 || byte == 95
    }
}

public enum AppearanceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: String(localized: "System")
        case .light: String(localized: "Light")
        case .dark: String(localized: "Dark")
        }
    }
}

public enum HomeLayoutStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    case cards
    case compact

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .cards: String(localized: "Large cards")
        case .compact: String(localized: "Compact list")
        }
    }
}

public enum SeekInterval: Int, CaseIterable, Identifiable, Codable, Sendable {
    case five = 5
    case ten = 10
    case fifteen = 15
    case thirty = 30

    public var id: Int { rawValue }

    public var seconds: TimeInterval { TimeInterval(rawValue) }

    public var title: String { String(localized: "\(rawValue)s") }

    public var backwardSymbol: String {
        switch self {
        case .five: "gobackward.5"
        case .ten: "gobackward.10"
        case .fifteen: "gobackward.15"
        case .thirty: "gobackward.30"
        }
    }

    public var forwardSymbol: String {
        switch self {
        case .five: "goforward.5"
        case .ten: "goforward.10"
        case .fifteen: "goforward.15"
        case .thirty: "goforward.30"
        }
    }
}

public enum SponsorBlockCategory: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case sponsor
    case selfpromo
    case intro
    case outro
    case musicOfftopic = "music_offtopic"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sponsor: String(localized: "Sponsors")
        case .selfpromo: String(localized: "Self-promotion")
        case .intro: String(localized: "Intros")
        case .outro: String(localized: "Outros")
        case .musicOfftopic: String(localized: "Non-music sections")
        }
    }

    public var skippedMessage: String {
        switch self {
        case .sponsor: String(localized: "Sponsor skipped")
        case .selfpromo: String(localized: "Self-promotion skipped")
        case .intro: String(localized: "Intro skipped")
        case .outro: String(localized: "Outro skipped")
        case .musicOfftopic: String(localized: "Non-music section skipped")
        }
    }

    public static let videoDefaults: [SponsorBlockCategory] = [.sponsor, .selfpromo, .intro, .outro]
}

public struct SponsorBlockSegment: Equatable, Sendable {
    public let category: SponsorBlockCategory
    public let range: Range<TimeInterval>

    public init(category: SponsorBlockCategory, range: Range<TimeInterval>) {
        self.category = category
        self.range = range
    }
}

public struct SponsorSkipEvent: Equatable, Identifiable, Sendable {
    public let id: UUID
    public let category: SponsorBlockCategory
    public let from: TimeInterval
    public let to: TimeInterval

    public init(id: UUID = UUID(), category: SponsorBlockCategory, from: TimeInterval, to: TimeInterval) {
        self.id = id
        self.category = category
        self.from = from
        self.to = to
    }
}

public enum PlaybackDurationFormat {
    public static func compact(_ seconds: TimeInterval?) -> String? {
        guard let seconds, seconds.isFinite, seconds >= 0, seconds < Double(Int.max) else { return nil }
        let value = Int(seconds)
        if value >= 3600 {
            return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
        }
        return String(format: "%d:%02d", value / 60, value % 60)
    }

    public static func clock(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0, seconds < Double(Int.max) else { return "00:00" }
        let value = Int(seconds)
        if value >= 3600 {
            return String(format: "%d:%02d:%02d", value / 3600, value / 60 % 60, value % 60)
        }
        return String(format: "%02d:%02d", value / 60, value % 60)
    }

    public static func remaining(position: TimeInterval, duration: TimeInterval) -> String {
        guard position.isFinite, duration.isFinite, duration > 0 else { return "-00:00" }
        let left = max(0, duration - max(0, position))
        return "-" + clock(left)
    }

    public static func parseTimestamp(_ text: String) -> TimeInterval? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 || parts.count == 3 else { return nil }
        if parts.count == 2 {
            guard parts[0] >= 0, (0..<60).contains(parts[1]) else { return nil }
            return TimeInterval(parts[0] * 60 + parts[1])
        }
        guard parts[0] >= 0, (0..<60).contains(parts[1]), (0..<60).contains(parts[2]) else { return nil }
        return TimeInterval(parts[0] * 3600 + parts[1] * 60 + parts[2])
    }
}

@MainActor
@Observable
public final class PlaybackSettings {
    @ObservationIgnored private let defaults: UserDefaults?

    public var maxHeight: Int {
        didSet { defaults?.set(maxHeight, forKey: "playback.maxHeight") }
    }

    public var allowRemote: Bool {
        didSet { defaults?.set(allowRemote, forKey: "playback.allowRemote") }
    }

    public var forceWeb: Bool {
        didSet { defaults?.set(forceWeb, forKey: "playback.forceWeb") }
    }

    public var sponsorBlockEnabled: Bool {
        didSet { defaults?.set(sponsorBlockEnabled, forKey: "playback.sponsorBlockEnabled") }
    }

    public var sponsorBlockCategories: Set<SponsorBlockCategory> {
        didSet {
            defaults?.set(sponsorBlockCategories.map(\.rawValue).sorted(), forKey: "playback.sponsorBlockCategories")
        }
    }

    public var showSponsorSkipToast: Bool {
        didSet { defaults?.set(showSponsorSkipToast, forKey: "playback.showSponsorSkipToast") }
    }

    public var subtitlesEnabled: Bool {
        didSet { defaults?.set(subtitlesEnabled, forKey: "playback.subtitlesEnabled") }
    }

    public var appearanceMode: AppearanceMode {
        didSet { defaults?.set(appearanceMode.rawValue, forKey: "ui.appearanceMode") }
    }

    public var pureBlackDarkMode: Bool {
        didSet { defaults?.set(pureBlackDarkMode, forKey: "ui.pureBlackDarkMode") }
    }

    public var homeLayout: HomeLayoutStyle {
        didSet { defaults?.set(homeLayout.rawValue, forKey: "ui.homeLayout") }
    }

    public var defaultSpeed: PlaybackSpeed {
        didSet { defaults?.set(defaultSpeed.rawValue, forKey: "playback.defaultSpeed") }
    }

    public var seekInterval: SeekInterval {
        didSet { defaults?.set(seekInterval.rawValue, forKey: "playback.seekInterval") }
    }

    public var autoPiP: Bool {
        didSet { defaults?.set(autoPiP, forKey: "playback.autoPiP") }
    }

    public var defaultOfflineQuality: OfflineQuality {
        didSet { defaults?.set(defaultOfflineQuality.rawValue, forKey: "offline.defaultQuality") }
    }

    public var recentSearches: [String] {
        didSet { defaults?.set(recentSearches, forKey: "search.recentQueries") }
    }

    public var recentMusicSearches: [String] {
        didSet { defaults?.set(recentMusicSearches, forKey: "music.recentQueries") }
    }

    public var musicSponsorBlockEnabled: Bool {
        didSet { defaults?.set(musicSponsorBlockEnabled, forKey: "music.sponsorBlockEnabled") }
    }

    public var syncYouTubeWatchHistory: Bool {
        didSet { defaults?.set(syncYouTubeWatchHistory, forKey: "youtube.syncWatchHistory") }
    }

    /// Saves the audio of every liked song for offline listening, only over Wi-Fi.
    public var downloadLikedMusicOnWiFi: Bool {
        didSet { defaults?.set(downloadLikedMusicOnWiFi, forKey: "music.downloadLikedOnWiFi") }
    }

    public init(defaults: UserDefaults? = nil) {
        self.defaults = defaults
        maxHeight = defaults?.object(forKey: "playback.maxHeight") as? Int ?? 720
        allowRemote = defaults?.bool(forKey: "playback.allowRemote") ?? false
        forceWeb = defaults?.bool(forKey: "playback.forceWeb") ?? false
        sponsorBlockEnabled = defaults?.object(forKey: "playback.sponsorBlockEnabled") as? Bool ?? true
        if let savedCategories = defaults?.stringArray(forKey: "playback.sponsorBlockCategories") {
            let parsed = Set(savedCategories.compactMap(SponsorBlockCategory.init(rawValue:)))
            sponsorBlockCategories = parsed.isEmpty ? Set(SponsorBlockCategory.allCases) : parsed
        } else {
            sponsorBlockCategories = Set(SponsorBlockCategory.allCases)
        }
        showSponsorSkipToast = defaults?.object(forKey: "playback.showSponsorSkipToast") as? Bool ?? true
        subtitlesEnabled = defaults?.object(forKey: "playback.subtitlesEnabled") as? Bool ?? true
        appearanceMode = defaults?.string(forKey: "ui.appearanceMode")
            .flatMap(AppearanceMode.init(rawValue:)) ?? .system
        pureBlackDarkMode = defaults?.bool(forKey: "ui.pureBlackDarkMode") ?? false
        homeLayout = defaults?.string(forKey: "ui.homeLayout")
            .flatMap(HomeLayoutStyle.init(rawValue:)) ?? .cards
        defaultSpeed = (defaults?.object(forKey: "playback.defaultSpeed") as? Double)
            .flatMap(PlaybackSpeed.init(rawValue:)) ?? .normal
        seekInterval = (defaults?.object(forKey: "playback.seekInterval") as? Int)
            .flatMap(SeekInterval.init(rawValue:)) ?? .ten
        autoPiP = defaults?.object(forKey: "playback.autoPiP") as? Bool ?? true
        defaultOfflineQuality = defaults?.string(forKey: "offline.defaultQuality")
            .flatMap(OfflineQuality.init(rawValue:)) ?? .standard
        recentSearches = defaults?.stringArray(forKey: "search.recentQueries") ?? []
        recentMusicSearches = defaults?.stringArray(forKey: "music.recentQueries") ?? []
        musicSponsorBlockEnabled = defaults?.object(forKey: "music.sponsorBlockEnabled") as? Bool ?? true
        syncYouTubeWatchHistory = defaults?.object(forKey: "youtube.syncWatchHistory") as? Bool ?? true
        downloadLikedMusicOnWiFi = defaults?.bool(forKey: "music.downloadLikedOnWiFi") ?? false
    }

    public func isSponsorCategoryEnabled(_ category: SponsorBlockCategory) -> Bool {
        sponsorBlockCategories.contains(category)
    }

    public func setSponsorCategory(_ category: SponsorBlockCategory, enabled: Bool) {
        if enabled {
            sponsorBlockCategories.insert(category)
        } else {
            sponsorBlockCategories.remove(category)
        }
    }

    public func recordSearch(_ rawQuery: String) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return }
        var updated = recentSearches.filter { $0.caseInsensitiveCompare(query) != .orderedSame }
        updated.insert(query, at: 0)
        if updated.count > 25 { updated = Array(updated.prefix(25)) }
        recentSearches = updated
    }

    public func removeSearch(_ query: String) {
        recentSearches.removeAll { $0 == query }
    }

    public func clearRecentSearches() {
        recentSearches = []
    }

    public func recordMusicSearch(_ rawQuery: String) {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { return }
        var updated = recentMusicSearches.filter { $0.caseInsensitiveCompare(query) != .orderedSame }
        updated.insert(query, at: 0)
        if updated.count > 20 { updated = Array(updated.prefix(20)) }
        recentMusicSearches = updated
    }

    public func removeMusicSearch(_ query: String) {
        recentMusicSearches.removeAll { $0 == query }
    }

    public func clearRecentMusicSearches() {
        recentMusicSearches = []
    }
}
