import XCTest
@testable import OverclaudeCore

/// An account's week, reset to reset: how full it got, when, and the hours of use it took.
final class WeekUseTests: XCTestCase {
    private let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    private let h = 3600.0
    // Week 1 resets at R1 (reported a second apart across an hour: one week), week 2 at R2.
    private let r1 = 1_796_000_400.0 - 1_796_000_400.0.truncatingRemainder(dividingBy: 3600)
    private var r2: Double { r1 + 7 * 86_400 }

    private func point(_ t: Double, _ w: Double, _ r: Double) -> String { "{\"t\": \(t), \"w\": \(w), \"r\": \(r)}" }
    private func act(_ a: String, _ s: String, _ t: Double, _ usd: Double) -> String {
        "{\"account\": \"\(a)\", \"mac\": \"m\", \"session\": \"\(s)\", \"folder\": \"~/x\", \"title\": \"\", \"h\": \(t), \"usd\": \(usd)}"
    }

    private func insights(now: Double, days: Int) throws -> Insights {
        let s1 = r1 - 7 * 86_400
        let pts = [point(s1 + h, 0, r1 - 1), point(s1 + 10 * h, 40, r1), point(s1 + 20 * h, 97, r1), point(s1 + 21 * h, 100, r1 - 1),
                   point(r1 + h, 5, r2), point(r1 + 30 * h, 60, r2)]
        // Week 1: two sessions in hour 2 (one clock hour, two session-hours), work in hours 5 and 19 (before full)
        // and hour 22 (after it); week 2: hours 3 and 4.
        let acts = [act("work", "a", s1 + 2 * h, 1), act("work", "b", s1 + 2 * h, 2), act("work", "a", s1 + 5 * h, 3),
                    act("work", "a", s1 + 19 * h, 4), act("work", "a", s1 + 20 * h, 0), act("work", "a", s1 + 22 * h, 5),
                    act("work", "a", r1 + 3 * h, 6), act("work", "a", r1 + 4 * h, 7), act("other", "c", s1 + 2 * h, 9)]
        let json = """
        {"days": \(days), "accounts": [{"alias": "work", "series": [\(pts.joined(separator: ","))]},
                                       {"alias": "five", "shortWindow": true, "series": [\(point(s1, 50, r1))]}],
         "claudeActivity": [\(acts.joined(separator: ","))]}
        """
        return try Insights.decode(Data(json.utf8))
    }

    func testWeeksFromResetToReset() throws {
        let now = r1 + 40 * h
        let weeks = WeekUse.compute(try insights(now: now, days: 30), cap: 97, now: Date(timeIntervalSince1970: now), calendar: utc)
        XCTAssertEqual(weeks.map(\.account), ["work", "work"], "one line per week; the 5-hour window and other accounts stay out")
        let w1 = weeks[0], w2 = weeks[1]
        XCTAssertEqual(w1.end.timeIntervalSince1970, r1, "resets a second apart are one week")
        XCTAssertEqual(w1.peak, 100)
        XCTAssertEqual(w1.fullAt?.timeIntervalSince1970, r1 - 7 * 86_400 + 20 * h, "full at the first reading at the cap")
        XCTAssertEqual(w1.hours, 5, "sessions in the same hour count once")
        XCTAssertEqual(w1.sessionHours, 6)
        XCTAssertEqual(w1.hoursToFull, 4, "the hours of use until full, the hour it became full in included")
        XCTAssertEqual(w1.usd, 15)
        XCTAssertFalse(w1.inProgress); XCTAssertFalse(w1.partial)
        XCTAssertEqual(w1.daysFull(now: Date(timeIntervalSince1970: now)) ?? 0, (7 * 86_400 - 20 * h) / 86_400, accuracy: 0.001)
        XCTAssertNil(w2.fullAt); XCTAssertNil(w2.hoursToFull); XCTAssertNil(w2.daysFull(now: Date(timeIntervalSince1970: now)))
        XCTAssertEqual(w2.peak, 60); XCTAssertEqual(w2.hours, 2); XCTAssertTrue(w2.inProgress)
    }

    func testWeeksTheLogsOnlyPartlyCover() throws {
        // A 7-day read ending 2 days into week 2: week 1 began before the logs read do.
        let now = r1 + 48 * h
        let weeks = WeekUse.compute(try insights(now: now, days: 7), cap: 97, now: Date(timeIntervalSince1970: now), calendar: utc)
        XCTAssertEqual(weeks.map(\.partial), [true, false])
        // A filter on another account leaves nothing.
        XCTAssertTrue(WeekUse.compute(try insights(now: now, days: 7), cap: 97, now: Date(timeIntervalSince1970: now),
                                      keep: { $0 == "other" }, calendar: utc).isEmpty)
    }

    func testReadingsThatStartLateWithTheWeekUsedAreMarked() throws {
        let s1 = r1 - 7 * 86_400
        let json = """
        {"days": 30, "accounts": [{"alias": "work", "series": [\(point(s1 + 50 * h, 80, r1)), \(point(s1 + 60 * h, 99, r1))]}]}
        """
        let weeks = WeekUse.compute(try Insights.decode(Data(json.utf8)), cap: 97, now: Date(timeIntervalSince1970: r1 + h), calendar: utc)
        XCTAssertEqual(weeks.count, 1); XCTAssertTrue(weeks[0].partial)
    }

    func testAFullWeekWithFarTooLittleWorkIsDoubtful() throws {
        // Four full weeks: three with $100 of work, one with $5.
        var pts: [String] = [], acts: [String] = []
        for k in 0..<4 {
            let r = r1 + Double(k) * 7 * 86_400, s = r - 7 * 86_400
            pts += [point(s + h, 0, r), point(s + 30 * h, 100, r)]
            acts.append(act("work", "s\(k)", s + 5 * h, k == 2 ? 5 : 100))
        }
        let json = """
        {"days": 60, "accounts": [{"alias": "work", "series": [\(pts.joined(separator: ","))]}],
         "claudeActivity": [\(acts.joined(separator: ","))]}
        """
        let now = r1 + 4 * 7 * 86_400
        let weeks = WeekUse.compute(try Insights.decode(Data(json.utf8)), cap: 97, now: Date(timeIntervalSince1970: now), calendar: utc)
        XCTAssertEqual(weeks.map(\.doubtful), [false, false, true, false])
        XCTAssertEqual(weeks.map(\.unsure), [false, false, true, false])
        XCTAssertEqual(weeks[0].hoursToFull, 1)
    }
}
