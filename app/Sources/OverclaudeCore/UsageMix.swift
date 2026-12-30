import Foundation

/// `swap-guard burn`'s `byType`: per model family, Claude's tokens and API value by type
/// (input, cache read, cache write, output), what cache reads saved against the input
/// price, what cache writes cost over it, fast mode's value and premium, and tokens with
/// no price. Nil in a read from an older kit.
extension Burn {
    public struct Split: Decodable, Sendable, Equatable {
        public var input = 0.0, cacheRead = 0.0, cacheWrite = 0.0, output = 0.0
        public var total: Double { input + cacheRead + cacheWrite + output }
        public init(input: Double = 0, cacheRead: Double = 0, cacheWrite: Double = 0, output: Double = 0) {
            self.input = input; self.cacheRead = cacheRead; self.cacheWrite = cacheWrite; self.output = output
        }
        enum K: String, CodingKey { case input, cacheRead, cacheWrite, output }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: K.self)
            func v(_ k: K) -> Double { ((try? c.decodeIfPresent(Double.self, forKey: k)) ?? nil).flatMap { $0.isFinite ? $0 : nil } ?? 0 }
            self.init(input: v(.input), cacheRead: v(.cacheRead), cacheWrite: v(.cacheWrite), output: v(.output))
        }
        public static func + (a: Split, b: Split) -> Split {
            Split(input: a.input + b.input, cacheRead: a.cacheRead + b.cacheRead, cacheWrite: a.cacheWrite + b.cacheWrite, output: a.output + b.output)
        }
        /// Of the input side, the part read from the cache (nil with no input at all).
        public var cacheHit: Double? {
            let inSide = input + cacheRead + cacheWrite
            return inSide > 0 ? cacheRead / inSide : nil
        }
    }

    public struct MixModel: Decodable, Sendable {
        @Lenient public var model: String?
        @Lenient public var calls: Int?
        @Lenient public var tokens: Split?
        @Lenient public var usd: Split?
        @Lenient public var cacheSavedUsd: Double?
        @Lenient public var cacheWriteExtraUsd: Double?
        @Lenient public var fastUsd: Double?
        @Lenient public var fastPremiumUsd: Double?
        @Lenient public var unpricedTokens: Double?

        public var totalUsd: Double { usd?.total ?? 0 }
        public var totalTokens: Double { tokens?.total ?? 0 }
        /// API value per million priced tokens (nil when none of it has a price).
        public var usdPerMillion: Double? {
            let priced = totalTokens - (unpricedTokens ?? 0)
            return priced > 0 && totalUsd > 0 ? totalUsd / priced * 1e6 : nil
        }
    }

    public struct Mix: Decodable, Sendable {
        @Lenient public var macs: [String]?
        @Lenient public var byModel: [MixModel]?

        private var models: [MixModel] { byModel ?? [] }
        public var tokens: Split { models.reduce(Split()) { $0 + ($1.tokens ?? Split()) } }
        public var usd: Split { models.reduce(Split()) { $0 + ($1.usd ?? Split()) } }
        public var cacheHit: Double? { tokens.cacheHit }
        /// What cache reads saved against paying the input price for them.
        public var cacheSavedUsd: Double { models.reduce(0) { $0 + ($1.cacheSavedUsd ?? 0) } }
        /// What cache writes cost over the input price.
        public var cacheWriteExtraUsd: Double { models.reduce(0) { $0 + ($1.cacheWriteExtraUsd ?? 0) } }
        /// Reads saved less what writing them cost extra: the cache's net effect.
        public var cacheNetUsd: Double { cacheSavedUsd - cacheWriteExtraUsd }
        public var fastUsd: Double { models.reduce(0) { $0 + ($1.fastUsd ?? 0) } }
        public var fastPremiumUsd: Double { models.reduce(0) { $0 + ($1.fastPremiumUsd ?? 0) } }
        public var unpricedTokens: Double { models.reduce(0) { $0 + ($1.unpricedTokens ?? 0) } }
        public var usdPerMillion: Double? {
            let priced = tokens.total - unpricedTokens
            return priced > 0 && usd.total > 0 ? usd.total / priced * 1e6 : nil
        }
        /// The Macs in the read that did not send the split (an older kit, or a saved read).
        public func missing(from all: [String]) -> [String] {
            let sent = Set(macs ?? [])
            return all.filter { !sent.contains($0) }
        }
    }
}

/// API value or tokens per day (or per hour, for the last 24 hours), from History's read
/// of the same days: cost stacked by model (Claude's families, Codex's exact models), tokens by provider
/// ("claude", "codex").
public struct UsageTimeline: Sendable {
    public enum Metric: Sendable { case cost, tokens }
    public struct Column: Sendable, Equatable {
        public let date: Date
        public var values: [String: Double]
    }
    public let columns: [Column]
    /// Series with anything in them, bottom of the stack first.
    public let keys: [String]
    public let domain: ClosedRange<Date>
    /// Hours of Claude work that came without a model split (an older kit): counted as "other".
    public let unsplitUsd: Double

    public static let providerOrder = ["claude", "codex"]

    public init(_ ins: Insights, metric: Metric, hourly: Bool, now: Date, calendar: Calendar = .current) {
        let unit: Calendar.Component = hourly ? .hour : .day
        func start(_ d: Date) -> Date { calendar.dateInterval(of: unit, for: d)?.start ?? d }
        func step(_ d: Date, _ n: Int) -> Date { calendar.date(byAdding: unit, value: n, to: d) ?? d }
        let last = start(now)
        let first = hourly ? step(last, -23) : calendar.startOfDay(for: now.addingTimeInterval(-Double(ins.days) * 86400))
        let upper = step(last, 1)
        domain = first...upper
        var byDate: [Date: [String: Double]] = [:]
        var unsplit = 0.0
        // The read's own start (not midnight before it), so totals match Burn's tiles.
        let cut = hourly ? first : max(first, now.addingTimeInterval(-Double(ins.days) * 86400 - 3599))
        func add(_ h: Double, _ key: String, _ v: Double) {
            guard v > 0 else { return }
            let d = Date(timeIntervalSince1970: h)
            guard d >= cut, d < upper else { return }
            byDate[start(d), default: [:]][key, default: 0] += v
        }
        for r in ins.claudeActivity ?? [] {
            switch metric {
            case .cost:
                let models = (r.models ?? [:]).filter { $0.value > 0 }
                if models.isEmpty { add(r.h, "other", r.usd); if Date(timeIntervalSince1970: r.h) >= cut { unsplit += r.usd } }
                for (m, v) in models { add(r.h, m.isEmpty ? "other" : m, v) }
            case .tokens:
                add(r.h, "claude", Double(r.tokens ?? 0))
            }
        }
        for r in ins.codexActivity ?? [] {
            switch metric {
            case .cost: for (m, v) in r.valueByModel { add(r.h, m, v) }
            case .tokens: add(r.h, "codex", Double(r.tokens))
            }
        }
        let dated = byDate.sorted { $0.key < $1.key }
        let values = metric == .cost ? CodexModels.fold(dated.map(\.value)) : dated.map(\.value)
        columns = zip(dated, values).map { Column(date: $0.key, values: $1) }
        let present = Set(columns.flatMap { $0.values.filter { $0.value > 0 }.keys })
        keys = metric == .cost ? CodexModels.order(values)
            : Self.providerOrder.filter(present.contains) + present.subtracting(Self.providerOrder).sorted()
        unsplitUsd = unsplit
    }

    public var total: Double { columns.reduce(0) { $0 + $1.values.values.reduce(0, +) } }
    /// The busiest column and what it held.
    public var peak: Column? { columns.max { $0.values.values.reduce(0, +) < $1.values.values.reduce(0, +) } }
}

/// Every day (or hour) a chart's window covers, so a line chart can draw the empty
/// ones as zero instead of running straight across them.
public enum TimeBuckets {
    public static func starts(in domain: ClosedRange<Date>, unit: Calendar.Component, calendar: Calendar = .current) -> [Date] {
        var out: [Date] = []
        var d = calendar.dateInterval(of: unit, for: domain.lowerBound)?.start ?? domain.lowerBound
        while d < domain.upperBound, out.count < 2000 {
            out.append(d)
            guard let n = calendar.date(byAdding: unit, value: 1, to: d), n > d else { break }
            d = n
        }
        return out
    }
}

extension Insights {
    /// The points a smooth quota line goes through, in pieces (`seg`): a drop of 10
    /// points or more (a reset, the same rule as `drops`) starts a new piece, so no line
    /// falls across the chart; a smaller dip is reading noise (usage never goes down)
    /// and the line holds its high point through it. A flat stretch shorter
    /// than `pause` (a short break, or % that moves in whole points) keeps only its
    /// start, so the climb reads as one smooth rise; a longer one keeps its end too and
    /// stays flat. The last reading is always kept.
    public static func quotaLine(_ series: [Point], pause: Double = 3 * 3600) -> [(t: Double, w: Double, seg: Int)] {
        var out: [(t: Double, w: Double, seg: Int)] = []
        var seg = 0
        var runStart: Double? = nil
        var pending: (t: Double, w: Double)? = nil
        func flush(always: Bool) {
            if let p = pending, let s = runStart, always || p.t - s >= pause { out.append((p.t, p.w, seg)) }
            pending = nil
        }
        for p in series {
            guard var w = p.w else { continue }
            let high = pending?.w ?? out.last?.w
            if let high, w < high, high - w < 10 { w = high }
            if let last = pending ?? out.last.map({ ($0.t, $0.w) }), w == last.w, runStart != nil {
                pending = (p.t, w)
                continue
            }
            if let last = out.last, w < (pending?.w ?? last.w) {
                flush(always: true)
                seg += 1
            } else {
                flush(always: false)
            }
            out.append((p.t, w, seg))
            runStart = p.t
        }
        flush(always: true)
        return out
    }

    /// The same line as a running total that never resets: weeks of quota used since
    /// the first reading (1.0 = one whole week). Each reset, a coupon too, adds the week it
    /// ended on top. After a Fable reset (`drops`) the week still holds the use it kept,
    /// which is counted already.
    public static func quotaTotal(_ line: [(t: Double, w: Double, seg: Int)], drops: [Drop] = []) -> [(t: Double, weeks: Double)] {
        let kept = Set(drops.filter { $0.kind == .fable }.map(\.at.timeIntervalSince1970))
        guard let first = line.first else { return [] }
        var offset = -first.w, seg = first.seg, lastW = first.w
        return line.map { p in
            if p.seg != seg { offset += kept.contains(p.t) ? lastW - p.w : lastW; seg = p.seg }
            lastW = p.w
            return (p.t, (offset + p.w) / 100)
        }
    }

    /// The % the line shows at a moment between its first and last point (within a
    /// piece, read off the straight line between its points; between pieces, the
    /// earlier piece's last %).
    public static func quotaValue(at t: Double, line: [(t: Double, w: Double, seg: Int)]) -> Double? {
        guard let first = line.first, let last = line.last, t >= first.t, t <= last.t,
              let i = line.firstIndex(where: { $0.t >= t }) else { return nil }
        let b = line[i]
        guard i > 0, b.t > t else { return b.w }
        let a = line[i - 1]
        guard a.seg == b.seg else { return a.w }
        return a.w + (b.w - a.w) * (t - a.t) / (b.t - a.t)
    }
}
