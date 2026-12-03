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

    /// % left on an account's week (100 − used), or Codex's binding window.
    public static func room(_ u: UsageEntry) -> Double? {
        if let r = u.room { return r }
        if u.usesWindows, let p = u.codexWindow?.pct { return max(0, 100 - p) }
        if let p = u.sevenDay?.pct { return max(0, 100 - p) }
        return nil
    }

    /// The earliest login end for an account across the Macs that hold it.
    public static func loginEnds(_ email: String?, in s: FleetStatus) -> (date: Date, mac: String)? {
        guard let email else { return nil }
        var best: (Date, String)?
        for m in s.allMacs {
            for a in m.accounts ?? [] where (a.email ?? "").lowercased() == email.lowercased() {
                if let d = a.loginExpiresAt?.date, best == nil || d < best!.0 { best = (d, m.displayName) }
            }
        }
        return best.map { (date: $0.0, mac: $0.1) }
    }

    /// Dead on some Mac: relogin_required there, or its login has ended.
    public static func deadOn(_ email: String?, in s: FleetStatus, now: Date) -> [String] {
        guard let email else { return [] }
        return s.allMacs.compactMap { m in
            let hit = (m.accounts ?? []).contains { a in
                (a.email ?? "").lowercased() == email.lowercased()
                    && (a.status == "relogin_required" || (a.loginExpiresAt.map { $0.date <= now } ?? false))
            }
            return hit ? m.displayName : nil
        }
    }

    public static func mood(_ u: UsageEntry, in s: FleetStatus, now: Date) -> Mood {
        if u.usesWindows {
            if let r = room(u), r <= 1 { return .sleepy }
            return u.limitReached == true ? .sleepy : .happy
        }
        if let r = room(u), r <= 1 { return .sleepy }
        if !deadOn(u.email, in: s, now: now).isEmpty { return .worried }
        let onMacs = !s.macs(on: u.alias).isEmpty
        if onMacs && u.sevenDay?.willLastToReset == false { return .worried }
        if let end = loginEnds(u.email, in: s), end.date.timeIntervalSince(now) < loginSoon { return .worried }
        return .happy
    }

    /// One move at most: the online Mac whose account runs out before its reset
    /// soonest, to that Mac's own best target (accounts logged in there with room
    /// that last to their reset). A Mac on a capped account counts too.
    public static func suggestion(_ s: FleetStatus, now: Date) -> Suggestion? {
        var picks: [(Date, Suggestion)] = []
        for m in s.allMacs where m.online == true {
            guard let from = m.activeAlias, let to = m.bestTarget, to != from,
                  let u = s.usage(alias: from), !u.usesWindows,
                  let target = s.usage(alias: to), !target.usesWindows else { continue }
            let capped = (room(u) ?? 100) <= 1
            let wontLast = u.sevenDay?.willLastToReset == false
            guard capped || wontLast else { continue }
            let out = u.sevenDay?.projectedExhaustionAt?.date ?? now
            let toRoom = s.usage(alias: to).flatMap(room).map { "used only \(Int((100 - $0).rounded()))%" } ?? "room"
            let why: String
            if capped {
                why = "\(from) is out until \(Fmt.when(u.sevenDay?.resetsAt?.date, now: now)). \(to) has \(toRoom)."
            } else {
                why = "\(from) runs out \(Fmt.when(out, now: now)), before its \(Fmt.when(u.sevenDay?.resetsAt?.date, now: now)) reset. \(to) has \(toRoom)."
            }
            picks.append((out, Suggestion(mac: m.displayName, moveTarget: m.moveTarget, from: from, to: to, why: why)))
        }
        return picks.min { $0.0 < $1.0 }?.1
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
            (s.macs(on: u.alias).isEmpty ? 1 : 0, -(room(u) ?? -1))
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

    public static func day(_ date: Date) -> String { df("d MMM").string(from: date) }

    /// "40 s", "3 min", "2 h", "4 d".
    public static func age(_ seconds: Double) -> String {
        let s = max(0, seconds)
        if s < 60 { return "\(Int(s)) s" }
        if s < 3600 { return "\(Int(s / 60)) min" }
        if s < 86400 { return "\(Int(s / 3600)) h" }
        return "\(Int(s / 86400)) d"
    }

    /// "11 days", "20 h".
    public static func left(_ seconds: Double) -> String {
        if seconds >= 2 * 86400 { return "\(Int(seconds / 86400)) days" }
        return "\(max(0, Int(seconds / 3600))) h"
    }

    /// Dollars, the same on every tab: "$842", "$4.3k".
    public static func money(_ v: Double?) -> String {
        guard let v else { return "–" }
        return v >= 1000 ? String(format: "$%.1fk", v / 1000) : String(format: "$%.0f", v)
    }

    /// "1 Mac", "3 Macs".
    public static func count(_ n: Int, _ one: String, _ many: String? = nil) -> String {
        "\(n) \(n == 1 ? one : (many ?? one + "s"))"
    }

    /// A model id as shown everywhere: kept as written ("claude-opus-4-7").
    public static func model(_ raw: String?) -> String { raw ?? "?" }

    /// A session's accounts: names joined by "+", or "N accounts" past two.
    public static func accounts(_ names: [String]) -> String {
        names.count > 2 ? "\(names.count) accounts" : names.joined(separator: "+")
    }

    public static func pct(_ v: Double?) -> String { v.map { "\(Int($0.rounded()))%" } ?? "?" }
}
