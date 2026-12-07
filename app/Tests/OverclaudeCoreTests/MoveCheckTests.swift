import XCTest
@testable import OverclaudeCore

/// The check before a move (U36): one verdict → message mapping and one confirm state,
/// shared by the Accounts page's confirm card and the panel's confirm-in-place.
final class MoveCheckTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func fleet(laptopBusy: Int = 1, hubOnline: Bool = true, hubLogin: String = "ok", hubEnds: Double? = nil) throws -> FleetStatus {
        let t = Int(now.timeIntervalSince1970)
        let ends = hubEnds.map { ",\"loginExpiresAt\":\(t + Int($0))" } ?? ""
        let json = """
        {"checkedAt": \(t), "schema": 2,
         "usage": [
          {"alias":"work","email":"work@example.com","sevenDay":{"pct":84,"resetsAt":\(t + 86400),"willLastToReset":false},"room":16},
          {"alias":"personal","email":"personal@example.com","sevenDay":{"pct":95,"resetsAt":\(t + 7200),"willLastToReset":true},"room":5},
          {"alias":"spare","email":"spare@example.com","sevenDay":{"pct":99.4,"resetsAt":\(t + 3600),"willLastToReset":true},"room":1}
         ],
         "macs": [
          {"name":"this Mac","macName":"laptop","self":true,"online":true,"sessions":3,"busy":\(laptopBusy),"activeAlias":"work",
           "accounts":[{"email":"work@example.com","alias":"work","number":1,"active":true,"status":"ok"},
                       {"email":"personal@example.com","alias":"personal","number":2,"active":false,"status":"ok"}]},
          {"name":"hub","online":\(hubOnline),"sessions":1,"busy":0,"activeAlias":"work",
           "accounts":[{"email":"work@example.com","alias":"work","number":1,"active":true,"status":"ok"},
                       {"email":"personal@example.com","alias":"personal","number":2,"active":false,"status":"\(hubLogin)"\(ends)}]}
         ]}
        """
        return try FleetStatus.decode(Data(json.utf8))
    }

    func testVerdictTones() {
        XCTAssertEqual(MoveCheck.tone(nil), .checking)
        XCTAssertEqual(MoveCheck.tone("ok"), .ok)
        XCTAssertEqual(MoveCheck.tone("busy"), .warn)
        XCTAssertEqual(MoveCheck.tone("unknown"), .warn)
        for v in ["relogin-required", "login-ending", "unknown-target", "not-signed-in"] {
            XCTAssertEqual(MoveCheck.tone(v), .refused, v)
            XCTAssertTrue(MoveCheck.refuses(v), v)
        }
        XCTAssertFalse(MoveCheck.refuses("busy"))
        XCTAssertFalse(MoveCheck.refuses(nil))
    }

    // This Mac's preflight verdicts in the words both confirms show.
    func testPlainPreflightMessages() {
        XCTAssertTrue(MoveCheck.plain("ok", raw: nil, busy: 0).hasPrefix("Ready"))
        XCTAssertTrue(MoveCheck.plain("busy", raw: nil, busy: 1).contains("1 session is working"))
        XCTAssertTrue(MoveCheck.plain("busy", raw: nil, busy: 2).contains("2 sessions are working"))
        XCTAssertTrue(MoveCheck.plain("relogin-required", raw: nil, busy: 0).contains("needs a new login"))
        XCTAssertTrue(MoveCheck.plain("login-ending", raw: nil, busy: 0).contains("ends within hours"))
        XCTAssertEqual(MoveCheck.plain("unknown-target", raw: nil, busy: 0), "This account isn't signed in on this Mac.")
        // An unknown verdict keeps the tool's own words, else says it couldn't check.
        XCTAssertEqual(MoveCheck.plain("weird", raw: "from the tool", busy: 0), "from the tool")
        XCTAssertEqual(MoveCheck.plain(nil, raw: nil, busy: 0), MoveCheck.couldNotCheck)
    }

    // Another Mac: its last reading stands in for the check.
    func testRemotePreflight() throws {
        let personal = { (s: FleetStatus) in s.usage(alias: "personal")! }
        let hub = { (s: FleetStatus) in s.allMacs.first { $0.name == "hub" }! }
        var s = try fleet()
        XCTAssertEqual(MoveCheck.remote(hub(s), personal(s), now: now).verdict, "ok")
        s = try fleet(hubOnline: false)
        XCTAssertEqual(MoveCheck.remote(hub(s), personal(s), now: now).verdict, "unknown")
        s = try fleet(hubLogin: "relogin_required")
        XCTAssertEqual(MoveCheck.remote(hub(s), personal(s), now: now).verdict, "relogin-required")
        s = try fleet(hubEnds: -60)
        XCTAssertEqual(MoveCheck.remote(hub(s), personal(s), now: now).verdict, "relogin-required")
        s = try fleet(hubEnds: 3600)
        XCTAssertEqual(MoveCheck.remote(hub(s), personal(s), now: now).verdict, "login-ending")
        s = try fleet()
        XCTAssertEqual(MoveCheck.remote(hub(s), s.usage(alias: "spare")!, now: now).verdict, "not-signed-in")
    }

    // The confirm state: a request built from the fleet, and when it can be confirmed.
    func testRequestAndConfirmState() throws {
        let s = try fleet()
        let here = s.thisMac!
        var r = MoveRequest(origin: .panel, mac: here, to: s.usage(alias: "personal")!)
        XCTAssertEqual(r.origin, .panel)
        XCTAssertEqual(r.moveTarget, "local")
        XCTAssertTrue(r.isThisMac)
        XCTAssertEqual(r.from, "work")
        XCTAssertEqual(r.fromEmail, "work@example.com")
        XCTAssertEqual(r.to, "personal")
        XCTAssertEqual(r.sessions, 3)
        XCTAssertEqual(r.busy, 1)
        XCTAssertEqual(r.verb, "Switch")
        XCTAssertFalse(r.canConfirm, "not before the check is back")
        r.verdict = "busy"
        XCTAssertTrue(r.canConfirm, "busy warns but still lets the switch go ahead")
        r.running = true
        XCTAssertFalse(r.canConfirm, "never twice")
        r.running = false
        r.verdict = "login-ending"
        XCTAssertTrue(r.refused)
        XCTAssertFalse(r.canConfirm)

        let remote = MoveRequest(mac: s.allMacs.first { $0.name == "hub" }!, to: s.usage(alias: "personal")!)
        XCTAssertEqual(remote.origin, .dashboard)
        XCTAssertEqual(remote.moveTarget, "hub")
        XCTAssertEqual(remote.verb, "Move")
    }

    func testPanelPrompt() throws {
        let s = try fleet()
        let r = MoveRequest(origin: .panel, mac: s.thisMac!, to: s.usage(alias: "personal")!)
        XCTAssertEqual(MoveCheck.prompt(r).question, "Switch this Mac to personal?")
        XCTAssertEqual(MoveCheck.prompt(r).moves, "3 sessions move within ~30 s.")
        let one = MoveRequest(origin: .panel, mac: "hub", moveTarget: "hub", isThisMac: false, from: "work", fromEmail: nil,
                              to: "personal", toTitle: "personal", sessions: 1, busy: 0)
        XCTAssertEqual(MoveCheck.prompt(one).question, "Move hub to personal?")
        XCTAssertEqual(MoveCheck.prompt(one).moves, "1 session moves within ~30 s.")
        let none = MoveRequest(mac: "hub", moveTarget: "hub", isThisMac: false, from: nil, fromEmail: nil,
                               to: "personal", toTitle: "personal", sessions: 0, busy: 0)
        XCTAssertEqual(MoveCheck.prompt(none).moves, "No open sessions to move.")
    }

    func testWeekWarning() throws {
        let s = try fleet()
        XCTAssertNil(MoveCheck.weekWarning(s.usage(alias: "work")!, now: now))
        XCTAssertEqual(MoveCheck.weekWarning(s.usage(alias: "personal")!, now: now), "personal has used 95% of its week.")
        XCTAssertTrue(MoveCheck.weekWarning(s.usage(alias: "spare")!, now: now)?.contains("stop at the limit") == true)
    }
}
