import Foundation
import IOKit.ps
import PulseCore

extension Power {
    static func parse(_ descriptions: [[String: Any]]) -> Self {
        for description in descriptions {
            guard description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }
            return Self(
                builtIn: true,
                battery: description[kIOPSPowerSourceStateKey] as? String == kIOPSBatteryPowerValue,
                charge: description[kIOPSCurrentCapacityKey] as? Int
            )
        }
        return Self()
    }

    public static func current() -> Self {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
            let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef]
        else { return Self() }
        let descriptions = list.compactMap {
            IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
        }
        return parse(descriptions)
    }
}
