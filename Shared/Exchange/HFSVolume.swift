//
//  HFSVolume.swift
//  Mini vMac
//

import Foundation

/// The Hierarchical File System of Mac OS (not HFS Plus).
nonisolated enum HFSVolume {
    private static let signature = 0x4244
    private static let nodeSize = 512
    private static let rootFolder = 2
    private static let catalogFile = 4
    private static let maxSize = 2000 << 20

    // MARK: Write

    static func write(_ items: [VolumeItem], name: MacString, to image: URL) throws {
        let volumeName = MacString(bytes: name.bytes.prefix(27))
        var usedSize = 0
        func add(_ items: [VolumeItem]) {
            for item in items {
                switch item.content {
                case .file(let data, let resources): usedSize += data.length + resources.length + 2048
                case .folder(let items): usedSize += 1024; add(items)
                }
            }
        }
        add(items)
        // The file has holes for the free space, so it needs no space on the real disk
        var size = usedSize + usedSize / 16 + max(32 << 20, usedSize / 4)
        guard usedSize + usedSize / 16 + (4 << 20) <= maxSize else { throw VolumeError.full }
        size = min(size, maxSize) & ~0xFFFFF
        let blockSize = (size / 65000 + 511) / 512 * 512
        let bitmapSectors = (size / blockSize + 4095) / 4096
        let firstBlockSector = 3 + bitmapSectors
        let blockCount = (size - (firstBlockSector + 2) * 512) / blockSize

        var nextBlock = 0
        func allocate(_ length: Int) throws -> (start: Int, count: Int) {
            let count = (length + blockSize - 1) / blockSize
            guard nextBlock + count <= blockCount else { throw VolumeError.full }
            defer { nextBlock += count }
            return (count == 0 ? 0 : nextBlock, count)
        }

        // The records of the catalog, and where the files are
        var records: [(key: CatalogKey, data: BigEndianData)] = []
        var forks: [(fork: VolumeItem.Fork, start: Int)] = []
        var nextID = 16, fileCount = 0, folderCount = 0
        let now = VolumeItem.macDate(.now)

        func addFolder(id: Int, parent: Int, name: MacString, finderInfo: [UInt8], created: UInt32, modified: UInt32,
                       items: [VolumeItem]) throws {
            var folder = BigEndianData()
            folder.append16(0x0100)
            folder.append16(0) // flags
            folder.append16(items.count)
            folder.append32(id)
            folder.append32(Int(created))
            folder.append32(Int(modified))
            folder.append32(0) // last backup
            folder.append(finderInfo)
            folder.pad(to: 70)
            records.append((CatalogKey(parent: parent, name: name), folder))

            var thread = BigEndianData()
            thread.append16(0x0300)
            thread.pad(to: 10)
            thread.append32(parent)
            thread.append8(name.bytes.count)
            thread.append(name.bytes)
            thread.pad(to: 46)
            records.append((CatalogKey(parent: id, name: MacString(bytes: [])), thread))

            for item in items {
                let itemID = nextID
                nextID += 1
                switch item.content {
                case .folder(let items):
                    folderCount += 1
                    try addFolder(id: itemID, parent: id, name: item.name, finderInfo: item.finderInfo,
                                  created: item.created, modified: item.modified, items: items)
                case .file(let data, let resources):
                    fileCount += 1
                    let dataBlocks = try allocate(data.length), resourceBlocks = try allocate(resources.length)
                    forks.append((data, dataBlocks.start))
                    forks.append((resources, resourceBlocks.start))
                    var file = BigEndianData()
                    file.append16(0x0200)
                    file.append8(0x80) // flags: in use
                    file.append8(0)
                    file.append(item.finderInfo[0..<16])
                    file.append32(itemID)
                    for (fork, blocks) in [(data, dataBlocks), (resources, resourceBlocks)] {
                        file.append16(blocks.start)
                        file.append32(fork.length)
                        file.append32(blocks.count * blockSize)
                    }
                    file.append32(Int(item.created))
                    file.append32(Int(item.modified))
                    file.append32(0) // last backup
                    file.append(item.finderInfo[16..<32])
                    file.append16(0) // clump size
                    for blocks in [dataBlocks, resourceBlocks] {
                        file.append16(blocks.start)
                        file.append16(blocks.count)
                        file.append32(0)
                        file.append32(0)
                    }
                    file.append32(0)
                    records.append((CatalogKey(parent: id, name: item.name), file))
                }
            }
        }
        try addFolder(id: rootFolder, parent: 1, name: volumeName, finderInfo: [UInt8](repeating: 0, count: 32),
                      created: now, modified: now, items: items)
        records.sort { $0.key < $1.key }

        let extentsSize = max(blockSize, 32 * nodeSize) / blockSize * blockSize
        let extentsTree = BTree(records: [], keyLength: 7, size: extentsSize)
        let extentsBlocks = try allocate(extentsSize)
        let catalogNodes = BTree.nodeCount(records) * 3 / 2 + 256
        let catalogSize = (catalogNodes * nodeSize + blockSize - 1) / blockSize * blockSize
        let catalogTree = BTree(records: records, keyLength: 37, size: catalogSize)
        let catalogBlocks = try allocate(catalogSize)

        var header = BigEndianData()
        header.append16(signature)
        header.append32(Int(now))
        header.append32(Int(now))
        header.append16(0x0100) // attributes: unmounted
        header.append16(items.count { if case .file = $0.content { true } else { false } })
        header.append16(3) // bitmap
        header.append16(0) // start of the next search for free space
        header.append16(blockCount)
        header.append32(blockSize)
        header.append32(4 * blockSize) // clump size
        header.append16(firstBlockSector)
        header.append32(nextID)
        header.append16(blockCount - nextBlock)
        header.append8(volumeName.bytes.count)
        header.append(volumeName.bytes)
        header.pad(to: 64)
        header.append32(0) // last backup
        header.append16(0)
        header.append32(1) // write count
        header.append32(extentsSize) // clump sizes
        header.append32(catalogSize)
        header.append16(items.count { if case .folder = $0.content { true } else { false } })
        header.append32(fileCount)
        header.append32(folderCount)
        header.pad(to: 130)
        for (size, blocks) in [(extentsSize, extentsBlocks), (catalogSize, catalogBlocks)] {
            header.append32(size)
            header.append16(blocks.start)
            header.append16(blocks.count)
            header.append32(0)
            header.append32(0)
        }
        header.pad(to: 512)

        var bitmap = [UInt8](repeating: 0, count: bitmapSectors * 512)
        for block in 0..<nextBlock {
            bitmap[block / 8] |= 0x80 >> (block % 8)
        }

        FileManager.default.createFile(atPath: image.path(percentEncoded: false), contents: nil)
        let file = try FileHandle(forWritingTo: image)
        defer { try? file.close() }
        try file.truncate(atOffset: UInt64(size))
        func offset(ofBlock block: Int) -> Int { firstBlockSector * 512 + block * blockSize }
        for (fork, start) in forks {
            try file.write(fork, at: offset(ofBlock: start))
        }
        try file.write(extentsTree.data, at: offset(ofBlock: extentsBlocks.start))
        try file.write(catalogTree.data, at: offset(ofBlock: catalogBlocks.start))
        try file.write(BigEndianData(bitmap), at: 3 * 512)
        try file.write(header, at: 1024)
        try file.write(header, at: size - 1024) // copy
    }

    // MARK: Read

    static func read(_ image: URL) throws -> [VolumeItem] {
        let reader = ImageReader(url: image)
        let header = BigEndianData(Array(try reader.read([1024..<1536], length: 512)))
        guard try header.get16(0) == signature else { throw VolumeError.damaged }
        let blockSize = try header.get32(20), firstBlock = try header.get16(28) * 512
        guard blockSize > 0, blockSize % 512 == 0 else { throw VolumeError.damaged }

        func ranges(_ data: BigEndianData, at offset: Int) throws -> [Range<Int>] {
            try (0..<3).compactMap {
                let start = try data.get16(offset + $0 * 4), count = try data.get16(offset + $0 * 4 + 2)
                let position = firstBlock + start * blockSize
                return count == 0 ? nil : position..<position + count * blockSize
            }
        }

        // Files in more than three parts continue in the extents file
        struct ForkID: Hashable { var file: Int, isResources: Bool }
        var moreRanges: [ForkID: [(start: Int, ranges: [Range<Int>])]] = [:]
        func allRanges(_ first: [Range<Int>], of id: ForkID) -> [Range<Int>] {
            first + (moreRanges[id] ?? []).sorted { $0.start < $1.start }.flatMap(\.ranges)
        }
        let extentsSize = try header.get32(130)
        let extents = BigEndianData(Array(try reader.read(ranges(header, at: 134), length: extentsSize)))
        try BTree.forEachRecord(in: extents) { node, position, _ in
            let id = ForkID(file: try node.get32(position + 2), isResources: try node.get8(position + 1) != 0)
            moreRanges[id, default: []].append((try node.get16(position + 6), try ranges(node, at: position + 8)))
        }

        let catalogSize = try header.get32(146)
        let catalogRanges = allRanges(try ranges(header, at: 150), of: ForkID(file: catalogFile, isResources: false))
        let catalog = BigEndianData(Array(try reader.read(catalogRanges, length: catalogSize)))
        var children: [Int: [(id: Int, item: VolumeItem)]] = [:]
        try BTree.forEachRecord(in: catalog) { node, position, _ in
            let keyLength = try node.get8(position)
            guard keyLength > 0 else { return } // deleted
            let parent = try node.get32(position + 2), name = try node.getString(position + 6)
            let start = position + (keyLength + 2) & ~1
            switch try node.get8(start) {
            case 1:
                let id = try node.get32(start + 6)
                children[parent, default: []].append((id, VolumeItem(
                    name: name, finderInfo: try node.get(start + 22, 32), created: UInt32(try node.get32(start + 10)),
                    modified: UInt32(try node.get32(start + 14)), content: .folder([]))))
            case 2:
                let id = try node.get32(start + 20)
                let data = allRanges(try ranges(node, at: start + 74), of: ForkID(file: id, isResources: false))
                let resources = allRanges(try ranges(node, at: start + 86), of: ForkID(file: id, isResources: true))
                children[parent, default: []].append((id, VolumeItem(
                    name: name, finderInfo: try node.get(start + 4, 16) + node.get(start + 56, 16),
                    created: UInt32(try node.get32(start + 44)), modified: UInt32(try node.get32(start + 48)),
                    content: .file(data: reader.fork(data, length: try node.get32(start + 26)),
                                   resources: reader.fork(resources, length: try node.get32(start + 36))))))
            default:
                break
            }
        }
        func items(in folder: Int, depth: Int) throws -> [VolumeItem] {
            guard depth < 100 else { throw VolumeError.damaged }
            return try (children[folder] ?? []).map { id, item in
                var item = item
                if case .folder = item.content {
                    item.content = .folder(try items(in: id, depth: depth + 1))
                }
                return item
            }
        }
        guard children[1]?.count == 1 else { throw VolumeError.damaged } // the root folder
        return try items(in: rootFolder, depth: 0)
    }

    /// Whether the emulated Mac has unmounted the disk properly. Then all its changes are on the disk.
    static func isUnmounted(_ image: URL, headerLength: Int = 0) -> Bool {
        let start = headerLength + 1024
        guard let header = try? ImageReader(url: image).read([start..<start + 512], length: 512),
              let attributes = try? BigEndianData(Array(header)).get16(10) else { return false }
        return attributes & 0x0100 != 0
    }

    // MARK: B-tree

    private struct CatalogKey: Comparable {
        var parent: Int
        var name: MacString

        static func < (lhs: CatalogKey, rhs: CatalogKey) -> Bool {
            lhs.parent != rhs.parent ? lhs.parent < rhs.parent : lhs.name < rhs.name
        }

        /// In the index, all keys have the same length.
        func data(isIndex: Bool) -> BigEndianData {
            var data = BigEndianData()
            data.append8(isIndex ? 37 : 6 + name.bytes.count)
            data.append8(0)
            data.append32(parent)
            data.append8(name.bytes.count)
            data.append(name.bytes)
            data.pad(to: isIndex ? 38 : (data.count + 1) & ~1)
            return data
        }
    }

    /// The structure that Mac OS uses for the catalog and for the parts of fragmented files.
    private struct BTree {
        private(set) var data = BigEndianData()
        private static let mapNodeBits = 3952

        private struct Node {
            var type: Int
            var height: Int
            var records: [BigEndianData] = []
            var firstKey: CatalogKey?
            var used: Int { 14 + 2 + records.reduce(0) { $0 + $1.count + 2 } }
        }

        private static func leaves(_ records: [(key: CatalogKey, data: BigEndianData)]) -> [Node] {
            pack(records.map { record in
                var data = record.key.data(isIndex: false)
                data.append(record.data.bytes)
                return (record.key, data)
            }, type: 0xFF, height: 1)
        }

        private static func pack(_ records: [(CatalogKey, BigEndianData)], type: Int, height: Int) -> [Node] {
            var nodes: [Node] = []
            for (key, data) in records {
                if nodes.isEmpty || nodes[nodes.count - 1].used + data.count + 2 > nodeSize {
                    nodes.append(Node(type: type, height: height, firstKey: key))
                }
                nodes[nodes.count - 1].records.append(data)
            }
            return nodes
        }

        /// The approximate number of nodes for these records.
        static func nodeCount(_ records: [(key: CatalogKey, data: BigEndianData)]) -> Int {
            leaves(records).count * 5 / 4 + 4
        }

        init(records: [(key: CatalogKey, data: BigEndianData)], keyLength: Int, size: Int) {
            let nodeCount = size / nodeSize
            let mapNodeCount = max(0, nodeCount - 2048 + Self.mapNodeBits - 1) / Self.mapNodeBits
            var levels: [[Node]] = records.isEmpty ? [] : [Self.leaves(records)]
            var levelStarts = [1 + mapNodeCount]
            while let level = levels.last, level.count > 1 {
                let start = levelStarts[levels.count - 1]
                levelStarts.append(start + level.count)
                levels.append(Self.pack(level.enumerated().compactMap { index, node in
                    node.firstKey.map { key in
                        var data = key.data(isIndex: true)
                        data.append32(start + index)
                        return (key, data)
                    }
                }, type: 0, height: levels.count + 1))
            }
            let usedNodes = 1 + mapNodeCount + levels.reduce(0) { $0 + $1.count }

            var map = [UInt8](repeating: 0, count: (2048 + mapNodeCount * Self.mapNodeBits) / 8)
            for node in 0..<usedNodes {
                map[node / 8] |= 0x80 >> (node % 8)
            }

            var header = BigEndianData()
            header.append16(levels.count)
            header.append32(levels.isEmpty ? 0 : usedNodes - 1) // root
            header.append32(records.count)
            header.append32(levels.isEmpty ? 0 : levelStarts[0])
            header.append32(levels.isEmpty ? 0 : levelStarts[0] + levels[0].count - 1)
            header.append16(nodeSize)
            header.append16(keyLength)
            header.append32(nodeCount)
            header.append32(nodeCount - usedNodes)
            header.pad(to: 106)
            data.append(Self.node(type: 1, height: 0, next: mapNodeCount > 0 ? 1 : 0, previous: 0, records: [
                header, BigEndianData([UInt8](repeating: 0, count: 128)), BigEndianData(Array(map[0..<256])),
            ]).bytes)
            for index in 0..<mapNodeCount {
                let start = 256 + index * Self.mapNodeBits / 8
                data.append(Self.node(type: 2, height: 0, next: index + 1 < mapNodeCount ? index + 2 : 0, previous: index, records: [
                    BigEndianData(Array(map[start..<start + Self.mapNodeBits / 8])),
                ]).bytes)
            }
            for (level, start) in zip(levels, levelStarts) {
                for (index, node) in level.enumerated() {
                    data.append(Self.node(type: node.type, height: node.height,
                                          next: index + 1 < level.count ? start + index + 1 : 0,
                                          previous: index > 0 ? start + index - 1 : 0, records: node.records).bytes)
                }
            }
            data.pad(to: size)
        }

        private static func node(type: Int, height: Int, next: Int, previous: Int, records: [BigEndianData]) -> BigEndianData {
            var node = BigEndianData()
            node.append32(next)
            node.append32(previous)
            node.append8(type)
            node.append8(height)
            node.append16(records.count)
            node.append16(0)
            var offsets: [Int] = []
            for record in records {
                offsets.append(node.count)
                node.append(record.bytes)
            }
            offsets.append(node.count)
            node.pad(to: nodeSize)
            for (index, offset) in offsets.enumerated() {
                node.set16(offset, at: nodeSize - 2 * (index + 1))
            }
            return node
        }

        /// Calls the action with a node, and the position and end of a record in it.
        static func forEachRecord(in tree: BigEndianData, _ action: (BigEndianData, Int, Int) throws -> Void) throws {
            var number = try tree.get32(14 + 10)
            var remaining = tree.count / nodeSize
            while number != 0 {
                guard remaining > 0 else { throw VolumeError.damaged } // a loop
                remaining -= 1
                let node = BigEndianData(try tree.get(number * nodeSize, nodeSize))
                guard try node.get8(8) == 0xFF else { throw VolumeError.damaged }
                for index in 0..<(try node.get16(10)) {
                    let start = try node.get16(nodeSize - 2 * (index + 1)), end = try node.get16(nodeSize - 2 * (index + 2))
                    guard start >= 14, start < end, end <= nodeSize else { throw VolumeError.damaged }
                    try action(node, start, end)
                }
                number = try node.get32(0)
            }
        }
    }
}
