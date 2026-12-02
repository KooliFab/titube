import Core
import DesignSystem
import SwiftUI

private struct SettingsRowLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color
    let showIcons: Bool

    var body: some View {
        if showIcons {
            HStack(spacing: 12) {
                SettingsRowIcon(symbol: symbol, color: color)
                Text(title)
            }
        } else {
            Text(title)
        }
    }
}

struct AppearanceSettingsRows: View {
    @Bindable var settings: PlaybackSettings
    let showIcons: Bool

    var body: some View {
        Picker(selection: $settings.appearanceMode) {
            ForEach(AppearanceMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        } label: {
            SettingsRowLabel(title: "Theme", symbol: "circle.lefthalf.filled", color: .indigo, showIcons: showIcons)
        }
        .accessibilityIdentifier("settings.appearance")

        if settings.appearanceMode != .light {
            Toggle(isOn: $settings.pureBlackDarkMode) {
                SettingsRowLabel(
                    title: showIcons ? "Pure black (OLED)" : "Pure black",
                    symbol: "moon.stars.fill",
                    color: .gray,
                    showIcons: showIcons
                )
            }
        }
    }
}

struct PlaybackSettingsRows: View {
    @Bindable var settings: PlaybackSettings
    let availableMaxHeights: [Int]
    let showIcons: Bool

    var body: some View {
        Picker(selection: $settings.maxHeight) {
            ForEach(availableMaxHeights, id: \.self) { value in
                Text(SettingsViewModel.resolutionLabel(value)).tag(value)
            }
        } label: {
            SettingsRowLabel(title: "Maximum quality", symbol: "sparkles.tv.fill", color: .cyan, showIcons: showIcons)
        }

        Picker(selection: $settings.defaultSpeed) {
            ForEach(PlaybackSpeed.allCases, id: \.self) { speed in
                Text(speed.label).tag(speed)
            }
        } label: {
            SettingsRowLabel(title: "Default speed", symbol: "speedometer", color: .orange, showIcons: showIcons)
        }

        Picker(selection: $settings.seekInterval) {
            ForEach(SeekInterval.allCases) { interval in
                Text(interval.title).tag(interval)
            }
        } label: {
            SettingsRowLabel(title: "Seek interval", symbol: "gobackward.10", color: .teal, showIcons: showIcons)
        }

        Toggle(isOn: $settings.subtitlesEnabled) {
            SettingsRowLabel(title: "Automatic captions", symbol: "captions.bubble.fill", color: .purple, showIcons: showIcons)
        }

        Toggle(isOn: $settings.autoPiP) {
            SettingsRowLabel(title: "Auto Picture in Picture", symbol: "pip.enter", color: .mint, showIcons: showIcons)
        }
    }
}

struct SponsorBlockCategoryToggles: View {
    let settings: PlaybackSettings

    var body: some View {
        ForEach(SponsorBlockCategory.allCases) { category in
            Toggle(category.title, isOn: Binding(
                get: { settings.isSponsorCategoryEnabled(category) },
                set: { settings.setSponsorCategory(category, enabled: $0) }
            ))
        }
    }
}

struct AboutTiTubeRows: View {
    let storageLabel: String

    var body: some View {
        LabeledContent("Version", value: SettingsViewModel.appVersion)
        LabeledContent("Storage", value: storageLabel)
        LabeledContent("Tracking & Telemetry", value: String(localized: "None"))
    }
}
