import XCTest
@testable import OverclaudeCore

/// B11: every alert held in quiet hours is shown or counted in the summary; past the
/// 20 kept by name, the rest are counted ("and N more"), never dropped unsaid.
final class HeldAlertsTests: XCTestCase {
    var seoul: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c
    }

    func testMoreThanTwentyHeldAlertsAreAllAccountedFor() throws {
        // 05:00 in Seoul (quiet hours): 23 Macs each with a dead login it is not on.
        let quiet = FlexDate.parse("2026-11-26T20:00:00Z")!
        let macs = (1...23).map { i in
            """
            {"name":"mac\(i)","online":true,"activeAlias":"a\(i)",
             "accounts":[{"email":"a\(i)@example.com","alias":"a\(i)","number":1,"active":true,"status":"ok"},
                         {"email":"d\(i)@example.com","alias":"d\(i)","number":2,"active":false,"status":"relogin_required"}]}
            """
        }.joined(separator: ",")
        let s = try FleetStatus.decode(Data("{\"checkedAt\":0,\"usage\":[],\"macs\":[\(macs)]}".utf8))
        var state = AlertState()
        let shown = AlertEngine.evaluate(s, now: quiet, settings: AlertSettings(), state: &state, awakeSince: quiet, calendar: seoul)
        XCTAssertTrue(shown.isEmpty)
        // 10:30 in Seoul: the summary.
        let later = FlexDate.parse("2026-11-27T01:30:00Z")!
        let sum = try XCTUnwrap(AlertEngine.summary(s, now: later, settings: AlertSettings(), state: &state,
                                                    overnightSwaps: [], calendar: seoul))
        XCTAssertTrue(sum.body.contains("23 held"), sum.body)
        XCTAssertTrue(sum.body.contains("and 3 more"), sum.body)
    }
}
