import AppKit
import OverclaudeCore
import SwiftUI

typealias LoginIssue = Rules.LoginIssue

// MARK: pages

/// The dashboard's pages, in sidebar order (⌘1–⌘5).
enum DashboardPage: String, CaseIterable, Identifiable {
    case now, history, burn, accounts, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .now: return "Now"
        case .history: return "History"
        case .burn: return "Burn"
        case .accounts: return "Accounts"
        case .settings: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .now: return "gauge.with.needle"
        case .history: return "chart.bar.xaxis"
        case .burn: return "flame"
        case .accounts: return "person.2"
        case .settings: return "gearshape"
        }
    }

    /// ⌘1 … ⌘5.
    var key: Swift.Character { Swift.Character("\((Self.allCases.firstIndex(of: self) ?? 0) + 1)") }

    /// Debug renders: `--dashboard-history`, `--dashboard-burn`, `--dashboard-accounts`, `--dashboard-settings`.
    static func fromArguments() -> DashboardPage {
        let a = CommandLine.arguments
        if a.contains("--dashboard-burn") { return .burn }
        if a.contains("--dashboard-history") { return .history }
        if a.contains("--dashboard-accounts") || a.contains("--dashboard-confirm") || a.contains("--dashboard-renew") { return .accounts }
        if a.contains("--dashboard-settings") { return .settings }
        return .now
    }
}

// MARK: this Mac's switching settings

/// What `swap-guard auto status`, `auto instant status`, `checkpoint status` and
/// `burn-guard status` say on this Mac (nil: not read yet).
struct SwapControls: Equatable {
    var autoSwap: Bool?
    var threshold: Double?
    var instant: Bool?
    var checkpoint: Bool?
    var burnGuard: Bool?
    var error: String?
}

/// A move waiting for its one confirm: which Mac, from which account to which, what it
/// moves, and what the check before it said.
struct MoveRequest: Identifiable, Equatable {
    let id = UUID()
    let mac: String
    let moveTarget: String
    let isThisMac: Bool
    let from: String?
    let fromEmail: String?
    let to: String
    let toTitle: String
    let sessions: Int
    let busy: Int
    /// The check's verdict (ok, busy, relogin-required, login-ending, unknown); nil while it runs.
    var verdict: String?
    var detail: String?
    var running = false

    /// Refused outright: switching there would strand the sessions.
    var refused: Bool { verdict == "relogin-required" || verdict == "login-ending" || verdict == "unknown-target" || verdict == "not-signed-in" }
}

extension AppModel {
    /// Shows a dashboard page and starts what it reads.
    func show(_ p: DashboardPage) {
        page = p
        burnShown = p == .burn
        historyShown = p == .history
        if p == .history { loadInsights() }
        if p == .burn { loadBurn() }
        if p == .accounts { loadControls() }
    }

    static let autoPlist = "\(SwapGuard.home)/Library/LaunchAgents/com.overclaude.autoswap.plist"

    /// Reads this Mac's four switches (read-only calls).
    func loadControls() {
        Task {
            async let a = SwapGuard.json(["auto", "status"])
            async let i = SwapGuard.json(["auto", "instant", "status"])
            async let c = SwapGuard.json(["checkpoint", "status"])
            async let b = SwapGuard.json(["burn-guard", "status"])
            let (auto, inst, ck, bg) = await (a, i, c, b)
            var n = controls
            n.autoSwap = auto.map { ($0["plistExists"] as? Bool ?? false) && ($0["loaded"] as? Bool ?? false) }
            n.threshold = Self.autoArguments().threshold ?? status?.thisMac?.autoThreshold
                ?? (UserDefaults.standard.object(forKey: "autoSwapThreshold") as? Double)
            n.instant = inst?["instantSwap"] as? Bool
            n.checkpoint = ck?["checkpoint"] as? Bool
            n.burnGuard = bg?["burnGuard"] as? Bool
            n.error = (auto == nil && inst == nil && ck == nil && bg == nil) ? "Couldn't read this Mac's switch settings." : nil
            controls = n
        }
    }

    /// The auto-swap LaunchAgent's own options (after `auto tick`) and how often it runs,
    /// so a new threshold keeps the rest. Nil threshold: none set (the kit's default).
    static func autoArguments() -> (rest: [String], interval: Int?, threshold: Double?, installed: Bool) {
        guard let d = FileManager.default.contents(atPath: autoPlist),
              let pl = try? PropertyListSerialization.propertyList(from: d, format: nil) as? [String: Any] else {
            let saved = UserDefaults.standard.stringArray(forKey: "autoSwapArgs") ?? []
            let iv = UserDefaults.standard.integer(forKey: "autoSwapInterval")
            return (saved, iv > 0 ? iv : nil, threshold(in: saved), false)
        }
        let pa = pl["ProgramArguments"] as? [String] ?? []
        let rest = pa.firstIndex(of: "tick").map { Array(pa[($0 + 1)...]) } ?? []
        return (rest, pl["StartInterval"] as? Int, threshold(in: rest), true)
    }

    private static func threshold(in args: [String]) -> Double? {
        guard let i = args.firstIndex(of: "--threshold"), i + 1 < args.count else { return nil }
        return Double(args[i + 1])
    }

    static func number(_ t: Double) -> String { t == t.rounded() ? "\(Int(t))" : String(format: "%.1f", t) }

    /// `auto install` with the agent's current options, the threshold set to `threshold`.
    static func autoInstallArgs(threshold: Double?) -> [String] {
        var (rest, interval, _, _) = autoArguments()
        if let t = threshold {
            if let i = rest.firstIndex(of: "--threshold"), i + 1 < rest.count { rest[i + 1] = number(t) }
            else { rest += ["--threshold", number(t)] }
        }
        return ["auto", "install"] + (interval.map { ["--interval", "\($0)"] } ?? []) + rest
    }

    func setAutoSwap(_ on: Bool) {
        runControl("auto", { $0.autoSwap = on }) {
            if on {
                return await SwapGuard.json(Self.autoInstallArgs(threshold: self.controls.threshold))?["installed"] as? Bool == true
            }
            // Remembered so turning it back on keeps the same threshold and options.
            let now = Self.autoArguments()
            if now.installed && !SwapGuard.dryRun {
                UserDefaults.standard.set(now.rest, forKey: "autoSwapArgs")
                if let iv = now.interval { UserDefaults.standard.set(iv, forKey: "autoSwapInterval") }
            }
            return await SwapGuard.json(["auto", "uninstall"]) != nil
        }
    }

    func setThreshold(_ t: Double) {
        guard controls.autoSwap == true else {
            // Off: remembered for when it is turned on.
            controls.threshold = t
            if !SwapGuard.dryRun {
                var saved = UserDefaults.standard.stringArray(forKey: "autoSwapArgs") ?? []
                if let i = saved.firstIndex(of: "--threshold"), i + 1 < saved.count { saved[i + 1] = Self.number(t) } else { saved += ["--threshold", Self.number(t)] }
                UserDefaults.standard.set(saved, forKey: "autoSwapArgs")
            }
            return
        }
        runControl("threshold", { $0.threshold = t }) {
            await SwapGuard.json(Self.autoInstallArgs(threshold: t))?["installed"] as? Bool == true
        }
    }

    func setInstant(_ on: Bool) {
        runControl("instant", { $0.instant = on }) { await SwapGuard.json(["auto", "instant", on ? "on" : "off"])?["instantSwap"] as? Bool == on }
    }

    func setCheckpoint(_ on: Bool) {
        runControl("checkpoint", { $0.checkpoint = on }) { await SwapGuard.json(["checkpoint", on ? "on" : "off"])?["checkpoint"] as? Bool == on }
    }

    func setBurnGuard(_ on: Bool) {
        runControl("burnGuard", { $0.burnGuard = on }) { await SwapGuard.json(["burn-guard", on ? "on" : "off"])?["burnGuard"] as? Bool == on }
    }

    /// One click, no confirm: runs the change, then reads every switch again.
    private func runControl(_ key: String, _ apply: @escaping (inout SwapControls) -> Void, _ body: @escaping () async -> Bool) {
        guard controlBusy == nil else { return }
        controlBusy = key
        Task {
            let ok = await body()
            if !ok {
                toastIsError = true
                toast = "That setting didn't change. In Terminal, swap-guard \(key == "auto" || key == "threshold" ? "auto status" : key == "instant" ? "auto instant status" : key == "burnGuard" ? "burn-guard status" : "checkpoint status") shows its state."
            }
            if SwapGuard.dryRun {
                // Actions are off: show the switch as it would be, nothing ran.
                if ok { apply(&controls) }
                controlBusy = nil
                return
            }
            controlBusy = nil
            loadControls()
        }
    }

    // MARK: moves with a confirm

    /// The suggested move (panel, Now) through the same confirm card as the Accounts page.
    func askSuggested(_ sug: Suggestion) {
        guard let s = status, pendingMove == nil, moving == nil,
              let m = s.allMacs.first(where: { $0.moveTarget == sug.moveTarget }),
              let u = s.usage(alias: sug.to) else { return }
        renewing = nil
        show(.accounts)
        askMove(m, to: u)
    }

    /// Opens the renew card for one Mac's login, on the Accounts page.
    func askRenew(_ i: LoginIssue) {
        guard pendingMove == nil else { return }
        show(.accounts)
        renewing = i
    }

    /// Opens the confirm card for moving `mac` to `u`, and checks the move first.
    func askMove(_ mac: MacStatus, to u: UsageEntry) {
        // Never replace a move that is already running.
        guard pendingMove?.running != true, moving == nil else { return }
        let list = mac.sessionList ?? []
        let from = mac.activeAlias
        let req = MoveRequest(mac: mac.displayName, moveTarget: mac.moveTarget, isThisMac: mac.isThisMac, from: from,
                              fromEmail: mac.activeAccount?.email,
                              to: u.alias, toTitle: u.title, sessions: mac.sessions ?? list.count,
                              busy: mac.busy ?? list.filter(\.isBusy).count)
        pendingMove = req
        Task {
            let result: (String, String)
            if mac.isThisMac {
                if let p = await SwapGuard.preflight(u.email ?? u.alias) {
                    result = (p.verdict ?? "unknown", Self.plainPreflight(p.verdict, raw: p.detail, busy: p.busy?.count ?? 0))
                } else {
                    result = ("unknown", "Couldn't check this Mac first. The switch checks again before it runs.")
                }
            } else {
                result = Self.remotePreflight(mac, u, now: Date())
            }
            guard pendingMove?.id == req.id else { return }
            pendingMove?.verdict = result.0
            pendingMove?.detail = result.1
        }
    }

    /// The check's verdict in plain words.
    static func plainPreflight(_ verdict: String?, raw: String?, busy: Int) -> String {
        switch verdict ?? "" {
        case "ok": return "Ready: the account's login is good and nothing else here is working right now."
        case "busy": return "The account's login is good, but \(busy) session\(busy == 1 ? " is" : "s are") working right now. They switch too, within about 30 seconds."
        case "relogin-required": return "This account needs a new login here first. Re-login, then switch."
        case "login-ending": return "This account's login here ends within hours. Sessions moved to it would stop then: re-login first."
        case "unknown-target": return "This account isn't signed in on this Mac."
        default: return raw ?? "Couldn't check this Mac first. The switch checks again before it runs."
        }
    }

    /// Another Mac can't be asked before the move; its last reading stands in (the Mac
    /// itself checks again, the same way, before it switches).
    static func remotePreflight(_ m: MacStatus, _ u: UsageEntry, now: Date) -> (String, String) {
        let acct = (m.accounts ?? []).first { a in
            (u.email != nil && (a.email ?? "").lowercased() == (u.email ?? "").lowercased()) || a.alias == u.alias
        }
        guard let a = acct else { return ("not-signed-in", "\(u.displayName) isn't signed in on \(m.displayName).") }
        if m.online == false { return ("unknown", "\(m.displayName) isn't answering, so the move may not reach it.") }
        let ends = a.loginExpiresAt?.date
        if a.status == "relogin_required" || (ends.map { $0 <= now } ?? false) {
            return ("relogin-required", "\(u.displayName) needs a new login on \(m.displayName) first.")
        }
        if let e = ends, e.timeIntervalSince(now) < 6 * 3600 {
            return ("login-ending", "\(u.displayName)'s login on \(m.displayName) ends \(Fmt.when(e, now: now)). Sessions moved to it would stop then: re-login first.")
        }
        let busy = m.busy ?? 0
        if busy > 0 {
            return ("busy", "From its last reading: \(busy) session\(busy == 1 ? " is" : "s are") working there. They switch too. \(m.displayName) checks again before it switches.")
        }
        return ("ok", "From its last reading: the login there is good and nothing is working. \(m.displayName) checks again before it switches.")
    }

    func confirmMove() {
        guard var r = pendingMove, !r.refused, r.verdict != nil, !r.running else { return }
        r.running = true
        pendingMove = r
        Task {
            // --expect: only if it is still on the account the card named.
            await move(macTarget: r.moveTarget, mac: r.mac, to: r.to, expect: r.fromEmail)
            pendingMove = nil
        }
    }
}

extension SwapGuard {
    /// Runs swap-guard and reads its last JSON object (nil when it gave none).
    static func json(_ args: [String], timeout: TimeInterval = 60) async -> [String: Any]? {
        guard let d = try? await run(args, timeout: timeout) else { return nil }
        if let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { return o }
        // Some commands print a line before the JSON: take the last line that parses.
        for line in String(decoding: d, as: UTF8.self).split(separator: "\n").reversed() {
            if let o = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] { return o }
        }
        return nil
    }
}

// MARK: the page

/// The Accounts page: one card per account (Claude, Codex, Grok, the same rows in
/// each), what each Mac is on, and the switches that move Macs between accounts.
struct AccountsView: View {
    @ObservedObject var model: AppModel
    let width: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gutter) {
            TabToolbar(leading: { PageTitle("Accounts") }, note: note,
                       reading: model.loading ? "Refreshing" : nil, since: nil)
            if let u = model.undo {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.good)
                    Text(SwapGuard.dryRun ? "Show-only: \(u.mac) would move to \(u.to) (nothing changed)" : "\(u.mac) moved to \(u.to)").font(DS.font(12.5, .bold))
                    SmallButton("Undo") { Task { await model.undoMove() } }
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(DS.good.opacity(0.08)))
            }
            if let t = model.toast {
                Toast(text: t, isError: model.toastIsError) { animate { model.toast = nil } }
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            if let s = model.status {
                let claude = Rules.sortedAccounts(s).filter { !$0.usesWindows }
                let others = Rules.sortedAccounts(s).filter(\.usesWindows)
                grid(claude.map { AnyView(claudeCard($0, s).arrive(0)) })
                controlsCard.arrive(1)
                if !others.isEmpty {
                    GroupLabel(text: "Codex and Grok · read only").padding(.top, 4)
                    grid(others.map { AnyView(windowCard($0, s).arrive(2)) })
                }
                Footnote(text: "Switching moves every session on that Mac to the account within about 30 seconds; Undo puts it back for 10 minutes. A re-login opens the sign-in page on the Mac that holds the login and never touches the account in use. Codex and Grok can't be switched from here.")
            }
        }
        .padding(Space.page(width))
        .onAppear { model.loadControls() }
    }

    private var note: String {
        guard let s = model.status else { return "" }
        let n = Rules.sortedAccounts(s).count
        return "\(Fmt.count(n, "account")) · \(Fmt.count(s.allMacs.count, "Mac"))"
    }

    private func grid(_ cards: [AnyView]) -> some View {
        let per = Space.inner(width) >= 760 ? 2 : 1
        let rows = stride(from: 0, to: cards.count, by: per).map { Array(cards[$0..<min($0 + per, cards.count)]) }
        return VStack(spacing: Space.gutter) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(alignment: .top, spacing: Space.gutter) {
                    ForEach(Array(r.enumerated()), id: \.offset) { _, c in c }
                    if r.count < per { Color.clear.frame(maxWidth: .infinity) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: one account

    /// Header: face, name · plan, one line, status on the right.
    private func header(_ u: UsageEntry, _ s: FleetStatus, line: String, status: (String, Color)) -> some View {
        // A long status (a login ending, named by its Mac) gets its own line, so the
        // account's name never truncates beside it.
        let long = status.0.count > 14
        return VStack(alignment: .leading, spacing: 8) {
            headerRow(u, s, line: line, status: long ? nil : status)
            if long { statusPill(status) }
        }
    }

    private func statusPill(_ status: (String, Color)) -> some View {
        Text(status.0).font(DS.font(10.5, .bold)).foregroundStyle(status.1)
            .padding(.horizontal, 8).frame(height: 20)
            .background(Capsule().fill(status.1.opacity(0.1)))
            .fixedSize()
    }

    private func headerRow(_ u: UsageEntry, _ s: FleetStatus, line: String, status: (String, Color)?) -> some View {
        HStack(spacing: 10) {
            Face(character: model.character(u.alias), mood: Rules.mood(u, in: s, now: model.now), size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(u.title).font(DS.font(14, .heavy)).lineLimit(1)
                // Wraps rather than clips a long list of Macs.
                Text(line).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            if let status { statusPill(status) }
        }
    }

    /// The two meters, labelled inline, and the reset under them.
    private func meters(_ u: UsageEntry) -> some View {
        let c = model.character(u.alias)
        let now = model.now
        return VStack(alignment: .leading, spacing: 6) {
            if u.usesWindows {
                let bind = u.codexWindow
                Meter(label: Self.windowName(bind?.label), used: bind?.pct, pace: nil, tint: DS.main(c), big: false)
                if let other = (u.windows ?? []).first(where: { $0.label != bind?.label }) {
                    Meter(label: Self.windowName(other.label), used: other.pct, pace: nil, tint: DS.main(c), big: false, light: true)
                }
            } else {
                Meter(label: "Week", used: u.sevenDay?.pct, pace: u.sevenDay?.expectedPct, tint: DS.main(c), big: false)
                if let f = u.fable?.pct { Meter(label: "Fable", used: f, pace: nil, tint: DS.main(c), big: false, light: true) }
            }
            HStack(spacing: 6) {
                Text(u.resetsAt.map { "Resets \(Fmt.when($0, now: now))" } ?? "Reset time unknown")
                    .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
                Spacer(minLength: 4)
                if !u.usesWindows, (u.sevenDay?.expectedPct ?? 0) > 0 {
                    // The dark tick on the week bar is the even pace, not the auto-swap point.
                    HStack(spacing: 4) {
                        Capsule().fill(DS.ink.opacity(0.55)).frame(width: 2, height: 8)
                        Text("= even pace").font(DS.font(10, .medium)).foregroundStyle(DS.faint)
                    }
                    .help("The tick marks where an even pace through the week would be by now. It is not the auto-swap point.")
                }
            }
        }
    }

    private func status(_ u: UsageEntry, _ s: FleetStatus) -> (String, Color) {
        let now = model.now
        if !Rules.deadOn(u.email, in: s, now: now).isEmpty { return ("Needs a login", DS.bad) }
        if !(u.suspectOn ?? []).isEmpty { return ("Switch didn't take", DS.bad) }
        let used = u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct
        if (used ?? 0) >= 99 { return ("Used up", DS.bad) }
        if let e = Rules.loginEnds(u.email, in: s), e.date.timeIntervalSince(now) < Rules.loginSoon {
            return ("\(e.mac) login ends \(Fmt.when(e.date, now: now))", DS.warn)
        }
        if !u.usesWindows, u.sevenDay?.willLastToReset == false, let o = u.sevenDay?.projectedExhaustionAt?.date {
            return ("Runs out \(Fmt.when(o, now: now))", DS.warn)
        }
        return ("OK", DS.good)
    }

    private func claudeCard(_ u: UsageEntry, _ s: FleetStatus) -> some View {
        let c = model.character(u.alias)
        let on = s.allMacs.filter { $0.online != false && $0.activeAlias == u.alias }
        let sessions = on.reduce(0) { $0 + ($1.sessions ?? 0) }
        let line = on.isEmpty ? "No Mac on it" : "On \(on.map(\.displayName).joined(separator: ", ")) · \(Fmt.count(sessions, "session"))"
        return VStack(alignment: .leading, spacing: 12) {
            header(u, s, line: line, status: status(u, s))
            meters(u)
            Divider().overlay(DS.line)
            GroupLabel(text: "Macs")
            VStack(spacing: 6) {
                ForEach(s.allMacs) { m in macRow(u, m, s) }
            }
        }
        .padding(Space.stack)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardChrome(stroke: on.isEmpty ? DS.line : DS.main(c).opacity(0.55), fill: DS.card, radius: DS.radiusInner, lineWidth: on.isEmpty ? 1 : 1.5)
    }

    /// One Mac under a Claude account: what it is to that account, and what you can do.
    private func macRow(_ u: UsageEntry, _ m: MacStatus, _ s: FleetStatus) -> some View {
        let now = model.now
        let c = model.character(u.alias)
        let acct = (m.accounts ?? []).first { a in
            (u.email != nil && (a.email ?? "").lowercased() == (u.email ?? "").lowercased()) || a.alias == u.alias
        }
        let active = m.online != false && m.activeAlias == u.alias
        let ends = acct?.loginExpiresAt?.date
        let dead = acct.map { $0.status == "relogin_required" || (ends.map { $0 <= now } ?? false) } ?? false
        let ending = !dead && (ends.map { $0.timeIntervalSince(now) < Rules.loginSoon } ?? false)
        let text: String
        let color: Color
        if acct == nil { text = "Not signed in"; color = DS.faint }
        else if m.online == false { text = "Not answering"; color = DS.faint }
        else if dead { text = "Needs a new login"; color = DS.bad }
        else if active && (u.suspectOn ?? []).contains(m.name) { text = "On it, but its login reads another account"; color = DS.bad }
        else if active { text = "On it · \(m.busy ?? 0) of \(Fmt.count(m.sessions ?? 0, "session")) working"; color = DS.ink(c) }
        else { text = "Signed in"; color = DS.muted }
        let endText = ends.map { e in dead ? "" : (e.timeIntervalSince(now) < 86400 * 60 ? "login to \(Fmt.day(e))" : "") } ?? ""
        return HStack(spacing: 8) {
            Circle().fill(active ? DS.main(c) : (m.online == false ? DS.line : DS.row)).frame(width: 8, height: 8)
                .overlay(Circle().strokeBorder(active ? .clear : DS.line))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(m.displayName).font(DS.font(12, .bold)).lineLimit(1)
                    if m.isThisMac && m.displayName != "this Mac" { Text("this Mac").font(DS.font(10, .semibold)).foregroundStyle(DS.faint) }
                }
                HStack(spacing: 4) {
                    Text(text).font(DS.font(10.5, dead || active ? .bold : .medium)).foregroundStyle(color).lineLimit(1)
                    if !endText.isEmpty {
                        Text("· \(endText)").font(DS.font(10.5, ending ? .bold : .medium)).foregroundStyle(ending ? DS.warn : DS.faint).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 6)
            macAction(u, m, acct: acct, active: active, dead: dead, ending: ending)
        }
        .padding(.vertical, 4)
        .hoverRow(radius: DS.radiusChip, inset: 8)
    }

    @ViewBuilder
    private func macAction(_ u: UsageEntry, _ m: MacStatus, acct: MacAccount?, active: Bool, dead: Bool, ending: Bool) -> some View {
        if acct == nil || m.online == false {
            EmptyView()
        } else if dead || ending {
            let issue = LoginIssue(mac: m.displayName, isThisMac: m.isThisMac, alias: u.alias, email: u.email, number: acct?.number,
                                   ends: acct?.loginExpiresAt?.date, dead: dead, active: active)
            SmallButton(m.isThisMac ? "Renew here…" : "Renew on \(m.displayName)…") { model.askRenew(issue) }
                .fixedSize()
                .help("Shows the steps to renew \(u.displayName)'s login on \(m.displayName)")
        } else if !active {
            let busy = model.moving != nil || model.pendingMove != nil
            if (u.sevenDay?.pct ?? 0) >= 99 {
                // Used up: nothing to switch to until it resets. The override stays, but quiet.
                HStack(spacing: 6) {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("Available after reset").font(DS.font(10.5, .semibold)).foregroundStyle(DS.faint)
                        Text(Fmt.when(u.sevenDay?.resetsAt?.date, now: model.now)).font(DS.font(10.5, .bold)).foregroundStyle(DS.muted)
                    }
                    .lineLimit(1)
                    Button { model.askMove(m, to: u) } label: {
                        Image(systemName: "ellipsis").font(.system(size: 10, weight: .bold)).foregroundStyle(DS.muted)
                            .frame(width: 22, height: 22).background(Circle().fill(DS.row))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.press).disabled(busy)
                    .help(m.isThisMac ? "Switch this Mac anyway (sessions stop at the limit)" : "Move \(m.displayName) here anyway (sessions stop at the limit)")
                }
                .fixedSize()
            } else {
                SmallButton(m.isThisMac ? "Switch this Mac" : "Move \(m.displayName) here") { model.askMove(m, to: u) }
                    .disabled(busy).opacity(busy ? 0.5 : 1)
            }
        }
    }

    /// Codex and Grok: the same rows, read only.
    private func windowCard(_ u: UsageEntry, _ s: FleetStatus) -> some View {
        let line: String = {
            if u.isGrok { return "Not tied to a Mac · " + u.grokFreshness(now: model.now, checkedAt: s.checkedAt?.date) }
            let name = u.alias == "codex" ? "primary" : String(u.alias.dropFirst("codex-".count))
            let set = s.allMacs.filter { ($0.codexProfiles ?? []).contains { $0.name == name } }.map(\.displayName)
            return set.isEmpty ? "Set up on no Mac that answered" : "Set up on \(set.joined(separator: ", "))"
        }()
        return VStack(alignment: .leading, spacing: 12) {
            header(u, s, line: line, status: status(u, s))
            meters(u)
            if u.isGrok {
                HStack(spacing: 6) {
                    SmallButton("Open Grok dashboard") { NSWorkspace.shared.open(GrokDashboardSync.grok) }
                    SmallButton("Grok usage…") { GrokUsageWindow.show(model: model) }
                }
            }
        }
        .padding(Space.stack)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardChrome(fill: DS.card, radius: DS.radiusInner)
    }

    // MARK: switching settings

    private var controlsCard: some View {
        let k = model.controls
        let busy = model.controlBusy
        let thresholds: [Double] = {
            var t: [Double] = [90, 95, 97, 98, 99]
            if let cur = k.threshold, !t.contains(cur) { t.append(cur); t.sort() }
            return t
        }()
        return DashCard(title: "Switching on this Mac", sub: "How \(model.thisMac?.displayName ?? "this Mac") moves off an account that runs out. Each switch changes this Mac only.") {
            VStack(alignment: .leading, spacing: 0) {
                controlRow("Auto-swap", k.autoSwap == nil ? "Reading…" : k.autoSwap == true
                           ? "Every 3 minutes it checks the week and switches at \(k.threshold.map { Self.pct($0) } ?? "97%") used"
                           : "Off: this Mac stays on its account until you switch it",
                           value: k.autoSwap, busy: busy == "auto") { model.setAutoSwap($0) }
                HStack(spacing: 10) {
                    Text("Switch at").font(DS.font(11.5, .semibold)).foregroundStyle(DS.muted)
                    Segmented(options: thresholds.map { ($0, Self.pct($0)) },
                              selection: Binding(get: { k.threshold ?? 97 }, set: { model.setThreshold($0) }),
                              height: 24, fontSize: 11, track: DS.row)
                        .fixedSize()
                        .disabled(busy != nil)
                    if busy == "threshold" { Spinner(size: 10) }
                    Spacer()
                }
                .padding(.leading, 2).padding(.bottom, 10)
                .opacity(k.autoSwap == false ? 0.55 : 1)
                Divider().overlay(DS.line)
                controlRow("Instant swap", "When a session hits its limit, switch right away instead of waiting for the next check",
                           value: k.instant, busy: busy == "instant") { model.setInstant($0) }
                Divider().overlay(DS.line)
                controlRow("Wrap-up warning", "Tell running sessions to save their work once when the account nears its limit",
                           value: k.checkpoint, busy: busy == "checkpoint") { model.setCheckpoint($0) }
                Divider().overlay(DS.line)
                controlRow("Burn guard", "Warn a session when its context or cost grows large",
                           value: k.burnGuard, busy: busy == "burnGuard") { model.setBurnGuard($0) }
                if let e = k.error {
                    Text(e).font(DS.font(11, .semibold)).foregroundStyle(DS.warn).padding(.top, 8)
                }
            }
        }
    }

    /// "week" → "Week", "5h" stays "5h".
    static func windowName(_ l: String?) -> String {
        guard let l, let f = l.first else { return "Limit" }
        return f.isLetter ? l.prefix(1).uppercased() + l.dropFirst() : l
    }

    static func pct(_ t: Double) -> String { "\(AppModel.number(t))%" }

    private func controlRow(_ title: String, _ detail: String, value: Bool?, busy: Bool, set: @escaping (Bool) -> Void) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.font(12.5, .bold))
                Text(detail).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let v = value {
                Text(v ? "On" : "Off").font(DS.font(11, .bold)).foregroundStyle(v ? DS.ink : DS.muted)
                DSSwitch(isOn: Binding(get: { v }, set: { set($0) }), busy: busy)
                    .disabled(model.controlBusy != nil && !busy)
            } else {
                Text("–").font(DS.font(11, .bold)).foregroundStyle(DS.faint)
            }
        }
        .padding(.vertical, 10)
    }
}

// MARK: the confirm card

/// The one confirm before a move: which Mac, from which account to which, what it
/// moves, and what the check said. Refused when the login there is dead or ending.
struct MoveConfirmCard: View {
    @ObservedObject var model: AppModel
    let req: MoveRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.left.arrow.right").font(.system(size: 13, weight: .bold))
                    .frame(width: 30, height: 30).background(Circle().fill(DS.row))
                Text(req.isThisMac ? "Switch this Mac?" : "Move \(req.mac)?").font(DS.font(16, .heavy))
            }
            VStack(alignment: .leading, spacing: 8) {
                fact("Mac", req.mac + (req.isThisMac && req.mac != "this Mac" ? " (this Mac)" : ""))
                fact("From", req.from.map { model.status?.usage(alias: $0)?.title ?? $0 } ?? "no account")
                fact("To", req.toTitle)
                fact("Moves", req.sessions == 0 ? "No open sessions" : "\(Fmt.count(req.sessions, "open session")), \(req.busy) working now")
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(DS.row))
            if let u = model.status?.usage(alias: req.to), let p = u.sevenDay?.pct, p >= 90 {
                // The check looks at the login, not the week: say it when the week is nearly gone.
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(DS.warn)
                    Text(p >= 99 ? "\(u.displayName) has used its week (\(Fmt.pct(p))) until \(Fmt.when(u.sevenDay?.resetsAt?.date, now: model.now)): sessions moved there stop at the limit."
                                 : "\(u.displayName) has used \(Fmt.pct(p)) of its week.")
                        .font(DS.font(11.5, .semibold)).foregroundStyle(DS.warn).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(alignment: .top, spacing: 8) {
                if req.verdict == nil {
                    Spinner(size: 11)
                    Text(req.isThisMac ? "Checking this Mac…" : "Checking…").font(DS.font(11.5, .semibold)).foregroundStyle(DS.muted)
                } else {
                    Image(systemName: req.refused ? "xmark.octagon.fill" : req.verdict == "ok" ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.system(size: 12)).foregroundStyle(req.refused ? DS.bad : req.verdict == "ok" ? DS.good : DS.warn)
                    Text(req.detail ?? "").font(DS.font(11.5, .semibold)).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                SmallButton("Cancel") { animate(Motion.soft) { model.pendingMove = nil } }
                    .keyboardShortcut(.cancelAction)
                    .disabled(req.running)
                    .opacity(req.running ? 0.5 : 1)
                if !req.refused {
                    PrimaryButton(req.running ? "Switching…" : (req.isThisMac ? "Switch" : "Move"), busy: req.running) { model.confirmMove() }
                        .disabled(req.verdict == nil || req.running)
                        .opacity(req.verdict == nil ? 0.5 : 1)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(Space.pad)
        .frame(width: 400, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DS.radius, style: .continuous).fill(DS.card)
            .shadow(color: .black.opacity(0.14), radius: 24, y: 10))
        .cardChrome(fill: .clear)
    }

    private func fact(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(k.uppercased()).smallCaps().frame(width: 52, alignment: .leading)
            Text(v).font(DS.font(12.5, .bold)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: the renew card

/// How to renew one Mac's login: names the Mac and the account, and gives each step
/// with a copy button. Runs nothing itself (the sign-in opens a browser on that Mac).
struct RenewCard: View {
    @ObservedObject var model: AppModel
    let issue: LoginIssue

    var body: some View {
        let i = issue
        let now = model.now
        let who = i.email ?? i.alias
        let cmd = i.number.map { "swap-guard login \($0)" }
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "key.horizontal.fill").font(.system(size: 12, weight: .bold))
                    .frame(width: 30, height: 30).background(Circle().fill(DS.row))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Renew \(i.alias) on \(i.mac)").font(DS.font(16, .heavy))
                    Text(i.dead ? "Its login there has ended." : "Its login there ends \(i.ends.map { Fmt.when($0, now: now) } ?? "soon").")
                        .font(DS.font(11.5, .semibold)).foregroundStyle(i.dead ? DS.bad : DS.warn)
                }
            }
            if i.active || cmd == nil {
                // In use there: swap-guard login refuses it (it would end the token in use).
                step(1, "In Claude Code on \(i.mac), sign in again as \(who):", copy: "/login")
                step(2, "Then in Terminal on \(i.mac), save the new login for swapping:", copy: "cswap add")
                if i.active {
                    Text("swap-guard login refuses the account a Mac is on, so it is renewed from inside Claude Code. Or switch \(i.mac) to another account first, then re-login this one.")
                        .font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
                }
            } else if let cmd {
                step(1, "In Terminal on \(i.isThisMac ? "this Mac" : i.mac), run the re-login:", copy: cmd)
                step(2, "Sign in as \(who) in the browser window that opens.", copy: nil)
                Text("The account in use on \(i.mac) is not touched.")
                    .font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
            }
            HStack(spacing: 8) {
                Spacer()
                if !i.active, i.isThisMac, let cmd {
                    SmallButton("Open Terminal") { SwapGuard.openInTerminal(cmd) }
                        .help("Opens Terminal and runs \(cmd)")
                }
                PrimaryButton("Done") { animate(Motion.soft) { model.renewing = nil } }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(Space.pad)
        .frame(width: 400, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DS.radius, style: .continuous).fill(DS.card)
            .shadow(color: .black.opacity(0.14), radius: 24, y: 10))
        .cardChrome(fill: .clear)
    }

    private func step(_ n: Int, _ text: String, copy: String?) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text("\(n)").font(DS.font(11, .heavy)).frame(width: 20, height: 20).background(Circle().fill(DS.card))
            VStack(alignment: .leading, spacing: 3) {
                Text(text).font(DS.font(12, .semibold)).fixedSize(horizontal: false, vertical: true)
                if let copy { Text(copy).font(.system(size: 11, design: .monospaced)).foregroundStyle(DS.muted).textSelection(.enabled) }
            }
            Spacer(minLength: 6)
            if let copy { CopyButton(text: copy).fixedSize() }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(DS.row))
    }
}
