import XCTest
@testable import OverclaudeCore

/// The fleet outlook (`fleet status` .outlook, sevenDay.hoursLeft) and how its
/// estimates are worded.
final class OutlookTests: XCTestCase {
    private var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    private func at(_ s: String) -> Date { FlexDate.parse(s)! }

    func testRoughly() {
        let now = at("2026-12-15T10:00:00Z")   // a Tuesday
        // Fmt's day names follow the user's time zone; these checks pin it.
        let saved = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "UTC")!
        defer { NSTimeZone.default = saved }
        XCTAssertEqual(Fmt.roughly(at("2026-12-15T10:10:00Z"), now: now, calendar: cal), "now")
        XCTAssertEqual(Fmt.roughly(at("2026-12-15T14:00:00Z"), now: now, calendar: cal), "this afternoon")
        XCTAssertEqual(Fmt.roughly(at("2026-12-15T19:00:00Z"), now: now, calendar: cal), "this evening")
        XCTAssertEqual(Fmt.roughly(at("2026-12-15T23:00:00Z"), now: now, calendar: cal), "tonight")
        XCTAssertEqual(Fmt.roughly(at("2026-12-16T02:00:00Z"), now: now, calendar: cal), "tonight", "2am belongs to the night before")
        XCTAssertEqual(Fmt.roughly(at("2026-12-16T08:00:00Z"), now: now, calendar: cal), "tomorrow morning")
        XCTAssertEqual(Fmt.roughly(at("2026-12-17T03:00:00Z"), now: now, calendar: cal), "tomorrow night")
        XCTAssertEqual(Fmt.roughly(at("2026-12-17T18:00:00Z"), now: now, calendar: cal), "Thu evening")
        XCTAssertEqual(Fmt.roughly(nil, now: now, calendar: cal), "?")
    }

    func testUseLeft() {
        XCTAssertEqual(Fmt.useLeft(9.5), "9.5 h")
        XCTAssertEqual(Fmt.useLeft(9.4), "9.5 h")
        XCTAssertEqual(Fmt.useLeft(12), "12 h")
        XCTAssertEqual(Fmt.useLeft(0.5), "30 min")
        XCTAssertEqual(Fmt.useLeft(0), "0 min")
        XCTAssertEqual(Fmt.useLeft(60), "2 days")
    }

    func testDecodesOutlookAndHoursLeft() throws {
        let json = """
        {"schema":2,"macs":[],
         "outlook":{"method":"fleet","fleetPerHour":2.76,"inUsePerHour":3.9,"historyHours":72,"streams":["work"],"lastsUntil":1797373625},
         "usage":[{"alias":"work","email":"w@example.com","sevenDay":{"pct":62,"resetsAt":"2026-12-18T15:00:00.27+00:00",
                   "projectedExhaustionAt":"2026-12-15T20:27:05Z","willLastToReset":false,"hoursLeft":9.5,
                   "linearExhaustionAt":"2026-12-17T12:22:11Z"}}]}
        """
        let s = try JSONDecoder().decode(FleetStatus.self, from: Data(json.utf8))
        XCTAssertEqual(s.outlook?.isFleet, true)
        XCTAssertEqual(s.outlook?.fleetPerHour, 2.76)
        XCTAssertEqual(s.outlook?.inUsePerHour, 3.9)
        XCTAssertEqual(s.outlook?.lastsUntil?.date, Date(timeIntervalSince1970: 1797373625))
        XCTAssertEqual(s.usage(alias: "work")?.sevenDay?.hoursLeft, 9.5)
        XCTAssertEqual(s.usage(alias: "work")?.sevenDay?.projectedExhaustionAt?.date, at("2026-12-15T20:27:05Z"))
    }

    func testOlderStatusHasNoOutlook() throws {
        let s = try JSONDecoder().decode(FleetStatus.self, from: Data(#"{"schema":2,"macs":[],"usage":[{"alias":"a","sevenDay":{"pct":10}}]}"#.utf8))
        XCTAssertNil(s.outlook)
        XCTAssertNil(s.usage(alias: "a")?.sevenDay?.hoursLeft)
    }
}

/// Move suggestions with the fleet outlook: they never send a Mac back and forth.
final class OutlookMoveTests: XCTestCase {
    private func fleet(on: String, aOut: Bool, bOut: Bool, aReset: String, bReset: String, aPct: Double = 50, bPct: Double = 50) -> FleetStatus {
        let json = """
        {"schema":2,"usage":[
          {"alias":"a","email":"a@example.com","sevenDay":{"pct":\(aPct),"resetsAt":"\(aReset)","willLastToReset":\(!aOut)\(aOut ? #","projectedExhaustionAt":"2026-12-16T20:00:00Z""# : "")},"room":\(100 - aPct),"activeOn":\(on == "a" ? #"["this Mac"]"# : "[]")},
          {"alias":"b","email":"b@example.com","sevenDay":{"pct":\(bPct),"resetsAt":"\(bReset)","willLastToReset":\(!bOut)\(bOut ? #","projectedExhaustionAt":"2026-12-16T20:00:00Z""# : "")},"room":\(100 - bPct),"activeOn":\(on == "b" ? #"["this Mac"]"# : "[]")}],
         "macs":[{"name":"this Mac","self":true,"online":true,"activeAlias":"\(on)","bestTarget":"\(on == "a" ? "b" : "a")",
           "accounts":[{"email":"a@example.com","alias":"a","active":\(on == "a"),"status":"ok"},{"email":"b@example.com","alias":"b","active":\(on == "b"),"status":"ok"}]}]}
        """
        return try! JSONDecoder().decode(FleetStatus.self, from: Data(json.utf8))
    }
    let now = FlexDate.parse("2026-12-15T10:00:00Z")!

    func testUseTheAccountThatResetsSoonerFirst() {
        // On a, which runs out; b resets sooner and the fleet never reaches it: use b first.
        let s = fleet(on: "a", aOut: true, bOut: false, aReset: "2026-12-19T09:00:00Z", bReset: "2026-12-18T15:00:00Z")
        XCTAssertEqual(Rules.suggestion(s, now: now)?.to, "b")
        XCTAssertEqual(Rules.advice(s, now: now)?.kind, .move)
        // Once on b (now the one that runs out), a resets later: stay, no move back.
        let back = fleet(on: "b", aOut: false, bOut: true, aReset: "2026-12-19T09:00:00Z", bReset: "2026-12-18T15:00:00Z")
        XCTAssertNil(Rules.suggestion(back, now: now))
        XCTAssertEqual(Rules.advice(back, now: now)?.kind, .stay)
    }

    func testBothRunOutNoMove() {
        let s = fleet(on: "a", aOut: true, bOut: true, aReset: "2026-12-19T09:00:00Z", bReset: "2026-12-18T15:00:00Z")
        XCTAssertNil(Rules.suggestion(s, now: now), "moving between two accounts that both run out changes nothing")
        XCTAssertEqual(Rules.advice(s, now: now)?.kind, .stay, "use it to the end: instant swap moves on")
    }

    func testCappedStillMoves() {
        let s = fleet(on: "a", aOut: true, bOut: true, aReset: "2026-12-19T09:00:00Z", bReset: "2026-12-20T15:00:00Z", aPct: 100)
        XCTAssertEqual(Rules.suggestion(s, now: now)?.to, "b")
        XCTAssertEqual(Rules.advice(s, now: now)?.kind, .move)
    }

    func testTonightAfterMidnight() {
        var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!
        let saved = NSTimeZone.default; NSTimeZone.default = TimeZone(identifier: "UTC")!; defer { NSTimeZone.default = saved }
        let oneAM = FlexDate.parse("2026-12-15T01:00:00Z")!
        XCTAssertEqual(Fmt.roughly(FlexDate.parse("2026-12-15T03:00:00Z")!, now: oneAM, calendar: c), "tonight")
        XCTAssertEqual(Fmt.roughly(FlexDate.parse("2026-12-15T09:00:00Z")!, now: oneAM, calendar: c), "tomorrow morning", "after the night, the next morning")
        XCTAssertEqual(Fmt.roughly(FlexDate.parse("2026-12-15T23:00:00Z")!, now: oneAM, calendar: c), "tomorrow night")
    }
}
