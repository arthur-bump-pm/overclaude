import Foundation

/// A move waiting for its one confirm: which Mac, from which account to which, what it
/// moves, and what the check before it said. The Accounts page's confirm card and the
/// panel's confirm-in-place both show one of these, and both run it the same way.
public struct MoveRequest: Identifiable, Equatable, Sendable {
    /// Where the confirm shows: over the dashboard's Accounts page, or in the menu bar panel.
    public enum Origin: Equatable, Sendable { case dashboard, panel }

    public let id = UUID()
    public let origin: Origin
    public let mac: String
    public let moveTarget: String
    public let isThisMac: Bool
    public let from: String?
    public let fromEmail: String?
    public let to: String
    public let toTitle: String
    public let sessions: Int
    public let busy: Int
    /// The check's verdict (ok, busy, relogin-required, login-ending, unknown-target,
    /// not-signed-in, unknown); nil while it runs.
    public var verdict: String?
    public var detail: String?
    public var running = false

    public init(origin: Origin = .dashboard, mac: String, moveTarget: String, isThisMac: Bool, from: String?, fromEmail: String?,
                to: String, toTitle: String, sessions: Int, busy: Int, verdict: String? = nil, detail: String? = nil) {
        self.origin = origin; self.mac = mac; self.moveTarget = moveTarget; self.isThisMac = isThisMac
        self.from = from; self.fromEmail = fromEmail; self.to = to; self.toTitle = toTitle
        self.sessions = sessions; self.busy = busy; self.verdict = verdict; self.detail = detail
    }

    /// The request for moving `mac` to `u`, before its check has run.
    public init(origin: Origin = .dashboard, mac m: MacStatus, to u: UsageEntry) {
        let list = m.sessionList ?? []
        self.init(origin: origin, mac: m.displayName, moveTarget: m.moveTarget, isThisMac: m.isThisMac,
                  from: m.activeAlias, fromEmail: m.activeAccount?.email, to: u.alias, toTitle: u.title,
                  sessions: m.sessions ?? list.count, busy: m.busy ?? list.filter(\.isBusy).count)
    }

    /// Refused outright: switching there would strand the sessions.
    public var refused: Bool { MoveCheck.refuses(verdict) }

    /// The check is back, it didn't refuse, and nothing is running yet.
    public var canConfirm: Bool { verdict != nil && !refused && !running }

    /// How the check's line reads.
    public var tone: MoveCheck.Tone { MoveCheck.tone(verdict) }

    /// The verb on the confirm button.
    public var verb: String { isThisMac ? "Switch" : "Move" }
}

/// The check before a move, in plain words; shared by every confirm.
public enum MoveCheck {
    public enum Tone: Equatable, Sendable { case checking, ok, warn, refused }

    /// Verdicts that refuse the move (the confirm offers only Cancel).
    public static func refuses(_ verdict: String?) -> Bool {
        ["relogin-required", "login-ending", "unknown-target", "not-signed-in"].contains(verdict ?? "")
    }

    public static func tone(_ verdict: String?) -> Tone {
        guard let v = verdict else { return .checking }
        if refuses(v) { return .refused }
        return v == "ok" ? .ok : .warn
    }

    /// This Mac's `swap-guard preflight` verdict in plain words.
    public static func plain(_ verdict: String?, raw: String?, busy: Int) -> String {
        switch verdict ?? "" {
        case "ok": return "Ready: the account's login is good and nothing else here is working right now."
        case "busy": return "The account's login is good, but \(busy) session\(busy == 1 ? " is" : "s are") working right now. They switch too, within about 30 seconds."
        case "relogin-required": return "This account needs a new login here first. Re-login, then switch."
        case "login-ending": return "This account's login here ends within hours. Sessions moved to it would stop then: re-login first."
        case "unknown-target": return "This account isn't signed in on this Mac."
        default: return raw ?? couldNotCheck
        }
    }

    /// What the confirm says when this Mac's check gave no answer at all.
    public static let couldNotCheck = "Couldn't check this Mac first. The switch checks again before it runs."

    /// Another Mac can't be asked before the move; its last reading stands in (the Mac
    /// itself checks again, the same way, before it switches).
    public static func remote(_ m: MacStatus, _ u: UsageEntry, now: Date) -> (verdict: String, detail: String) {
        let acct = (m.accounts ?? []).first { a in
            (u.email != nil && a.isAccount(u)) || a.alias == u.alias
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

    /// The panel's two-line confirm: the question, then what it moves.
    public static func prompt(_ r: MoveRequest) -> (question: String, moves: String) {
        let q = r.isThisMac ? "Switch this Mac to \(r.to)?" : "Move \(r.mac) to \(r.to)?"
        let m = r.sessions == 0 ? "No open sessions to move."
            : "\(Fmt.count(r.sessions, "session")) move\(r.sessions == 1 ? "s" : "") within ~30 s."
        return (q, m)
    }

    /// The check looks at the login, not the week: the confirm says so when the week is
    /// nearly gone (90% and up). Nil below that.
    public static func weekWarning(_ u: UsageEntry, now: Date) -> String? {
        guard let p = u.sevenDay?.pct, p >= 90 else { return nil }
        return p >= 99 ? "\(u.displayName) has used its week (\(Fmt.pct(p))) until \(Fmt.when(u.sevenDay?.resetsAt?.date, now: now)): sessions moved there stop at the limit."
            : "\(u.displayName) has used \(Fmt.pct(p)) of its week."
    }
}
