//
//  Clipboard.swift
//  Mini vMac Mac
//

import AppKit

/// The clipboard of macOS as text.
///
/// macOS asks the user before an app reads the clipboard, unless the user is pasting or has allowed it in System
/// Settings. So the emulated Mac gets the text when it is pasted, and not each time the app becomes active.
final class Clipboard {
    private let pasteboard = NSPasteboard.general
    private var changeCount: Int?
    private var text: String?

    /// The current text, or nil if there is none or it may not be read now.
    func read(isPasting: Bool) -> String? {
        if pasteboard.changeCount != changeCount {
            guard isPasting || pasteboard.accessBehavior == .alwaysAllow else { return nil }
            changeCount = pasteboard.changeCount
            text = pasteboard.string(forType: .string)
        }
        return text
    }

    func write(_ newText: String) {
        pasteboard.clearContents()
        pasteboard.setString(newText, forType: .string)
        changeCount = pasteboard.changeCount
        text = newText
    }
}
