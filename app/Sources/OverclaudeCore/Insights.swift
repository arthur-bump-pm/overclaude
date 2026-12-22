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
        /// Codex only, set by `weeklyAccounts`: this reading follows an early reset, and
        /// the week it ended had this many seconds to go. (Codex starts a new week at an
        /// early reset, so its date says nothing there, and it drifts while unused.)
        public var earlyBy: Double? = nil
        public var date: Date { Date(timeIntervalSince1970: t) }

        private enum CodingKeys: String, CodingKey { case t, w, fable, r }
        public init(t: Double, w: Double? = nil, fable: Double? = nil, r: Double? = nil, earlyBy: Double? = nil) {
            self.t = t; self.earlyBy = earlyBy
            self.w = w; self.fable = fable; self.r = r
        }
    }

    public struct Drop: Sendable {
        public let at: Date
        public let from: Double
        public let to: Double
        public enum Kind: Sendable { case weekly, coupon, fable }
        /// weekly: the week ended. coupon: a reset coupon emptied it before its date
        /// (Claude keeps the date, Codex starts a new week; a reset Codex gave everyone
        /// looks the same). fable: only the Fable part was taken off the week.
        public let kind: Kind
        /// Seconds the week had left when an early reset came (nil: its date is not known).
        public let left: Double?
        /// Before the week was over: a coupon or a Fable reset.
        public var early: Bool { kind != .weekly }
        /// Points of the week given back: all of it for a coupon (what the next reading
        /// shows was used since), the Fable part for a Fable reset.
        public var back: Double { kind == .fable ? from - to : from }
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
        /// When that window resets (kits from 1.20.3 on send it).
        @Lenient public var r: Double?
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
                let early = minutes == 10080 ? Self.codexEarly(sorted) : [:]
                // The endpoints of a plateau draw the same step as every identical sample.
                let points = sorted.indices.compactMap { i -> Point? in
                    let p = sorted[i]
                    if i > 0 && i + 1 < sorted.count && sorted[i - 1].pct == p.pct && sorted[i + 1].pct == p.pct { return nil }
                    return Point(t: p.t, w: p.pct, earlyBy: early[i])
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

    /// Which readings of a Codex week follow an early reset, with the seconds the week had
    /// left: its date was over an hour away, or (no date sent) the fall came sooner after
    /// the last one than a week takes.
    static func codexEarly(_ s: [CodexQuota]) -> [Int: Double] {
        var out: [Int: Double] = [:], last: Double? = nil
        var date: Double? = nil   // the running week's, from its latest reading that had one
        for i in s.indices.dropFirst() {
            if let r = s[i - 1].r, s[i - 1].pct > 0 { date = r }
            guard s[i - 1].pct - s[i].pct >= 10 else { continue }
            if let ends = date ?? last.map({ $0 + 7 * 86_400 }), ends - s[i].t > (date == nil ? 2 : 1) * 3_600 { out[i] = ends - s[i].t }
            last = s[i].t; date = nil
        }
        return out
    }

    /// The early reset between two readings of one account, nil when there was none: the
    /// week % fell by 10 points or more and its week was not over. All of it gone (about
    /// 0%, or more than its Fable use can account for: a full Fable limit is half a week)
    /// is a reset coupon; less is a Fable reset, which takes off only the Fable part.
    public static func earlyReset(from q: Point, to p: Point) -> Drop? {
        guard let a = q.w, let b = p.w, a - b >= 10 else { return nil }
        if let left = p.earlyBy { return Drop(at: p.date, from: a, to: b, kind: .coupon, left: left) }
        // Same day boundary as `weekRolled`; a date moved back a day or more is not one.
        guard let qr = q.r, let pr = p.r, abs(qr - pr) < 86_400 else { return nil }
        let coupon = b <= 2 || a - b > (q.fable ?? 100) / 2 + 5
        return Drop(at: p.date, from: a, to: b, kind: coupon ? .coupon : .fable, left: max(0, pr - p.t))
    }

    /// Points where an account's week % fell by 10 points or more: a weekly reset
    /// (the reset date moved on), or an early one (a coupon or a Fable reset).
    public static func drops(_ series: [Point]) -> [Drop] {
        var out: [Drop] = []
        var prev: Point?
        for p in series {
            if let q = prev, let a = q.w, let b = p.w, a - b >= 10 {
                out.append(earlyReset(from: q, to: p) ?? Drop(at: p.date, from: a, to: b, kind: .weekly, left: nil))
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
