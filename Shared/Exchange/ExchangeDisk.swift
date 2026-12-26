//
//  ExchangeDisk.swift
//  Mini vMac
//

import Foundation

/// A disk for the emulated Mac with the files of a folder on this device.
///
/// The disk is made from the folder each time it is inserted. Changes by the emulated Mac are copied back into the
/// folder while the disk is in use and when it is ejected. Changes in the folder appear on the disk when it is
/// inserted again.
actor ExchangeDisk {
    nonisolated let folder: URL
    nonisolated let image: URL
    private let trash: @Sendable (URL) throws -> Void
    private var entries: [[MacString]: Entry] = [:]

    /// A file or folder that is on the disk as well as in the folder.
    private struct Entry {
        var url: URL
        var isFolder: Bool
        var hostState: HostState?
        var diskState: DiskState
        /// Copied from the disk while it was in use, so the emulated Mac may not have finished writing the file
        var isProvisional = false
    }

    private struct HostState: Equatable {
        var size: Int
        var modified: Date?
    }

    private struct DiskState: Equatable {
        var dataLength = 0
        var resourceLength = 0
        var modified: UInt32 = 0
        var typeAndCreator: [UInt8] = []

        init(_ item: VolumeItem) {
            guard case .file(let data, let resources) = item.content else { return }
            dataLength = data.length
            resourceLength = resources.length
            modified = item.modified
            typeAndCreator = Array(item.typeAndCreator)
        }
    }

    init(folder: URL, image: URL,
         trash: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) {
        self.folder = folder
        self.image = image
        self.trash = trash
    }

    // MARK: Folder to disk

    /// Makes the disk and returns the names of the files that do not fit on it.
    func make(name: String, format: VolumeFormat) throws -> [String] {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        entries = [:]
        var skipped: [String] = []
        // A disk with MFS has 400 KB, and its catalog 6 KB
        var freeSpace = format == .mfs ? 391 << 10 : 1500 << 20
        var freeEntries = format == .mfs ? 72 : 20000
        let items = try items(in: folder, path: [], format: format, freeSpace: &freeSpace, freeEntries: &freeEntries,
                              skipped: &skipped)
        try format.write(items, name: MacString(fileName: name, maxLength: 27), to: image)
        return skipped
    }

    private func items(in directory: URL, path: [MacString], format: VolumeFormat, freeSpace: inout Int,
                       freeEntries: inout Int, skipped: inout [String]) throws -> [VolumeItem] {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isPackageKey, .fileSizeKey, .creationDateKey,
                                         .contentModificationDateKey]
        let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys),
                                                               options: .skipsHiddenFiles)
        var names: Set<MacString> = []
        var items: [VolumeItem] = []
        for url in urls.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let values = try? url.resourceValues(forKeys: keys) else { continue }
            let isFolder = values.isDirectory == true && values.isPackage != true
            guard isFolder || values.isRegularFile == true, !isFolder || format == .hfs else {
                skipped.append(url.lastPathComponent)
                continue
            }
            var name = MacString(fileName: url.lastPathComponent)
            var number = 2
            while names.contains(name) {
                name = MacString(fileName: url.lastPathComponent).numbered(number)
                number += 1
            }
            var item = VolumeItem(name: name, finderInfo: MacAttributes.finderInfo(of: url, isFolder: isFolder),
                                  created: values.creationDate.map(VolumeItem.macDate) ?? 0,
                                  modified: values.contentModificationDate.map(VolumeItem.macDate) ?? 0,
                                  content: .folder([]))
            let itemPath = path + [name]
            if !isFolder {
                let dataLength = values.fileSize ?? 0, resourceLength = MacAttributes.resourceLength(of: url)
                let block = format == .mfs ? 1024 : 512
                let space = (dataLength + block - 1) / block * block + (resourceLength + block - 1) / block * block
                guard space <= freeSpace, freeEntries > 0 else {
                    skipped.append(url.lastPathComponent)
                    continue
                }
                freeSpace -= space
                item.content = .file(
                    data: .init(length: dataLength) { try Data(contentsOf: url) },
                    resources: .init(length: resourceLength) { MacAttributes.resources(of: url) })
            } else if freeEntries <= 0 {
                skipped.append(url.lastPathComponent)
                continue
            }
            freeEntries -= 1
            names.insert(name)
            entries[itemPath] = Entry(url: url, isFolder: isFolder, hostState: Self.hostState(of: url), diskState: DiskState(item))
            if isFolder {
                item.content = .folder(try self.items(in: url, path: itemPath, format: format, freeSpace: &freeSpace,
                                                      freeEntries: &freeEntries, skipped: &skipped))
            }
            items.append(item)
        }
        return items
    }

    private static func hostState(of url: URL) -> HostState? {
        // Not from the cache of the URL
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false)) else { return nil }
        return HostState(size: attributes[.size] as? Int ?? 0, modified: attributes[.modificationDate] as? Date)
    }

    // MARK: Disk to folder

    enum Reason {
        /// The disk is still in use
        case written
        /// The disk was ejected, all changes are on it
        case ejected
        /// The emulated Mac was switched off without ejecting the disk
        case interrupted
    }

    /// Copies the changes on the disk into the folder.
    func copyChanges(_ reason: Reason) throws {
        guard let format = VolumeFormat.format(of: image) else { throw VolumeError.damaged }
        let items = try VolumeFormat.read(image)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var existing: Set<[MacString]> = []
        try copy(items, path: [], to: folder, reason: reason, existing: &existing)

        // Without a proper end, a missing file may just not be on the disk yet
        if reason == .ejected, format == .mfs || HFSVolume.isUnmounted(image) {
            trashDeletedItems(existing: existing)
        }
    }

    private func copy(_ items: [VolumeItem], path: [MacString], to directory: URL, reason: Reason,
                      existing: inout Set<[MacString]>) throws {
        for item in items {
            let itemPath = path + [item.name]
            if path.isEmpty, case .folder(let items) = item.content, item.name == MacString(fileName: "Desktop Folder") {
                // What lies on the desktop, belongs to the disk
                try copy(items, path: path, to: directory, reason: reason, existing: &existing)
                continue
            }
            existing.insert(itemPath)
            if item.isInvisible {
                continue // files of the Finder
            }
            switch item.content {
            case .folder(let items):
                let url: URL
                if let entry = entries[itemPath], entry.isFolder {
                    url = entry.url
                } else {
                    url = availableURL(for: item.name.fileName, in: directory, suffix: nil)
                }
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                entries[itemPath] = Entry(url: url, isFolder: true, hostState: nil, diskState: DiskState(item))
                try copy(items, path: itemPath, to: url, reason: reason, existing: &existing)
            case .file(let data, let resources):
                try copyFile(item, data: data, resources: resources, path: itemPath, to: directory, reason: reason)
            }
        }
    }

    private func copyFile(_ item: VolumeItem, data: VolumeItem.Fork, resources: VolumeItem.Fork, path: [MacString],
                          to directory: URL, reason: Reason) throws {
        let entry = entries[path].flatMap { $0.isFolder ? nil : $0 }
        let state = DiskState(item)
        if let entry, entry.diskState == state, !(entry.isProvisional && reason != .written) {
            return
        }
        let contents = try data.read(), resourceContents = try resources.read()
        var url: URL
        if let entry {
            url = entry.url
            let currentState = Self.hostState(of: url)
            if currentState != entry.hostState, currentState != nil {
                // Changed on both sides: keep both files
                url = availableURL(for: url.lastPathComponent, in: directory, suffix: "Mini vMac")
            } else if entry.isProvisional, entry.diskState == state, (try? Data(contentsOf: url)) == contents,
                      MacAttributes.resources(of: url) == resourceContents {
                entries[path]?.isProvisional = false
                return
            }
        } else {
            url = availableURL(for: item.name.fileName, in: directory, suffix: nil)
        }

        // Replaces the file only when the new one is complete
        let temporary = directory.appending(path: ".\(UUID().uuidString)")
        do {
            try contents.write(to: temporary)
            MacAttributes.set(finderInfo: item.finderInfo, resources: resourceContents, of: temporary)
            var attributes: [FileAttributeKey: Any] = [:]
            attributes[.creationDate] = VolumeItem.date(item.created)
            attributes[.modificationDate] = VolumeItem.date(item.modified)
            try? FileManager.default.setAttributes(attributes, ofItemAtPath: temporary.path(percentEncoded: false))
            guard rename(temporary.path(percentEncoded: false), url.path(percentEncoded: false)) == 0 else {
                throw CocoaError(.fileWriteUnknown)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        entries[path] = Entry(url: url, isFolder: false, hostState: Self.hostState(of: url), diskState: state,
                              isProvisional: reason == .written)
    }

    private func availableURL(for name: String, in directory: URL, suffix: String?) -> URL {
        let file = directory.appending(path: name)
        let base = file.deletingPathExtension().lastPathComponent
        let fileExtension = file.pathExtension.isEmpty ? "" : "." + file.pathExtension
        var candidate = suffix.map { directory.appending(path: "\(base) (\($0))\(fileExtension)") } ?? file
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            let addition = suffix.map { "(\($0) \(number))" } ?? "\(number)"
            candidate = directory.appending(path: "\(base) \(addition)\(fileExtension)")
            number += 1
        }
        return candidate
    }

    /// Moves files to the Trash that the emulated Mac has deleted, unless they were changed in the folder.
    private func trashDeletedItems(existing: Set<[MacString]>) {
        // The contents of a folder before the folder
        for (path, entry) in entries.sorted(by: { $0.key.count > $1.key.count }) where !existing.contains(path) {
            entries[path] = nil
            if entry.isFolder {
                let contents = try? FileManager.default.contentsOfDirectory(atPath: entry.url.path(percentEncoded: false))
                guard let contents, contents.allSatisfy({ $0 == ".DS_Store" }) else { continue }
            } else if Self.hostState(of: entry.url) != entry.hostState {
                continue
            }
            try? trash(entry.url)
        }
    }
}

// MARK: - Attributes of Mac files

/// The Finder information and resources of files, which macOS keeps in extended attributes.
private nonisolated enum MacAttributes {
    static func finderInfo(of url: URL, isFolder: Bool) -> [UInt8] {
        var info = [UInt8](attribute("com.apple.FinderInfo", of: url).prefix(32))
        info += [UInt8](repeating: 0, count: 32 - info.count)
        if !isFolder, info[0..<8].allSatisfy({ $0 == 0 }) {
            info.replaceSubrange(0..<8, with: typeAndCreator(forExtension: url.pathExtension.lowercased()).utf8)
        }
        // Without the location and the flags that belong to it, so that the Finder arranges the icons. Only the
        // flags for stationery, a custom icon, a bundle and an alias are useful on the disk.
        info[8] &= isFolder ? 0x04 : 0xAC
        info[9] &= 0x80
        info.replaceSubrange(10..<16, with: repeatElement(0, count: 6))
        info.replaceSubrange(16..<32, with: repeatElement(0, count: 16))
        return info
    }

    static func resourceLength(of url: URL) -> Int {
        max(0, getxattr(url.path(percentEncoded: false), XATTR_RESOURCEFORK_NAME, nil, 0, 0, 0))
    }

    static func resources(of url: URL) -> Data {
        attribute(XATTR_RESOURCEFORK_NAME, of: url)
    }

    static func set(finderInfo: [UInt8], resources: Data, of url: URL) {
        let path = url.path(percentEncoded: false)
        // Type, creator and flags, but neither the location nor the mark that the Finder has seen the file
        var info = Array(finderInfo[0..<10])
        info[8] &= 0xFE
        info += [UInt8](repeating: 0, count: 22)
        setxattr(path, XATTR_FINDERINFO_NAME, info, info.count, 0, 0)
        if !resources.isEmpty {
            _ = resources.withUnsafeBytes { setxattr(path, XATTR_RESOURCEFORK_NAME, $0.baseAddress, $0.count, 0, 0) }
        }
    }

    private static func attribute(_ name: String, of url: URL) -> Data {
        let path = url.path(percentEncoded: false)
        let length = getxattr(path, name, nil, 0, 0, 0)
        guard length > 0 else { return Data() }
        var data = Data(count: length)
        let count = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, length, 0, 0) }
        return data.prefix(max(0, count))
    }

    private static func typeAndCreator(forExtension fileExtension: String) -> String {
        switch fileExtension {
        case "txt", "text", "md", "c", "h", "p", "pas", "csv", "html", "hqx": "TEXTttxt"
        case "sit": "SIT!SIT!"
        case "sea": "APPLaust"
        case "cpt": "PACTCPCT"
        case "pict", "pct": "PICTttxt"
        case "gif": "GIFfogle"
        case "jpg", "jpeg": "JPEGogle"
        case "tif", "tiff": "TIFFogle"
        case "pntg", "mac": "PNTGMPNT"
        case "img", "image", "dsk": "dImgdCpy"
        default: "BINA????"
        }
    }
}
