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
        let shown = all.prefix(limit).map { "\($0.mac ?? "?") · \($0.acct ?? "?") \(money($0.usd ?? 0))" }.joined(separator: ",  ")
        return all.count > limit ? shown + "  +\(all.count - limit) more" : shown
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

    /// What 1% of a week is worth in usage, measured from the week % readings.
    public struct Week: Decodable, Sendable {
        @Lenient public var usdPerPct: Double?
    }

    /// Usage as weeks of one account ("2.4 wk"), when the readings allow it.
    public func weeks(_ usd: Double?) -> String? {
        guard let pp = week?.usdPerPct, pp > 0, let usd else { return nil }
        return String(format: "%.1f wk", usd / pp / 100)
    }

    public static func decode(_ data: Data) throws -> Burn {
        try JSONDecoder().decode(Burn.self, from: data)
    }

    /// One finding in plain words: what it cost (nil when it has no price of its own),
    /// what happened, and what to do about it.
    public struct Finding: Sendable, Identifiable {
        public var id: String
        public let usd: Double?
        public let title: String
        public let advice: String
    }

    /// The waste checks worth showing, costliest first, then the unpriced ones.
    public var findings: [Finding] {
        let total = totalUsd ?? 0
        var out: [Finding] = []
        for w in waste ?? [] {
            let n = Int(w.count ?? 0), ns = Burn.count(Int(w.count ?? 0)), aux = w.aux ?? 0, usd = w.usd ?? 0, name = w.name ?? ""
            switch w.id {
            case "big-context" where n > 0:
                out.append(.init(id: w.id, usd: usd, title: "\(ns) calls carried over 200k of context",
                                 advice: "\(Burn.money(aux)) of it was re-reading the part above 200k. Start a fresh session for a new task, or /compact sooner."))
            case "cache-rewrite" where n > 0:
                out.append(.init(id: w.id, usd: usd, title: "Paused, then paid for the whole context again (\(ns)×)",
                                 advice: "After 5 minutes idle the cache expires. Finish or /compact before stepping away from a long session."))
            case "fable" where n > 0 && total > 0:
                out.append(.init(id: w.id, usd: usd, title: "Fable: \(Int((usd / total * 100).rounded()))% of the spend in \(ns) calls",
                                 advice: "Fable is priced 2.5× Opus 5.5 per token and 5× on cache reads. Keep it for the hard parts."))
            case "no-edit-sessions" where n > 0:
                out.append(.init(id: w.id, usd: usd, title: "\(ns) sessions over $3 changed no files",
                                 advice: "Research that went long, or work that stalled. Give a session one clear deliverable."))
            case "one-hour-cache" where usd >= 1:
                out.append(.init(id: w.id, usd: usd, title: "One-hour cache never used (\(ns) writes)",
                                 advice: "The extra price of the 1-hour cache only pays off after a 5–60 minute pause."))
            case "retries" where n > 0:
                out.append(.init(id: w.id, usd: usd, title: "\(ns) edits redone after a failed run",
                                 advice: "Turns where the first try at a file didn't hold."))
            case "setup" where aux > 0:
                out.append(.init(id: w.id, usd: nil, title: "Every session starts at \(Burn.tokens(aux)) tokens",
                                 advice: "Tools, skills, MCP servers, memory and CLAUDE.md, paid again on every call. Trim what isn't used."))
            case "compaction-cost" where n > 0 && usd >= 1:
                out.append(.init(id: w.id, usd: usd, title: "Compacting cost about \(Burn.money(usd)) (\(ns)×, estimated)",
                                 advice: "Each compaction reads the whole context once and caches the summary again. Fewer, earlier compactions or a fresh session cost less."))
            case "compactions" where aux > 0:
                out.append(.init(id: w.id, usd: nil, title: "\(Burn.count(Int(aux))) sessions compacted 3 or more times",
                                 advice: "A fresh session with a short handoff is cheaper than compacting again and again."))
            case "repeat-reads" where n > 0:
                out.append(.init(id: w.id, usd: nil, title: "\(ns) files read 3+ times in one session",
                                 advice: "\(Burn.count(Int(aux))) extra reads."))
            case "images" where n >= 10:
                out.append(.init(id: w.id + name, usd: nil, title: "\(ns) images read into context (\(Burn.tool(name)))",
                                 advice: "Each screenshot stays in context for every later call."))
            case "big-output" where n >= 10:
                out.append(.init(id: w.id + name, usd: nil, title: "\(Burn.tool(name)): \(ns) outputs over 20k characters",
                                 advice: "Long outputs stay in context. Read a range, or filter the command's output."))
            case "tool-errors":
                out.append(.init(id: w.id + name, usd: nil, title: "\(Burn.tool(name)) failed \(ns) of \(Burn.count(Int(aux))) times",
                                 advice: "Failed calls still cost a turn."))
            default: break
            }
        }
        return out.filter { $0.usd != nil }.sorted { ($0.usd ?? 0) > ($1.usd ?? 0) } + out.filter { $0.usd == nil }
    }

    public static func money(_ v: Double) -> String {
        v >= 100 ? "$" + count(Int(v.rounded())) : String(format: "$%.2f", v)
    }
    /// 114759 → "114,759"
    public static func count(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
    public static func tokens(_ v: Double) -> String {
        v >= 999_950_000 ? String(format: "%.1fB", v / 1_000_000_000)
            : v >= 1_000_000 ? String(format: "%.1fM", v / 1_000_000)
            : v >= 1000 ? "\(Int((v / 1000).rounded()))k" : "\(Int(v))"
    }
    /// mcp__claude-in-chrome → claude-in-chrome
    public static func tool(_ s: String) -> String { s.hasPrefix("mcp__") ? String(s.dropFirst(5)) : s }
}
