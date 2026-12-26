//
//  DataFolder.swift
//  Mini vMac
//

import Foundation

/// The folder with the ROMs and disk images of the app.
nonisolated enum DataFolder {
    #if os(macOS)
    static let url = URL.applicationSupportDirectory.appending(path: "Mini vMac", directoryHint: .isDirectory)
    #else
    static let url = URL.documentsDirectory
    #endif

    static func create() throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Paths inside the data folder are stored relative to it, so that they stay valid if the folder moves.
    static func storedPath(for file: URL) -> String {
        let folder = url.standardizedFileURL.path(percentEncoded: false)
        let path = file.standardizedFileURL.path(percentEncoded: false)
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
    }

    static func url(forStoredPath path: String) -> URL {
        path.hasPrefix("/") ? URL(filePath: path) : url.appending(path: path)
    }

    static func contains(_ file: URL) -> Bool {
        !storedPath(for: file).hasPrefix("/")
    }

    /// A file name that does not exist in the data folder yet.
    static func availableURL(for name: String) -> URL {
        var candidate = url.appending(path: name)
        let base = candidate.deletingPathExtension().lastPathComponent
        let suffix = candidate.pathExtension.isEmpty ? "" : "." + candidate.pathExtension
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = url.appending(path: "\(base) \(number)\(suffix)")
            number += 1
        }
        return candidate
    }
}
