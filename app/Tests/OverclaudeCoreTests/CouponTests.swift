import XCTest
@testable import OverclaudeCore

/// Reset coupons and Fable resets in every quota calculation: the week goes back to 0%
/// (or loses its Fable part) before its date, and that is neither a weekly reset nor
/// use taken back.
final class CouponTests: XCTestCase {
    private let h = 3600.0, day = 86_400.0
    private let utc: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }()
    /// A week's reset: Fri 25 Dec 2026 00:00 UTC.
    private let r = 1_798_156_800.0
    private var s: Double { r - 7 * day }

    private func pt(_ t: Double, _ w: Double, _ r: Double, fable: Double? = nil) -> String {
        "{\"t\": \(t), \"w\": \(w), \"r\": \(r)" + (fable.map { ", \"fable\": \($0)" } ?? "") + "}"
    }
    private func act(_ t: Double, _ usd: Double) -> String {
        "{\"account\": \"work\", \"mac\": \"m\", \"session\": \"a\", \"folder\": \"\", \"title\": \"\", \"h\": \(t), \"usd\": \(usd)}"
    }
    private func insights(_ pts: [String], _ acts: [String] = []) throws -> Insights {
        try Insights.decode(Data("""
        {"days": 30, "accounts": [{"alias": "work", "series": [\(pts.joined(separator: ","))]}], "claudeActivity": [\(acts.joined(separator: ","))]}
        """.utf8))
    }
    private func codex(_ rows: [(t: Double, pct: Double, r: Double?)]) throws -> Insights.Account {
        let q = rows.map { "{\"account\": \"primary\", \"minutes\": 10080, \"t\": \($0.t), \"pct\": \($0.pct)" + ($0.r.map { ", \"r\": \($0)" } ?? "") + "}" }
        return try XCTUnwrap(Insights.decode(Data("{\"days\": 30, \"codexQuota\": [\(q.joined(separator: ","))]}".utf8)).weeklyAccounts.first)
    }
    /// Fmt's day names follow the user's time zone; these checks pin it.
    private func inUTC(_ body: () throws -> Void) rethrows {
        let saved = NSTimeZone.default
        NSTimeZone.default = TimeZone(identifier: "UTC")!
        defer { NSTimeZone.default = saved }
        try body()
    }

    // MARK: what a fall is

    func testACouponIsToldFromAFableReset() throws {
        func kind(_ a: Double, _ b: Double, _ fable: Double?) throws -> Insights.Drop.Kind? {
            let ins = try insights([pt(s + h, a, r, fable: fable), pt(s + 2 * h, b, r - 1, fable: 0)])
            return Insights.drops(ins.accounts?.first?.series ?? []).first?.kind
        }
        XCTAssertEqual(try kind(96, 1, 30), .coupon)
        XCTAssertEqual(try kind(100, 6, 40), .coupon, "used again before the next reading: still more than its Fable part")
        XCTAssertEqual(try kind(86, 43, 97), .fable, "a full Fable limit is half of the week")
        XCTAssertEqual(try kind(97, 80, 30), .fable)
        XCTAssertEqual(try kind(86, 42, nil), .fable, "Fable % not known: up to half a week can be Fable's")
        XCTAssertNil(try kind(86, 80, 90), "under 10 points: no reset")
    }

    func testCodexEarlyResetByItsDateOrBySpacing() throws {
        // By its date: 95% with 3 days to go, then 0%. The week that ended on time is weekly.
        let dated = try codex([(s, 10, r), (s + 4 * day, 95, r), (s + 4 * day + h, 0, s + 11 * day), (s + 10 * day, 50, s + 11 * day), (s + 11 * day + h, 0, nil)])
        let d = Insights.drops(dated.series ?? [])
        XCTAssertEqual(d.map(\.kind), [.coupon, .weekly])
        XCTAssertEqual(d[0].left ?? 0, 3 * day - h, accuracy: 1)
        // Without dates: a fall sooner after the last one than a week takes.
        // The date can come from a reading before the last one (each source sends it or not).
        let mixed = try codex([(s, 10, r), (s + day, 60, r), (s + day + h, 63, nil), (s + 2 * day, 0, nil)])
        XCTAssertEqual(Insights.drops(mixed.series ?? []).map(\.kind), [.coupon])
        // Used again by the next reading: the whole week was still given back.
        XCTAssertEqual(try Insights.drops(codex([(s, 94, r), (s + 4 * day, 74, r + 5 * day)]).series ?? []).first?.back, 94)
        let bare = try codex([(s, 60, nil), (s + h, 0, nil), (s + 3 * day, 40, nil), (s + 3 * day + h, 0, nil), (s + 10 * day, 30, nil), (s + 10 * day + h, 0, nil)])
        XCTAssertEqual(Insights.drops(bare.series ?? []).map(\.kind), [.weekly, .coupon, .weekly])
        XCTAssertNil(bare.series?.first?.r, "Codex's date drifts while a week is unused: it stays out of the line")
    }

    // MARK: what the coupon gave back

    func testStatsCountTheWeekAgainAfterACoupon() throws {
        // 0 -> 100% on day 3, full for 12 h, a coupon, 40% more, then the weekly reset.
        let c = s + 3.5 * day
        let ins = try insights([pt(s + h, 0, r), pt(s + 3 * day, 100, r), pt(c - h, 100, r), pt(c, 0, r), pt(c + day, 25, r), pt(r - h, 40, r), pt(r + h, 2, r + 7 * day)])
        var spans: [(Date, Date)] = []
        let st = QuotaStats.compute(ins.weeklyAccounts, from: Date(timeIntervalSince1970: s), to: Date(timeIntervalSince1970: r + 2 * h), cap: 99,
                                    usd: { _, a, b in spans.append((a, b)); return a.timeIntervalSince1970 == c ? 200 : 700 }, calendar: utc)[0]
        XCTAssertEqual(st.usedPct, 142, "100 before the coupon, 40 after it, 2 in the next week")
        XCTAssertEqual(st.perPct ?? 0, 700 / 142, accuracy: 0.001)
        XCTAssertEqual(st.resets.map(\.left), [60], "the coupon is no weekly reset")
        XCTAssertEqual(st.resets.first?.coupon, Date(timeIntervalSince1970: c), "what was left at the reset was the coupon's")
        XCTAssertEqual(st.early.count, 1)
        let e = try XCTUnwrap(st.early.first)
        XCTAssertEqual(e.kind, .coupon); XCTAssertEqual(e.back, 100); XCTAssertEqual(e.used, 40)
        XCTAssertEqual(e.fullFor, 12 * h); XCTAssertEqual(e.left ?? 0, 3.5 * day, accuracy: 1)
        XCTAssertEqual(e.ended, Date(timeIntervalSince1970: r), "at the week's own reset, not the first reading after it")
        XCTAssertEqual(e.usd, 200)
        XCTAssertTrue(spans.contains { $0.0.timeIntervalSince1970 == c && $0.1.timeIntervalSince1970 == r })
        // Full only up to the coupon.
        XCTAssertEqual(st.cappedSeconds, 12 * h)
    }

    func testACouponWithRoomLeftOnlyCountsUsePastThatRoom() throws {
        // Used at 60%: 40 points were there anyway, so of 55 used after it 15 are the coupon's.
        let c = s + 2 * day
        let ins = try insights([pt(s + h, 0, r), pt(c - h, 60, r), pt(c, 0, r), pt(c + 2 * day, 55, r)])
        let st = QuotaStats.compute(ins.weeklyAccounts, from: Date(timeIntervalSince1970: s), to: Date(timeIntervalSince1970: c + 2 * day + h), cap: 99,
                                    usd: { _, _, _ in 110 }, calendar: utc)[0]
        let e = try XCTUnwrap(st.early.first)
        XCTAssertEqual(e.back, 60); XCTAssertEqual(e.usedAfter, 55); XCTAssertEqual(e.used, 15)
        XCTAssertEqual(e.usd ?? 0, 30, accuracy: 0.001)
        XCTAssertNil(e.ended)
    }

    func testAFableResetKeepsTheRestOfTheWeek() throws {
        let c = s + 2 * day
        let ins = try insights([pt(s + h, 0, r, fable: 0), pt(c - h, 86, r, fable: 97), pt(c, 43, r, fable: 6), pt(c + day, 73, r, fable: 6)])
        let st = QuotaStats.compute(ins.weeklyAccounts, from: Date(timeIntervalSince1970: s), to: Date(timeIntervalSince1970: c + 2 * day), cap: 99, calendar: utc)[0]
        XCTAssertEqual(st.usedPct, 116, "86 used, then 30 more: the 43 it kept are not used twice")
        XCTAssertTrue(st.resets.isEmpty)
        XCTAssertEqual(st.early.map(\.kind), [.fable])
        XCTAssertEqual(st.early[0].back, 43); XCTAssertEqual(st.early[0].used, 16, "14 were left anyway")
        // The running total goes on from where it was, and a coupon adds the whole week on top.
        let series = ins.accounts?.first?.series ?? []
        let total = Insights.quotaTotal(Insights.quotaLine(series), drops: Insights.drops(series))
        XCTAssertEqual(total.last?.weeks ?? 0, 1.16, accuracy: 0.0001)
        let full = try insights([pt(s + h, 0, r), pt(c - h, 90, r), pt(c, 0, r), pt(c + day, 30, r)]).accounts?.first?.series ?? []
        XCTAssertEqual(Insights.quotaTotal(Insights.quotaLine(full), drops: Insights.drops(full)).last?.weeks ?? 0, 1.2, accuracy: 0.0001)
    }

    func testCodexCouponCountsUpToTheDateTheWeekHad() throws {
        // 50% used with 2 days to go, a coupon, then 30% in those 2 days and 40% after them.
        let c = s + 5 * day
        let a = try codex([(s, 0, r), (c - h, 50, r), (c, 0, c + 7 * day), (r - h, 30, c + 7 * day), (r + 3 * day, 70, c + 7 * day)])
        let st = QuotaStats.compute([a], from: Date(timeIntervalSince1970: s), to: Date(timeIntervalSince1970: r + 4 * day), cap: 99, calendar: utc)[0]
        XCTAssertEqual(st.usedPct, 120); XCTAssertTrue(st.resets.isEmpty)
        let e = try XCTUnwrap(st.early.first)
        XCTAssertEqual(e.usedAfter, 30); XCTAssertEqual(e.used, 0, "50 were left up to that date anyway")
        XCTAssertEqual(e.ended?.timeIntervalSince1970 ?? 0, r, accuracy: h + 1)
    }

    // MARK: said in words

    func testCouponFinding() throws {
        try inUTC {
            let c = s + 4 * day        // Tue 22 Dec 00:00
            let pts = [pt(s + h, 0, r), pt(c - 30 * h, 100, r), pt(c - h, 100, r), pt(c, 0, r), pt(c + 6 * h, 26, r)]
            let now = Date(timeIntervalSince1970: c + 7 * h)
            let ins = try insights(pts)
            let st = QuotaStats.compute(ins.weeklyAccounts, from: Date(timeIntervalSince1970: s), to: now, cap: 99, usd: { _, _, _ in 120 }, calendar: utc)
            let f = HistoryFinding.compute(quota: st, activity: ActivitySummary(ins, calendar: utc), days: 7, now: now, calendar: utc)
            let one = try XCTUnwrap(f.first { $0.id == "coupon" })
            XCTAssertEqual(one.title, "A reset coupon gave work 100% of a week back")
            XCTAssertEqual(one.detail, "Used 22 Dec, after sitting full for 30 h, 3.0 days before the week's reset. 26 of 100% used so far ($120 of work); the rest goes Fri 00:00.")
            XCTAssertEqual(one.focus, .account("work"))
            // Two coupons: one finding for both, newest first.
            var two = st[0]
            two.early.insert(QuotaStats.Early(at: Date(timeIntervalSince1970: c - 20 * day), kind: .coupon, from: 96, to: 1, left: day, fullFor: 0,
                                              usedAfter: 87, usdAfter: nil, ended: Date(timeIntervalSince1970: c - 19 * day)), at: 0)
            let both = try XCTUnwrap(HistoryFinding.compute(quota: [two], activity: ActivitySummary(ins, calendar: utc), days: 30, now: now, calendar: utc).first { $0.id == "coupon" })
            // Codex's early resets are told apart: they can be ones given to everyone.
            var cx = QuotaStats(id: "codex", account: "codex", name: "codex")
            cx.early = [two.early[0], two.early[0]]
            let mix = try XCTUnwrap(HistoryFinding.compute(quota: [st[0], cx], activity: ActivitySummary(ins, calendar: utc), days: 30, now: now, calendar: utc).first { $0.id == "coupon" })
            XCTAssertEqual(mix.title, one.title)
            XCTAssertEqual(mix.detail, one.detail + " Codex also reset early 2 times (1.9 weeks back): coupons, or resets given to everyone.")
            let only = try XCTUnwrap(HistoryFinding.compute(quota: [cx], activity: ActivitySummary(ins, calendar: utc), days: 30, now: now, calendar: utc).first { $0.id == "coupon" })
            XCTAssertEqual(only.title, "Codex reset early 2 times, 1.9 weeks of quota back")
            XCTAssertEqual(both.title, "2 reset coupons gave back 2.0 weeks of quota")
            XCTAssertEqual(both.detail, "work 22 Dec: 26 of 100% used so far · work 2 Dec: 83 of 96% used. What is not used by the reset is lost.")
            // The week it was used in reset with most of it left.
            var lost = st[0]
            lost.resets = [.init(at: now, left: 74, coupon: Date(timeIntervalSince1970: c))]
            let u = try XCTUnwrap(HistoryFinding.compute(quota: [lost], activity: ActivitySummary(ins, calendar: utc), days: 7, now: now, calendar: utc).first { $0.id == "unused" })
            XCTAssertTrue(u.detail.hasPrefix("A reset coupon had emptied that week on 22 Dec: what was left of it went at the reset."), u.detail)
        }
    }

    func testStatusSaysTheCouponAndTheOnesLeft() throws {
        try inUTC {
            let json = """
            {"schema": 2, "macs": [], "usage": [
              {"alias": "work", "sevenDay": {"pct": 26}, "earlyReset": {"at": \(r - 3 * day), "from": 100, "back": 100, "kind": "coupon"}},
              {"alias": "home", "sevenDay": {"pct": 43}, "earlyReset": {"at": \(r - 3 * day), "from": 86, "back": 43, "kind": "fable"}},
              {"alias": "codex", "kind": "codex", "resetCoupons": {"left": 1, "expiresAt": \(r + day)}},
              {"alias": "codex-b", "kind": "codex", "resetCoupons": {"left": 0, "expiresAt": null}}, {"alias": "old"}]}
            """
            let s = try JSONDecoder().decode(FleetStatus.self, from: Data(json.utf8))
            let now = Date(timeIntervalSince1970: r - 2 * day)
            XCTAssertEqual(s.usage(alias: "work")?.earlyResetText(now: now), "Reset coupon used Tue 00:00 (+100%)")
            XCTAssertEqual(s.usage(alias: "work")?.couponAt, Date(timeIntervalSince1970: r - 3 * day))
            XCTAssertEqual(s.usage(alias: "home")?.earlyResetText(now: now), "Fable reset Tue 00:00 (+43%)")
            XCTAssertNil(s.usage(alias: "home")?.couponAt, "only a coupon starts the even pace over")
            XCTAssertEqual(s.usage(alias: "codex")?.couponsLeftText(now: now), "1 reset coupon left, until Sat 00:00")
            XCTAssertNil(s.usage(alias: "codex")?.couponsLeftText(now: Date(timeIntervalSince1970: r + 2 * day)), "expired")
            XCTAssertNil(s.usage(alias: "codex-b")?.couponsLeftText(now: now))
            XCTAssertNil(s.usage(alias: "old")?.earlyResetText(now: now)); XCTAssertNil(s.usage(alias: "old")?.couponsLeftText(now: now))
        }
    }

    // MARK: weeks

    func testAWeekWithACouponIsTwoRounds() throws {
        // Full after 3 h of use on day 2, a coupon on day 4, full again on day 6 after 2 h.
        let c = s + 4 * day
        let ins = try insights([pt(s + h, 0, r), pt(s + 2 * day, 100, r), pt(c - h, 100, r), pt(c, 0, r - 1), pt(s + 6 * day, 99, r), pt(r - h, 100, r)],
                               [act(s + 2 * h, 1), act(s + 3 * h, 2), act(s + 5 * h, 3), act(c + h, 10), act(c + 2 * h, 20)])
        let now = Date(timeIntervalSince1970: r + h)
        let w = WeekUse.compute(ins, cap: 97, now: now, calendar: utc)
        XCTAssertEqual(w.count, 2)
        XCTAssertEqual(Set(w.map(\.id)).count, 2)
        let a = w[0], b = w[1]
        XCTAssertEqual(a.end.timeIntervalSince1970, c); XCTAssertEqual(a.resetsAt.timeIntervalSince1970, r)
        XCTAssertTrue(a.endedByCoupon); XCTAssertFalse(a.afterCoupon); XCTAssertFalse(a.inProgress)
        XCTAssertEqual(a.hoursToFull, 3); XCTAssertEqual(a.usd, 6); XCTAssertEqual(a.daysFull(now: now) ?? 0, 2, accuracy: 0.001)
        XCTAssertEqual(b.start.timeIntervalSince1970, c); XCTAssertEqual(b.end.timeIntervalSince1970, r)
        XCTAssertTrue(b.afterCoupon); XCTAssertFalse(b.endedByCoupon); XCTAssertFalse(b.partial)
        XCTAssertEqual(b.hoursToFull, 2); XCTAssertEqual(b.usd, 30); XCTAssertEqual(b.daysFull(now: now) ?? 0, 1, accuracy: 0.001)
    }

    func testAFableResetInAWeek() throws {
        // Before it was full: it took more than a whole week to fill (out of the trend).
        let before = try insights([pt(s + h, 0, r), pt(s + day, 86, r, fable: 97), pt(s + day + h, 43, r, fable: 6), pt(s + 3 * day, 100, r)])
        let now = Date(timeIntervalSince1970: r + h)
        let w = WeekUse.compute(before, cap: 97, now: now, calendar: utc)
        XCTAssertEqual(w.count, 1); XCTAssertEqual(w[0].fableBack, 43)
        XCTAssertEqual(w[0].daysFull(now: now) ?? 0, 4, accuracy: 0.001)
        // After it was full: it was not full again until later, so that time is not "full".
        let after = try insights([pt(s + h, 0, r), pt(s + day, 100, r, fable: 80), pt(s + 2 * day, 70, r, fable: 0), pt(s + 5 * day, 100, r)])
        let v = WeekUse.compute(after, cap: 97, now: now, calendar: utc)
        XCTAssertEqual(v.count, 1); XCTAssertEqual(v[0].fableBack, 0)
        XCTAssertEqual(v[0].fullSpans.count, 2)
        XCTAssertEqual(v[0].daysFull(now: now) ?? 0, 3, accuracy: 0.001)
    }
}
