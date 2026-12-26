import AppIntents
import PulseCore
import SwiftUI
import WidgetKit

enum Mode: String, AppEnum {
    case summary, limits, memory
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Mode"
    static let caseDisplayRepresentations: [Mode: DisplayRepresentation] = [
        .summary: "Summary", .limits: "Quotas", .memory: "Memory",
    ]
}

enum Field: String, AppEnum {
    case ram, swap, cpu, temperature, pressure
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Metrics"
    static let caseDisplayRepresentations: [Field: DisplayRepresentation] = [
        .ram: "Memory", .swap: "Swap", .cpu: "CPU", .temperature: "CPU temperature",
        .pressure: "Memory pressure",
    ]
}

struct AgentOptions: DynamicOptionsProvider {
    func results() async throws -> [String] {
        guard let path = SharedGroup.url, let snapshot = try? WidgetSnapshot.load(path) else { return [] }
        return snapshot.agents.map { $0.id.rawValue }
    }
}

struct Configuration: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Mac Pulse"
    static let description = IntentDescription("Small shows one agent in Quotas. Medium fits two agents.")
    @Parameter(title: "Mode", default: .summary) var mode: Mode
    @Parameter(title: "Agents", optionsProvider: AgentOptions()) var agents: [String]?
    @Parameter(title: "Metrics") var metrics: [Field]?
}

struct Entry: TimelineEntry {
    let date: Date
    let snapshot: WidgetSnapshot?
    let configuration: Configuration
    var upgrade = false
}

struct Schedule: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> Entry {
        let now = Date()
        return Entry(date: now, snapshot: .preview(at: now), configuration: Configuration())
    }
    func snapshot(for configuration: Configuration, in context: Context) async -> Entry {
        let entry = read(configuration)
        if context.isPreview, entry.snapshot == nil, !entry.upgrade {
            return Entry(date: entry.date, snapshot: .preview(at: entry.date), configuration: configuration)
        }
        return entry
    }
    func read(_ configuration: Configuration) -> Entry {
        var entry = Entry(date: Date(), snapshot: nil, configuration: configuration)
        guard let url = SharedGroup.url else { return entry }
        do {
            return Entry(date: Date(), snapshot: try WidgetSnapshot.load(url), configuration: configuration)
        } catch SnapshotError.upgrade { entry.upgrade = true } catch {}
        return entry
    }
    func timeline(for configuration: Configuration, in context: Context) async -> Timeline<Entry> {
        let first = read(configuration)
        let dates = first.snapshot?.dates(after: first.date) ?? []
        let future = dates.map { Entry(date: $0, snapshot: first.snapshot, configuration: configuration) }
        return Timeline(
            entries: [first] + future,
            policy: .after(first.date + PulseConstants.widgetSystemLifetime))
    }
}

struct WidgetContent: View {
    let entry: Entry
    @Environment(\.widgetFamily) var family
    let l = Language(SharedGroup.defaults?.string(forKey: PulseConstants.languageKey) ?? "system")
    var body: some View {
        let widgetMode = WidgetMode(rawValue: entry.configuration.mode.rawValue) ?? .summary
        Group {
            if let data = entry.snapshot {
                WidgetFace(
                    data: data, now: entry.date,
                    mode: widgetMode,
                    medium: family == .systemMedium,
                    agents: (entry.configuration.agents ?? []).compactMap(Provider.init(rawValue:)),
                    fields: (entry.configuration.metrics ?? []).compactMap {
                        SystemMetric(rawValue: $0.rawValue)
                    }, l: l)
            } else {
                Label(
                    entry.upgrade ? l("Update Mac Pulse") : l("Open Mac Pulse"),
                    systemImage: "waveform.path.ecg")
            }
        }.containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(AppRoute(widgetMode: widgetMode).url)
    }
}

@main struct PulseWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(
            kind: PulseConstants.widgetKind, intent: Configuration.self, provider: Schedule()
        ) { entry in
            WidgetContent(entry: entry)
        }
        .configurationDisplayName("Mac Pulse")
        .description("Memory, CPU and agent quotas.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
