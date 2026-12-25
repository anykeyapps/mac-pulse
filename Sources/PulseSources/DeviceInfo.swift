import Foundation
import IOKit

/// Stable public product properties, resolved only when General is opened.
public struct DeviceInfo: Sendable {
    public let name: String
    public let chip: String
    public static let current: DeviceInfo = {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        defer { if entry != 0 { IOObjectRelease(entry) } }
        func property(_ key: String) -> String? {
            guard entry != 0,
                let data = IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
                    .takeRetainedValue() as? Data,
                let s = String(data: data.prefix(while: { $0 != 0 }), encoding: .utf8), !s.isEmpty
            else { return nil }
            return s
        }
        let name = property("product-name") ?? systemString("hw.model") ?? "Mac"
        let chip = property("product-soc-name") ?? systemString("machdep.cpu.brand_string") ?? "Apple Silicon"
        return DeviceInfo(name: name, chip: chip)
    }()
}
