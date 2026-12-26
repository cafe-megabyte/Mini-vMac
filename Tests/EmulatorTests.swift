//
//  EmulatorTests.swift
//  Mini vMac Tests
//

import Foundation
import Synchronization
import Testing

/// Starts a real system. The ROM and the disk must not be published, so they are missing in a fresh copy of the
/// project: put “Mac 128K.ROM” and “System 1.img” into Tests/Resources to run this test.
@Suite(.serialized) struct EmulatorTests {
    private nonisolated final class Marker {}

    private nonisolated static let rom = Bundle(for: Marker.self).url(forResource: "Mac 128K", withExtension: "ROM")
    private nonisolated static let disk = Bundle(for: Marker.self).url(forResource: "System 1", withExtension: "img")

    /// The same start twice in one process: all variables of the core must be reset in between.
    @Test(.enabled(if: rom != nil && disk != nil, "Needs a ROM and a disk image, see above"), .timeLimit(.minutes(1)))
    func startsSystem1Twice() async throws {
        let rom = try Data(contentsOf: #require(Self.rom)), disk = try #require(Self.disk)
        let first = try await Self.screen(rom: rom, disk: disk)
        let second = try await Self.screen(rom: rom, disk: disk)
        #expect(first == second)

        // The Finder has a white menu bar with a line below, and a grey desktop at the
        // bottom. The mouse pointer and the round corners of the screen change some pixels.
        let whiteInMenuBar = first[(4 * 512)..<(5 * 512)].count { $0 }
        let whiteInLine = first[(19 * 512)..<(20 * 512)].count { $0 }
        let whiteInDesktop = first[(338 * 512)..<(339 * 512)].count { $0 }
        #expect(whiteInMenuBar > 400)
        #expect(whiteInLine < 10)
        #expect((246...256).contains(whiteInDesktop))
    }

    /// Whether each pixel is white after 30 seconds of the emulated Mac.
    @concurrent private static func screen(rom: Data, disk: URL) async throws -> [Bool] {
        let copy = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".img")
        try FileManager.default.copyItem(at: disk, to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }

        EmulatorPrepare()
        let file = open(copy.path(percentEncoded: false), O_RDWR)
        try #require(file >= 0)
        EmulatorInsertDisk(1, file, true)
        var configuration = EmulatorConfiguration(model: .model128K, ramSize: 128 << 10, screenWidth: 512,
                                                  screenHeight: 342, bitsPerPixel: 1, testTicks: 30 * 60)
        var callbacks = EmulatorCallbacks()
        let result = rom.withUnsafeBytes { EmulatorRun(&configuration, $0.baseAddress!, $0.count, &callbacks) }
        #expect(result == .poweredOff) // testTicks are over

        var pixels = [UInt32](repeating: 0, count: 512 * 342)
        try #require(EmulatorCopyFrame(&pixels, 512 * 4, 512, 342))
        return pixels.map { $0 & 0xFFFFFF == 0xFFFFFF }
    }

    private nonisolated final class CopiedText: Sendable {
        let value = Mutex("")
    }

    /// Copies the name of the disk in the Finder, replaces it by pasting, and copies the new name.
    @Test(.enabled(if: rom != nil && disk != nil, "Needs a ROM and a disk image, see above"), .timeLimit(.minutes(1)))
    func sharesClipboard() async throws {
        let rom = try Data(contentsOf: #require(Self.rom))
        let image = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".img")
        try FileManager.default.copyItem(at: #require(Self.disk), to: image)
        defer { try? FileManager.default.removeItem(at: image) }
        let file = open(image.path(percentEncoded: false), O_RDWR)
        try #require(file >= 0)

        let copied = CopiedText()
        EmulatorPrepare()
        EmulatorSetSpeed(5)
        EmulatorInsertDisk(1, file, true)
        async let result = Self.run(rom: rom, copied: copied)

        // The keys C and V of the British keyboard
        let keyC: UInt8 = 9, keyV: UInt8 = 11
        for _ in 0..<40 where copied.value.withLock(\.isEmpty) {
            try await Self.clickDisk()
            try await Self.press(keyC, command: true)
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(copied.value.withLock { $0 } == "Mac System")

        try await Self.clickDisk()
        Array("New".utf8).withUnsafeBufferPointer { EmulatorSetClipboard($0.baseAddress!, $0.count) }
        try await Self.press(keyV, command: true)
        try await Self.press(0) // A
        try await Self.click(300, 330)
        for _ in 0..<10 where copied.value.withLock({ $0 }) != "Newa" {
            try await Self.clickDisk()
            try await Self.press(keyC, command: true)
            try await Task.sleep(for: .milliseconds(500))
        }
        #expect(copied.value.withLock { $0 } == "Newa")

        EmulatorStop()
        #expect(await result == .stopped)
    }

    @concurrent private static func run(rom: Data, copied: CopiedText) async -> EmulatorResult {
        var configuration = EmulatorConfiguration(model: .model128K, ramSize: 128 << 10, screenWidth: 512,
                                                  screenHeight: 342, bitsPerPixel: 1, testTicks: 0)
        var callbacks = EmulatorCallbacks()
        callbacks.context = Unmanaged.passUnretained(copied).toOpaque()
        callbacks.copyText = { context, text, length in
            let text = String(data: Data(bytes: text, count: length), encoding: .macOSRoman) ?? ""
            Unmanaged<CopiedText>.fromOpaque(context!).takeUnretainedValue().value.withLock { $0 = text }
        }
        return rom.withUnsafeBytes { EmulatorRun(&configuration, $0.baseAddress!, $0.count, &callbacks) }
    }

    private static func clickDisk() async throws {
        try await click(470, 50)
    }

    private static func click(_ x: Int32, _ y: Int32) async throws {
        EmulatorMouseMoveTo(x, y)
        try await Task.sleep(for: .milliseconds(150))
        for isDown in [true, false] {
            EmulatorMouseButton(isDown)
            try await Task.sleep(for: .milliseconds(60))
        }
        try await Task.sleep(for: .milliseconds(300))
    }

    private static func press(_ key: UInt8, command: Bool = false) async throws {
        for (key, isDown) in [(55, true), (key, true), (key, false), (55, false)] where command || key != 55 {
            EmulatorKey(key, isDown)
            try await Task.sleep(for: .milliseconds(60))
        }
    }

    @Test func modelsOfferWhatTheyHad() {
        #expect(MacModel.mac128K.ramSizes.contains(128 << 10))
        #expect(MacModel.plus.ramSizes.max() == 4 << 20)
        #expect(MacModel.macII.ramSizes.max() == 8 << 20)
        #expect(MacModel.plus.resolutions(bitsPerPixel: 1).contains(Resolution(width: 512, height: 342)))
        #expect(MacModel.macII.supports(Resolution(width: 640, height: 480), bitsPerPixel: 32))
        #expect(!MacModel.macII.supports(Resolution(width: 1920, height: 1080), bitsPerPixel: 32))
        #expect(!MacModel.plus.supports(Resolution(width: 512, height: 342), bitsPerPixel: 8))
        let window = MacModel.macII.resolution(fitting: 1701, 903, bitsPerPixel: 8)
        #expect(window == Resolution(width: 1696, height: 903))
        #expect(MacModel.model(forROM: Data(count: 65536)) == nil)
    }
}
