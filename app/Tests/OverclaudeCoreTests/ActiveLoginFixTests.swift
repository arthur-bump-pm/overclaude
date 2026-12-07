import XCTest
@testable import OverclaudeCore

/// B3: a dead or ending login on the account a Mac is ON is renewed inside Claude Code
/// (/login, which overclaude saves into cswap). `swap-guard login N` refuses that account,
/// so the alert never sends the user there; an account not in use still gets it.
final class ActiveLoginFixTests: XCTestCase {
    let now = FlexDate.parse("2026-11-26T12:00:00Z")!

    func scene(workStatus: String, workEnds: String, homeStatus: String = "ok") -> FleetStatus {
        let far = "2027-06-01T00:00:00Z"
        let json = """
        {"checkedAt": \(Int(now.timeIntervalSince1970)), "usage": [
          {"alias":"work","email":"work@example.com","sevenDay":{"pct":40,"willLastToReset":true},"room":60},
          {"alias":"home","email":"home@example.com","sevenDay":{"pct":10,"willLastToReset":true},"room":90}],
         "macs": [
          {"name":"this Mac","self":true,"online":true,"activeAlias":"work","autoThreshold":97,
           "accounts":[{"email":"work@example.com","alias":"work","number":1,"active":true,"status":"\(workStatus)","loginExpiresAt":"\(workEnds)"},
                       {"email":"home@example.com","alias":"home","number":2,"active":false,"status":"\(homeStatus)","loginExpiresAt":"\(far)"}]}]}
        """
        return try! FleetStatus.decode(Data(json.utf8))
    }

    func alerts(_ s: FleetStatus) -> [Alert] {
        var state = AlertState()
        return AlertEngine.evaluate(s, now: now, settings: AlertSettings(), state: &state, awakeSince: now)
    }

    func testDeadActiveLoginGetsTheLoginFix() {
        let out = alerts(scene(workStatus: "relogin_required", workEnds: "2027-06-01T00:00:00Z", homeStatus: "relogin_required"))
        let work = out.first { $0.rule == .deadLogin && $0.title.contains("work") }
        XCTAssertNotNil(work)
        XCTAssertTrue(work!.body.contains("run /login and sign in as work@example.com"), work!.body)
        XCTAssertFalse(work!.body.contains("swap-guard login"), work!.body)
        // The account not in use keeps the safe re-login.
        let home = out.first { $0.rule == .deadLogin && $0.title.contains("home") }
        XCTAssertTrue(home?.body.contains("swap-guard login 2") == true, home?.body ?? "no alert")
    }

    func testEndingActiveLoginGetsTheLoginFix() {
        let soon = "2026-11-27T00:00:00Z"   // 12 hours away
        let ending = alerts(scene(workStatus: "ok", workEnds: soon)).first { $0.rule == .loginEnding }
        XCTAssertNotNil(ending)
        XCTAssertTrue(ending!.body.contains("/login"), ending!.body)
        XCTAssertFalse(ending!.body.contains("swap-guard login"), ending!.body)
    }
}
