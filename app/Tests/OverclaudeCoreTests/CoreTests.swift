import XCTest
@testable import OverclaudeCore

final class CoreTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c
    }()

    func date(_ s: String) -> Date { FlexDate.parse(s)! }

    // A failed `fleet status` is an error, never an empty fleet read just now.
    func testErrorAnswerIsNotAnEmptyFleet() {
        XCTAssertThrowsError(try FleetStatus.decode(Data(#"{"error":"fleet-status-failed"}"#.utf8))) { e in
            XCTAssertEqual("\(e)", "fleet-status-failed")
        }
        XCTAssertThrowsError(try FleetStatus.decode(Data("{}".utf8)))
        XCTAssertEqual(try FleetStatus.decode(Data(#"{"macs":[]}"#.utf8)).allMacs.count, 0)
    }

    // Data ages keep growing after the read (a failing refresh shows the old status).
    func testDataAgeGrowsSinceTheRead() throws {
        let s = try FleetStatus.decode(Data(#"{"checkedAt":1000,"macs":[{"name":"hub","online":true,"dataAgeSec":60},{"name":"x","online":false}]}"#.utf8))
        let read = s.checkedAt!.date
        XCTAssertEqual(s.allMacs[0].dataAge(now: read.addingTimeInterval(600), checkedAt: read), 660)
        XCTAssertEqual(s.allMacs[0].dataAge(now: read.addingTimeInterval(-5), checkedAt: read), 60)
        XCTAssertEqual(s.allMacs[0].dataAge(now: read, checkedAt: nil), 60)
        XCTAssertNil(s.allMacs[1].dataAge(now: read, checkedAt: read))
    }

    func fixture(_ name: String) throws -> Data {
        let url = Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "json")!
        return try Data(contentsOf: url)
    }

    // A scene: laptop and hub both on "personal", which runs out before reset;
    // "extra" has room. mini has a deferred swap and a dead login on "spare".
    func scene(now: Date, hubAge: Double = 30, hubOnline: Bool = true, deferredSince: Double? = nil) -> FleetStatus {
        let t = Int(now.timeIntervalSince1970)
        let json = """
        {"checkedAt": \(t), "schema": 2,
         "usage": [
          {"alias":"personal","email":"personal@example.com","sevenDay":{"pct":82.0,"resetsAt":"2026-11-28T15:00:00.706793+00:00","projectedExhaustionAt":"2026-11-27T05:06:38Z","willLastToReset":false},"fable":{"pct":36},"room":18,"activeOn":["this Mac","hub"]},
          {"alias":"extra","email":"extra@example.com","sevenDay":{"pct":14.0,"resetsAt":"2026-11-28T00:00:00Z","willLastToReset":true},"room":86,"activeOn":["mini"]},
          {"alias":"spare","email":"spare@example.com","sevenDay":{"pct":97.0,"resetsAt":\(t + 3600),"willLastToReset":true},"room":3,"activeOn":[]},
          {"alias":"codex","kind":"codex","windows":[{"pct":32,"resetsAt":\(t + 86400),"label":"week"}],"asOf":\(t),"room":68}
         ],
         "macs": [
          {"name":"this Mac","macName":"laptop","self":true,"online":true,"sessions":3,"busy":1,"activeAlias":"personal","dataAgeSec":10,"bestTarget":"extra",
           "accounts":[{"email":"personal@example.com","alias":"personal","number":2,"active":true,"status":"ok","loginExpiresAt":"2026-12-17T03:40:24Z"},
                       {"email":"extra@example.com","alias":"extra","number":3,"active":false,"status":"ok","loginExpiresAt":"2026-11-28T01:00:00Z"}],
           "sessionList":[{"sessionId":"a","cwd":"~/myproject","status":"busy","ctxPct":71}]},
          {"name":"hub","online":\(hubOnline),"sessions":1,"busy":1,"activeAlias":"personal","dataAgeSec":\(hubAge),"reportedAt":\(t - Int(hubAge)),"bestTarget":"extra",
           "accounts":[{"email":"personal@example.com","alias":"personal","number":1,"active":true,"status":"ok"},
                       {"email":"extra@example.com","alias":"extra","number":2,"active":false,"status":"ok"}]},
          {"name":"mini","online":true,"sessions":5,"busy":2,"activeAlias":"extra","dataAgeSec":60,"autoThreshold":97,
           "deferred": \(deferredSince.map { "{\"reason\":\"busy\",\"busySessions\":2,\"to\":\"extra\",\"since\":\"\(ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: $0)))\"}" } ?? "null"),
           "accounts":[{"email":"extra@example.com","alias":"extra","number":3,"active":true,"status":"ok"},
                       {"email":"spare@example.com","alias":"spare","number":4,"active":false,"status":"relogin_required"}]}
         ]}
        """
        return try! FleetStatus.decode(Data(json.utf8))
    }

    func testDatesInEveryShape() {
        XCTAssertEqual(FlexDate.parse("2026-12-02T09:00:00.893555+00:00")!.timeIntervalSince1970, 1796202000.893, accuracy: 0.01)
        XCTAssertEqual(FlexDate.parse("2026-12-03T21:44:07Z")!.timeIntervalSince1970, 1796334247, accuracy: 0.01)
        XCTAssertNil(FlexDate.parse("soon"))
    }

    func testRealFeedDecodes() throws {
        let s = try FleetStatus.decode(try fixture("fleet-real"))
        XCTAssertEqual(s.schema, 2)
        XCTAssertEqual(s.allMacs.count, 3)
        XCTAssertEqual(s.thisMac?.displayName, "laptop")
        XCTAssertEqual(s.codex.count, 1)
        XCTAssertGreaterThan(s.accounts.count, 2)
        XCTAssertNotNil(s.accounts.first?.sevenDay?.resetsAt)
        XCTAssertNotNil(s.allMacs[1].sessionList?.first?.ctxPct)
    }

    func testOneOddFieldDoesNotDropTheRest() throws {
        let s = try FleetStatus.decode(Data(#"{"macs":[{"name":"x","online":"yes","sessions":2}],"usage":[{"alias":"a","room":"lots"}]}"#.utf8))
        XCTAssertEqual(s.allMacs.first?.sessions, 2)
        XCTAssertNil(s.allMacs.first?.online)
        XCTAssertNil(s.usage?.first?.room)
    }

    func testSuggestionUsesEachMacsOwnBestTarget() {
        let now = date("2026-11-26T05:00:00Z")
        let s = scene(now: now)
        let sug = Rules.suggestion(s, now: now)
        XCTAssertEqual(sug?.to, "extra")
        XCTAssertEqual(sug?.from, "personal")
        XCTAssertTrue(["local", "hub"].contains(sug?.moveTarget ?? ""))
        XCTAssertNil(Rules.suggestion(scene(now: now).withoutBestTargets(), now: now))
    }

    func testRoomAndMood() {
        let now = date("2026-11-26T05:00:00Z")
        let s = scene(now: now)
        XCTAssertEqual(Rules.room(s.usage(alias: "codex")!), 68)
        XCTAssertEqual(Rules.mood(s.usage(alias: "personal")!, in: s, now: now), .worried)
        XCTAssertEqual(Rules.mood(s.usage(alias: "spare")!, in: s, now: now), .worried) // dead on mini
        XCTAssertEqual(Rules.sortedAccounts(s).map(\.alias), ["extra", "personal", "codex", "spare"])
    }

    func testAdviceAndLoginIssues() {
        let now = date("2026-11-26T05:00:00Z")
        let s = scene(now: now)
        // laptop's account runs out before its reset: move, to the same account the suggestion names.
        let a = Rules.advice(s, now: now)
        XCTAssertEqual(a?.kind, .move)
        XCTAssertEqual(a?.alias, "extra")
        XCTAssertEqual(a?.left, 86)
        // Dead first (spare on mini), then the soonest end: extra's login on laptop, not on mini
        // (where extra is in use and its login has no end).
        let issues = Rules.loginIssues(s, now: now)
        XCTAssertEqual(issues.map(\.mac), ["mini", "laptop"])
        XCTAssertEqual(issues.map(\.alias), ["spare", "extra"])
        XCTAssertTrue(issues[0].dead)
        XCTAssertFalse(issues[1].dead)
        XCTAssertFalse(issues[1].active)
        XCTAssertTrue(issues[1].isThisMac)
        XCTAssertEqual(Rules.loginEnds("extra@example.com", in: s)?.mac, "laptop")
        // No target known for this Mac: nothing to move to, so it uses this one to the
        // end (it still has room; instant swap moves on when it runs out).
        XCTAssertEqual(Rules.advice(s.withoutBestTargets(), now: now)?.kind, .stay)
        XCTAssertEqual(Rules.advice(s.withoutBestTargets(), now: now)?.alias, "personal")
        // An account with room that lasts: stay.
        let calm = try! FleetStatus.decode(Data(#"{"usage":[{"alias":"a","email":"a@example.com","sevenDay":{"pct":20,"resetsAt":"2026-12-09T00:00:00Z","willLastToReset":true},"room":80}],"macs":[{"name":"this Mac","self":true,"online":true,"activeAlias":"a","accounts":[{"email":"a@example.com","alias":"a","active":true,"status":"ok","loginExpiresAt":"2026-12-17T00:00:00Z"}]}]}"#.utf8))
        XCTAssertEqual(Rules.advice(calm, now: now)?.kind, .stay)
        XCTAssertEqual(Rules.advice(calm, now: now)?.left, 80)
        XCTAssertTrue(Rules.loginIssues(calm, now: now).isEmpty)
    }

    func testCrewAssignment() {
        let a = Crew.assign(aliases: ["w", "p", "x"], codexAliases: ["codex"], saved: ["p": .kapi])
        XCTAssertEqual(a["p"], .kapi)
        XCTAssertEqual(a["codex"], .puck)
        XCTAssertEqual(a["w"], .pip)
        XCTAssertEqual(a["x"], .nibbi)
    }

    func testUniqueCharactersAcrossBothProvidersAndOverflow() throws {
        let aliases = ["one","two","three","four"]
        let codex = ["codex-team","codex"]
        let first = Crew.assign(aliases: aliases, codexAliases: codex, saved: ["codex": .puck, "codex-team": .puck])
        XCTAssertEqual(first["codex"], .puck)
        XCTAssertEqual(first["codex-team"], .mochi)
        let more = Crew.assign(aliases: aliases, codexAliases: codex + ["codex-new","codex-next"], saved: first)
        XCTAssertEqual(Set(more.values).count, 8)
        let restored = try JSONDecoder().decode([String: OverclaudeCore.Character].self, from: JSONEncoder().encode(more))
        XCTAssertEqual(restored, more)
        XCTAssertEqual(try JSONDecoder().decode(OverclaudeCore.Character.self, from: Data(#""puck""#.utf8)), .puck)
    }

    func testGrokCharacterIsDistinctAndCanBeCustomized() {
        let crew = Crew.assign(aliases: [], codexAliases: [], grokAliases: ["grok", "grok-second"], saved: [:])
        XCTAssertEqual(crew["grok"], .nova)
        XCTAssertNotEqual(crew["grok-second"], .nova)
        let customized = Crew.assign(aliases: [], codexAliases: ["codex"], grokAliases: ["grok"], saved: ["grok": .mochi])
        XCTAssertEqual(customized["grok"], .mochi)
        XCTAssertEqual(customized["codex"], .puck)
    }

    func testQuietHoursAndWrap() {
        var st = AlertSettings()
        XCTAssertTrue(st.isQuiet(date("2026-11-26T19:30:00Z"), calendar: cal))   // 04:30 KST
        XCTAssertFalse(st.isQuiet(date("2026-11-26T00:30:00Z"), calendar: cal))  // 09:30 KST
        st.quietStart = 23 * 60; st.quietEnd = 7 * 60
        XCTAssertTrue(st.isQuiet(date("2026-11-26T15:30:00Z"), calendar: cal))   // 00:30 KST
    }

    func testAlertsDaytime() {
        let t0 = date("2026-11-26T05:00:00Z") // 14:00 KST
        var state = AlertState()
        let set = AlertSettings()
        // First poll: the dead login (not active there -> shown, daytime) and the login ending soon.
        var out = AlertEngine.evaluate(scene(now: t0), now: t0, settings: set, state: &state, awakeSince: t0, calendar: cal)
        XCTAssertEqual(Set(out.map(\.rule)), [.deadLogin, .loginEnding])
        XCTAssertFalse(out.contains { $0.rule == .twoMacs }, "two-Macs waits 10 minutes")
        // Same poll again: nothing new.
        out = AlertEngine.evaluate(scene(now: t0), now: t0 + 60, settings: set, state: &state, awakeSince: t0, calendar: cal)
        XCTAssertTrue(out.isEmpty)
        // 10 minutes later: two Macs on "personal", with a Move to extra.
        let t1 = t0 + 11 * 60
        out = AlertEngine.evaluate(scene(now: t1), now: t1, settings: set, state: &state, awakeSince: t0, calendar: cal)
        XCTAssertEqual(out.map(\.rule), [.twoMacs])
        XCTAssertEqual(out.first?.action, .move(macTarget: "hub", mac: "hub", to: "extra", expect: "personal@example.com"))
        // Deferred swap for 17 min.
        let t2 = t1 + 60
        out = AlertEngine.evaluate(scene(now: t2, deferredSince: (t2 - 17 * 60).timeIntervalSince1970), now: t2, settings: set, state: &state, awakeSince: t0, calendar: cal)
        XCTAssertEqual(out.map(\.rule), [.swapWaiting])
        XCTAssertTrue(out[0].title.contains("17 min"))
    }

    func testMacStopped() {
        let t0 = date("2026-11-26T05:00:00Z")
        var state = AlertState()
        let set = AlertSettings()
        _ = AlertEngine.evaluate(scene(now: t0), now: t0, settings: set, state: &state, awakeSince: t0 - 3600, calendar: cal)
        // An old self-report alone is not an outage.
        var out = AlertEngine.evaluate(scene(now: t0, hubAge: 5000), now: t0 + 60, settings: set, state: &state, awakeSince: t0 - 3600, calendar: cal)
        XCTAssertFalse(out.contains { $0.rule == .macStopped })
        // Offline: not before 15 minutes of failed reads.
        out = AlertEngine.evaluate(scene(now: t0, hubOnline: false), now: t0 + 120, settings: set, state: &state, awakeSince: t0 - 3600, calendar: cal)
        XCTAssertFalse(out.contains { $0.rule == .macStopped })
        let t1 = t0 + 120 + 16 * 60
        // Right after a wake: not reported yet.
        out = AlertEngine.evaluate(scene(now: t1, hubOnline: false), now: t1, settings: set, state: &state, awakeSince: t1 - 60, calendar: cal)
        XCTAssertFalse(out.contains { $0.rule == .macStopped })
        out = AlertEngine.evaluate(scene(now: t1, hubOnline: false), now: t1 + 60, settings: set, state: &state, awakeSince: t0 - 3600, calendar: cal)
        XCTAssertEqual(out.filter { $0.rule == .macStopped }.count, 1)
        // Once per outage.
        out = AlertEngine.evaluate(scene(now: t1, hubOnline: false), now: t1 + 180, settings: set, state: &state, awakeSince: t0 - 3600, calendar: cal)
        XCTAssertFalse(out.contains { $0.rule == .macStopped })
    }

    func testQuietHoursHoldThenSummary() {
        let night = date("2026-11-26T19:00:00Z")   // 04:00 KST on the 27th
        var state = AlertState()
        let set = AlertSettings()
        var out = AlertEngine.evaluate(scene(now: night), now: night, settings: set, state: &state, awakeSince: night, calendar: cal)
        // The dead login is not the active account there and the ending one is held: nothing shows.
        XCTAssertTrue(out.isEmpty)
        XCTAssertEqual(state.held.count, 2)
        // A stopped Mac comes through quiet hours.
        _ = AlertEngine.evaluate(scene(now: night, hubOnline: false), now: night + 60, settings: set, state: &state, awakeSince: night - 3600, calendar: cal)
        let n2 = night + 20 * 60
        out = AlertEngine.evaluate(scene(now: n2, hubOnline: false), now: n2, settings: set, state: &state, awakeSince: night - 3600, calendar: cal)
        XCTAssertEqual(out.map(\.rule), [.macStopped])
        // No summary before 10:00.
        XCTAssertNil(AlertEngine.summary(scene(now: n2), now: n2, settings: set, state: &state, overnightSwaps: [], calendar: cal))
        let ten = date("2026-11-27T01:05:00Z")   // 10:05 KST
        let sum = AlertEngine.summary(scene(now: ten), now: ten, settings: set, state: &state, overnightSwaps: ["mini personal → extra 05:38"], calendar: cal)
        XCTAssertEqual(sum?.title, "Use extra first, only 14% used")
        XCTAssertTrue(sum?.body.contains("2 held") ?? false, sum?.body ?? "") // dead + ending (hub went offline, so no two-Macs)
        XCTAssertTrue(state.held.isEmpty)
        XCTAssertNil(AlertEngine.summary(scene(now: ten), now: ten + 3600, settings: set, state: &state, overnightSwaps: [], calendar: cal), "one a day")
    }

    func testThisMacOfflineIsNotEveryMacStopped() {
        // Both remote Macs drop at once (this Mac lost its network): no "stopped".
        let t0 = date("2026-11-26T05:00:00Z")
        var state = AlertState()
        let set = AlertSettings()
        _ = AlertEngine.evaluate(scene(now: t0), now: t0, settings: set, state: &state, awakeSince: t0 - 3600, calendar: cal)
        func allDown(_ now: Date) -> FleetStatus {
            var s = scene(now: now, hubOnline: false)
            s.macs = s.macs?.map { var m = $0; if !m.isThisMac { m.online = false }; return m }
            return s
        }
        _ = AlertEngine.evaluate(allDown(t0), now: t0 + 60, settings: set, state: &state, awakeSince: t0 - 3600, calendar: cal)
        let out = AlertEngine.evaluate(allDown(t0), now: t0 + 20 * 60, settings: set, state: &state, awakeSince: t0 - 3600, calendar: cal)
        XCTAssertFalse(out.contains { $0.rule == .macStopped })
    }

    func testTwoMacsOncePerReset() {
        let t0 = date("2026-11-26T05:00:00Z")
        var state = AlertState()
        let set = AlertSettings()
        _ = AlertEngine.evaluate(scene(now: t0), now: t0, settings: set, state: &state, awakeSince: t0, calendar: cal)
        var n = 0
        for i in 1...6 {
            let t = t0 + Double(i) * 600
            n += AlertEngine.evaluate(scene(now: t), now: t, settings: set, state: &state, awakeSince: t0, calendar: cal).filter { $0.rule == .twoMacs }.count
        }
        XCTAssertEqual(n, 1)
    }

    func testHeldComeOutWhenSummaryOff() {
        let night = date("2026-11-26T19:00:00Z")   // 04:00 KST
        var state = AlertState()
        var set = AlertSettings(); set.summaryEnabled = false
        XCTAssertTrue(AlertEngine.evaluate(scene(now: night), now: night, settings: set, state: &state, awakeSince: night, calendar: cal).isEmpty)
        let morning = date("2026-11-27T00:30:00Z")  // 09:30 KST
        let out = AlertEngine.evaluate(scene(now: night), now: morning, settings: set, state: &state, awakeSince: night, calendar: cal)
        XCTAssertGreaterThanOrEqual(out.count, 2)
        XCTAssertTrue(state.held.isEmpty)
    }

    func testCustomSummaryTimeAndCodex() {
        var set = AlertSettings(); set.summaryAt = 8 * 60   // inside quiet hours: still sent at 08:00
        var state = AlertState()
        let t = date("2026-11-26T23:10:00Z")  // 08:10 KST on the 27th
        XCTAssertTrue(AlertEngine.summaryDue(now: t, settings: set, state: state, calendar: cal))
        let sum = AlertEngine.summary(scene(now: t), now: t, settings: set, state: &state, overnightSwaps: [], calendar: cal)
        XCTAssertNotNil(sum)
        // Codex follows Claude's rule: a line only when it resets today.
        XCTAssertFalse(sum?.body.contains("codex: 32% used") ?? true, sum?.body ?? "")
        XCTAssertTrue(sum?.body.contains("spare resets today 09:10") ?? false, sum?.body ?? "")
        XCTAssertFalse(AlertEngine.summaryDue(now: t + 60, settings: set, state: state, calendar: cal))
    }

    func testAlertsOff() {
        var st = AlertSettings(); st.enabled = false
        var state = AlertState()
        let t0 = date("2026-11-26T05:00:00Z")
        XCTAssertTrue(AlertEngine.evaluate(scene(now: t0), now: t0, settings: st, state: &state, awakeSince: t0, calendar: cal).isEmpty)
    }

    func testStatePersists() throws {
        var state = AlertState()
        let t0 = date("2026-11-26T05:00:00Z")
        _ = AlertEngine.evaluate(scene(now: t0), now: t0, settings: AlertSettings(), state: &state, awakeSince: t0, calendar: cal)
        let back = try JSONDecoder().decode(AlertState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(back, state)
    }

    func testHistorySeriesSwapsAndGrid() throws {
        let json = """
        [{"ts":"2026-11-26T02:00:00Z","mac":"laptop","acct":"work","w":40,"busy":1},
         {"ts":"2026-11-26T02:00:20Z","mac":"hub","acct":"work","w":41,"busy":2},
         {"ts":"2026-11-26T03:00:00Z","mac":"laptop","acct":"work","w":45,"busy":0},
         {"ts":"2026-11-26T03:00:00Z","mac":"laptop","acct":"extra","w":10,"busy":0},
         {"ts":"2026-11-26T04:00:00Z","mac":"laptop","ev":"swap","from":"work","to":"extra","by":"panel"},
         {"ts":"bad","mac":"laptop","acct":"work","w":"x"}]
        """
        let h = try History.decode(Data(json.utf8))
        let s = h.series(alias: "work", since: date("2026-11-25T00:00:00Z"))
        XCTAssertEqual(s.map(\.pct), [41, 45])          // two Macs at one time → one point
        XCTAssertEqual(h.swaps(since: date("2026-11-26T00:00:00Z")).first?.to, "extra")
        XCTAssertTrue(h.swaps(since: date("2026-11-27T00:00:00Z")).isEmpty)
        let g = h.busyGrid(since: date("2026-11-25T00:00:00Z"), calendar: cal)
        // 26 Nov 2026 is a Thursday (index 3); 02:00Z = 11:00 in Seoul.
        XCTAssertEqual(g[3][11], 1.5)
        XCTAssertNil(g[0][0])
    }

    func testInsightsDecodeAndHourGrid() throws {
        let json = #"{"days":7,"totalUsd":30,"macs":[{"name":"a","answered":false,"readAt":100,"usd":30}],"hours":[{"mac":"a","cells":[{"k":0,"usd":10},{"k":97,"usd":20}]}],"sessions":[{"mac":"a","session":"abcdef123","folder":"~/x/proj","title":"","usd":30}]}"#
        let ins = try Insights.decode(Data(json.utf8))
        let g = ins.hourGrid(mac: nil)
        XCTAssertEqual(g[3][0], 10)        // hour 0 of the epoch week is Thursday 00:00
        XCTAssertEqual(g[0][1], 20)        // 97 h later: Monday 01:00
        XCTAssertEqual(ins.hourGrid(mac: "b")[3][0], 0)
        XCTAssertEqual(ins.sessions?.first?.name, "proj")
        XCTAssertEqual(ins.macs?.first?.answered, false)
        XCTAssertEqual(ins.macs?.first?.readAt, 100)
    }

    func testWeeklyReadingRequiresAnUnambiguousWeeklyPool() {
        XCTAssertEqual(GrokWeeklyReading.percent(in: "Weekly usage limit\n23.5% used\nResets tomorrow"), 23.5)
        XCTAssertEqual(GrokWeeklyReading.percent(in: "Weekly allowance: 82% remaining"), 18)
        XCTAssertEqual(GrokWeeklyReading.percent(in: "Weekly usage limit\n0%"), 0)
        XCTAssertNil(GrokWeeklyReading.percent(in: "Monthly spending\n40% used"))
        XCTAssertNil(GrokWeeklyReading.percent(in: "Weekly usage limit\nGrok Bot 18%"))
        XCTAssertNil(GrokWeeklyReading.percent(in: "Weekly usage: 10% used\nWeekly usage: 81% used"))
        XCTAssertNil(GrokWeeklyReading.percent(in: "Weekly usage: 120%"))
    }

    func testAccountPlanLabels() throws {
        for (raw, expected) in [
            ("default_claude_max_20x", "Max 20×"), ("claude_max", "Max"),
            ("default_claude_pro", "Pro"), ("prolite", "Pro Lite"), ("plus", "Plus"),
            ("Ultra", "Ultra"), ("", "Plan unknown")
        ] {
            let data = try JSONSerialization.data(withJSONObject: ["alias":"account", "plan":raw])
            XCTAssertEqual(try JSONDecoder().decode(UsageEntry.self, from: data).planLabel, expected)
        }
    }

    func testCodexActivityBreakdownsUseLoggedTokensAndDistinctHours() throws {
        let data = Data(#"""
        {"days":7,"codexActivity":[
            {"account":"primary","mac":"laptop","session":"s1","folder":"~","h":0,"tokens":100},
            {"account":"primary","mac":"laptop","session":"s2","folder":"~/project","h":0,"tokens":50},
            {"account":"codex-team","mac":"desktop","session":"s3","folder":"~/project","h":86400,"tokens":20}]}
        """#.utf8)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let summary = CodexActivitySummary(try Insights.decode(data).codexActivity ?? [], calendar: utc)
        XCTAssertEqual(summary.tokens, 170)
        XCTAssertEqual(summary.days.map { $0.byMac.values.reduce(0, +) }, [150,20])
        XCTAssertEqual(summary.sessions.map(\.tokens), [100,50,20])
        XCTAssertEqual(summary.hours["laptop"]?["codex"]?.count, 1)
        XCTAssertEqual(summary.hourGrid(mac: nil)[3][0], 150)
        XCTAssertEqual(summary.hourGrid(mac: "desktop")[4][0], 20)
        XCTAssertEqual(summary.names["codex-codex-team"], "codex-team")
    }

    func testWeeklyChartCombinesClaudeAndCodex() throws {
        let data = Data(#"""
        {"days":7,"accounts":[{"alias":"work","series":[{"t":1,"w":31}]}],
         "codexQuota":[{"account":"primary","minutes":10080,"t":2,"pct":64},
                       {"account":"primary","minutes":300,"t":3,"pct":81},
                       {"account":"primary","minutes":10080,"t":4,"pct":2},
                       {"account":"codex-team","minutes":10080,"t":5,"pct":0}],
         "grokQuota":[{"account":"primary","t":6,"pct":72}]}
        """#.utf8)
        let history = try Insights.decode(data)
        let weekly = history.weeklyAccounts
        // One line per account, like Claude: the 5h window is left out when a week exists.
        XCTAssertEqual(weekly.map(\.alias), ["work", "codex-codex-team", "codex", "grok"])
        XCTAssertEqual(weekly[1].chartName, "codex-team")
        let entry = try JSONDecoder().decode(UsageEntry.self, from: Data(#"{"alias":"codex-codex-team","kind":"codex"}"#.utf8))
        XCTAssertEqual(entry.displayName, "codex-team")
        XCTAssertEqual(weekly[2].series?.compactMap(\.w), [64, 2])
        XCTAssertEqual(weekly.last?.chartAccount, "grok")
        XCTAssertEqual(weekly.last?.series?.compactMap(\.w), [72])
        XCTAssertEqual(history.accounts?.count, 1)
    }

    func testUnifiedActivityAcrossProviders() throws {
        let data = Data(#"""
        {"days":7,"claudeActivity":[{"account":"work","mac":"laptop","session":"c1","folder":"~/p","title":"Build","h":0,"usd":5}],
         "codexActivity":[{"account":"primary","mac":"laptop","session":"x1","folder":"~/p","h":0,"tokens":40},
                          {"account":"primary","mac":"laptop","session":"x1","folder":"~/p","h":3600,"tokens":60}]}
        """#.utf8)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let activity = ActivitySummary(try Insights.decode(data), calendar: utc)
        XCTAssertEqual(activity.total, 3)
        XCTAssertEqual(activity.days.first?.byAccount["work"], 1)
        XCTAssertEqual(activity.days.first?.byAccount["codex"], 2)
        XCTAssertEqual(activity.hours["laptop"]?["codex"], 2)
        XCTAssertEqual(activity.grid[3][0], 2)
        XCTAssertEqual(activity.sessions.first?.tokens, 100)
        XCTAssertEqual(activity.sessions.last?.usd, 5)
    }

    func testHistoryFilterNarrowsEveryCount() throws {
        let data = Data(#"""
        {"days":7,"claudeActivity":[
          {"account":"work","mac":"laptop","session":"c1","folder":"~/p","title":"Build","h":0,"usd":5,"tokens":10,"models":{"opus":4,"fable":1}},
          {"account":"work","mac":"hub","session":"c2","folder":"~/q","title":"","h":7200,"usd":3},
          {"account":"home","mac":"laptop","session":"c3","folder":"~/p","title":"","h":90000,"usd":2,"models":{"sonnet":2}}],
         "codexActivity":[{"account":"primary","mac":"laptop","session":"x1","folder":"~/p","h":3600,"tokens":40,"usd":1.5}],
         "swaps":[{"t":100,"mac":"laptop","from":"work","to":"home"},{"t":95000,"mac":"hub","from":"home","to":"work"}]}
        """#.utf8)
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let ins = try Insights.decode(data)
        let all = ActivitySummary(ins, calendar: utc)
        XCTAssertEqual(all.total, 4)
        XCTAssertEqual(all.usd, 11.5, accuracy: 0.001)
        XCTAssertEqual(all.days.first?.models["codex"], 1.5)
        XCTAssertEqual(all.days.first?.models["opus"], 4)
        XCTAssertEqual(all.sessions.first { $0.id.hasSuffix("c1") }?.models["fable"], 1)
        // An old Mac without the model split: the hour still counts, with no models.
        XCTAssertEqual(all.sessions.first { $0.id.hasSuffix("c2") }?.models.isEmpty, true)

        var f = HistoryFilter()
        f.pick(account: "work", add: false)
        XCTAssertEqual(f.accounts, ["work"])
        f.pick(account: "codex", add: true)
        XCTAssertEqual(f.accounts, ["work", "codex"])
        f.pick(account: "codex", add: true)
        f.pick(account: "work", add: false)     // clicking the only one again shows all
        XCTAssertTrue(f.isEmpty)

        let work = ActivitySummary(ins, filter: HistoryFilter(accounts: ["work"]), calendar: utc)
        XCTAssertEqual(work.total, 2)
        XCTAssertEqual(work.accountUsd["work"], 8)
        let laptopDay1 = ActivitySummary(ins, filter: HistoryFilter(to: Date(timeIntervalSince1970: 86_400), macs: ["laptop"]), calendar: utc)
        XCTAssertEqual(laptopDay1.total, 2)
        XCTAssertEqual(Set(laptopDay1.accountHours.keys), ["work", "codex"])
        let early = ActivitySummary(ins, filter: HistoryFilter(hours: 0..<2), calendar: utc)
        XCTAssertEqual(early.total, 3)          // 00:00 work, 01:00 codex, the next day's 01:00; 02:00 out
        let thursday = ActivitySummary(ins, filter: HistoryFilter(weekday: 3), calendar: utc)
        XCTAssertEqual(thursday.total, 3)       // 1 Jan 1970 was a Thursday
        XCTAssertEqual(ins.swaps(matching: HistoryFilter(macs: ["hub"]), calendar: utc).count, 1)
        XCTAssertEqual(ins.swaps(matching: HistoryFilter(accounts: ["home"]), calendar: utc).count, 2)
        XCTAssertEqual(ins.swaps(matching: HistoryFilter(from: Date(timeIntervalSince1970: 1_000)), calendar: utc).count, 1)
    }

    func testQuotaStatsAndFindings() throws {
        let h = 3600.0, week = 7 * 86_400.0
        // "busy": fills up and sits full for 10 h, resets (reset date moves on) from 100%.
        // "idle": resets at 6% (a fall under 10 points, still a reset: the date moved on).
        // A Codex line (no reset date): a fall of 10 or more counts as its reset.
        let json = """
        {"days":7,
         "accounts":[
          {"alias":"busy","series":[{"t":0,"w":60,"r":\(week)},{"t":\(h),"w":99,"r":\(week)},{"t":\(6 * h),"w":100,"r":\(week)},
                                     {"t":\(11 * h),"w":2,"r":\(2 * week)},{"t":\(12 * h),"w":30,"r":\(2 * week)}]},
          {"alias":"idle","series":[{"t":0,"w":2,"r":\(week)},{"t":\(5 * h),"w":6,"r":\(week)},{"t":\(6 * h),"w":0,"r":\(2 * week)},{"t":\(8 * h),"w":0,"r":\(2 * week)}]}],
         "codexQuota":[{"account":"primary","minutes":10080,"t":0,"pct":40},{"account":"primary","minutes":10080,"t":\(4 * h),"pct":70},
                       {"account":"primary","minutes":10080,"t":\(5 * h),"pct":5},{"account":"primary","minutes":300,"t":\(5 * h),"pct":90}],
         "claudeActivity":[]}
        """
        let ins = try Insights.decode(Data(json.utf8))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let stats = QuotaStats.compute(ins.weeklyAccounts, from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 20 * h),
                                       cap: 99, usd: { k, _, _ in ["busy": 400, "idle": 10, "codex": 30][k] }, calendar: utc)
        XCTAssertEqual(stats.map(\.id), ["busy", "idle", "codex"])      // the 5-hour window is left out
        let busy = stats[0], idle = stats[1], codex = stats[2]
        XCTAssertEqual(busy.resets.map(\.left), [0])
        // 1 h → 6 h full to full (5 h), then the next reading is the reset: an hour at most.
        XCTAssertEqual(busy.cappedSeconds, 6 * h)
        XCTAssertEqual(busy.cappedDays, 1)
        XCTAssertEqual(busy.usedPct, 40 + 30)                           // 60→99→100, then 2 and 30 after the reset (2 + 28)
        XCTAssertEqual(busy.perPct ?? 0, 400 / 70, accuracy: 0.001)
        XCTAssertEqual(idle.resets.map(\.left), [94])
        XCTAssertNil(idle.perPct)                                       // under 5% used: too little to say
        XCTAssertEqual(codex.resets.map(\.left), [30])
        XCTAssertEqual(codex.latest, 5)

        var activity = ActivitySummary(ins, calendar: utc)
        for h in 13..<18 { activity.grid[1][h] = 4 }
        activity.grid[4][2] = 2
        let findings = HistoryFinding.compute(quota: stats, activity: activity, days: 7)
        XCTAssertEqual(findings.map(\.id), ["full", "unused", "value", "hours"])
        XCTAssertEqual(findings[0].title, "busy was used up in the last day")   // readings cover one day
        XCTAssertEqual(findings[0].focus, .account("busy"))
        XCTAssertTrue(findings[0].detail.contains("idle is at 0% now"))
        XCTAssertEqual(findings[1].title, "idle left 94% unused at its last reset")
        XCTAssertEqual(findings[2].focus, .account("busy"))
        XCTAssertEqual(findings[2].title, "busy has the highest recorded API value per 1% of its week")
        XCTAssertEqual(findings[3].title, "Most work happens 13–18h")
        XCTAssertEqual(findings[3].focus, .hours(13..<18))
        XCTAssertTrue(findings[3].detail.hasSuffix("busiest on Tue and Fri."))
        // Claude work is never pointed at a Codex account, however empty.
        let noIdle = HistoryFinding.compute(quota: stats.filter { $0.id != "idle" }, activity: activity, days: 7)
        XCTAssertFalse(noIdle[0].detail.contains("codex"))
        // A stretch that starts mid-day: that day doesn't count, so it never says 8 of 7.
        let late = QuotaStats.compute(ins.weeklyAccounts, from: Date(timeIntervalSince1970: 2 * h), to: Date(timeIntervalSince1970: 20 * h), calendar: utc)
        XCTAssertEqual(late[0].cappedDays, 0)
        XCTAssertEqual(late[0].cappedSeconds, 5 * h)
        // Readings that start mid-range: value and days count from the first reading.
        var spans: [String: (Date, Date)] = [:]
        let midRange = try Insights.decode(Data(#"{"days":7,"accounts":[{"alias":"a","series":[{"t":180000,"w":99,"r":900000},{"t":183600,"w":99,"r":900000}]}]}"#.utf8))
        let m = QuotaStats.compute(midRange.weeklyAccounts, from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 4 * 86_400), cap: 99,
                                   usd: { k, a, b in spans[k] = (a, b); return 1 }, calendar: utc)
        XCTAssertEqual(spans["a"]?.0, Date(timeIntervalSince1970: 180000))
        XCTAssertEqual(m[0].daysCovered, 2)       // from 3 Jan 02:00 to the end of 4 Jan
        let ins2 = try Insights.decode(Data(#"{"days":7,"claudeActivity":[{"account":"a","mac":"m","session":"s","folder":"","title":"","h":0,"usd":2},{"account":"a","mac":"m","session":"s","folder":"","title":"","h":7200,"usd":3}],"codexActivity":[{"account":"primary","mac":"m","session":"x","folder":"","h":0,"tokens":5,"usd":4}]}"#.utf8))
        XCTAssertEqual(ins2.usd(account: "a", filter: HistoryFilter(from: Date(timeIntervalSince1970: 3600)), calendar: utc), 3)
        XCTAssertEqual(ins2.usd(account: "codex", filter: HistoryFilter(), calendar: utc), 4)
        // Nothing stands out: no findings at all.
        XCTAssertTrue(HistoryFinding.compute(quota: [], activity: ActivitySummary(ins, calendar: utc), days: 7).isEmpty)
    }

    func testWeekDropsWeeklyVersusEarly() throws {
        let json = #"{"days":7,"accounts":[{"alias":"a","series":[{"t":0,"w":80,"r":1000000},{"t":3600,"w":86,"r":1000000},{"t":7200,"w":42,"r":1000050},{"t":10800,"w":95,"r":1000050},{"t":14400,"w":3,"r":1604800}]}]}"#
        let ins = try Insights.decode(Data(json.utf8))
        let d = Insights.drops(ins.accounts?.first?.series ?? [])
        XCTAssertEqual(d.count, 2)
        XCTAssertEqual(d[0].early, true)      // same reset date: an early reset
        XCTAssertEqual(d[1].early, false)     // reset date moved a week: the weekly reset
        XCTAssertEqual(d[0].kind, .fable)     // same date, week kept 42%: a Fable reset
        XCTAssertEqual(d[1].kind, .weekly)
        let ci = try Insights.decode(Data(#"{"days":7,"accounts":[{"alias":"a","series":[{"t":0,"w":70,"r":5000},{"t":3600,"w":1,"r":5000}]}]}"#.utf8))
        let c = Insights.drops(ci.accounts?.first?.series ?? [])
        XCTAssertEqual(c.first?.kind, .coupon) // same date, back to ~0%: a reset coupon
    }

    func testCodexDisplayNameOneRule() throws {
        let suite = "huddle-tests-\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        // No name set: the CLI's default, lowercase, everywhere.
        XCTAssertEqual(CodexDisplayName.primary(d), "codex")
        XCTAssertEqual(CodexDisplayName.forAlias("codex", defaults: d), "codex")
        XCTAssertEqual(CodexDisplayName.forProfile("primary", defaults: d), "codex")
        // Named profiles read codex-<name>, never the raw profile or codex-codex-….
        XCTAssertEqual(CodexDisplayName.forProfile("work", defaults: d), "codex-work")
        XCTAssertEqual(CodexDisplayName.forProfile("codex-team", defaults: d), "codex-team")
        XCTAssertEqual(CodexDisplayName.forAlias("codex-work", defaults: d), "codex-work")
        XCTAssertEqual(CodexDisplayName.forAlias("codex-codex-team", defaults: d), "codex-team")
        // A set name replaces the primary's only; blank counts as unset.
        d.set("Team Codex", forKey: "primaryCodexDisplayName")
        XCTAssertEqual(CodexDisplayName.forProfile("primary", defaults: d), "Team Codex")
        XCTAssertEqual(CodexDisplayName.forProfile("work", defaults: d), "codex-work")
        d.set("  ", forKey: "primaryCodexDisplayName")
        XCTAssertEqual(CodexDisplayName.primary(d), "codex")
    }

    func testTokenCountsReadable() {
        XCTAssertEqual(Burn.tokens(950), "950")
        XCTAssertEqual(Burn.tokens(42_000), "42k")
        XCTAssertEqual(Burn.tokens(383_800_000), "383.8M")
        XCTAssertEqual(Burn.tokens(999_940_000), "999.9M")
        XCTAssertEqual(Burn.tokens(999_960_000), "1.0B")
        XCTAssertEqual(Burn.tokens(60_928_100_000), "60.9B")
    }

    func testBurnDecodeAndFindings() throws {
        let json = #"{"days":14,"totalUsd":100,"calls":50,"macs":[{"name":"a","answered":true,"autoCompact":"400000"}],"byKind":[{"name":"coding","usd":60,"calls":30,"avgCtx":120000}],"byBranch":[{"project":"~/p","branch":"main","usd":10,"calls":3}],"waste":[{"id":"setup","name":"","usd":0,"count":5,"aux":64000},{"id":"cache-rewrite","name":"","usd":12.5,"count":3,"aux":0},{"id":"big-context","name":"","usd":40,"count":20,"aux":8},{"id":"images","name":"Read","usd":0,"count":4,"aux":0},{"id":"fable","name":"","usd":30,"count":9,"aux":0}],"unused":[{"mac":"a","kind":"skill","name":"x"}]}"#
        let b = try Burn.decode(Data(json.utf8))
        XCTAssertEqual(b.byKind?.first?.name, "coding")
        XCTAssertEqual(b.byBranch?.first?.branch, "main")
        XCTAssertEqual(b.macs?.first?.autoCompact, "400000")
        let f = b.findings
        // By what could be avoided (cache rewrite 12.5, the reread above 200k 8), then
        // priced without a saving (Fable: a share, never a saving), then unpriced; 4 images is too few.
        XCTAssertEqual(f.map(\.id), ["cache-rewrite", "big-context", "fable", "setup"])
        XCTAssertEqual(f[1].avoidable, 8)
        XCTAssertEqual(f[1].usd, 40)
        XCTAssertEqual(f[0].avoidable, 12.5)
        XCTAssertNil(f[2].avoidable)
        XCTAssertTrue(f[2].shareOnly)
        XCTAssertEqual(f[2].title, "Keep Fable for the hard parts")
        XCTAssertTrue(f[2].advice.hasPrefix("Fable is 30% of the API value, in 9 calls"))
        XCTAssertTrue(f[3].advice.hasPrefix("Every session starts at 64k tokens"))
        XCTAssertEqual(Burn.tool("mcp__claude-in-chrome"), "claude-in-chrome")
    }

    func testBurnWeekPerModelDecodes() throws {
        // An old cache (pooled rate only) still decodes, with no per-model figures.
        let old = try Burn.decode(Data(#"{"days":14,"week":{"accounts":[{"acct":"work","pct":10,"usd":200}],"usdPerPct":20}}"#.utf8))
        XCTAssertEqual(old.week?.usdPerPct, 20)
        XCTAssertNil(old.week?.byModel)
        XCTAssertNil(old.week?.takeaway)
        XCTAssertEqual(old.weekShare(50), "≈ 2.5% of a week")
        let json = #"{"days":14,"week":{"usdPerPct":21,"fitR2":0.95,"pooledR2":0.9,"windowHours":3,"windows":73,"byModel":[{"model":"opus","measured":true,"usdPerPct":26,"lo":25,"hi":28,"tokensPerPct":62000000,"outPerPct":300000,"windows":73,"usd":22000},{"model":"fable","measured":true,"usdPerPct":9.2,"lo":8,"hi":10,"tokensPerPct":12000000,"windows":73,"usd":3500},{"model":"sonnet","measured":false,"usdPerPct":null,"windows":17,"usd":586,"reason":"not enough use yet"}],"fableLimit":{"measured":true,"usdPerPct":5.8,"lo":5.6,"hi":6,"tokensPerPct":7500000},"series":[{"weekStart":"2026-11-23","windows":46,"resets":["2026-11-27"],"pooled":{"usdPerPct":21,"lo":19.5,"hi":23},"opus":{"usdPerPct":26.2,"lo":24.9,"hi":28.2,"tokensPerPct":60600000,"measured":true},"fable":{"usdPerPct":9.4,"measured":true}},{"weekStart":"2026-11-30","windows":27,"opus":{"usdPerPct":22.7,"measured":true},"fable":"garbage"}],"verdict":{"state":"same","text":"Same as before (2 weeks of readings)","byModel":[]}}}"#
        let b = try Burn.decode(Data(json.utf8))
        let w = try XCTUnwrap(b.week)
        XCTAssertEqual(w.rate("opus")?.tokensPerPct, 62_000_000)
        XCTAssertNil(w.rate("sonnet"), "a model not measured has no rate")
        XCTAssertEqual(w.byModel?.last?.reason, "not enough use yet")
        XCTAssertEqual(w.fableLimit?.usdPerPct, 5.8)
        XCTAssertEqual(w.series?.count, 2)
        XCTAssertNil(w.series?[1].fable, "a bad field is dropped, not the whole read")
        XCTAssertEqual(w.series?[0].rate("opus")?.lo, 24.9)
        XCTAssertNotNil(w.series?[0].date)
        XCTAssertEqual(w.measuredWeeks.count, 2)
        XCTAssertEqual(w.verdict?.state, "same")
        XCTAssertEqual(w.takeaway, "A dollar of Fable uses about 2.8× as much of your week as a dollar of Opus")
        // Dollars as a part of a week: the model's own rate when the figure is one model's.
        XCTAssertEqual(b.weekShare(52), "≈ 2.5% of a week")
        XCTAssertEqual(b.weekShare(46, model: "fable"), "≈ 5.0% of a week")
        XCTAssertEqual(b.weekShare(46, model: "sonnet"), "≈ 2.2% of a week", "an unmeasured model falls back to the pooled rate")
        XCTAssertEqual(b.weekShare(420), "≈ 20% of a week")
        XCTAssertEqual(b.weekShare(2940), "≈ 1.4 weeks of one account")
        XCTAssertEqual(b.weekShare(1), "< 0.1% of a week")
        XCTAssertNil(b.weekShare(0))
        XCTAssertNil(Burn.weekShare(10, perPct: nil))
    }

}

extension FleetStatus {
    func withoutBestTargets() -> FleetStatus {
        var s = self
        s.macs = s.macs?.map { var m = $0; m.bestTarget = nil; return m }
        return s
    }
}
