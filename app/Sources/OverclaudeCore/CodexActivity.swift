import Foundation

extension Insights {
    public struct CodexActivity: Decodable, Sendable {
        public let account, mac, session, folder: String
        public let h: Double
        public let tokens: Int
        /// What the hour would cost at API list prices; nil when the model has no price.
        public var usd: Double? = nil
        public var alias: String { account == "primary" ? "codex" : "codex-\(account)" }
        public var displayName: String {
            CodexDisplayName.forProfile(account)
        }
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
        /// Value by model family; Codex hours count as "codex".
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
            records.append((r.alias, r.mac, "codex|\(r.session)", r.folder, "", r.h, r.usd, r.tokens, r.usd.map { ["codex": $0] } ?? [:]))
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
