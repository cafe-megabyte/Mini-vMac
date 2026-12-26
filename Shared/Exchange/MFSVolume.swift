//
//  MFSVolume.swift
//  Mini vMac
//

import Foundation

/// The Macintosh File System of the first Macs on a disk with 400 KB.
nonisolated enum MFSVolume {
    private static let signature = 0xD2D7
    private static let blockSize = 1024
    private static let blockCount = 391
    private static let firstBlockOffset = 16 * 512
    private static let directoryOffset = 4 * 512
    private static let directorySize = 12 * 512
    private static let mapOffset = 1024 + 64

    static func write(_ items: [VolumeItem], name: MacString, to image: URL) throws {
        FileManager.default.createFile(atPath: image.path(percentEncoded: false), contents: nil)
        let file = try FileHandle(forWritingTo: image)
        defer { try? file.close() }
        try file.truncate(atOffset: 400 * 1024)

        var map = [Int](repeating: 0, count: blockCount)
        var nextBlock = 0
        // Returns the first block, where the numbers start with 2
        func allocate(_ fork: VolumeItem.Fork) throws -> Int {
            let count = (fork.length + blockSize - 1) / blockSize
            guard count > 0 else { return 0 }
            guard nextBlock + count <= blockCount else { throw VolumeError.full }
            let first = nextBlock
            for block in first..<first + count {
                map[block] = block == first + count - 1 ? 1 : block + 3
            }
            nextBlock += count
            try file.write(fork, at: firstBlockOffset + first * blockSize)
            return first + 2
        }
        func physicalLength(_ fork: VolumeItem.Fork) -> Int { (fork.length + blockSize - 1) / blockSize * blockSize }

        var directory = BigEndianData()
        var fileCount = 0
        for item in items {
            guard case .file(let data, let resources) = item.content else { continue }
            fileCount += 1
            var entry = BigEndianData()
            entry.append8(0x80)
            entry.append8(0)
            entry.append(item.finderInfo[0..<16])
            entry.append32(fileCount)
            for fork in [data, resources] {
                entry.append16(try allocate(fork))
                entry.append32(fork.length)
                entry.append32(physicalLength(fork))
            }
            entry.append32(Int(item.created))
            entry.append32(Int(item.modified))
            entry.append8(item.name.bytes.count)
            entry.append(item.name.bytes)
            entry.pad(to: (entry.count + 1) & ~1)
            // An entry does not continue in the next block
            if directory.count % 512 + entry.count > 512 {
                directory.pad(to: (directory.count + 511) / 512 * 512)
            }
            directory.append(entry.bytes)
        }
        guard directory.count <= directorySize else { throw VolumeError.full }
        try file.write(directory, at: directoryOffset)

        let now = Int(VolumeItem.macDate(.now))
        let volumeName = name.bytes.prefix(27)
        var header = BigEndianData()
        header.append16(signature)
        header.append32(now)
        header.append32(0) // last backup
        header.append16(0) // attributes
        header.append16(fileCount)
        header.append16(directoryOffset / 512)
        header.append16(directorySize / 512)
        header.append16(blockCount)
        header.append32(blockSize)
        header.append32(8 * blockSize) // clump size
        header.append16(firstBlockOffset / 512)
        header.append32(fileCount + 1)
        header.append16(blockCount - nextBlock)
        header.append8(volumeName.count)
        header.append(volumeName)
        header.pad(to: 64)
        // The map has 12 bits for each block
        for index in stride(from: 0, to: blockCount, by: 2) {
            let first = map[index], second = index + 1 < blockCount ? map[index + 1] : 0
            header.append([UInt8(first >> 4), UInt8((first & 15) << 4 | second >> 8), UInt8(second & 255)])
        }
        try file.write(header, at: 1024)
    }

    static func read(_ image: URL) throws -> [VolumeItem] {
        let reader = ImageReader(url: image)
        let header = BigEndianData(Array(try reader.read([1024..<2048], length: 1024)))
        guard try header.get16(0) == signature else { throw VolumeError.damaged }
        let directoryStart = try header.get16(14), directoryLength = try header.get16(16)
        let blockCount = try header.get16(18), blockSize = try header.get32(20)
        let firstBlock = try header.get16(28) * 512
        guard blockSize > 0, blockSize % 512 == 0 else { throw VolumeError.damaged }

        func fork(first: Int, length: Int) throws -> VolumeItem.Fork {
            var ranges: [Range<Int>] = []
            var block = first
            var remaining = length
            while remaining > 0 {
                guard block >= 2, block < blockCount + 2, ranges.count <= blockCount else { throw VolumeError.damaged }
                let offset = firstBlock + (block - 2) * blockSize
                ranges.append(offset..<offset + blockSize)
                remaining -= blockSize
                let index = block - 2, position = 64 + index / 2 * 3
                block = index % 2 == 0
                    ? try header.get8(position) << 4 | header.get8(position + 1) >> 4
                    : try (header.get8(position + 1) & 15) << 8 | header.get8(position + 2)
            }
            return reader.fork(ranges, length: length)
        }

        var items: [VolumeItem] = []
        for index in 0..<directoryLength {
            let offset = (directoryStart + index) * 512
            let block = BigEndianData(Array(try reader.read([offset..<offset + 512], length: 512)))
            var position = 0
            while position + 51 <= 512, try block.get8(position) & 0x80 != 0 {
                let name = try block.getString(position + 50)
                let item = VolumeItem(
                    name: name,
                    finderInfo: try block.get(position + 2, 16) + [UInt8](repeating: 0, count: 16),
                    created: UInt32(try block.get32(position + 42)),
                    modified: UInt32(try block.get32(position + 46)),
                    content: .file(
                        data: try fork(first: block.get16(position + 22), length: block.get32(position + 24)),
                        resources: try fork(first: block.get16(position + 32), length: block.get32(position + 34))))
                // The Finder keeps files in the wastebasket with the folder number -3
                if try block.get16(position + 16) != 0xFFFD {
                    items.append(item)
                }
                position += (51 + name.bytes.count + 1) & ~1
            }
        }
        return items
    }
}
