import Foundation

private final class BundleBox: @unchecked Sendable {
    let bundle: Bundle?
    init(_ root: Bundle) {
        bundle = root.path(forResource: "ru", ofType: "lproj").flatMap(Bundle.init(path:))
    }
}

public struct Language: Sendable {
    public var code: String
    private let russianBox: BundleBox
    private static let mainRussian = BundleBox(.main)

    public init(_ choice: String, preferred: [String] = Locale.preferredLanguages, bundle: Bundle = .main) {
        let first = choice == "system" ? preferred.first ?? "" : choice
        code = Locale(identifier: first).language.languageCode?.identifier == "ru" ? "ru" : "en"
        russianBox = bundle === Bundle.main ? Self.mainRussian : BundleBox(bundle)
    }

    public func callAsFunction(_ english: String) -> String {
        guard code == "ru" else { return english }
        return russianBox.bundle?.localizedString(forKey: english, value: english, table: "Localizable")
            ?? english
    }

    public func period(_ w: QuotaWindow) -> String {
        guard let n = w.seconds else { return w.label ?? "" }
        if n % 86400 == 0 { return String(n / 86400) + self(" d") }
        if n % 3600 == 0 { return String(n / 3600) + self(" h") }
        return String(n / 60) + self(" min")
    }

    public var locale: Locale {
        Locale(identifier: code + "_" + (Locale.current.region?.identifier ?? "US"))
    }

    public func reset(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        return d.formatted(.dateTime.day().month(.abbreviated).locale(locale))
    }

    public func date(_ d: Date) -> String {
        d.formatted(.dateTime.day().month(.abbreviated).year().hour().minute().locale(locale))
    }

    public func age(from past: Date, to now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(past) / 60))
        return minutes >= 60 ? String(minutes / 60) + self(" h ago") : String(minutes) + self(" min ago")
    }

    public func pressure(_ p: Pressure?) -> String {
        switch p {
        case .normal: self("Within normal range")
        case .warning: self("Elevated")
        case .critical: self("Critical level")
        case nil: self("Unknown")
        }
    }

    public func thermal(_ t: Heat?) -> String {
        switch t {
        case .nominal: self("Normal")
        case .fair: self("Elevated")
        case .serious: self("Serious")
        case .critical: self("Critical level")
        case nil: self("Unknown")
        }
    }

    public func reason(_ state: SourceState) -> String {
        switch state {
        case .timeout: self("Timed out")
        case .offline: self("Offline")
        case .waiting: self("Waiting for update")
        case .stale: self("Stale")
        case .unsupported: self("Unsupported response")
        case .restricted: self("Try later")
        case .missing: self("No data")
        case .current: ""
        }
    }
}

public struct Display: Sendable {
    public var locale: Locale

    public init(locale: Locale = .autoupdatingCurrent) {
        self.locale = locale
    }

    public func number(_ x: Double) -> String {
        x.formatted(.number.locale(locale).grouping(.never).precision(.fractionLength(0...1)))
    }

    private func magnitude(_ bytes: Double?, perUnit: Double) -> String {
        guard let bytes else { return "—" }
        let value = bytes / perUnit
        // A single swapped page is activity, even if it would round to zero.
        return value > 0 && value < 0.1 ? "<" + number(0.1) : number(value)
    }

    public func gb(_ x: Double?) -> String { magnitude(x, perUnit: 1_073_741_824) + " gb" }

    public func ram(_ x: Double?, _ total: UInt64) -> String {
        (x.map { number($0 / 1_073_741_824) } ?? "—") + "/" + gb(Double(total))
    }

    public func size(_ x: Double) -> String {
        let units = ["kb", "mb", "gb", "tb"]
        var v = x / 1024
        var i = 0
        while abs(v) >= 1024 && i < 3 {
            v /= 1024
            i += 1
        }
        return number(v) + " " + units[i]
    }

    public func rate(_ x: Double?) -> String { magnitude(x, perUnit: 1_048_576) + " mb/s" }
    public func percent(_ x: Double?) -> String { (x.map { number($0.rounded()) } ?? "—") + "%" }

    public func left(_ w: QuotaWindow) -> String {
        if w.unit != "%" { return number(w.remaining) + " " + w.unit }
        return w.remaining > 0 && w.remaining < 1 ? "<1%" : percent(w.remaining)
    }

    public func spoken(_ value: String, _ l: Language) -> String {
        var text = value
        for missing in ["— mb/s", "— tb", "— gb", "— mb", "— kb", "— °C", "—%"] {
            text = text.replacingOccurrences(of: missing, with: l("Unknown"))
        }
        return
            text
            .replacingOccurrences(of: "—", with: l("Unknown"))
            .replacingOccurrences(of: "mb/s", with: l("megabytes per second"))
            .replacingOccurrences(of: "tb", with: l("terabytes"))
            .replacingOccurrences(of: "gb", with: l("gigabytes"))
            .replacingOccurrences(of: "mb", with: l("megabytes"))
            .replacingOccurrences(of: "kb", with: l("kilobytes"))
            .replacingOccurrences(of: "°C", with: l("degrees Celsius"))
    }
}
