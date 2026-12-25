import AppKit
import Observation
import PulseCore
import UserNotifications

@Observable
@MainActor
final class NotificationAccess {
    typealias Status = UNAuthorizationStatus
    private(set) var status: Status?
    private(set) var checking = false
    private(set) var failed = false
    private let read: @MainActor () async -> Status
    private let ask: @MainActor () async throws -> Bool
    private var requestPending = false

    convenience init(preview status: Status) {
        self.init(read: { status }, ask: { false })
        self.status = status
    }

    convenience init() {
        self.init(
            read: { await UNUserNotificationCenter.current().notificationSettings().authorizationStatus },
            ask: {
                try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            }
        )
    }

    init(
        read: @escaping @MainActor () async -> Status,
        ask: @escaping @MainActor () async throws -> Bool
    ) {
        self.read = read
        self.ask = ask
    }

    func refresh(request: Bool = false) async {
        requestPending = requestPending || request
        guard !checking else { return }
        checking = true
        defer { checking = false }
        failed = false
        status = await read()
        if requestPending && status == .notDetermined {
            do { _ = try await ask() } catch { failed = true }
            status = await read()
        }
        requestPending = false
    }

    var allowed: Bool { status == .authorized || status == .provisional }

    var statusText: String {
        switch status {
        case .notDetermined: "Not requested"
        case .denied: "Denied"
        case .authorized: "Allowed"
        case .provisional: "Delivered quietly"
        case nil: "Checking…"
        default: "Unknown"
        }
    }

    func openSettings() -> Bool {
        let path = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        let app = Bundle.main.bundleIdentifier ?? "com.anykey.MacPulse"
        return [path + "?id=" + app, path].compactMap(URL.init(string:)).contains {
            NSWorkspace.shared.open($0)
        }
    }
}

@MainActor
final class Notifications: NSObject, UNUserNotificationCenterDelegate {
    var onOpen: ((AppRoute) -> Void)?
    var center: UNUserNotificationCenter { .current() }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let identifier = response.notification.request.content.userInfo["route"] as? String
        let route = identifier.flatMap(AppRoute.init(identifier:)) ?? .memory
        completionHandler()
        Task { @MainActor [weak self] in
            self?.onOpen?(route)
        }
    }

    func send(_ body: String, route: AppRoute) {
        let content = UNMutableNotificationContent()
        content.title = "Mac Pulse"
        content.body = body
        content.sound = .default
        content.userInfo = ["route": route.identifier]
        center.add(
            UNNotificationRequest(identifier: route.identifier, content: content, trigger: nil),
            withCompletionHandler: nil
        )
    }

    func clear(_ identifiers: [String]) {
        center.removeDeliveredNotifications(withIdentifiers: identifiers)
    }
}
