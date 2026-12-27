//
//  ScreenView.swift
//  Mini vMac Mac
//

import AppKit
import QuartzCore

/// Shows the screen of the emulated Mac and sends it the mouse events.
final class ScreenView: NSView {
    private let screenLayer = CALayer()
    private let hiddenCursor = NSCursor(image: NSImage(size: NSSize(width: 16, height: 16)), hotSpot: .zero)
    private var frames: ScreenFrames?
    private var displayLink: CADisplayLink?

    private var mouseRest = CGVector.zero // movement of less than an emulated pixel while the mouse is captured

    override init(frame: NSRect) {
        super.init(frame: frame)
        let rootLayer = CALayer()
        rootLayer.backgroundColor = NSColor.black.cgColor
        rootLayer.addSublayer(screenLayer)
        layer = rootLayer
        wantsLayer = true
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect],
                                       owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var acceptsFirstResponder: Bool { true }

    // MARK: Screen

    /// The resolution of the running emulated Mac. Without one, the last picture stays visible.
    var resolution: Resolution? {
        didSet {
            displayLink?.invalidate()
            displayLink = nil
            if let resolution {
                frames = ScreenFrames(resolution: resolution)
                shownResolution = resolution
                let link = displayLink(target: self, selector: #selector(showNextFrame))
                link.add(to: .main, forMode: .common)
                displayLink = link
            }
            needsLayout = true
            window?.invalidateCursorRects(for: self)
        }
    }

    private(set) var shownResolution: Resolution?

    @objc private func showNextFrame() {
        guard let frame = frames?.nextFrame() else { return }
        withoutAnimation {
            screenLayer.contents = frame
        }
    }

    private func withoutAnimation(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }

    private var backingScale: CGFloat { window?.backingScaleFactor ?? 1 }

    /// The size of an emulated pixel if the resolution follows the window.
    var pointsPerPixel: CGFloat {
        let pixelSize = AppSettings.shared.pixelSize
        return (pixelSize > 0 ? CGFloat(pixelSize) : backingScale.rounded()) / backingScale
    }

    var scaling = ScalingMode.sharp {
        didSet { needsLayout = true }
    }

    private var screenFrame: NSRect {
        guard let shownResolution, bounds.width > 0, bounds.height > 0 else { return .zero }
        let width = CGFloat(shownResolution.width), height = CGFloat(shownResolution.height)
        var scale = min(bounds.width / width, bounds.height / height)
        // Rather leave a few pixels at the edges black than enlarge some of the emulated pixels more than others
        let wholeScale = (scale * backingScale).rounded(.down) / backingScale
        if wholeScale > 0, scaling == .wholeMultiples || scale / wholeScale < 1.005 {
            scale = wholeScale
        }
        let size = NSSize(width: (width * scale * backingScale).rounded() / backingScale,
                          height: (height * scale * backingScale).rounded() / backingScale)
        return NSRect(x: ((bounds.width - size.width) / 2).rounded(.down),
                      y: ((bounds.height - size.height) / 2).rounded(.down), width: size.width, height: size.height)
    }

    override func layout() {
        super.layout()
        let frame = screenFrame
        let pixelScale = shownResolution.map { frame.width * backingScale / CGFloat($0.width) } ?? 1
        withoutAnimation {
            screenLayer.frame = frame
            screenLayer.magnificationFilter = scaling == .smooth && pixelScale.rounded() != pixelScale ? .linear : .nearest
            // The nearest neighbour would drop whole lines when shrinking
            screenLayer.minificationFilter = .linear
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsLayout = true
    }

    // MARK: Mouse

    override func resetCursorRects() {
        // Mac OS draws its own pointer. It stays at the edge of the screen while the mouse is in the black area around it.
        if resolution != nil {
            addCursorRect(bounds, cursor: hiddenCursor)
        }
    }

    // AppKit sets the cursor only when the mouse enters the cursor rectangle. If anything else shows the arrow in the
    // meantime, it would stay visible next to the pointer of Mac OS until the mouse has left the window.
    private func keepCursorHidden(at location: NSPoint) {
        if bounds.contains(location) {
            hiddenCursor.set()
        }
    }

    /// Sends only the movement of the mouse, so that the emulated Mac has it for itself.
    ///
    /// The pointer of macOS is disconnected from the mouse and waits invisibly in the center. If it moved, it would reach
    /// the edge of the display, where macOS shows the arrow again, even if the app has hidden it. Always end this when
    /// the app or its space is no longer active, or the mouse would not work in Mission Control and other apps.
    var isMouseCaptured = false {
        didSet {
            guard isMouseCaptured != oldValue else { return }
            if isMouseCaptured {
                mouseRest = .zero
                movePointerToCenter()
                NSCursor.hide()
                hiddenCursor.set() // the pointer may come from the menu bar
            } else {
                NSCursor.unhide()
            }
            CGAssociateMouseAndMouseCursorPosition(isMouseCaptured ? 0 : 1)
        }
    }

    private func movePointerToCenter() {
        guard let window else { return }
        let location = window.convertPoint(toScreen: convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil))
        let screenHeight = NSScreen.screens.first?.frame.maxY ?? 0
        CGWarpMouseCursorPosition(CGPoint(x: location.x, y: screenHeight - location.y))
        CGAssociateMouseAndMouseCursorPosition(1) // or macOS would ignore the mouse for a moment
    }

    private func forwardMovement(_ event: NSEvent, resolution: Resolution, in screen: NSRect) {
        mouseRest.dx += event.deltaX * CGFloat(resolution.width) / screen.width
        mouseRest.dy += event.deltaY * CGFloat(resolution.height) / screen.height
        let x = mouseRest.dx.rounded(.towardZero), y = mouseRest.dy.rounded(.towardZero)
        mouseRest.dx -= x
        mouseRest.dy -= y
        if x != 0 || y != 0 {
            EmulatorMouseMoveBy(Int32(x), Int32(y))
        }
    }

    private func forwardLocation(_ event: NSEvent) {
        let screen = screenFrame
        guard let resolution, !screen.isEmpty else { return }
        if isMouseCaptured {
            forwardMovement(event, resolution: resolution, in: screen)
            return
        }
        let location = convert(event.locationInWindow, from: nil)
        keepCursorHidden(at: location)
        let x = (location.x - screen.minX) * CGFloat(resolution.width) / screen.width
        let y = (screen.maxY - location.y) * CGFloat(resolution.height) / screen.height
        EmulatorMouseMoveTo(Int32(max(0, min(x, CGFloat(resolution.width - 1)))),
                            Int32(max(0, min(y, CGFloat(resolution.height - 1)))))
    }

    private func forwardButton(_ event: NSEvent, down: Bool) {
        guard resolution != nil else { return }
        if !isMouseCaptured { // a click is not a movement
            forwardLocation(event)
        }
        EmulatorMouseButton(down)
    }

    // The mouse of these Macs has only one button
    override func mouseMoved(with event: NSEvent) { forwardLocation(event) }
    override func mouseDragged(with event: NSEvent) { forwardLocation(event) }
    override func rightMouseDragged(with event: NSEvent) { forwardLocation(event) }
    override func mouseDown(with event: NSEvent) { forwardButton(event, down: true) }
    override func mouseUp(with event: NSEvent) { forwardButton(event, down: false) }
    override func rightMouseDown(with event: NSEvent) { forwardButton(event, down: true) }
    override func rightMouseUp(with event: NSEvent) { forwardButton(event, down: false) }
}
