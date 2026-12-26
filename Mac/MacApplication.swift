//
//  MacApplication.swift
//  Mini vMac Mac
//

import AppKit

/// Passes key events to the emulated Mac before the menus see them.
@objc(MacApplication)
final class MacApplication: NSApplication {
    override func sendEvent(_ event: NSEvent) {
        switch event.type {
        case .keyDown, .keyUp, .flagsChanged:
            if let delegate = delegate as? AppDelegate, delegate.forwardKeyboardEvent(event) {
                return
            }
        default:
            break
        }
        super.sendEvent(event)
    }
}
