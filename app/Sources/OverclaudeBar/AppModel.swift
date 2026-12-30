import AppKit
import Foundation
import OverclaudeCore
import ServiceManagement
import UserNotifications

/// The last move, so it can be undone for 10 minutes.
struct UndoRecord: Equatable {
    let mac: String          // display name
    let moveTarget: String
    let from: String         // alias it was on
    let to: String           // alias it moved to
    let fromEmail: String    // as the switch itself reported them
    let toEmail: String
    let sessions: Int
    let until: Date
}

@MainActor
final class AppModel: ObservableObject {
    enum PanelItem: Equatable { case mac(String), account(String) }

    @Published var status: FleetStatus? {
        // The full point comes from the Macs' auto-swap thresholds: History's numbers built
        // before the status arrived used the default, so build them again when it moves.
        didSet { if insights != nil, Self.fullAt(status) != Self.fullAt(oldValue) { rebuildHistory() } }
    }
    @Published var lastRead: Date?
    @Published var error: String?
    @Published var loading = false
    @Published var moving: String?            // "mac→to" while a move runs
    @Published var undo: UndoRecord?
    @Published var toast: String?
    /// The toast reports a failure (red), not a done move (green).
    @Published var toastIsError = false
    /// The panel is on screen (its character only moves then).
    @Published var panelVisible = false
    /// The panel row whose details are open, and the companies whose used-up accounts
    /// are shown; both close with the panel, so it always opens short.
    @Published var panelOpen: PanelItem?
    @Published var panelUnfolded: Set<String> = []
    /// The dashboard page showing (the sidebar's pick; ⌘1–⌘5, ⌘, for Settings).
    @Published var page: DashboardPage = DashboardPage.fromArguments()
    /// This Mac's switching settings (auto-swap, instant swap, checkpoint, burn guard).
    @Published var controls = SwapControls()
    /// The control being changed right now (its key), so it shows as working.
    @Published var controlBusy: String?
    /// A move waiting for its one confirm (the card over the Accounts page, or the
    /// panel's confirm-in-place: `origin` says which).
    @Published var pendingMove: MoveRequest?
    /// A login to renew, with its steps (the card over the Accounts page). Closing the
    /// card, or opening it for another login, stops a sign-in still running from it.
    @Published var renewing: LoginIssue? {
        didSet { if let r = remoteLogin, r.issue != renewing { cancelRemoteLogin() } }
    }
    /// Another Mac being restarted from here (the Restart card); it goes on when the window closes.
    @Published var restart: RestartRun?
    /// Another Mac's login being renewed from here ("Sign in from this Mac").
    @Published var remoteLogin: RemoteLoginState?
    /// The swap-guard process running it (Cancel stops it).
    var remoteLoginPID: pid_t?
    @Published var settings: AlertSettings { didSet { save() } }
    @Published var crewChoices: [String: Character] { didSet { save() } }
    @Published var pollMinutes: Double { didSet { save(); schedule() } }
    /// The menu bar character in one colour, following light and dark (off: in its own colours).
    @Published var plainMenuIcon: Bool { didSet { save() } }
    /// A battery-style meter beside the number in the menu bar.
    @Published var menuMeter: Bool { didSet { save() } }
    @Published var now = Date()
    /// The usage history; read only while the dashboard is open, dropped when it closes.
    @Published var history: History?
    /// History's Weeks card: each Claude account's weeks, reset to reset, and its hours with work.
    @Published var weekUse: [WeekUse] = []
    @Published var weekHours: [String: Set<Double>] = [:]
    var dashboardOpen = false { didSet { if !dashboardOpen { if pendingMove?.origin == .dashboard { pendingMove = nil }; renewing = nil; history = nil; insights = nil; burn = nil; burnShown = false; historyShown = false; historyFilter = HistoryFilter(); historyOpenSession = nil } } }
    /// History across every Mac, for the dashboard's History tab (read on demand).
    @Published var insights: Insights? { didSet { rebuildHistory() } }
    /// What the History tab is narrowed to (a stretch of time, accounts, Macs, hours).
    @Published var historyFilter = HistoryFilter() { didSet { if historyFilter != oldValue { rebuildHistory() } } }
    /// The work the filter keeps.
    private(set) var activitySummary: ActivitySummary?
    /// Weekly quota per account in the filtered stretch (every account: the table that
    /// shows it marks the picked ones instead of hiding the rest).
    private(set) var quotaStats: [QuotaStats] = []
    /// Every account's week % series for the quota chart (Claude, Codex, Grok), built
    /// once per read: it sorts every Codex reading, too slow to redo on each redraw.
    private(set) var weeklyAccounts: [Insights.Account] = []
    /// "What to change": from the whole range, so picking one doesn't change the list.
    private(set) var historyFindings: [HistoryFinding] = []
    private var activityCache: [HistoryFilter: ActivitySummary] = [:]
    /// The session opened under its row in "Where the usage went".
    @Published var historyOpenSession: String?
    @Published var loadingInsights = false
    /// A new range keeps the old numbers on screen (dimmed) until the new ones arrive.
    @Published var insightsDays = 14 { didSet { if insightsDays != oldValue { historyFilter = HistoryFilter(); loadInsights(); if burnShown { loadBurn() } } } }

    /// The point where an account counts as used up: the lowest auto-swap threshold
    /// on any Mac (the kit moves off an account there), else 97%.
    var fullAt: Double { Self.fullAt(status) }
    /// Full for the Weeks card: the same point, but quota readings are whole percents, so
    /// with auto-swap at 99.9% a week read at 99% is as full as a reading can show.
    var weekFullAt: Double { min(fullAt, 99) }
    private static func fullAt(_ s: FleetStatus?) -> Double { (s?.allMacs ?? []).compactMap(\.autoThreshold).min() ?? 97 }

    /// Built once per new read or filter, never while drawing (hover redraws often).
    private func rebuildHistory() {
        activityCache = [:]
        guard let ins = insights else {
            activitySummary = nil; quotaStats = []; historyFindings = []; weekUse = []; weekHours = [:]; weeklyAccounts = []; return
        }
        let f = historyFilter
        // Every account's weeks (the card dims the ones not picked, like the Accounts table).
        weekUse = WeekUse.compute(ins, cap: weekFullAt)
        weekHours = (ins.claudeActivity ?? []).reduce(into: [:]) { $0[$1.account, default: []].insert($1.h) }
        let end = Date(), start = QuotaStats.start(days: ins.days, before: end)
        let whole = historyActivity(HistoryFilter())
        activitySummary = historyActivity(f)
        let weekly = ins.weeklyAccounts
        weeklyAccounts = weekly
        let all = QuotaStats.compute(weekly, from: start, to: end, cap: fullAt,
                                     usd: { k, a, b in ins.usd(account: k, filter: HistoryFilter(from: a, to: b)) })
        historyFindings = HistoryFinding.compute(quota: all, activity: whole, days: ins.days)
        var others = f; others.accounts = []
        // Quota belongs to the account, not a Mac or an hour of the day: with those picked,
        // "per 1%" would set part of the work against all of the quota, so it stays out.
        let partial = !f.macs.isEmpty || f.weekday != nil || f.hours != nil
        quotaStats = others.isEmpty ? all
            : QuotaStats.compute(weekly, from: max(start, f.from ?? start), to: min(end, f.to ?? end), cap: fullAt,
                                 usd: { k, a, b in
                                     guard !partial else { return nil }
                                     var g = others; g.from = a; g.to = b
                                     return ins.usd(account: k, filter: g)
                                 })
    }

    /// The work under any filter (each chart leaves out the part it draws itself, so
    /// what you click in a chart stays in it). Kept until the next read or filter.
    func historyActivity(_ f: HistoryFilter) -> ActivitySummary {
        if let a = activityCache[f] { return a }
        guard let ins = insights else { return ActivitySummary(Insights.empty) }
        let a = ActivitySummary(ins, filter: f)
        activityCache[f] = a
        return a
    }

    /// When the read now running began (for the elapsed time while loading).
    @Published var insightsSince: Date?
    @Published var burnSince: Date?
    /// The last read of the History / Burn tab came back empty (the tab shows why and
    /// offers to try again, instead of a skeleton that never resolves).
    @Published var insightsFailed = false
    @Published var burnFailed = false
    /// The Burn tab is the one showing (so a range change reads it too).
    var burnShown = false
    /// The History tab is the one showing (so a refresh reads it too).
    var historyShown = false

    /// Shows the last result at once, then reads fresh (each Mac's logs; the first
    /// read of a Mac can take minutes, later ones reuse its cache).
    /// Debug renders of a fixed state: the tabs' own reads stay off.
    var holdLoads = false

    func loadInsights(force: Bool = false) {
        guard !loadingInsights, !holdLoads else { return }
        insightsFailed = false
        if !force, let i = insights, i.days == insightsDays, i.partial != true,
           let g = i.generatedAt, Date().timeIntervalSince1970 - g < 600 { return }
        loadingInsights = true
        insightsSince = Date()
        let days = insightsDays
        Task {
            if insights?.days != days, let c = await SwapGuard.insights(days: days, cached: true),
               c.days == days, days == insightsDays { insights = c }
            var got = false
            // A slow Mac: the others show as they answer (its last numbers meanwhile).
            let token = UUID(); insightsToken = token
            if days == insightsDays, let fresh = await SwapGuard.insights(days: days, cached: false, fresh: force, progress: { [weak self] p in
                Task { @MainActor in
                    guard let self, self.insightsToken == token, self.loadingInsights, days == self.insightsDays else { return }
                    self.insights = p
                }
            }), days == insightsDays { insights = fresh; got = true }
            insightsToken = nil
            if days == insightsDays, !got, insights?.days != days { insightsFailed = true }
            loadingInsights = false
            insightsSince = nil
            // The range changed while this read ran: read the one now picked.
            if days != insightsDays { insightsRetries = 0; loadInsights(); return }
            // A Mac that hasn't answered yet is usually still reading its logs for the
            // first time (it keeps going there): ask again in a while, a few times.
            if let i = insights, (i.macs ?? []).contains(where: { $0.answered == false }),
               insightsRetries < 6, dashboardOpen {
                insightsRetries += 1
                try? await Task.sleep(nanoseconds: 90_000_000_000)
                if dashboardOpen, days == insightsDays { loadInsights(force: true) }
            } else if let i = insights, !(i.macs ?? []).contains(where: { $0.answered == false }) {
                insightsRetries = 0
            }
        }
    }
    private var insightsRetries = 0
    private var insightsToken: UUID?
    private var burnToken: UUID?

    /// Where the usage went and what wasted it, for the dashboard's Burn tab; it uses
    /// the History tab's range.
    @Published var burn: Burn?
    @Published var loadingBurn = false
    private var burnRetries = 0

    func loadBurn(force: Bool = false) {
        guard !loadingBurn, !holdLoads else { return }
        burnFailed = false
        if !force, let b = burn, b.days == insightsDays, b.partial != true,
           let g = b.generatedAt, Date().timeIntervalSince1970 - g < 600 { return }
        loadingBurn = true
        burnSince = Date()
        let days = insightsDays
        Task {
            if burn?.days != days, let c = await SwapGuard.burn(days: days, cached: true), c.days == days, days == insightsDays { burn = c }
            var got = false
            let token = UUID(); burnToken = token
            if days == insightsDays, let fresh = await SwapGuard.burn(days: days, cached: false, fresh: force, progress: { [weak self] p in
                Task { @MainActor in
                    guard let self, self.burnToken == token, self.loadingBurn, days == self.insightsDays else { return }
                    self.burn = p
                }
            }), days == insightsDays { burn = fresh; got = true }
            burnToken = nil
            if days == insightsDays, !got, burn?.days != days { burnFailed = true }
            loadingBurn = false
            burnSince = nil
            if days != insightsDays { burnRetries = 0; loadBurn(); return }
            // A Mac reading its logs for the first time: ask again in a while.
            if let b = burn, (b.macs ?? []).contains(where: { $0.answered == false }), burnRetries < 6, dashboardOpen {
                burnRetries += 1
                try? await Task.sleep(nanoseconds: 90_000_000_000)
                if dashboardOpen, days == insightsDays { loadBurn(force: true) }
            } else { burnRetries = 0 }
        }
    }

    var alertState: AlertState
    let preview: Bool
    private var timer: Timer?
    private var tick: Timer?
    private(set) var awakeSince = Date()
    var onChange: (() -> Void)?

    private let defaults = UserDefaults.standard
    private static let stateURL: URL = {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("overclaude-bar", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("alert-state.json")
    }()

    init(preview: Bool = false) {
        self.preview = preview
        Self.carryOldSettings()
        settings = (defaults.data(forKey: "alertSettings")).flatMap { try? JSONDecoder().decode(AlertSettings.self, from: $0) } ?? AlertSettings()
        crewChoices = (defaults.data(forKey: "crew")).flatMap { try? JSONDecoder().decode([String: Character].self, from: $0) } ?? [:]
        let p = defaults.double(forKey: "pollMinutes")
        pollMinutes = p > 0 ? p : 2
        plainMenuIcon = defaults.bool(forKey: "plainMenuIcon")
        menuMeter = defaults.object(forKey: "menuMeter") as? Bool ?? false
        alertState = (try? Data(contentsOf: Self.stateURL)).flatMap { try? JSONDecoder().decode(AlertState.self, from: $0) } ?? AlertState()
    }

    /// The app was "overclaude" (local.overclaude.bar) before 1.13: on the first launch as
    /// Huddle, take its settings over (characters, alerts, menu bar spot) so nothing resets.
    private static func carryOldSettings() {
        let d = UserDefaults.standard
        guard Bundle.main.bundleIdentifier == "local.huddle.app", d.object(forKey: "carriedOldSettings") == nil else { return }
        for (k, v) in d.persistentDomain(forName: "local.overclaude.bar") ?? [:] where d.object(forKey: k) == nil { d.set(v, forKey: k) }
        d.set(true, forKey: "carriedOldSettings")
    }

    private func save() {
        defaults.set(try? JSONEncoder().encode(settings), forKey: "alertSettings")
        defaults.set(try? JSONEncoder().encode(crewChoices), forKey: "crew")
        defaults.set(pollMinutes, forKey: "pollMinutes")
        defaults.set(plainMenuIcon, forKey: "plainMenuIcon")
        defaults.set(menuMeter, forKey: "menuMeter")
        onChange?()
    }

    private func saveState() {
        guard !preview else { return }
        try? JSONEncoder().encode(alertState).write(to: Self.stateURL, options: .atomic)
    }

    // MARK: polling

    func start() {
        guard !preview else { return }
        GrokDashboardSync.shared.start(model: self)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.awakeSince = Date()
                await self?.refresh()
            }
        }
        // Open at login is a saved choice (on by default). Reinstalling the app drops
        // macOS's registration, so it is put back at every launch while the choice is on.
        if wantsLogin, SMAppService.mainApp.status != .enabled { try? SMAppService.mainApp.register() }
        schedule()
        tick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.secondTick() }
        }
        showLastStatus()
        Task { await refresh() }
    }

    /// Opens with the last fleet status the kit saved (cache/fleet.json, the same answer
    /// `fleet status` gives) instead of an empty panel: each Mac's age counts from when
    /// it was read, and the read just started replaces it. Alerts are judged only on
    /// what a read brings.
    private func showLastStatus() {
        guard status == nil,
              let d = FileManager.default.contents(atPath: "\(SwapGuard.stateRoot)/cache/fleet.json"),
              let s = try? FleetStatus.decode(d), let at = s.checkedAt?.date else { return }
        status = s
        lastRead = at
        onChange?()
    }

    private func schedule() {
        guard !preview else { return }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: max(1, pollMinutes) * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                await self?.refresh()
                // The dashboard's History / Burn tab reads again once its numbers are
                // 10 minutes old (each load skips while they are fresher), so a page
                // left open keeps up without a click.
                guard let self, self.dashboardOpen else { return }
                if self.historyShown { self.loadInsights() }
                if self.burnShown { self.loadBurn() }
            }
        }
    }

    private var ticks = 0
    private func secondTick() {
        ticks += 1
        // Every second only while the Undo countdown shows; else every 15 s.
        guard undo != nil || ticks % 15 == 0 else { return }
        now = Date()
        if let u = undo, u.until < now { undo = nil; onChange?() }
    }

    /// Called when the panel opens: refresh if the data is over 30 s old.
    func panelOpened() {
        now = Date()
        if let l = lastRead, now.timeIntervalSince(l) < 30 { return }
        Task { await refresh() }
    }

    /// Refresh, from the dashboard's button or ⌘R: the fleet, and the dashboard tab
    /// that is showing (History or Burn).
    func refreshAll() {
        Task { await refresh() }
        guard dashboardOpen else { return }
        if historyShown { loadInsights(force: true) }
        if burnShown { loadBurn(force: true) }
    }

    func refresh() async {
        guard !preview, !loading else { return }
        loading = true
        defer { loading = false }
        do {
            let data = try await SwapGuard.run(["fleet", "status"], timeout: 60)
            let s = try FleetStatus.decode(data)
            status = s
            let assigned = crewChoices.merging(crew) { _, current in current }
            if assigned != crewChoices { crewChoices = assigned }
            lastRead = Date()
            error = nil
            // Alerts are only judged (and used up) while they can be shown; only then
            // does keepalive stay quiet.
            if settings.enabled, await Notifier.authorized() {
                await evaluateAlerts(s)
                SwapGuard.heartbeat()
            } else {
                SwapGuard.clearHeartbeat()
            }
        } catch {
            self.error = "Couldn't read fleet status: \(error)"
            SwapGuard.clearHeartbeat()
        }
        if dashboardOpen { history = await SwapGuard.history(days: 8) }
        now = Date()
        onChange?()
    }

    /// The dashboard opened: fresh data and the history.
    func dashboardOpened() {
        dashboardOpen = true
        insightsRetries = 0
        now = Date()
        Task {
            if let l = lastRead, Date().timeIntervalSince(l) < 30 {
                history = await SwapGuard.history(days: 8)
            } else {
                await refresh()
            }
        }
    }

    func load(fixture s: FleetStatus) {
        status = s
        lastRead = Date()
    }

    // MARK: derived

    var crew: [String: Character] {
        guard let s = status else { return [:] }
        return Crew.assign(aliases: s.accounts.map(\.alias), codexAliases: s.codex.map(\.alias),
                           grokAliases: s.windowAccounts.filter(\.isGrok).map(\.alias), saved: crewChoices)
    }

    func character(_ alias: String) -> Character { crew[alias] ?? crewChoices[alias] ?? .kapi }

    func chooseCharacter(_ choice: Character, for alias: String) {
        var selected = crewChoices.merging(crew) { _, current in current }
        let previous = selected[alias]
        if let owner = selected.first(where: { $0.value == choice && $0.key != alias })?.key {
            selected[owner] = previous
        }
        selected[alias] = choice
        crewChoices = selected
    }

    var thisMac: MacStatus? { status?.thisMac }
    var activeHere: UsageEntry? { thisMac?.activeAlias.flatMap { status?.usage(alias: $0) } }

    var suggestion: Suggestion? {
        guard let s = status else { return nil }
        return Rules.suggestion(s, now: now)
    }

    /// Something needs the user: a suggestion, a dead login, or a stopped Mac.
    var needsYou: Bool {
        guard let s = status else { return error != nil }
        if suggestion != nil { return true }
        if s.accounts.contains(where: { !Rules.deadOn($0.email, org: $0.organizationUuid, in: s, now: now).isEmpty }) { return true }
        if s.accounts.contains(where: { !($0.suspectOn ?? []).isEmpty }) { return true }
        return s.allMacs.contains { !$0.isThisMac && $0.online == false }
    }

    // MARK: alerts

    private func evaluateAlerts(_ s: FleetStatus) async {
        let shown = AlertEngine.evaluate(s, now: Date(), settings: settings, state: &alertState, awakeSince: awakeSince)
        for a in shown { Notifier.post(a) }
        // The summary: "overnight" = since the quiet hours last began. The history is
        // read only when the summary is due.
        let now = Date()
        var swaps: [String] = []
        if AlertEngine.summaryDue(now: now, settings: settings, state: alertState) {
            let cal = Calendar.current
            var start = cal.date(bySettingHour: settings.quietStart / 60, minute: settings.quietStart % 60, second: 0, of: now) ?? now
            if start > now { start = cal.date(byAdding: .day, value: -1, to: start) ?? start }
            swaps = await SwapGuard.swaps(since: start)
        }
        if let sum = AlertEngine.summary(s, now: now, settings: settings, state: &alertState, overnightSwaps: swaps) {
            Notifier.post(sum)
        }
        saveState()
    }

    /// Replays every rule from the built-in scene, as notifications (for testing).
    func replayAlerts(_ fixture: FleetStatus) {
        var st = AlertState()
        let t = Date()
        var all = AlertEngine.evaluate(fixture, now: t, settings: AlertSettings(), state: &st, awakeSince: t - 3600)
        all += AlertEngine.evaluate(fixture, now: t + 700, settings: AlertSettings(), state: &st, awakeSince: t - 3600)
        st.lastSummaryDay = nil
        var s2 = AlertSettings(); s2.summaryAt = 0; s2.quietEnabled = false
        if let sum = AlertEngine.summary(fixture, now: t, settings: s2, state: &st, overnightSwaps: ["mini work → extra 05:38"]) { all.append(sum) }
        for a in all { Notifier.post(a) }
    }

    // MARK: moves

    /// Moves a Mac to an account. `expect`: the account the Mac must still be on
    /// (from a notification that may be old); nil from the panel, which is current.
    @discardableResult
    func move(macTarget: String, mac: String, to: String, expect: String? = nil) async -> Bool {
        guard let s = status, moving == nil else { return false }
        let m = s.allMacs.first { $0.moveTarget == macTarget || $0.name == macTarget }
        moving = "\(macTarget)→\(to)"
        defer { moving = nil }
        if preview {
            undo = UndoRecord(mac: mac, moveTarget: macTarget, from: m?.activeAlias ?? "?", to: to, fromEmail: "", toEmail: "",
                              sessions: m?.sessions ?? 0, until: Date() + 600)
            return true
        }
        let r = await SwapGuard.move(mac: macTarget, to: s.usage(alias: to)?.email ?? to, expect: expect, by: "panel")
        var ok = false
        if r.switched == true, let fromEmail = r.from, !fromEmail.isEmpty, let toEmail = r.to, !toEmail.isEmpty {
            // Undo goes by what the switch reported, not by the last poll.
            let fromAlias = s.usage(email: fromEmail)?.alias ?? fromEmail
            let toAlias = s.usage(email: toEmail)?.alias ?? toEmail
            undo = UndoRecord(mac: mac, moveTarget: macTarget, from: fromAlias, to: toAlias, fromEmail: fromEmail, toEmail: toEmail,
                              sessions: m?.sessions ?? 0, until: Date() + 600)
            toast = nil
            ok = true
        } else if r.switched == true {
            toastIsError = false
            toast = "\(mac) moved to \(to). Undo isn't offered: the switch didn't say where it came from."
            ok = true
        } else {
            toastIsError = true
            toast = "\(mac) didn't move: \(Self.explain(r))"
        }
        await refresh()
        return ok
    }

    func undoMove() async {
        guard let u = undo, moving == nil else { return }
        guard u.until > Date() else { undo = nil; return }
        moving = "undo"
        defer { moving = nil }
        if preview { undo = nil; return }
        let r = await SwapGuard.move(mac: u.moveTarget, to: u.fromEmail, expect: u.toEmail, by: "undo")
        toastIsError = r.switched != true
        toast = r.switched == true ? "\(u.mac) is back on \(u.from)." : "Undo didn't run: \(Self.explain(r))"
        undo = nil
        await refresh()
    }

    static func explain(_ r: SwapGuard.MoveResult) -> String {
        switch r.reason ?? "" {
        case "not-on-that-account": return "it has moved since."
        case "relogin-required": return "that account needs a new login there."
        case "login-ending": return "that account's login ends within hours."
        case "target-not-logged-in-here": return "that account isn't logged in there."
        case "already-active": return "it is already on that account."
        case "offline": return "the Mac didn't answer."
        case "kit-too-old": return "overclaude there is too old (overclaude update)."
        case "lock-busy": return "another swap is running there."
        case "keychain-locked": return "it can't switch over SSH without its take agent (overclaude install there)."
        case "agent-no-answer": return "its take agent didn't run; nothing was switched."
        case "agent-slow": return "its take agent is slow; the switch may still finish."
        default: return r.detail ?? r.reason ?? "unknown error"
        }
    }

    // MARK: login item

    /// The saved Open at login choice; on unless the user turned it off.
    private var wantsLogin: Bool {
        get { defaults.object(forKey: "openAtLogin") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "openAtLogin") }
    }

    var launchAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            wantsLogin = newValue
            do { newValue ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
            catch { toastIsError = true; toast = "Login item: \(error.localizedDescription)" }
            objectWillChange.send()
        }
    }
}
