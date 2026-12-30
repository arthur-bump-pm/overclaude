import XCTest
import CryptoKit
@testable import OverclaudeCore

final class RestartTests: XCTestCase {
    private func run(_ lines: [String]) -> RestartProgress {
        var p = RestartProgress()
        for l in lines { if let e = RestartEvent.decode(Data(l.utf8)) { p.apply(e) } }
        return p
    }

    func testAFullRun() {
        var p = run([
            #"{"step":"check","state":"done","detail":"ok","check":{"host":"mini"}}"#,
            #"{"step":"password","state":"done","detail":"right"}"#,
            #"{"step":"restart","state":"done","detail":"sent"}"#,
            #"{"step":"wait","state":"done","detail":"back"}"#,
            #"{"step":"claude","state":"needs-user","detail":"locked","error":"keychain-locked","copy":"security unlock-keychain"}"#,
            #"{"step":"login","state":"needs-user","detail":"log in","open":"vnc://me@mini"}"#
        ])
        XCTAssertTrue(p.passwordAccepted && p.restartSent)
        XCTAssertEqual(p.steps.first { $0.id == "claude" }?.copy, "security unlock-keychain")
        XCTAssertEqual(p.steps.first { $0.id == "login" }?.open, "vnc://me@mini")
        XCTAssertNil(p.error, "a step that needs the user is not a failure")
        p.apply(RestartEvent.decode(Data(#"{"step":"summary","state":"done","detail":"x","back":["T3"],"missing":["Docker"]}"#.utf8))!)
        p.end()
        XCTAssertTrue(p.succeeded)
        XCTAssertNil(p.error)
        XCTAssertEqual(p.message(mac: "mini"), "mini was restarted. Back: T3. Not back yet: Docker. Please check what else has to be started again.")
    }

    func testWrongPasswordRestartsNothing() {
        var p = run([#"{"step":"check","state":"done","detail":"ok"}"#, #"{"step":"password","state":"failed","detail":"no","error":"wrong-password"}"#])
        p.end()
        XCTAssertEqual(p.error, "wrong-password")
        XCTAssertFalse(p.passwordAccepted || p.restartSent)
    }

    func testASilentEndIsNotLeftSpinning() {
        var before = run([#"{"step":"check","state":"running","detail":"…"}"#]); before.end()
        XCTAssertEqual(before.state("check"), .failed)
        XCTAssertTrue(before.steps[0].detail!.contains("Nothing was restarted"))
        var after = run([#"{"step":"restart","state":"done","detail":"x"}"#, #"{"step":"wait","state":"running","detail":"…"}"#]); after.end()
        XCTAssertTrue(after.steps[3].detail!.contains("told to restart"))
    }

    func testCheckWarnings() {
        let c = RestartCheck.decode(Data(#"{"host":"mini","ok":true,"busy":2,"onBattery":true,"backup":null,"ask":"Ready?"}"#.utf8))!
        XCTAssertEqual(c.warnings.count, 3)
        XCTAssertEqual(c.warnings[0], "2 Claude sessions are working there and will stop.")
        XCTAssertEqual(c.ask, "Ready?")
        XCTAssertEqual(RestartCheck(host: "m", ok: true, busy: 0, backup: "hub").warnings, [])
        XCTAssertNil(c.identity, "no key, no saved password")
        XCTAssertEqual(RestartCheck(host: "m", ok: true, user: "me", hostKey: "SHA256:a").identity, "me|SHA256:a")
    }

    func testSealedSecret() throws {
        let key = P256.KeyAgreement.PrivateKey()
        let secret = Data("p&a<s>\"한글".utf8)
        let s = try SealedSecret.seal(secret, to: key.publicKey, for: "me|SHA256:a")
        XCTAssertNil(s.box.range(of: secret))
        XCTAssertEqual(try s.open(for: "me|SHA256:a") { try key.sharedSecretFromKeyAgreement(with: $0) }, secret)
        XCTAssertThrowsError(try s.open(for: "me|SHA256:b") { try key.sharedSecretFromKeyAgreement(with: $0) }, "bound to its Mac")
        let other = P256.KeyAgreement.PrivateKey()
        XCTAssertThrowsError(try s.open(for: "me|SHA256:a") { try other.sharedSecretFromKeyAgreement(with: $0) }, "another key opens nothing")
    }
}
