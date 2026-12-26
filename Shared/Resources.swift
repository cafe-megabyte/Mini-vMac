//
//  Resources.swift
//  Mini vMac
//

import Foundation

/// Finds or downloads the ROM and the startup disk of a model.
final class Resources {
    enum ResourceError: LocalizedError {
        case server(Int)
        case unusableArchive

        var errorDescription: String? {
            switch self {
            case .server(let status):
                String(localized: "The server answered with the error \(status).",
                       comment: "Download error. The number is an HTTP status code such as 404.")
            case .unusableArchive:
                String(localized: "The downloaded archive is damaged or does not contain the expected file.")
            }
        }
    }

    enum Kind {
        case roms
        case startupDisk(MacModel)

        var fileName: String {
            switch self {
            case .roms: "Mini vMac ROMs"
            case .startupDisk(.mac128K): "System 1.img"
            case .startupDisk: "System 6.0.7.img"
            }
        }

        fileprivate var address: String {
            switch self {
            case .roms: ROMS_URL
            case .startupDisk(.mac128K): SYSTEM_1_URL
            case .startupDisk: SYSTEM_6_URL
            }
        }

        var url: URL? { address.isEmpty ? nil : URL(string: address) }
    }

    private let settings: AppSettings

    init(settings: AppSettings = .shared) {
        self.settings = settings
    }

    // MARK: Files that exist already

    /// Uses files in the data folder for everything that is not set up yet. Returns what is still missing.
    func configureExistingFiles(for model: MacModel) -> [Kind] {
        var missing: [Kind] = []
        if !hasROM(for: model) {
            configureROMs(in: DataFolder.url)
            if !hasROM(for: model) {
                missing.append(.roms)
            }
        }
        if settings[model].disks == nil {
            let kind = Kind.startupDisk(model)
            let image = DataFolder.url.appending(path: kind.fileName)
            if FileManager.default.fileExists(atPath: image.path(percentEncoded: false)) {
                settings[model].disks = [DiskImage(url: image)]
            } else {
                missing.append(kind)
            }
        }
        return missing
    }

    func hasROM(for model: MacModel) -> Bool {
        rom(for: model) != nil
    }

    func rom(for model: MacModel) -> Data? {
        guard let url = settings[model].romURL, let data = try? Data(contentsOf: url), model.accepts(rom: data) else {
            return nil
        }
        return data
    }

    private func configureROMs(in folder: URL) {
        let sizes = Set(MacModel.allCases.map(\.romSize))
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey],
                                                                  options: .skipsHiddenFiles)) ?? []
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, sizes.contains(size),
                  let data = try? Data(contentsOf: file), let model = MacModel.model(forROM: data),
                  !hasROM(for: model) else { continue }
            settings[model].romPath = DataFolder.storedPath(for: file)
        }
    }

    // MARK: Download

    /// Downloads and unpacks a file, and uses it for all models without one.
    func download(_ kind: Kind, progress: @escaping @MainActor (_ received: Int64, _ expected: Int64) -> Void) async throws {
        guard let url = kind.url else { return }
        try DataFolder.create()
        let archive = DataFolder.url.appending(path: ".\(UUID().uuidString).download")
        defer { try? FileManager.default.removeItem(at: archive) }
        try await Downloader(progress: progress).download(url, to: archive)

        let folder = DataFolder.url
        switch kind {
        case .roms:
            try await Self.extractROMs(from: archive, to: folder)
            configureROMs(in: folder)
        case .startupDisk:
            let image = folder.appending(path: kind.fileName)
            try await Self.extractImage(from: archive, to: image)
            for model in MacModel.allCases where settings[model].disks == nil && Kind.startupDisk(model).fileName == kind.fileName {
                settings[model].disks = [DiskImage(url: image)]
            }
        }
    }

    @concurrent
    private nonisolated static func extractROMs(from archive: URL, to folder: URL) async throws {
        let zip = try ZipArchive(url: archive)
        let sizes = Set(MacModel.allCases.map { UInt64($0.romSize) })
        let entries = zip.entries.filter { sizes.contains($0.size) }
        guard !entries.isEmpty else {
            throw ResourceError.unusableArchive
        }
        for entry in entries {
            try extract(entry, of: zip, to: folder.appending(path: entry.name))
        }
    }

    @concurrent
    private nonisolated static func extractImage(from archive: URL, to image: URL) async throws {
        let zip = try ZipArchive(url: archive)
        guard let entry = zip.entries.max(by: { $0.size < $1.size }) else {
            throw ResourceError.unusableArchive
        }
        try extract(entry, of: zip, to: image)
    }

    private nonisolated static func extract(_ entry: ZipArchive.Entry, of zip: ZipArchive, to destination: URL) throws {
        // Never replaces a file of the user
        guard !FileManager.default.fileExists(atPath: destination.path(percentEncoded: false)) else { return }
        let temporary = destination.deletingLastPathComponent().appending(path: ".\(UUID().uuidString).download")
        do {
            try zip.extract(entry, to: temporary)
            try FileManager.default.moveItem(at: temporary, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error is ZipArchive.ZipError ? ResourceError.unusableArchive : error
        }
    }
}

/// Downloads a file with progress. Cancelling the task cancels the download.
private nonisolated final class Downloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let progress: @MainActor (Int64, Int64) -> Void
    private var destination: URL?
    private var continuation: CheckedContinuation<Void, any Error>?
    private var moveError: (any Error)?

    init(progress: @escaping @MainActor (Int64, Int64) -> Void) {
        self.progress = progress
    }

    func download(_ url: URL, to destination: URL) async throws {
        self.destination = destination
        // All callbacks arrive one after the other in the queue of the session
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: url)
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let progress = progress
        DispatchQueue.main.async {
            progress(totalBytesWritten, totalBytesExpectedToWrite)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 200
        do {
            guard (200..<300).contains(status) else {
                throw Resources.ResourceError.server(status)
            }
            if let destination {
                try FileManager.default.moveItem(at: location, to: destination)
            }
        } catch {
            moveError = error
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        if let error = error ?? moveError {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume()
        }
        continuation = nil
    }
}
