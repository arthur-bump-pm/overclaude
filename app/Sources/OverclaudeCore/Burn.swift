import Foundation

/// `swap-guard burn`: where the usage went on every Mac (by project, branch, kind of
/// work, model), the costliest sessions, and the waste checks. Dollars are API prices,
/// the measure of how hard a plan's limits were used.
public struct Burn: Decodable, Sendable {
    public struct Codex: Decodable, Sendable {
        public struct Row: Decodable, Sendable {
            @Lenient public var name: String?
            @Lenient public var sessions: Int?
            @Lenient public var input: Double?
            @Lenient public var output: Double?
        }
        @Lenient public var sessions: Int?
        @Lenient public var input: Double?
        @Lenient public var cached: Double?
        @Lenient public var output: Double?
        @Lenient public var byProject: [Row]?
        @Lenient public var byModel: [Row]?
        @Lenient public var byAccount: [Row]?
    }
    public struct Unified: Decodable, Sendable {
        public struct Row: Decodable, Sendable {
            @Lenient public var name: String?
            @Lenient public var source: String?
            @Lenient public var tokens: Double?
        }
        public struct Session: Decodable, Sendable {
            @Lenient public var source: String?
            @Lenient public var mac: String?
            @Lenient public var session: String?
            @Lenient public var project: String?
            @Lenient public var tokens: Double?
            @Lenient public var accounts: [String]?
        }
        @Lenient public var byProject: [Row]?
        @Lenient public var byModel: [Row]?
        @Lenient public var byAccount: [Row]?
        @Lenient public var sessions: [Session]?
    }
    public struct Mac: Decodable, Sendable, Identifiable {
        public var id: String { name }
        public let name: String
        @Lenient public var answered: Bool?
        /// Still reading (a progress snapshot of `burn --stream`).
        @Lenient public var pending: Bool?
        @Lenient public var readAt: Double?
        @Lenient public var usd: Double?
        @Lenient public var autoCompact: String?
    }
    public struct Row: Decodable, Sendable {
        @Lenient public var name: String?
        @Lenient public var project: String?
        @Lenient public var branch: String?
        @Lenient public var usd: Double?
        @Lenient public var calls: Int?
        @Lenient public var avgCtx: Double?
        @Lenient public var out: Double?
        @Lenient public var `where`: [Where]?
    }
    /// Where a project's or branch's calls ran: the Mac and the account billed.
    public struct Where: Decodable, Sendable {
        @Lenient public var mac: String?
        @Lenient public var acct: String?
        @Lenient public var usd: Double?
    }
    /// "worker1 · work $9.2k, laptop · personal $230"
    public static func whereText(_ w: [Where]?, limit: Int = 3) -> String {
        let all = w ?? []
        let shown = all.prefix(limit).map { "\($0.acct ?? "?") on \($0.mac ?? "?") \(money($0.usd ?? 0))" }.joined(separator: " · ")
        return all.count > limit ? shown + " · +\(all.count - limit) more" : shown
    }
    public struct Session: Decodable, Sendable {
        @Lenient public var mac: String?
        @Lenient public var session: String?
        @Lenient public var project: String?
        @Lenient public var usd: Double?
        @Lenient public var calls: Int?
        @Lenient public var maxCtx: Double?
        @Lenient public var compactions: Int?
        @Lenient public var edits: Int?
        @Lenient public var retries: Int?
        @Lenient public var accounts: [String]?
    }
    public struct Waste: Decodable, Sendable {
        public let id: String
        @Lenient public var name: String?
        @Lenient public var usd: Double?
        @Lenient public var count: Double?
        @Lenient public var aux: Double?
    }
    public struct Item: Decodable, Sendable {
        @Lenient public var mac: String?
        @Lenient public var kind: String?
        @Lenient public var name: String?
    }
    public struct File: Decodable, Sendable {
        @Lenient public var mac: String?
        @Lenient public var path: String?
        @Lenient public var bytes: Double?
    }

    public let days: Int
    /// A progress snapshot (`--stream`): some Mac is still reading; the answer follows.
    @Lenient public var partial: Bool?
    @Lenient public var generatedAt: Double?
    @Lenient public var totalUsd: Double?
    @Lenient public var codex: Codex?
    @Lenient public var unified: Unified?
    @Lenient public var calls: Int?
    @Lenient public var macs: [Mac]?
    @Lenient public var byProject: [Row]?
    @Lenient public var byBranch: [Row]?
    @Lenient public var byKind: [Row]?
    @Lenient public var byModel: [Row]?
    @Lenient public var byAgent: [Row]?
    @Lenient public var byAccount: [Row]?
    @Lenient public var sessions: [Session]?
    @Lenient public var waste: [Waste]?
    @Lenient public var unused: [Item]?
    @Lenient public var files: [File]?
    @Lenient public var week: Week?
    /// Tokens and API value by type, cache and fast-mode figures (see UsageMix.swift).
    @Lenient public var byType: Mix?

    /// What 1% of a week is worth in usage, measured from the week % readings: pooled
    /// over every model, per model, for the separate Fable limit, and week by week.
    public struct Week: Decodable, Sendable {
        @Lenient public var usdPerPct: Double?
        @Lenient public var byModel: [Rate]?
        @Lenient public var fableLimit: Rate?
        @Lenient public var fitR2: Double?
        @Lenient public var pooledR2: Double?
        @Lenient public var windowHours: Double?
        @Lenient public var windows: Int?
        @Lenient public var series: [WeekPoint]?
        @Lenient public var verdict: Verdict?

        /// A model's measured rate (nil while it is not measured).
        public func rate(_ model: String) -> Rate? {
            (byModel ?? []).first { $0.model == model && $0.measured == true && ($0.usdPerPct ?? 0) > 0 }
        }
        /// "A dollar of Fable uses about 2.8× as much of your week as a dollar of Opus",
        /// once both are measured.
        public var takeaway: String? {
            guard let o = rate("opus")?.usdPerPct, let f = rate("fable")?.usdPerPct, f > 0 else { return nil }
            let x = o / f
            if abs(x - 1) < 0.1 { return "A dollar of Fable uses about as much of your week as a dollar of Opus" }
            return x > 1 ? "A dollar of Fable uses about \(String(format: "%.1f", x))× as much of your week as a dollar of Opus"
                : "A dollar of Opus uses about \(String(format: "%.1f", 1 / x))× as much of your week as a dollar of Fable"
        }
        /// The weeks with at least one model measured, oldest first.
        public var measuredWeeks: [WeekPoint] {
            (series ?? []).filter { w in ["opus", "fable", "sonnet", "haiku"].contains { w.rate($0)?.measured == true } }
        }
    }
    /// What 1% (of the week, or of the Fable limit) is in one model's usage.
    public struct Rate: Decodable, Sendable {
        @Lenient public var model: String?
        @Lenient public var measured: Bool?
        @Lenient public var usdPerPct: Double?
        @Lenient public var lo: Double?
        @Lenient public var hi: Double?
        /// Tokens are context + output, as in the Tokens view.
        @Lenient public var tokensPerPct: Double?
        @Lenient public var tokensLo: Double?
        @Lenient public var tokensHi: Double?
        @Lenient public var outPerPct: Double?
        @Lenient public var windows: Int?
        @Lenient public var usd: Double?
        @Lenient public var reason: String?
    }
    public struct Pooled: Decodable, Sendable {
        @Lenient public var usdPerPct: Double?
        @Lenient public var lo: Double?
        @Lenient public var hi: Double?
    }
    /// One week (UTC, from Monday) fitted on its own.
    public struct WeekPoint: Decodable, Sendable, Identifiable {
        public var id: String { weekStart ?? "" }
        @Lenient public var weekStart: String?
        @Lenient public var windows: Int?
        @Lenient public var resets: [String]?
        @Lenient public var pooled: Pooled?
        @Lenient public var opus: Rate?
        @Lenient public var fable: Rate?
        @Lenient public var sonnet: Rate?
        @Lenient public var haiku: Rate?
        @Lenient public var fableLimit: Rate?
        public func rate(_ model: String) -> Rate? {
            switch model { case "opus": return opus; case "fable": return fable; case "sonnet": return sonnet; case "haiku": return haiku; default: return nil }
        }
        public var date: Date? {
            guard let weekStart else { return nil }
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "yyyy-MM-dd"
            return f.date(from: weekStart)
        }
    }
    /// The latest measured week against the weeks before it.
    public struct Verdict: Decodable, Sendable {
        @Lenient public var state: String?
        @Lenient public var text: String?
    }

    /// Usage as weeks of one account ("2.4 wk"), when the readings allow it.
    public func weeks(_ usd: Double?) -> String? {
        guard let pp = week?.usdPerPct, pp > 0, let usd else { return nil }
        return String(format: "%.1f wk", usd / pp / 100)
    }

    /// API value as a part of one account's week: "≈ 4% of a week", "≈ 1.4 weeks of one
    /// account". By the model's own measured rate when the figure is one model's, else
    /// the pooled one; nil when there is no rate.
    public func weekShare(_ usd: Double?, model: String? = nil) -> String? {
        Burn.weekShare(usd, perPct: model.flatMap { week?.rate($0)?.usdPerPct } ?? week?.usdPerPct)
    }
    public static func weekShare(_ usd: Double?, perPct: Double?) -> String? {
        guard let usd, usd > 0, let perPct, perPct > 0 else { return nil }
        let p = usd / perPct
        guard p.isFinite else { return nil }
        if p >= 99.5 { return String(format: "≈ %.1f weeks of one account", p / 100) }
        if p < 0.1 { return "< 0.1% of a week" }
        // One decimal under 10% as shown (9.97 rounds to 10, so it reads "10%", not "10.0%").
        let tenth = String(format: "%.1f", p)
        return (Double(tenth) ?? p) < 10 ? "≈ \(tenth)% of a week" : "≈ \(Fmt.int(p.rounded()))% of a week"
    }

    public static func decode(_ data: Data) throws -> Burn {
        try JSONDecoder().decode(Burn.self, from: data)
    }

    /// One finding in plain words: the habit to change, the API value it touched (nil
    /// when it has no price of its own), the part of that which could have been avoided
    /// (nil when there is no defensible figure), and what happened.
    public struct Finding: Sendable, Identifiable {
        public var id: String
        /// API value of the calls affected (list prices, not money billed).
        public let usd: Double?
        /// The part that could be avoided; nil when it can't be said.
        public var avoidable: Double? = nil
        /// The avoidable figure is an estimate (the log lacks the exact call).
        public var estimate = false
        /// Shown as a share of the API value, never as a saving (Fable).
        public var shareOnly = false
        /// The behaviour to change.
        public let title: String
        /// What happened, with the numbers.
        public let advice: String
    }

    /// The waste checks worth showing: by what could be avoided, then the priced ones
    /// without an avoidable figure, then the unpriced ones.
    public var findings: [Finding] {
        let total = totalUsd ?? 0
        var out: [Finding] = []
        for w in waste ?? [] {
            let n = Fmt.int(w.count ?? 0), ns = Burn.count(n), aux = w.aux ?? 0, usd = w.usd ?? 0, name = w.name ?? ""
            switch w.id {
            case "big-context" where n > 0:
                // aux: what re-reading the part above 200k cost (the kit prices it per call).
                out.append(.init(id: w.id, usd: usd, avoidable: aux, title: "Start a fresh session or /compact before 200k of context",
                                 advice: "\(ns) calls carried over 200k. Re-reading the part above 200k on every call is what could be avoided."))
            case "cache-rewrite" where n > 0:
                out.append(.init(id: w.id, usd: usd, avoidable: usd, title: "Finish or /compact before stepping away from a long session",
                                 advice: "After 5 minutes idle the cache expires, so the whole context was written again (\(ns)×)."))
            case "fable" where n > 0 && total > 0:
                out.append(.init(id: w.id, usd: usd, shareOnly: true, title: "Keep Fable for the hard parts",
                                 advice: "Fable is \(Fmt.int((usd / total * 100).rounded()))% of the API value, in \(ns) calls. Fable 5.2 is priced 2× Opus 5.5 per token (Fable 5.1: 2.5×), and a dollar of it uses more of the week."))
            case "no-edit-sessions" where n > 0:
                out.append(.init(id: w.id, usd: usd, title: "Give each session one clear deliverable",
                                 advice: "\(ns) sessions over $3 changed no files: research that went long, or work that stalled."))
            case "one-hour-cache" where usd >= 1:
                out.append(.init(id: w.id, usd: usd, avoidable: usd, title: "Use the 1-hour cache only before a 5–60 minute pause",
                                 advice: "\(ns) one-hour cache writes never paid off; their extra price over the 5-minute cache is what could be avoided."))
            case "retries" where n > 0:
                out.append(.init(id: w.id, usd: usd, title: "Check an edit holds before moving on",
                                 advice: "\(ns) edits were redone after a failed run."))
            case "setup" where aux > 0:
                out.append(.init(id: w.id, usd: nil, title: "Trim tools, skills and MCP servers you don't use",
                                 advice: "Every session starts at \(Burn.tokens(aux)) tokens of tools, skills, MCP servers, memory and CLAUDE.md, paid again on every call."))
            case "compaction-cost" where n > 0 && usd >= 1:
                out.append(.init(id: w.id, usd: usd, avoidable: usd, estimate: true, title: "Compact earlier and less often, or start fresh",
                                 advice: "\(ns) compactions, each reading the whole context once and caching the summary again (estimated)."))
            case "compactions" where aux > 0:
                out.append(.init(id: w.id, usd: nil, title: "Hand off to a fresh session instead of compacting again",
                                 advice: "\(Burn.count(Fmt.int(aux))) sessions compacted 3 or more times."))
            case "repeat-reads" where n > 0:
                out.append(.init(id: w.id, usd: nil, title: "Read a file once per session",
                                 advice: "\(ns) files were read 3+ times in one session (\(Burn.count(Fmt.int(aux))) extra reads)."))
            case "images" where n >= 10:
                out.append(.init(id: w.id + name, usd: nil, title: "Fewer screenshots in long sessions",
                                 advice: "\(ns) images read into context (\(Burn.tool(name))). Each stays in context for every later call."))
            case "big-output" where n >= 10:
                out.append(.init(id: w.id + name, usd: nil, title: "Read a range, or filter long output",
                                 advice: "\(Burn.tool(name)): \(ns) outputs over 20k characters, kept in context."))
            case "tool-errors":
                out.append(.init(id: w.id + name, usd: nil, title: "Fix or drop \(Burn.tool(name))",
                                 advice: "It failed \(ns) of \(Burn.count(Fmt.int(aux))) times; failed calls still cost a turn."))
            default: break
            }
        }
        let saving = out.filter { $0.avoidable != nil }.sorted { ($0.avoidable ?? 0) > ($1.avoidable ?? 0) }
        let priced = out.filter { $0.avoidable == nil && $0.usd != nil }.sorted { ($0.usd ?? 0) > ($1.usd ?? 0) }
        return saving + priced + out.filter { $0.avoidable == nil && $0.usd == nil }
    }

    public static func money(_ v: Double) -> String {
        // The app's one money format; cents only under $10.
        Fmt.moneyFine(v)
    }
    /// 114759 → "114,759"
    public static func count(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
    /// 950 → "950", 42,000 → "42k", 383,800,000 → "383.8M". The unit is picked after
    /// rounding, so 999,600 reads "1.0M", never "1000k".
    public static func tokens(_ v: Double) -> String {
        guard v.isFinite else { return "?" }
        if v < 0 { let s = tokens(-v); return s == "0" ? s : "-" + s }
        if v < 1000 { return "\(Int(v))" }
        let k = (v / 1000).rounded()
        if k < 1000 { return "\(Int(k))k" }
        return Fmt.scaled(v, [(1e6, "M"), (1e9, "B")])
    }
    /// mcp__claude-in-chrome → claude-in-chrome
    public static func tool(_ s: String) -> String { s.hasPrefix("mcp__") ? String(s.dropFirst(5)) : s }
}
