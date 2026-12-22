import Foundation

/// What the History tab is narrowed to: a stretch of time, some accounts, some Macs, a
/// weekday and/or hours of the day. Empty parts keep everything. One value drives every
/// card, so the numbers on the page always agree.
public struct HistoryFilter: Hashable, Sendable {
    public var from: Date? = nil
    public var to: Date? = nil
    public var accounts: Set<String> = []
    public var macs: Set<String> = []
    /// 0 = Monday.
    public var weekday: Int? = nil
    /// Local hours of the day, e.g. 13..<18.
    public var hours: Range<Int>? = nil

    public init(from: Date? = nil, to: Date? = nil, accounts: Set<String> = [], macs: Set<String> = [],
                weekday: Int? = nil, hours: Range<Int>? = nil) {
        self.from = from; self.to = to; self.accounts = accounts; self.macs = macs
        self.weekday = weekday; self.hours = hours
    }

    public var isEmpty: Bool { self == HistoryFilter() }
    public var hasRange: Bool { from != nil || to != nil }
    /// The same filter over the whole range (for the charts that draw the range itself).
    public var withoutRange: HistoryFilter { var f = self; f.from = nil; f.to = nil; return f }

    public func keepsTime(_ t: Double, calendar: Calendar = .current) -> Bool {
        if let from, t < from.timeIntervalSince1970 { return false }
        if let to, t >= to.timeIntervalSince1970 { return false }
        if weekday != nil || hours != nil {
            let date = Date(timeIntervalSince1970: t)
            if let weekday, (calendar.component(.weekday, from: date) + 5) % 7 != weekday { return false }
            if let hours, !hours.contains(calendar.component(.hour, from: date)) { return false }
        }
        return true
    }

    public func keeps(account: String, mac: String, h: Double, calendar: Calendar = .current) -> Bool {
        if !accounts.isEmpty && !accounts.contains(account) { return false }
        if !macs.isEmpty && !macs.contains(mac) { return false }
        return keepsTime(h, calendar: calendar)
    }

    /// Click = only this one (click it again = all); with `add` (⌘ or ⇧) it joins or leaves.
    public mutating func pick(account: String, add: Bool) {
        accounts = Self.toggled(accounts, account, add: add)
    }
    public mutating func pick(mac: String, add: Bool) {
        macs = Self.toggled(macs, mac, add: add)
    }
    public static func toggled(_ set: Set<String>, _ v: String, add: Bool) -> Set<String> {
        if add { return set.contains(v) ? set.subtracting([v]) : set.union([v]) }
        return set == [v] ? [] : [v]
    }
}

extension Insights {
    /// No history at all.
    public static var empty: Insights { (try? decode(Data(#"{"days":0}"#.utf8)))! }

    /// Work value the filter keeps for one account (Claude and Codex rows).
    public func usd(account: String, filter f: HistoryFilter, calendar: Calendar = .current) -> Double {
        var total = 0.0
        for r in claudeActivity ?? [] where r.account == account && f.keeps(account: r.account, mac: r.mac, h: r.h, calendar: calendar) { total += r.usd }
        for r in codexActivity ?? [] where r.alias == account && f.keeps(account: r.alias, mac: r.mac, h: r.h, calendar: calendar) { total += r.usd ?? 0 }
        return total
    }

    /// Swaps the filter keeps: in its time, on its Macs, from or to one of its accounts.
    public func swaps(matching f: HistoryFilter, calendar: Calendar = .current) -> [Swap] {
        (swaps ?? []).filter { s in
            guard let t = s.t, f.keepsTime(t, calendar: calendar) else { return false }
            if !f.macs.isEmpty && !f.macs.contains(s.mac ?? "") { return false }
            if !f.accounts.isEmpty && !f.accounts.contains(s.from ?? "") && !f.accounts.contains(s.to ?? "") { return false }
            return true
        }
    }
}

/// How one account used its weekly quota over a stretch of time: what it left unused
/// when the week reset, how long it sat full, and how much work each 1% bought.
public struct QuotaStats: Identifiable, Sendable {
    public struct Reset: Sendable {
        public let at: Date
        /// Percent of the week still unused when it reset (100 - the last reading).
        public let left: Double
        /// The reset coupon used in that week: what was left is then the coupon's (nil: none).
        public var coupon: Date? = nil
    }
    /// An early reset in the stretch and what came of it: a coupon used (the whole week
    /// back) or a Fable reset (its Fable part back).
    public struct Early: Sendable {
        public let at: Date
        public let kind: Insights.Drop.Kind
        public let from: Double
        public let to: Double
        /// Seconds the week still had to run (nil: not known).
        public let left: Double?
        /// Seconds it had sat full when the reset came.
        public let fullFor: Double
        /// Points used from then to the week's own reset (to the next coupon, or to now).
        public var usedAfter = 0.0
        /// Work value over the same time (nil: no prices).
        public var usdAfter: Double? = nil
        /// When that ended; nil while it still runs.
        public var ended: Date? = nil

        /// Points given back (`Drop.back`).
        public var back: Double { kind == .fable ? from - to : from }
        /// Of those, the ones used: use past what the week had left anyway.
        public var used: Double { min(back, max(0, usedAfter - (100 - from))) }
        /// What that use was worth; nil when too little was used to say.
        public var usd: Double? {
            guard let u = usdAfter, u > 0, usedAfter >= 5 else { return nil }
            return u * used / usedAfter
        }
        /// When the week it came in resets: what is left of it goes then.
        public var expires: Date? { left.map { at.addingTimeInterval($0) } }

        /// How much of it was used, in points: "26 of 100% used so far", "84 of 96% used".
        public var usedText: String {
            "\(Fmt.int(used.rounded())) of \(Fmt.int(back.rounded()))% used" + (ended == nil ? " so far" : "")
        }
        /// When it came, what of it was used and what that was worth, in one or two sentences.
        public func story(now: Date, calendar: Calendar = .current) -> String {
            func span(_ s: Double) -> String { s < 48 * 3_600 ? Fmt.useLeft(s / 3_600) : String(format: "%.1f days", s / 86_400) }
            // The day only: the readings are by the hour.
            var when = Fmt.day(at)
            if fullFor >= 1_800 { when += ", after sitting full for \(span(fullFor))" }
            else if from < 95 { when += ", with \(Fmt.int((100 - from).rounded()))% of the week still left" }
            if let left, left >= 3_600 { when += ", \(span(left)) before the week's reset" }
            var out = "\(when). \(usedText)"
            if let usd, used >= 1 { out += " (\(Fmt.money(usd)) of work)" }
            let lost = back - used
            if ended == nil, lost >= 1 { out += expires.map { "; the rest goes \(Fmt.when($0, now: now, calendar: calendar))" } ?? "" }
            else if ended != nil, lost >= 1 { out += "; \(Fmt.int(lost.rounded()))% went unused" }
            return out + "."
        }
    }
    /// The chart line's alias (unique per line).
    public let id: String
    /// The account key the activity uses ("work", "codex", "codex-team", "grok").
    public let account: String
    /// The name shown for it (the chart's).
    public let name: String
    public var resets: [Reset] = []
    /// Coupons used and Fable resets, oldest first.
    public var early: [Early] = []
    /// Time spent at or above the cap.
    public var cappedSeconds = 0.0
    /// Local days on which it was full at some point.
    public var cappedDays = 0
    /// Local days the readings cover (from the first reading in the stretch).
    public var daysCovered = 0
    /// Percent points of quota used (rises only; each reset, a coupon too, starts from 0).
    public var usedPct = 0.0
    /// The account's work value over the part of the stretch its readings cover
    /// (nil: no prices, e.g. Grok), so value and quota cover the same hours.
    public var usd: Double? = nil
    /// The latest reading in the stretch.
    public var latest: Double? = nil

    public var lastLeft: Double? { resets.last?.left }
    public var averageLeft: Double? { resets.isEmpty ? nil : resets.map(\.left).reduce(0, +) / Double(resets.count) }
    /// Work value per 1% of the weekly quota; nil when too little was used to say.
    public var perPct: Double? {
        guard let usd, usd > 0, usedPct >= 5 else { return nil }
        return usd / usedPct
    }

    /// Where a stretch of the last `days` days starts: the same clock time `days`
    /// calendar days back, so a stretch across a clock change holds `days` midnights
    /// (`days` × 86,400 s holds days + 1 across a spring-forward, days − 1 across a fall-back).
    public static func start(days: Int, before end: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -days, to: end) ?? end.addingTimeInterval(-Double(days) * 86_400)
    }

    /// One row per weekly line on the quota chart (5-hour windows left out). A Claude
    /// week resets when its reset date moves on (so a week left at 6% still counts);
    /// for Codex and Grok a fall of 10 points or more stands in. A coupon or a Fable reset
    /// comes before that and is no weekly reset: it goes in `early`, with what was used of it.
    /// Time full: from each reading at or above `cap` to the next one, for as long as
    /// the next is full too (up to a day), else at most an hour (gaps in the readings
    /// are the Mac being off, not the account being full).
    /// `usd(account, from, to)`: the account's work value in that span.
    public static func compute(_ accounts: [Insights.Account], from: Date, to: Date, cap: Double = 99,
                               usd: (String, Date, Date) -> Double? = { _, _, _ in nil },
                               calendar: Calendar = .current) -> [QuotaStats] {
        let lo = from.timeIntervalSince1970, hi = to.timeIntervalSince1970
        return accounts.filter { $0.shortWindow != true }.map { a in
            let key = a.chartAccount ?? a.alias
            var s = QuotaStats(id: a.alias, account: key, name: a.chartName ?? a.alias)
            let pts = (a.series ?? []).filter { $0.w != nil }.sorted { $0.t < $1.t }
            // The readings' span inside the stretch: the last one before it starts counts
            // from the start, else from the first reading in it.
            let begin = pts.contains { $0.t <= lo } ? lo : (pts.first { $0.t >= lo && $0.t <= hi }?.t ?? hi)
            if begin < hi {
                s.usd = usd(key, Date(timeIntervalSince1970: begin), to)
                var d = calendar.startOfDay(for: Date(timeIntervalSince1970: begin))
                if d.timeIntervalSince1970 < lo { d = calendar.date(byAdding: .day, value: 1, to: d) ?? d }
                while d.timeIntervalSince1970 < hi { s.daysCovered += 1; d = calendar.date(byAdding: .day, value: 1, to: d) ?? to }
            }
            var cappedDays = Set<Date>()
            var coupon: Date? = nil        // the coupon used in the running week
            var fullSince: Double? = nil   // when the running stretch at the cap began
            // What an early reset gave back is used up to the end of its week, or the next coupon.
            func close(_ t: Double) {
                for j in s.early.indices where s.early[j].ended == nil { s.early[j].ended = Date(timeIntervalSince1970: t) }
            }
            for (i, p) in pts.enumerated() {
                let w = p.w ?? 0
                if p.t >= lo && p.t <= hi { s.latest = w }
                if i > 0 {
                    let q = pts[i - 1], qw = q.w ?? 0
                    let early = Insights.earlyReset(from: q, to: p)
                    let reset: Bool
                    if early != nil { reset = false }
                    else if let moved = Insights.weekRolled(from: q, to: p) { reset = moved }
                    else { reset = qw - w >= 10 }
                    if p.t >= lo && p.t <= hi {
                        // Codex runs on past the date the week had: what the reset gave
                        // back counts up to there, the next week would have come anyway.
                        for j in s.early.indices where s.early[j].ended == nil {
                            if let e = s.early[j].expires?.timeIntervalSince1970, p.t > e { s.early[j].ended = Date(timeIntervalSince1970: e) }
                        }
                        var rose = 0.0
                        if reset {
                            s.resets.append(Reset(at: p.date, left: max(0, 100 - qw), coupon: coupon))
                            close(p.t)
                            s.usedPct += w
                        } else if let e = early {
                            if e.kind == .coupon { close(p.t); rose = w; s.usedPct += w }   // the week starts at 0% again
                            s.early.append(Early(at: e.at, kind: e.kind, from: e.from, to: e.to, left: e.left,
                                                 fullFor: fullSince.map { p.t - $0 } ?? 0))
                        } else if w > qw {
                            rose = w - qw
                            s.usedPct += rose
                        }
                        for j in s.early.indices where s.early[j].ended == nil { s.early[j].usedAfter += rose }
                    }
                    if reset { coupon = nil } else if early?.kind == .coupon { coupon = p.date }
                }
                if w < cap { fullSince = nil } else if fullSince == nil { fullSince = p.t }
                if w >= cap {
                    let next = i + 1 < pts.count ? pts[i + 1] : nil
                    let stays = (next?.w ?? 0) >= cap
                    let end = min(next?.t ?? hi, p.t + (stays ? 86_400 : 3_600), hi)
                    let start = max(p.t, lo)
                    if end > start {
                        s.cappedSeconds += end - start
                        // The day the stretch starts in is partly outside it: not counted,
                        // so "N of the last 7 days" never goes past 7. Hourly steps reach
                        // every day the span touches (none is under 23 h) but the last,
                        // which may start less than an hour before the end.
                        for t in Array(stride(from: start, to: end, by: 3_600)) + [end - 1] where t >= start {
                            let day = calendar.startOfDay(for: Date(timeIntervalSince1970: t))
                            if day.timeIntervalSince1970 >= lo { cappedDays.insert(day) }
                        }
                    }
                }
            }
            s.cappedDays = cappedDays.count
            for j in s.early.indices {
                let e = s.early[j]
                if e.ended == nil, let x = e.expires, x < to { s.early[j].ended = x }
                s.early[j].usdAfter = usd(key, e.at, s.early[j].ended ?? to)
            }
            return s
        }
    }
}

/// A plain-language finding on the History tab, with what it points at.
public struct HistoryFinding: Identifiable, Sendable, Equatable {
    public enum Focus: Equatable, Sendable {
        case account(String)
        case hours(Range<Int>)
    }
    public let id: String
    public let title: String
    public let detail: String
    public let focus: Focus?

    /// Up to 5 findings about how the accounts are used, most pressing first: an account
    /// that keeps running out, what the reset coupons used gave back, an account that
    /// leaves much of its week unused, where each 1% buys the most work, and the hours
    /// most work falls in.
    public static func compute(quota: [QuotaStats], activity: ActivitySummary, days: Int,
                               now: Date = Date(), calendar: Calendar = .current) -> [HistoryFinding] {
        var out: [HistoryFinding] = []
        // Somewhere to move work to: the emptiest account of the same kind (Claude work
        // can't move to a Codex account).
        func kind(_ s: QuotaStats) -> String { s.account.hasPrefix("codex") ? "codex" : s.account.hasPrefix("grok") ? "grok" : "claude" }
        func roomiest(like f: QuotaStats) -> QuotaStats? {
            quota.filter { $0.latest != nil && $0.id != f.id && kind($0) == kind(f) }.min { ($0.latest ?? 100) < ($1.latest ?? 100) }
        }

        // Ran out.
        let full = quota.filter { $0.cappedDays >= 2 || $0.cappedSeconds >= 6 * 3_600 }
            .sorted { $0.cappedSeconds > $1.cappedSeconds }
        if let f = full.first {
            let h = Fmt.int((f.cappedSeconds / 3_600).rounded())
            var detail = "It sat full for \(h) h in all."
            if let r = roomiest(like: f), let l = r.latest, l < 80 {
                detail += " \(r.name) is at \(Fmt.int(l.rounded()))% now: move work there sooner."
            }
            if full.count > 1 { detail += " \(full.dropFirst().map(\.name).joined(separator: ", ")) ran out too." }
            let of = f.daysCovered > 0 ? min(days, f.daysCovered) : days
            // A stretch of `days` × 24 h can hold days + 1 midnights (a spring-forward):
            // never "used up on 15 of the last 14 days".
            out.append(.init(id: "full", title: of >= 2 ? "\(f.name) was used up on \(min(f.cappedDays, of)) of the last \(of) days" : "\(f.name) was used up in the last day",
                             detail: detail, focus: .account(f.account)))
        }

        // Reset coupons used: what each gave back, and how much of that was used. Codex can
        // also reset everyone's week early, which reads the same, so it is told apart.
        let early = quota.flatMap { q in q.early.filter { $0.kind == .coupon }.map { (q: q, e: $0) } }.sorted { $0.e.at > $1.e.at }
        let coupons = early.filter { kind($0.q) != "codex" }, codex = early.filter { kind($0.q) == "codex" }
        func weeks(_ l: [(q: QuotaStats, e: QuotaStats.Early)]) -> String { String(format: "%.1f", l.reduce(0) { $0 + $1.e.back } / 100) }
        func list(_ l: [(q: QuotaStats, e: QuotaStats.Early)]) -> String {
            l.prefix(3).map { "\($0.q.name) \(Fmt.day($0.e.at)): \($0.e.usedText)" }.joined(separator: " · ") + (l.count > 3 ? " · and \(l.count - 3) more." : ".")
        }
        if let first = coupons.first ?? codex.first {
            var title: String, detail: String
            if coupons.count == 1 {
                title = "A reset coupon gave \(first.q.name) \(Fmt.int(first.e.back.rounded()))% of a week back"
                detail = "Used \(first.e.story(now: now, calendar: calendar))"
            } else if coupons.count > 1 {
                title = "\(coupons.count) reset coupons gave back \(weeks(coupons)) weeks of quota"
                detail = list(coupons) + " What is not used by the reset is lost."
            } else {
                title = "Codex reset early \(codex.count == 1 ? "once" : "\(codex.count) times"), \(weeks(codex)) weeks of quota back"
                detail = list(codex) + " A coupon, or a reset given to everyone: the readings can't tell."
            }
            if !coupons.isEmpty, !codex.isEmpty {
                detail += " Codex also reset early \(codex.count == 1 ? "once" : "\(codex.count) times") (\(weeks(codex)) weeks back): coupons, or resets given to everyone."
            }
            out.append(.init(id: "coupon", title: title, detail: detail, focus: .account(first.q.account)))
        }

        // Left on the table.
        if let u = quota.filter({ ($0.lastLeft ?? 0) >= 25 }).max(by: { ($0.lastLeft ?? 0) < ($1.lastLeft ?? 0) }), let left = u.lastLeft {
            var detail = "Its week reset with that much still unused."
            if let c = u.resets.last?.coupon {
                detail = "A reset coupon had emptied that week on \(Fmt.day(c)): what was left of it went at the reset."
            }
            if u.resets.count > 1, let avg = u.averageLeft {
                detail = (u.resets.last?.coupon == nil ? "" : detail + " ") + "Across \(u.resets.count) resets it left \(Fmt.int(avg.rounded()))% on average."
            }
            detail += " Use it first when its reset is close."
            out.append(.init(id: "unused", title: "\(u.name) left \(Fmt.int(left.rounded()))% unused at its last reset",
                             detail: detail, focus: .account(u.account)))
        }

        // Value per 1%.
        let priced = quota.filter { $0.perPct != nil }.sorted { ($0.perPct ?? 0) > ($1.perPct ?? 0) }
        if priced.count >= 2, let best = priced.first, let worst = priced.last,
           let b = best.perPct, let w = worst.perPct, b >= w * 2 {
            out.append(.init(id: "value", title: "\(best.name) has the highest recorded API value per 1% of its week",
                             detail: "About \(Fmt.moneyFine(b)) of recorded API value per 1%, against \(Fmt.moneyFine(w)) on \(worst.name). A low figure means that week fills from use these Macs don't record (claude.ai, the phone app) or a smaller plan.",
                             focus: .account(best.account)))
        }

        // When the work happens.
        let perHour = (0..<24).map { h in activity.grid.reduce(0) { $0 + $1[h] } }
        let total = perHour.reduce(0, +)
        if total >= 10 {
            let span = 5
            let best = (0...(24 - span)).max { a, b in
                perHour[a..<(a + span)].reduce(0, +) < perHour[b..<(b + span)].reduce(0, +)
            } ?? 0
            let share = perHour[best..<(best + span)].reduce(0, +) / total
            if share >= 0.35 {
                let names = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
                let byDay = activity.grid.map { $0.reduce(0, +) }
                let top = byDay.enumerated().sorted { $0.element > $1.element }.prefix(2).filter { $0.element > 0 }.map { names[$0.offset] }
                out.append(.init(id: "hours", title: "Most work happens \(best)–\(best + span)h",
                                 detail: "\(Fmt.int((share * 100).rounded()))% of session-hours fall in these hours" + (top.isEmpty ? "." : "; busiest on \(top.joined(separator: " and ")).") ,
                                 focus: .hours(best..<(best + span))))
            }
        }
        return Array(out.prefix(5))
    }
}

extension Fmt {
    /// Small amounts with cents ("$0.32", "$4.10"), larger ones as `money` ("$119").
    public static func moneyFine(_ v: Double?) -> String {
        guard let v, v.isFinite else { return money(v) }
        if v < 0 { let s = moneyFine(-v); return s == "$0.00" ? s : "-" + s }
        // Cents only while the rounded figure is under $10 ($9.996 reads "$10").
        let cents = String(format: "%.2f", v + 0)   // + 0: -0 reads "$0.00"
        return (Double(cents) ?? v) < 10 ? "$" + cents : money(v)
    }
}
