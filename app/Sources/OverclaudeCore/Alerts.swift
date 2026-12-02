import Foundation

public enum AlertRule: String, Codable, Sendable {
    case deadLogin, loginEnding, twoMacs, swapWaiting, noRoom, macStopped, summary
}

/// An action a notification can offer.
public enum AlertAction: Codable, Equatable, Sendable {
    /// `expect`: the account the Mac was on when the alert fired; the move is
    /// refused if it has moved on since.
    case move(macTarget: String, mac: String, to: String, expect: String?)
    case none
}

public struct Alert: Codable, Equatable, Sendable, Identifiable {
    public var id: String { key }
    public let key: String          // dedup key: once per key
    public let rule: AlertRule
    public let title: String
    public let body: String
    public let action: AlertAction
    public let at: Date

    public init(key: String, rule: AlertRule, title: String, body: String, action: AlertAction = .none, at: Date) {
        self.key = key; self.rule = rule; self.title = title; self.body = body; self.action = action; self.at = at
    }
}

public struct AlertSettings: Codable, Equatable, Sendable {
    public var enabled = true
    public var quietEnabled = true
    public var quietStart = 3 * 60     // minutes after midnight
    public var quietEnd = 9 * 60
    public var summaryEnabled = true
    public var summaryAt = 10 * 60

    public init() {}

    public func isQuiet(_ date: Date, calendar: Calendar = .current) -> Bool {
        guard quietEnabled, quietStart != quietEnd else { return false }
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return quietStart < quietEnd ? (m >= quietStart && m < quietEnd) : (m >= quietStart || m < quietEnd)
    }
}

/// What the engine remembers between polls and restarts.
public struct AlertState: Codable, Equatable, Sendable {
    public var fired: [String: Date] = [:]         // key -> when shown (or held)
    public var held: [Alert] = []                  // waiting for the summary
    public var firstSeen: [String: Date] = [:]     // condition key -> first poll it held
    public var lastSummaryDay: String?
    public var lastPoll: Date?

    public init() {}

    /// Forget keys older than two weeks.
    mutating func prune(now: Date) {
        fired = fired.filter { now.timeIntervalSince($0.value) < 14 * 86400 }
    }
}

public enum AlertEngine {
    static let twoMacsAfter: TimeInterval = 10 * 60
    static let deferredAfter: TimeInterval = 15 * 60
    static let stoppedAfter: TimeInterval = 15 * 60

    static func dayKey(_ d: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: d)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// Evaluates one poll. Returns the alerts to show now; held ones go to state.held.
    /// `awakeSince` is when the app started or the Mac last woke: "Mac stopped" needs
    /// the app to have been watching for the whole 15 minutes.
    public static func evaluate(_ s: FleetStatus, now: Date, settings: AlertSettings,
                                state: inout AlertState, awakeSince: Date,
                                calendar: Calendar = .current) -> [Alert] {
        state.prune(now: now)
        defer { state.lastPoll = now }
        guard settings.enabled else { return [] }
        let quiet = settings.isQuiet(now, calendar: calendar)
        var show: [Alert] = []
        var live = Set<String>()   // condition keys that hold this poll

        func emit(_ a: Alert, throughQuiet: Bool) {
            guard state.fired[a.key] == nil else { return }
            state.fired[a.key] = now
            if quiet && !throughQuiet { state.held.append(a) } else { show.append(a) }
        }
        func lasted(_ cond: String, _ dur: TimeInterval) -> Bool {
            live.insert(cond)
            let first = state.firstSeen[cond] ?? now
            state.firstSeen[cond] = first
            return now.timeIntervalSince(first) >= dur
        }

        // 1 · Dead login / login ending soon.
        for m in s.allMacs where m.online == true {
            for a in m.accounts ?? [] {
                guard let email = a.email else { continue }
                let label = s.usage(email: email)?.alias ?? a.name
                let ended = a.loginExpiresAt.map { $0.date <= now } ?? false
                let active = a.active == true
                if a.status == "relogin_required" || ended {
                    let fix = a.number.map { "On \(m.displayName): swap-guard login \($0)" } ?? "Sign in again on \(m.displayName)"
                    let busy = active && (m.busy ?? 0) > 0 ? ", with \(m.busy!) session\(m.busy == 1 ? "" : "s") busy" : ""
                    emit(Alert(key: "dead:\(m.name):\(email.lowercased()):\(dayKey(now, calendar: calendar))",
                               rule: .deadLogin,
                               title: "\(m.displayName): \(label) needs a new login",
                               body: (active ? "It is the active account there\(busy). " : "") + fix + ".",
                               at: now),
                         throughQuiet: active)
                } else if let end = a.loginExpiresAt?.date, end.timeIntervalSince(now) < Rules.loginSoon {
                    emit(Alert(key: "ending:\(email.lowercased()):\(dayKey(now, calendar: calendar))",
                               rule: .loginEnding,
                               title: "\(label)'s login ends \(Fmt.day(end)) (\(Fmt.left(end.timeIntervalSince(now))))",
                               body: "Renew it on \(m.displayName): swap-guard login \(a.number.map(String.init) ?? "<n>").",
                               at: now),
                         throughQuiet: false)
                }
            }
        }

        // 2 · Two or more Macs on one account that won't last.
        for u in s.accounts {
            let on = s.macs(on: u.alias)
            guard on.count >= 2, u.sevenDay?.willLastToReset == false else { continue }
            guard lasted("two:\(u.alias)", twoMacsAfter) else { continue }
            let reset = u.sevenDay?.resetsAt?.date
            let names = on.map(\.displayName)
            // Offer to move the Mac that is not this one (or the last), to its best target.
            let mover = on.first { !$0.isThisMac } ?? on.last!
            let target = mover.bestTarget.flatMap { alias in s.usage(alias: alias).flatMap { $0.usesWindows ? nil : alias } }
            let action: AlertAction = target.map { .move(macTarget: mover.moveTarget, mac: mover.displayName, to: $0, expect: u.email) } ?? .none
            let movePart = target.map { " Move \(mover.displayName) → \($0)?" } ?? ""
            emit(Alert(key: "two:\(u.alias):\(reset.map { String(Int($0.timeIntervalSince1970)) } ?? "?")",
                       rule: .twoMacs,
                       title: "\(u.alias) is on \(names.joined(separator: " and "))",
                       body: "At this pace it runs out \(Fmt.when(u.sevenDay?.projectedExhaustionAt?.date, now: now, calendar: calendar)), before its \(Fmt.when(reset, now: now, calendar: calendar)) reset.\(movePart)",
                       action: action, at: now),
                 throughQuiet: false)
        }

        // 3 · A swap waiting on busy sessions, or no account with room.
        for m in s.allMacs where m.online == true {
            if let d = m.deferred, let since = d.since?.date, now.timeIntervalSince(since) >= deferredAfter {
                let target = (d.to ?? m.bestTarget).flatMap { alias in s.usage(alias: alias).flatMap { $0.usesWindows ? nil : alias } }
                emit(Alert(key: "defer:\(m.name):\(Int(since.timeIntervalSince1970))",
                           rule: .swapWaiting,
                           title: "\(m.displayName) has had a swap waiting for \(Int(now.timeIntervalSince(since) / 60)) min",
                           body: "\(m.activeAlias ?? "Its account") is near its limit. The swap\(target.map { " to \($0)" } ?? "") is waiting for \(d.busySessions ?? m.busy ?? 0) busy session\((d.busySessions ?? m.busy ?? 0) == 1 ? "" : "s").",
                           action: target.map { .move(macTarget: m.moveTarget, mac: m.displayName, to: $0, expect: m.activeAccount?.email) } ?? .none,
                           at: now),
                     throughQuiet: false)
            }
            let thr = m.autoThreshold ?? 97
            let logged = (m.accounts ?? []).filter { $0.status == "ok" }
            let pcts = logged.compactMap { a in a.email.flatMap { s.usage(email: $0)?.sevenDay?.pct } }
            if !logged.isEmpty, pcts.count == logged.count, pcts.allSatisfy({ $0 >= thr }) {
                emit(Alert(key: "noroom:\(m.name):\(dayKey(now, calendar: calendar))",
                           rule: .noRoom,
                           title: "\(m.displayName) has no account with room",
                           body: "Every account logged in there is at \(Int(thr))% or more.",
                           at: now),
                     throughQuiet: false)
            }
        }

        // 4 · A Mac with busy sessions stopped answering (allowed in quiet hours). A
        // Mac counts as stopped when the hub's read of it fails (online == false) for
        // 15 minutes of polls; a slow self-report alone is not an outage.
        let watchedLongEnough = now.timeIntervalSince(awakeSince) >= stoppedAfter
        let remotes = s.allMacs.filter { !$0.isThisMac }
        // Every other Mac down at once means this Mac lost its network: not their fault.
        let allDown = remotes.count >= 2 && remotes.allSatisfy { $0.online == false }
        for m in remotes where !allDown {
            if m.online != false {
                if (m.busy ?? 0) > 0 { state.fired["busy:\(m.name)"] = now } else { state.fired["busy:\(m.name)"] = nil }
                continue
            }
            guard state.fired["busy:\(m.name)"] != nil else { continue }
            let cond = "down:\(m.name)"
            guard lasted(cond, stoppedAfter), watchedLongEnough else { continue }
            let since = state.firstSeen[cond] ?? now
            emit(Alert(key: "stopped:\(m.name):\(Int(since.timeIntervalSince1970))",
                       rule: .macStopped,
                       title: "\(m.displayName) stopped answering at \(Fmt.df("HH:mm").string(from: since))",
                       body: "It had busy sessions. No reading for \(Fmt.age(now.timeIntervalSince(since))).",
                       at: now),
                 throughQuiet: true)
        }

        state.firstSeen = state.firstSeen.filter { live.contains($0.key) }
        // With no summary to carry them, held alerts come out when quiet hours end.
        if !quiet && !settings.summaryEnabled && !state.held.isEmpty {
            show += state.held
            state.held = []
        }
        if state.held.count > 20 { state.held = Array(state.held.suffix(20)) }
        return show
    }

    /// True when `summary` would send now (so the caller reads the history only then).
    public static func summaryDue(now: Date, settings: AlertSettings, state: AlertState, calendar: Calendar = .current) -> Bool {
        guard settings.enabled, settings.summaryEnabled, state.lastSummaryDay != dayKey(now, calendar: calendar) else { return false }
        let c = calendar.dateComponents([.hour, .minute], from: now)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0) >= settings.summaryAt
    }

    /// The daily summary, once a day at or after `summaryAt` (the time the user set,
    /// even inside quiet hours). Clears the held alerts it reports.
    public static func summary(_ s: FleetStatus, now: Date, settings: AlertSettings, state: inout AlertState,
                               overnightSwaps: [String], calendar: Calendar = .current) -> Alert? {
        guard summaryDue(now: now, settings: settings, state: state, calendar: calendar) else { return nil }
        let day = dayKey(now, calendar: calendar)
        state.lastSummaryDay = day

        let best = s.accounts
            .filter { $0.sevenDay?.willLastToReset != false && Rules.deadOn($0.email, in: s, now: now).isEmpty }
            .max { (Rules.room($0) ?? -1) < (Rules.room($1) ?? -1) }
        let title = best.map { "Use \($0.alias) first, only \(Fmt.pct(Rules.room($0).map { 100 - $0 })) used" } ?? "Good morning"
        var lines: [String] = []
        if overnightSwaps.isEmpty { lines.append("Overnight: no swaps.") }
        else { lines.append("Overnight: \(overnightSwaps.joined(separator: "; ")).") }
        if !state.held.isEmpty {
            lines.append("\(state.held.count) held: " + state.held.map(\.title).joined(separator: "; ") + ".")
        }
        let resetsToday = s.accounts.filter { $0.sevenDay?.resetsAt.map { calendar.isDate($0.date, inSameDayAs: now) } ?? false }
        for u in resetsToday { lines.append("\(u.alias) resets \(Fmt.when(u.sevenDay?.resetsAt?.date, now: now, calendar: calendar)).") }
        for c in s.windowAccounts {
            let name = c.alias == "codex" ? CodexDisplayName.primary(fallback: "Codex") : c.displayName
            if let room = Rules.room(c) {
                let reset = c.resetsAt.map { ", resets \(Fmt.when($0, now: now, calendar: calendar))" } ?? ""
                lines.append("\(name): \(Fmt.pct(100 - room)) used\(reset).")
            }
        }
        state.held = []
        return Alert(key: "summary:\(day)", rule: .summary, title: title, body: lines.joined(separator: " "), at: now)
    }
}
