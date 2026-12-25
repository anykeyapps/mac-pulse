import Foundation
import PulseCore

public enum BridgeError: Error { case refused, incompatible, changed }
public struct ClaudeProfile: Sendable {
    let folder: URL
    public init() {
        self.init(folder: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude"))
    }
    init(folder: URL) { self.folder = folder }
    var dir: URL { folder.appendingPathComponent("mac-pulse") }
    private var file: URL { folder.appendingPathComponent("settings.json") }
    private var backup: URL { dir.appendingPathComponent("original.json") }
    private var helper: URL { dir.appendingPathComponent("bridge") }
    public var enabled: Bool { FileManager.default.fileExists(atPath: backup.path) }
    private func read(_ url: URL) throws -> Object {
        guard try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]).isSymbolicLink != true,
            let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? Object
        else { throw BridgeError.incompatible }
        return obj
    }
    private func write(_ value: Object, _ url: URL) throws {
        try JSONSerialization.data(
            withJSONObject: value, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        ).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
    public func enable(consent: Bool, tool: URL) throws {
        guard consent else { throw BridgeError.refused }
        let fm = FileManager.default
        guard !enabled else { throw BridgeError.changed }
        let existed = fm.fileExists(atPath: file.path)
        var settings = try existed ? read(file) : [:]
        let initial = settings as NSDictionary
        var line: Object = ["type": "command"]
        var prior = "/bin/cat >/dev/null"
        if let old = settings["statusLine"] {
            guard let obj = old as? Object, obj["type"] as? String == "command",
                let s = obj["command"] as? String, !s.isEmpty, !s.contains("mac-pulse/bridge")
            else { throw BridgeError.incompatible }
            line = obj
            prior = s
        }
        try fm.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let attrs = try fm.attributesOfItem(atPath: dir.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory,
            attrs[.ownerAccountID] as? UInt32 == getuid(),
            attrs[.posixPermissions] as? Int == 0o700
        else { throw BridgeError.incompatible }
        // Claude runs the existing command in its own shell. Mac Pulse never evaluates it.
        let tap = #"/usr/bin/tee >("$1" >/dev/null 2>&1 || /bin/cat >/dev/null)"#
        let path = "'" + helper.path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        line["command"] = "/bin/bash -c '" + tap + "' pulse " + path + " | (\n" + prior + "\n)"
        guard !fm.fileExists(atPath: helper.path) else { throw BridgeError.changed }
        try fm.copyItem(at: tool, to: helper)
        let identity = try helperIdentity()
        do {
            try write(
                ["before": settings["statusLine"] ?? NSNull(), "installed": line, "helper": identity], backup)
            guard existed == fm.fileExists(atPath: file.path) else { throw BridgeError.changed }
            if existed, try read(file) as NSDictionary != initial { throw BridgeError.changed }
            settings["statusLine"] = line
            try write(settings, file)
        } catch {
            if (try? read(file)["statusLine"] as? NSDictionary) != line as NSDictionary {
                if (try? helperIdentity()) == identity { try? fm.removeItem(at: helper) }
                try? fm.removeItem(at: backup)
            }
            throw error
        }
    }
    private func helperIdentity() throws -> String {
        let attrs = try FileManager.default.attributesOfItem(atPath: helper.path)
        guard attrs[.type] as? FileAttributeType == .typeRegular,
            let inode = attrs[.systemFileNumber] as? NSNumber, let size = attrs[.size] as? NSNumber,
            let modified = attrs[.modificationDate] as? Date
        else { throw BridgeError.changed }
        return [inode.stringValue, size.stringValue, String(modified.timeIntervalSince1970)].joined(
            separator: "-")
    }
    public func refreshHelperIfNeeded(tool: URL) throws {
        guard enabled else { return }
        var saved = try read(backup)
        guard let expectedID = saved["helper"] as? String,
            (try? helperIdentity()) == expectedID
        else { return }
        let desired = try Data(contentsOf: tool)
        if (try? Data(contentsOf: helper)) == desired { return }
        try desired.write(to: helper, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: helper.path)
        saved["helper"] = try helperIdentity()
        try write(saved, backup)
    }

    public func disable() throws {
        let saved = try read(backup)
        var settings = try read(file)
        guard let installed = saved["installed"] as? NSDictionary,
            settings["statusLine"] as? NSDictionary == installed
        else { throw BridgeError.changed }
        settings["statusLine"] = saved["before"] is NSNull ? nil : saved["before"]
        try write(settings, file)
        try FileManager.default.removeItem(at: backup)
        if let id = saved["helper"] as? String, (try? helperIdentity()) == id {
            try? FileManager.default.removeItem(at: helper)
        }
    }

    private var fifo: String { dir.appendingPathComponent("events").path }
    public func forward(_ data: Data) {
        guard let quotas = try? AgentParser.quotas(.claude, data)[""], !quotas.isEmpty,
            let payload = try? JSONEncoder().encode(ClaudeEvent(date: Date(), windows: quotas)),
            payload.count < 512
        else { return }
        let fd = open(fifo, O_WRONLY | O_NONBLOCK | O_NOFOLLOW)
        guard fd >= 0 else { return }
        defer { close(fd) }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFIFO, info.st_uid == getuid() else { return }
        _ = (payload + Data([10])).withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
    }
    public func listen(_ receive: @escaping @Sendable (ClaudeEvent) -> Void) -> DispatchSourceRead? {
        guard enabled, mkfifo(fifo, 0o600) == 0 || errno == EEXIST else { return nil }
        let fd = open(fifo, O_RDWR | O_NONBLOCK | O_NOFOLLOW)
        var info = stat()
        guard fd >= 0 else { return nil }
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFIFO, info.st_uid == getuid() else {
            close(fd)
            return nil
        }
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .utility))
        source.setEventHandler {
            var bytes = [UInt8](repeating: 0, count: 8192)
            let n = Darwin.read(fd, &bytes, bytes.count)
            guard n > 0 else { return }
            for line in bytes.prefix(n).split(separator: 10) {
                if let event = try? JSONDecoder().decode(ClaudeEvent.self, from: Data(line)),
                    abs(event.date.timeIntervalSinceNow) < 60
                {
                    receive(event)
                }
            }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
        return source
    }
}
public struct ClaudeEvent: Codable, Sendable {
    public let date: Date
    public let windows: [QuotaWindow]
}
