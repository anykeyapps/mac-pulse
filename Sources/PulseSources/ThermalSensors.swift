import Foundation
import IOKit

enum ThermalSensors {
    // Read only the CPU probes verified across both iSMC and Stats for each chip generation.
    // See docs/architecture/system-and-thermal-sampling.md for the sensor map and the excluded channels.
    static let verifiedChannels: [String: Set<String>] = [
        "Mac18,5": verifiedChipFamilies["M6"]!
    ]

    static let verifiedChipFamilies: [String: Set<String>] = [
        "M1": [
            "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0H", "Tp0L", "Tp0P", "Tp0T", "Tp0X", "Tp0b",
        ],
        "M2": [
            "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0X", "Tp0b", "Tp0f", "Tp0j",
            "Tp1h", "Tp1l", "Tp1p", "Tp1t",
        ],
        "M3": [
            "Te05", "Te0L", "Te0P", "Te0S",
        ],
        "M4": [
            "Te05", "Te09", "Te0H", "Te0S",
            "Tp01", "Tp05", "Tp09", "Tp0D", "Tp0V", "Tp0Y", "Tp0b", "Tp0e",
        ],
        "M5": [
            "Tp00", "Tp04", "Tp08", "Tp0C", "Tp0G", "Tp0K", "Tp0O", "Tp0R", "Tp0U",
            "Tp0X", "Tp0a", "Tp0d", "Tp0g", "Tp0j", "Tp0m", "Tp0p", "Tp0u", "Tp0y",
        ],
        "M6": [
            "Tp07", "Tp09", "Tp0g", "Tp0j",
            "Tp0E", "Tp0I", "Tp0G", "Tp0L", "Tp0d", "Tp05", "Tp0m", "Tp0b",
            "Te07", "Te08", "Te09",
        ],
        "A18": [
            "Te05", "Te0S", "Tp05", "Tp0D",
        ],
    ]

    private static let currentModel = systemString("hw.model")
    private static let validatedKeys = ValidatedKeyCache()

    static func channels(model: String?, chip: String?) -> Set<String>? {
        if let model, let explicit = verifiedChannels[model] {
            return explicit
        }
        guard let chip else { return nil }
        let tokens = chip.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        guard tokens.contains("Apple") else { return nil }
        for token in tokens {
            if let probes = verifiedChipFamilies[token] {
                return probes
            }
        }
        return nil
    }

    static func fourCharKey(_ name: String) -> UInt32? {
        guard name.utf8.count == 4 else { return nil }
        return name.utf8.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
    }

    static func maximum(_ values: [String: Double], verified: Set<String>) -> Double? {
        verified.compactMap { values[$0] }.filter { (1...130).contains($0) }.max()
    }

    static func read() -> Double? {
        let chip = DeviceInfo.current.chip
        guard let names = channels(model: currentModel, chip: chip) else { return nil }
        let cacheKey = (currentModel ?? "") + "|" + chip
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var port: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &port) == KERN_SUCCESS else { return nil }
        defer { IOServiceClose(port) }

        var reader = SMCReader(port: port)
        let probes: [(name: String, key: UInt32)]
        if let cached = validatedKeys.get(for: cacheKey) {
            probes = cached
        } else {
            let discovered = names.compactMap { name -> (String, UInt32)? in
                guard let key = fourCharKey(name), reader.supportsFloat(key) else { return nil }
                return (name, key)
            }
            validatedKeys.set(discovered, for: cacheKey)
            probes = discovered
        }

        var values = [String: Double](minimumCapacity: probes.count)
        for probe in probes {
            values[probe.name] = reader.readValidatedFloat(probe.key)
        }
        return maximum(values, verified: names)
    }
}

private final class ValidatedKeyCache: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = [String: [(String, UInt32)]]()

    func get(for model: String) -> [(String, UInt32)]? {
        lock.withLock { storage[model] }
    }

    func set(_ keys: [(String, UInt32)], for model: String) {
        lock.withLock { storage[model] = keys }
    }
}

// AppleSMC's 80-byte request/reply uses native integers and four-character keys.
// Keep the wire layout independent of Swift struct padding and reuse both buffers.
private struct SMCReader {
    let port: io_connect_t
    private enum Command: UInt8 {
        case info = 9
        case read = 5
    }
    private var request = [UInt8](repeating: 0, count: 80)
    private var reply = [UInt8](repeating: 0, count: 80)

    init(port: io_connect_t) { self.port = port }

    private mutating func call(_ command: Command) -> Bool {
        request[42] = command.rawValue
        var count = reply.count
        let status = IOConnectCallStructMethod(port, 2, &request, request.count, &reply, &count)
        return status == KERN_SUCCESS && count == reply.count && reply[40] == 0
    }

    mutating func supportsFloat(_ key: UInt32) -> Bool {
        request.withUnsafeMutableBytes {
            $0.storeBytes(of: key, as: UInt32.self)
            $0.storeBytes(of: UInt32(0), toByteOffset: 28, as: UInt32.self)
        }
        guard call(.info) else { return false }
        return reply.withUnsafeBytes { bytes in
            bytes.loadUnaligned(fromByteOffset: 28, as: UInt32.self) == 4
                && bytes.loadUnaligned(fromByteOffset: 32, as: UInt32.self) == 0x666C_7420  // "flt "
        }
    }

    mutating func readValidatedFloat(_ key: UInt32) -> Double? {
        request.withUnsafeMutableBytes {
            $0.storeBytes(of: key, as: UInt32.self)
            $0.storeBytes(of: UInt32(4), toByteOffset: 28, as: UInt32.self)
        }
        guard call(.read) else { return nil }
        return reply.withUnsafeBytes { Double($0.loadUnaligned(fromByteOffset: 48, as: Float.self)) }
    }
}
