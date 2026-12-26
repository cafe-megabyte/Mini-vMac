//
//  AppDelegate.swift
//  Mini vMac Mac
//

import AppKit
import Carbon.HIToolbox
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, MacSessionDelegate {
    private let settings = AppSettings.shared
    let session = MacSession()
    let resources = Resources()
    private let keyboard = KeyboardCapture()
    private let clipboard = Clipboard()
    private let dockIcon = DockIcon()
    private var mainMenu: MainMenu!
    private var windowController: MainWindowController!
    private var settingsWindowController: SettingsWindowController?
    private var activity: (any NSObjectProtocol)?
    private var isMenuBarInUse = false
    private var isPaused = false
    private var isTerminating = false

    private var window: NSWindow? { windowController?.window }

    // MARK: Launch and quit

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        dockIcon.show(settings.model)
        mainMenu = MainMenu()
        NSApp.mainMenu = mainMenu.menu
        keyboard.hostKeyHandler = { [weak self] in self?.updateLock() }
        keyboard.pasteHandler = { [weak self] in self?.updateClipboard(isPasting: true) }
        session.delegate = self

        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(menuTrackingDidChange), name: NSMenu.didBeginTrackingNotification,
                           object: mainMenu.menu)
        center.addObserver(self, selector: #selector(menuTrackingDidChange), name: NSMenu.didEndTrackingNotification,
                           object: mainMenu.menu)
        center.addObserver(self, selector: #selector(settingsDidChange), name: AppSettings.didChangeNotification,
                           object: settings)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(activeSpaceDidChange),
                                                          name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        try? DataFolder.create()
        windowController = MainWindowController()
        windowController.stateHandler = { [weak self] in self?.updateKeyboardCapture() }
        windowController.insertDiskHandler = { [weak self] in $0.forEach { self?.session.insertDisk(at: $0) } }
        windowController.showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        keyboard.capturesSystemShortcuts = settings.capturesSystemShortcuts
        NSApp.activate()

        // The emulated Mac must not start before the window has the size its resolution may depend on
        windowController.restoreFullScreen {
            Task { await self.prepareAndStart() }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if isTerminating {
            return .terminateNow
        }
        if session.needsShutDown {
            let confirmed = confirm(
                String(localized: "The emulated Mac is still running."),
                String(localized: "Shut it down or eject its disks first. Otherwise the disks may be damaged, and unsaved work is lost."),
                button: String(localized: "Quit Anyway"))
            // Mac OS may have been shut down while the alert was open
            if !confirmed, session.needsShutDown {
                return .terminateCancel
            }
        }
        isTerminating = true
        Task {
            await session.stop()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        window?.makeKeyAndOrderFront(nil)
        return false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    /// Asks before an action that may damage the disks of the emulated Mac.
    private func confirm(_ title: String, _ message: String, button: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.addButton(withTitle: button).hasDestructiveAction = true
        return alert.runModal() == .alertSecondButtonReturn
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        if let window, window.isVisible, window.attachedSheet == nil {
            alert.beginSheetModal(for: window)
        } else {
            alert.runModal()
        }
    }

    // MARK: Start

    /// Downloads what is missing for the selected model and starts it. Shows the settings if that is not possible.
    func prepareAndStart() async {
        let model = settings.model
        for kind in resources.configureExistingFiles(for: model) where kind.url != nil {
            guard let window, await download(kind, in: window) else { break }
        }
        if resources.hasROM(for: model) {
            await session.start()
        } else {
            showSettings(nil)
        }
    }

    func download(_ kind: Resources.Kind, in window: NSWindow) async -> Bool {
        let sheet = DownloadSheet(fileName: kind.fileName)
        sheet.begin(in: window)
        defer { sheet.end() }
        let task = Task {
            try await resources.download(kind) { sheet.update(received: $0, expected: $1) }
        }
        sheet.cancelHandler = { task.cancel() }
        do {
            try await task.value
            return true
        } catch is CancellationError {
            return false
        } catch let error as URLError where error.code == .cancelled {
            return false
        } catch {
            sheet.end()
            let alert = NSAlert()
            alert.messageText = String(localized: "“\(kind.fileName)” could not be downloaded.")
            alert.informativeText = error.localizedDescription
            await alert.beginSheetModal(for: window)
            return false
        }
    }

    /// Stops the emulated Mac if necessary and starts it with the current settings.
    @objc func restartEmulator(_ sender: Any?) {
        if session.needsShutDown {
            guard confirm(
                String(localized: "The emulated Mac is still running."),
                String(localized: "Shut it down or eject its disks first. Otherwise the disks may be damaged, and unsaved work is lost."),
                button: String(localized: "Restart Anyway")) else { return }
        }
        Task {
            await session.stop()
            window?.makeKeyAndOrderFront(nil)
            await prepareAndStart()
        }
    }

    // MARK: Session

    func sessionStateDidChange(_ session: MacSession) {
        isPaused = false
        if session.isRunning {
            keyboard.reset()
            dockIcon.model = session.model ?? settings.model
            if activity == nil {
                // Keeps App Nap from slowing down the emulated Mac in the background
                activity = ProcessInfo.processInfo.beginActivity(options: .userInitiatedAllowingIdleSystemSleep,
                                                                 reason: "Emulation")
            }
        } else if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        windowController.screenView.resolution = session.resolution
        if session.isRunning {
            windowController.updateSize()
        }
        updateKeyboardCapture()
        settingsWindowController?.sessionStateDidChange()
    }

    func sessionDidPowerOff(_ session: MacSession) {
        // Not in a block of the main queue: NSApplication waits for applicationShouldTerminate, which needs this queue
        RunLoop.main.perform {
            MainActor.assumeIsolated {
                NSApp.terminate(nil)
            }
        }
    }

    func session(_ session: MacSession, didFailWith title: String, message: String) {
        showAlert(title, message)
    }

    func sessionResolutionForWindow(_ session: MacSession, model: MacModel, bitsPerPixel: Int) -> Resolution {
        windowController.resolutionForWindow(model: model, bitsPerPixel: bitsPerPixel)
    }

    func session(_ session: MacSession, didCopyText text: String) {
        clipboard.write(text)
    }

    func session(_ session: MacSession, textForPasting isPasting: Bool) -> String? {
        clipboard.read(isPasting: isPasting)
    }

    /// Gives the text on the clipboard to the emulated Mac.
    private func updateClipboard(isPasting: Bool) {
        if session.isRunning, let text = clipboard.read(isPasting: isPasting) {
            session.setClipboard(text)
        }
    }

    // MARK: Keyboard and mouse

    /// Called for all key events. Returns true if the event was consumed.
    func forwardKeyboardEvent(_ event: NSEvent) -> Bool {
        if keyboard.isHostShortcut(event), performHostShortcut(event) {
            return true
        }
        return keyboard.handle(event)
    }

    /// Shortcuts that work even while all other keys go to the emulated Mac.
    private func performHostShortcut(_ event: NSEvent) -> Bool {
        let isPressed = event.type == .keyDown && !event.isARepeat
        switch event.charactersIgnoringModifiers?.lowercased() {
        case ",":
            if isPressed {
                showSettings(nil)
            }
            return true
        case "f" where !event.modifierFlags.contains(.function): // the menu has only Fn-F
            if isPressed {
                window?.toggleFullScreen(nil)
            }
            return true
        default:
            return false
        }
    }

    private func updateKeyboardCapture() {
        let captures = session.isRunning && !isPaused && NSApp.isActive && window?.isKeyWindow == true
            && window?.attachedSheet == nil
        keyboard.isActive = captures && !isMenuBarInUse
        mainMenu.showsShortcuts = !captures
        updateLock()
    }

    private func updateLock() {
        windowController?.isLocked = keyboard.isActive && !keyboard.isHostKeyDown
    }

    @objc private func menuTrackingDidChange(_ notification: Notification) {
        isMenuBarInUse = notification.name == NSMenu.didBeginTrackingNotification
        updateKeyboardCapture()
    }

    @objc private func activeSpaceDidChange(_ notification: Notification) {
        updateKeyboardCapture()
        windowController?.updateAccessAfterTransition()
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        updateClipboard(isPasting: false)
        updateKeyboardCapture()
    }

    func applicationDidResignActive(_ notification: Notification) {
        updateKeyboardCapture()
    }

    @objc func toggleMouseCapture(_ sender: Any?) {
        settings.capturesMouse.toggle()
        updateLock()
    }

    @objc func toggleSystemShortcuts(_ sender: Any?) {
        // Without the permission the setting has no effect yet, so choosing the command again asks for it again
        let captures = KeyboardCapture.canCaptureSystemShortcuts
            ? !settings.capturesSystemShortcuts : askForSystemShortcutsPermission()
        settings.capturesSystemShortcuts = captures
        keyboard.capturesSystemShortcuts = captures
    }

    // Since macOS 27.3 the system does not show a prompt of its own. The user has to add the app in System Settings.
    private func askForSystemShortcutsPermission() -> Bool {
        KeyboardCapture.requestSystemShortcutsPermission()

        let name = NSRunningApplication.current.localizedName ?? "Mini vMac"
        let alert = NSAlert()
        alert.messageText = String(localized: "macOS must allow the capture of system shortcuts.")
        alert.informativeText = if #available(macOS 27.3, *) {
            String(localized: """
                Open “Accessibility” in System Settings, choose \(name) and allow it to control all apps. Shortcuts such \
                as Command-Tab then go to the emulated Mac while its window is active.
                """)
        } else {
            String(localized: """
                Turn on \(name) in System Settings under “Accessibility”. Shortcuts such as Command-Tab then go to the \
                emulated Mac while its window is active.
                """)
        }
        alert.addButton(withTitle: String(localized: "Open System Settings"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn else { return false }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        return true
    }

    // MARK: Menu commands

    // The emulated Mac has the same commands. Text fields handle them before they get here.

    @objc func cut(_ sender: Any?) {
        keyboard.pressCommand(kVK_ANSI_X)
    }

    @objc func copy(_ sender: Any?) {
        keyboard.pressCommand(kVK_ANSI_C)
    }

    @objc func paste(_ sender: Any?) {
        updateClipboard(isPasting: true)
        keyboard.pressCommand(kVK_ANSI_V)
    }

    @objc func selectAll(_ sender: Any?) {
        keyboard.pressCommand(kVK_ANSI_A)
    }

    @objc func showAbout(_ sender: Any?) {
        let credits = NSAttributedString(
            string: String(localized: """
                Based on Mini vMac 36.04 by Paul C. Pratt and others, a descendant of vMac by Philip Cummins.
                Free software under the GNU General Public License, version 2.
                """),
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: NSColor.labelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    @objc func showSettings(_ sender: Any?) {
        let controller = settingsWindowController ?? SettingsWindowController(delegate: self)
        settingsWindowController = controller
        controller.showWindow(sender)
        controller.window?.makeKeyAndOrderFront(sender)
    }

    @objc private func settingsDidChange(_ notification: Notification) {
        windowController?.settingsDidChange()
        updateLock()
        if !session.isRunning {
            dockIcon.model = settings.model
        }
    }

    @objc func insertDiskImage(_ sender: Any?) {
        guard let window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.directoryURL = DataFolder.url
        panel.prompt = String(localized: "Insert", comment: "Button that inserts a disk into the emulated Mac")
        panel.beginSheetModal(for: window) { response in
            if response == .OK {
                panel.urls.forEach(self.session.insertDisk)
            }
        }
    }

    @objc func insertExchangeDisk(_ sender: Any?) {
        Task { await session.insertExchangeDisk() }
    }

    func setFullScreen(_ isOn: Bool) {
        if windowController.isFullScreen != isOn {
            window?.makeKeyAndOrderFront(nil)
            window?.toggleFullScreen(nil)
        }
    }

    @objc func showExchangeFolder(_ sender: Any?) {
        let folder = settings.exchangeFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    @objc func showDataFolder(_ sender: Any?) {
        NSWorkspace.shared.open(DataFolder.url)
    }

    @objc func togglePause(_ sender: Any?) {
        isPaused.toggle()
        EmulatorSetPaused(isPaused)
        updateKeyboardCapture()
    }

    @objc func pressInterruptSwitch(_ sender: Any?) {
        EmulatorInterrupt()
    }

    @objc func selectSpeed(_ sender: NSMenuItem) {
        settings[session.model ?? settings.model].speed = sender.tag
    }

    @objc func showActualSize(_ sender: Any?) {
        windowController.showActualSize(sender)
    }

    @objc func showDoubleSize(_ sender: Any?) {
        windowController.showDoubleSize(sender)
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(restartEmulator):
            item.title = session.isRunning ? String(localized: "Restart") : String(localized: "Start")
        case #selector(togglePause):
            item.state = isPaused ? .on : .off
            return session.isRunning
        case #selector(pressInterruptSwitch):
            return session.isRunning && !isPaused
        case #selector(cut), #selector(copy(_:)), #selector(paste), #selector(selectAll):
            return session.isRunning && !isPaused && window?.isKeyWindow == true && window?.attachedSheet == nil
        case #selector(selectSpeed):
            item.state = item.tag == settings[session.model ?? settings.model].speed ? .on : .off
        case #selector(insertDiskImage):
            return session.canInsertDisk
        case #selector(insertExchangeDisk):
            return session.canInsertExchangeDisk
        case #selector(toggleSystemShortcuts):
            // A dash instead of the check mark means that the permission is still missing
            item.state = !settings.capturesSystemShortcuts ? .off
                : KeyboardCapture.canCaptureSystemShortcuts ? .on : .mixed
        case #selector(toggleMouseCapture):
            item.state = settings.capturesMouse ? .on : .off
        case #selector(showActualSize), #selector(showDoubleSize):
            return windowController.canChangeScale
        default:
            break
        }
        return true
    }
}
