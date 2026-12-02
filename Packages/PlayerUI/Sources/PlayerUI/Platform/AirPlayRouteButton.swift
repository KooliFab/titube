import AVKit
import SwiftUI
#if os(iOS)
import UIKit

struct AirPlayRouteButton: UIViewRepresentable {
    var tint: Color = .white

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = UIColor(tint)
        picker.activeTintColor = UIColor(Color.accentColor)
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = UIColor(tint)
    }
}
#elseif os(macOS)
import AppKit

struct AirPlayRouteButton: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 36, height: 36))
        let picker = AVRoutePickerView()
        picker.translatesAutoresizingMaskIntoConstraints = false
        picker.isRoutePickerButtonBordered = false
        picker.setRoutePickerButtonColor(.white, for: .normal)
        picker.setRoutePickerButtonColor(NSColor(Color.accentColor), for: .active)
        container.addSubview(picker)
        NSLayoutConstraint.activate([
            picker.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            picker.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            picker.widthAnchor.constraint(equalToConstant: 24),
            picker.heightAnchor.constraint(equalToConstant: 24)
        ])
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {}
}
#endif
