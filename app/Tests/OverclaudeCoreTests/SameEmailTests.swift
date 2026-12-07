import XCTest
@testable import OverclaudeCore

/// A2: two cswap slots may share an email (a personal plan and a Team org; cswap keys a
/// slot on email + organization). Each is its own account: a dead or ending login, or
/// a week reading, on one slot never stands for the other.
final class SameEmailTests: XCTestCase {
    let now = FlexDate.parse("2026-11-26T12:00:00Z")!
    var seoul: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c
    }

    /// this Mac holds both slots of me@example.com: "mine" (personal, active) and "team".
    func scene(mine: String = "ok", team: String = "relogin_required", minePct: Double = 50, teamPct: Double = 20,
               teamOrg: String? = "org-team") -> FleetStatus {
        let org = teamOrg.map { "\"organizationUuid\":\"\($0)\"," } ?? ""
        let far = "2027-06-01T00:00:00Z"
        let json = """
        {"checkedAt": \(Int(now.timeIntervalSince1970)), "usage": [
          {"alias":"mine","email":"me@example.com","organizationUuid":"","sevenDay":{"pct":\(minePct),"willLastToReset":true},"room":\(100 - minePct)},
          {"alias":"team","email":"me@example.com",\(org)"sevenDay":{"pct":\(teamPct),"willLastToReset":true},"room":\(100 - teamPct)}],
         "macs": [
          {"name":"this Mac","self":true,"online":true,"activeAlias":"mine","autoThreshold":97,
           "accounts":[{"email":"me@example.com","organizationUuid":"","alias":"mine","number":1,"active":true,"status":"\(mine)","loginExpiresAt":"\(far)"},
                       {"email":"me@example.com",\(org)"alias":"team","number":2,"active":false,"status":"\(team)","loginExpiresAt":"\(far)"}]}]}
        """
        return try! FleetStatus.decode(Data(json.utf8))
    }

    func alerts(_ s: FleetStatus) -> [Alert] {
        var state = AlertState()
        return AlertEngine.evaluate(s, now: now, settings: AlertSettings(), state: &state, awakeSince: now, calendar: seoul)
    }

    func testADeadTeamSlotDoesNotMarkThePersonalOneDead() {
        let s = scene()
        XCTAssertEqual(Rules.mood(s.usage(alias: "mine")!, in: s, now: now), .happy)
        XCTAssertEqual(Rules.mood(s.usage(alias: "team")!, in: s, now: now), .worried)
    }

    func testALoginIssueNamesTheSlotThatHasIt() {
        let s = scene()
        XCTAssertEqual(Rules.loginIssues(s, now: now).map(\.alias), ["team"])
    }

    func testEachDeadSlotGetsItsOwnAlert() {
        let dead = alerts(scene(mine: "relogin_required")).filter { $0.rule == .deadLogin }
        XCTAssertEqual(dead.count, 2)
        XCTAssertEqual(Set(dead.map { String($0.title.split(separator: ":").last ?? "") }),
                       [" mine needs a new login", " team needs a new login"])
    }

    func testNoRoomReadsEachSlotsOwnWeek() {
        // mine is at 98% but team has room: there is an account with room here.
        XCTAssertNil(alerts(scene(team: "ok", minePct: 98)).first { $0.rule == .noRoom })
    }

    func testAnOrgLessSlotKeepsTheOldAlertKey() {
        // A reading without organizations (an older kit) keys the alert as before, so
        // an alert already shown is not shown again after an upgrade.
        let keys = alerts(scene(teamOrg: nil)).filter { $0.rule == .deadLogin }.map(\.key)
        XCTAssertEqual(keys, ["dead:this Mac:me@example.com:2026-11-26"])
    }
}
