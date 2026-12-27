//
//  Emulator.swift
//  Mini vMac
//

import Foundation

/// Identifies a disk while the emulated Mac is running.
nonisolated struct DiskID: Hashable, Sendable {
    fileprivate let rawValue: Int32
}

protocol EmulatorDelegate: AnyObject {
    func emulatorDidStop(_ emulator: Emulator, result: EmulatorResult)
    func emulatorDidRestart(_ emulator: Emulator)
    func emulator(_ emulator: Emulator, disk: DiskID, event: EmulatorDiskEvent)
    func emulator(_ emulator: Emulator, didCopyText text: String)
    /// The text on the clipboard of this device, because a program in the emulated Mac asks for it. Some programs do so
    /// all the time; `isPasting` tells whether the text is really inserted.
    func emulator(_ emulator: Emulator, textForPasting isPasting: Bool) -> String?
}

/// Runs the emulated Mac in a thread of its own.
final class Emulator {
    struct Configuration: Equatable, Sendable {
        var model: MacModel
        var ramSize: Int
        var resolution: Resolution
        var bitsPerPixel: Int
        var rom: Data
    }

    enum DiskError: Error {
        case notReadable(URL)
        case inUse(URL)
    }

    weak var delegate: (any EmulatorDelegate)?
    private(set) var configuration: Configuration?
    private(set) var insertedDisks: [DiskID: URL] = [:]
    private var nextDisk: Int32 = 1
    private var stopHandlers: [CheckedContinuation<Void, Never>] = []

    var isRunning: Bool { configuration != nil }

    var speed = 0 {
        didSet { EmulatorSetSpeed(Int32(speed)) }
    }

    /// Reduces the load of this device while the emulated Mac only waits.
    var restsWhenIdle = true {
        didSet { EmulatorSetRestsWhenIdle(restsWhenIdle) }
    }

    func start(_ configuration: Configuration) {
        guard !isRunning else { return }
        self.configuration = configuration
        EmulatorPrepare()
        EmulatorSetSpeed(Int32(speed))

        let context = Context(emulator: self)
        let thread = Thread {
            let result = Self.run(configuration, context: context)
            DispatchQueue.main.async {
                context.emulator?.finish(result)
            }
        }
        thread.name = "Emulator"
        thread.qualityOfService = .userInteractive
        thread.stackSize = 4 << 20
        thread.start()
    }

    /// Returns when the emulated Mac has stopped and its disk images are closed.
    func stop() async {
        guard isRunning else { return }
        await withCheckedContinuation { continuation in
            stopHandlers.append(continuation)
            EmulatorStop()
        }
    }

    private func finish(_ result: EmulatorResult) {
        configuration = nil
        insertedDisks = [:]
        let handlers = stopHandlers
        stopHandlers = []
        delegate?.emulatorDidStop(self, result: result)
        handlers.forEach { $0.resume() }
    }

    func restart() {
        EmulatorReset()
    }

    /// Opens a disk image and inserts it. Images that cannot be changed are write protected in the emulated Mac.
    @discardableResult
    func insertDisk(at url: URL, isReadOnly: Bool = false) throws -> DiskID {
        let path = url.path(percentEncoded: false)
        var isWritable = !isReadOnly
        var file = isWritable ? open(path, O_RDWR | O_CLOEXEC) : -1
        if file < 0 {
            isWritable = false
            file = open(path, O_RDONLY | O_CLOEXEC)
        }
        guard file >= 0 else {
            throw DiskError.notReadable(url)
        }
        // Two systems writing to the same disk would destroy it
        guard flock(file, (isWritable ? LOCK_EX : LOCK_SH) | LOCK_NB) == 0 else {
            close(file)
            throw DiskError.inUse(url)
        }
        let disk = DiskID(rawValue: nextDisk)
        nextDisk += 1
        insertedDisks[disk] = url
        EmulatorInsertDisk(disk.rawValue, file, isWritable)
        return disk
    }

    /// Text for the clipboard of the emulated Mac.
    func setClipboard(_ text: String) {
        Self.macRomanData(for: text)?.withUnsafeBytes {
            if let bytes = $0.bindMemory(to: UInt8.self).baseAddress {
                EmulatorSetClipboard(bytes, $0.count)
            }
        }
    }

    func writeCount(of disk: DiskID) -> UInt64 {
        EmulatorDiskWriteCount(disk.rawValue)
    }

    fileprivate func handle(_ event: EmulatorDiskEvent, for disk: DiskID) {
        if event != .inserted {
            insertedDisks[disk] = nil
        }
        delegate?.emulator(self, disk: disk, event: event)
    }
}

// MARK: - Emulator thread

/// Connects the callbacks of the core, which are called in the thread of the emulated Mac, with the main thread.
private nonisolated final class Context: Sendable {
    @MainActor weak var emulator: Emulator?

    @MainActor init(emulator: Emulator) {
        self.emulator = emulator
    }

    static func from(_ pointer: UnsafeMutableRawPointer?) -> Context? {
        pointer.map { Unmanaged<Context>.fromOpaque($0).takeUnretainedValue() }
    }

    func perform(_ action: @escaping @MainActor (Emulator) -> Void) {
        DispatchQueue.main.async {
            if let emulator = self.emulator {
                action(emulator)
            }
        }
    }
}

private extension Emulator {
    /// Characters that the classic Mac OS does not have are replaced by similar ones or question marks.
    nonisolated static func macRomanData(for text: String) -> Data? {
        text.replacingOccurrences(of: "\r\n", with: "\r").replacingOccurrences(of: "\n", with: "\r")
            .data(using: .macOSRoman, allowLossyConversion: true)
    }

    nonisolated static func run(_ configuration: Configuration, context: Context) -> EmulatorResult {
        var core = EmulatorConfiguration()
        core.model = configuration.model.coreModel
        core.ramSize = UInt32(configuration.ramSize)
        core.screenWidth = UInt16(configuration.resolution.width)
        core.screenHeight = UInt16(configuration.resolution.height)
        core.bitsPerPixel = UInt8(configuration.bitsPerPixel)

        var callbacks = EmulatorCallbacks()
        callbacks.context = Unmanaged.passUnretained(context).toOpaque()
        callbacks.diskEvent = { pointer, disk, event in
            Context.from(pointer)?.perform { $0.handle(event, for: DiskID(rawValue: disk)) }
        }
        callbacks.restarted = { pointer in
            Context.from(pointer)?.perform { $0.delegate?.emulatorDidRestart($0) }
        }
        callbacks.copyText = { pointer, bytes, length in
            let text = String(data: Data(bytes: bytes, count: length), encoding: .macOSRoman) ?? ""
            Context.from(pointer)?.perform {
                $0.delegate?.emulator($0, didCopyText: text.replacingOccurrences(of: "\r", with: "\n"))
            }
        }
        callbacks.pasteText = { pointer, isPasting, length in
            guard let context = Context.from(pointer) else { return nil }
            // The main thread never waits for this one, so this cannot block both
            let text = DispatchQueue.main.sync { () -> String? in
                context.emulator.flatMap { $0.delegate?.emulator($0, textForPasting: isPasting) }
            }
            guard let data = text.flatMap({ Emulator.macRomanData(for: $0) }),
                let buffer = malloc(data.count + 1)?.assumingMemoryBound(to: UInt8.self) else { return nil }
            data.copyBytes(to: buffer, count: data.count)
            length.pointee = data.count
            return buffer
        }

        return withExtendedLifetime(context) {
            configuration.rom.withUnsafeBytes { rom in
                guard let base = rom.baseAddress else { return .invalidROM }
                return EmulatorRun(&core, base, rom.count, &callbacks)
            }
        }
    }
}
