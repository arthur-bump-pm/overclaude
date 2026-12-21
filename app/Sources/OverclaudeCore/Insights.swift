import Foundation

/// `swap-guard insights`: history across every Mac (work value from the session logs,
/// time on each account, week % over time, sessions, swaps).
public struct Insights: Decodable, Sendable {
    public struct MacSummary: Decodable, Sendable, Identifiable {
        public var id: String { name }
        public let name: String
        @Lenient public var answered: Bool?
        /// Still reading (a progress snapshot of `insights --stream`): its numbers are
        /// the last ones it gave, until it answers.
        @Lenient public var pending: Bool?
        /// When this Mac's numbers were read (older than the rest when it didn't answer).
        @Lenient public var readAt: Double?
        @Lenient public var usd: Double?
        @Lenient public var activeHours: Int?
        @Lenient public var byAccount: [Share]?
    }
    public struct Share: Decodable, Sendable {
        @Lenient public var acct: String?
        @Lenient public var mac: String?
        @Lenient public var model: String?
        @Lenient public var usd: Double?
        @Lenient public var hours: Int?
    }
    public struct Point: Decodable, Sendable {
        public let t: Double
        @Lenient public var w: Double?
        @Lenient public var fable: Double?
        /// When the week this reading belongs to resets.
        @Lenient public var r: Double?
        public var date: Date { Date(timeIntervalSince1970: t) }
    }

    public struct Drop: Sendable {
        public let at: Date
        public let from: Double
        public let to: Double
        /// True when the reset date stayed the same: not the week rolling over.
        public let early: Bool
        public enum Kind: Sendable { case weekly, coupon, fable }
        /// weekly: the reset date moved on. coupon: same reset date and the week went
        /// back to about 0% (a weekly reset coupon). fable: same reset date but the week
        /// kept some of its use, so only the Fable part was taken off (a Fable reset).
        public var kind: Kind { !early ? .weekly : (to <= 2 ? .coupon : .fable) }
    }
    public struct MacHours: Decodable, Sendable {
        public let mac: String
        @Lenient public var hours: Int?
    }
    public struct Account: Decodable, Sendable, Identifiable {
        public var id: String { alias }
        public let alias: String
        public var chartName: String? = nil
        public var shortWindow: Bool? = nil
        public var chartAccount: String? = nil
        @Lenient public var usd: Double?
        @Lenient public var activeHours: Int?
        @Lenient public var byMac: [Share]?
        @Lenient public var byModel: [Share]?
        @Lenient public var series: [Point]?
        @Lenient public var activeOn: [MacHours]?
    }
    public struct Day: Decodable, Sendable, Identifiable {
        public var id: String { day }
        public let day: String
        @Lenient public var usd: Double?
        @Lenient public var byAccount: [String: Double]?
        @Lenient public var byMac: [String: Double]?
        public var date: Date? {
            // The day was named in local time (jq), so read it back the same way.
            let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.timeZone = .current
            return f.date(from: day)
        }
    }
    public struct Cell: Decodable, Sendable {
        public let k: Int
        @Lenient public var usd: Double?
    }
    public struct HourGrid: Decodable, Sendable {
        public let mac: String
        @Lenient public var cells: [Cell]?
    }
    public struct Session: Decodable, Sendable, Identifiable {
        public var id: String { "\(mac)|\(session)" }
        public let mac: String
        public let session: String
        @Lenient public var folder: String?
        @Lenient public var title: String?
        @Lenient public var usd: Double?
        @Lenient public var fableUsd: Double?
        @Lenient public var accounts: [Share]?
        @Lenient public var first: Double?
        @Lenient public var last: Double?
        @Lenient public var hours: Int?
        @Lenient public var messages: Int?

        public var name: String {
            if let t = title, !t.isEmpty { return t }
            let f = folder ?? ""
            if f.isEmpty || f == "~" { return "Session \(session.prefix(8))" }
            return String(f.split(separator: "/").last ?? Substring(f))
        }
    }
    public struct Folder: Decodable, Sendable, Identifiable {
        public var id: String { "\(mac)|\(folder)" }
        public let mac: String
        public let folder: String
        @Lenient public var usd: Double?
        @Lenient public var sessions: Int?
    }
    public struct Swap: Decodable, Sendable, Identifiable {
        public var id: String { "\(t ?? 0)|\(mac ?? "")|\(from ?? "")|\(to ?? "")" }
        @Lenient public var t: Double?
        @Lenient public var mac: String?
        @Lenient public var from: String?
        @Lenient public var to: String?
        @Lenient public var by: String?
    }

    public struct CodexQuota: Decodable, Sendable {
        public let identity: String?
        public let account: String
        public let minutes: Int
        public let t: Double
        public let pct: Double
    }
    public struct GrokQuota: Decodable, Sendable {
        public let account: String
        public let t: Double
        public let pct: Double
    }
    public struct ClaudeActivity: Decodable, Sendable {
        public let account, mac, session, folder, title: String
        public let h: Double
        public let usd: Double
        /// Tokens in that hour (older kits don't send it).
        public var tokens: Int? = nil
        /// The hour's value split by model family (fable, opus, sonnet, haiku, other);
        /// older kits don't send it.
        public var models: [String: Double]? = nil
    }
    @Lenient public var claudeActivity: [ClaudeActivity]?
    @Lenient public var grokQuota: [GrokQuota]?
    @Lenient public var codexQuota: [CodexQuota]?
    @Lenient public var codexActivity: [CodexActivity]?
    public let days: Int
    /// A progress snapshot (`--stream`): some Mac is still reading; the answer follows.
    @Lenient public var partial: Bool?
    @Lenient public var generatedAt: Double?
    @Lenient public var totalUsd: Double?
    @Lenient public var macs: [MacSummary]?
    @Lenient public var accounts: [Account]?
    @Lenient public var daily: [Day]?
    @Lenient public var hours: [HourGrid]?
    @Lenient public var sessions: [Session]?
    @Lenient public var folders: [Folder]?
    @Lenient public var swaps: [Swap]?

    /// Account series for the shared weekly quota chart. Spend reports use the
    /// original account list because Codex quota percentages have no dollar value.
    public var weeklyAccounts: [Account] {
        var result = (accounts ?? []).filter { !($0.series ?? []).isEmpty }
        let quota = codexQuota ?? []
        for (name, readings) in Dictionary(grouping: quota, by: \.account).sorted(by: { $0.key < $1.key }) {
            let identities = Dictionary(grouping: readings) { $0.identity ?? "" }
            for (identity, readings) in identities.sorted(by: { $0.key < $1.key }) {
              let byWindow = Dictionary(grouping: readings, by: \.minutes)
              // One line per account, like Claude's week: the weekly window when there is one.
              for (minutes, samples) in byWindow.sorted(by: { $0.key > $1.key }) where minutes == 10080 || byWindow[10080] == nil {
                let accountAlias = name == "primary" ? "codex" : "codex-\(name)"
                var alias = accountAlias
                if identities.count > 1 { alias += " (\(identity.isEmpty ? "unidentified" : String(identity.prefix(6))))" }
                if minutes != 10080 { alias += " · \(minutes == 300 ? "5h" : "\(minutes) min")" }
                while result.contains(where: { $0.alias == alias }) { alias += " (Codex)" }
                let sorted = samples.sorted { $0.t < $1.t }
                // The endpoints of a plateau draw the same step as every identical sample.
                let points = sorted.indices.compactMap { i -> Point? in
                    let p = sorted[i]
                    if i > 0 && i + 1 < sorted.count && sorted[i - 1].pct == p.pct && sorted[i + 1].pct == p.pct { return nil }
                    return Point(t: p.t, w: p.pct)
                }
                var row = Account(alias: alias, series: points)
                row.shortWindow = minutes != 10080
                row.chartAccount = accountAlias
                if name == "primary" {
                    row.chartName = CodexDisplayName.primary() + String(alias.dropFirst("codex".count))
                } else {
                    row.chartName = CodexDisplayName.namedAlias(alias)
                }
                result.append(row)
              }
            }
        }
        for (name, samples) in Dictionary(grouping: grokQuota ?? [], by: \.account).sorted(by: { $0.key < $1.key }) {
            let accountAlias = name == "primary" ? "grok" : "grok-\(name)"
            var alias = accountAlias
            while result.contains(where: { $0.alias == alias }) { alias += " (Grok)" }
            let points = samples.sorted { $0.t < $1.t }.map { Point(t: $0.t, w: $0.pct) }
            var row = Account(alias: alias, series: points)
            row.chartName = accountAlias
            row.chartAccount = accountAlias
            result.append(row)
        }
        return result
    }

    /// Points where an account's week % fell by 10 points or more: a weekly reset
    /// (the reset date moved on), or a coupon or Fable reset (same reset date; see Kind).
    public static func drops(_ series: [Point]) -> [Drop] {
        var out: [Drop] = []
        var prev: Point?
        for p in series {
            if let q = prev, let a = q.w, let b = p.w, a - b >= 10 {
                // Same day boundary as `weekRolled`; a date moved back a day or more counts too.
                let early = q.r != nil && p.r != nil && abs((q.r ?? 0) - (p.r ?? 0)) < 86_400
                out.append(Drop(at: p.date, from: a, to: b, early: early))
            }
            if p.w != nil { prev = p }
        }
        return out
    }

    /// Whether the week rolled over between two readings, by their reset dates: the date
    /// moved on by a day or more (nil when either reading has none). The quota stats use
    /// it; `drops` uses the same one-day boundary, but also marks a fall whose date moved
    /// back a day or more (an old reading after a new one) as weekly, as before.
    public static func weekRolled(from q: Point, to p: Point) -> Bool? {
        guard let qr = q.r, let pr = p.r else { return nil }
        return pr - qr >= 86_400
    }

    public static func decode(_ data: Data) throws -> Insights {
        try JSONDecoder().decode(Insights.self, from: data)
    }

    /// Busy value by local weekday (0 = Monday) and hour for one Mac or all; the keys
    /// count hours from Thursday 1 Jan 1970 00:00 local, so day 0 of `k / 24` is Thursday.
    public func hourGrid(mac: String?) -> [[Double]] {
        var g = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        for h in hours ?? [] where mac == nil || h.mac == mac {
            for c in h.cells ?? [] {
                // Floor division, so an hour before 1 Jan 1970 (k < 0) lands on Wednesday 23:00.
                var (d, hour) = c.k.quotientAndRemainder(dividingBy: 24)
                if hour < 0 { d -= 1; hour += 24 }
                let day = (d % 7 + 7 + 3) % 7        // Thursday → 3
                g[day][hour] += c.usd ?? 0
            }
        }
        return g
    }
}
