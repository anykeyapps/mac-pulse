import Foundation
import PulseCore
import WidgetKit

@MainActor
final class WidgetPublisher {
    private let queue = DispatchQueue(label: "MacPulse.Widget", qos: .utility)
    private var reloadTask: Task<Void, Never>?
    private var language: String?
    private var visibleIDs: [Provider]?
    private let path = SharedGroup.url

    @discardableResult
    func publish(
        mac: SystemSnapshot, visible: [AgentReading], interval: Double, language currentLanguage: String,
        widgetCount: Int, at now: Date, stopped: Bool
    ) -> Bool {
        guard let path else { return false }
        let ids = visible.map(\.id)
        guard stopped || widgetCount > 0 || visibleIDs != ids || language != currentLanguage else {
            return false
        }
        visibleIDs = ids
        let snapshot = WidgetSnapshot(
            mac: mac, agents: visible, at: now, interval: interval, stopped: stopped)
        if language != currentLanguage {
            language = currentLanguage
            SharedGroup.defaults?.set(currentLanguage, forKey: PulseConstants.languageKey)
        }
        if stopped {
            reloadTask?.cancel()
            reloadTask = nil
            queue.sync { try? snapshot.write(path) }
            WidgetCenter.shared.reloadTimelines(ofKind: PulseConstants.widgetKind)
        } else {
            queue.async { try? snapshot.write(path) }
            if reloadTask == nil {
                reloadTask = Task { [weak self] in
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return }
                    self?.reloadTask = nil
                    WidgetCenter.shared.reloadTimelines(ofKind: PulseConstants.widgetKind)
                }
            }
        }
        return true
    }
}
