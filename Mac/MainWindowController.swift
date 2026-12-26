//
//  MainWindowController.swift
//  Mini vMac Mac
//

import AppKit
import UniformTypeIdentifiers

/// The window with the emulated screen, its size and the full screen mode.
///
/// With a fixed resolution, the window keeps the proportions of the emulated screen and enlarges it. Otherwise the
/// emulated screen gets the size that the window has when the emulated Mac starts.
final class MainWindowController: NSWindowController, NSWindowDelegate {
    let screenView = ScreenView(frame: NSRect(x: 0, y: 0, width: 1024, height: 684))
    private let settings: AppSettings
    private let defaults = UserDefaults.standard
    private static let fittedResolutionKey = "windowResolution"

    /// Called when anything changes that the capture of keyboard and mouse depends on.
    var stateHandler: (() -> Void)?
    var insertDiskHandler: (([URL]) -> Void)?
    private var fullScreenRestorationHandler: (() -> Void)?

    /// Not during the transitions to and from full screen, unlike the style mask of the window.
    private(set) var isInFullScreen = false
    private var frameBeforeFullScreen = NSRect.zero

    /// The resolution the window was last fitted to; nil if the resolution follows the window instead.
    private var fittedResolution: Resolution? {
        didSet {
            defaults.set(fittedResolution.map { [$0.width, $0.height] }, forKey: Self.fittedResolutionKey)
        }
    }

    init(settings: AppSettings = .shared) {
        self.settings = settings
        let window = NSWindow(contentRect: screenView.frame,
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        super.init(window: window)
        window.isReleasedWhenClosed = false
        window.title = NSRunningApplication.current.localizedName ?? "Mini vMac"
        window.backgroundColor = .black
        window.collectionBehavior = .fullScreenPrimary
        let dropView = DropView(frame: screenView.frame)
        dropView.dropHandler = { [weak self] in self?.insertDiskHandler?($0) }
        screenView.autoresizingMask = [.width, .height]
        dropView.addSubview(screenView)
        window.contentView = dropView
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Screen") // also restores the saved frame

        if let size = defaults.array(forKey: Self.fittedResolutionKey) as? [Int], size.count == 2, size[0] > 0, size[1] > 0 {
            fittedResolution = Resolution(width: size[0], height: size[1])
        }
        restoreSizeLimits()
        screenView.scaling = settings.scaling
        window.makeFirstResponder(screenView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: Size

    private var followsWindow: Bool { settings.machine.resolution == nil }

    var isFullScreen: Bool { window?.styleMask.contains(.fullScreen) == true }

    /// The resolution for an emulated screen that fills the window.
    func resolutionForWindow(model: MacModel, bitsPerPixel: Int) -> Resolution {
        let pointsPerPixel = screenView.pointsPerPixel
        return model.resolution(fitting: Int(screenView.bounds.width / pointsPerPixel),
                                Int(screenView.bounds.height / pointsPerPixel), bitsPerPixel: bitsPerPixel)
    }

    private func unlockSize() {
        guard let window else { return }
        // Steps the emulated screen can follow, see MacModel.resolution(fitting:)
        let pointsPerPixel = screenView.pointsPerPixel
        let step = NSSize(width: 32 * pointsPerPixel, height: max(pointsPerPixel, 1))
        let available = window.contentRect(forFrameRect: visibleFrame).size
        let minSize = NSSize(width: min(512 * pointsPerPixel, available.width),
                             height: min(342 * pointsPerPixel, available.height))
        window.contentResizeIncrements = step // also removes the fixed aspect ratio
        window.contentMinSize = minSize

        let size = screenView.frame.size
        let fittingSize = NSSize(width: max((size.width / step.width).rounded(.down) * step.width, minSize.width),
                                 height: max((size.height / step.height).rounded(.down) * step.height, minSize.height))
        if size != fittingSize {
            // Keep the title bar in place, but the whole window on the screen
            var frame = window.frameRect(forContentRect: NSRect(origin: .zero, size: fittingSize))
            frame.origin = NSPoint(x: window.frame.minX, y: window.frame.maxY - frame.height)
            window.setFrame(movedOntoScreen(frame), display: true)
        }
    }

    private var visibleFrame: NSRect {
        (window?.screen ?? NSScreen.main)?.visibleFrame ?? .zero
    }

    private func movedOntoScreen(_ frame: NSRect) -> NSRect {
        let visible = visibleFrame
        var frame = frame
        frame.origin.x = max(visible.minX, min(frame.minX, visible.maxX - frame.width))
        frame.origin.y = max(visible.minY, min(frame.minY, visible.maxY - frame.height))
        return frame
    }

    private func lockAspectRatio(of resolution: Resolution) {
        window?.contentAspectRatio = NSSize(width: resolution.width, height: resolution.height)
        window?.contentMinSize = NSSize(width: resolution.width / 4, height: resolution.height / 4)
    }

    private func restoreSizeLimits() {
        if followsWindow {
            unlockSize()
        } else if let fittedResolution {
            lockAspectRatio(of: fittedResolution)
        }
    }

    /// Fits the window to the emulated screen. Keeps the zoom factor when the resolution changes.
    func updateSize() {
        guard !isFullScreen else { return } // done when leaving full screen
        if followsWindow {
            fittedResolution = nil
            unlockSize()
        } else if let resolution = screenView.shownResolution, resolution != fittedResolution {
            let scale = fittedResolution.map { screenView.bounds.width / CGFloat($0.width) } ?? defaultScale(for: resolution)
            fittedResolution = resolution
            lockAspectRatio(of: resolution)
            fit(toScale: scale)
        }
    }

    /// The small screens are enlarged on a large display.
    private func defaultScale(for resolution: Resolution) -> CGFloat {
        let available = visibleFrame.size
        return available.width >= CGFloat(resolution.width * 9 / 4) && available.height >= CGFloat(resolution.height * 9 / 4) ? 2 : 1
    }

    private func fit(toScale scale: CGFloat) {
        guard let window, !isFullScreen, let resolution = screenView.shownResolution else { return }
        let available = window.contentRect(forFrameRect: visibleFrame).size
        let width = CGFloat(resolution.width), height = CGFloat(resolution.height)
        let scale = min(scale, available.width / width, available.height / height)
        var frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: (width * scale).rounded(.down),
                                                            height: (height * scale).rounded(.down)))
        // Keep the center in place, but the whole window on the screen
        frame.origin = NSPoint(x: (window.frame.midX - frame.width / 2).rounded(),
                               y: (window.frame.midY - frame.height / 2).rounded())
        window.setFrame(movedOntoScreen(frame), display: true)
    }

    private var originalScale: CGFloat { followsWindow ? screenView.pointsPerPixel : 1 }
    var canChangeScale: Bool { !isFullScreen && screenView.shownResolution != nil }

    @objc func showActualSize(_ sender: Any?) {
        fit(toScale: originalScale)
    }

    @objc func showDoubleSize(_ sender: Any?) {
        fit(toScale: 2 * originalScale)
    }

    /// Applies settings that do not need a restart of the emulated Mac.
    func settingsDidChange() {
        if screenView.scaling != settings.scaling {
            screenView.scaling = settings.scaling
        }
        // The window can be given its new size right away. A fixed resolution applies at the next start.
        if followsWindow, !isFullScreen {
            updateSize()
        }
    }

    // MARK: Full screen

    /// Returns to full screen mode if it was active when the app was last used.
    func restoreFullScreen(completion: @escaping () -> Void) {
        guard settings.startsInFullScreen else {
            completion()
            return
        }
        fullScreenRestorationHandler = completion
        window?.toggleFullScreen(nil)
    }

    private func finishFullScreenRestoration() {
        let handler = fullScreenRestorationHandler
        fullScreenRestorationHandler = nil
        handler?()
    }

    // While Mac OS has the keyboard, nothing of macOS may appear at the edges of the screen. The menu bar and with it
    // the title bar are only available as long as the host key is held down.
    private static let accessibleOptions: NSApplication.PresentationOptions = [.fullScreen, .autoHideMenuBar, .autoHideDock]
    private static let lockedOptions: NSApplication.PresentationOptions = [
        .fullScreen, .hideMenuBar, .hideDock, .disableScreenCornerInteractions, .disableCursorLocationAssistance,
    ]

    /// Locks or opens the full screen mode. Locked means that nothing of macOS is available.
    var isLocked = false {
        didSet { updateAccess() }
    }

    func updateAccess() {
        if isInFullScreen {
            let options = isLocked ? Self.lockedOptions : Self.accessibleOptions
            if NSApp.presentationOptions != options {
                NSApp.presentationOptions = options
            }
        }
        screenView.isMouseCaptured = isInFullScreen && isLocked && window?.isOnActiveSpace == true && settings.capturesMouse
    }

    // AppKit sets the options returned by the delegate itself after changes of the window or space, even after it has
    // notified the delegate. This can undo a change made in the meantime, so it is checked once more.
    func updateAccessAfterTransition() {
        updateAccess()
        DispatchQueue.main.async {
            self.updateAccess()
        }
    }

    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions = [])
        -> NSApplication.PresentationOptions {
        // If the displays do not have separate spaces, AppKit combines these options with those of the application as
        // long as the window is in full screen mode. A menu bar hidden here could never be made available again.
        Self.accessibleOptions
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        frameBeforeFullScreen = window?.frame ?? .zero
        // The window must be free to fill the whole screen
        window?.contentResizeIncrements = NSSize(width: 1, height: 1)
        window?.contentMinSize = .zero
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        isInFullScreen = true
        stateHandler?()
        updateAccessAfterTransition()
        settings.startsInFullScreen = true
        finishFullScreenRestoration()
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        restoreSizeLimits()
        finishFullScreenRestoration()
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        isInFullScreen = false
        updateAccess()
    }

    func windowDidFailToExitFullScreen(_ window: NSWindow) {
        isInFullScreen = true
        updateAccess()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        settings.startsInFullScreen = false
        // AppKit may return to an older frame, from before the window was fitted to the resolution
        window?.setFrame(movedOntoScreen(frameBeforeFullScreen), display: true)
        restoreSizeLimits()
        updateSize()
    }

    // MARK: Window delegate

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        NSApp.terminate(sender)
        return false
    }

    func windowDidBecomeKey(_ notification: Notification) { stateHandler?() }
    func windowDidResignKey(_ notification: Notification) { stateHandler?() }
    func windowWillBeginSheet(_ notification: Notification) { stateHandler?() }
    func windowDidEndSheet(_ notification: Notification) { stateHandler?() }
}

/// Accepts disk images that are dropped on the emulated screen.
private final class DropView: NSView {
    var dropHandler: (([URL]) -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    private func files(in info: any NSDraggingInfo) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL]
        return (urls ?? []).filter { !$0.hasDirectoryPath }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        files(in: sender).isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = files(in: sender)
        dropHandler?(urls)
        return !urls.isEmpty
    }
}
