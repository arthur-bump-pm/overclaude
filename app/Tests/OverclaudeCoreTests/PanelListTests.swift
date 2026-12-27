import XCTest
@testable import OverclaudeCore

final class PanelListTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func status(claude: [(String, Double)], codex: String = "", macs: String = "") throws -> FleetStatus {
        let c = claude.enumerated().map { i, a in
            #"{"alias":"\#(a.0)","email":"\#(a.0)@example.com","sevenDay":{"pct":\#(a.1),"resetsAt":\#(1_800_000_000 + 3600 * (10 - i))},"room":\#(100 - a.1)}"#
        }
        let m = macs.isEmpty ? #"{"name":"this Mac","self":true,"macName":"laptop","online":true,"activeAlias":"a","codexProfiles":[{"name":"primary","selected":true}]}"# : macs
        return try FleetStatus.decode(Data(#"{"macs":[\#(m)],"usage":[\#((c + (codex.isEmpty ? [] : [codex])).joined(separator: ","))]}"#.utf8))
    }

    /// Codex says why it stopped, in words: it was dropped as an unreadable true/false,
    /// so an account at its limit passed for one with room.
    func testCodexLimitReasonIsRead() throws {
        let s = try status(claude: [("a", 10)], codex: #"{"alias":"codex","kind":"codex","limitReached":"rate_limit_reached","windows":[{"pct":96,"label":"week"}],"room":4}"#)
        let u = try XCTUnwrap(s.usage(alias: "codex"))
        XCTAssertTrue(u.atLimit)
        XCTAssertEqual(Rules.room(u), 0)
        XCTAssertEqual(Rules.mood(u, in: s, now: now), .sleepy)
        XCTAssertFalse(PanelList.hasRoom(u))
        for raw in ["null", "false", #""""#] {
            let ok = try JSONDecoder().decode(UsageEntry.self, from: Data(#"{"alias":"codex","kind":"codex","limitReached":\#(raw)}"#.utf8))
            XCTAssertFalse(ok.atLimit, raw)
        }
    }

    func testCodexSeatsPerMac() throws {
        let macs = #"{"name":"this Mac","self":true,"macName":"laptop","online":true},{"name":"hub","online":true},{"name":"mini","online":true}"#
        let s = try status(claude: [("a", 10)], codex: #"{"alias":"codex","kind":"codex","windows":[{"pct":20,"label":"week"}],"codexOn":[{"mac":"this Mac","profile":"primary","active":false},{"mac":"hub","profile":"team","active":true,"usedAt":1799990000}]}"#, macs: macs)
        let u = try XCTUnwrap(s.usage(alias: "codex"))
        XCTAssertEqual(s.codexSeats(u).map(\.mac.displayName), ["laptop", "hub"])
        XCTAssertEqual(s.macsUsing(u).map(\.displayName), ["hub"], "in use where new sessions go to it")
        XCTAssertNil(s.codexAccount(on: s.allMacs[0]))
        XCTAssertEqual(s.codexAccount(on: s.allMacs[1])?.alias, "codex")
        // An older swap-guard sends no seats: the folder name decides.
        let old = try status(claude: [("a", 10)], codex: #"{"alias":"codex","kind":"codex","windows":[{"pct":20,"label":"week"}]}"#)
        XCTAssertEqual(old.codexAccount(on: old.allMacs[0])?.alias, "codex")
    }

    func testAFewAccountsAllHaveARow() throws {
        let s = try status(claude: [("a", 100), ("b", 100), ("c", 100), ("d", 5)])
        let g = try XCTUnwrap(PanelList.groups(s, fullAt: 97).first)
        XCTAssertEqual(g.rows.count, 4)
        XCTAssertTrue(g.folded.isEmpty)
        XCTAssertEqual(g.roomText, "1 of 4 has room")
    }

    func testManyAccountsFoldTheUsedUpOnes() throws {
        let list: [(String, Double)] = [("a", 100), ("b", 100), ("c", 98), ("d", 5), ("e", 50), ("f", 96), ("g", 10), ("h", 20), ("i", 30)]
        let s = try status(claude: list, codex: #"{"alias":"codex","kind":"codex","windows":[{"pct":100,"label":"week"}]}"#)
        let gs = PanelList.groups(s, fullAt: 97)
        XCTAssertEqual(gs.map(\.id), ["claude", "codex"])
        XCTAssertEqual(gs[0].folded.map(\.alias), ["c", "b"], "the first one back first")
        XCTAssertTrue(gs[0].rows.contains { $0.alias == "a" }, "the account a Mac is on keeps its row, used up or not")
        XCTAssertEqual(gs[0].rows.count, 7)
        XCTAssertEqual(gs[0].firstBack, Date(timeIntervalSince1970: 1_800_000_000 + 3600 * 8))
        XCTAssertEqual(gs[0].roomText, "5 of 9 have room", "96% is not room worth counting on")
        XCTAssertTrue(gs[1].folded.isEmpty, "one account is not worth a fold")
        XCTAssertEqual(PanelList.groups(s, fullAt: 97, open: ["claude"])[0].rows.count, 9)
    }

    func testOtherLimitAndWindowNames() throws {
        let cx = try JSONDecoder().decode(UsageEntry.self, from: Data(#"{"alias":"codex","kind":"codex","windows":[{"pct":0,"label":"5h"},{"pct":98,"label":"week"}]}"#.utf8))
        XCTAssertEqual(cx.usedPct, 98)
        XCTAssertEqual(cx.sideLabel, "5h 0%")
        let one = try JSONDecoder().decode(UsageEntry.self, from: Data(#"{"alias":"codex","kind":"codex","windows":[{"pct":98,"label":"week"}]}"#.utf8))
        XCTAssertNil(one.otherLimit)
        XCTAssertEqual(one.sideLabel, "Week")
    }

    func testShortDates() {
        var c = Calendar(identifier: .gregorian); c.timeZone = .current
        XCTAssertEqual(Fmt.short(nil, now: now), "–")
        XCTAssertEqual(Fmt.short(now, now: now, calendar: c).count, 5)
        XCTAssertEqual(Fmt.short(now + 3 * 86400, now: now, calendar: c).count, 9)
        XCTAssertFalse(Fmt.short(now + 9 * 86400, now: now, calendar: c).contains(":"))
    }
}
