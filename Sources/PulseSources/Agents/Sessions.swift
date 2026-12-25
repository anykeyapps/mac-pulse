import Darwin
import Foundation
import PulseCore

struct SessionFact {
    let provider: Provider
    let uid: uid_t
    let foreground: Bool
    let child: Bool
    static func active(_ facts: [SessionFact]?, uid: uid_t) -> Set<Provider>? {
        facts.map { Set($0.filter { $0.uid == uid && $0.foreground && !$0.child }.map(\.provider)) }
    }
}

public enum Sessions {
    static func matchProvider(comm: String, path: String?, executables: [Provider: URL]) -> Provider? {
        if let direct = Provider.allCases.first(where: { $0.binary == comm }) {
            return direct
        }
        guard let path, !path.isEmpty else { return nil }
        if let exact = Provider.allCases.first(where: { executables[$0]?.path == path }) {
            return exact
        }
        let url = URL(fileURLWithPath: path)
        if let byName = Provider.allCases.first(where: { $0.binary == url.lastPathComponent }) {
            return byName
        }
        let folder = url.deletingLastPathComponent().path
        return Provider.allCases.first { provider in
            guard let exec = executables[provider], exec.lastPathComponent != provider.binary else {
                return false
            }
            return exec.deletingLastPathComponent().path == folder
        }
    }

    static func isForegroundTerminalSession(
        tdev: dev_t, tpgid: pid_t, pgid: pid_t, ppid: pid_t, selfPID: pid_t, selfPGRP: pid_t
    ) -> Bool {
        tdev != -1 && tpgid == pgid && ppid != selfPID && pgid != selfPGRP
    }

    private static func executablePath(pid: pid_t) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let count = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard count > 0 else { return nil }
        return buffer.withUnsafeBufferPointer { ptr in
            ptr.baseAddress.map { String(cString: $0) }
        }
    }

    public static func active(executables: [Provider: URL] = [:]) -> Set<Provider>? {
        let uid = getuid()
        let selfPID = getpid()
        let selfPGRP = getpgrp()
        var mib = [CTL_KERN, KERN_PROC, KERN_PROC_UID, Int32(uid)]
        var length = 0
        guard sysctl(&mib, 4, nil, &length, nil, 0) == 0 else { return nil }
        let size = MemoryLayout<kinfo_proc>.stride
        var procs = Array(repeating: kinfo_proc(), count: length / size + 16)
        length = procs.count * size
        guard sysctl(&mib, 4, &procs, &length, nil, 0) == 0 else { return nil }
        let facts = procs.prefix(length / size).compactMap { k -> SessionFact? in
            let e = k.kp_eproc
            let pid = k.kp_proc.p_pid
            let child = e.e_ppid == selfPID || e.e_pgid == selfPGRP
            let foreground = isForegroundTerminalSession(
                tdev: e.e_tdev, tpgid: e.e_tpgid, pgid: e.e_pgid, ppid: e.e_ppid,
                selfPID: selfPID, selfPGRP: selfPGRP)
            var comm = k.kp_proc.p_comm
            let name = withUnsafeBytes(of: &comm) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            let path = (foreground && !child && !executables.isEmpty) ? executablePath(pid: pid) : nil
            guard let provider = matchProvider(comm: name, path: path, executables: executables) else {
                return nil
            }
            return SessionFact(provider: provider, uid: e.e_ucred.cr_uid, foreground: foreground, child: child)
        }
        return SessionFact.active(facts, uid: uid)
    }
}
