//
//  KeyboardCapture.swift
//  Mini vMac Mac
//

import AppKit
import Carbon.HIToolbox
import IOKit.hidsystem

/// Sends keyboard events to the emulated Mac, including those that macOS or AppKit would otherwise treat as
/// shortcuts.
///
/// The Fn or Globe key does not exist on a classic Mac, so it gives access to the Mac outside of the emulated one.
/// On keyboards without it, Control, Option and Command together do the same.
final class KeyboardCapture {
    private var pressedKeys: Set<UInt16> = [] // virtual key codes
    private var isCapsLocked = false
    private var isFunctionKeyDown = false
    private var eventTap: CFMachPort?
    private var eventTapSource: CFRunLoopSource?

    /// Called when isHostKeyDown changes because of a key event.
    var hostKeyHandler: (() -> Void)?

    /// Called before Command-V goes to the emulated Mac.
    var pasteHandler: (() -> Void)?

    // MARK: State

    /// While active, key events go to the emulated Mac. Deactivating releases all pressed keys.
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            isFunctionKeyDown = isActive && NSEvent.modifierFlags.contains(.function)
            if isActive {
                setCapsLock(NSEvent.modifierFlags.contains(.capsLock))
            } else {
                pressedKeys.forEach { setKey($0, down: false) }
            }
            updateEventTap()
        }
    }

    /// Also capture shortcuts that macOS handles before any app sees them, such as Command-Tab.
    /// Takes effect only while canCaptureSystemShortcuts is true.
    var capturesSystemShortcuts = false {
        didSet { updateEventTap() }
    }

    var isHostKeyDown: Bool {
        isFunctionKeyDown || areHostModifiersDown
    }

    private var areHostModifiersDown: Bool {
        isMacKeyDown(kVK_Command) && isMacKeyDown(kVK_Option) && isMacKeyDown(kVK_Control)
    }

    /// The emulated Mac uses the same key codes, but does not tell the left and right modifiers apart.
    private static func macKey(for keyCode: UInt16) -> UInt8? {
        switch Int(keyCode) {
        case kVK_RightControl: UInt8(kVK_Control)
        case kVK_RightShift: UInt8(kVK_Shift)
        case kVK_RightOption: UInt8(kVK_Option)
        case kVK_RightCommand: UInt8(kVK_Command)
        case kVK_Function, kVK_CapsLock: nil
        default: keyCode < 0x80 ? UInt8(keyCode) : nil
        }
    }

    // A modifier is released with the last of its two keys
    private func isMacKeyDown(_ key: Int) -> Bool {
        pressedKeys.contains { Self.macKey(for: $0) == UInt8(key) }
    }

    private func setKey(_ keyCode: UInt16, down: Bool) {
        guard let key = Self.macKey(for: keyCode), pressedKeys.contains(keyCode) != down else { return }
        let wasDown = isMacKeyDown(Int(key))
        if down {
            pressedKeys.insert(keyCode)
        } else {
            pressedKeys.remove(keyCode)
        }
        if wasDown != isMacKeyDown(Int(key)) {
            EmulatorKey(key, down)
        }
    }

    private func setCapsLock(_ locked: Bool) {
        if locked != isCapsLocked {
            isCapsLocked = locked
            EmulatorKey(UInt8(kVK_CapsLock), locked)
        }
    }

    /// Call it when the emulated Mac starts, because it assumes that no key is pressed.
    func reset() {
        pressedKeys = []
        isCapsLocked = false
        if isActive {
            setCapsLock(NSEvent.modifierFlags.contains(.capsLock))
        }
    }

    /// Presses and releases a key together with Command.
    func pressCommand(_ keyCode: Int) {
        for (key, down) in [(kVK_Command, true), (keyCode, true), (keyCode, false), (kVK_Command, false)] {
            EmulatorKey(UInt8(key), down)
        }
    }

    // MARK: Events

    /// Returns true if the event was consumed.
    func handle(_ event: NSEvent) -> Bool {
        guard isActive else { return false }
        if let eventTap, CGEvent.tapIsEnabled(tap: eventTap) {
            // The event tap has already sent this to the emulated Mac
            return event.keyCode != UInt16(kVK_Function) && !isHostShortcut(event)
        }
        return forward(event)
    }

    private func forward(_ event: NSEvent) -> Bool {
        let wasHostKeyDown = isHostKeyDown
        let isForwarded = send(event)
        if isHostKeyDown != wasHostKeyDown {
            hostKeyHandler?()
        }
        return isForwarded
    }

    private func send(_ event: NSEvent) -> Bool {
        switch event.type {
        case .keyDown:
            if isHostShortcut(event) {
                return false
            }
            // Mac OS generates its own key repeat
            if !event.isARepeat {
                if isMacKeyDown(kVK_Command), event.charactersIgnoringModifiers?.lowercased() == "v" {
                    pasteHandler?()
                }
                setKey(event.keyCode, down: true)
            }
            return true
        case .keyUp:
            guard pressedKeys.contains(event.keyCode) else { return false }
            setKey(event.keyCode, down: false)
            return true
        case .flagsChanged:
            switch Int(event.keyCode) {
            case kVK_Function:
                isFunctionKeyDown = event.modifierFlags.contains(.function)
                return false
            case kVK_CapsLock:
                setCapsLock(event.modifierFlags.contains(.capsLock))
                return true
            default:
                if let flag = Self.deviceFlag(for: event.keyCode) {
                    setKey(event.keyCode, down: event.modifierFlags.rawValue & UInt(flag) != 0)
                }
                return true
            }
        default:
            return false
        }
    }

    /// The flag that tells the left and right modifier keys apart.
    private static func deviceFlag(for keyCode: UInt16) -> Int32? {
        switch Int(keyCode) {
        case kVK_Command: NX_DEVICELCMDKEYMASK
        case kVK_RightCommand: NX_DEVICERCMDKEYMASK
        case kVK_Shift: NX_DEVICELSHIFTKEYMASK
        case kVK_RightShift: NX_DEVICERSHIFTKEYMASK
        case kVK_Option: NX_DEVICELALTKEYMASK
        case kVK_RightOption: NX_DEVICERALTKEYMASK
        case kVK_Control: NX_DEVICELCTLKEYMASK
        case kVK_RightControl: NX_DEVICERCTLKEYMASK
        default: nil
        }
    }

    /// Whether a combination with the host key stays with macOS or this app.
    ///
    /// Keys like Fn-Delete or Fn-Left arrive as Forward Delete or Home and are recognizable by not being printable
    /// characters.
    func isHostShortcut(_ event: NSEvent) -> Bool {
        guard isActive, event.type == .keyDown || event.type == .keyUp else { return false }
        let characters = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if isFunctionKeyDown {
            return characters == "," || characters.unicodeScalars.first.map(CharacterSet.alphanumerics.contains) == true
        }
        // Mac OS may use these modifiers itself, so only the shortcuts of this app are kept back
        return areHostModifiersDown && [",", "f"].contains(characters)
    }

    // MARK: System shortcuts

    private static func checkPermission(prompt: Bool) -> Bool {
        var options: [CFString: Any] = ["AXTrustedCheckOptionPrompt" as CFString: prompt]
        if #available(macOS 27.3, *) {
            // Permission for selected apps only is not enough to receive all key events
            options[kAXTrustedCheckOptionTargetBundleIdentifier] = kAXTrustedCheckTargetAllApplications
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    /// Whether the user has allowed this app to control the whole Mac, which macOS requires for this.
    static var canCaptureSystemShortcuts: Bool {
        checkPermission(prompt: false)
    }

    /// Lists this app under “Recently Requested” in System Settings, so that the user can choose it there.
    static func requestSystemShortcutsPermission() {
        _ = checkPermission(prompt: true)
    }

    private func updateEventTap() {
        guard capturesSystemShortcuts, Self.canCaptureSystemShortcuts else {
            removeEventTap()
            return
        }
        if eventTap == nil, isActive {
            let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged]
            let mask = types.reduce(CGEventMask(0)) { $0 | 1 << $1.rawValue }
            eventTap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                         eventsOfInterest: mask, callback: { _, type, event, info in
                guard let info else { return Unmanaged.passUnretained(event) }
                // The tap belongs to the main run loop
                let isConsumed = MainActor.assumeIsolated {
                    Unmanaged<KeyboardCapture>.fromOpaque(info).takeUnretainedValue().handleTap(event, type: type)
                }
                return isConsumed ? nil : Unmanaged.passUnretained(event)
            }, userInfo: Unmanaged.passUnretained(self).toOpaque())
            if let eventTap {
                eventTapSource = CFMachPortCreateRunLoopSource(nil, eventTap, 0)
                CFRunLoopAddSource(CFRunLoopGetMain(), eventTapSource, .commonModes)
            }
        }
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: isActive)
        }
    }

    private func removeEventTap() {
        if let eventTap {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), eventTapSource, .commonModes)
            CFMachPortInvalidate(eventTap)
        }
        eventTap = nil
        eventTapSource = nil
    }

    private func handleTap(_ event: CGEvent, type: CGEventType) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if isActive, let eventTap {
                CGEvent.tapEnable(tap: eventTap, enable: true)
            }
            return false
        }
        guard isActive, let keyEvent = NSEvent(cgEvent: event) else { return false }
        // Modifiers are passed on so that macOS keeps track of their state
        return forward(keyEvent) && type != .flagsChanged
    }
}
