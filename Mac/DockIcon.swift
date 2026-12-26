//
//  DockIcon.swift
//  Mini vMac Mac
//

import AppKit

/// Shows the emulated model in the Dock while the app is running: the plain pictures, without the rounded rectangle that
/// macOS puts around the icon of the app itself.
final class DockIcon {
    private var observation: NSKeyValueObservation?

    var model = MacModel.plus {
        didSet {
            if model != oldValue {
                update()
            }
        }
    }

    /// Shows the icon from now on, and follows the change between light and dark.
    func show(_ model: MacModel) {
        self.model = model
        observation = NSApp.observe(\.effectiveAppearance, options: .initial) { [weak self] _, _ in
            MainActor.assumeIsolated {
                self?.update()
            }
        }
    }

    private func update() {
        let name = model == .macII ? "Dock II" : "Dock Plus"
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSApp.applicationIconImage = NSImage(named: isDark ? name + " Dark" : name)
    }
}
