//
//  DiskVolume.swift
//  Mini vMac
//

import Foundation

/// A file or folder on a disk of the emulated Mac.
nonisolated struct VolumeItem: Sendable {
    var name: MacString
    /// Type, creator, flags and location for the Finder, and its additional information: 2 × 16 bytes
    var finderInfo = [UInt8](repeating: 0, count: 32)
    var created: UInt32 = 0
    var modified: UInt32 = 0
    var content: Content

    enum Content: Sendable {
        case file(data: Fork, resources: Fork)
        case folder([VolumeItem])
    }

    /// The data or the resources of a file. The bytes are only read when they are needed.
    struct Fork: Sendable {
        var length: Int
        var read: @Sendable () throws -> Data

        static let empty = Fork(length: 0) { Data() }
    }

    private var finderFlags: Int { Int(finderInfo[8]) << 8 | Int(finderInfo[9]) }
    var isInvisible: Bool { finderFlags & 0x4000 != 0 }
    var typeAndCreator: ArraySlice<UInt8> { finderInfo[0..<8] }

    /// Seconds since 1904 in local time
    static func macDate(_ date: Date) -> UInt32 {
        let seconds = date.timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT(for: date)) + epochOffset
        return UInt32(max(0, min(seconds, Double(UInt32.max))))
    }

    static func date(_ macDate: UInt32) -> Date? {
        guard macDate != 0 else { return nil }
        let seconds = Double(macDate) - epochOffset
        let offset = TimeZone.current.secondsFromGMT(for: Date(timeIntervalSince1970: seconds))
        return Date(timeIntervalSince1970: seconds - Double(offset))
    }

    private static let epochOffset = 2_082_844_800.0
}

nonisolated enum VolumeError: Error {
    /// The structures on the disk are not valid. This can also happen while the emulated Mac is changing them.
    case damaged
    /// The files need more space than the disk can have
    case full
}

nonisolated enum VolumeFormat: Sendable {
    /// Without real folders, for systems before 3
    case mfs
    case hfs

    /// The format of a disk image, or nil if it is something else.
    /// An image made by Disk Copy starts with a header of 84 bytes.
    static func format(of image: URL, headerLength: Int = 0) -> VolumeFormat? {
        guard let file = try? FileHandle(forReadingFrom: image) else { return nil }
        defer { try? file.close() }
        guard (try? file.seek(toOffset: UInt64(headerLength + 1024))) != nil, let signature = try? file.read(upToCount: 2) else { return nil }
        return switch Array(signature) {
        case [0xD2, 0xD7]: .mfs
        case [0x42, 0x44]: .hfs
        default: nil
        }
    }

    /// Whether switching off the emulated Mac now could damage this disk. MFS does not record whether it is in use.
    static func isInUse(_ image: URL) -> Bool {
        for headerLength in [0, 84] {
            if let format = format(of: image, headerLength: headerLength) {
                return format == .mfs || !HFSVolume.isUnmounted(image, headerLength: headerLength)
            }
        }
        return true
    }

    func write(_ items: [VolumeItem], name: MacString, to image: URL) throws {
        switch self {
        case .mfs: try MFSVolume.write(items, name: name, to: image)
        case .hfs: try HFSVolume.write(items, name: name, to: image)
        }
    }

    static func read(_ image: URL) throws -> [VolumeItem] {
        switch format(of: image) {
        case .mfs: try MFSVolume.read(image)
        case .hfs: try HFSVolume.read(image)
        case nil: throw VolumeError.damaged
        }
    }
}

// MARK: - Big endian data

nonisolated struct BigEndianData {
    private(set) var bytes: [UInt8]

    init(_ bytes: [UInt8] = []) {
        self.bytes = bytes
    }

    var count: Int { bytes.count }

    mutating func append8(_ value: Int) { bytes.append(UInt8(truncatingIfNeeded: value)) }
    mutating func append16(_ value: Int) { append8(value >> 8); append8(value) }
    mutating func append32(_ value: Int) { append16(value >> 16); append16(value) }
    mutating func append(_ other: some Sequence<UInt8>) { bytes.append(contentsOf: other) }

    mutating func pad(to count: Int) {
        if bytes.count < count {
            bytes.append(contentsOf: repeatElement(0, count: count - bytes.count))
        }
    }

    mutating func set(_ value: some Collection<UInt8>, at offset: Int) {
        bytes.replaceSubrange(offset..<offset + value.count, with: value)
    }

    mutating func set16(_ value: Int, at offset: Int) {
        set([UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value)], at: offset)
    }

    func get8(_ offset: Int) throws -> Int {
        guard bytes.indices.contains(offset) else { throw VolumeError.damaged }
        return Int(bytes[offset])
    }

    func get16(_ offset: Int) throws -> Int { try get8(offset) << 8 | get8(offset + 1) }
    func get32(_ offset: Int) throws -> Int { try get16(offset) << 16 | get16(offset + 2) }

    func get(_ offset: Int, _ count: Int) throws -> [UInt8] {
        guard offset >= 0, count >= 0, offset + count <= bytes.count else { throw VolumeError.damaged }
        return Array(bytes[offset..<offset + count])
    }

    func getString(_ offset: Int) throws -> MacString {
        MacString(bytes: try get(offset + 1, get8(offset)))
    }
}

/// Reads parts of a disk image.
nonisolated struct ImageReader: Sendable {
    let url: URL

    func read(_ ranges: [Range<Int>], length: Int) throws -> Data {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        var data = Data()
        for range in ranges where data.count < length {
            try file.seek(toOffset: UInt64(range.lowerBound))
            let count = min(range.count, length - data.count)
            guard let part = try file.read(upToCount: count), part.count == count else { throw VolumeError.damaged }
            data.append(part)
        }
        guard data.count == length else { throw VolumeError.damaged }
        return data
    }

    func fork(_ ranges: [Range<Int>], length: Int) -> VolumeItem.Fork {
        length == 0 ? .empty : .init(length: length) { try read(ranges, length: length) }
    }
}

nonisolated extension FileHandle {
    func write(_ fork: VolumeItem.Fork, at offset: Int) throws {
        guard fork.length > 0 else { return }
        try seek(toOffset: UInt64(offset))
        // The file may have changed since its length was determined
        try write(contentsOf: fork.read().prefix(fork.length))
    }

    func write(_ data: BigEndianData, at offset: Int) throws {
        try seek(toOffset: UInt64(offset))
        try write(contentsOf: data.bytes)
    }
}
