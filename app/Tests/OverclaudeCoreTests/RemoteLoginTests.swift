import XCTest
@testable import OverclaudeCore

/// When the renew card offers "Sign in from this Mac" (swap-guard login --host).
final class RemoteLoginTests: XCTestCase {
    private func issue(thisMac: Bool = false, active: Bool = false, email: String? = "a@example.com",
                       host: String? = "studio", kit: String? = "1.16.0") -> Rules.LoginIssue {
        Rules.LoginIssue(mac: thisMac ? "this Mac" : "studio", isThisMac: thisMac, alias: "a", email: email, number: 2,
                         ends: nil, dead: true, active: active, host: host, kit: kit)
    }

    func testKitAtLeast() {
        XCTAssertTrue(Rules.kitAtLeast("1.16.0", "1.16.0"))
        XCTAssertTrue(Rules.kitAtLeast("1.16.2", "1.16.0"))
        XCTAssertTrue(Rules.kitAtLeast("1.16", "1.16.0"), "a missing patch level counts as 0")
        XCTAssertTrue(Rules.kitAtLeast("2.0.0", "1.16.0"))
        XCTAssertFalse(Rules.kitAtLeast("1.15.0", "1.16.0"))
        XCTAssertFalse(Rules.kitAtLeast("1.9.9", "1.16.0"), "compared as numbers, not text")
        XCTAssertFalse(Rules.kitAtLeast(nil, "1.16.0"))
        XCTAssertFalse(Rules.kitAtLeast("", "1.16.0"))
        XCTAssertFalse(Rules.kitAtLeast("dev", "1.16.0"))
    }

    func testSignInFromHere() {
        XCTAssertTrue(issue().canSignInFromHere, "another Mac's inactive login on 1.16")
        XCTAssertFalse(issue(thisMac: true, host: nil).canSignInFromHere, "this Mac's own login opens its browser anyway")
        XCTAssertFalse(issue(active: true).canSignInFromHere, "never the account that Mac is on (its token is in use)")
        XCTAssertFalse(issue(email: nil).canSignInFromHere, "needs the address to sign in as")
        XCTAssertFalse(issue(host: nil).canSignInFromHere)
        XCTAssertFalse(issue(kit: "1.15.0").canSignInFromHere, "an older kit there can't do it")
        XCTAssertTrue(issue(kit: "1.15.0").needsKitForSignIn, "and the card says to update it")
        XCTAssertFalse(issue().needsKitForSignIn)
        XCTAssertFalse(issue(active: true, kit: "1.15.0").needsKitForSignIn, "an update wouldn't help the account in use")
    }

    func testLoginIssuesCarryHostAndKit() throws {
        let json = """
        {"schema":2,"macs":[
          {"name":"this Mac","self":true,"online":true,"kit":"1.16.0","activeAlias":"r","accounts":[{"email":"r@example.com","alias":"r","active":true,"status":"ok"}]},
          {"name":"studio","online":true,"kit":"1.16.0","activeAlias":"r","accounts":[
            {"email":"r@example.com","alias":"r","number":1,"active":true,"status":"ok"},
            {"email":"a@example.com","alias":"a","number":2,"active":false,"status":"relogin_required"}]}],
         "usage":[{"alias":"r","email":"r@example.com","sevenDay":{"pct":50,"resetsAt":1900000000}},
                  {"alias":"a","email":"a@example.com","sevenDay":{"pct":10,"resetsAt":1900000000}}]}
        """
        let s = try FleetStatus.decode(Data(json.utf8))
        let issues = Rules.loginIssues(s, now: Date())
        let hub = try XCTUnwrap(issues.first { $0.alias == "a" })
        XCTAssertEqual(hub.host, "studio")
        XCTAssertEqual(hub.kit, "1.16.0")
        XCTAssertTrue(hub.canSignInFromHere)
    }
}
