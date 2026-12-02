import XCTest
@testable import OverclaudeCore

final class CoreTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return c
    }()

    func date(_ s: String) -> Date { FlexDate.parse(s)! }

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

    func testCrewAssignment() {
        let a = Crew.assign(aliases: ["w", "p", "x"], codexAliases: ["codex"], saved: ["p": .kapi])
        XCTAssertEqual(a["p"], .kapi)
        XCTAssertEqual(a["codex"], .puck)
        XCTAssertEqual(a["w"], .pip)
        XCTAssertEqual(a["x"], .nibbi)
    }

    func testUniqueCharactersAcrossBothProvidersAndOverflow() throws {
        let aliases = ["one","two","three","four"]
        let codex = ["codex-arthur","codex"]
        let first = Crew.assign(aliases: aliases, codexAliases: codex, saved: ["codex": .puck, "codex-arthur": .puck])
        XCTAssertEqual(first["codex"], .puck)
        XCTAssertEqual(first["codex-arthur"], .mochi)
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
        XCTAssertTrue(sum?.body.contains("Codex: 32% used") ?? false, sum?.body ?? "")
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
            {"account":"codex-arthur","mac":"desktop","session":"s3","folder":"~/project","h":86400,"tokens":20}]}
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
        XCTAssertEqual(summary.names["codex-codex-arthur"], "codex-arthur")
    }

    func testWeeklyChartCombinesClaudeAndCodex() throws {
        let data = Data(#"""
        {"days":7,"accounts":[{"alias":"work","series":[{"t":1,"w":31}]}],
         "codexQuota":[{"account":"primary","minutes":10080,"t":2,"pct":64},
                       {"account":"primary","minutes":300,"t":3,"pct":81},
                       {"account":"primary","minutes":10080,"t":4,"pct":2},
                       {"account":"codex-arthur","minutes":10080,"t":5,"pct":0}],
         "grokQuota":[{"account":"primary","t":6,"pct":72}]}
        """#.utf8)
        let history = try Insights.decode(data)
        let weekly = history.weeklyAccounts
        XCTAssertEqual(weekly.map(\.alias), ["work", "codex-codex-arthur", "codex", "codex · 5h", "grok"])
        XCTAssertEqual(weekly[1].chartName, "codex-arthur")
        let entry = try JSONDecoder().decode(UsageEntry.self, from: Data(#"{"alias":"codex-codex-arthur","kind":"codex"}"#.utf8))
        XCTAssertEqual(entry.displayName, "codex-arthur")
        XCTAssertEqual(weekly[2].series?.compactMap(\.w), [64, 2])
        XCTAssertEqual(weekly[3].series?.compactMap(\.w), [81])
        XCTAssertEqual(weekly[3].shortWindow, true)
        XCTAssertEqual(weekly[3].chartAccount, weekly[2].chartAccount)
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

    func testBurnDecodeAndFindings() throws {
        let json = #"{"days":14,"totalUsd":100,"calls":50,"macs":[{"name":"a","answered":true,"autoCompact":"400000"}],"byKind":[{"name":"coding","usd":60,"calls":30,"avgCtx":120000}],"byBranch":[{"project":"~/p","branch":"main","usd":10,"calls":3}],"waste":[{"id":"setup","name":"","usd":0,"count":5,"aux":64000},{"id":"cache-rewrite","name":"","usd":12.5,"count":3,"aux":0},{"id":"big-context","name":"","usd":40,"count":20,"aux":8},{"id":"images","name":"Read","usd":0,"count":4,"aux":0},{"id":"fable","name":"","usd":30,"count":9,"aux":0}],"unused":[{"mac":"a","kind":"skill","name":"x"}]}"#
        let b = try Burn.decode(Data(json.utf8))
        XCTAssertEqual(b.byKind?.first?.name, "coding")
        XCTAssertEqual(b.byBranch?.first?.branch, "main")
        XCTAssertEqual(b.macs?.first?.autoCompact, "400000")
        let f = b.findings
        XCTAssertEqual(f.map(\.id), ["big-context", "fable", "cache-rewrite", "setup"])   // priced first, costliest first; 4 images is too few to show
        XCTAssertEqual(f[1].title, "Fable: 30% of the spend in 9 calls")
        XCTAssertEqual(f[3].title, "Every session starts at 64k tokens")
        XCTAssertEqual(Burn.tool("mcp__claude-in-chrome"), "claude-in-chrome")
    }

}

extension FleetStatus {
    func withoutBestTargets() -> FleetStatus {
        var s = self
        s.macs = s.macs?.map { var m = $0; m.bestTarget = nil; return m }
        return s
    }
}
