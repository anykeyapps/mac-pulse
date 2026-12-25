import Darwin
import Foundation
import PulseCore

extension Provider {
    var binary: String {
        switch self {
        case .codex: "codex"
        case .agy: "agy"
        case .claude: "claude"
        }
    }
    var authArgs: [String] {
        switch self {
        case .codex: ["login", "status"]
        case .agy: ["login", "--status"]
        case .claude: ["auth", "status", "--json"]
        }
    }
}

public final class AgentClient: Sendable {
    public static var defaultDirectories: [URL] {
        defaultDirectories(home: FileManager.default.homeDirectoryForCurrentUser)
    }

    public static func defaultDirectories(home: URL) -> [URL] {
        let fm = FileManager.default
        var urls: [URL] = [
            home.appendingPathComponent(".local/bin"),
            home.appendingPathComponent(".volta/bin"),
            home.appendingPathComponent(".bun/bin"),
            home.appendingPathComponent(".local/share/mise/shims"),
            home.appendingPathComponent(".asdf/shims"),
            home.appendingPathComponent(".npm-global/bin"),
            home.appendingPathComponent(".local/share/fnm/aliases/default/bin"),
            home.appendingPathComponent("Library/Application Support/fnm/aliases/default/bin"),
        ]

        for fnmRoot in [
            home.appendingPathComponent(".local/share/fnm/node-versions"),
            home.appendingPathComponent("Library/Application Support/fnm/node-versions"),
        ] {
            for version in sortedSubdirectoriesDescending(at: fnmRoot, fm: fm) {
                urls.append(version.appendingPathComponent("installation/bin"))
            }
        }

        urls.append(home.appendingPathComponent(".nvm/current/bin"))
        let nvmVersions = sortedSubdirectoriesDescending(
            at: home.appendingPathComponent(".nvm/versions/node"), fm: fm)
        if !nvmVersions.isEmpty {
            let preferredPrefix = nvmDefaultVersionPrefix(
                at: home.appendingPathComponent(".nvm/alias/default"), fm: fm)
            if let preferredPrefix {
                let matching = nvmVersions.filter {
                    matchesVersionPrefix($0.lastPathComponent, preferredPrefix)
                }
                let others = nvmVersions.filter { !matchesVersionPrefix($0.lastPathComponent, preferredPrefix) }
                for dir in matching + others {
                    urls.append(dir.appendingPathComponent("bin"))
                }
            } else {
                for dir in nvmVersions {
                    urls.append(dir.appendingPathComponent("bin"))
                }
            }
        }

        urls.append(URL(fileURLWithPath: "/opt/homebrew/bin"))
        urls.append(URL(fileURLWithPath: "/usr/local/bin"))

        var seen = Set<String>()
        return urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    private static func sortedSubdirectoriesDescending(at root: URL, fm: FileManager) -> [URL] {
        guard
            let names = try? fm.contentsOfDirectory(atPath: root.path),
            !names.isEmpty
        else { return [] }
        return
            names
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedDescending }
            .map { root.appendingPathComponent($0) }
    }

    private static func nvmDefaultVersionPrefix(at aliasFile: URL, fm: FileManager) -> String? {
        guard
            let attrs = try? fm.attributesOfItem(atPath: aliasFile.path),
            attrs[.type] as? FileAttributeType == .typeRegular,
            let size = attrs[.size] as? Int, size > 0, size <= 128,
            let raw = try? String(contentsOf: aliasFile, encoding: .utf8)
        else { return nil }
        let token =
            raw.split(whereSeparator: \.isNewline).first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !token.isEmpty else { return nil }
        if token.first?.isNumber == true { return "v" + token }
        if token.hasPrefix("v"), token.dropFirst().first?.isNumber == true { return token }
        return nil
    }

    private static func matchesVersionPrefix(_ folderName: String, _ prefix: String) -> Bool {
        folderName == prefix || folderName.hasPrefix(prefix + ".")
    }

    private static func isTrustedDirectory(_ url: URL, uid: uid_t = getuid()) -> Bool {
        let resolved = url.resolvingSymlinksInPath()
        guard
            let attrs = try? FileManager.default.attributesOfItem(atPath: resolved.path),
            attrs[.type] as? FileAttributeType == .typeDirectory,
            let owner = attrs[.ownerAccountID] as? UInt32, owner == uid || owner == 0,
            let mode = attrs[.posixPermissions] as? Int, mode & 0o002 == 0
        else { return false }
        return true
    }

    private let directoryProvider: @Sendable () -> [URL]
    private let timeout: TimeInterval
    private let running = ProcessSlot()
    private let workQueue = DispatchQueue(label: "MacPulse.AgentClient", qos: .utility)

    public init(directories: [URL]? = nil, timeout: TimeInterval = 10) {
        if let directories {
            self.directoryProvider = { directories }
        } else {
            self.directoryProvider = { Self.defaultDirectories }
        }
        self.timeout = timeout
    }

    /// Signals any active subprocess to stop immediately without blocking the caller or `@MainActor`.
    public func cancel() { running.stop() }

    /// Permanently disables future subprocess launches and terminates any active subprocess without blocking.
    public func shutdown() { running.stop(permanent: true) }

    public func executable(_ p: Provider) -> URL? {
        executableAndSearchPath(p)?.executable
    }

    public func executables() -> [Provider: URL] {
        let uid = getuid()
        let trusted = directoryProvider().filter { Self.isTrustedDirectory($0, uid: uid) }
        var found = [Provider: URL]()
        for provider in Provider.allCases {
            for dir in trusted {
                if let url = Self.verifiedExecutable(in: dir, binary: provider.binary, uid: uid) {
                    found[provider] = url
                    break
                }
            }
        }
        return found
    }

    private static func verifiedExecutable(in dir: URL, binary: String, uid: uid_t) -> URL? {
        let url = dir.appendingPathComponent(binary).resolvingSymlinksInPath()
        guard let a = try? FileManager.default.attributesOfItem(atPath: url.path),
            a[.type] as? FileAttributeType == .typeRegular,
            let owner = a[.ownerAccountID] as? UInt32, owner == uid || owner == 0,
            let mode = a[.posixPermissions] as? Int, mode & 0o002 == 0,
            FileManager.default.isExecutableFile(atPath: url.path)
        else { return nil }
        return url
    }

    private func executableAndSearchPath(_ p: Provider) -> (executable: URL, searchPath: String)? {
        let uid = getuid()
        let candidates = directoryProvider()
        for dir in candidates where Self.isTrustedDirectory(dir, uid: uid) {
            guard let url = Self.verifiedExecutable(in: dir, binary: p.binary, uid: uid) else { continue }
            return (url, subprocessPath(for: url, candidates: candidates, uid: uid))
        }
        return nil
    }

    private func subprocessPath(for exe: URL, candidates: [URL], uid: uid_t) -> String {
        let fallbacks = [
            URL(fileURLWithPath: "/opt/homebrew/bin"),
            URL(fileURLWithPath: "/usr/local/bin"),
            URL(fileURLWithPath: "/usr/bin"),
            URL(fileURLWithPath: "/bin"),
        ]
        var seen = Set<String>()
        var paths: [String] = []
        for dir in [exe.deletingLastPathComponent()] + candidates + fallbacks
        where Self.isTrustedDirectory(dir, uid: uid) {
            let resolved = dir.resolvingSymlinksInPath().path
            if seen.insert(resolved).inserted {
                paths.append(resolved)
            }
        }
        return paths.joined(separator: ":")
    }

    func login(_ p: Provider) -> Login { inspect(p).status }

    public func inspect(_ p: Provider) -> AgentInspection {
        inspect(p, ticket: running.issueTicket())
    }

    private func inspect(_ p: Provider, ticket: RequestTicket) -> AgentInspection {
        guard !running.isTicketCancelled(ticket) else {
            return AgentInspection(status: .unknown, executable: executable(p))
        }
        guard let resolved = executableAndSearchPath(p) else { return AgentInspection(status: .missing) }
        guard !running.isTicketCancelled(ticket),
            let (data, code) = try? run(
                resolved.executable, p.authArgs, searchPath: resolved.searchPath,
                rpc: false, mergeError: p != .claude, ticket: ticket)
        else {
            return AgentInspection(status: .unknown, executable: resolved.executable)
        }
        let state = AgentParser.login(p, data, code)
        return AgentInspection(
            status: state, executable: resolved.executable,
            account: state == .authorized ? AgentParser.identity(p, data) : nil)
    }

    public func inspectAsync(_ p: Provider) async -> AgentInspection {
        if Task.isCancelled { return AgentInspection(status: .unknown, executable: executable(p)) }
        let ticket = running.issueTicket()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                workQueue.async { [self] in
                    continuation.resume(returning: self.inspect(p, ticket: ticket))
                }
            }
        } onCancel: {
            if ticket.flag.cancel() {
                self.running.stop(ticketID: ticket.id)
            }
        }
    }

    public func fetch(_ p: Provider) throws -> Groups {
        try fetch(p, ticket: running.issueTicket())
    }

    private func fetch(_ p: Provider, ticket: RequestTicket) throws -> Groups {
        if running.isTicketCancelled(ticket) { throw AgentFailure.cancelled }
        guard p != .claude, let resolved = executableAndSearchPath(p) else { throw AgentFailure.unavailable }
        let (data, code) = try run(
            resolved.executable, p == .agy ? ["usage", "--json"] : ["app-server"],
            searchPath: resolved.searchPath, rpc: p == .codex, ticket: ticket)
        if let delay = AgentParser.retryDelay(data) { throw AgentFailure.limited(delay) }
        guard code == 0 else { throw AgentFailure.offline }
        return try AgentParser.quotas(p, data)
    }

    public func fetchAsync(_ p: Provider) async throws -> Groups {
        try Task.checkCancellation()
        let ticket = running.issueTicket()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                workQueue.async { [self] in
                    continuation.resume(with: Result { try self.fetch(p, ticket: ticket) })
                }
            }
        } onCancel: {
            if ticket.flag.cancel() {
                self.running.stop(ticketID: ticket.id)
            }
        }
    }

    private func run(
        _ exe: URL, _ args: [String], searchPath: String, rpc: Bool, mergeError: Bool = false,
        ticket: RequestTicket
    ) throws -> (Data, Int32) {
        let proc = Process()
        let input = Pipe()
        let output = Pipe()
        proc.executableURL = exe
        proc.currentDirectoryURL = URL(fileURLWithPath: "/")
        proc.arguments = args
        proc.environment = [
            "HOME": FileManager.default.homeDirectoryForCurrentUser.path,
            "PATH": searchPath,
            "LANG": "en_US.UTF-8",
            "USER": NSUserName(),
        ]
        proc.standardInput = input
        proc.standardOutput = output
        proc.standardError = mergeError ? output : FileHandle.nullDevice

        try running.start(proc, ticket: ticket)
        let writer = input.fileHandleForWriting
        let reader = output.fileHandleForReading
        defer {
            try? writer.close()
            running.finish(ticket.id, process: proc)
            try? reader.close()
        }

        let fd = reader.fileDescriptor
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        func send(_ line: String) throws { try writer.write(contentsOf: Data((line + "\n").utf8)) }
        if rpc {
            try send(
                #"{"method":"initialize","id":1,"params":{"clientInfo":{"name":"mac_pulse","title":"Mac Pulse","version":"1.0.0"}}}"#
            )
        } else {
            try writer.close()
        }

        var bytes = Data()
        var buffer = [UInt8](repeating: 0, count: 8192)
        var total = 0
        var waitingForInit = true
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            if running.isCancelled(ticket) { throw AgentFailure.cancelled }
            var event = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&event, 1, 50) > 0 else { continue }
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 {
                if running.isCancelled(ticket) { throw AgentFailure.cancelled }
                if proc.isRunning {
                    usleep(10000)
                    continue
                }
                if rpc { throw AgentFailure.offline }
                return (bytes, proc.terminationStatus)
            }
            total += n
            guard total <= 524288 else { throw AgentFailure.malformed }
            bytes.append(contentsOf: buffer.prefix(n))
            if !rpc { continue }
            while let end = bytes.firstIndex(of: 10) {
                let line = bytes[..<end]
                bytes.removeSubrange(...end)
                guard let obj = try? JSONSerialization.jsonObject(with: line) as? Object,
                    let id = obj["id"] as? Int
                else { continue }
                if let error = obj["error"] as? Object {
                    if let delay = AgentParser.retryDelay(try JSONSerialization.data(withJSONObject: error)) {
                        throw AgentFailure.limited(delay)
                    }
                    throw AgentFailure.offline
                }
                if id == 1 && waitingForInit && obj["result"] != nil {
                    waitingForInit = false
                    try send(#"{"method":"initialized","params":{}}"#)
                    try send(#"{"method":"account/rateLimits/read","id":2,"params":{}}"#)
                } else if id == 2 && !waitingForInit, let result = obj["result"] as? Object {
                    return (try JSONSerialization.data(withJSONObject: result), 0)
                }
            }
        }
        if running.isCancelled(ticket) { throw AgentFailure.cancelled }
        throw AgentFailure.timeout
    }
}

private final class CancellationFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }

    func cancel() -> Bool {
        lock.withLock {
            guard !cancelled else { return false }
            cancelled = true
            return true
        }
    }
}

private struct RequestTicket: Sendable {
    let id: UInt64
    let epoch: UInt64
    let flag: CancellationFlag
}

// One short-lived request at a time. Never signal unrelated CLI sessions or sleep inside a lock.
private final class ProcessSlot: @unchecked Sendable {
    private struct Active {
        let token: UInt64
        let process: Process
        var cancelled = false
    }

    private let lock = NSLock()
    private var current: Active?
    private var nextToken: UInt64 = 0
    private var cancelEpoch: UInt64 = 0
    private var disabled = false

    func issueTicket() -> RequestTicket {
        lock.withLock {
            nextToken &+= 1
            return RequestTicket(id: nextToken, epoch: cancelEpoch, flag: CancellationFlag())
        }
    }

    func isTicketCancelled(_ ticket: RequestTicket) -> Bool {
        ticket.flag.isCancelled || lock.withLock { disabled || ticket.epoch != cancelEpoch }
    }

    func start(_ process: Process, ticket: RequestTicket) throws {
        try lock.withLock {
            guard !disabled, !ticket.flag.isCancelled, ticket.epoch == cancelEpoch,
                current == nil, !Task.isCancelled
            else {
                throw AgentFailure.cancelled
            }
            try process.run()
            current = Active(token: ticket.id, process: process)
        }
    }

    func isCancelled(_ ticket: RequestTicket) -> Bool {
        ticket.flag.isCancelled
            || lock.withLock {
                disabled || ticket.epoch != cancelEpoch || Task.isCancelled
                    || (current?.token == ticket.id ? current?.cancelled == true : true)
            }
    }

    func stop(ticketID: UInt64? = nil, permanent: Bool = false) {
        let process: Process? = lock.withLock {
            disabled = disabled || permanent
            if let ticketID {
                guard current?.token == ticketID else { return nil }
                current?.cancelled = true
                return current?.process
            }
            cancelEpoch &+= 1
            if current != nil { current?.cancelled = true }
            return current?.process
        }
        guard let process, process.isRunning else { return }
        process.terminate()
        let pid = process.processIdentifier
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.05) {
            if process.isRunning { kill(pid, SIGKILL) }
        }
    }

    func finish(_ token: UInt64, process: Process) {
        lock.withLock {
            if current?.token == token { current = nil }
        }
        if process.isRunning {
            // Allow processes reading stdin (e.g. JSON-RPC app-server) a brief window to exit on EOF.
            for _ in 0..<3 where process.isRunning { usleep(5000) }
            if process.isRunning {
                process.terminate()
                for _ in 0..<10 where process.isRunning { usleep(5000) }
            }
            if process.isRunning {
                kill(process.processIdentifier, SIGKILL)
            }
        }
        process.waitUntilExit()
    }
}
