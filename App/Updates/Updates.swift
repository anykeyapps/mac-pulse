import AppKit
import Foundation
import Observation
import PulseCore

private final class NoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) { completionHandler(nil) }
}

@Observable
@MainActor
final class Updates {
    typealias Fetch = @MainActor (URLRequest) async throws -> (Data, HTTPURLResponse)
    private static let cacheKey = "release." + Release.latestURL.absoluteString
    var policy: UpdatePolicy
    var busy = false
    var status: Check?
    var manualResult = false
    let version: String
    let store: UserDefaults
    let fetch: Fetch
    var open: (URL) -> Void = { NSWorkspace.shared.open($0) }
    private var clearResultTask: Task<Void, Never>?

    var newer: Release? { policy.release.flatMap { $0.newer(than: version) ? $0 : nil } }
    var current: URL? { policy.release?.version == version ? policy.release?.notes : nil }

    init(
        store: UserDefaults,
        version: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
            ?? "0.0.0",
        fetch: Fetch? = nil
    ) {
        self.version = version
        self.store = store
        policy =
            store.data(forKey: Self.cacheKey).flatMap { try? JSONDecoder().decode(UpdatePolicy.self, from: $0) }
            ?? UpdatePolicy()
        self.fetch =
            fetch ?? { request in
                let config = URLSessionConfiguration.ephemeral
                config.httpCookieStorage = nil
                config.urlCredentialStorage = nil
                config.urlCache = nil
                config.timeoutIntervalForResource = 10
                let session = URLSession(configuration: config, delegate: NoRedirect(), delegateQueue: nil)
                defer { session.finishTasksAndInvalidate() }
                let (body, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
                return (body, http)
            }
    }

    private func scheduleManualResultReset(for stamp: Date?) {
        clearResultTask?.cancel()
        clearResultTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, let self, self.policy.attempt == stamp else { return }
            self.manualResult = false
        }
    }

    enum Destination { case current, download, notes }

    func activate(_ destination: Destination) {
        let target: URL? =
            switch destination {
            case .current: current
            case .download: newer?.dmg
            case .notes: newer?.notes
            }
        if let target { open(target) }
    }

    func check(manual: Bool) {
        guard !busy, policy.due(Date(), manual: manual) else { return }
        busy = true
        Task {
            defer { busy = false }
            for i in 0...1 {
                var request = URLRequest(url: Release.latestURL, timeoutInterval: 10)
                request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
                request.setValue("MacPulse", forHTTPHeaderField: "User-Agent")
                request.setValue(policy.etag, forHTTPHeaderField: "If-None-Match")
                do {
                    let (data, http) = try await fetch(request)
                    let now = Date()
                    let retry = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init).map {
                        now + $0
                    }
                    let reset = http.value(forHTTPHeaderField: "X-RateLimit-Reset").flatMap(Double.init).map(
                        Date.init(timeIntervalSince1970:))
                    let code = http.statusCode == 304 && i == 1 ? 500 : http.statusCode
                    status = policy.apply(
                        code, data: data, at: now, etag: http.value(forHTTPHeaderField: "ETag"),
                        retry: [retry, reset].compactMap { $0 }.max())
                } catch { status = policy.apply(0, data: Data(), at: Date(), etag: nil, retry: nil) }
                if status != .retry { break }
            }
            store.set(try? JSONEncoder().encode(policy), forKey: Self.cacheKey)
            manualResult = manual
            if manual {
                scheduleManualResultReset(for: policy.attempt)
            }
        }
    }

    func message(_ l: Language) -> String {
        if busy { return l("Checking…") }
        if let until = policy.limited, until > Date() { return l("Try again ") + l.date(until) }
        switch status {
        case .unavailable:
            if newer != nil { return "" }
            return policy.release == nil ? l("Up to date") : l("No public release was found on GitHub.")
        case .error: return l("Could not check GitHub")
        case .valid where newer == nil:
            return current != nil ? l("Up to date") : l("Installed version is newer")
        default: return ""
        }
    }
}
