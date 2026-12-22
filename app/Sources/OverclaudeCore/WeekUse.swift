import Foundation

/// One Claude account's week, reset to reset: how full it got, when it became full,
/// and how many hours of use that took. Built from the quota readings (each carries
/// the reset of its week) and the hours with recorded work (any Mac, any session).
/// A reset coupon empties the week before its date, so a week with one is two rounds,
/// up to the coupon and from it on, each filled from 0% and each a line of its own.
public struct WeekUse: Identifiable, Sendable, Equatable {
    public var id: String { "\(account)|\(Fmt.int(end.timeIntervalSince1970))" }
    /// The account key the activity uses (the quota line's `chartAccount ?? alias`).
    public let account: String
    public let start: Date
    /// When it ended: the week's reset, or the coupon that emptied it before that.
    public let end: Date
    /// When the week resets (resets a second apart across an hour count as one week).
    public let resetsAt: Date
    /// It began at a reset coupon, not at the week's own reset.
    public var afterCoupon = false
    /// It ended at a reset coupon.
    public var endedByCoupon: Bool { end < resetsAt }
    /// Points a Fable reset gave back before it became full: it took that much more use
    /// to fill than a whole week, so it stays out of the trend.
    public var fableBack = 0.0
    /// The highest week % read in it.
    public var peak = 0.0
    /// The first reading at or above the cap (nil: it never got there).
    public var fullAt: Date? = nil
    /// Every stretch it sat full: to its end, or to a Fable reset that made room again.
    public var fullSpans: [ClosedRange<Date>] = []
    /// Clock hours with work on this account (several sessions in one hour count once).
    public var hours = 0
    /// Of those, the hours before it became full: the hours of use it took.
    public var hoursToFull: Int? = nil
    /// Local days with any work.
    public var days = 0
    /// One session with work in one hour = one session-hour.
    public var sessionHours = 0
    public var usd = 0.0
    /// The week has not reset yet.
    public var inProgress = false
    /// The logs read cover only part of the week, or the readings start late with the
    /// week already well used: the hours undercount what went into it.
    public var partial = false
    /// Full, yet the work recorded is under a quarter of a typical full week's value
    /// (the median of the clean full weeks, three or more): most of its use is missing
    /// here (another account's name on it, or use outside these logs). A round a coupon
    /// ended is held to the share of a week it used.
    public var doubtful = false
    /// Partial or doubtful: kept out of the trend.
    public var unsure: Bool { partial || doubtful }

    /// Days it sat full before it reset (to now while the week runs).
    public func daysFull(now: Date) -> Double? {
        guard fullAt != nil else { return nil }
        return fullSpans.reduce(0) { $0 + max(0, min($1.upperBound, now).timeIntervalSince($1.lowerBound)) } / 86_400
    }

    init(account: String, start: Date, end: Date, resetsAt: Date) {
        self.account = account; self.start = start; self.end = end; self.resetsAt = resetsAt
    }

    /// Every Claude account's weeks that touch the read's range, oldest first.
    /// `cap`: the % that counts as full. `keep`: the account keys to include.
    public static func compute(_ ins: Insights, cap: Double, now: Date = Date(),
                               keep: (String) -> Bool = { _ in true }, calendar: Calendar = .current) -> [WeekUse] {
        let readFrom = now.timeIntervalSince1970 - Double(ins.days) * 86_400
        var work: [String: [(h: Double, usd: Double)]] = [:]
        for r in ins.claudeActivity ?? [] { work[r.account, default: []].append((r.h, r.usd)) }
        var out: [WeekUse] = []
        for a in ins.accounts ?? [] where a.shortWindow != true {
            let key = a.chartAccount ?? a.alias
            guard keep(key) else { continue }
            let pts = (a.series ?? []).filter { $0.w != nil && $0.r != nil }.sorted { $0.t < $1.t }
            // Group the readings by their week's reset.
            var groups: [(end: Double, pts: [Insights.Point])] = []
            for p in pts {
                let r = p.r ?? 0
                if let i = groups.firstIndex(where: { abs($0.end - r) < 36 * 3600 }) {
                    groups[i].end = max(groups[i].end, r); groups[i].pts.append(p)
                } else { groups.append((r, [p])) }
            }
            let hrs = work[key] ?? []
            for g in groups.sorted(by: { $0.end < $1.end }) {
                if g.end < readFrom { continue }   // over before the logs read begin
                // The week in rounds: a coupon ends one and begins the next.
                var rounds: [[Insights.Point]] = [[]]
                for p in g.pts {
                    if let q = rounds[rounds.count - 1].last, Insights.earlyReset(from: q, to: p)?.kind == .coupon { rounds.append([]) }
                    rounds[rounds.count - 1].append(p)
                }
                for (i, pts) in rounds.enumerated() {
                    let start = i == 0 ? g.end - 7 * 86_400 : (pts.first?.t ?? g.end)
                    let end = i + 1 < rounds.count ? (rounds[i + 1].first?.t ?? g.end) : g.end
                    if end < readFrom { continue }
                    var w = WeekUse(account: key, start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end),
                                    resetsAt: Date(timeIntervalSince1970: g.end))
                    w.afterCoupon = i > 0
                    w.fill(pts, cap: cap)
                    let stop = min(end, now.timeIntervalSince1970)
                    let inWeek = hrs.filter { $0.h >= start && $0.h < stop }
                    let distinct = Set(inWeek.map(\.h))
                    w.hours = distinct.count
                    if let f = w.fullAt?.timeIntervalSince1970 { w.hoursToFull = distinct.filter { $0 <= f }.count }   // readings are by the hour: that hour counts
                    w.days = Set(distinct.map { calendar.startOfDay(for: Date(timeIntervalSince1970: $0)) }).count
                    w.sessionHours = inWeek.count
                    w.usd = inWeek.reduce(0) { $0 + $1.usd }
                    w.inProgress = end > now.timeIntervalSince1970
                    w.partial = start < readFrom
                        || (pts.first.map { $0.t > start + 12 * 3600 && ($0.w ?? 0) >= 10 } ?? true)
                    out.append(w)
                }
            }
        }
        let typical = out.filter { $0.fullAt != nil && !$0.partial && !$0.inProgress }.map(\.usd).sorted()
        if typical.count >= 3 {
            let median = typical[typical.count / 2]
            for i in out.indices where !out[i].partial {
                let share = out[i].fullAt != nil ? 1 : (out[i].endedByCoupon && out[i].peak >= 50 ? out[i].peak / 100 : 0)
                if out[i].usd < median / 4 * share { out[i].doubtful = true }
            }
        }
        return out.sorted { $0.end == $1.end ? $0.account < $1.account : $0.end < $1.end }
    }

    /// Its peak, when it was full and what Fable resets gave back, from its readings.
    private mutating func fill(_ pts: [Insights.Point], cap: Double) {
        var since: Date? = nil
        for (i, p) in pts.enumerated() {
            let v = p.w ?? 0
            peak = max(peak, v)
            if i > 0, let r = Insights.earlyReset(from: pts[i - 1], to: p) {
                if fullAt == nil { fableBack += r.back }
                if let s = since, v < cap { fullSpans.append(s...p.date); since = nil }
            }
            if v >= cap, since == nil {
                since = p.date
                if fullAt == nil { fullAt = p.date }
            }
        }
        if let s = since { fullSpans.append(s...max(s, end)) }
    }
}
