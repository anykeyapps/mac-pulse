import Foundation
import PulseCore
import Testing

@testable import PulseSources

struct AgentTests {
    func data(_ s: String) -> Data { Data(s.utf8) }
    @Test func login() {
        #expect(AgentParser.login(.codex, data("Logged in using ChatGPT"), 0) == .authorized)
        #expect(AgentParser.login(.codex, data("Logged in using an API key"), 0) == .signedOut)
        #expect(AgentParser.login(.agy, data("Not logged in"), 1) == .signedOut)
        #expect(AgentParser.login(.agy, data("Logged in as user"), 0) == .authorized)
        #expect(AgentParser.login(.claude, data(#"{"loggedIn":false}"#), 1) == .signedOut)
        #expect(AgentParser.login(.claude, data(#"{"loggedIn":1}"#), 0) == .unknown)
        #expect(
            AgentParser.login(.claude, data(#"{"loggedIn":true,"authMethod":"claude.ai"}"#), 0) == .authorized)
        #expect(AgentParser.login(.codex, data("connection failed"), 1) == .unknown)
        #expect(AgentParser.login(.agy, data("unknown option"), 1) == .unknown)
        #expect(
            AgentParser.login(
                .agy,
                data("  ✓ Signed in as user@example.invalid (OAuth)\nNote: API key is not configured"),
                0
            ) == .authorized)
        #expect(AgentParser.login(.codex, data("Logged in as user@example.invalid"), 0) == .authorized)
    }
    @Test func groups() throws {
        let c = data(
            #"{"rateLimitsByLimitId":{"codex":{"secondary":{"usedPercent":36,"windowDurationMins":300},"primary":{"usedPercent":100,"windowDurationMins":10080,"resetsAt":42}},"other":{"primary":{"usedPercent":7,"windowDurationMins":55}}},"rateLimits":{}}"#
        )
        let g = try AgentParser.quotas(.codex, c)
        #expect(g.count == 2)
        #expect(g["codex"]?.map(\.remaining) == [64, 0])
        #expect(g["codex"]?.last?.expired(Date(timeIntervalSince1970: 42)) == true)
        let a = data(
            #"{"command":{"data":{"groups":[{"name":"Gemini","buckets":[{"window":"5h","remaining_fraction":0.81,"reset_time":"2027-01-01T00:00:00Z"},{"window":"weekly","remaining_fraction":0.56}]},{"name":"Other","buckets":[{"window":"weekly","remaining_count":5}]}]}}}"#
        )
        let groups = try AgentParser.quotas(.agy, a)
        #expect(groups["Gemini"]?.first?.remaining == 81)
        #expect(groups["Gemini"]?.first?.reset != nil)
        #expect(groups["Other"]?.first?.remaining == 5)
        #expect(groups["Other"]?.first?.used == nil)
        #expect(throws: AgentFailure.self) { try AgentParser.quotas(.agy, data("{}")) }
        let event = data(
            #"{"secret":"not sent","rate_limits":{"seven_day":{"used_percentage":36,"resets_at":42}}}"#)
        let w = try AgentParser.quotas(.claude, event)
        #expect(w[""]?.count == 1)
        #expect(w[""]?.first?.remaining == 64)
        #expect(try AgentParser.quotas(.claude, data("{}")).isEmpty)
    }
    @Test func antigravityUsageFromCLI() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("agy")
        try data(
            """
            #!/bin/sh
            case "$*" in
            'login --status') echo 'Signed in as test@example.invalid (OAuth)' ;;
            'usage --json') cat <<'JSON'
            {"command":{"name":"usage","data":{"groups":[
              {"name":"Gemini Models","buckets":[
                {"window":"weekly","remaining_fraction":0.375,"reset_time":"2030-01-03T08:30:00Z"},
                {"window":"5h","remaining_fraction":0.8125,"reset_time":"2030-01-01T04:00:00Z"}]},
              {"name":"Claude and GPT models","buckets":[
                {"window":"weekly","remaining_fraction":1},{"window":"5h","remaining_fraction":1}]}
            ]}}}
            JSON
            ;;
            *) exit 2 ;;
            esac
            """
        ).write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exe.path)
        let client = AgentClient(directories: [dir], timeout: 5)
        #expect(client.inspect(.agy).status == .authorized)
        let groups = try client.fetch(.agy)
        let gemini = try #require(groups["Gemini Models"])
        #expect(gemini.map(\.seconds) == [18000, 604800])
        #expect(gemini.map(\.remaining) == [81.25, 37.5])
        #expect(gemini.first?.reset == Date(timeIntervalSince1970: 1_893_470_400))
        let other = try #require(groups["Claude and GPT models"])
        #expect(other.map(\.remaining) == [100, 100])
        #expect(other.allSatisfy { $0.reset == nil })
    }

    @Test func codexWeeklyOnly() throws {
        let weekly = #"{"primary":{"usedPercent":27,"windowDurationMins":10080},"secondary":null}"#
        for reply in [
            #"{"rateLimits":\#(weekly)}"#,
            #"{"rateLimitsByLimitId":{"codex":\#(weekly)}}"#,
        ] {
            let windows = try #require(try AgentParser.quotas(.codex, data(reply))["codex"])
            #expect(windows.map(\.seconds) == [604800])
            #expect(windows.map(\.remaining) == [73])
        }
    }

    @Test func fractionalResetAndInvalidDuration() throws {
        let windows = data(
            #"{"groups":[{"name":"test","buckets":[{"window":"5h","remaining_fraction":0.0,"reset_time":"2027-01-01T00:00:00.123Z"}]}]}"#
        )
        let quota = try #require(try AgentParser.quotas(.agy, windows)["test"]?.first)
        #expect(quota.remaining == 0)
        #expect(quota.reset != nil)
        let invalid = data(#"{"rateLimits":{"primary":{"usedPercent":0,"windowDurationMins":true}}}"#)
        #expect(try AgentParser.quotas(.codex, invalid).isEmpty)
    }
    @Test func session() {
        let user = SessionFact(provider: .codex, uid: 7, foreground: true, child: false)
        let excluded = [
            SessionFact(provider: .codex, uid: 8, foreground: true, child: false),
            SessionFact(provider: .codex, uid: 7, foreground: false, child: false),
            SessionFact(provider: .codex, uid: 7, foreground: true, child: true),
        ]
        #expect(SessionFact.active(nil, uid: 7) == nil)
        #expect(SessionFact.active(excluded, uid: 7) == [])
        #expect(SessionFact.active(excluded + [user, user], uid: 7) == [.codex])
        #expect(SessionFact.active([user], uid: 7) == [.codex])

        let claudeResolved = URL(fileURLWithPath: "/Users/test/.local/share/claude/versions/2.1.337")
        let codexResolved = URL(fileURLWithPath: "/Users/test/.codex/releases/0.180.0/bin/codex")
        let known: [Provider: URL] = [.claude: claudeResolved, .codex: codexResolved]
        #expect(
            Sessions.matchProvider(
                comm: "2.1.337",
                path: "/Users/test/.local/share/claude/versions/2.1.337",
                executables: known
            ) == .claude)
        #expect(
            Sessions.matchProvider(
                comm: "2.1.336",
                path: "/Users/test/.local/share/claude/versions/2.1.336",
                executables: known
            ) == .claude)
        #expect(
            Sessions.matchProvider(
                comm: "zsh",
                path: "/bin/zsh",
                executables: known
            ) == nil)
        #expect(
            Sessions.isForegroundTerminalSession(
                tdev: 12, tpgid: 500, pgid: 500, ppid: 499, selfPID: 999, selfPGRP: 888))
        #expect(
            !Sessions.isForegroundTerminalSession(
                tdev: 12, tpgid: 500, pgid: 888, ppid: 499, selfPID: 999, selfPGRP: 888))
        #expect(
            !Sessions.isForegroundTerminalSession(
                tdev: 12, tpgid: 888, pgid: 888, ppid: 499, selfPID: 999, selfPGRP: 888))
        #expect(
            !Sessions.isForegroundTerminalSession(
                tdev: -1, tpgid: 500, pgid: 500, ppid: 499, selfPID: 999, selfPGRP: 888))
    }
    @Test func fakeCLI() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let cli = AgentClient(directories: [dir], timeout: 10)
        #expect(cli.login(.agy) == .missing)
        let exe = dir.appendingPathComponent("agy")
        func install(_ body: String) throws {
            try data("#!/bin/sh\n" + body).write(to: exe)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exe.path)
        }
        try install("echo 'Logged in as test'")
        #expect(cli.login(.agy) == .authorized)
        try install("echo 'Not logged in'; exit 1")
        #expect(cli.login(.agy) == .signedOut)
        try install("exec /bin/sleep 3")
        let start = Date()
        #expect(throws: AgentFailure.timeout) { try AgentClient(directories: [dir], timeout: 0.2).fetch(.agy) }
        #expect(Date().timeIntervalSince(start) < 1.5)
        try FileManager.default.removeItem(at: exe)
        #expect(cli.login(.agy) == .missing)
    }
}

extension AgentTests {
    @Test func consent() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let profile = ClaudeProfile(folder: home)
        let file = home.appendingPathComponent("settings.json")
        let initial = data(#"{"other":true,"statusLine":{"type":"command","command":"cat","padding":1}}"#)
        try initial.write(to: file)
        let tool = home.appendingPathComponent("sender")
        try data("#!/bin/sh\nexit 1").write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        #expect(throws: BridgeError.self) { try profile.enable(consent: false, tool: tool) }
        #expect(try Data(contentsOf: file) == initial)
        try profile.enable(consent: true, tool: tool)
        #expect(profile.enabled)
        let new = try Data(contentsOf: file)
        let obj = try #require(try JSONSerialization.jsonObject(with: new) as? [String: Any])
        let line = try #require(obj["statusLine"] as? [String: Any])
        let cmd = try #require(line["command"] as? String)
        #expect(line["padding"] as? Int == 1)
        let p = Process()
        let inpipe = Pipe()
        let out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", cmd]
        p.standardInput = inpipe
        p.standardOutput = out
        try p.run()
        let input = data("payload\n\n")
        try inpipe.fileHandleForWriting.write(contentsOf: input)
        try inpipe.fileHandleForWriting.close()
        p.waitUntilExit()
        #expect(out.fileHandleForReading.readDataToEndOfFile() == input)
        try profile.disable()
        #expect(!profile.enabled)
        let restored = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? NSDictionary
        #expect(restored == (try JSONSerialization.jsonObject(with: initial) as? NSDictionary))
        try profile.enable(consent: true, tool: tool)
        try data("{}").write(to: file)
        #expect(throws: BridgeError.self) { try profile.disable() }
        #expect(try Data(contentsOf: file) == data("{}"))
    }
}
extension AgentTests {
    @Test func rpc() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("codex")
        try data(
            #"""
            #!/bin/sh
            read init
            case "$init" in *initialize*) echo '{"id":1,"result":{}}';; *) exit 2;; esac
            read ready
            read request
            case "$request" in *account/rateLimits/read*) echo '{"id":2,"result":{"rateLimits":{"primary":{"usedPercent":90,"windowDurationMins":300}}}}';; *) exit 3;; esac
            """#
        ).write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exe.path)
        let result = try AgentClient(directories: [dir], timeout: 3).fetch(.codex)
        #expect(result["codex"]?.first?.remaining == 10)
    }
}
extension AgentTests {
    @Test func bridgeCollision() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let dir = home.appendingPathComponent("mac-pulse")
        let path = dir.appendingPathComponent("bridge")
        let fm = FileManager.default
        try fm.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: home) }
        try data("owned").write(to: path)
        let profile = ClaudeProfile(folder: home)
        let tool = home.appendingPathComponent("tool")
        try data("version1").write(to: tool)
        #expect(throws: BridgeError.self) { try profile.enable(consent: true, tool: tool) }
        #expect(try Data(contentsOf: path) == data("owned"))
        guard !profile.enabled else { return }
        try fm.removeItem(at: path)
        try profile.enable(consent: true, tool: tool)
        try data("changed").write(to: path, options: .atomic)
        try profile.disable()
        #expect(try Data(contentsOf: path) == data("changed"))
    }
}
extension AgentTests {
    @Test func shutdownBlocksNewRequests() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let script = home.appendingPathComponent("agy")
        try data("#!/bin/sh\necho 'Logged in as test'").write(to: script)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        let client = AgentClient(directories: [home], timeout: 1)
        client.shutdown()
        #expect(throws: AgentFailure.cancelled) { try client.fetch(.agy) }
    }
}
extension AgentTests {
    @Test func accountEvidence() {
        let agy = AgentParser.identity(.agy, data("Logged in as alpha"))
        #expect(agy != nil)
        #expect(agy == AgentParser.identity(.agy, data("Logged in as alpha\n")))
        #expect(agy == AgentParser.identity(.agy, data("  ✓ Logged in as alpha (OAuth)\n")))
        #expect(agy != AgentParser.identity(.agy, data("Logged in as beta")))
        #expect(AgentParser.identity(.codex, data("Logged in using ChatGPT")) == nil)
        #expect(AgentParser.identity(.codex, data("Logged in as user@example.test")) != nil)
        let a = AgentParser.identity(.claude, data(#"{"loggedIn":true,"email":"a@example.test","extra":3}"#))
        #expect(a != nil)
        #expect(a != AgentParser.identity(.claude, data(#"{"loggedIn":true,"email":"b@example.test"}"#)))
        #expect(a == AgentParser.identity(.claude, data(#"{"loggedIn":true,"email":"a@example.test"}"#)))
    }
    @Test func serverDelay() {
        let response = data(#"{"code":429,"data":{"retryAfterSeconds":90}}"#)
        #expect(AgentParser.retryDelay(response) == 90)
        #expect(AgentParser.retryDelay(data(#"{"retry_after":-4}"#)) == nil)
    }
}
extension AgentTests {
    @Test func localClaudeEvents() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }
        let profile = ClaudeProfile(folder: home)
        let tool = home.appendingPathComponent("helper")
        try data("local mock").write(to: tool)
        try profile.enable(consent: true, tool: tool)
        let payload = data(
            #"{"other":"private","rate_limits":{"five_hour":{"used_percentage":36},"seven_day":{"used_percentage":100}}}"#
        )
        profile.forward(payload)
        let arrived = DispatchSemaphore(value: 0)
        let reader = try #require(
            profile.listen { event in
                #expect(event.windows.map(\.remaining) == [64, 0])
                let raw = try? JSONEncoder().encode(event)
                #expect(!String(decoding: raw ?? Data(), as: UTF8.self).contains("private"))
                arrived.signal()
            })
        defer { reader.cancel() }
        profile.forward(payload)
        #expect(arrived.wait(timeout: .now() + 2) == .success)
        try profile.disable()
        let settings =
            try JSONSerialization.jsonObject(
                with: Data(contentsOf: home.appendingPathComponent("settings.json"))) as? [String: Any]
        #expect(settings?["statusLine"] == nil)
    }

    @Test func asyncFetchCancellationDoesNotBlockCaller() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let exe = dir.appendingPathComponent("agy")
        try data("#!/bin/sh\ntrap '' TERM\nexec /bin/sleep 5\n").write(to: exe)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: exe.path)

        let client = AgentClient(directories: [dir], timeout: 5)
        let started = Date()
        let task = Task {
            try await client.fetchAsync(.agy)
        }
        try await Task.sleep(for: .milliseconds(60))
        let cancelStart = Date()
        task.cancel()
        let cancelCallElapsed = Date().timeIntervalSince(cancelStart)
        #expect(cancelCallElapsed < 0.02)

        await #expect(throws: AgentFailure.cancelled) {
            _ = try await task.value
        }
        #expect(Date().timeIntervalSince(started) < 1.0)
    }

    @Test func cancellingQueuedAsyncRequestDoesNotKillActiveRequestOrLaunchCancelledOne() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let agyLog = dir.appendingPathComponent("agy.runs")
        let codexLog = dir.appendingPathComponent("codex.runs")
        let agy = dir.appendingPathComponent("agy")
        try data(
            """
            #!/bin/sh
            printf . >> "\(agyLog.path)"
            /bin/sleep 0.25
            echo '{"groups":[{"name":"Gemini","buckets":[{"window":"5h","remaining_fraction":0.75}]}]}'
            """
        ).write(to: agy)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: agy.path)

        let codex = dir.appendingPathComponent("codex")
        try data(
            """
            #!/bin/sh
            printf . >> "\(codexLog.path)"
            echo 'Logged in using ChatGPT'
            """
        ).write(to: codex)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: codex.path)

        let client = AgentClient(directories: [dir], timeout: 5)
        let first = Task { try await client.fetchAsync(.agy) }
        try await Task.sleep(for: .milliseconds(50))

        let second = Task { await client.inspectAsync(.codex) }
        try await Task.sleep(for: .milliseconds(20))
        second.cancel()

        let firstResult = try await first.value
        #expect(firstResult["Gemini"]?.first?.remaining == 75)

        let secondResult = await second.value
        #expect(secondResult.status == .unknown)
        #expect(!FileManager.default.fileExists(atPath: codexLog.path))
    }

    @Test func refreshHelperUpdatesUntouchedBridgeAndPreservesExternalEdits() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        try fm.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: home) }

        let profile = ClaudeProfile(folder: home)
        let helperPath = profile.dir.appendingPathComponent("bridge")
        let v1 = home.appendingPathComponent("tool-v1")
        let v2 = home.appendingPathComponent("tool-v2")
        let v3 = home.appendingPathComponent("tool-v3")
        try data("bridge-v1").write(to: v1)
        try data("bridge-v2-updated").write(to: v2)
        try data("bridge-v3").write(to: v3)
        for url in [v1, v2, v3] {
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
        }

        try profile.enable(consent: true, tool: v1)
        #expect(try Data(contentsOf: helperPath) == data("bridge-v1"))

        try profile.refreshHelperIfNeeded(tool: v2)
        #expect(try Data(contentsOf: helperPath) == data("bridge-v2-updated"))

        // Disconnecting after an automatic helper upgrade must still remove the helper cleanly.
        try profile.disable()
        #expect(!fm.fileExists(atPath: helperPath.path))

        // Re-enable and simulate an external modification to the helper binary.
        try profile.enable(consent: true, tool: v2)
        try data("user-custom-helper").write(to: helperPath, options: .atomic)
        try profile.refreshHelperIfNeeded(tool: v3)
        #expect(try Data(contentsOf: helperPath) == data("user-custom-helper"))
    }

    @Test func toolchainDirectoryDiscoveryOrdersShimsAndVersionedNodeManagers() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: home) }

        let subpaths = [
            ".local/bin",
            ".volta/bin",
            ".bun/bin",
            ".local/share/mise/shims",
            ".asdf/shims",
            ".npm-global/bin",
            ".local/share/fnm/aliases/default/bin",
            ".local/share/fnm/node-versions/v20.10.0/installation/bin",
            ".local/share/fnm/node-versions/v22.2.0/installation/bin",
            ".nvm/versions/node/v18.19.0/bin",
            ".nvm/versions/node/v20.11.0/bin",
            ".nvm/versions/node/v22.14.0/bin",
            ".nvm/alias",
        ]
        for sub in subpaths {
            try fm.createDirectory(
                at: home.appendingPathComponent(sub),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
        try data("20\n").write(to: home.appendingPathComponent(".nvm/alias/default"))

        let dirs = AgentClient.defaultDirectories(home: home).map(\.path)
        let expectedOrder = [
            home.appendingPathComponent(".local/bin").path,
            home.appendingPathComponent(".volta/bin").path,
            home.appendingPathComponent(".bun/bin").path,
            home.appendingPathComponent(".local/share/mise/shims").path,
            home.appendingPathComponent(".asdf/shims").path,
            home.appendingPathComponent(".npm-global/bin").path,
            home.appendingPathComponent(".local/share/fnm/aliases/default/bin").path,
            home.appendingPathComponent(".local/share/fnm/node-versions/v22.2.0/installation/bin").path,
            home.appendingPathComponent(".local/share/fnm/node-versions/v20.10.0/installation/bin").path,
            home.appendingPathComponent(".nvm/versions/node/v20.11.0/bin").path,
            home.appendingPathComponent(".nvm/versions/node/v22.14.0/bin").path,
            home.appendingPathComponent(".nvm/versions/node/v18.19.0/bin").path,
            "/opt/homebrew/bin",
            "/usr/local/bin",
        ]
        let indices = expectedOrder.compactMap(dirs.firstIndex(of:))
        #expect(indices.count == expectedOrder.count)
        #expect(indices == indices.sorted())
    }

    @Test func envRuntimeResolvesAcrossTrustedCandidateDirectoriesAndSkipsWorldWritablePath() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let fm = FileManager.default
        defer { try? fm.removeItem(at: root) }

        let unsafeBin = root.appendingPathComponent("unsafe-bin")
        let localBin = root.appendingPathComponent("local-bin")
        let nvmNodeBin = root.appendingPathComponent("nvm-node-bin")
        for dir in [unsafeBin, localBin, nvmNodeBin] {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        try fm.setAttributes([.posixPermissions: 0o777], ofItemAtPath: unsafeBin.path)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: localBin.path)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: nvmNodeBin.path)

        let badRuntime = unsafeBin.appendingPathComponent("mocknode")
        try data("#!/bin/sh\necho 'compromised'; exit 99\n").write(to: badRuntime)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: badRuntime.path)

        let goodRuntime = nvmNodeBin.appendingPathComponent("mocknode")
        try data(
            """
            #!/bin/sh
            case ":$PATH:" in
              *":\(unsafeBin.path):"*) exit 98 ;;
            esac
            echo 'Logged in as developer@example.invalid'
            """
        ).write(to: goodRuntime)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: goodRuntime.path)

        let codex = localBin.appendingPathComponent("codex")
        try data("#!/usr/bin/env mocknode\n").write(to: codex)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: codex.path)

        let client = AgentClient(directories: [unsafeBin, localBin, nvmNodeBin], timeout: 5)
        let inspection = client.inspect(.codex)
        #expect(inspection.status == .authorized)
        #expect(inspection.executable == codex.resolvingSymlinksInPath())
    }
}
