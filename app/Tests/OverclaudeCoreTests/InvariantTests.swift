import XCTest
@testable import OverclaudeCore

/// A tiny seeded generator, so the randomized properties replay exactly.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Properties and bounded-exhaustive checks of the invariants the Swift side relies on
/// (ids from the invariants audit, 7 Dec 2026).
final class InvariantTests: XCTestCase {
    func cal(_ zone: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }
    func date(_ s: String) -> Date { FlexDate.parse(s)! }
    func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

    // MARK: A1 · a waiting swap's `to` is a cswap slot number on that Mac

    /// this Mac holds work as slot 2; mini holds home as slot 2 (with no alias, only an
    /// email) and is on work. A slot number means nothing outside its own Mac.
    func deferredScene(now: Date, to: String?, bestTarget: String? = nil) -> FleetStatus {
        let t = Int(now.timeIntervalSince1970)
        let toJSON = to.map { "\"\($0)\"" } ?? "null"
        let bt = bestTarget.map { "\"\($0)\"" } ?? "null"
        let json = """
        {"checkedAt": \(t), "usage": [
          {"alias":"work","email":"work@example.com","sevenDay":{"pct":96,"willLastToReset":false},"room":4},
          {"alias":"home","email":"home@example.com","sevenDay":{"pct":10,"willLastToReset":true},"room":90},
          {"alias":"codex","kind":"codex","windows":[{"pct":10,"label":"week"}]}],
         "macs": [
          {"name":"this Mac","self":true,"online":true,"activeAlias":"home",
           "accounts":[{"email":"home@example.com","alias":"home","number":1,"active":true,"status":"ok"},
                       {"email":"work@example.com","alias":"work","number":2,"active":false,"status":"ok"}]},
          {"name":"mini","online":true,"busy":2,"activeAlias":"work","bestTarget":\(bt),
           "deferred":{"reason":"busy","busySessions":2,"to":\(toJSON),"since":"\(iso(now.addingTimeInterval(-20 * 60)))"},
           "accounts":[{"email":"work@example.com","alias":"work","number":1,"active":true,"status":"ok"},
                       {"email":"home@example.com","number":2,"active":false,"status":"ok"}]}]}
        """
        return try! FleetStatus.decode(Data(json.utf8))
    }

    func swapWaiting(to: String?, bestTarget: String? = nil) -> Alert? {
        let now = date("2026-11-26T05:00:00Z")
        var state = AlertState()
        let out = AlertEngine.evaluate(deferredScene(now: now, to: to, bestTarget: bestTarget), now: now,
                                       settings: AlertSettings(), state: &state, awakeSince: now, calendar: cal("Asia/Seoul"))
        return out.first { $0.rule == .swapWaiting }
    }

    func testSwapWaitingReadsTheSlotNumberOnItsOwnMac() {
        // The real shape: swap-guard logs `to:$to_num`, the slot number.
        let a = swapWaiting(to: "2")
        XCTAssertEqual(a?.action, .move(macTarget: "mini", mac: "mini", to: "home", expect: "work@example.com"))
        XCTAssertTrue(a?.body.contains("The swap to home is waiting") ?? false, a?.body ?? "")
        // An alias (the old fixture's shape) still works.
        XCTAssertEqual(swapWaiting(to: "home")?.action, .move(macTarget: "mini", mac: "mini", to: "home", expect: "work@example.com"))
    }

    func testSwapWaitingFallsBackToTheBestTarget() {
        let home = AlertAction.move(macTarget: "mini", mac: "mini", to: "home", expect: "work@example.com")
        XCTAssertEqual(swapWaiting(to: "", bestTarget: "home")?.action, home, "swap-guard writes \"\" when cswap named no slot")
        XCTAssertEqual(swapWaiting(to: "9", bestTarget: "home")?.action, home, "no such slot on that Mac")
        XCTAssertEqual(swapWaiting(to: nil, bestTarget: "home")?.action, home)
        XCTAssertEqual(swapWaiting(to: "codex", bestTarget: "home")?.action, home, "never a Codex account")
    }

    func testSwapWaitingNeverMovesToTheAccountItIsOn() {
        // Slot 1 on mini is work, the account it is already on; so is its best target.
        XCTAssertEqual(swapWaiting(to: "1")?.action, AlertAction.none)
        XCTAssertEqual(swapWaiting(to: nil, bestTarget: "work")?.action, AlertAction.none)
        XCTAssertEqual(swapWaiting(to: "work", bestTarget: "work")?.action, AlertAction.none)
        XCTAssertEqual(swapWaiting(to: "1", bestTarget: "home")?.action,
                       .move(macTarget: "mini", mac: "mini", to: "home", expect: "work@example.com"))
    }

    func testTwoMacsNeverMovesToTheSharedAccount() throws {
        // hub's best target is the account both Macs are on (swap-guard's target() does not
        // exclude the active one): no Move to where it already is.
        let json = """
        {"usage":[{"alias":"p","email":"p@example.com","sevenDay":{"pct":90,"willLastToReset":false},"room":10},
                  {"alias":"q","email":"q@example.com","sevenDay":{"pct":5,"willLastToReset":true},"room":95}],
         "macs":[{"name":"this Mac","self":true,"online":true,"activeAlias":"p","bestTarget":"q"},
                 {"name":"hub","online":true,"activeAlias":"p","bestTarget":"p","accounts":[{"email":"p@example.com","alias":"p","number":1,"active":true}]}]}
        """
        let s = try FleetStatus.decode(Data(json.utf8))
        let now = date("2026-11-26T05:00:00Z")
        var state = AlertState()
        var out: [Alert] = []
        for dt: TimeInterval in [0, 11 * 60] {
            out += AlertEngine.evaluate(s, now: now + dt, settings: AlertSettings(), state: &state, awakeSince: now, calendar: cal("Asia/Seoul"))
        }
        let two = out.first { $0.rule == .twoMacs }
        XCTAssertNotNil(two)
        XCTAssertEqual(two?.action, AlertAction.none)
        XCTAssertFalse(two?.body.contains("Move") ?? true, two?.body ?? "")
    }

    // MARK: B7 · formatters roll over to the next unit

    /// Splits "$1.2k" / "-42k" / "999" into (number, unit).
    func parts(_ s: String) -> (Double, String)? {
        var body = Substring(s)
        if body.hasPrefix("-") { body = body.dropFirst() }
        if body.hasPrefix("$") { body = body.dropFirst() }
        let unit = body.last.map { "kMB".contains($0) ? String($0) : "" } ?? ""
        if !unit.isEmpty { body = body.dropLast() }
        return Double(body).map { ($0, unit) }
    }

    /// Values next to every unit boundary, both signs, plus 0 and the extremes.
    func boundaryValues(_ edges: [Double]) -> [Double] {
        var out: [Double] = [0, 1, 1e300, Double.greatestFiniteMagnitude]
        for e in edges {
            for i in -200...200 { out.append(e * (1 + Double(i) * 1e-7)) }
            var up = e, down = e
            for _ in 0..<5 { up = up.nextUp; down = down.nextDown; out += [up, down] }
            out += [e, e.rounded(.down), e.rounded(.up), e - 1, e + 1]
        }
        return out + out.map { -$0 }
    }

    func testTokensNeverShow1000OfAUnit() {
        let scale: [String: Double] = ["": 1, "k": 1e3, "M": 1e6, "B": 1e9]
        let values = boundaryValues([999, 999.4, 999.5, 999.6, 1000, 999_499, 999_500, 999_999, 1e6,
                                     999_949_999, 999_950_000, 999_999_999, 1e9, 60_928_100_000])
        for v in values {
            let s = Burn.tokens(v)
            guard let (n, unit) = parts(s) else { return XCTFail("\(v) → \(s)") }
            if unit != "B" { XCTAssertLessThan(n, 1000, "\(v) → \(s)") }
            // The figure is the value, rounded to what it shows.
            let step = unit == "" ? 1.0 : scale[unit]! / (unit == "k" ? 1 : 10)
            XCTAssertLessThanOrEqual(abs(n * scale[unit]! - abs(v)), step * 0.5 + abs(v) * 1e-12 + 1, "\(v) → \(s)")
        }
        XCTAssertEqual(Burn.tokens(999_600), "1.0M")
        XCTAssertEqual(Burn.tokens(999_499), "999k")
        XCTAssertEqual(Burn.tokens(1e6), "1.0M")
    }

    func testMoneyNeverShows1000OfAUnit() {
        let scale: [String: Double] = ["": 1, "k": 1e3, "M": 1e6, "B": 1e9]
        let values = boundaryValues([9.994, 9.995, 9.996, 10, 999, 999.4, 999.5, 999.6, 999.7, 1000,
                                     999_949, 999_950, 999_999, 1e6, 999_950_000, 1e9])
        for v in values {
            for (fmt, s) in [("money", Fmt.money(v)), ("fine", Fmt.moneyFine(v)), ("burn", Burn.money(v))] {
                guard let (n, unit) = parts(s) else { return XCTFail("\(fmt) \(v) → \(s)") }
                if unit != "B" { XCTAssertLessThan(n, 1000, "\(fmt) \(v) → \(s)") }
                XCTAssertFalse(s.contains("$-") || s == "-$0" || s == "-$0.00", "\(fmt) \(v) → \(s)")
                // Cents only under $10, and then never "$10.00".
                if s.contains("."), unit == "" { XCTAssertLessThan(n, 10, "\(fmt) \(v) → \(s)") }
                let step = unit == "" ? (s.contains(".") ? 0.01 : 1.0) : scale[unit]! / 10
                XCTAssertLessThanOrEqual(abs(n * scale[unit]! - abs(v)), step * 0.5 + abs(v) * 1e-12 + 1e-9, "\(fmt) \(v) → \(s)")
            }
        }
        XCTAssertEqual(Fmt.money(999.7), "$1.0k")
        XCTAssertEqual(Fmt.money(842), "$842")
        XCTAssertEqual(Fmt.money(4_300), "$4.3k")
        XCTAssertEqual(Fmt.money(999_970), "$1.0M")
        XCTAssertEqual(Burn.money(9.996), "$10")
        XCTAssertEqual(Burn.money(0.32), "$0.32")
    }

    func testWeekShareNeverShows10Point0Percent() {
        for p in boundaryValues([0.1, 9.95, 10, 99.5]) where p > 0 {
            guard let s = Burn.weekShare(p, perPct: 1) else { continue }
            if s.hasPrefix("≈ "), s.hasSuffix("% of a week"), s.contains(".") {
                let n = Double(s.dropFirst(2).dropLast("% of a week".count))!
                XCTAssertLessThan(n, 10, "\(p) → \(s)")
            }
            if s.hasSuffix("% of a week"), !s.contains("."), !s.hasPrefix("<") {
                let n = Double(s.dropFirst(2).dropLast("% of a week".count))!
                XCTAssertLessThan(n, 100, "\(p) → \(s)")
            }
        }
        XCTAssertEqual(Burn.weekShare(9.97, perPct: 1), "≈ 10% of a week")
    }

    // MARK: B9 · quiet hours

    func testQuietHoursMatchAReferenceForEveryWindow() {
        // Reference: m is quiet when it lies on the clockwise arc start ..< end.
        func reference(_ m: Int, _ s: Int, _ e: Int) -> Bool { s != e && (m - s + 1440) % 1440 < (e - s + 1440) % 1440 }
        var st = AlertSettings()
        let seoul = cal("Asia/Seoul")
        let midnight = seoul.startOfDay(for: date("2026-11-26T05:00:00Z"))
        let at = (0..<1440).map { midnight.addingTimeInterval(Double($0) * 60 + 30) }
        // Every (start, end) pair, at the minutes where the answer can change.
        for s in 0..<1440 {
            for e in 0..<1440 {
                for m in Set([0, 1439, s, (s + 1439) % 1440, (s + 1) % 1440, e, (e + 1439) % 1440, (e + 1) % 1440]) {
                    XCTAssertEqual(AlertSettings.quiet(minute: m, start: s, end: e), reference(m, s, e), "\(s)–\(e) at \(m)")
                }
            }
        }
        // And through the calendar, every minute of the day for windows across midnight and not.
        for (s, e) in [(180, 540), (1380, 420), (0, 1439), (1439, 0), (600, 600), (0, 0), (720, 719)] {
            st.quietStart = s; st.quietEnd = e
            for m in 0..<1440 { XCTAssertEqual(st.isQuiet(at[m], calendar: seoul), reference(m, s, e), "\(s)–\(e) at \(m)") }
        }
        st.quietEnabled = false
        XCTAssertFalse(at.contains { st.isQuiet($0, calendar: seoul) })
    }

    // MARK: B18 / B19 / B20 · quota stats

    /// One weekly account, full the whole time: a reading every 6 h from 1 Feb to 1 Apr
    /// and from 1 Oct to 1 Dec 2026 (both clock changes in New York).
    func alwaysFull() throws -> [Insights.Account] {
        var pts: [String] = []
        for (a, b) in [("2026-02-01T00:00:00Z", "2026-04-01T00:00:00Z"), ("2026-10-01T00:00:00Z", "2026-12-01T00:00:00Z")] {
            var t = date(a).timeIntervalSince1970
            while t < date(b).timeIntervalSince1970 { pts.append(#"{"t":\#(t),"w":100,"r":1900000000}"#); t += 6 * 3600 }
        }
        let ins = try Insights.decode(Data(#"{"days":14,"accounts":[{"alias":"work","series":[\#(pts.joined(separator: ","))]}]}"#.utf8))
        return ins.weeklyAccounts
    }

    func testUsedUpDaysNeverExceedTheWindowAcrossClockChanges() throws {
        let accounts = try alwaysFull()
        let empty = Insights.empty
        for zone in ["America/New_York", "Asia/Seoul"] {
            let c = cal(zone)
            for (a, b) in [("2026-03-01T00:00:00Z", "2026-03-24T00:00:00Z"), ("2026-10-28T00:00:00Z", "2026-11-18T00:00:00Z")] {
                var hi = date(a)
                while hi < date(b) {
                    for days in [7, 14] {
                        // The window as the app built it before (days × 86,400 s): the finding
                        // must still never say "N of the last M days" with N > M.
                        let byClock = QuotaStats.compute(accounts, from: hi.addingTimeInterval(-Double(days) * 86_400), to: hi, calendar: c)
                        let f = HistoryFinding.compute(quota: byClock, activity: ActivitySummary(empty, calendar: c), days: days)
                        XCTAssertLessThanOrEqual(byClock[0].cappedDays, byClock[0].daysCovered)
                        if let title = f.first?.title, title.contains(" of the last ") {
                            let n = title.split(separator: " ").compactMap { Int($0) }
                            XCTAssertEqual(n.count, 2, title)
                            XCTAssertLessThanOrEqual(n[0], n[1], "\(zone) \(hi) \(days): \(title)")
                            XCTAssertLessThanOrEqual(n[1], days, title)
                        }
                        // The window by calendar days holds exactly `days` midnights.
                        let start = QuotaStats.start(days: days, before: hi, calendar: c)
                        let s = QuotaStats.compute(accounts, from: start, to: hi, calendar: c)[0]
                        XCTAssertEqual(s.daysCovered, days, "\(zone) \(hi)")
                        XCTAssertLessThanOrEqual(s.cappedDays, s.daysCovered)
                        // Full the whole time: capped time is exactly the window (no overlap, no gap).
                        XCTAssertEqual(s.cappedSeconds, hi.timeIntervalSince(start), accuracy: 1e-6)
                    }
                    hi.addTimeInterval(3600)
                }
            }
        }
    }

    func testCappedTimeIsADisjointPartOfTheWindow() throws {
        var rng = SplitMix64(seed: 18)
        let ny = cal("America/New_York")
        let base = date("2026-03-01T00:00:00Z").timeIntervalSince1970
        for _ in 0..<400 {
            // Readings at random times (some at the same second), full or not.
            var pts: [(t: Double, w: Double)] = []
            for _ in 0..<Int.random(in: 1...30, using: &rng) {
                let t = base + Double(Int.random(in: 0...(20 * 24), using: &rng)) * 3600 + Double([0, 0, 1800, 59].randomElement(using: &rng)!)
                pts.append((t, [100, 99, 98.9, 50, 0].randomElement(using: &rng)!))
            }
            let json = pts.map { #"{"t":\#($0.t),"w":\#($0.w)}"# }.joined(separator: ",")
            let accts = try Insights.decode(Data(#"{"days":14,"accounts":[{"alias":"a","series":[\#(json)]}]}"#.utf8)).weeklyAccounts
            let lo = base + Double(Int.random(in: 0...(10 * 24), using: &rng)) * 3600
            let hi = lo + Double(Int.random(in: 1...(10 * 24), using: &rng)) * 3600
            let s = QuotaStats.compute(accts, from: Date(timeIntervalSince1970: lo), to: Date(timeIntervalSince1970: hi), calendar: ny)[0]
            // Disjoint: never more than the union of [t, t + 1 day] of the full readings, cut to the window.
            let spans = pts.filter { $0.w >= 99 }.map { (max($0.t, lo), min($0.t + 86_400, hi)) }.filter { $0.1 > $0.0 }.sorted { $0.0 < $1.0 }
            var union = 0.0, end = -Double.infinity
            for (a, b) in spans {
                if a >= end { union += b - a; end = b } else if b > end { union += b - end; end = b }
            }
            XCTAssertLessThanOrEqual(s.cappedSeconds, union + 1e-6)
            XCTAssertLessThanOrEqual(s.cappedSeconds, hi - lo)
            XCTAssertGreaterThanOrEqual(s.cappedSeconds, 0)
            XCTAssertLessThanOrEqual(s.cappedDays, s.daysCovered)
            // Each full reading counts its own day (when that day starts in the window); one
            // that shares its second with another reading may last no time at all.
            for p in pts where p.w >= 99 && p.t >= lo && p.t < hi && pts.filter({ $0.t == p.t }).count == 1 {
                let day = ny.startOfDay(for: Date(timeIntervalSince1970: p.t))
                if day.timeIntervalSince1970 >= lo { XCTAssertGreaterThanOrEqual(s.cappedDays, 1, "\(pts) \(lo) \(hi) \(p)") }
            }
        }
    }

    func testFullPastMidnightCountsTheNextDay() throws {
        // Full at 23:30, not full at 00:50: full until 00:30, so both days were full at some point.
        let ny = cal("America/New_York")
        let t0 = date("2026-03-10T23:30:00-04:00").timeIntervalSince1970
        let json = #"{"days":7,"accounts":[{"alias":"a","series":[{"t":\#(t0),"w":100},{"t":\#(t0 + 80 * 60),"w":40}]}]}"#
        let accts = try Insights.decode(Data(json.utf8)).weeklyAccounts
        let s = QuotaStats.compute(accts, from: date("2026-03-09T00:00:00-04:00"), to: date("2026-03-13T00:00:00-04:00"), calendar: ny)[0]
        XCTAssertEqual(s.cappedSeconds, 3600)
        XCTAssertEqual(s.cappedDays, 2)
    }

    func testResetAgreesWithDropsAtTheOneDayBoundary() throws {
        let r = 1_900_000_000.0
        for dr: Double in [0, 1, 3600, 86_399, 86_400, 86_401, 7 * 86_400] {
            let json = #"{"days":7,"accounts":[{"alias":"a","series":[{"t":1000,"w":80,"r":\#(r)},{"t":2000,"w":5,"r":\#(r + dr)}]}]}"#
            let accts = try Insights.decode(Data(json.utf8)).weeklyAccounts
            let s = QuotaStats.compute(accts, from: Date(timeIntervalSince1970: 0), to: Date(timeIntervalSince1970: 3000))[0]
            let weekly = Insights.drops(accts[0].series ?? []).filter { $0.kind == .weekly }.count
            XCTAssertEqual(s.resets.count, weekly, "Δr = \(dr)")
        }
    }

    // MARK: F3 / G5

    func testDataAgeNeverShrinksAndRatesNeverDivideByZero() throws {
        var rng = SplitMix64(seed: 3)
        for _ in 0..<2000 {
            let age = Double(Int.random(in: 0...100_000, using: &rng))
            let s = try FleetStatus.decode(Data(#"{"macs":[{"name":"x","dataAgeSec":\#(age)}]}"#.utf8))
            let read = Date(timeIntervalSince1970: Double(Int.random(in: 0...2_000_000_000, using: &rng)))
            let nows = (0..<8).map { _ in read.addingTimeInterval(Double(Int.random(in: -86_400...86_400, using: &rng))) }.sorted()
            let ages = nows.map { s.allMacs[0].dataAge(now: $0, checkedAt: read)! }
            XCTAssertTrue(ages.allSatisfy { $0 >= age })
            XCTAssertEqual(ages, ages.sorted(), "non-decreasing in now")
        }
        for o in [-1.0, 0, 1e-300, 2] {
            for f in [-1.0, 0, 1e-300, 2] {
                let b = try Burn.decode(Data(#"{"days":7,"week":{"usdPerPct":\#(o),"byModel":[{"model":"opus","measured":true,"usdPerPct":\#(o)},{"model":"fable","measured":true,"usdPerPct":\#(f)}]}}"#.utf8))
                let t = b.week?.takeaway
                XCTAssertEqual(t != nil, o > 0 && f > 0, "\(o) \(f): \(t ?? "nil")")
                XCTAssertFalse(t?.contains("inf") ?? false)
                XCTAssertFalse(t?.contains("nan") ?? false)
                XCTAssertEqual(Burn.weekShare(5, perPct: o) != nil, o > 0)
            }
        }
    }

    // MARK: B2–B6, B1 · Rules over random fleets

    func randomFleet(_ rng: inout SplitMix64, now: Date) -> FleetStatus {
        let t = now.timeIntervalSince1970
        let names = ["a", "b", "c", "d"]
        func pick<T>(_ xs: [T]) -> T { xs.randomElement(using: &rng)! }
        func maybe(_ s: String) -> String { Bool.random(using: &rng) ? s : "null" }
        var usage: [String] = []
        for _ in 0..<Int.random(in: 0...6, using: &rng) {
            let alias = pick(names)
            let pct = Double(Int.random(in: -100...1100, using: &rng)) / 10
            switch Int.random(in: 0...5, using: &rng) {
            case 0:
                usage.append(#"{"alias":"\#(alias)","kind":"\#(pick(["codex", "grok"]))","windows":[{"pct":\#(pct),"label":"week"}]}"#)
            default:
                let room = pick(["null", "\(100 - pct)", "\(pct)", "-3", "103"])
                let will = pick(["true", "false", "null"])
                let out = maybe("\(t + Double(Int.random(in: -86_400...7 * 86_400, using: &rng)))")
                usage.append(#"{"alias":"\#(alias)","email":"\#(pick([alias, alias, "a"]))@example.com","sevenDay":{"pct":\#(pct),"resetsAt":\#(t + 86_400 * Double(Int.random(in: 1...5, using: &rng))),"projectedExhaustionAt":\#(out),"willLastToReset":\#(will)},"room":\#(room)}"#)
            }
        }
        var macs: [String] = []
        for (i, name) in ["this Mac", "m1", "m2"].prefix(Int.random(in: 1...3, using: &rng)).enumerated() {
            let active = Int.random(in: 0...3, using: &rng) > 0 ? "\"\(pick(["a", "a", "a"] + names))\"" : "null"
            let best = pick([active, "null", "\"\(pick(names))\""])
            var accts: [String] = []
            for (n, a) in names.shuffled(using: &rng).prefix(Int.random(in: 0...4, using: &rng)).enumerated() {
                let ends = maybe("\(t + Double(Int.random(in: -86_400...10 * 86_400, using: &rng)))")
                accts.append(#"{"email":"\#(a)@example.com","alias":"\#(a)","number":\#(n + 1),"active":\#("\"\(a)\"" == active),"status":"\#(pick(["ok", "ok", "relogin_required"]))","loginExpiresAt":\#(ends)}"#)
            }
            let deferred = Bool.random(using: &rng)
                ? #"{"reason":"busy","to":\#(pick(["\"1\"", "\"2\"", "\"3\"", "\"\"", "null", "\"\(pick(names))\""])),"since":\#(t - 3600)}"# : "null"
            macs.append(#"{"name":"\#(name)","self":\#(i == 0),"online":\#(pick(["true", "true", "false"])),"busy":\#(Int.random(in: 0...2, using: &rng)),"activeAlias":\#(active),"bestTarget":\#(best),"deferred":\#(deferred),"autoThreshold":97,"accounts":[\#(accts.joined(separator: ","))]}"#)
        }
        return try! FleetStatus.decode(Data(#"{"checkedAt":\#(t),"usage":[\#(usage.joined(separator: ","))],"macs":[\#(macs.joined(separator: ","))]}"#.utf8))
    }

    func testRulesPropertiesOverRandomFleets() {
        var rng = SplitMix64(seed: 2026_12_07)
        let now = date("2026-11-26T05:00:00Z")
        let seoul = cal("Asia/Seoul")
        var seen: [String: Int] = [:]   // so the properties are never vacuous
        for _ in 0..<3000 {
            let s = randomFleet(&rng, now: now)
            // B1: room is a percentage.
            for u in s.usage ?? [] { if let r = Rules.room(u) { XCTAssertTrue((0...100).contains(r), "\(u.alias) room \(r)") } }
            // B2: a suggestion names that Mac's own best target, another Claude account.
            if let sug = Rules.suggestion(s, now: now) {
                seen["suggestion", default: 0] += 1
                XCTAssertNotEqual(sug.to, sug.from)
                XCTAssertEqual(s.usage(alias: sug.to)?.usesWindows, false)
                XCTAssertTrue(s.allMacs.contains { $0.moveTarget == sug.moveTarget && $0.bestTarget == sug.to && $0.activeAlias == sug.from })
            }
            // B3 / B4: advice.
            if let a = Rules.advice(s, now: now), let here = s.thisMac {
                switch a.kind {
                case .move:
                    seen["advice move", default: 0] += 1
                    XCTAssertNotEqual(a.alias, here.activeAlias)
                    XCTAssertGreaterThan(a.left ?? 0, 1)
                case .stay:
                    XCTAssertGreaterThan(a.left ?? 100, 1)
                    // Stay means no suggestion moves this Mac (one that runs out is used to the end).
                    XCTAssertNil(Rules.suggestion(s, now: now).flatMap { $0.moveTarget == here.moveTarget ? $0 : nil })
                    XCTAssertFalse(Rules.deadOn(s.usage(alias: a.alias)?.email, in: s, now: now).contains(here.displayName))
                case .stuck: break
                }
            }
            // B5: login issues, a permutation of the dead or ending logins, dead first then by end.
            let issues = Rules.loginIssues(s, now: now)
            var expected = 0
            for m in s.allMacs {
                for a in m.accounts ?? [] where s.accounts.contains(where: { u in
                    (u.email != nil && (a.email ?? "").lowercased() == (u.email ?? "").lowercased()) || (u.email == nil && a.alias == u.alias) }) {
                    let end = a.loginExpiresAt?.date
                    if a.status == "relogin_required" || (end.map { $0.timeIntervalSince(now) < Rules.loginSoon } ?? false) { expected += 1 }
                }
            }
            XCTAssertEqual(issues.count, expected)
            for (x, y) in zip(issues, issues.dropFirst()) {
                XCTAssertTrue(x.dead || !y.dead, "dead first")
                if x.dead == y.dead { XCTAssertLessThanOrEqual(x.ends ?? .distantPast, y.ends ?? .distantPast) }
            }
            // B6: sorted accounts, a permutation: in use first, by room, unknown room last.
            let sorted = Rules.sortedAccounts(s)
            XCTAssertEqual(sorted.map(\.alias).sorted(), (s.usage ?? []).map(\.alias).sorted())
            for (x, y) in zip(sorted, sorted.dropFirst()) {
                let ux = !s.macs(on: x.alias).isEmpty, uy = !s.macs(on: y.alias).isEmpty
                XCTAssertTrue(ux || !uy, "in use first")
                if ux == uy {
                    if let rx = Rules.room(x), let ry = Rules.room(y) { XCTAssertGreaterThanOrEqual(rx, ry) }
                    if Rules.room(x) == nil { XCTAssertNil(Rules.room(y), "unknown room last") }
                }
            }
            // A1 / C6: every Move an alert offers goes to another Claude account than the Mac's own.
            var state = AlertState()
            for dt: TimeInterval in [0, 11 * 60, 20 * 60] {
                let out = AlertEngine.evaluate(s, now: now + dt, settings: AlertSettings(), state: &state, awakeSince: now - 3600, calendar: seoul)
                for alert in out {
                    XCTAssertFalse(alert.key.hasPrefix("busy:"), "B10: busy markers share `fired` with alert keys")
                    guard case let .move(macTarget, _, to, _) = alert.action else { continue }
                    seen["\(alert.rule) move", default: 0] += 1
                    let m = s.allMacs.first { $0.moveTarget == macTarget }
                    XCTAssertNotNil(m)
                    XCTAssertNotEqual(to, m?.activeAlias, "\(alert.title)")
                    XCTAssertEqual(s.usage(alias: to)?.usesWindows, false, "\(alert.title)")
                    if alert.rule == .twoMacs {
                        if let m, let from = m.activeAlias.flatMap({ s.usage(alias: $0) }), let t = s.usage(alias: to) {
                            XCTAssertTrue(Rules.savesRoom(from: from, to: t, now: now + dt), "only a move that saves room")
                        }
                    }
                }
            }
            seen["issues", default: 0] += issues.count
        }
        for k in ["suggestion", "advice move", "twoMacs move", "swapWaiting move", "issues"] {
            // A two-Macs move needs a target that saves room: rare in random fleets.
            XCTAssertGreaterThan(seen[k] ?? 0, k == "twoMacs move" ? 0 : 5, "\(k): \(seen)")
        }
    }

    // MARK: B15 / B16 · crew

    func testCrewIsInjectiveAndTotalForRandomAliases() {
        var rng = SplitMix64(seed: 15)
        let pool = ["a", "b", "c", "codex", "codex-team", "grok", "grok-x", "x", "y", "z", "w"]
        let chars = Character.builtIns + (1...4).map { Character.robot($0) }
        for _ in 0..<5000 {
            func some() -> [String] { (0..<Int.random(in: 0...6, using: &rng)).map { _ in pool.randomElement(using: &rng)! } }
            let aliases = some(), codex = some(), grok = some()
            var saved: [String: Character] = [:]
            for _ in 0..<Int.random(in: 0...6, using: &rng) { saved[pool.randomElement(using: &rng)!] = chars.randomElement(using: &rng)! }
            let r = Crew.assign(aliases: aliases, codexAliases: codex, grokAliases: grok, saved: saved)
            let present = Set(aliases + codex + grok)
            XCTAssertEqual(Set(r.keys), present, "total, and nothing else")
            XCTAssertEqual(Set(r.values).count, r.count, "injective: \(r)")
            // A saved choice no other present account also saved is kept.
            for a in present {
                guard let c = saved[a] else { continue }
                if !present.contains(where: { $0 != a && saved[$0] == c }) { XCTAssertEqual(r[a], c) }
            }
            // A missing account keeps its character reserved.
            let reserved = Set(saved.filter { !present.contains($0.key) }.values)
            for (a, c) in r where reserved.contains(c) { XCTAssertEqual(saved[a], c) }
        }
    }

    func testCharacterRoundTripsAndRobotColours() {
        for raw in ["kapi", "nova", "robot-1", "robot-6", "robot-7", "robot-\(Int.max)", "robot-0", "robot--1", "robot-01",
                    "robot-", "robot-1x", "Robot-1", "puck ", ""] {
            if let c = Character(rawValue: raw) {
                XCTAssertEqual(c.rawValue, raw)
                XCTAssertEqual(Character(rawValue: c.rawValue), c)
                _ = c.colorHex
                if let n = c.robotNumber { XCTAssertGreaterThan(n, 0) }
            } else {
                XCTAssertFalse(["kapi", "nova", "robot-1", "robot-6", "robot-7"].contains(raw), raw)
            }
        }
        XCTAssertNil(Character(rawValue: "robot-0"))
        XCTAssertNil(Character(rawValue: "robot-01"))
    }

    // MARK: B23 · filter toggles

    func testFilterToggleIsClickOrSymmetricDifference() {
        let all = ["a", "b", "c"]
        let subsets = (0..<8).map { bits in Set(all.indices.filter { bits & (1 << $0) != 0 }.map { all[$0] }) }
        for set in subsets {
            for v in all + ["d"] {
                XCTAssertEqual(HistoryFilter.toggled(set, v, add: true), set.symmetricDifference([v]))
                XCTAssertEqual(HistoryFilter.toggled(set, v, add: false), set == [v] ? [] : [v])
            }
        }
    }

    // MARK: B26 · dates

    func testFlexDateParsesEveryFractionLength() {
        var rng = SplitMix64(seed: 26)
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
        for _ in 0..<2000 {
            let secs = Double(Int.random(in: 0...4_102_444_800, using: &rng))
            let ms = Int.random(in: 0...999, using: &rng)
            let d = Date(timeIntervalSince1970: secs)
            let c = utc.dateComponents([.year, .month, .day, .hour, .minute, .second], from: d)
            let base = String(format: "%04d-%02d-%02dT%02d:%02d:%02d", c.year!, c.month!, c.day!, c.hour!, c.minute!, c.second!)
            let digits = String(format: "%03d", ms) + String((0..<6).map { _ in "0123456789".randomElement(using: &rng)! })
            for n in 0...9 {
                let frac = n == 0 ? "" : "." + digits.prefix(n)
                let shown = n == 0 ? 0 : Int(String(digits.prefix(min(n, 3))).padding(toLength: 3, withPad: "0", startingAt: 0))!
                for zone in ["Z", "+00:00"] {
                    let parsed = FlexDate.parse(base + frac + zone)
                    XCTAssertNotNil(parsed, base + frac + zone)
                    XCTAssertEqual(parsed?.timeIntervalSince1970 ?? 0, secs + Double(shown) / 1000, accuracy: 0.0005, base + frac + zone)
                }
            }
        }
    }
}

/// Inputs that used to trap (a crash takes the whole test run down, so these sit apart:
/// `swift test --filter InvariantTrapTests/<name>` runs one).
final class InvariantTrapTests: XCTestCase {
    func testHugeNumbersFromTheFleetDoNotCrashAlerts() throws {
        // Two Macs on an account that won't last, its reset at 1e300: the alert key used Int(…).
        let json = """
        {"usage":[{"alias":"p","email":"p@example.com","sevenDay":{"pct":90,"resetsAt":1e300,"projectedExhaustionAt":-1e300,"willLastToReset":false},"room":10},
                  {"alias":"q","email":"q@example.com","sevenDay":{"pct":5,"willLastToReset":true},"room":-1e300}],
         "macs":[{"name":"this Mac","self":true,"online":true,"activeAlias":"p","bestTarget":"q","autoThreshold":1e300,
                  "deferred":{"to":"2","since":-1e300},
                  "accounts":[{"email":"p@example.com","alias":"p","number":1,"active":true,"status":"ok"},{"email":"q@example.com","alias":"q","number":2,"status":"ok","loginExpiresAt":1e300}]},
                 {"name":"hub","online":true,"activeAlias":"p","bestTarget":"q"}]}
        """
        let s = try FleetStatus.decode(Data(json.utf8))
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = AlertState()
        for dt: TimeInterval in [0, 11 * 60] {
            _ = AlertEngine.evaluate(s, now: now + dt, settings: AlertSettings(), state: &state, awakeSince: now, calendar: Calendar(identifier: .gregorian))
        }
        _ = Rules.suggestion(s, now: now)
        _ = Rules.sortedAccounts(s)
        _ = AlertEngine.summary(s, now: now + 86_400, settings: AlertSettings(), state: &state, overnightSwaps: [])
    }

    func testHugeWasteCountsDoNotCrashBurn() throws {
        let b = try Burn.decode(Data(#"{"days":7,"totalUsd":1e-300,"waste":[{"id":"retries","count":1e20},{"id":"compactions","aux":1e300},{"id":"fable","count":5,"usd":1e300},{"id":"tool-errors","name":"x","count":-1e300,"aux":1e300}]}"#.utf8))
        XCTAssertFalse(b.findings.isEmpty)
    }

    func testNonFiniteValuesFormat() {
        for v in [Double.nan, .infinity, -.infinity, 1e300, -1e300, Double(Int.max), -Double(Int.max), Double(Int.max).nextDown] {
            _ = Burn.tokens(v)
            _ = Fmt.money(v)
            _ = Fmt.moneyFine(v)
            _ = Fmt.pct(v)
            _ = Fmt.age(v)
            _ = Fmt.left(v)
            _ = Burn.weekShare(v, perPct: 1e-300)
        }
        XCTAssertEqual(Fmt.int(.nan), 0)
        XCTAssertEqual(Fmt.int(.infinity), Int.max)
        XCTAssertEqual(Fmt.int(-.infinity), Int.min)
        XCTAssertEqual(Fmt.int(Double(Int.max)), Int.max)
        XCTAssertEqual(Fmt.int(-2.7), -2)
    }

    func testHugeSidePercentsDoNotCrash() throws {
        let s = try FleetStatus.decode(Data(#"{"usage":[{"alias":"a","fable":{"pct":1e300}},{"alias":"c","kind":"codex","windows":[{"pct":1e300,"label":"week"},{"pct":-1e300,"label":"5h"}]}],"macs":[]}"#.utf8))
        for u in s.usage ?? [] { _ = u.sideLabel }
    }

    func testNegativeHourKeysDoNotCrash() throws {
        let ins = try Insights.decode(Data(#"{"days":7,"hours":[{"mac":"a","cells":[{"k":-1,"usd":5},{"k":-48,"usd":1},{"k":-9223372036854775808,"usd":1},{"k":9223372036854775807,"usd":1},{"k":0,"usd":2}]}]}"#.utf8))
        let g = ins.hourGrid(mac: nil)
        XCTAssertEqual(g[2][23], 5, "an hour before Thursday 00:00 is Wednesday 23:00")
        XCTAssertEqual(g[3][0], 2 + 0)
        XCTAssertEqual(g.flatMap { $0 }.reduce(0, +), 10)
        // Every key in a range lands somewhere, and on the day/hour a calendar gives it.
        var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(secondsFromGMT: 0)!
        for k in -48...200 {
            let one = try Insights.decode(Data(#"{"days":7,"hours":[{"mac":"a","cells":[{"k":\#(k),"usd":1}]}]}"#.utf8)).hourGrid(mac: nil)
            let d = Date(timeIntervalSince1970: Double(k) * 3600)
            let wd = (utc.component(.weekday, from: d) + 5) % 7, h = utc.component(.hour, from: d)
            XCTAssertEqual(one[wd][h], 1, "k = \(k)")
        }
    }

    func testHugeReadingTimesDoNotCrashHistory() throws {
        let h = try History.decode(Data(#"[{"ts":1e300,"mac":"a","busy":1},{"ts":-1e300,"mac":"a","busy":1},{"ts":1e18,"mac":"a","busy":1}]"#.utf8))
        _ = h.busyGrid(since: Date(timeIntervalSince1970: 0))
    }
}
