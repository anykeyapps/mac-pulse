import Foundation
import PulseCore
import Testing

struct ModelTests {
    let t = Date(timeIntervalSince1970: 100)

    @Test func missingZeroFailureRecovery() {
        var o = Observed<Int>()
        #expect(o.value == nil)
        #expect(o.measured == nil)
        o.record(0, at: t)
        #expect(o.value == 0)
        #expect(o.state == .current)
        o.fail(.offline, at: t + 5)
        #expect(o.value == 0)
        #expect(o.measured == t)
        #expect(o.attempt == t + 5)
        #expect(o.state == .offline)
        #expect(o.map(String.init).value == "0")
        #expect(o.map(String.init).measured == t)
        #expect(o.map(String.init).state == .offline)
        o.record(1, at: t + 10)
        #expect(o.measured == t + 10)
        #expect(o.state == .current)
        #expect(o.status(at: t + 19, lifetime: 10) == .current)
        #expect(o.status(at: t + 20, lifetime: 10) == .stale)
    }

    @Test(arguments: [300, 10080, 183]) func quota(minutes: Int) throws {
        let q = try #require(QuotaWindow(minutes: minutes, used: 36))
        #expect(q.remaining == 64)
        #expect(q.seconds == minutes * 60)
        #expect(q.weekly == (minutes == 10080))
        #expect(q.reset == nil)
        #expect(QuotaWindow(minutes: minutes, used: 101) == nil)
    }

    @Test func providerReadingMultiGroupProjectionAndFailurePreservation() throws {
        let gemini = "Gemini Models"
        let other = "Claude and GPT models"
        let w1 = try #require(QuotaWindow(minutes: 300, used: 20, reset: t + 60))
        let w2 = try #require(QuotaWindow(minutes: 10080, used: 45))

        var agy = ProviderReading(.agy)
        #expect(!agy.hasGroups)
        #expect(agy.selectedReading(preferredGroup: nil).group == "")

        agy.record([other: [w2], gemini: [w1]], at: t)
        #expect(agy.hasGroups)
        #expect(agy.availableGroups == [other, gemini])
        #expect(agy.selectedReading(preferredGroup: nil).group == gemini)
        #expect(agy.selectedReading(preferredGroup: other).group == other)
        #expect(agy.panelReadings(preferredGroup: other).map(\.group) == [gemini, other])

        agy.fail(.offline, at: t + 10)
        let selected = agy.selectedReading(preferredGroup: other)
        #expect(selected.group == other)
        #expect(selected.data.state == .offline)
        #expect(selected.data.measured == t)
        #expect(selected.data.attempt == t + 10)
        #expect(agy.panelReadings(preferredGroup: nil).map(\.data.state) == [.offline, .offline])

        var codex = ProviderReading(.codex)
        codex.record(["secondary": [w2], "codex": [w1]], at: t)
        #expect(codex.selectedReading(preferredGroup: nil).group == "codex")
        #expect(codex.panelReadings(preferredGroup: "secondary").map(\.group) == ["secondary"])
    }

    @Test func appRoutesRoundTripAndRejectInvalidURLs() {
        for mode in WidgetMode.allCases {
            let route = AppRoute(widgetMode: mode)
            #expect(AppRoute(url: route.url) == route)
            #expect(AppRoute(identifier: route.identifier) == route)
        }
        for provider in Provider.allCases {
            let route = AppRoute.agent(provider)
            #expect(AppRoute(identifier: route.identifier) == route)
            #expect(route.url == URL(string: "macpulse://summary"))
        }
        #expect(AppRoute(identifier: "unknown") == nil)
        #expect(AppRoute(url: URL(string: "https://example.com/summary")!) == nil)
        #expect(AppRoute(url: URL(string: "macpulse://unknown")!) == nil)
    }

    @Test func spokenExpandsAllSizeUnitsAndUnavailableReadings() {
        let f = Display(locale: Locale(identifier: "en_US"))
        let en = Language("en")
        #expect(f.spoken("512 kb", en) == "512 kilobytes")
        #expect(f.spoken("2 tb", en) == "2 terabytes")
        #expect(f.spoken("48 mb/s", en) == "48 megabytes per second")
        #expect(f.spoken("— °C", en) == "Unknown")
        #expect(f.spoken("18% · — °C", en) == "18% · Unknown")
        #expect(f.spoken("— gb", en) == "Unknown")
        #expect(f.spoken("—/24 gb", en) == "Unknown/24 gigabytes")
    }

    @Test func claudeReadingStaysCurrentUntilResetWithin24HoursAndCachesWithoutIdentity() throws {
        let suite = "MacPulse.claude.cache." + UUID().uuidString
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        let start = Date(timeIntervalSince1970: 100_000)
        let fiveHour = try #require(QuotaWindow(minutes: 300, used: 40, reset: start + 10_800))
        let weekly = try #require(QuotaWindow(minutes: 10_080, used: 25, reset: start + 300_000))

        var reading = AgentReading(.claude)
        reading.data.record([fiveHour, weekly], at: start)

        // Past the old 15-minute mark (e.g. 2 hours idle), Claude reading remains current.
        #expect(reading.status(at: start + 7_200, interval: 300) == .current)
        #expect(reading.windows(at: start + 7_200).count == 2)

        // Once the 5h window passes reset (+3h), only the weekly window remains and stays current.
        #expect(reading.status(at: start + 10_801, interval: 300) == .current)
        #expect(reading.windows(at: start + 10_801) == [weekly])

        // At 24 hours without a new event, the reading transitions to .stale even if weekly reset is later.
        #expect(reading.status(at: start + 86_400, interval: 300) == .stale)

        // If all windows expire before 24 hours, status transitions immediately to .waiting.
        var shortOnly = AgentReading(.claude)
        shortOnly.data.record([fiveHour], at: start)
        #expect(shortOnly.status(at: start + 10_800, interval: 300) == .waiting)

        // ClaudeCache round-trips sanitized windows, rejects expired/24h-old payloads, and clears cleanly.
        let cache = try #require(ClaudeCache(measured: start, windows: [fiveHour, weekly]))
        cache.save(store)
        let raw = try #require(store.data(forKey: PulseConstants.claudeReadingKey))
        let json = String(decoding: raw, as: UTF8.self)
        for forbidden in ["account", "email", "path", "token", "login"] {
            #expect(!json.contains(forbidden))
        }

        #expect(ClaudeCache.load(store, at: start + 3_600) == cache)
        // Expired >= 24h removes the cached payload automatically.
        #expect(ClaudeCache.load(store, at: start + 86_400) == nil)
        #expect(store.data(forKey: PulseConstants.claudeReadingKey) == nil)
    }

    @Test func hotkeyValidationFormattingAndLegacyPreferencesMigration() throws {
        let def = Hotkey.defaultToggle
        #expect(def.displayString == "⌃⌥P")
        #expect(def.spoken(Language("en")) == "Control Option P")
        #expect(Hotkey(keyCode: 49, command: true, shift: true)?.displayString == "⇧⌘Space")
        #expect(Hotkey(keyCode: 96)?.displayString == "F5")

        // Plain typing keys or Shift-only letters must never be accepted as global hotkeys.
        #expect(Hotkey(keyCode: 35) == nil)
        #expect(Hotkey(keyCode: 35, shift: true) == nil)
        #expect(Hotkey(keyCode: 55, command: true) == nil)

        // Legacy prefs1 payload without "hotkey" key preserves user settings and defaults to ⌃⌥P.
        let suite = "MacPulse.prefs.legacy." + UUID().uuidString
        let store = try #require(UserDefaults(suiteName: suite))
        defer { store.removePersistentDomain(forName: suite) }

        let legacyJSON = Data(
            #"{"language":"ru","saving":true,"runningOnly":true,"background":15,"opened":5}"#.utf8)
        store.set(legacyJSON, forKey: PulseConstants.preferencesKey)
        var loaded = Preferences.load(store)
        #expect(loaded.language == "ru")
        #expect(loaded.saving)
        #expect(loaded.runningOnly)
        #expect(loaded.background == 15)
        #expect(loaded.hotkey == .defaultToggle)

        // Explicitly clearing the hotkey persists nil across reloads rather than reverting to default.
        loaded.hotkey = nil
        loaded.save(store)
        #expect(Preferences.load(store).hotkey == nil)

        // Custom hotkey round-trips cleanly.
        let custom = try #require(Hotkey(keyCode: 49, command: true, option: true))
        loaded.hotkey = custom
        loaded.save(store)
        #expect(Preferences.load(store).hotkey == custom)
    }
}
