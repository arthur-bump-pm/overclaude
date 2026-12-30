import Foundation

extension Insights {
    public struct CodexActivity: Decodable, Sendable {
        public let account, mac, session, folder: String
        public let h: Double
        public let tokens: Int
        /// What the hour would cost at API list prices; nil when the model has no price.
        public var usd: Double? = nil
        /// The hour by exact model ("gpt-6.3-astra"); nil from a kit before 1.21.
        public var models: [String: CodexUse]? = nil
        /// The hour's value by model. Without a split it is all "codex".
        public var valueByModel: [String: Double] {
            guard let models else { return usd.map { ["codex": $0] } ?? [:] }
            return models.compactMapValues(\.usd)
        }
        public var alias: String { account == "primary" ? "codex" : "codex-\(account)" }
        public var displayName: String {
            CodexDisplayName.forProfile(account)
        }
    }
}

/// What one Codex model used. `input` includes `cached`; `usd` is nil without a list price.
public struct CodexUse: Decodable, Equatable, Sendable {
    public var tokens = 0
    public var input = 0
    public var cached = 0
    public var output = 0
    public var usd: Double? = nil

    public init(tokens: Int = 0, input: Int = 0, cached: Int = 0, output: Int = 0, usd: Double? = nil) {
        self.tokens = tokens; self.input = input; self.cached = cached; self.output = output; self.usd = usd
    }
    enum Keys: String, CodingKey { case tokens, input, cached, output, usd }
    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        tokens = try c.decodeIfPresent(Int.self, forKey: .tokens) ?? 0
        input = try c.decodeIfPresent(Int.self, forKey: .input) ?? 0
        cached = try c.decodeIfPresent(Int.self, forKey: .cached) ?? 0
        output = try c.decodeIfPresent(Int.self, forKey: .output) ?? 0
        usd = try c.decodeIfPresent(Double.self, forKey: .usd)
    }
}

/// Codex by exact model over a stretch: every model, the most tokens first.
public struct CodexModels: Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: String { model }
        public let model: String
        public var use = CodexUse()
        public var sessions = Set<String>()
    }
    public private(set) var rows: [Row] = []
    /// Tokens from a Mac whose kit doesn't say which model they were.
    public private(set) var unsplit = 0
    public private(set) var unsplitUsd = 0.0

    public init(_ insights: Insights, filter: HistoryFilter = HistoryFilter(), calendar: Calendar = .current) {
        var by: [String: Row] = [:]
        for r in insights.codexActivity ?? [] where filter.keeps(account: r.alias, mac: r.mac, h: r.h, calendar: calendar) {
            guard let models = r.models else { unsplit += r.tokens; unsplitUsd += r.usd ?? 0; continue }
            for (m, u) in models {
                var row = by[m] ?? Row(model: m)
                row.use.tokens += u.tokens; row.use.input += u.input; row.use.cached += u.cached; row.use.output += u.output
                if let v = u.usd { row.use.usd = (row.use.usd ?? 0) + v }
                row.sessions.insert(r.session)
                by[m] = row
            }
        }
        rows = by.values.sorted { $0.use.tokens == $1.use.tokens ? $0.model < $1.model : $0.use.tokens > $1.use.tokens }
    }

    public var tokens: Int { rows.reduce(unsplit) { $0 + $1.use.tokens } }
    public var usd: Double { rows.reduce(unsplitUsd) { $0 + ($1.use.usd ?? 0) } }
    public var unpriced: [Row] { rows.filter { $0.use.usd == nil } }

    static let claude: Set<String> = ["fable", "opus", "sonnet", "haiku", "other"]

    /// For a chart: Codex models under 1% of Codex's value there go together as "codex"
    /// ("Other Codex"), so the legend holds the ones that can be seen. The table has all.
    public static func fold(_ columns: [[String: Double]]) -> [[String: Double]] {
        var sums: [String: Double] = [:]
        for c in columns { for (k, v) in c where !claude.contains(k) { sums[k, default: 0] += v } }
        let floor = sums.values.reduce(0, +) * 0.01
        let small = Set(sums.filter { $0.key != "codex" && $0.value < floor }.keys)
        guard !small.isEmpty else { return columns }
        return columns.map { c in
            c.reduce(into: [:]) { $0[small.contains($1.key) ? "codex" : $1.key, default: 0] += $1.value }
        }
    }

    /// The order a chart stacks models in: Claude's, then Codex's by value, then the rest.
    public static func order(_ columns: [[String: Double]]) -> [String] {
        var sums: [String: Double] = [:]
        for c in columns { for (k, v) in c where v > 0 { sums[k, default: 0] += v } }
        let codex = sums.keys.filter { !claude.contains($0) && $0 != "codex" }.sorted { sums[$0] == sums[$1] ? $0 < $1 : sums[$0]! > sums[$1]! }
        return (["fable", "opus", "sonnet", "haiku"] + codex + ["codex", "other"]).filter { sums[$0] != nil }
    }

    /// "gpt-6.3-astra" → "GPT-6.3 Astra", "opus" → "Opus". `among`: the names shown with it.
    public static func name(_ raw: String, among: [String] = []) -> String {
        if raw == "codex" { return among.contains { !claude.contains($0) && $0 != "codex" } ? "Other Codex" : "Codex" }
        if raw == "codex-auto-review" { return "Codex auto-review" }
        let parts = raw.split(separator: "-").map(String.init)
        guard parts.count > 1, parts[0].lowercased() == "gpt" else { return raw.prefix(1).uppercased() + raw.dropFirst() }
        return (["GPT-" + parts[1]] + parts.dropFirst(2).map { $0.prefix(1).uppercased() + $0.dropFirst() }).joined(separator: " ")
    }
}

/// Token totals and distinct active hours from the Codex session-hour records.
public struct CodexActivitySummary {
    public struct Day: Identifiable {
        public var id: Date { date }
        public let date: Date
        public var byAccount: [String: Int] = [:]
        public var byMac: [String: Int] = [:]
    }
    public struct Session: Identifiable {
        public let id: String
        public var folder: String
        public var tokens = 0
        public var byAccount: [String: Int] = [:]
        public var macs = Set<String>()
        public var hours = Set<Double>()
    }
    public private(set) var tokens = 0
    public private(set) var accountTokens: [String: Int] = [:]
    public private(set) var names: [String: String] = [:]
    public private(set) var macTokens: [String: Int] = [:]
    public private(set) var hours: [String: [String: Set<Double>]] = [:]
    public private(set) var days: [Day] = []
    public private(set) var sessions: [Session] = []
    private var heat: [String: [Int: Int]] = [:]

    public init(_ records: [Insights.CodexActivity], calendar: Calendar = .current) {
        var daily: [Date: Day] = [:]
        var grouped: [String: Session] = [:]
        for r in records where r.tokens > 0 {
            let date = Date(timeIntervalSince1970: r.h)
            let day = calendar.startOfDay(for: date)
            let weekday = (calendar.component(.weekday, from: date) + 5) % 7
            let hour = calendar.component(.hour, from: date)
            let alias = r.alias
            names[alias] = r.displayName
            tokens += r.tokens
            accountTokens[alias, default: 0] += r.tokens
            macTokens[r.mac, default: 0] += r.tokens
            hours[r.mac, default: [:]][alias, default: []].insert(r.h)
            heat[r.mac, default: [:]][weekday * 24 + hour, default: 0] += r.tokens
            daily[day, default: Day(date: day)].byAccount[alias, default: 0] += r.tokens
            daily[day, default: Day(date: day)].byMac[r.mac, default: 0] += r.tokens
            grouped[r.session, default: Session(id: r.session, folder: r.folder)].tokens += r.tokens
            grouped[r.session]?.byAccount[alias, default: 0] += r.tokens
            grouped[r.session]?.hours.insert(r.h)
            grouped[r.session]?.macs.insert(r.mac)
        }
        days = daily.values.sorted { $0.date < $1.date }
        sessions = grouped.values.sorted { $0.tokens == $1.tokens ? $0.id < $1.id : $0.tokens > $1.tokens }
    }

    public func hourGrid(mac: String?) -> [[Double]] {
        var grid = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        for (name, cells) in heat where mac == nil || mac == name {
            for (key, count) in cells { grid[key / 24][key % 24] += Double(count) }
        }
        return grid
    }
}

/// A session-hour is one session with usage during an hour, attributed to its account and Mac.
/// Built from the rows the filter keeps, so every card on the History tab agrees.
public struct ActivitySummary {
    public struct Day: Identifiable {
        public var id: Date { date }
        public let date: Date
        public var byAccount: [String: Int] = [:]
        public var byMac: [String: Int] = [:]
        /// Value by model: Claude's by family, Codex's by exact model.
        public var models: [String: Double] = [:]
    }
    public struct Session: Identifiable {
        public let id: String
        public var title: String
        public var folder: String
        public var mac: String
        public var hours: Set<Double> = []
        public var accounts: [String: Set<Double>] = [:]
        public var usd = 0.0
        public var tokens = 0
        /// Value by model family, when the Mac sent the split.
        public var models: [String: Double] = [:]
        /// Some hour had no price / no token count, so the total is a floor or unknown.
        public var usdMissing = false
        public var tokensMissing = false
        public var usdKnown: Double? { usdMissing && usd == 0 ? nil : usd }
        public var tokensKnown: Int? { tokensMissing && tokens == 0 ? nil : tokens }
    }
    public var days: [Day] = []
    public var sessions: [Session] = []
    public var hours: [String: [String: Int]] = [:]
    public var names: [String: String] = [:]
    public var grid = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
    public var macGrids: [String: [[Double]]] = [:]
    /// Value per account (hours without a price add nothing).
    public var accountUsd: [String: Double] = [:]
    public var usd = 0.0
    /// Value by model family for each hour (its start), for an hour-by-hour view.
    public var hourModels: [Date: [String: Double]] = [:]
    public var total: Int { days.reduce(0) { $0 + $1.byAccount.values.reduce(0, +) } }

    public init(_ insights: Insights, filter: HistoryFilter = HistoryFilter(), calendar: Calendar = .current) {
        typealias Row = (account: String, mac: String, id: String, folder: String, title: String, h: Double, usd: Double?, tokens: Int?, models: [String: Double])
        var records: [Row] = []
        for r in insights.claudeActivity ?? [] {
            records.append((r.account, r.mac, "claude|\(r.mac)|\(r.session)", r.folder, r.title, r.h, r.usd, r.tokens, r.models ?? [:]))
        }
        for r in insights.codexActivity ?? [] where r.tokens > 0 {
            names[r.alias] = r.displayName
            records.append((r.alias, r.mac, "codex|\(r.session)", r.folder, "", r.h, r.usd, r.tokens, r.valueByModel))
        }
        var daily: [Date: Day] = [:]
        var grouped: [String: Session] = [:]
        for r in records where filter.keeps(account: r.account, mac: r.mac, h: r.h, calendar: calendar) {
            let date = Date(timeIntervalSince1970: r.h)
            let day = calendar.startOfDay(for: date)
            let weekday = (calendar.component(.weekday, from: date) + 5) % 7
            let hour = calendar.component(.hour, from: date)
            daily[day, default: Day(date: day)].byAccount[r.account, default: 0] += 1
            daily[day, default: Day(date: day)].byMac[r.mac, default: 0] += 1
            for (m, v) in r.models { daily[day]?.models[m, default: 0] += v }
            if !r.models.isEmpty {
                let hourStart = calendar.dateInterval(of: .hour, for: date)?.start ?? date
                for (m, v) in r.models { hourModels[hourStart, default: [:]][m, default: 0] += v }
            }
            hours[r.mac, default: [:]][r.account, default: 0] += 1
            grid[weekday][hour] += 1
            if macGrids[r.mac] == nil { macGrids[r.mac] = Array(repeating: Array(repeating: 0.0, count: 24), count: 7) }
            macGrids[r.mac]?[weekday][hour] += 1
            grouped[r.id, default: Session(id: r.id, title: r.title, folder: r.folder, mac: r.mac)].hours.insert(r.h)
            grouped[r.id]?.accounts[r.account, default: []].insert(r.h)
            for (m, v) in r.models { grouped[r.id]?.models[m, default: 0] += v }
            if let v = r.usd { grouped[r.id]?.usd += v; accountUsd[r.account, default: 0] += v; usd += v } else { grouped[r.id]?.usdMissing = true }
            if let t = r.tokens { grouped[r.id]?.tokens += t } else { grouped[r.id]?.tokensMissing = true }
        }
        days = daily.values.sorted { $0.date < $1.date }
        sessions = grouped.values.sorted { $0.hours.count == $1.hours.count ? $0.id < $1.id : $0.hours.count > $1.hours.count }
    }

    /// The last 24 hours (this one included), one entry per hour with any value.
    public func lastDay(now: Date, calendar: Calendar = .current) -> (domain: ClosedRange<Date>, hours: [(date: Date, models: [String: Double])]) {
        let current = calendar.dateInterval(of: .hour, for: now)?.start ?? now
        let first = calendar.date(byAdding: .hour, value: -23, to: current) ?? current.addingTimeInterval(-23 * 3600)
        let upper = calendar.date(byAdding: .hour, value: 1, to: current) ?? current.addingTimeInterval(3600)
        let hours = hourModels.filter { $0.key >= first && $0.key < upper && $0.value.values.contains { $0 > 0 } }
            .sorted { $0.key < $1.key }.map { (date: $0.key, models: $0.value) }
        return (first...upper, hours)
    }

    /// Session-hours per account across every Mac.
    public var accountHours: [String: Int] {
        hours.values.flatMap { $0 }.reduce(into: [String: Int]()) { $0[$1.key, default: 0] += $1.value }
    }
}
