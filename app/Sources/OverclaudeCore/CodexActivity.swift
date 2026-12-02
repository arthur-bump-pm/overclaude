import Foundation

extension Insights {
    public struct CodexActivity: Decodable, Sendable {
        public let account, mac, session, folder: String
        public let h: Double
        public let tokens: Int
        public var alias: String { account == "primary" ? "codex" : "codex-\(account)" }
        public var displayName: String {
            account == "primary" ? CodexDisplayName.primary(fallback: "codex") : CodexDisplayName.namedAlias(alias)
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
public struct ActivitySummary {
    public struct Day: Identifiable {
        public var id: Date { date }
        public let date: Date
        public var byAccount: [String: Int] = [:]
        public var byMac: [String: Int] = [:]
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
    }
    public var days: [Day] = []
    public var sessions: [Session] = []
    public var hours: [String: [String: Int]] = [:]
    public var names: [String: String] = [:]
    public var grid = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
    public var macGrids: [String: [[Double]]] = [:]
    public var total: Int { days.reduce(0) { $0 + $1.byAccount.values.reduce(0, +) } }

    public init(_ insights: Insights, calendar: Calendar = .current) {
        var records: [(String, String, String, String, String, Double, Double, Int)] = []
        for r in insights.claudeActivity ?? [] {
            records.append((r.account, r.mac, "claude|\(r.mac)|\(r.session)", r.folder, r.title, r.h, r.usd, 0))
        }
        for r in insights.codexActivity ?? [] where r.tokens > 0 {
            names[r.alias] = r.displayName
            records.append((r.alias, r.mac, "codex|\(r.session)", r.folder, "", r.h, 0, r.tokens))
        }
        var daily: [Date: Day] = [:]
        var grouped: [String: Session] = [:]
        for (account, mac, id, folder, title, h, usd, tokens) in records {
            let date = Date(timeIntervalSince1970: h)
            let day = calendar.startOfDay(for: date)
            let weekday = (calendar.component(.weekday, from: date) + 5) % 7
            let hour = calendar.component(.hour, from: date)
            daily[day, default: Day(date: day)].byAccount[account, default: 0] += 1
            daily[day, default: Day(date: day)].byMac[mac, default: 0] += 1
            hours[mac, default: [:]][account, default: 0] += 1
            grid[weekday][hour] += 1
            if macGrids[mac] == nil { macGrids[mac] = Array(repeating: Array(repeating: 0.0, count: 24), count: 7) }
            macGrids[mac]?[weekday][hour] += 1
            grouped[id, default: Session(id: id, title: title, folder: folder, mac: mac)].hours.insert(h)
            grouped[id]?.accounts[account, default: []].insert(h)
            grouped[id]?.usd += usd
            grouped[id]?.tokens += tokens
        }
        days = daily.values.sorted { $0.date < $1.date }
        sessions = grouped.values.sorted { $0.hours.count > $1.hours.count }
    }
}
