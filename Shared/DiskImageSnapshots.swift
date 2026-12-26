//
//  DiskImageSnapshots.swift
//  Mini vMac
//

import CryptoKit
import Foundation

/// Keeps a copy of each disk image as it was before its first use, so that it can be restored later.
///
/// The copies are clones that share their storage with the image until it is changed. On volumes without this
/// feature there are no snapshots, because a copy would take twice the space.
nonisolated struct DiskImageSnapshots: Sendable {
    let folder: URL

    static let standard = DiskImageSnapshots(folder: DataFolder.url.appending(path: "Disk Image Snapshots",
                                                                             directoryHint: .isDirectory))

    func snapshotURL(for image: URL) -> URL {
        let path = DataFolder.storedPath(for: image)
        guard path.contains("/") else {
            return folder.appending(path: path)
        }
        // Images with the same name in different folders
        let hash = SHA256.hash(data: Data(path.utf8)).prefix(4).map { String(format: "%02x", $0) }.joined()
        let name = image.deletingPathExtension().lastPathComponent
        let suffix = image.pathExtension.isEmpty ? "" : "." + image.pathExtension
        return folder.appending(path: "\(name) (\(hash))\(suffix)")
    }

    func hasSnapshot(of image: URL) -> Bool {
        FileManager.default.fileExists(atPath: snapshotURL(for: image).path(percentEncoded: false))
    }

    /// Creates the snapshot unless there is one already. Returns whether there is one now.
    @discardableResult
    func createSnapshot(of image: URL) -> Bool {
        if hasSnapshot(of: image) {
            return true
        }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try clone(image, to: snapshotURL(for: image))
            return true
        } catch {
            return false
        }
    }

    /// Replaces the image with its snapshot. The emulated Mac must not use the image at this time.
    func restoreSnapshot(of image: URL) throws {
        let temporary = image.deletingLastPathComponent()
            .appending(path: ".\(image.lastPathComponent).\(UUID().uuidString)")
        do {
            try clone(snapshotURL(for: image), to: temporary)
            if rename(temporary.path(percentEncoded: false), image.path(percentEncoded: false)) != 0 {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(.init(rawValue: errno) ?? .EIO)])
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    private func clone(_ source: URL, to destination: URL) throws {
        let flags = copyfile_flags_t(COPYFILE_CLONE_FORCE)
        if copyfile(source.path(percentEncoded: false), destination.path(percentEncoded: false), nil, flags) != 0 {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSUnderlyingErrorKey: POSIXError(.init(rawValue: errno) ?? .EIO)])
        }
    }
}
