import XCTest
@testable import OverclaudeCore

/// Burn's tokens and API value by type, and the time chart built from History's read.
final class UsageMixTests: XCTestCase {
    private let burnJSON = """
    {"days": 7, "totalUsd": 27.4, "macs": [{"name": "a"}, {"name": "b"}],
     "byType": {"macs": ["a"], "byModel": [
       {"model": "opus", "calls": 4,
        "tokens": {"input": 2000000, "cacheRead": 2000000, "cacheWrite": 2000000, "output": 100000},
        "usd": {"input": 12, "cacheRead": 0.4, "cacheWrite": 13, "output": 2},
        "cacheSavedUsd": 7.6, "cacheWriteExtraUsd": 5, "fastUsd": 8, "fastPremiumUsd": 4, "unpricedTokens": 0},
       {"model": "other", "calls": 1, "tokens": {"input": 500, "output": 500},
        "usd": {}, "unpricedTokens": 1000}]}}
    """

    func testMixTotalsAndRates() throws {
        let b = try Burn.decode(Data(burnJSON.utf8))
        let mix = try XCTUnwrap(b.byType)
        XCTAssertEqual(mix.usd.total, 27.4, accuracy: 1e-9)
        XCTAssertEqual(mix.tokens.total, 6_101_000)
        // Of the input side (input + cache read + cache write), the part read from cache.
        XCTAssertEqual(try XCTUnwrap(mix.cacheHit), 2_000_000 / 6_000_500, accuracy: 1e-9)
        XCTAssertEqual(mix.cacheNetUsd, 2.6, accuracy: 1e-9)
        XCTAssertEqual(mix.fastPremiumUsd, 4)
        XCTAssertEqual(mix.unpricedTokens, 1000)
        // Per million priced tokens: the unpriced model's tokens are left out.
        XCTAssertEqual(try XCTUnwrap(mix.usdPerMillion), 27.4 / 6.1, accuracy: 1e-9)
        let opus = try XCTUnwrap(mix.byModel?.first)
        XCTAssertEqual(try XCTUnwrap(opus.usdPerMillion), 27.4 / 6.1, accuracy: 1e-9)
        XCTAssertNil(mix.byModel?.last?.usdPerMillion, "a model with no price has no rate")
        XCTAssertEqual(mix.missing(from: ["a", "b"]), ["b"])
    }

    func testOlderReadHasNoMix() throws {
        let b = try Burn.decode(Data(#"{"days": 7, "totalUsd": 3}"#.utf8))
        XCTAssertNil(b.byType)
        let bad = try Burn.decode(Data(#"{"days": 7, "byType": "nonsense"}"#.utf8))
        XCTAssertNil(bad.byType, "a field of the wrong shape is dropped, not fatal")
    }

    private func insights(now: Date) throws -> Insights {
        let h = (now.timeIntervalSince1970 / 3600).rounded(.down) * 3600
        let json = """
        {"days": 7, "claudeActivity": [
          {"account": "w", "mac": "a", "session": "s1", "folder": "", "title": "", "h": \(h), "usd": 5, "tokens": 100, "models": {"opus": 3, "fable": 2}},
          {"account": "w", "mac": "a", "session": "s1", "folder": "", "title": "", "h": \(h - 3 * 86400), "usd": 4, "tokens": 50},
          {"account": "w", "mac": "a", "session": "s2", "folder": "", "title": "", "h": \(h - 30 * 86400), "usd": 9, "models": {"opus": 9}}],
         "codexActivity": [
          {"account": "primary", "mac": "a", "session": "c1", "folder": "", "h": \(h - 3600), "tokens": 70, "usd": 1}]}
        """
        return try Insights.decode(Data(json.utf8))
    }

    func testTimelineByDayAndModel() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000 + 13 * 3600)
        let t = UsageTimeline(try insights(now: now), metric: .cost, hourly: false, now: now, calendar: cal)
        XCTAssertEqual(t.keys, ["fable", "opus", "codex", "other"], "the fixed model order, only what is present")
        XCTAssertEqual(t.total, 5 + 4 + 1, accuracy: 1e-9, "the hour outside the range is left out")
        XCTAssertEqual(t.unsplitUsd, 4, "an hour without a model split shows as Other")
        XCTAssertEqual(t.columns.count, 2)
    }

    func testTimelineLast24HoursAndTokens() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 1_800_000_000 + 13 * 3600 + 120)
        let ins = try insights(now: now)
        let hours = UsageTimeline(ins, metric: .tokens, hourly: true, now: now, calendar: cal)
        XCTAssertEqual(hours.keys, ["claude", "codex"])
        XCTAssertEqual(hours.columns.map { $0.values.values.reduce(0, +) }, [70, 100], "one column per hour, last 24 hours only")
        XCTAssertEqual(hours.domain.upperBound.timeIntervalSince(hours.domain.lowerBound), 24 * 3600)
        XCTAssertEqual(hours.peak?.values["claude"], 100)
    }

    /// History's model mix, last 24h: each hour's models, filtered like the rest of the page.
    func testActivityLastDayByModel() throws {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let now = Date(timeIntervalSince1970: 200 * 3600 + 1800)   // half past hour 200
        let h = { (n: Int) in Double(n * 3600) }
        let json = """
        {"days":7,"claudeActivity":[
          {"account":"work","mac":"laptop","session":"a","folder":"","title":"","h":\(h(200)),"usd":5,"models":{"opus":4,"fable":1}},
          {"account":"home","mac":"laptop","session":"b","folder":"","title":"","h":\(h(200)),"usd":2,"models":{"opus":2}},
          {"account":"work","mac":"laptop","session":"c","folder":"","title":"","h":\(h(177)),"usd":3,"models":{"sonnet":3}},
          {"account":"work","mac":"laptop","session":"d","folder":"","title":"","h":\(h(176)),"usd":9,"models":{"opus":9}},
          {"account":"work","mac":"laptop","session":"e","folder":"","title":"","h":\(h(190)),"usd":1}],
         "codexActivity":[{"account":"primary","mac":"laptop","session":"x","folder":"","h":\(h(199)),"tokens":5,"usd":1.5}]}
        """
        let ins = try Insights.decode(Data(json.utf8))
        let day = ActivitySummary(ins, calendar: cal).lastDay(now: now, calendar: cal)
        XCTAssertEqual(day.domain.lowerBound, Date(timeIntervalSince1970: h(177)))
        XCTAssertEqual(day.domain.upperBound, Date(timeIntervalSince1970: h(201)))
        // Hour 176 is outside; hour 190 had no model split and adds nothing.
        XCTAssertEqual(day.hours.map { Int($0.date.timeIntervalSince1970 / 3600) }, [177, 199, 200])
        XCTAssertEqual(day.hours.last?.models, ["opus": 6, "fable": 1])
        XCTAssertEqual(day.hours[1].models, ["codex": 1.5])
        var f = HistoryFilter(); f.accounts = ["home"]
        XCTAssertEqual(ActivitySummary(ins, filter: f, calendar: cal).lastDay(now: now, calendar: cal).hours.map(\.models), [["opus": 2]])
    }

    func testTimeBucketsCoverTheWindow() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "UTC")!
        let h = { (n: Double) in Date(timeIntervalSince1970: n * 3600) }
        let hours = TimeBuckets.starts(in: h(177)...h(201), unit: .hour, calendar: cal)
        XCTAssertEqual(hours.count, 24)
        XCTAssertEqual(hours.first, h(177)); XCTAssertEqual(hours.last, h(200))
        let days = TimeBuckets.starts(in: h(10)...h(24 * 8), unit: .day, calendar: cal)
        XCTAssertEqual(days.count, 8)
        XCTAssertEqual(days.first, h(0))
        XCTAssertEqual(TimeBuckets.starts(in: h(5)...h(5), unit: .hour, calendar: cal), [])
    }

    func testQuotaLineSmoothsShortPausesAndBreaksAtResets() throws {
        let h = 3600
        // 10% held 2 hours (a short pause), 20% held 5 hours (idle), then a reset to 0.
        let pts = [(0, "10"), (h, "10"), (2 * h, "10"), (3 * h, "20"), (4 * h, "null"), (8 * h, "20"),
                   (9 * h, "0"), (10 * h, "5"), (11 * h, "5")]
        let json = #"{"days":7,"accounts":[{"alias":"a","series":["# + pts.map { #"{"t":\#($0.0),"w":\#($0.1)}"# }.joined(separator: ",") + "]}]}"
        let line = Insights.quotaLine(try Insights.decode(Data(json.utf8)).accounts?.first?.series ?? [])
        XCTAssertEqual(line.map { Int($0.t) / h }, [0, 3, 8, 9, 10, 11])   // the last reading is always kept
        XCTAssertEqual(line.map(\.w), [10, 20, 20, 0, 5, 5])
        XCTAssertEqual(line.map(\.seg), [0, 0, 0, 1, 1, 1])
        XCTAssertEqual(Insights.quotaValue(at: Double(h) * 1.5, line: line), 15)
        XCTAssertEqual(Insights.quotaValue(at: Double(h) * 8.5, line: line), 20)   // between pieces
        XCTAssertEqual(Insights.quotaValue(at: Double(h) * 9.5, line: line), 2.5)
        XCTAssertNil(Insights.quotaValue(at: Double(h) * 12, line: line))
        // A 2-point dip is noise: no new piece, the line holds 30 and stays one rise.
        let noisy = #"{"days":7,"accounts":[{"alias":"a","series":[{"t":0,"w":30},{"t":3600,"w":28},{"t":7200,"w":40}]}]}"#
        let n = Insights.quotaLine(try Insights.decode(Data(noisy.utf8)).accounts?.first?.series ?? [])
        XCTAssertEqual(n.map(\.w), [30, 40]); XCTAssertEqual(n.map(\.seg), [0, 0])
    }

    func testQuotaTotalAddsEachWeekOnTop() {
        // 20% -> 90%, reset, 0% -> 30%: 0.7 of a week, then 0.3 more.
        let line: [(t: Double, w: Double, seg: Int)] = [(0, 20, 0), (10, 90, 0), (20, 0, 1), (30, 30, 1)]
        let total = Insights.quotaTotal(line)
        XCTAssertEqual(total.map(\.t), [0, 10, 20, 30])
        XCTAssertEqual(total.map { ($0.weeks * 100).rounded() }, [0, 70, 70, 100])
        XCTAssertTrue(Insights.quotaTotal([]).isEmpty)
    }
}

