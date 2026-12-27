//
//  SessionTests.swift
//  Mini vMac Tests
//

import Foundation
import Testing

/// Needs a ROM, see EmulatorTests.
extension EmulatorTests {
    private final class Window: MacSessionDelegate {
        var resolution = Resolution(width: 512, height: 342)
        var startCount = 0

        func sessionStateDidChange(_ session: MacSession) {
            startCount += session.isRunning ? 1 : 0
        }
        func sessionDidPowerOff(_ session: MacSession) {}
        func session(_ session: MacSession, didFailWith title: String, message: String) {
            Issue.record("\(title) \(message)")
        }
        func sessionResolutionForWindow(_ session: MacSession, model: MacModel, bitsPerPixel: Int) -> Resolution {
            resolution
        }
        func session(_ session: MacSession, didCopyText text: String) {}
        func session(_ session: MacSession, textForPasting isPasting: Bool) -> String? { nil }
    }

    /// A restart of the emulated Mac is enough for the new size of the window.
    @Test(.enabled(if: rom != nil, "Needs a ROM"), .timeLimit(.minutes(1)))
    func restartAppliesSizeOfWindow() async throws {
        let name = "de.cafe-megabyte.MinivMac.Tests.Session"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let settings = AppSettings(defaults: defaults)
        settings.model = .mac128K
        settings.usesExchangeDisk = false
        settings.isSoundOn = false
        settings.machine.romPath = try #require(Self.rom).path(percentEncoded: false)
        settings.machine.disks = []
        settings.machine.resolution = nil

        let window = Window()
        let session = MacSession(settings: settings)
        session.delegate = window
        await session.start()
        #expect(session.resolution == window.resolution)

        // Nothing has changed: the emulated Mac restarts by itself
        EmulatorReset()
        try await Task.sleep(for: .milliseconds(500))
        #expect(window.startCount == 1)

        window.resolution = Resolution(width: 640, height: 480)
        try await Task.sleep(for: .milliseconds(200))
        #expect(session.resolution == Resolution(width: 512, height: 342))
        EmulatorReset()
        for _ in 0..<50 where session.resolution != window.resolution {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(session.resolution == window.resolution)
        #expect(window.startCount == 2)

        // The picture has the new size, too
        var pixels = [UInt32](repeating: 0, count: 640 * 480)
        #expect(EmulatorCopyFrame(&pixels, 640 * 4, 640, 480))
        await session.stop()
    }
}
