import AppKit
import CryptoKit
import LocalAuthentication
import OverclaudeCore
import SwiftUI

/// Another Mac's password, kept on this Mac for the next restart. A key in the Secure
/// Enclave seals it: the file is useless without this Mac's chip and an enrolled finger,
/// and adding or removing a fingerprint makes it unreadable for good. Saving asks nothing;
/// every opening asks for Touch ID.
enum RestartVault {
    private struct Stored: Codable { let key: Data; let sealed: SealedSecret }

    static var folder: String { "\(SwapGuard.stateRoot)/restart" }
    private static func path(_ host: String) -> String? {
        guard !host.isEmpty, !host.hasPrefix("."), host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._@-".contains($0)) }) else { return nil }
        return "\(folder)/\(host).sealed"
    }

    static var available: Bool {
        SecureEnclave.isAvailable && LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }
    static func has(_ host: String) -> Bool { path(host).map { FileManager.default.fileExists(atPath: $0) } ?? false }
    static func forget(_ host: String) { if let p = path(host) { try? FileManager.default.removeItem(atPath: p) } }

    static func save(_ password: String, for host: String, owner: String) throws {
        guard let p = path(host) else { throw SwapGuard.Failure(description: "bad name") }
        var err: Unmanaged<CFError>?
        guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
                                                           [.privateKeyUsage, .biometryCurrentSet], &err) else {
            throw SwapGuard.Failure(description: "Touch ID key refused")
        }
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(accessControl: access)
        let sealed = try SealedSecret.seal(Data(password.utf8), to: key.publicKey, for: owner)
        let data = try JSONEncoder().encode(Stored(key: key.dataRepresentation, sealed: sealed))
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try data.write(to: URL(fileURLWithPath: p), options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: p)
    }

    /// Asks for Touch ID (blocks until answered, so never on the main thread).
    static func open(_ host: String, owner: String) throws -> String {
        guard let p = path(host) else { throw SwapGuard.Failure(description: "bad name") }
        let st = try JSONDecoder().decode(Stored.self, from: Data(contentsOf: URL(fileURLWithPath: p)))
        let ctx = LAContext()
        ctx.localizedReason = "restart \(host)"
        ctx.localizedFallbackTitle = ""
        let key = try SecureEnclave.P256.KeyAgreement.PrivateKey(dataRepresentation: st.key, authenticationContext: ctx)
        let d = try st.sealed.open(for: owner) { try key.sharedSecretFromKeyAgreement(with: $0) }
        return String(decoding: d, as: UTF8.self)
    }
}

/// Numbers the lines of one answer as they come in.
final class LineCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.lock(); defer { n += 1; lock.unlock() }; return n }
}

/// The Restart card's state: the Mac, the check before it, then its progress.
struct RestartRun: Identifiable {
    let id = UUID()
    let host: String
    let name: String
    var check: RestartCheck?
    var progress: RestartProgress?
    /// Something to say above the password (Touch ID refused, the saved one was wrong).
    var note: String?
    var opening = false
    var pid: pid_t?
    /// Cancel was pressed: the process is stopped as soon as it is known.
    var stopped = false
    /// Lines of the answer taken in so far, so none counts twice.
    var lines = 0

    var running: Bool { opening || (progress.map { !$0.ended } ?? false) }
}

extension AppModel {
    func askRestart(_ m: MacStatus) {
        guard !m.isThisMac, restart?.running != true, pendingMove == nil else { return }
        renewing = nil
        let run = RestartRun(host: m.name, name: m.displayName)
        restart = run
        Task {
            let d = try? await SwapGuard.run(["fleet", "restart", m.name, "--check"], timeout: 45)
            guard restart?.id == run.id else { return }
            restart?.check = d.flatMap { SwapGuard.lastLine($0) }.flatMap(RestartCheck.decode)
                ?? RestartCheck(host: m.name, ok: false, error: "no-check", detail: "The check gave no answer. Nothing was changed.")
        }
    }

    func closeRestart() { if restart?.running != true { restart = nil } }

    /// Touch ID, then the restart.
    func restartWithTouchID() {
        guard let r = restart, r.check?.ok == true, !r.running else { return }
        guard let owner = r.check?.identity else { restart?.note = "The check didn't say which Mac this is. Type the password."; return }
        restart?.opening = true; restart?.note = nil
        let host = r.host
        Task {
            let pw = await Task.detached { () -> Result<String, Error> in Result { try RestartVault.open(host, owner: owner) } }.value
            guard restart?.id == r.id else { return }
            restart?.opening = false
            switch pw {
            case .success(let p): startRestart(password: p, keep: false, saved: true)
            case .failure: restart?.note = "The saved password didn't open (Touch ID, or it was saved for another Mac or user). Try again, or type it."
            }
        }
    }

    /// `keep`: save the password for Touch ID, once that Mac has said it is right.
    func startRestart(password: String, keep: Bool, saved: Bool = false) {
        guard let r = restart, r.check?.ok == true, !r.running, !password.isEmpty else { return }
        restart?.progress = RestartProgress(); restart?.note = nil
        restart?.stopped = false; restart?.lines = 0; restart?.pid = nil
        let id = r.id, host = r.host, owner = r.check?.identity
        let counter = LineCounter()
        // Every line once and in order, whether it comes as it is printed or at the end.
        let take: @MainActor (Int, Data) -> Void = { i, line in
            guard self.restart?.id == id, let n = self.restart?.lines, i >= n else { return }
            self.restart?.lines = i + 1
            guard let e = RestartEvent.decode(line) else { return }
            self.restart?.progress?.apply(e)
            // Saved only once that Mac has really checked it.
            if e.step == "password", e.state == "done", keep {
                if e.verified == true, let owner {
                    do { try RestartVault.save(password, for: host, owner: owner) } catch { self.restart?.note = "The password could not be saved for Touch ID." }
                } else { self.restart?.note = "The password was not saved: \(host) didn't check it." }
            }
            // The way in on its screen opens by itself, once.
            if e.step == "login", let o = e.open, self.restart?.stopped != true, let u = URL(string: o), u.scheme == "vnc" { NSWorkspace.shared.open(u) }
        }
        Task {
            let all = try? await SwapGuard.run(["fleet", "restart", host, "--yes", "--approved", r.check?.approval ?? "", "--json", "--password-stdin"], timeout: 2400,
                input: Data((password + "\n").utf8),
                started: { pid in Task { @MainActor in
                    guard self.restart?.id == id else { return }
                    self.restart?.pid = pid
                    if self.restart?.stopped == true { self.stopRestart() }
                } },
                onLine: { line in
                    let i = counter.next()
                    Task { @MainActor in take(i, line) }
                })
            // The lines still on their way are applied first; then the whole answer again,
            // because the last ones can come with the end of the process and skip onLine.
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard restart?.id == id else { return }
            restart?.pid = nil
            for (i, line) in (all ?? Data()).split(separator: 0x0A, omittingEmptySubsequences: true).enumerated() { take(i, Data(line)) }
            restart?.progress?.end()
            if restart?.progress?.error == "changed" {
                // What was confirmed no longer holds: check and ask again.
                restart = nil
                if let m = status?.allMacs.first(where: { $0.name == host }) { askRestart(m); restart?.note = "Something about this Mac changed since you were asked. Look again; nothing was restarted." }
            } else if restart?.progress?.error == "wrong-password" {
                // Back to the password, not a dead end. A saved one that is wrong is of no use.
                if saved { RestartVault.forget(host) }
                restart?.progress = nil
                restart?.note = saved ? "The saved password is no longer right, so it was removed. Type the new one." : "That password is not right. Nothing was restarted."
            }
            await refresh()
        }
    }

    /// Stops following. Once the restart was sent, the Mac restarts all the same.
    func stopRestart() {
        restart?.stopped = true
        guard let pid = restart?.pid else { return }   // not started yet: `started` stops it
        restart?.pid = nil
        SwapGuard.killTree(pid)
    }
}

/// Restart another Mac: the check, the password (Touch ID or typed), then each step live.
struct RestartCard: View {
    @ObservedObject var model: AppModel
    let run: RestartRun
    @State private var password = ""
    @State private var keep = false
    @State private var typing = false
    @State private var confirmed = false
    @State private var saved: Bool

    init(model: AppModel, run: RestartRun) {
        self.model = model; self.run = run
        _saved = State(initialValue: RestartVault.has(run.host) && RestartVault.available)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .bold))
                    .frame(width: 30, height: 30).background(Circle().fill(DS.row))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Restart \(run.name)").font(DS.font(16, .heavy))
                    Text(subtitle.0).font(DS.font(11.5, .semibold)).foregroundStyle(subtitle.1)
                }
            }
            if let p = run.progress { steps(p) } else { before }
            HStack(spacing: 8) {
                if run.progress == nil, saved, !run.running {
                    SmallButton("Forget saved password") { RestartVault.forget(run.host); saved = false }
                }
                Spacer(minLength: 4)
                buttons
            }
        }
        .padding(Space.pad)
        .frame(width: 440, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DS.radius, style: .continuous).fill(DS.card)
            .shadow(color: .black.opacity(0.14), radius: 24, y: 10))
        .cardChrome(fill: .clear)
        .onChange(of: run.note) { _, _ in saved = RestartVault.has(run.host) && RestartVault.available }
    }

    private var subtitle: (String, Color) {
        if let p = run.progress {
            if p.succeeded { return p.missing.isEmpty ? ("It is back.", DS.good) : ("It is back, but not everything runs yet.", DS.warn) }
            if p.ended { return ("It didn't finish.", DS.bad) }
            if p.steps.contains(where: { $0.id == "login" && $0.state == .needsUser }) { return ("Your turn: log in on its screen.", DS.warn) }
            return ("Working… you can leave this open.", DS.muted)
        }
        guard let c = run.check else { return ("Checking it first…", DS.muted) }
        return c.ok ? ("Everything running on it stops.", DS.warn) : ("It can't be restarted from here.", DS.bad)
    }

    private var ready: Bool { run.check?.ok == true && (run.check?.ask == nil || confirmed) && !run.running }
    private var typed: Bool { typing || !saved }

    @ViewBuilder private var before: some View {
        if let c = run.check {
            if !c.ok {
                Text(c.detail ?? "The check failed.").font(DS.font(12, .semibold)).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(c.warnings, id: \.self) { w in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(DS.warn)
                        Text(w).font(DS.font(12, .semibold)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let ask = c.ask {
                    Toggle(isOn: $confirmed) { Text(ask).font(DS.font(12, .bold)).fixedSize(horizontal: false, vertical: true) }.toggleStyle(.checkbox)
                }
                if typed {
                    VStack(alignment: .leading, spacing: 8) {
                        SecureField("Password of \(c.user ?? "your user") on \(run.name)", text: $password)
                            .textFieldStyle(.roundedBorder).font(DS.font(12, .medium)).onSubmit(go)
                        if RestartVault.available, c.identity != nil {
                            Toggle(isOn: $keep) {
                                Text("Keep it on this Mac for next time (opens only with Touch ID)").font(DS.font(11.5, .semibold))
                            }.toggleStyle(.checkbox)
                        }
                        Text(keep ? "Saved encrypted, after \(run.name) says it is right." : "Used for this restart only, and not saved.")
                            .font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                    }
                }
                if let n = run.note { Text(n).font(DS.font(11.5, .bold)).foregroundStyle(DS.bad).fixedSize(horizontal: false, vertical: true) }
            }
        } else {
            HStack(spacing: 8) { Spinner(size: 12, tint: DS.muted); Text("Reading \(run.name)…").font(DS.font(12, .semibold)).foregroundStyle(DS.muted) }
        }
    }

    @ViewBuilder private var buttons: some View {
        if let p = run.progress {
            if p.ended {
                if p.succeeded { CopyButton(text: p.message(mac: run.name), label: "Copy message").fixedSize() }
                PrimaryButton("Done") { animate(Motion.soft) { model.closeRestart() } }.keyboardShortcut(.defaultAction)
            } else {
                SmallButton(run.stopped ? "Stopping…" : p.restartSent ? "Stop watching" : "Cancel") { model.stopRestart() }
                    .help(p.restartSent ? "The Mac restarts all the same; this only stops following it" : "Nothing has been restarted yet")
            }
        } else if run.opening {
            PrimaryButton("Waiting for Touch ID", busy: true) {}.disabled(true)
        } else {
            SmallButton("Close") { animate(Motion.soft) { model.closeRestart() } }
            if run.check?.ok == true {
                if typed {
                    PrimaryButton("Restart") { go() }.keyboardShortcut(.defaultAction).disabled(!ready || password.isEmpty).opacity(ready && !password.isEmpty ? 1 : 0.5)
                } else {
                    SmallButton("Type it instead") { typing = true }
                    PrimaryButton("Restart with Touch ID") { model.restartWithTouchID() }.disabled(!ready).opacity(ready ? 1 : 0.5)
                }
            }
        }
    }

    private func go() {
        guard ready, typed, !password.isEmpty else { return }
        let p = password
        password = ""
        model.startRestart(password: p, keep: keep)
    }

    private func steps(_ p: RestartProgress) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(p.steps) { s in
                HStack(alignment: .top, spacing: 9) {
                    icon(s.state).frame(width: 16, height: 16)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.title).font(DS.font(12, .bold)).foregroundStyle(s.state == .waiting ? DS.faint : DS.ink)
                        if let d = s.detail, s.state != .waiting {
                            Text(d).font(DS.font(11, .medium)).foregroundStyle(s.state == .failed ? DS.bad : DS.muted)
                                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        }
                        if let o = s.open, s.state == .needsUser, let u = URL(string: o), u.scheme == "vnc" {
                            SmallButton("Open Screen Sharing") { NSWorkspace.shared.open(u) }
                        }
                        if let c = s.copy { CopyButton(text: c, label: "Copy unlock command").fixedSize() }
                    }
                    Spacer(minLength: 0)
                }
            }
            if let n = run.note { Text(n).font(DS.font(11.5, .bold)).foregroundStyle(DS.bad) }
        }
    }

    @ViewBuilder private func icon(_ s: RestartProgress.State) -> some View {
        switch s {
        case .waiting: Circle().strokeBorder(DS.line, lineWidth: 1.5).frame(width: 12, height: 12)
        case .running: Spinner(size: 12, tint: DS.muted)
        case .done: Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.good)
        case .needsUser: Image(systemName: "hand.raised.fill").font(.system(size: 11)).foregroundStyle(DS.warn)
        case .failed: Image(systemName: "xmark.circle.fill").foregroundStyle(DS.bad)
        case .skipped: Image(systemName: "minus.circle.fill").foregroundStyle(DS.faint)
        }
    }
}
