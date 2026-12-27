import Foundation

/// A move the panel suggests: put <mac> on <to>.
public struct Suggestion: Equatable, Sendable {
    public let mac: String        // display name
    public let moveTarget: String // what `fleet move` takes ("local" for this Mac)
    public let from: String
    public let to: String
    public let why: String
}

public enum Rules {
    public static let loginSoon: TimeInterval = 3 * 86400

    /// % left on an account's week (100 − used), or Codex's binding window; always
    /// 0–100 (a reading over 100% used is no room, not negative room).
    public static func room(_ u: UsageEntry) -> Double? {
        let r: Double
        if u.atLimit { return 0 }
        if let v = u.room { r = v }
        else if u.usesWindows, let p = u.codexWindow?.pct { r = 100 - p }
        else if let p = u.sevenDay?.pct { r = 100 - p }
        else { return nil }
        return min(100, max(0, r))
    }

    /// The earliest login end for an account across the Macs that hold it.
    /// `org`: the account's organization (two slots can share an email); nil matches by email.
    public static func loginEnds(_ email: String?, org: String? = nil, in s: FleetStatus) -> (date: Date, mac: String)? {
        guard let email else { return nil }
        var best: (Date, String)?
        for m in s.allMacs {
            for a in m.accounts ?? [] where AccountKey.same(a.email, a.organizationUuid, email, org) {
                if let d = a.loginExpiresAt?.date, best == nil || d < best!.0 { best = (d, m.displayName) }
            }
        }
        return best.map { (date: $0.0, mac: $0.1) }
    }

    /// Dead on some Mac: relogin_required there, or its login has ended.
    public static func deadOn(_ email: String?, org: String? = nil, in s: FleetStatus, now: Date) -> [String] {
        guard let email else { return [] }
        return s.allMacs.compactMap { m in
            let hit = (m.accounts ?? []).contains { a in
                AccountKey.same(a.email, a.organizationUuid, email, org)
                    && (a.status == "relogin_required" || (a.loginExpiresAt.map { $0.date <= now } ?? false))
            }
            return hit ? m.displayName : nil
        }
    }

    public static func mood(_ u: UsageEntry, in s: FleetStatus, now: Date) -> Mood {
        if u.usesWindows {
            if let r = room(u), r <= 1 { return .sleepy }
            return .happy
        }
        if let r = room(u), r <= 1 { return .sleepy }
        if !deadOn(u.email, org: u.organizationUuid, in: s, now: now).isEmpty { return .worried }
        let onMacs = !s.macs(on: u.alias).isEmpty
        if onMacs && u.sevenDay?.willLastToReset == false { return .worried }
        if let end = loginEnds(u.email, org: u.organizationUuid, in: s), end.date.timeIntervalSince(now) < loginSoon { return .worried }
        return .happy
    }

    /// One move at most, to a Mac's own best target: off a capped account, or off one
    /// that runs out before its reset onto one that resets sooner and would end its
    /// week with room unused (using that first saves room; moving between accounts
    /// that both run out only moves the problem, and instant swap handles the cap).
    /// The soonest run-out first.
    /// Moving from `u` to `t` saves room: `u` runs out before its reset, while `t`
    /// lasts to its own, has real room (10% or more) and resets sooner (its reset still
    /// ahead), so its room would otherwise go unused. The one rule for every move
    /// offer, so none of them can send a Mac back.
    public static func savesRoom(from u: UsageEntry, to t: UsageEntry, now: Date) -> Bool {
        guard u.sevenDay?.willLastToReset == false, t.sevenDay?.willLastToReset != false, (room(t) ?? 0) >= 10,
              let tr = t.sevenDay?.resetsAt?.date, tr > now, let ur = u.sevenDay?.resetsAt?.date else { return false }
        return tr < ur
    }

    public static func suggestion(_ s: FleetStatus, now: Date) -> Suggestion? {
        var picks: [(Date, Suggestion)] = []
        for m in s.allMacs where m.online == true {
            guard let from = m.activeAlias, let to = m.bestTarget, to != from,
                  let u = s.usage(alias: from), !u.usesWindows,
                  let target = s.usage(alias: to), !target.usesWindows else { continue }
            let capped = (room(u) ?? 100) <= 1
            let wontLast = u.sevenDay?.willLastToReset == false
            guard capped || savesRoom(from: u, to: target, now: now) else { continue }
            let out = u.sevenDay?.projectedExhaustionAt?.date ?? now
            let toRoom = s.usage(alias: to).flatMap(room).map { "used only \(Fmt.int((100 - $0).rounded()))%" } ?? "room"
            let why: String
            if capped {
                why = "\(from) is out until \(Fmt.when(u.sevenDay?.resetsAt?.date, now: now)). \(to) has \(toRoom)."
            } else {
                why = "\(from) runs out \(Fmt.roughly(out, now: now)), before its \(Fmt.when(u.sevenDay?.resetsAt?.date, now: now)) reset. \(to) has \(toRoom) and resets sooner, \(Fmt.when(target.sevenDay?.resetsAt?.date, now: now)): use it first."
            }
            picks.append((out, Suggestion(mac: m.displayName, moveTarget: m.moveTarget, from: from, to: to, why: why)))
        }
        return picks.min { $0.0 < $1.0 }?.1
    }

    /// The panel's lead line: stay on this Mac's account, move to another, or nothing
    /// has room. The move target is the same one the suggestion card names.
    public struct Advice: Equatable, Sendable {
        public enum Kind: Equatable, Sendable { case stay, move, stuck }
        public let kind: Kind
        public let alias: String
        public let left: Double?
        public let resets: Date?
    }

    public static func advice(_ s: FleetStatus, now: Date) -> Advice? {
        guard let here = s.thisMac, let cur = here.activeAlias.flatMap({ s.usage(alias: $0) }), !cur.usesWindows else { return nil }
        let deadHere = deadOn(cur.email, org: cur.organizationUuid, in: s, now: now).contains(here.displayName)
        let sug = suggestion(s, now: now).flatMap { $0.moveTarget == here.moveTarget ? $0.to : nil }
        // Stay unless it is used up, its login is dead here, or the suggestion moves this
        // Mac (an account that runs out is used to the end: instant swap moves on).
        // With instant swap off nothing moves on at the cap: move off an account that runs
        // out, to a best target that lasts.
        let manual: String? = here.instantSwap == false && cur.sevenDay?.willLastToReset == false
            ? here.bestTarget.flatMap { b in s.usage(alias: b).flatMap { $0.sevenDay?.willLastToReset != false && (room($0) ?? 0) > 1 ? b : nil } }
            : nil
        let fine = (room(cur) ?? 100) > 1 && !deadHere && sug == nil && manual == nil
        if fine { return Advice(kind: .stay, alias: cur.alias, left: room(cur), resets: cur.sevenDay?.resetsAt?.date) }
        if let to = sug ?? manual ?? here.bestTarget, to != cur.alias, let t = s.usage(alias: to), !t.usesWindows, (room(t) ?? 0) > 1 {
            return Advice(kind: .move, alias: t.alias, left: room(t), resets: t.sevenDay?.resetsAt?.date)
        }
        return Advice(kind: .stuck, alias: cur.alias, left: room(cur), resets: cur.sevenDay?.resetsAt?.date)
    }

    /// A Claude login on one Mac that has ended or ends within `loginSoon`.
    public struct LoginIssue: Equatable, Sendable {
        public let mac: String        // display name
        public let isThisMac: Bool
        public let alias: String
        public let email: String?
        public let number: Int?
        public let ends: Date?
        public let dead: Bool
        /// The Mac is on this account right now (swap-guard login refuses it there).
        public let active: Bool
        /// That Mac's fleet name (nil for this Mac) and overclaude version.
        public let host: String?
        public let kit: String?

        public init(mac: String, isThisMac: Bool, alias: String, email: String?, number: Int?, ends: Date?, dead: Bool, active: Bool,
                    host: String? = nil, kit: String? = nil) {
            self.mac = mac; self.isThisMac = isThisMac; self.alias = alias; self.email = email
            self.number = number; self.ends = ends; self.dead = dead; self.active = active
            self.host = host; self.kit = kit
        }

        /// Another Mac's login that can be renewed from here (`swap-guard login <email>
        /// --host <mac>`: the sign-in opens in this Mac's browser). Not the account that Mac
        /// is on (its token is in use), and only where overclaude is 1.16 or newer.
        public var canSignInFromHere: Bool {
            !isThisMac && !active && email != nil && (host.map { !$0.isEmpty } ?? false)
                && Rules.kitAtLeast(kit, Rules.remoteLoginKit)
        }

        /// That Mac needs an overclaude update before it can be renewed from here.
        public var needsKitForSignIn: Bool {
            !isThisMac && !active && email != nil && !Rules.kitAtLeast(kit, Rules.remoteLoginKit)
        }
    }

    /// The first overclaude with re-login from another Mac.
    public static let remoteLoginKit = "1.16.0"

    /// Whether an overclaude version ("1.16.0", "1.16") is at least `min` (nil or junk: no).
    public static func kitAtLeast(_ kit: String?, _ min: String) -> Bool {
        guard let kit, !kit.isEmpty else { return false }
        func parts(_ v: String) -> [Int]? {
            let p = v.split(separator: ".").map { Int($0) }
            guard !p.isEmpty, !p.contains(where: { $0 == nil }) else { return nil }
            return p.compactMap { $0 }
        }
        guard let a = parts(kit), let b = parts(min) else { return false }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return true
    }

    /// Every dead or ending Claude login, per Mac: dead first, then the soonest end.
    public static func loginIssues(_ s: FleetStatus, now: Date) -> [LoginIssue] {
        var out: [LoginIssue] = []
        for m in s.allMacs {
            for a in m.accounts ?? [] {
                guard let u = s.accounts.first(where: { u in
                    (u.email != nil && a.isAccount(u)) || (u.email == nil && a.alias == u.alias)
                }) else { continue }
                let ends = a.loginExpiresAt?.date
                let dead = a.status == "relogin_required" || (ends.map { $0 <= now } ?? false)
                let ending = !dead && (ends.map { $0.timeIntervalSince(now) < loginSoon } ?? false)
                guard dead || ending else { continue }
                out.append(LoginIssue(mac: m.displayName, isThisMac: m.isThisMac, alias: u.alias, email: u.email, number: a.number,
                                      ends: ends, dead: dead, active: m.activeAlias == u.alias,
                                      host: m.isThisMac ? nil : m.name, kit: m.kit))
            }
        }
        return out.sorted { a, b in
            if a.dead != b.dead { return a.dead }
            return (a.ends ?? .distantPast) < (b.ends ?? .distantPast)
        }
    }

    /// Accounts sorted for the panel: in use first by room, then the unused ones by room.
    /// Macs that name an account but whose live login reads another one: (Mac, alias).
    public static func wrongLogins(_ s: FleetStatus) -> [(mac: String, alias: String)] {
        s.accounts.flatMap { u in
            (u.suspectOn ?? []).compactMap { n -> (mac: String, alias: String)? in
                guard let m = s.allMacs.first(where: { $0.name == n }), m.activeAlias == u.alias else { return nil }
                return (m.displayName, u.alias)
            }
        }
    }

    public static func sortedAccounts(_ s: FleetStatus) -> [UsageEntry] {
        let all = s.usage ?? []
        func key(_ u: UsageEntry) -> (Int, Double) {
            (s.macsUsing(u).isEmpty ? 1 : 0, -(room(u) ?? -1))
        }
        return all.sorted { key($0) < key($1) }
    }
}

public enum Fmt {
    static func df(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_GB")
        d.dateFormat = f
        return d
    }

    /// "14:06" today, "tomorrow 09:00", "Thu 14:06" within a week, else "6 Dec".
    public static func when(_ date: Date?, now: Date, calendar: Calendar = .current) -> String {
        guard let date else { return "?" }
        let hm = df("HH:mm").string(from: date)
        if calendar.isDate(date, inSameDayAs: now) { return "today \(hm)" }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: t) { return "tomorrow \(hm)" }
        if abs(date.timeIntervalSince(now)) < 6 * 86400 { return "\(df("EEE").string(from: date)) \(hm)" }
        return df("d MMM").string(from: date)
    }

    /// `when` for a narrow column: "14:06" today, "Thu 14:06" within a week, else "6 Dec".
    public static func short(_ date: Date?, now: Date, calendar: Calendar = .current) -> String {
        guard let date else { return "–" }
        if calendar.isDate(date, inSameDayAs: now) { return df("HH:mm").string(from: date) }
        return abs(date.timeIntervalSince(now)) < 6 * 86400 ? df("EEE HH:mm").string(from: date) : df("d MMM").string(from: date)
    }

    public static func day(_ date: Date) -> String { df("d MMM").string(from: date) }

    /// An estimate's time, as roughly as it is known: "tonight", "tomorrow morning",
    /// "Thu evening". Night runs 21:00 to 05:00 and belongs to the day it started.
    /// (Resets are exact: use `when` for those.)
    public static func roughly(_ date: Date?, now: Date, calendar: Calendar = .current) -> String {
        guard let date else { return "?" }
        if date.timeIntervalSince(now) < 1800 { return "now" }
        let h = calendar.component(.hour, from: date)
        let part = h < 5 ? "night" : h < 12 ? "morning" : h < 17 ? "afternoon" : h < 21 ? "evening" : "night"
        let ref = h < 5 ? date.addingTimeInterval(-6 * 3600) : date
        // After midnight, the night still running is "tonight": count days from the
        // evening it started.
        let now = calendar.component(.hour, from: now) < 5 ? now.addingTimeInterval(-6 * 3600) : now
        if calendar.isDate(ref, inSameDayAs: now) { return part == "night" ? "tonight" : "this \(part)" }
        if let t = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(ref, inSameDayAs: t) { return "tomorrow \(part)" }
        if ref.timeIntervalSince(now) < 6 * 86400 { return "\(df("EEE").string(from: ref)) \(part)" }
        return df("d MMM").string(from: date)
    }

    /// "9.5 h", "40 min", "2 days" of use left.
    public static func useLeft(_ hours: Double) -> String {
        if hours < 1 { return "\(max(0, int((hours * 60 / 10).rounded() * 10))) min" }
        if hours >= 48 { return "\(int(hours / 24)) days" }
        let r = (hours * 2).rounded() / 2
        return r == r.rounded() ? "\(int(r)) h" : String(format: "%.1f h", r)
    }

    /// "40 s", "3 min", "2 h", "4 d".
    public static func age(_ seconds: Double) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(int(s)) s" }
        if s < 3600 { return "\(int(s / 60)) min" }
        if s < 86400 { return "\(int(s / 3600)) h" }
        return "\(int(s / 86400)) d"
    }

    /// "11 days", "20 h".
    public static func left(_ seconds: Double) -> String {
        if seconds >= 2 * 86400 { return "\(int(seconds / 86400)) days" }
        return "\(max(0, int(seconds / 3600))) h"
    }

    /// Dollars, the same on every tab: "$842", "$4.3k", "$1.2M". The unit is picked
    /// after rounding, so $999.70 reads "$1.0k", never "$1000".
    public static func money(_ v: Double?) -> String {
        guard let v, v.isFinite else { return "–" }
        if v < 0 { let s = money(-v); return s == "$0" ? s : "-" + s }
        let whole = String(format: "%.0f", v + 0)   // + 0: -0 reads "$0"
        if (Double(whole) ?? 0) < 1000 { return "$" + whole }
        return "$" + scaled(v, [(1e3, "k"), (1e6, "M"), (1e9, "B")])
    }

    /// `v` (≥ 1000) with one decimal in the smallest unit whose figure stays under 1000
    /// once rounded; the last unit takes everything above.
    static func scaled(_ v: Double, _ units: [(Double, String)]) -> String {
        for (i, (size, unit)) in units.enumerated() {
            let f = String(format: "%.1f", v / size)
            if (Double(f) ?? 0) < 1000 || i == units.count - 1 { return f + unit }
        }
        return ""
    }

    /// "1 Mac", "3 Macs".
    public static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : (many ?? one + "s"))"
    }

    /// A model id as shown everywhere: kept as written ("claude-opus-4-7").
    public static func model(_ raw: String?) -> String {
        guard let raw else { return "?" }
        // A bare family ("opus") reads like the History chart ("Opus"); full ids stay.
        return raw.contains("-") ? raw : raw.prefix(1).uppercased() + raw.dropFirst()
    }

    /// A session's accounts: names joined by "+", or "N accounts" past two.
    public static func accounts(_ names: [String]) -> String {
        names.count > 2 ? "\(names.count) accounts" : names.joined(separator: "+")
    }

    /// A Double as a whole number for display, truncated like Int(_:) but never
    /// trapping: NaN reads 0 and values past Int's range clamp to it.
    static func int(_ v: Double) -> Int {
        if v.isNaN { return 0 }
        if v >= Double(Int.max) { return Int.max }   // 2^63: Int(2^63) itself traps
        if v <= Double(Int.min) { return Int.min }
        return Int(v)
    }

    public static func pct(_ v: Double?) -> String { v.map { "\(int($0.rounded()))%" } ?? "?" }
}
