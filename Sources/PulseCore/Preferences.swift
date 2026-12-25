import Foundation

public enum AgentMark: String, Codable, Sendable {
    case codex = "CodexMark"
    case claude = "ClaudeMark"
    case antigravity = "AntigravityMark"

    public func canvas(for width: CGFloat) -> CGSize {
        // The Antigravity artwork fills the middle 134 units of its 180-unit square.
        let side = self == .antigravity ? width * 180 / 134 : width
        return CGSize(width: side, height: side)
    }
}

extension Provider {
    public var mark: AgentMark {
        switch self {
        case .codex: .codex
        case .agy: .antigravity
        case .claude: .claude
        }
    }
}

public enum MenuMetric: String, Codable, CaseIterable, Identifiable, Sendable {
    case ram, swap, cpu, codex, temperature, pressure, agy, claude
    public var id: Self { self }
    public var provider: Provider? {
        switch self {
        case .codex: .codex
        case .agy: .agy
        case .claude: .claude
        default: nil
        }
    }

    public func name(_ l: Language) -> String {
        switch self {
        case .ram: l("Memory")
        case .swap: l("Swap")
        case .cpu: l("CPU usage")
        case .temperature: l("CPU temperature")
        case .pressure: l("Memory pressure")
        default: provider?.rawValue ?? ""
        }
    }

    public var symbol: String {
        switch self {
        case .ram: "square.stack.3d.up.fill"
        case .pressure: Pressure.gauge(.warning)
        case .cpu: "cpu"
        case .swap: "arrow.left.arrow.right"
        case .temperature: "thermometer.medium"
        default: provider?.mark.rawValue ?? "waveform.path.ecg"
        }
    }
}

public enum Style: String, CaseIterable, Codable, Sendable {
    case bars, rings, numbers
}

public struct MenuOptions: Codable, Equatable, Sendable {
    public var order = MenuMetric.allCases
    public var shown: Set<MenuMetric> = [.ram, .swap, .cpu, .codex]
    public var hideShort = Set<Provider>()
    public var hideWeek = Set<Provider>()
    public var style = Style.bars
    public var ramPercent = false
    public var width = 420.0

    public init() {}

    public mutating func move(_ sources: [MenuMetric], before destination: MenuMetric?, visible: [MenuMetric]) {
        // A drop identifies the next visible row. Keep slots of unavailable agents intact.
        let moving = Set(sources)
        guard !moving.isEmpty, moving.isSubset(of: visible),
            order.filter(visible.contains) == visible
        else { return }
        var reordered = visible.filter { !moving.contains($0) }
        let insertion: Int
        if let destination {
            guard let index = reordered.firstIndex(of: destination) else { return }
            insertion = index
        } else {
            insertion = reordered.endIndex
        }
        reordered.insert(contentsOf: visible.filter(moving.contains), at: insertion)
        let slots = order.indices.filter { visible.contains(order[$0]) }
        for (index, key) in zip(slots, reordered) { order[index] = key }
    }
}

public struct Hotkey: Codable, Equatable, Sendable {
    public let keyCode: UInt16
    public let command: Bool
    public let option: Bool
    public let control: Bool
    public let shift: Bool

    public static let defaultToggle = Hotkey(keyCode: 35, option: true, control: true)!

    public init?(
        keyCode: UInt16,
        command: Bool = false,
        option: Bool = false,
        control: Bool = false,
        shift: Bool = false
    ) {
        guard Self.keyName(for: keyCode) != nil,
            command || option || control || Self.isFunctionKey(keyCode)
        else { return nil }
        self.keyCode = keyCode
        self.command = command
        self.option = option
        self.control = control
        self.shift = shift
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let code = try container.decode(UInt16.self, forKey: .keyCode)
        let cmd = try container.decodeIfPresent(Bool.self, forKey: .command) ?? false
        let opt = try container.decodeIfPresent(Bool.self, forKey: .option) ?? false
        let ctrl = try container.decodeIfPresent(Bool.self, forKey: .control) ?? false
        let shf = try container.decodeIfPresent(Bool.self, forKey: .shift) ?? false
        guard let valid = Self(keyCode: code, command: cmd, option: opt, control: ctrl, shift: shf) else {
            throw DecodingError.dataCorruptedError(
                forKey: .keyCode, in: container, debugDescription: "Invalid hotkey combination")
        }
        self = valid
    }

    public var displayString: String {
        var result = ""
        if control { result += "⌃" }
        if option { result += "⌥" }
        if shift { result += "⇧" }
        if command { result += "⌘" }
        result += Self.keyName(for: keyCode) ?? ""
        return result
    }

    public func spoken(_ l: Language) -> String {
        var parts: [String] = []
        if control { parts.append("Control") }
        if option { parts.append("Option") }
        if shift { parts.append("Shift") }
        if command { parts.append("Command") }
        if let key = Self.keyName(for: keyCode) {
            parts.append(key == "Space" ? l("Space") : key)
        }
        return parts.joined(separator: " ")
    }

    public static func isFunctionKey(_ keyCode: UInt16) -> Bool {
        functionKeyNames[keyCode] != nil
    }

    public static func keyName(for keyCode: UInt16) -> String? {
        keyNames[keyCode] ?? functionKeyNames[keyCode]
    }

    private static let functionKeyNames: [UInt16: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]

    private static let keyNames: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V",
        10: "§", 11: "B", 12: "Q", 13: "W", 14: "E", 15: "R", 16: "Y", 17: "T",
        18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5", 24: "=", 25: "9", 26: "7",
        27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I", 35: "P",
        36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/",
        45: "N", 46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋",
        115: "↖", 116: "⇞", 117: "⌦", 119: "↘", 121: "⇟",
        123: "←", 124: "→", 125: "↓", 126: "↑",
    ]
}

public struct Preferences: Codable, Equatable, Sendable {
    public var language = "system"
    public var saving = false
    public var runningOnly = false
    public var background = 5.0
    public var opened = 2.0
    public var active = 5.0
    public var idle = 15.0
    public var menu = MenuOptions()
    public var disabled = Set<Provider>()
    public var groups = [Provider: String]()
    public var memory = AlertSettings()
    public var quota = AlertSettings()
    public var hotkey: Hotkey? = .defaultToggle

    private enum CodingKeys: String, CodingKey {
        case language, saving, runningOnly, background, opened, active, idle
        case menu, disabled, groups, memory, quota, hotkey
    }

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        language = try c.decodeIfPresent(String.self, forKey: .language) ?? "system"
        saving = try c.decodeIfPresent(Bool.self, forKey: .saving) ?? false
        runningOnly = try c.decodeIfPresent(Bool.self, forKey: .runningOnly) ?? false
        background = try c.decodeIfPresent(Double.self, forKey: .background) ?? 5.0
        opened = try c.decodeIfPresent(Double.self, forKey: .opened) ?? 2.0
        active = try c.decodeIfPresent(Double.self, forKey: .active) ?? 5.0
        idle = try c.decodeIfPresent(Double.self, forKey: .idle) ?? 15.0
        menu = try c.decodeIfPresent(MenuOptions.self, forKey: .menu) ?? MenuOptions()
        disabled = try c.decodeIfPresent(Set<Provider>.self, forKey: .disabled) ?? []
        groups = try c.decodeIfPresent([Provider: String].self, forKey: .groups) ?? [:]
        memory = try c.decodeIfPresent(AlertSettings.self, forKey: .memory) ?? AlertSettings()
        quota = try c.decodeIfPresent(AlertSettings.self, forKey: .quota) ?? AlertSettings()
        if c.contains(.hotkey) {
            if try c.decodeNil(forKey: .hotkey) {
                hotkey = nil
            } else {
                hotkey = (try? c.decode(Hotkey.self, forKey: .hotkey)) ?? .defaultToggle
            }
        } else {
            hotkey = .defaultToggle
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(language, forKey: .language)
        try c.encode(saving, forKey: .saving)
        try c.encode(runningOnly, forKey: .runningOnly)
        try c.encode(background, forKey: .background)
        try c.encode(opened, forKey: .opened)
        try c.encode(active, forKey: .active)
        try c.encode(idle, forKey: .idle)
        try c.encode(menu, forKey: .menu)
        try c.encode(disabled, forKey: .disabled)
        try c.encode(groups, forKey: .groups)
        try c.encode(memory, forKey: .memory)
        try c.encode(quota, forKey: .quota)
        if let hotkey {
            try c.encode(hotkey, forKey: .hotkey)
        } else {
            try c.encodeNil(forKey: .hotkey)
        }
    }

    public func save(_ defaults: UserDefaults) {
        defaults.set(try? JSONEncoder().encode(self), forKey: PulseConstants.preferencesKey)
    }

    public static func load(_ defaults: UserDefaults) -> Self {
        defaults.data(forKey: PulseConstants.preferencesKey)
            .flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }
}
