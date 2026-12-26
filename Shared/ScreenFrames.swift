//
//  ScreenFrames.swift
//  Mini vMac
//

import CoreVideo
import IOSurface

/// Provides the picture of the emulated Mac as contents for a layer.
final class ScreenFrames {
    let resolution: Resolution
    private var surfaces: [IOSurface] = []
    private var next = 0
    private var frameNumber: UInt64?

    init(resolution: Resolution) {
        self.resolution = resolution
        // The window server may still use the last two while the next one is drawn
        surfaces = (0..<3).compactMap { _ in
            IOSurface(properties: [
                .width: resolution.width,
                .height: resolution.height,
                .bytesPerElement: 4,
                .pixelFormat: kCVPixelFormatType_32BGRA,
            ])
        }
        if let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)?.copyPropertyList() {
            surfaces.forEach { IOSurfaceSetValue(unsafeDowncast($0, to: IOSurfaceRef.self), kIOSurfaceColorSpace, colorSpace) }
        }
    }

    /// Returns nil if the picture has not changed since the last call.
    func nextFrame() -> IOSurface? {
        let number = EmulatorFrameNumber()
        guard number != frameNumber, !surfaces.isEmpty else { return nil }
        let surface = surfaces[next]
        surface.lock(options: [], seed: nil)
        let copied = EmulatorCopyFrame(surface.baseAddress, surface.bytesPerRow, Int32(resolution.width),
                                       Int32(resolution.height))
        surface.unlock(options: [], seed: nil)
        guard copied else { return nil }
        frameNumber = number
        next = (next + 1) % surfaces.count
        return surface
    }
}
