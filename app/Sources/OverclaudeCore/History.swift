import Foundation

/// One line of `swap-guard usage-history`: a reading of one account on one Mac, or an
/// event (`ev == "swap"`).
public struct HistoryRow: Decodable, Sendable {
    @Lenient public var ts: FlexDate?
    @Lenient public var mac: String?
    @Lenient public var acct: String?
    @Lenient public var active: Bool?
    @Lenient public var w: Double?
    @Lenient public var fable: Double?
    @Lenient public var resetsAt: FlexDate?
    @Lenient public var sessions: Int?
    @Lenient public var busy: Int?
    @Lenient public var ev: String?
    @Lenient public var from: String?
    @Lenient public var to: String?
    @Lenient public var by: String?
}

public struct SwapEvent: Sendable, Identifiable, Equatable {
    public var id: String { "\(at.timeIntervalSince1970)-\(mac)" }
    public let at: Date
    public let mac: String
    public let from: String
    public let to: String
    public let by: String?
}

/// The usage history, read for the dashboard.
public struct History: Sendable {
    public let rows: [HistoryRow]

    public init(rows: [HistoryRow]) { self.rows = rows }

    public static func decode(_ data: Data) throws -> History {
        History(rows: try JSONDecoder().decode([HistoryRow].self, from: data))
    }

    /// When the log starts (first row), so a chart can say how far back it sees.
    public var firstReading: Date? { rows.compactMap { $0.ts?.date }.min() }

    /// An account's week used % over time since `since`, one point per reading time
    /// (several Macs reading at once give one point, the highest).
    public func series(alias: String, since: Date) -> [(at: Date, pct: Double)] {
        var byTime: [Date: Double] = [:]
        for r in rows where r.ev == nil && r.acct == alias {
            guard let t = r.ts?.date, t >= since, let w = r.w else { continue }
            let minute = Date(timeIntervalSince1970: (t.timeIntervalSince1970 / 60).rounded(.down) * 60)
            byTime[minute] = max(byTime[minute] ?? 0, w)
        }
        return byTime.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    /// Account switches since `since`, newest first.
    public func swaps(since: Date) -> [SwapEvent] {
        rows.compactMap { r -> SwapEvent? in
            guard r.ev == "swap", let t = r.ts?.date, t >= since else { return nil }
            return SwapEvent(at: t, mac: r.mac ?? "?", from: r.from ?? "?", to: r.to ?? "?", by: r.by)
        }
        .sorted { $0.at > $1.at }
    }

    /// Busy sessions by weekday (0 = Monday) and hour, averaged over the readings in
    /// each hour since `since`; nil where there was no reading.
    public func busyGrid(since: Date, calendar: Calendar = .current) -> [[Double?]] {
        // One value per (reading time, Mac): busy sessions there.
        var perReading: [String: (Date, Int)] = [:]
        for r in rows where r.ev == nil {
            guard let t = r.ts?.date, t >= since, let b = r.busy else { continue }
            perReading["\(Fmt.int(t.timeIntervalSince1970 / 60))|\(r.mac ?? "")"] = (t, b)
        }
        var sum = Array(repeating: Array(repeating: 0.0, count: 24), count: 7)
        var n = Array(repeating: Array(repeating: 0, count: 24), count: 7)
        for (t, b) in perReading.values {
            let c = calendar.dateComponents([.weekday, .hour], from: t)
            let day = ((c.weekday ?? 2) + 5) % 7      // Sunday 1 → 6, Monday 2 → 0
            let h = c.hour ?? 0
            sum[day][h] += Double(b)
            n[day][h] += 1
        }
        var out: [[Double?]] = []
        for d in 0..<7 {
            var row: [Double?] = []
            for h in 0..<24 {
                let count = n[d][h]
                row.append(count == 0 ? nil : sum[d][h] / Double(count))
            }
            out.append(row)
        }
        return out
    }
}
