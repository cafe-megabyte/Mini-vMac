//
//  AppSettings.swift
//  Mini vMac
//

import Foundation

/// A disk image in the list of a model. The first one is the startup disk.
nonisolated struct DiskImage: Codable, Hashable, Sendable {
    /// See DataFolder.storedPath
    var path: String
    var isReadOnly = false

    init(url: URL, isReadOnly: Bool = false) {
        path = DataFolder.storedPath(for: url)
        self.isReadOnly = isReadOnly
    }

    var url: URL { DataFolder.url(forStoredPath: path) }
    var name: String { url.lastPathComponent }
    var exists: Bool { FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) }
}

/// How the emulated screen is enlarged.
nonisolated enum ScalingMode: String, Sendable {
    case sharp
    /// Leaves an edge black if the size does not fit
    case wholeMultiples
    case smooth
}

/// The settings of one model. They apply at the next start of the emulated Mac.
nonisolated struct MachineSettings: Codable, Equatable, Sendable {
    var ramSize: Int
    var romPath: String?
    /// nil: not set up yet, see Resources
    var disks: [DiskImage]?
    /// nil: as large as the window when the emulated Mac starts
    var resolution: Resolution?
    var bitsPerPixel: Int
    /// As in the emulator core: 2 to the power of the value, -1 is unlimited. Applies immediately.
    var speed: Int

    init(model: MacModel) {
        let sizes = model.ramSizes
        // More memory is only useful for the newer systems; the 128K is meant to be the original one.
        ramSize = (model == .mac128K ? sizes.first : sizes.last) ?? 0
        resolution = model.standardResolution
        bitsPerPixel = model.hasColor ? 8 : 1
        // The 128K is meant to feel like the original one, the others are as fast as this Mac allows.
        speed = model == .mac128K ? 0 : -1
    }

    var romURL: URL? { romPath.map(DataFolder.url(forStoredPath:)) }

    /// Replaces values the model does not support, for example from a newer version of the app.
    func validated(for model: MacModel) -> MachineSettings {
        var settings = self
        let defaults = MachineSettings(model: model)
        if !model.ramSizes.contains(ramSize) {
            settings.ramSize = defaults.ramSize
        }
        if !(model.hasColor ? AppSettings.colorDepths : [1]).contains(bitsPerPixel) {
            settings.bitsPerPixel = defaults.bitsPerPixel
        }
        if !AppSettings.speeds.contains(speed) {
            settings.speed = defaults.speed
        }
        if let resolution, !model.supports(resolution, bitsPerPixel: settings.bitsPerPixel) {
            settings.resolution = defaults.resolution
        }
        return settings
    }
}

/// All settings of the app, stored in the user defaults.
final class AppSettings {
    static let shared = AppSettings(defaults: .standard)
    static let didChangeNotification = Notification.Name("AppSettingsDidChange")

    nonisolated static let colorDepths = [1, 2, 4, 8, 16, 32]
    nonisolated static let speeds = [0, 1, 2, 3, 4, 5, -1]

    private enum Key {
        static let model = "model"
        static let machines = "machines"
        static let isSoundOn = "sound"
        static let restsWhenIdle = "restWhenIdle"
        static let pixelSize = "pixelSize"
        static let scaling = "scaling"
        static let startsInFullScreen = "fullScreen"
        static let capturesMouse = "captureMouseInFullScreen"
        static let capturesSystemShortcuts = "captureSystemShortcuts"
        static let usesExchangeDisk = "exchangeDisk"
        static let exchangeFolder = "exchangeFolder"
        static let skippedExchangeFiles = "skippedExchangeFiles"
    }

    private let defaults: UserDefaults
    private var machines: [MacModel: MachineSettings] = [:]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        defaults.register(defaults: [
            Key.model: MacModel.plus.rawValue,
            Key.isSoundOn: true,
            Key.restsWhenIdle: true,
            Key.capturesMouse: true,
            Key.usesExchangeDisk: true,
        ])
        for model in MacModel.allCases {
            machines[model] = Self.load(model, from: defaults)?.validated(for: model) ?? MachineSettings(model: model)
        }
    }

    private static func load(_ model: MacModel, from defaults: UserDefaults) -> MachineSettings? {
        guard let data = defaults.dictionary(forKey: Key.machines)?[model.rawValue] as? Data else { return nil }
        return try? JSONDecoder().decode(MachineSettings.self, from: data)
    }

    private func set(_ value: Any?, forKey key: String) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    var model: MacModel {
        get { defaults.string(forKey: Key.model).flatMap(MacModel.init) ?? .plus }
        set { set(newValue.rawValue, forKey: Key.model) }
    }

    /// The settings of a model.
    subscript(model: MacModel) -> MachineSettings {
        get { machines[model] ?? MachineSettings(model: model) }
        set {
            let value = newValue.validated(for: model)
            guard value != machines[model] else { return }
            machines[model] = value
            var stored = defaults.dictionary(forKey: Key.machines) ?? [:]
            stored[model.rawValue] = try? JSONEncoder().encode(value)
            set(stored, forKey: Key.machines)
        }
    }

    /// The settings of the selected model.
    var machine: MachineSettings {
        get { self[model] }
        set { self[model] = newValue }
    }

    var isSoundOn: Bool {
        get { defaults.bool(forKey: Key.isSoundOn) }
        set { set(newValue, forKey: Key.isSoundOn) }
    }

    /// Whether the emulated Mac needs less of the processor while it only waits. Applies immediately.
    var restsWhenIdle: Bool {
        get { defaults.bool(forKey: Key.restsWhenIdle) }
        set { set(newValue, forKey: Key.restsWhenIdle) }
    }

    /// Pixels of the real screen per emulated pixel if the resolution follows the window; 0 is automatic.
    var pixelSize: Int {
        get { max(0, min(defaults.integer(forKey: Key.pixelSize), 8)) }
        set { set(newValue, forKey: Key.pixelSize) }
    }

    var scaling: ScalingMode {
        get { defaults.string(forKey: Key.scaling).flatMap(ScalingMode.init) ?? .sharp }
        set { set(newValue.rawValue, forKey: Key.scaling) }
    }

    var startsInFullScreen: Bool {
        get { defaults.bool(forKey: Key.startsInFullScreen) }
        set { set(newValue, forKey: Key.startsInFullScreen) }
    }

    var capturesMouse: Bool {
        get { defaults.bool(forKey: Key.capturesMouse) }
        set { set(newValue, forKey: Key.capturesMouse) }
    }

    var capturesSystemShortcuts: Bool {
        get { defaults.bool(forKey: Key.capturesSystemShortcuts) }
        set { set(newValue, forKey: Key.capturesSystemShortcuts) }
    }

    var usesExchangeDisk: Bool {
        get { defaults.bool(forKey: Key.usesExchangeDisk) }
        set { set(newValue, forKey: Key.usesExchangeDisk) }
    }

    /// Remembers the files that do not fit on the exchange disk. Returns whether they are other files than before.
    func replaceSkippedExchangeFiles(with names: [String]) -> Bool {
        guard defaults.stringArray(forKey: Key.skippedExchangeFiles) ?? [] != names else { return false }
        defaults.set(names, forKey: Key.skippedExchangeFiles)
        return true
    }

    var exchangeFolder: URL {
        get {
            defaults.string(forKey: Key.exchangeFolder).map(DataFolder.url(forStoredPath:))
                ?? DataFolder.url.appending(path: "Exchange", directoryHint: .isDirectory)
        }
        set { set(DataFolder.storedPath(for: newValue), forKey: Key.exchangeFolder) }
    }
}
