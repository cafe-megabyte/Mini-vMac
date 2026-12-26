//
//  MainMenu.swift
//  Mini vMac Mac
//

import AppKit

/// The menu bar.
///
/// Menu items lose their key equivalents while the emulated Mac receives the keyboard, so that the menus never
/// promise a shortcut that goes to Mac OS instead.
final class MainMenu {
    let menu = NSMenu()
    private var shortcuts: [(item: NSMenuItem, key: String)] = []

    var showsShortcuts = true {
        didSet {
            if showsShortcuts != oldValue {
                shortcuts.forEach { $0.item.keyEquivalent = showsShortcuts ? $0.key : "" }
            }
        }
    }

    init() {
        let name = NSRunningApplication.current.localizedName ?? "Mini vMac"

        var menu = addMenu(name)
        addItem(String(localized: "About \(name)"), #selector(AppDelegate.showAbout), to: menu)
        menu.addItem(.separator())
        addItem(String(localized: "Settings…"), #selector(AppDelegate.showSettings), key: ",", to: menu)
        menu.addItem(.separator())
        addItem(String(localized: "Hide \(name)"), #selector(NSApplication.hide), key: "h", to: menu)
        addItem(String(localized: "Hide Others"), #selector(NSApplication.hideOtherApplications), key: "h", to: menu)
            .keyEquivalentModifierMask = [.command, .option]
        addItem(String(localized: "Show All"), #selector(NSApplication.unhideAllApplications), to: menu)
        menu.addItem(.separator())
        addItem(String(localized: "Quit \(name)"), #selector(NSApplication.terminate), key: "q", to: menu)

        menu = addMenu(String(localized: "File", comment: "Menu title"))
        addItem(String(localized: "Insert Disk Image…"), #selector(AppDelegate.insertDiskImage), key: "o", to: menu)
        addItem(String(localized: "Insert Exchange Disk"), #selector(AppDelegate.insertExchangeDisk), to: menu)
        menu.addItem(.separator())
        addItem(String(localized: "Show Exchange Folder in Finder"), #selector(AppDelegate.showExchangeFolder), to: menu)
        addItem(String(localized: "Show Data Folder in Finder"), #selector(AppDelegate.showDataFolder), to: menu)
        menu.addItem(.separator())
        addItem(String(localized: "Close Window"), #selector(NSWindow.performClose), key: "w", to: menu)

        // For the emulated Mac, and for the text fields in the settings and panels
        menu = addMenu(String(localized: "Edit", comment: "Menu title"))
        addItem(String(localized: "Undo"), Selector(("undo:")), key: "z", to: menu)
        addItem(String(localized: "Redo"), Selector(("redo:")), key: "Z", to: menu)
        menu.addItem(.separator())
        addItem(String(localized: "Cut"), #selector(NSText.cut), key: "x", to: menu)
        addItem(String(localized: "Copy"), #selector(NSText.copy(_:)), key: "c", to: menu)
        addItem(String(localized: "Paste"), #selector(NSText.paste), key: "v", to: menu)
        addItem(String(localized: "Select All"), #selector(NSText.selectAll), key: "a", to: menu)

        menu = addMenu(String(localized: "Emulator", comment: "Menu title"))
        addItem(String(localized: "Start"), #selector(AppDelegate.restartEmulator), to: menu)
        addItem(String(localized: "Pause"), #selector(AppDelegate.togglePause), to: menu)
        addItem(String(localized: "Press Interrupt Switch"), #selector(AppDelegate.pressInterruptSwitch), to: menu)
        menu.addItem(.separator())
        let speedMenu = NSMenu()
        for speed in AppSettings.speeds {
            addItem(Self.title(forSpeed: speed), #selector(AppDelegate.selectSpeed), to: speedMenu).tag = speed
        }
        menu.addItem(withTitle: String(localized: "Speed"), action: nil, keyEquivalent: "").submenu = speedMenu
        menu.addItem(.separator())
        addItem(String(localized: "Capture System Shortcuts"), #selector(AppDelegate.toggleSystemShortcuts), to: menu)
        addItem(String(localized: "Capture Mouse in Full Screen"), #selector(AppDelegate.toggleMouseCapture), to: menu)

        menu = addMenu(String(localized: "View", comment: "Menu title"))
        addItem(String(localized: "Actual Size"), #selector(MainWindowController.showActualSize), to: menu)
        addItem(String(localized: "Double Size"), #selector(MainWindowController.showDoubleSize), to: menu)
        menu.addItem(.separator())
        // Works even while the keyboard is captured, see KeyboardCapture.isHostShortcut
        menu.addItem(withTitle: String(localized: "Enter Full Screen"), action: #selector(NSWindow.toggleFullScreen),
                     keyEquivalent: "f").keyEquivalentModifierMask = .function

        menu = addMenu(String(localized: "Window", comment: "Menu title"))
        addItem(String(localized: "Minimize"), #selector(NSWindow.performMiniaturize), key: "m", to: menu)
        addItem(String(localized: "Zoom"), #selector(NSWindow.performZoom), to: menu)
        NSApp.windowsMenu = menu
    }

    private func addMenu(_ title: String) -> NSMenu {
        let submenu = NSMenu(title: title)
        menu.addItem(withTitle: title, action: nil, keyEquivalent: "").submenu = submenu
        return submenu
    }

    @discardableResult
    private func addItem(_ title: String, _ action: Selector, key: String = "", to menu: NSMenu) -> NSMenuItem {
        let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
        if !key.isEmpty {
            shortcuts.append((item, key))
        }
        return item
    }

    static func title(forSpeed speed: Int) -> String {
        switch speed {
        case -1: String(localized: "Unlimited", comment: "Speed of the emulated Mac")
        case 0: String(localized: "Original", comment: "Speed of the emulated Mac")
        default: String(localized: "\(1 << speed)×", comment: "Speed of the emulated Mac as a multiple of the original one")
        }
    }
}
