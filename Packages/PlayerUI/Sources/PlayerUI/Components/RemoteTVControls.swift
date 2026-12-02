import Core
import DesignSystem
import SwiftUI

struct RemoteTVCastButton: View {
    let isActive: Bool
    var isLoading: Bool = false
    let isReachable: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: isActive ? "tv.fill" : "tv")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isActive ? Color.accentColor : (isReachable ? .white : .white.opacity(0.82)))
                }
            }
            .frame(width: 36, height: 36)
            .clipShape(Circle())
            .titubeGlass(cornerRadius: 999, darkOverlay: true)
        }
        .buttonStyle(.plain)
        .frame(minWidth: 44, minHeight: 44)
        .contentShape(Rectangle())
        .help("Stream to TV")
        .accessibilityLabel("Stream to TV")
        .accessibilityIdentifier("player.remoteTV")
    }
}
