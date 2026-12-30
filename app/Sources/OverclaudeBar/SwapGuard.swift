import Foundation

/// Runs swap-guard. A GUI app gets a bare PATH, so the tools' homes are added and
/// swap-guard is called by its full path.
enum SwapGuard {
    static var home: String { FileManager.default.homeDirectoryForCurrentUser.path }
    static var binary: String { "\(home)/.local/bin/swap-guard" }
    static var stateRoot: String { "\(home)/.claude-swap-backup" }

    struct Failure: Error, CustomStringConvertible {
        let description: String
    }

    /// Runs swap-guard and returns its stdout. Never hangs: stderr goes to /dev/null
    /// (nothing can fill a pipe nobody reads), stdout is read as it arrives, and on
    /// timeout the process and every process under it (ssh, cswap, jq) are stopped
    /// by PID and the call returns what it has. `onLine` gets each whole line of stdout
    /// as it arrives (for the progress snapshots of `--stream`), off the main thread.
    /// `input` is all its stdin (a password goes in this way, never as an argument).
    static func run(_ args: [String], timeout: TimeInterval = 60, input: Data? = nil, started: (@Sendable (pid_t) -> Void)? = nil,
                    onLine: (@Sendable (Data) -> Void)? = nil) async throws -> Data {
        // Debug: with actions off, anything that changes something is printed, not run.
        if dryRun && !isRead(args) { return dryRunResult(args) }
        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            let p = Process()
            p.executableURL = URL(fileURLWithPath: binary)
            p.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
            env["HOME"] = home
            p.environment = env
            let out = Pipe()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            let stdin = input.map { _ in Pipe() }
            p.standardInput = stdin ?? FileHandle.nullDevice

            let st = RunState()
            let finish: @Sendable (Result<Data, Error>) -> Void = { result in
                guard st.markDone() else { return }
                out.fileHandleForReading.readabilityHandler = nil
                cont.resume(with: result)
            }
            out.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                st.append(d)
                if let onLine { for line in st.lines(d) { onLine(line) } }
            }
            p.terminationHandler = { _ in
                // Whatever is still in the pipe, then hand it over.
                out.fileHandleForReading.readabilityHandler = nil
                if let rest = try? out.fileHandleForReading.readToEnd() { st.append(rest) }
                finish(.success(st.data))
            }
            do { try p.run() } catch {
                finish(.failure(Failure(description: "swap-guard not found at \(binary)")))
                return
            }
            if let stdin, let input {
                // A process that is gone already must not take the app down with SIGPIPE.
                _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? stdin.fileHandleForWriting.write(contentsOf: input)
                try? stdin.fileHandleForWriting.close()
            }
            let pid = p.processIdentifier
            started?(pid)
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                guard !st.isDone else { return }
                let data = st.data
                killTree(pid)
                finish(data.isEmpty ? .failure(Failure(description: "swap-guard timed out after \(Int(timeout)) s")) : .success(data))
            }
        }
    }

    // MARK: actions off (debug)

    /// `--actions-dry-run` or HUDDLE_ACTIONS_DRY_RUN=1: every call that would change
    /// something (switch an account, start a login, turn a switch on or off, open
    /// Terminal) prints what it would run and does nothing. Reads still run.
    static let dryRun: Bool = CommandLine.arguments.contains("--actions-dry-run")
        || CommandLine.arguments.contains("--actions-selftest")
        || ProcessInfo.processInfo.environment["HUDDLE_ACTIONS_DRY_RUN"] == "1"

    /// The calls that only read: allowed with actions off. Everything else is denied.
    static func isRead(_ a: [String]) -> Bool {
        switch a.first ?? "" {
        case "fleet": return a.count >= 2 && (a[1] == "status" || a[1] == "restart" && a.contains("--check"))
        case "usage-history", "insights", "preflight": return true
        case "burn": return !a.contains("fix")
        case "auto": return a.count == 2 && a[1] == "status" || a == ["auto", "instant", "status"]
        case "checkpoint", "burn-guard": return a.count == 2 && a[1] == "status"
        default: return false
        }
    }

    /// What a denied call answers with actions off: what the real one would say had it worked.
    static func dryRunResult(_ a: [String]) -> Data {
        let line = "DRY RUN (not run): swap-guard " + a.map { $0.contains(" ") ? "'\($0)'" : $0 }.joined(separator: " ")
        print(line); fflush(stdout)
        let value: (String) -> String? = { flag in a.firstIndex(of: flag).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        let json: String
        switch (a.first ?? "", a.count > 1 ? a[1] : "") {
        case ("fleet", "move"):
            json = #"{"switched":true,"from":"\#(value("--expect") ?? "")","to":"\#(value("--to") ?? "")","dryRun":true}"#
        case ("login", _): json = #"{"error":"dry-run","detail":"actions are off (--actions-dry-run); nothing was started"}"#
        case ("auto", "install"): json = #"{"installed":true,"dryRun":true}"#
        case ("auto", "uninstall"): json = #"{"uninstalled":true,"dryRun":true}"#
        case ("auto", "instant"): json = #"{"instantSwap":\#(a.count > 2 && a[2] == "on")}"#
        case ("checkpoint", _): json = #"{"checkpoint":\#(a.count > 1 && a[1] == "on")}"#
        case ("burn-guard", _): json = #"{"burnGuard":\#(a.count > 1 && a[1] == "on")}"#
        default: json = #"{"dryRun":true}"#
        }
        return Data(json.utf8)
    }

    /// Opens Terminal and runs `command` there (a login that needs the user at a prompt).
    static func openInTerminal(_ command: String) {
        if dryRun { print("DRY RUN (not run): open Terminal with: \(command)"); fflush(stdout); return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("huddle-\(UUID().uuidString.prefix(8)).command")
        let script = "#!/bin/zsh -l\n\(command)\necho\necho 'Done. You can close this window.'\n"
        guard (try? script.write(to: dir, atomically: true, encoding: .utf8)) != nil else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        p.arguments = ["-a", "Terminal", dir.path]
        try? p.run()
    }

    /// `preflight <email>` on this Mac: whether a switch there may go ahead, and why not.
    struct Preflight: Decodable {
        let verdict: String?
        let detail: String?
        let busy: [BusySession]?
        struct BusySession: Decodable { let status: String? }
    }

    static func preflight(_ target: String) async -> Preflight? {
        guard let d = try? await run(["preflight", target], timeout: 40) else { return nil }
        return try? JSONDecoder().decode(Preflight.self, from: d)
    }

    /// The output gathered so far and whether the call has returned, under a lock.
    final class RunState: @unchecked Sendable {
        private let lock = NSLock()
        private var buffer = Data()
        private var partLine = Data()
        private var done = false
        func append(_ d: Data) { lock.lock(); buffer.append(d); lock.unlock() }
        /// The lines `d` completes (a line cut across reads waits for its end).
        func lines(_ d: Data) -> [Data] {
            lock.lock(); defer { lock.unlock() }
            partLine.append(d)
            var out: [Data] = []
            while let nl = partLine.firstIndex(of: 0x0A) {
                let line = partLine[partLine.startIndex..<nl]
                if !line.isEmpty { out.append(Data(line)) }
                partLine = Data(partLine[partLine.index(after: nl)...])
            }
            return out
        }
        var data: Data { lock.lock(); defer { lock.unlock() }; return buffer }
        var isDone: Bool { lock.lock(); defer { lock.unlock() }; return done }
        /// True the first time only.
        func markDone() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }

    /// Stops a process and everything under it, by PID (children first).
    static func killTree(_ root: pid_t) {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-A", "-o", "pid=,ppid="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        var children: [pid_t: [pid_t]] = [:]
        if (try? ps.run()) != nil {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            ps.waitUntilExit()
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                let f = line.split(separator: " ").compactMap { pid_t($0) }
                if f.count == 2 { children[f[1], default: []].append(f[0]) }
            }
        }
        var order: [pid_t] = []
        func walk(_ p: pid_t) { for c in children[p] ?? [] { walk(c) }; order.append(p) }
        walk(root)
        for p in order { kill(p, SIGTERM) }
    }

    /// `fleet move <mac> --to <account> [--expect <email>] --by panel|undo`
    struct MoveResult: Decodable {
        let switched: Bool?
        let reason: String?
        let detail: String?
        let from: String?
        let to: String?
    }

    static func move(mac: String, to: String, expect: String?, by: String) async -> MoveResult {
        var args = ["fleet", "move", mac, "--to", to, "--by", by]
        if let expect { args += ["--expect", expect] }
        do {
            // The other Mac may wait up to 45 s for its swap lock inside a 75 s wait
            // for its take agent, plus the SSH connect: give it all of that.
            let data = try await run(args, timeout: 130)
            return (try? JSONDecoder().decode(MoveResult.self, from: data))
                ?? MoveResult(switched: false, reason: "no-answer", detail: String(data: data, encoding: .utf8), from: nil, to: nil)
        } catch {
            return MoveResult(switched: false, reason: "\(error)", detail: nil, from: nil, to: nil)
        }
    }

    /// `login <email> --host <mac>`: renew another Mac's login, signing in from this
    /// Mac's browser. Runs until the user signs in or it gives up (about 10 minutes);
    /// `started` gets the process id, so Cancel can stop it (SIGTERM: swap-guard then
    /// cancels the sign-in on that Mac and closes its tunnel itself).
    struct RemoteLoginResult: Decodable {
        let loggedIn: String?
        let error: String?
        let detail: String?
    }

    static func remoteLogin(email: String, host: String, started: @escaping @Sendable (pid_t) -> Void) async -> RemoteLoginResult {
        do {
            let data = try await run(["login", email, "--host", host], timeout: 720, started: started)
            if let r = try? JSONDecoder().decode(RemoteLoginResult.self, from: data) { return r }
            // A line before the JSON: take the last line that decodes.
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n").reversed() {
                if let r = try? JSONDecoder().decode(RemoteLoginResult.self, from: Data(line.utf8)) { return r }
            }
            return RemoteLoginResult(loggedIn: nil, error: "no-answer", detail: nil)
        } catch {
            return RemoteLoginResult(loggedIn: nil, error: "no-answer", detail: "\(error)")
        }
    }

    /// Swap rows from the history log since `since`, as "mini: a → b 05:38".
    static func swaps(since: Date) async -> [String] {
        guard let data = try? await run(["usage-history", "--days", "1"], timeout: 30),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [] }
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        return rows.compactMap { r in
            guard (r["ev"] as? String) == "swap", let ts = r["ts"] as? String,
                  let d = FlexDateParse(ts), d >= since else { return nil }
            return "\(r["mac"] as? String ?? "?") \(r["from"] as? String ?? "?") → \(r["to"] as? String ?? "?") \(f.string(from: d))"
        }
    }

    /// The usage history of the last `days` days (for the dashboard).
    static func history(days: Int) async -> History? {
        guard let data = try? await run(["usage-history", "--days", "\(days)"], timeout: 30) else { return nil }
        return try? History.decode(data)
    }

    /// History across every Mac (`insights`); `cached` returns the last result at once.
    /// With `progress`, a read that waits on a slow Mac hands over the Macs answered so
    /// far as they come (`--stream`), the others with their last numbers.
    static func insights(days: Int, cached: Bool, fresh: Bool = false,
                         progress: (@Sendable (Insights) -> Void)? = nil) async -> Insights? {
        guard let data = await read("insights", days: days, cached: cached, fresh: fresh, progress: progress.map { p in
            { line in if let i = try? Insights.decode(line), i.partial == true { p(i) } }
        }) else { return nil }
        return try? Insights.decode(data)
    }

    /// Where the usage went and what wasted it, on every Mac (`burn`); `progress` as above.
    static func burn(days: Int, cached: Bool, fresh: Bool = false,
                     progress: (@Sendable (Burn) -> Void)? = nil) async -> Burn? {
        guard let data = await read("burn", days: days, cached: cached, fresh: fresh, progress: progress.map { p in
            { line in if let b = try? Burn.decode(line), b.partial == true { p(b) } }
        }) else { return nil }
        return try? Burn.decode(data)
    }

    /// A History or Burn read: its answer (the last line; with `--stream` the lines
    /// before it are progress snapshots, handed to `progress`).
    private static func read(_ cmd: String, days: Int, cached: Bool, fresh: Bool,
                             progress: (@Sendable (Data) -> Void)?) async -> Data? {
        var args = [cmd, "--days", "\(days)"]
        if cached { args.append("--cached") } else if fresh { args.append("--fresh") }
        let stream = progress != nil && !cached
        guard let data = try? await run(args + (stream ? ["--stream"] : []), timeout: cached ? 20 : 420,
                                        onLine: stream ? progress : nil) else { return nil }
        // A kit from before --stream refuses it (a usage line, nothing on stdout).
        if stream && data.isEmpty { return try? await run(args, timeout: 420) }
        return lastLine(data)
    }

    static func lastLine(_ d: Data) -> Data? {
        let lines = d.split(separator: 0x0A, omittingEmptySubsequences: true)
        return lines.last.map { Data($0) }
    }

    /// Tells keepalive the app is showing login alerts, so its own pop-ups stay off.
    static func heartbeat() {
        let dir = "\(stateRoot)/cache"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        let path = "\(dir)/menubar-app.alive"
        if !FileManager.default.createFile(atPath: path, contents: Data("\(Int(Date().timeIntervalSince1970))\n".utf8)) {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path)
        }
    }

    static func clearHeartbeat() {
        try? FileManager.default.removeItem(atPath: "\(stateRoot)/cache/menubar-app.alive")
    }
}

import OverclaudeCore
func FlexDateParse(_ s: String) -> Date? { FlexDate.parse(s) }
