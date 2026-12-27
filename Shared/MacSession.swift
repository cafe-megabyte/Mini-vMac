//
//  MacSession.swift
//  Mini vMac
//

import Foundation

protocol MacSessionDelegate: AnyObject {
    func sessionStateDidChange(_ session: MacSession)
    /// The emulated Mac has switched itself off.
    func sessionDidPowerOff(_ session: MacSession)
    func session(_ session: MacSession, didFailWith title: String, message: String)
    /// The resolution for a screen that is as large as the window.
    func sessionResolutionForWindow(_ session: MacSession, model: MacModel, bitsPerPixel: Int) -> Resolution
    func session(_ session: MacSession, didCopyText text: String)
    func session(_ session: MacSession, textForPasting isPasting: Bool) -> String?
}

/// Starts and stops the emulated Mac with the current settings and takes care of its disks.
final class MacSession: EmulatorDelegate {
    private let settings: AppSettings
    private let resources: Resources
    private let emulator = Emulator()
    private let sound = SoundOutput()
    private let snapshots = DiskImageSnapshots.standard
    private var configuredDisks: [DiskID: DiskImage] = [:]
    private var otherDisks: Set<DiskID> = []
    private var exchange: Exchange?
    private var isStarting = false
    private var isStopping = false

    /// The exchange disk while it is in use
    private struct Exchange {
        let disk: ExchangeDisk
        var id: DiskID?
        var timer: Timer?
        var writeCount: UInt64 = 0
        var copiedWriteCount: UInt64 = 0
        /// The copying of changes, one after the other
        var task: Task<Void, Never>?
    }
    private(set) var model: MacModel?

    weak var delegate: (any MacSessionDelegate)?

    init(settings: AppSettings = .shared) {
        self.settings = settings
        resources = Resources(settings: settings)
        emulator.delegate = self
        NotificationCenter.default.addObserver(self, selector: #selector(settingsDidChange),
                                               name: AppSettings.didChangeNotification, object: settings)
    }

    var isRunning: Bool { emulator.isRunning }
    var resolution: Resolution? { emulator.configuration?.resolution }

    /// Whether switching off now could damage a disk or lose work. Mac OS unmounts all disks when it is shut down.
    var needsShutDown: Bool {
        emulator.insertedDisks.contains { disk, url in
            configuredDisks[disk]?.isReadOnly != true && VolumeFormat.isInUse(url)
        }
    }

    @objc private func settingsDidChange() {
        // These apply immediately
        if let model {
            emulator.speed = settings[model].speed
        }
        emulator.restsWhenIdle = settings.restsWhenIdle
        sound.isPlaying = isRunning && settings.isSoundOn
    }

    // MARK: Start and stop

    func start() async {
        await start(settings.model)
    }

    /// The current settings of a model. Returns nil if there is no ROM.
    private func configuration(for model: MacModel) -> Emulator.Configuration? {
        guard let rom = resources.rom(for: model) else { return nil }
        let machine = settings[model]
        let resolution = machine.resolution
            ?? delegate?.sessionResolutionForWindow(self, model: model, bitsPerPixel: machine.bitsPerPixel)
            ?? model.standardResolution
        return .init(model: model, ramSize: machine.ramSize, resolution: resolution,
                     bitsPerPixel: machine.bitsPerPixel, rom: rom)
    }

    private func start(_ model: MacModel) async {
        guard !isRunning, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        let machine = settings[model]
        guard resources.hasROM(for: model) else {
            delegate?.session(self, didFailWith: String(localized: "There is no ROM for the \(model.name).",
                                                        comment: "The argument is a product name such as Macintosh Plus."),
                              message: String(localized: "Choose a ROM file in the settings."))
            return
        }
        for disk in machine.disks ?? [] where disk.exists && !disk.isReadOnly {
            snapshots.createSnapshot(of: disk.url)
        }

        self.model = model
        if settings.usesExchangeDisk {
            await makeExchangeDisk()
        }
        // Only now, because the size of the window may have changed in the meantime
        guard let configuration = configuration(for: model) else {
            self.model = nil
            return
        }
        emulator.speed = machine.speed
        emulator.restsWhenIdle = settings.restsWhenIdle
        emulator.start(configuration)
        insertConfiguredDisks()
        insertPreparedExchangeDisk()
        sound.isPlaying = settings.isSoundOn
        delegate?.sessionStateDidChange(self)
    }

    /// Returns when the disk images are closed and the changes on the exchange disk are in its folder.
    func stop() async {
        isStopping = true
        await emulator.stop()
        await exchange?.task?.value
        isStopping = false
    }

    private func restart(_ model: MacModel) async {
        await stop()
        await start(model)
    }

    /// Inserts the disks of the settings, except for those that are in a drive already.
    private func insertConfiguredDisks() {
        guard let model else { return }
        let disks = (settings[model].disks ?? []).prefix(model.driveCount)
        for disk in disks where !configuredDisks.values.contains(where: { $0.path == disk.path }) {
            insert(disk.url, isReadOnly: disk.isReadOnly) {
                self.configuredDisks[$0] = disk
            }
        }
    }

    private func insert(_ url: URL, isReadOnly: Bool, completion: (DiskID) -> Void) {
        do {
            completion(try emulator.insertDisk(at: url, isReadOnly: isReadOnly))
        } catch {
            let name = url.lastPathComponent
            let title = String(localized: "The disk image “\(name)” cannot be used.")
            let message = switch error {
            case Emulator.DiskError.inUse:
                String(localized: "It is already in use by an emulated Mac.")
            default:
                String(localized: "The file does not exist or cannot be read.")
            }
            delegate?.session(self, didFailWith: title, message: message)
        }
    }

    // MARK: Disks

    var canInsertDisk: Bool {
        guard let model else { return false }
        return emulator.insertedDisks.count < model.driveCount
    }

    /// Inserts a disk image until it is ejected, without adding it to the settings.
    func insertDisk(at url: URL) {
        guard isRunning else { return }
        insert(url, isReadOnly: false) {
            otherDisks.insert($0)
        }
    }

    func hasSnapshot(of image: URL) -> Bool {
        snapshots.hasSnapshot(of: image)
    }

    /// Returns a disk image to its state before the first use. Restarts the emulated Mac if it is running.
    func restoreSnapshot(of image: URL) async {
        let wasRunning = isRunning
        await stop()
        do {
            try snapshots.restoreSnapshot(of: image)
        } catch {
            delegate?.session(self, didFailWith: String(localized: "The disk image could not be restored."),
                              message: error.localizedDescription)
        }
        if wasRunning {
            await start()
        }
    }

    // MARK: Exchange disk

    var canInsertExchangeDisk: Bool { canInsertDisk && exchange?.id == nil }

    /// Inserts a new exchange disk with the current files of the folder.
    func insertExchangeDisk() async {
        guard canInsertExchangeDisk else { return }
        await makeExchangeDisk()
        insertPreparedExchangeDisk()
    }

    private func makeExchangeDisk() async {
        guard let model else { return }
        await exchange?.task?.value
        guard exchange?.id == nil else { return }
        // Systems that start from a disk with MFS may not know HFS
        var format = VolumeFormat.hfs
        if let image = settings[model].disks?.first?.url,
           (VolumeFormat.format(of: image) ?? VolumeFormat.format(of: image, headerLength: 84)) == .mfs {
            format = .mfs
        }
        let disk = ExchangeDisk(folder: settings.exchangeFolder, image: FileManager.default.temporaryDirectory.appending(path: "Exchange \(UUID().uuidString).img"))
        do {
            let skipped = try await disk.make(name: String(localized: "Exchange", comment: "Name of the exchange disk"),
                                              format: format)
            exchange = Exchange(disk: disk)
            // Not again at each start
            if settings.replaceSkippedExchangeFiles(with: skipped), !skipped.isEmpty {
                let names = skipped.prefix(10).map { "“\($0)”" } + (skipped.count > 10 ? ["…"] : [])
                delegate?.session(self, didFailWith: String(localized: "Some files are not on the exchange disk."),
                                  message: format == .mfs
                                      ? String(localized: "This disk has only 400 KB and no folders: \(names.formatted(.list(type: .and)))")
                                      : String(localized: "They are too large or not suitable: \(names.formatted(.list(type: .and)))"))
            }
        } catch {
            exchange = nil
            delegate?.session(self, didFailWith: String(localized: "The exchange disk could not be created."),
                              message: error.localizedDescription)
        }
    }

    private func insertPreparedExchangeDisk() {
        guard let disk = exchange?.disk, exchange?.id == nil, canInsertDisk else { return }
        insert(disk.image, isReadOnly: false) {
            exchange?.id = $0
        }
        exchange?.timer = .scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkExchangeDisk()
            }
        }
    }

    /// Copies changes when the emulated Mac has stopped writing for a moment.
    private func checkExchangeDisk() {
        guard let exchange, let id = exchange.id else { return }
        let count = emulator.writeCount(of: id)
        if count != exchange.writeCount {
            self.exchange?.writeCount = count
        } else if count != exchange.copiedWriteCount {
            self.exchange?.copiedWriteCount = count
            copyExchangeDisk(.written)
        }
    }

    private func exchangeDiskWasEjected() {
        guard let exchange else { return }
        exchange.timer?.invalidate()
        self.exchange?.id = nil
        copyExchangeDisk(isStopping ? .interrupted : .ejected)
    }

    private func copyExchangeDisk(_ reason: ExchangeDisk.Reason) {
        guard let exchange else { return }
        let previous = exchange.task
        self.exchange?.task = Task {
            await previous?.value
            do {
                try await exchange.disk.copyChanges(reason)
            } catch where reason == .written {
                // The disk may be incomplete for a moment. The changes are copied later.
            } catch {
                delegate?.session(self, didFailWith: String(localized: "The changes on the exchange disk could not be copied."),
                                  message: error.localizedDescription)
                return
            }
            if reason != .written {
                try? FileManager.default.removeItem(at: exchange.disk.image)
            }
        }
    }

    // MARK: Emulator

    func emulatorDidStop(_ emulator: Emulator, result: EmulatorResult) {
        sound.isPlaying = false
        configuredDisks = [:]
        otherDisks = []
        model = nil
        if exchange?.id != nil {
            exchangeDiskWasEjected()
        }
        delegate?.sessionStateDidChange(self)
        switch result {
        case .poweredOff:
            delegate?.sessionDidPowerOff(self)
        case .stopped:
            break
        default:
            delegate?.session(self, didFailWith: String(localized: "The emulated Mac could not be started."),
                              message: String(localized: "Check the settings."))
        }
    }

    func emulatorDidRestart(_ emulator: Emulator) {
        guard !isStopping else { return }
        // The core cannot change the resolution or the memory while it is running. Mac OS has just been shut down, so
        // this is the moment to start it again with the current settings.
        if let model, let configuration = configuration(for: model), configuration != emulator.configuration {
            Task { await restart(model) }
            return
        }
        insertConfiguredDisks()
        if settings.usesExchangeDisk {
            Task { await insertExchangeDisk() }
        }
    }

    func emulator(_ emulator: Emulator, disk: DiskID, event: EmulatorDiskEvent) {
        guard event != .inserted else { return }
        if event == .noFreeDrive, otherDisks.contains(disk) {
            delegate?.session(self, didFailWith: String(localized: "All drives of the emulated Mac are in use."),
                              message: String(localized: "Eject a disk first."))
        }
        if disk == exchange?.id {
            exchangeDiskWasEjected()
        }
        configuredDisks[disk] = nil
        otherDisks.remove(disk)
    }

    func emulator(_ emulator: Emulator, didCopyText text: String) {
        delegate?.session(self, didCopyText: text)
    }

    func emulator(_ emulator: Emulator, textForPasting isPasting: Bool) -> String? {
        delegate?.session(self, textForPasting: isPasting)
    }

    /// Text for the clipboard of the emulated Mac. Call it before the keys for Paste.
    func setClipboard(_ text: String) {
        emulator.setClipboard(text)
    }
}
