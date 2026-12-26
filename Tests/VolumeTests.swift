//
//  VolumeTests.swift
//  Mini vMac Tests
//

import Foundation
import Testing

struct VolumeTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func file(_ name: String, data: Data, resources: Data = Data()) -> VolumeItem {
        VolumeItem(name: MacString(fileName: name), finderInfo: Array("TEXTttxt".utf8) + [UInt8](repeating: 0, count: 24),
                   created: 3_000_000_000, modified: 3_000_000_001,
                   content: .file(data: .init(length: data.count) { data },
                                  resources: .init(length: resources.count) { resources }))
    }

    private func expectSame(_ items: [VolumeItem], _ expected: [VolumeItem]) throws {
        #expect(items.count == expected.count)
        for (item, other) in zip(items.sorted { $0.name < $1.name }, expected.sorted { $0.name < $1.name }) {
            #expect(item.name.bytes == other.name.bytes)
            #expect(item.typeAndCreator == other.typeAndCreator)
            #expect(item.modified == other.modified)
            switch (item.content, other.content) {
            case (.file(let data, let resources), .file(let otherData, let otherResources)):
                #expect(try data.read() == otherData.read())
                #expect(try resources.read() == otherResources.read())
            case (.folder(let items), .folder(let otherItems)):
                try expectSame(items, otherItems)
            default:
                Issue.record("Different kinds")
            }
        }
    }

    private func random(_ count: Int) -> Data {
        Data((0..<count).map { _ in UInt8.random(in: 0...255) })
    }

    @Test func mfsKeepsFiles() throws {
        let image = folder.appending(path: "mfs.img")
        let items = (1...30).map { file("File \($0) with a longer name", data: random($0 * 311), resources: random($0 * 7)) }
        try VolumeFormat.mfs.write(items, name: MacString(fileName: "Test"), to: image)
        #expect(VolumeFormat.format(of: image) == .mfs)
        try expectSame(VolumeFormat.read(image), items)
    }

    @Test func mfsReportsFullDisk() {
        #expect(throws: VolumeError.full) {
            try VolumeFormat.mfs.write([file("Big", data: Data(count: 401_000))], name: MacString(fileName: "Test"),
                                       to: folder.appending(path: "full.img"))
        }
    }

    @Test(arguments: [0, 1, 40, 3000, 12000]) func hfsKeepsFilesAndFolders(count: Int) throws {
        let image = folder.appending(path: "hfs.img")
        var items = (0..<count).map { file("File \($0)", data: random($0 % 700), resources: random($0 % 5)) }
        let nested = VolumeItem(name: MacString(fileName: "Übergrößen"), content: .folder([file("a", data: random(70_000))]))
        items.append(VolumeItem(name: MacString(fileName: "Folder"), content: .folder([nested, file("Empty", data: Data())])))
        try VolumeFormat.hfs.write(items, name: MacString(fileName: "Test"), to: image)
        #expect(VolumeFormat.format(of: image) == .hfs)
        try expectSame(VolumeFormat.read(image), items)
    }

    @Test func namesAreShortenedButKeepTheExtension() {
        let name = MacString(fileName: "A very long name of a document from this century.txt")
        #expect(name.bytes.count == 31)
        #expect(name.fileName.hasSuffix(".txt"))
        #expect(MacString(fileName: "a:b").fileName == "a:b")
        #expect(MacString(fileName: "a:b").bytes == Array("a/b".utf8))
        #expect(MacString(fileName: "README") == MacString(fileName: "ReadMe"))
        #expect(MacString(bytes: Array("../x".utf8)).fileName.hasPrefix(".") == false)
    }
}
