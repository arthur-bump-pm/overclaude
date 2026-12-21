import Foundation

/// One Claude account's week, reset to reset: how full it got, when it became full,
/// and how many hours of use that took. Built from the quota readings (each carries
/// the reset of its week) and the hours with recorded work (any Mac, any session).
public struct WeekUse: Identifiable, Sendable, Equatable {
    public var id: String { "\(account)|\(Fmt.int(end.timeIntervalSince1970))" }
    /// The account key the activity uses (the quota line's `chartAccount ?? alias`).
    public let account: String
    public let start: Date
    /// When the week resets (resets a second apart across an hour count as one week).
    public let end: Date
    /// The highest week % read in it.
    public var peak = 0.0
    /// The first reading at or above the cap (nil: it never got there).
    public var fullAt: Date? = nil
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
    /// here (another account's name on it, or use outside these logs).
    public var doubtful = false
    /// Partial or doubtful: kept out of the trend.
    public var unsure: Bool { partial || doubtful }

    /// Days it sat full before it reset (to now while the week runs).
    public func daysFull(now: Date) -> Double? {
        fullAt.map { max(0, min(end, now).timeIntervalSince($0)) / 86_400 }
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
                let end = g.end, start = end - 7 * 86_400
                if end < readFrom { continue }   // over before the logs read begin
                var w = WeekUse(account: key, start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
                w.peak = g.pts.compactMap(\.w).max() ?? 0
                w.fullAt = g.pts.first { ($0.w ?? 0) >= cap }.map(\.date)
                let stop = min(end, now.timeIntervalSince1970)
                let inWeek = hrs.filter { $0.h >= start && $0.h < stop }
                let distinct = Set(inWeek.map(\.h))
                w.hours = distinct.count
                if let f = w.fullAt?.timeIntervalSince1970 { w.hoursToFull = distinct.filter { $0 <= f }.count }   // readings are by the hour: that hour counts
                w.days = Set(distinct.map { calendar.startOfDay(for: Date(timeIntervalSince1970: $0)) }).count
                w.sessionHours = inWeek.count
                w.usd = inWeek.reduce(0) { $0 + $1.usd }
                w.inProgress = end > now.timeIntervalSince1970
                let first = g.pts.first
                w.partial = start < readFrom
                    || (first.map { $0.t > start + 12 * 3600 && ($0.w ?? 0) >= 10 } ?? true)
                out.append(w)
            }
        }
        let typical = out.filter { $0.fullAt != nil && !$0.partial && !$0.inProgress }.map(\.usd).sorted()
        if typical.count >= 3 {
            let median = typical[typical.count / 2]
            for i in out.indices where out[i].fullAt != nil && !out[i].partial && out[i].usd < median / 4 { out[i].doubtful = true }
        }
        return out.sorted { $0.end == $1.end ? $0.account < $1.account : $0.end < $1.end }
    }
}
