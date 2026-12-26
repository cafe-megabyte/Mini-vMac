//
//  ExchangeDiskTests.swift
//  Mini vMac Tests
//

import Foundation
import Testing

/// Plays the part of the emulated Mac by writing the disk again with other items.
struct ExchangeDiskTests {
    private let folder: URL
    private let disk: ExchangeDisk

    init() throws {
        let base = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        folder = base.appending(path: "Folder", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        disk = ExchangeDisk(folder: folder, image: base.appending(path: "disk.img")) { try FileManager.default.removeItem(at: $0) }
    }

    private func write(_ text: String, to name: String) throws {
        let url = folder.appending(path: name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private func read(_ name: String) -> String? {
        (try? Data(contentsOf: folder.appending(path: name))).map { String(decoding: $0, as: UTF8.self) }
    }

    private var files: [String] {
        get throws { try FileManager.default.subpathsOfDirectory(atPath: folder.path(percentEncoded: false)).sorted() }
    }

    private func file(_ name: String, _ text: String, modified: UInt32 = 3_500_000_000) -> VolumeItem {
        VolumeItem(name: MacString(fileName: name), finderInfo: Array("TEXTMACA".utf8) + [UInt8](repeating: 0, count: 24),
                   created: modified, modified: modified,
                   content: .file(data: .init(length: text.utf8.count) { Data(text.utf8) }, resources: .empty))
    }

    private func changeDisk(_ format: VolumeFormat = .hfs, _ change: (inout [VolumeItem]) throws -> Void) throws {
        // The closures of the items read the disk that is being replaced
        var items = try Self.loaded(VolumeFormat.read(disk.image))
        try change(&items)
        try format.write(items, name: MacString(fileName: "Exchange"), to: disk.image)
    }

    private static func loaded(_ items: [VolumeItem]) throws -> [VolumeItem] {
        try items.map { item in
            var item = item
            switch item.content {
            case .file(let data, let resources):
                let dataBytes = try data.read(), resourceBytes = try resources.read()
                item.content = .file(data: .init(length: dataBytes.count) { dataBytes },
                                     resources: .init(length: resourceBytes.count) { resourceBytes })
            case .folder(let items):
                item.content = .folder(try loaded(items))
            }
            return item
        }
    }

    @Test func unchangedDiskChangesNothing() async throws {
        try write("one", to: "One.txt")
        try write("two", to: "Sub/A name that is much longer than thirty-one characters.txt")
        #expect(try await disk.make(name: "Exchange", format: .hfs).isEmpty)
        let before = try files
        try await disk.copyChanges(.ejected)
        #expect(try files == before)
    }

    @Test func newAndChangedFilesAreCopied() async throws {
        try write("one", to: "One.txt")
        _ = try await disk.make(name: "Exchange", format: .hfs)
        try changeDisk {
            $0.removeAll { $0.name == MacString(fileName: "One.txt") }
            $0.append(file("One.txt", "changed"))
            $0.append(VolumeItem(name: MacString(fileName: "New Folder"), content: .folder([file("Letter", "hello")])))
        }
        try await disk.copyChanges(.written)
        #expect(read("One.txt") == "changed")
        #expect(read("New Folder/Letter") == "hello")
        // The file had the same length and date, but was not complete at first
        try changeDisk {
            $0.removeAll { $0.name == MacString(fileName: "One.txt") }
            $0.append(file("One.txt", "CHANGED"))
        }
        try await disk.copyChanges(.ejected)
        #expect(read("One.txt") == "CHANGED")
        #expect(try files.count == 3)
    }

    @Test func filesChangedOnBothSidesAreKept() async throws {
        try write("one", to: "One.txt")
        _ = try await disk.make(name: "Exchange", format: .hfs)
        try write("changed on this Mac", to: "One.txt")
        try changeDisk { $0 = [file("One.txt", "changed on the disk")] }
        try await disk.copyChanges(.ejected)
        #expect(read("One.txt") == "changed on this Mac")
        #expect(read("One (Mini vMac).txt") == "changed on the disk")
    }

    @Test func onlyEjectingTheDiskRemovesFiles() async throws {
        try write("one", to: "One.txt")
        try write("two", to: "Two.txt")
        _ = try await disk.make(name: "Exchange", format: .hfs)
        try changeDisk { $0.removeAll() }
        try await disk.copyChanges(.written)
        try await disk.copyChanges(.interrupted)
        #expect(try files.count == 2)
        try write("changed", to: "Two.txt")
        try await disk.copyChanges(.ejected)
        #expect(try files == ["Two.txt"])
    }

    @Test func smallDiskSkipsFoldersAndLargeFiles() async throws {
        try write("one", to: "One.txt")
        try write("two", to: "Sub/Two.txt")
        try write(String(repeating: "x", count: 500_000), to: "Large.txt")
        let skipped = try await disk.make(name: "Exchange", format: .mfs)
        #expect(Set(skipped) == ["Sub", "Large.txt"])
        try changeDisk(.mfs) { $0.append(file("New", "new")) }
        try await disk.copyChanges(.ejected)
        #expect(read("New") == "new")
        #expect(read("Sub/Two.txt") == "two")
        #expect(read("Large.txt")?.count == 500_000)
    }

    @Test func resourcesAndTypeAreKept() async throws {
        try write("", to: "App")
        let path = folder.appending(path: "App").path(percentEncoded: false)
        let resources = Array("resources".utf8), info = Array("APPLTEST".utf8) + [UInt8](repeating: 0, count: 24)
        setxattr(path, XATTR_RESOURCEFORK_NAME, resources, resources.count, 0, 0)
        setxattr(path, XATTR_FINDERINFO_NAME, info, info.count, 0, 0)
        _ = try await disk.make(name: "Exchange", format: .hfs)
        try changeDisk {
            $0[0].name = MacString(fileName: "Copy")
        }
        try await disk.copyChanges(.interrupted)
        let copy = folder.appending(path: "Copy").path(percentEncoded: false)
        var buffer = [UInt8](repeating: 0, count: 32)
        #expect(getxattr(copy, XATTR_RESOURCEFORK_NAME, &buffer, 32, 0, 0) == 9)
        #expect(Array(buffer[0..<9]) == resources)
        #expect(getxattr(copy, XATTR_FINDERINFO_NAME, &buffer, 32, 0, 0) == 32)
        #expect(Array(buffer[0..<8]) == Array(info[0..<8]))
    }
}
