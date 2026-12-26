//
//  ZipArchive.swift
//  Mini vMac
//

import Compression
import Foundation

/// Reads the files in a ZIP archive.
nonisolated struct ZipArchive: Sendable {
    enum ZipError: LocalizedError {
        case damaged
        case unsupported

        var errorDescription: String? {
            String(localized: "The downloaded archive is damaged or does not contain the expected file.")
        }
    }

    struct Entry: Sendable {
        /// Without folders
        let name: String
        let size: UInt64
        fileprivate let compressedSize: UInt64
        fileprivate let method: Int
        fileprivate let headerOffset: UInt64
    }

    let url: URL
    let entries: [Entry]

    init(url: URL) throws {
        self.url = url
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }

        // The directory is at the end, followed by a comment of up to 64 KB
        let length = try file.seekToEnd()
        let tailOffset = length > 65557 ? length - 65557 : 0
        try file.seek(toOffset: tailOffset)
        let tail = Bytes(try file.readToEnd() ?? Data())
        guard let end = (0...max(tail.count - 22, 0)).reversed().first(where: { tail.uint32(at: $0) == 0x06054B50 }),
              tail.count >= 22 else {
            throw ZipError.damaged
        }
        let count = tail.uint16(at: end + 10)
        let directorySize = tail.uint32(at: end + 12)
        let directoryOffset = tail.uint32(at: end + 16)
        guard directoryOffset != 0xFFFFFFFF, count != 0xFFFF else {
            throw ZipError.unsupported // ZIP64
        }

        try file.seek(toOffset: UInt64(directoryOffset))
        let directory = Bytes(try file.read(upToCount: Int(directorySize)) ?? Data())
        var entries: [Entry] = []
        var position = 0
        for _ in 0..<count {
            guard directory.uint32(at: position) == 0x02014B50, position + 46 <= directory.count else {
                throw ZipError.damaged
            }
            let nameLength = directory.uint16(at: position + 28)
            let path = directory.string(at: position + 46, count: nameLength)
            let isEncrypted = directory.uint16(at: position + 8) & 1 != 0
            // __MACOSX has the extended attributes of the other files
            if !path.hasSuffix("/"), !path.hasPrefix("__MACOSX/"), let name = path.split(separator: "/").last {
                if isEncrypted {
                    throw ZipError.unsupported
                }
                entries.append(Entry(name: String(name),
                                     size: UInt64(directory.uint32(at: position + 24)),
                                     compressedSize: UInt64(directory.uint32(at: position + 20)),
                                     method: directory.uint16(at: position + 10),
                                     headerOffset: UInt64(directory.uint32(at: position + 42))))
            }
            position += 46 + nameLength + directory.uint16(at: position + 30) + directory.uint16(at: position + 32)
        }
        self.entries = entries
    }

    func extract(_ entry: Entry, to destination: URL) throws {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        try file.seek(toOffset: entry.headerOffset)
        let header = Bytes(try file.read(upToCount: 30) ?? Data())
        guard header.uint32(at: 0) == 0x04034B50 else {
            throw ZipError.damaged
        }
        let dataOffset = entry.headerOffset + 30 + UInt64(header.uint16(at: 26) + header.uint16(at: 28))
        try file.seek(toOffset: dataOffset)

        FileManager.default.createFile(atPath: destination.path(percentEncoded: false), contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }

        var remaining = entry.compressedSize
        var written: UInt64 = 0
        let read: (Int) throws -> Data? = { count in
            guard remaining > 0 else { return nil }
            let data = try file.read(upToCount: min(count, Int(remaining)))
            remaining -= UInt64(data?.count ?? 0)
            return data
        }
        switch entry.method {
        case 0:
            while let data = try read(1 << 20), !data.isEmpty {
                try output.write(contentsOf: data)
                written += UInt64(data.count)
            }
        case 8:
            // What Compression calls zlib is the plain deflate format
            let filter = try InputFilter(.decompress, using: .zlib, bufferCapacity: 1 << 18, readingFrom: read)
            while let data = try filter.readData(ofLength: 1 << 20), !data.isEmpty {
                try output.write(contentsOf: data)
                written += UInt64(data.count)
            }
        default:
            throw ZipError.unsupported
        }
        guard written == entry.size else {
            throw ZipError.damaged
        }
    }
}

/// Little endian numbers. Everything outside is 0.
private nonisolated struct Bytes {
    private let bytes: [UInt8]

    init(_ data: Data) {
        bytes = [UInt8](data)
    }

    var count: Int { bytes.count }

    private func byte(_ index: Int) -> Int {
        bytes.indices.contains(index) ? Int(bytes[index]) : 0
    }

    func uint16(at offset: Int) -> Int {
        byte(offset) | byte(offset + 1) << 8
    }

    func uint32(at offset: Int) -> UInt32 {
        UInt32(uint16(at: offset)) | UInt32(uint16(at: offset + 2)) << 16
    }

    func string(at offset: Int, count: Int) -> String {
        guard offset >= 0, count >= 0, offset + count <= bytes.count else { return "" }
        return String(decoding: bytes[offset..<offset + count], as: UTF8.self)
    }
}
