//
//  FileTests.swift
//  Mini vMac Tests
//

import Foundation
import Testing

/// Settings, snapshots of disk images and ZIP archives.
struct FileTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    @Test func settingsAreStoredForEachModel() throws {
        let name = "de.cafe-megabyte.MinivMac.Tests.Settings"
        let defaults = try #require(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }

        let settings = AppSettings(defaults: defaults)
        #expect(settings.model == .plus)
        #expect(settings.restsWhenIdle)
        settings.restsWhenIdle = false
        settings.model = .macII
        settings.machine.bitsPerPixel = 16
        settings.machine.ramSize = 2 << 20
        settings[.plus].ramSize = 1 << 20
        settings[.plus].bitsPerPixel = 8

        let stored = AppSettings(defaults: defaults)
        #expect(stored.model == .macII)
        #expect(!stored.restsWhenIdle)
        #expect(stored.machine.bitsPerPixel == 16)
        #expect(stored.machine.ramSize == 2 << 20)
        #expect(stored[.plus].ramSize == 1 << 20)
        #expect(stored[.plus].bitsPerPixel == 1, "The Plus has no colors")
        #expect(stored[.mac128K] == MachineSettings(model: .mac128K))
    }

    @Test func only128KStartsAtItsOriginalSpeed() {
        #expect(MachineSettings(model: .mac128K).speed == 0)
        #expect(MachineSettings(model: .plus).speed == -1)
        #expect(MachineSettings(model: .macII).speed == -1)
    }

    @Test func snapshotRestoresTheFirstState() throws {
        let snapshots = DiskImageSnapshots(folder: folder.appending(path: "Snapshots", directoryHint: .isDirectory))
        let image = folder.appending(path: "Disk.img")
        try Data("original".utf8).write(to: image)
        #expect(!snapshots.hasSnapshot(of: image))
        #expect(snapshots.createSnapshot(of: image))
        try Data("changed".utf8).write(to: image)
        _ = snapshots.createSnapshot(of: image) // must not replace the first one
        try snapshots.restoreSnapshot(of: image)
        #expect(try Data(contentsOf: image) == Data("original".utf8))
        #expect(snapshots.hasSnapshot(of: image))
    }

    #if os(macOS)
    @Test func zipArchivesAreExtracted() throws {
        let source = folder.appending(path: "Source", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let text = Data(String(repeating: "Hello Macintosh ", count: 100_000).utf8)
        let noise = Data((0..<100_000).map { _ in UInt8.random(in: 0...255) })
        try text.write(to: source.appending(path: "Text.img"))
        try noise.write(to: source.appending(path: "Noise.ROM"))

        let archive = folder.appending(path: "Archive.zip")
        let ditto = try Process.run(URL(filePath: "/usr/bin/ditto"), arguments: [
            "-c", "-k", source.path(percentEncoded: false), archive.path(percentEncoded: false),
        ])
        ditto.waitUntilExit()

        let zip = try ZipArchive(url: archive)
        #expect(Set(zip.entries.map(\.name)) == ["Text.img", "Noise.ROM"])
        for entry in zip.entries {
            let file = folder.appending(path: entry.name)
            try zip.extract(entry, to: file)
            #expect(try Data(contentsOf: file) == (entry.name == "Text.img" ? text : noise))
        }
    }
    #endif

    @Test func damagedArchivesAreRejected() throws {
        let archive = folder.appending(path: "Archive.zip")
        for size in [0, 10, 100_000] {
            try Data(count: size).write(to: archive)
            #expect(throws: (any Error).self) { try ZipArchive(url: archive) }
        }
    }
}
