//
//  MacModel.swift
//  Mini vMac
//

import Foundation

/// The Macs that can be emulated.
nonisolated enum MacModel: String, CaseIterable, Codable, Sendable {
    case mac128K = "128K"
    case plus = "Plus"
    case macII = "II"

    var coreModel: EmulatorModel {
        switch self {
        case .mac128K: .model128K
        case .plus: .modelPlus
        case .macII: .modelII
        }
    }

    // Product names are not translated
    var name: String {
        switch self {
        case .mac128K: "Macintosh 128K"
        case .plus: "Macintosh Plus"
        case .macII: "Macintosh II"
        }
    }

    var processor: String {
        self == .macII ? "68020" : "68000"
    }

    var hasColor: Bool { self == .macII }

    var ramSizes: [Int] {
        var sizes = [UInt32](repeating: 0, count: 8)
        let count = EmulatorRAMSizes(coreModel, &sizes, Int32(sizes.count))
        return sizes.prefix(Int(count)).map(Int.init)
    }

    var driveCount: Int { Int(EmulatorDriveCount(coreModel)) }

    var romSize: Int { EmulatorROMSize(coreModel) }

    /// The size of the built-in screen, or of the usual monitor.
    var standardResolution: Resolution {
        self == .macII ? Resolution(width: 640, height: 480) : Resolution(width: 512, height: 342)
    }

    /// The resolutions to choose from with this colour depth.
    func resolutions(bitsPerPixel: Int) -> [Resolution] {
        [(512, 342), (512, 384), (640, 480), (800, 600), (832, 624), (1024, 768), (1152, 864), (1280, 960),
         (1280, 1024), (1440, 900), (1600, 1200), (1920, 1080)]
            .map { Resolution(width: $0.0, height: $0.1) }
            .filter { supports($0, bitsPerPixel: bitsPerPixel) }
    }

    func supports(_ resolution: Resolution, bitsPerPixel: Int) -> Bool {
        EmulatorScreenFits(coreModel, Int32(resolution.width), Int32(resolution.height), Int32(bitsPerPixel))
    }

    /// The largest resolution that fits into the given size.
    func resolution(fitting width: Int, _ height: Int, bitsPerPixel: Int) -> Resolution {
        let smallest = Resolution(width: 512, height: 342)
        var resolution = Resolution(width: max(width & ~31, smallest.width), height: max(height, smallest.height))
        while !supports(resolution, bitsPerPixel: bitsPerPixel), resolution != smallest {
            // Not enough video memory: smaller, but with the same proportions
            resolution = Resolution(width: max((resolution.width - 32) & ~31, smallest.width),
                                    height: max((resolution.width - 32) * height / max(width, 1), smallest.height))
        }
        return resolution
    }

    /// Finds the models a ROM file is for.
    static func model(forROM data: Data) -> MacModel? {
        allCases.first { $0.accepts(rom: data) }
    }

    func accepts(rom data: Data) -> Bool {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return false }
            return EmulatorROMFits(coreModel, base, bytes.count)
        }
    }
}

nonisolated struct Resolution: Hashable, Codable, Sendable {
    var width: Int
    var height: Int
}
