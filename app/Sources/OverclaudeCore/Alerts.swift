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
        return Self.quiet(minute: (c.hour ?? 0) * 60 + (c.minute ?? 0), start: quietStart, end: quietEnd)
    }

    /// Minute of the day `m` falls in start ..< end (across midnight when end < start).
    static func quiet(minute m: Int, start: Int, end: Int) -> Bool {
        guard start != end else { return false }
        return start < end ? (m >= start && m < end) : (m >= start || m < end)
    }
}

/// What the engine remembers between polls and restarts.
public struct AlertState: Codable, Equatable, Sendable {
    public var fired: [String: Date] = [:]         // key -> when shown (or held)
    public var held: [Alert] = []                  // waiting for the summary
    /// Held alerts past the 20 kept by name, still to be counted (optional: state saved
    /// by an older version has none).
    public var heldDropped: Int?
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

    /// An account a Move can offer for Mac `m`: a Claude account in the status that is
    /// not the one `m` is already on.
    static func moveTarget(_ alias: String?, for m: MacStatus, in s: FleetStatus) -> String? {
        guard let alias, !alias.isEmpty, let u = s.usage(alias: alias), !u.usesWindows else { return nil }
        if u.alias == m.activeAlias || (m.activeAccount.map { $0.isAccount(u) } ?? false) { return nil }
        return alias
    }

    /// Where a waiting swap on `m` goes. swap-guard logs `to` as the cswap slot number
    /// on that Mac ("2"), which only that Mac's own accounts can name; an alias works
    /// too. A slot or name that reads as no account (or the one it is on) falls back
    /// to the Mac's best target.
    static func swapTarget(_ d: Deferred, on m: MacStatus, in s: FleetStatus) -> String? {
        let to = (d.to ?? "").trimmingCharacters(in: .whitespaces)
        let slot = Int(to).flatMap { n in (m.accounts ?? []).first { $0.number == n } }
        let named = slot.flatMap { a in s.usage(of: a)?.alias ?? a.alias }
        return moveTarget(named, for: m, in: s) ?? (slot == nil ? moveTarget(to, for: m, in: s) : nil)
            ?? moveTarget(m.bestTarget, for: m, in: s)
    }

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
                let label = s.usage(of: a)?.alias ?? a.name
                // Per slot: two slots can share an email (the key is unchanged without an organization).
                let acct = AccountKey.key(email, a.organizationUuid)
                let ended = a.loginExpiresAt.map { $0.date <= now } ?? false
                let active = a.active == true
                // swap-guard login refuses the account in use (it would end the token in use):
                // that one is renewed inside Claude Code, the renew card's two steps.
                let inUseFix = "In Claude Code on \(m.displayName), run /login and sign in as \(email) again. overclaude saves it within about 2 minutes; only if it says it couldn't, run cswap add in Terminal there"
                if a.status == "relogin_required" || ended {
                    let fix = active ? inUseFix
                        : a.number.map { "On \(m.displayName), run swap-guard login \($0) in Terminal" } ?? "Sign in again on \(m.displayName)"
                    let busy = active && (m.busy ?? 0) > 0 ? ", with \(m.busy!) session\(m.busy == 1 ? "" : "s") busy" : ""
                    emit(Alert(key: "dead:\(m.name):\(acct):\(dayKey(now, calendar: calendar))",
                               rule: .deadLogin,
                               title: "\(m.displayName): \(label) needs a new login",
                               body: (active ? "It is the active account there\(busy). " : "") + fix + ".",
                               at: now),
                         throughQuiet: active)
                } else if let end = a.loginExpiresAt?.date, end.timeIntervalSince(now) < Rules.loginSoon {
                    emit(Alert(key: "ending:\(acct):\(dayKey(now, calendar: calendar))",
                               rule: .loginEnding,
                               title: "\(label)'s login ends \(Fmt.day(end)) (\(Fmt.left(end.timeIntervalSince(now))))",
                               body: active ? "It is the account in use there. Renew it: \(inUseFix)."
                                   : a.number.map { "Renew it on \(m.displayName): in Terminal, run swap-guard login \($0)." } ?? "Sign in again on \(m.displayName).",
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
            // A Move only when it saves room (the suggestion's rule, so no offer can send a
            // Mac back); otherwise the shared account is used up and instant swap moves on.
            let target = moveTarget(mover.bestTarget, for: mover, in: s)
                .flatMap { t in s.usage(alias: t).map { Rules.savesRoom(from: u, to: $0, now: now) } == true ? t : nil }
            let action: AlertAction = target.map { .move(macTarget: mover.moveTarget, mac: mover.displayName, to: $0, expect: u.email) } ?? .none
            let movePart = target.map { " Move \(mover.displayName) → \($0)?" } ?? ""
            emit(Alert(key: "two:\(u.alias):\(reset.map { String(Fmt.int($0.timeIntervalSince1970)) } ?? "?")",
                       rule: .twoMacs,
                       title: "\(u.alias) is on \(names.joined(separator: " and "))",
                       body: "At this pace it runs out \(Fmt.roughly(u.sevenDay?.projectedExhaustionAt?.date, now: now, calendar: calendar)), before its \(Fmt.when(reset, now: now, calendar: calendar)) reset.\(movePart)",
                       action: action, at: now),
                 throughQuiet: false)
        }

        // 3 · A swap waiting on busy sessions, or no account with room.
        for m in s.allMacs where m.online == true {
            if let d = m.deferred, let since = d.since?.date, now.timeIntervalSince(since) >= deferredAfter {
                let target = swapTarget(d, on: m, in: s)
                emit(Alert(key: "defer:\(m.name):\(Fmt.int(since.timeIntervalSince1970))",
                           rule: .swapWaiting,
                           title: "\(m.displayName) has had a swap waiting for \(Fmt.int(now.timeIntervalSince(since) / 60)) min",
                           body: "\(m.activeAlias ?? "Its account") is near its limit. The swap\(target.map { " to \($0)" } ?? "") is waiting for \(d.busySessions ?? m.busy ?? 0) busy session\((d.busySessions ?? m.busy ?? 0) == 1 ? "" : "s").",
                           action: target.map { .move(macTarget: m.moveTarget, mac: m.displayName, to: $0, expect: m.activeAccount?.email) } ?? .none,
                           at: now),
                     throughQuiet: false)
            }
            let thr = m.autoThreshold ?? 97
            let logged = (m.accounts ?? []).filter { $0.status == "ok" }
            let pcts = logged.compactMap { a in s.usage(of: a)?.sevenDay?.pct }
            if !logged.isEmpty, pcts.count == logged.count, pcts.allSatisfy({ $0 >= thr }) {
                emit(Alert(key: "noroom:\(m.name):\(dayKey(now, calendar: calendar))",
                           rule: .noRoom,
                           title: "\(m.displayName) has no account with room",
                           body: "Every account logged in there is at \(Fmt.int(thr))% or more.",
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
            emit(Alert(key: "stopped:\(m.name):\(Fmt.int(since.timeIntervalSince1970))",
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
            if let n = state.heldDropped, n > 0 {
                show.append(Alert(key: "heldmore:\(Fmt.int(now.timeIntervalSince1970))", rule: .summary,
                                  title: "\(n) more alert\(n == 1 ? "" : "s") came in during quiet hours",
                                  body: "Only the latest 20 are kept to show.", at: now))
            }
            state.held = []
            state.heldDropped = nil
        }
        // Only the latest 20 are kept by name; the rest are counted, never dropped unsaid.
        if state.held.count > 20 {
            state.heldDropped = (state.heldDropped ?? 0) + state.held.count - 20
            state.held = Array(state.held.suffix(20))
        }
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

        // Use first: of the accounts that last with real room, the one that resets soonest
        // (its room is the first to go unused).
        let best = s.accounts
            .filter { $0.sevenDay?.willLastToReset != false && (Rules.room($0) ?? 0) >= 10
                && ($0.sevenDay?.resetsAt?.date ?? .distantFuture) > now
                && Rules.deadOn($0.email, org: $0.organizationUuid, in: s, now: now).isEmpty }
            .min { ($0.sevenDay?.resetsAt?.date ?? .distantFuture) < ($1.sevenDay?.resetsAt?.date ?? .distantFuture) }
        let title = best.map { "Use \($0.alias) first, only \(Fmt.pct(Rules.room($0).map { 100 - $0 })) used" } ?? "Good morning"
        var lines: [String] = []
        if overnightSwaps.isEmpty { lines.append("Overnight: no swaps.") }
        else { lines.append("Overnight: \(overnightSwaps.joined(separator: "; ")).") }
        if !state.held.isEmpty {
            let more = state.heldDropped ?? 0
            lines.append("\(state.held.count + more) held: " + state.held.map(\.title).joined(separator: "; ")
                         + (more > 0 ? "; and \(more) more" : "") + ".")
        }
        // One rule for every provider: an account gets a line when it resets today.
        let resetsToday = (s.usage ?? []).filter { $0.resetsAt.map { calendar.isDate($0, inSameDayAs: now) } ?? false }
        for u in resetsToday { lines.append("\(u.displayName) resets \(Fmt.when(u.resetsAt, now: now, calendar: calendar)).") }
        state.held = []
        state.heldDropped = nil
        return Alert(key: "summary:\(day)", rule: .summary, title: title, body: lines.joined(separator: " "), at: now)
    }
}
