import Charts
import OverclaudeCore
import SwiftUI

/// The dashboard window: everything the panel shows, at full size, plus the week so
/// far from the usage history. Live data only, all in % used.
struct DashboardView: View {
    @ObservedObject var model: AppModel
    /// False when rendered to an image (debug), so everything is laid out at once.
    var scrolls = true
    /// The devices section: one card per account, or the accounts × Macs grid.
    @State private var byAccount = true
    static let size = NSSize(width: 1120, height: 760)
    /// Narrower than this, the sidebar shows icons only.
    static let compactBelow: CGFloat = 800

    /// When the window opened (the first read's timer counts from here).
    @State private var openedAt = Date()

    /// Set when rendered to an image: lay out at this width without measuring.
    var fixedWidth: CGFloat? = nil

    var body: some View {
        if let fw = fixedWidth {
            page(fw).frame(width: fw)
        } else {
            GeometryReader { g in page(g.size.width) }
                .frame(minWidth: 640, minHeight: 480)
        }
    }

    static func sidebarWidth(_ w: CGFloat) -> CGFloat { w < compactBelow ? 80 : 200 }

    private func page(_ w: CGFloat) -> some View {
        let cw = w - Self.sidebarWidth(w) - 1
        return HStack(alignment: .top, spacing: 0) {
            Sidebar(model: model, compact: w < Self.compactBelow)
                .frame(width: Self.sidebarWidth(w))
                .frame(maxHeight: .infinity, alignment: .top)
            Rectangle().fill(DS.line).frame(width: 1).frame(maxHeight: .infinity)
            content(cw)
                .frame(width: cw)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        // A picture has no window height: the sidebar runs the page's full length.
        .fixedSize(horizontal: false, vertical: fixedWidth != nil)
        .background(DS.canvas)
        // Run under the transparent title bar, so the sidebar reaches the window's top
        // edge (its own top padding leaves room for the window buttons).
        .ignoresSafeArea(.container, edges: .top)
        .overlay {
            // The one confirm before a move, over the page.
            // A confirm opened in the menu bar panel stays there.
            if let r = model.pendingMove, r.origin == .dashboard {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea().onTapGesture { animate(Motion.soft) { model.cancelMove() } }
                    MoveConfirmCard(model: model, req: r)
                        .padding(.top, fixedWidth == nil ? 0 : 140)
                        .frame(maxHeight: fixedWidth == nil ? .infinity : nil, alignment: .center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: fixedWidth == nil ? .center : .top)
                .transition(.opacity)
            } else if let r = model.restart {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea().onTapGesture { animate(Motion.soft) { model.closeRestart() } }
                    RestartCard(model: model, run: r).id(r.id)
                        .padding(.top, fixedWidth == nil ? 0 : 140)
                        .frame(maxHeight: fixedWidth == nil ? .infinity : nil, alignment: .center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: fixedWidth == nil ? .center : .top)
                .transition(.opacity)
            } else if let i = model.renewing {
                ZStack {
                    Color.black.opacity(0.18).ignoresSafeArea().onTapGesture {
                        // Not while a sign-in runs from it: closing would cancel it (Cancel does that).
                        guard model.remoteLogin?.phase != .running else { return }
                        animate(Motion.soft) { model.renewing = nil }
                    }
                    RenewCard(model: model, issue: i)
                        .padding(.top, fixedWidth == nil ? 0 : 140)
                        .frame(maxHeight: fixedWidth == nil ? .infinity : nil, alignment: .center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: fixedWidth == nil ? .center : .top)
                .transition(.opacity)
            }
        }
        .animation(Motion.soft, value: model.pendingMove?.id)
        .animation(Motion.soft, value: model.renewing)
        .animation(Motion.soft, value: model.restart?.id)
        // After the overlay, so the confirm and renew cards get the page's ink and look too.
        .foregroundStyle(DS.ink)
    }

    @ViewBuilder private func content(_ w: CGFloat) -> some View {
        if model.page == .settings {
            // Settings doesn't need a reading of the Macs.
            let v = SettingsView(model: model, page: true, width: w)
            if scrolls { ScrollView { v } } else { v }
        } else if let s = model.status {
            let body = ZStack(alignment: .top) {
                switch model.page {
                case .now: nowView(s, w)
                case .history: HistoryView(model: model, width: w)
                case .burn: BurnView(model: model, width: w)
                case .accounts: AccountsView(model: model, width: w)
                case .settings: EmptyView()
                }
            }
            .id(model.page)
            .transition(.opacity.combined(with: .offset(y: 6)))
            if scrolls { ScrollView { body } } else { body }
        } else if let err = model.error, !model.loading {
            ReadFailed(title: "Couldn't read your Macs", detail: err, retry: { Task { await model.refresh() } })
                .frame(maxWidth: 720)
                .padding(Space.page(w))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .transition(.opacity)
        } else {
            ScrollView {
                FirstLoad(width: w, title: "Reading your Macs", since: openedAt, macs: [], tiles: 3)
                    .padding(Space.page(w))
            }
            .transition(.opacity)
        }
    }

    /// Two side-by-side blocks when the window is wide enough, else stacked.
    @ViewBuilder static func pair<A: View, B: View>(_ w: CGFloat, side: CGFloat = 380, @ViewBuilder _ a: () -> A, @ViewBuilder _ b: () -> B) -> some View {
        if w >= 900 {
            HStack(alignment: .top, spacing: 14) { a(); b().frame(width: min(side, w * 0.42)) }
        } else {
            VStack(spacing: 14) { a(); b() }
        }
    }

    private func nowView(_ s: FleetStatus, _ w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: Space.gutter) {
            TabToolbar(leading: { PageTitle("Now") }, note: nowNote(s), reading: model.loading ? "Refreshing" : nil, since: nil)
            hero(s, w).arrive(0)
            Pair(width: w, lead: 0.6) {
                DashCard(title: "Who runs out when", sub: lanesSub(s)) { lanes(s) }
            } b: {
                DashCard(title: "Swaps and dates", sub: "Last 7 days, and what comes next") { log(s) }
            }
            .arrive(1)
            devicesBlock(s, w).arrive(2)
            DashCard(title: "Sessions", sub: sessionsSub(s)) {
                sessions(s, w)
            }.arrive(3)
        }
        .padding(Space.page(w))
    }

    private func nowNote(_ s: FleetStatus) -> String {
        let open = s.allMacs.filter { $0.online != false }.count
        return "\(Fmt.count(s.allMacs.count, "Mac")) · \(open) answering"
    }

    // MARK: hero

    private func hero(_ s: FleetStatus, _ w: CGFloat) -> some View {
        let a = model.activeHere
        let c = a.map { model.character($0.alias) } ?? .kapi
        let mood = a.map { Rules.mood($0, in: s, now: model.now) } ?? .happy
        return HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(s.thisMac?.displayName ?? "This Mac") is on \(a.map { $0.title } ?? "no account")")
                    .font(DS.font(12, .bold)).foregroundStyle(DS.muted)
                Text(a.map { headline($0, s) } ?? "No reading yet")
                    .font(DS.font(34, .heavy)).foregroundStyle(DS.ink(c))
                    .fixedSize(horizontal: false, vertical: true)
                if let a { Text(sentence(a, s)).font(DS.font(13.5, .medium)).foregroundStyle(DS.muted)
                        .fixedSize(horizontal: false, vertical: true) }
                if let a {
                    VStack(spacing: 7) {
                        Meter(label: "Week", used: a.sevenDay?.pct, pace: a.sevenDay?.expectedPct, tint: DS.main(c), big: true)
                        if let f = a.fable?.pct {
                            Meter(label: "Fable", used: f, pace: nil, tint: DS.main(c), big: true, light: true)
                        }
                    }
                    .frame(maxWidth: 420)
                }
                if let sug = model.suggestion {
                    HStack(spacing: 10) {
                        Button {
                            // The same confirm card as the Accounts page.
                            model.askSuggested(sug)
                        } label: {
                            Text(model.moving != nil ? "Moving…" : "Move \(sug.mac) to \(sug.to)…")
                                .font(DS.font(12.5, .heavy)).foregroundStyle(.white)
                                .padding(.horizontal, 16).frame(height: 32)
                                .background(Capsule().fill(DS.button))
                                .contentTransition(.opacity)
                        }
                        .buttonStyle(.press).disabled(model.moving != nil || model.pendingMove != nil)
                        Text(sug.why).font(DS.font(11.5, .medium)).foregroundStyle(DS.muted).lineLimit(2)
                    }
                    .padding(.top, 2)
                }
                if let u = model.undo {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.good)
                        Text("\(u.mac) moved to \(u.to)").font(DS.font(12.5, .bold))
                        SmallButton("Undo") { Task { await model.undoMove() } }
                    }
                }
                if let t = model.toast {
                    Toast(text: t, isError: model.toastIsError) { animate { model.toast = nil } }
                        .frame(maxWidth: 520, alignment: .leading)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            Spacer(minLength: 0)
            if w >= 760 { ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: DS.radiusInner, style: .continuous).fill(DS.tint(c))
                if let img = Art.crew(c, mood) {
                    Image(nsImage: img).resizable().interpolation(.high).scaledToFit()
                        // Drawn once into a bitmap; the motion then moves that, so the SVG
                        // isn't redrawn every frame.
                        .drawingGroup()
                        .characterIdle(mood, on: true)
                        .characterReact(key: "\(c.rawValue)-\(mood.rawValue)")
                        .padding(.horizontal, 22).padding(.top, 18)
                        .id("\(c.rawValue)-\(mood.rawValue)")
                        .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
                }
                Text(a.map { "\(c.displayName) · \($0.alias) · \(Fmt.pct($0.sevenDay?.pct))" } ?? c.displayName)
                    .font(DS.font(12, .heavy)).padding(.horizontal, 11).frame(height: 26)
                    .background(Capsule().fill(DS.card)).padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: w >= 1000 ? 300 : 220, height: w >= 1000 ? 250 : 190)
            .clipShape(RoundedRectangle(cornerRadius: DS.radiusInner, style: .continuous))
            .animation(Motion.soft, value: "\(c.rawValue)-\(mood.rawValue)")
            }
        }
        .padding(Space.pad)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome()
    }

    private func headline(_ a: UsageEntry, _ s: FleetStatus) -> String {
        let now = model.now
        if Rules.deadOn(a.email, org: a.organizationUuid, in: s, now: now).contains(where: { $0 == s.thisMac?.displayName }) { return "Needs a login" }
        if let r = Rules.room(a), r <= 1 { return "Used up until \(Fmt.when(a.sevenDay?.resetsAt?.date, now: now))" }
        if a.sevenDay?.willLastToReset == false, let o = a.sevenDay?.projectedExhaustionAt?.date {
            return "Runs out \(Fmt.roughly(o, now: now))"
        }
        return "Lasts to its reset"
    }

    private func sentence(_ a: UsageEntry, _ s: FleetStatus) -> String {
        let now = model.now
        var t = "\(a.alias) has used \(Fmt.pct(a.sevenDay?.pct)) of its week"
        if let p = a.sevenDay?.pct, let e = a.sevenDay?.expectedPct {
            let d = Int((p - e).rounded())
            t += d > 0 ? ", \(d) over an even pace of \(Int(e.rounded()))" : d < 0 ? ", \(-d) under an even pace of \(Int(e.rounded()))" : ", right on pace"
        }
        t += "."
        if let e = a.earlyReset, let at = e.at?.date, let b = e.back {
            t += " \(e.isCoupon ? "A reset coupon" : "A Fable reset") gave \(Int(b.rounded()))% of the week back \(Fmt.when(at, now: now))."
        }
        let reset = a.sevenDay?.resetsAt?.date
        if a.sevenDay?.willLastToReset == false, let o = a.sevenDay?.projectedExhaustionAt?.date, let r = reset, o < r {
            t += " At the pace all your Macs use accounts, it runs out \(Fmt.roughly(o, now: now)), before its \(Fmt.when(r, now: now)) reset."
        } else if let r = reset {
            t += " It resets \(Fmt.when(r, now: now))."
        }
        if let h = a.sevenDay?.hoursLeft, (a.sevenDay?.pct ?? 0) < 99 { t += " About \(Fmt.useLeft(h)) of use left." }
        if let f = a.fable?.pct { t += " Fable is at \(Int(f.rounded()))%." }
        let elsewhere = Rules.deadOn(a.email, org: a.organizationUuid, in: s, now: now).filter { $0 != s.thisMac?.displayName }
        if !elsewhere.isEmpty { t += " Needs a login on \(elsewhere.joined(separator: ", "))." }
        return t
    }

    // MARK: week so far

    private func burnSub(_ s: FleetStatus) -> String {
        guard let a = model.activeHere else { return "" }
        return "\(a.alias), against an even pace"
    }

    @ViewBuilder private func burnUp(_ s: FleetStatus) -> some View {
        if let a = model.activeHere, let reset = a.sevenDay?.resetsAt?.date {
            let start = reset.addingTimeInterval(-7 * 86400)
            let c = model.character(a.alias)
            let pts = model.history?.series(alias: a.alias, since: start) ?? []
            let used = a.sevenDay?.pct ?? 0
            let out = a.sevenDay?.willLastToReset == false ? a.sevenDay?.projectedExhaustionAt?.date : nil
            VStack(alignment: .leading, spacing: 6) {
                Chart {
                    LineMark(x: .value("t", start), y: .value("pace", 0), series: .value("s", "pace"))
                        .foregroundStyle(Color(hex: 0x8FD0F6)).lineStyle(StrokeStyle(lineWidth: 2.5, dash: [2, 6]))
                    LineMark(x: .value("t", reset), y: .value("pace", 100), series: .value("s", "pace"))
                        .foregroundStyle(Color(hex: 0x8FD0F6)).lineStyle(StrokeStyle(lineWidth: 2.5, dash: [2, 6]))
                    if let out, out < reset {
                        RectangleMark(xStart: .value("a", out), xEnd: .value("b", reset), yStart: .value("y0", 0), yEnd: .value("y1", 100))
                            .foregroundStyle(DS.bad.opacity(0.1))
                        LineMark(x: .value("t", model.now), y: .value("p", used), series: .value("s", "ahead"))
                            .foregroundStyle(DS.main(c)).lineStyle(StrokeStyle(lineWidth: 2.5, dash: [2, 6]))
                        LineMark(x: .value("t", out), y: .value("p", 100), series: .value("s", "ahead"))
                            .foregroundStyle(DS.main(c)).lineStyle(StrokeStyle(lineWidth: 2.5, dash: [2, 6]))
                    }
                    ForEach(Array(pts.enumerated()), id: \.offset) { _, p in
                        AreaMark(x: .value("t", p.at), y: .value("used", p.pct), series: .value("s", "used"))
                            .foregroundStyle(DS.main(c).opacity(0.15))
                        LineMark(x: .value("t", p.at), y: .value("used", p.pct), series: .value("s", "used"))
                            .foregroundStyle(DS.main(c)).lineStyle(StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                    }
                    PointMark(x: .value("t", model.now), y: .value("now", used))
                        .foregroundStyle(DS.ink).symbolSize(70)
                        .annotation(position: .top, alignment: .trailing) {
                            Text("Now \(Int(used.rounded()))%").font(DS.font(11, .heavy)).foregroundStyle(DS.card)
                                .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(DS.ink))
                        }
                }
                .chartXScale(domain: start...reset)
                .chartYScale(domain: 0...100)
                .chartYAxis { AxisMarks(values: [0, 50, 100]) { AxisGridLine(); AxisValueLabel() } }
                .chartXAxis {
                    AxisMarks(values: .stride(by: .day)) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.weekday(.abbreviated))
                    }
                }
                .frame(height: 210)
                if let first = model.history?.firstReading, first > start {
                    Text("History starts \(Fmt.day(first)); the line fills in as the week goes on. Dashed blue = even pace.")
                        .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
                } else {
                    Text("Dashed blue = even pace. Dashed colour = where this speed leads.")
                        .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
                }
            }
        } else {
            EmptyLine(text: "No week reading for this Mac's account yet.")
        }
    }

    // MARK: who runs out when

    private func lanesSub(_ s: FleetStatus) -> String {
        let now = model.now
        if let dry = s.outlook?.lastsUntil?.date {
            let back = s.accounts.compactMap { u -> (String, Date)? in
                guard let r = u.sevenDay?.resetsAt?.date, r > dry else { return nil }
                return (u.alias, r)
            }.min { $0.1 < $1.1 }
            return "All used up \(Fmt.roughly(dry, now: now))" + (back.map { ", until \($0.0) is back \(Fmt.when($0.1, now: now))" } ?? "")
        }
        let outs = s.accounts.compactMap { u -> (String, Date)? in
            guard !s.macs(on: u.alias).isEmpty, u.sevenDay?.willLastToReset == false,
                  let o = u.sevenDay?.projectedExhaustionAt?.date, let r = u.sevenDay?.resetsAt?.date, o < r else { return nil }
            return (u.alias, o)
        }.sorted { $0.1 < $1.1 }
        if let f = outs.first { return "\(f.0) goes first, \(Fmt.roughly(f.1, now: now))" }
        return "Every account in use lasts to its reset"
    }

    /// One row per account: the week used as a meter (the only filled bar), then a thin
    /// calendar line for the next 7 days with its reset and, when it won't last, the
    /// projected limit marked and labelled.
    private func lanes(_ s: FleetStatus) -> some View {
        let now = model.now
        let rows = Rules.sortedAccounts(s)
        let lead: CGFloat = 190
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(rows) { u in
                let c = model.character(u.alias)
                let reset = u.resetsAt
                let used = u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct
                let capped = (used ?? 0) >= 99
                let out: Date? = capped ? now : (!u.usesWindows && u.sevenDay?.willLastToReset == false ? u.sevenDay?.projectedExhaustionAt?.date : nil)
                HStack(alignment: .center, spacing: 14) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(u.title).font(DS.font(12, .bold)).lineLimit(1)
                            Spacer(minLength: 4)
                            if !capped, let h = u.sevenDay?.hoursLeft, !u.usesWindows {
                                Text("\(Fmt.useLeft(h)) left").font(DS.font(10, .semibold)).foregroundStyle(DS.muted).lineLimit(1)
                            }
                        }
                        Meter(label: nil, used: used, pace: nil, tint: DS.main(c), big: false)
                    }
                    .frame(width: lead)
                    timeline(c, reset: reset, out: out, capped: capped)
                }
                .help(laneNote(u, out: out, reset: reset, capped: capped)
                      + (u.isGrok ? "\n" + u.grokFreshness(now: now, checkedAt: s.checkedAt?.date) : ""))
            }
            HStack(spacing: 14) {
                HStack(spacing: 10) {
                    HStack(spacing: 4) { Circle().strokeBorder(DS.muted, lineWidth: 2).frame(width: 8, height: 8); Text("reset") }
                    HStack(spacing: 4) { Circle().fill(DS.bad).frame(width: 7, height: 7); Text("projected limit") }
                }
                .frame(width: lead, alignment: .leading)
                HStack { Text("now"); Spacer(); Text("+3 days"); Spacer(); Text("+7 days") }
            }
            .font(DS.font(10, .semibold)).foregroundStyle(DS.faint)
            if let o = s.outlook, o.isFleet, let f = o.fleetPerHour {
                Text(paceNote(f, o.inUsePerHour))
                    .font(DS.font(10, .semibold)).foregroundStyle(DS.faint).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Where the estimate comes from, in one line under the lanes.
    private func paceNote(_ fleet: Double, _ inUse: Double?) -> String {
        let day = Int((fleet * 24).rounded())
        var t = "From the last 3 days: your Macs use about \(day)% of one account a day"
        if let u = inUse { t += ", about \(Int(u.rounded()))% an hour while you work on one" }
        return t + ". When an account runs out, instant swap moves to the one with the most room."
    }

    /// The next 7 days as a thin line: day ticks, the reset (below the line) and the
    /// projected limit (above it, red), with the stretch between them drawn red.
    private func timeline(_ c: OverclaudeCore.Character, reset: Date?, out: Date?, capped: Bool) -> some View {
        let now = model.now
        let span: TimeInterval = 7 * 86400
        return GeometryReader { g in
            let w = g.size.width
            let x: (Date) -> CGFloat = { d in CGFloat(min(1, max(0, d.timeIntervalSince(now) / span))) * w }
            let mid: CGFloat = 19
            ZStack(alignment: .topLeading) {
                Rectangle().fill(DS.line).frame(width: w, height: 2).position(x: w / 2, y: mid)
                ForEach(0..<8, id: \.self) { d in
                    Rectangle().fill(DS.line).frame(width: 1, height: 6).position(x: min(w - 0.5, CGFloat(d) / 7 * w + 0.5), y: mid)
                }
                if let out, let reset, out < reset {
                    // Empty from the limit to the reset.
                    Rectangle().fill(DS.bad.opacity(0.45)).frame(width: max(2, x(reset) - x(out)), height: 2)
                        .position(x: (x(out) + x(reset)) / 2, y: mid)
                    Circle().fill(DS.bad).frame(width: 9, height: 9).position(x: max(4.5, x(out)), y: mid)
                    laneLabel(capped ? "used up now" : "limit \(Fmt.roughly(out, now: now))", at: x(out), width: w, y: 6, color: DS.bad)
                }
                if let reset {
                    Circle().fill(DS.card).overlay(Circle().strokeBorder(DS.main(c), lineWidth: 2.5))
                        .frame(width: 11, height: 11).position(x: min(w - 5.5, max(5.5, x(reset))), y: mid)
                    laneLabel("reset \(Fmt.when(reset, now: now))", at: x(reset), width: w, y: 32, color: DS.muted)
                } else {
                    laneLabel("reset unknown", at: w / 2, width: w, y: 32, color: DS.faint)
                }
            }
        }
        .frame(height: 38)
        .animation(Motion.fill, value: out)
        .animation(Motion.fill, value: reset)
    }

    /// A marker's label, kept inside the line's width (left-aligned near the start,
    /// right-aligned near the end).
    private func laneLabel(_ t: String, at x: CGFloat, width w: CGFloat, y: CGFloat, color: Color) -> some View {
        let half: CGFloat = 70
        let align: Alignment = x < half ? .leading : (x > w - half ? .trailing : .center)
        let cx = align == .leading ? max(0, x - 4) + half : (align == .trailing ? min(w, x + 4) - half : x)
        return Text(t).font(DS.font(10, .semibold)).foregroundStyle(color).lineLimit(1)
            .frame(width: half * 2, alignment: align)
            .position(x: cx, y: y)
    }

    private func laneNote(_ u: UsageEntry, out: Date?, reset: Date?, capped: Bool) -> String {
        let now = model.now
        let coupon = (u.earlyResetText(now: now) ?? u.couponsLeftText(now: now)).map { " · \($0)" } ?? ""
        if capped { return "Used up · back \(Fmt.when(reset, now: now))" + coupon }
        if let out, let reset, out < reset {
            return "Runs out \(Fmt.roughly(out, now: now)) · resets \(Fmt.when(reset, now: now))"
            + (u.sevenDay?.hoursLeft.map { " · \(Fmt.useLeft($0)) of use left" } ?? "") + coupon
        }
        return "\(Fmt.pct(u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct)) · " + (reset.map { "resets \(Fmt.when($0, now: now))" } ?? "reset unknown") + coupon
    }

    // MARK: devices on each account

    private func devicesBlock(_ s: FleetStatus, _ w: CGFloat) -> some View {
        DashCard(title: "Devices on each account",
                 sub: byAccount ? "Who is using each account now, who is signed in, and where it needs a login"
                                : "Which account each Mac is on, and its logins") {
            Segmented(options: [(true, "By account"), (false, "Grid")], selection: $byAccount, height: 26, track: DS.row)
        } content: {
            Group {
                if byAccount {
                    accountCards(s, w).transition(.opacity.combined(with: .scale(scale: 0.99, anchor: .top)))
                } else {
                    ScrollView(.horizontal, showsIndicators: false) { matrix(s) }
                        .transition(.opacity.combined(with: .scale(scale: 0.99, anchor: .top)))
                }
            }
            Text("Claude logins on your Macs; use on claude.ai or the phone counts toward the week but isn't listed.")
                .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
        }
    }

    private func accountCards(_ s: FleetStatus, _ w: CGFloat) -> some View {
        let list = Rules.sortedAccounts(s)
        let per = Space.inner(w) >= 760 ? 2 : 1
        let rows = stride(from: 0, to: list.count, by: per).map { Array(list[$0..<min($0 + per, list.count)]) }
        return VStack(spacing: Space.gutter) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(alignment: .top, spacing: Space.gutter) {
                    ForEach(r) { u in
                        if u.usesWindows { codexDeviceCard(u, s) } else { accountCard(u, s) }
                    }
                    if r.count < per { Color.clear.frame(maxWidth: .infinity) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Codex and Grok cards follow the Claude card: face, name, one line under it,
    /// the side label, one meter, then where it is set up in one line.
    private func codexDeviceCard(_ u: UsageEntry, _ s: FleetStatus) -> some View {
        let c = model.character(u.alias)
        let states = s.allMacs.map { ($0, codexSetup(u, $0)) }
        let setUp = states.filter { $0.1 != nil && $0.1 != "unknown" }
        let missing = states.filter { $0.1 == nil }.map(\.0.displayName)
        let unknown = states.filter { $0.1 == "unknown" }.map(\.0.displayName)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Face(character: c, mood: Rules.mood(u, in: s, now: model.now), size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(u.title).font(DS.font(14, .heavy))
                    Text(u.isGrok ? "Not tied to a Mac"
                         : setUp.isEmpty ? "Not set up on a Mac" : "Set up on \(setUp.count) Mac\(setUp.count == 1 ? "" : "s")")
                        .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                }
                Spacer()
                Text(u.sideLabel).font(DS.font(10.5, .semibold)).foregroundStyle(Meter.color(u.sidePct, tint: DS.muted))
            }
            Meter(label: nil, used: u.codexWindow?.pct, pace: nil, tint: DS.main(c), big: false)
                .help(u.isGrok ? u.grokFreshness(now: model.now, checkedAt: s.checkedAt?.date) : "")
            if u.isCodex {
                if !setUp.isEmpty {
                    section("SET UP ON")
                    Text(setUp.map { $0.0.displayName + ($0.1!.isEmpty ? "" : " (\($0.1!))") }.joined(separator: " · "))
                        .font(DS.font(11, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
                }
                if !missing.isEmpty {
                    Text("Not set up on " + missing.joined(separator: ", ")).font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
                }
                if !unknown.isEmpty {
                    Text("Can't check " + unknown.joined(separator: ", ") + " right now").font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
                }
            }
        }
        .padding(Space.stack)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardChrome(fill: DS.canvas, radius: DS.radiusInner)
    }

    /// nil: not set up there; "unknown": the Mac didn't answer; otherwise a short
    /// note ("" when there's nothing to add).
    private func codexSetup(_ u: UsageEntry, _ mac: MacStatus) -> String? {
        guard mac.online == true, mac.codexProfiles != nil, let s = model.status else { return "unknown" }
        guard let seat = s.codexSeats(u).first(where: { $0.mac.id == mac.id })?.seat else { return nil }
        return seat.active == true ? "new sessions" : ""
    }

    private func accountCard(_ u: UsageEntry, _ s: FleetStatus) -> some View {
        let c = model.character(u.alias)
        let now = model.now
        let entries: [(mac: MacStatus, acct: MacAccount?)] = s.allMacs.map { m in
            (m, (m.accounts ?? []).first { a in
                (u.email != nil && a.isAccount(u)) || a.alias == u.alias })
        }
        let suspect = Set(u.suspectOn ?? [])
        let using = entries.filter { $0.mac.online != false && $0.mac.activeAlias == u.alias }
        let dead = entries.filter { e in
            guard let a = e.acct else { return false }
            return a.status == "relogin_required" || (a.loginExpiresAt.map { $0.date <= now } ?? false)
        }
        let deadNames = Set(dead.map(\.mac.name))
        let signedIn = entries.filter { $0.acct != nil && !using.map(\.mac.name).contains($0.mac.name) && !deadNames.contains($0.mac.name) }
        let absent = entries.filter { $0.acct == nil }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Face(character: c, mood: Rules.mood(u, in: s, now: now), size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(u.title).font(DS.font(14, .heavy))
                    Text(using.isEmpty ? "No Mac on it" : "\(using.count) Mac\(using.count == 1 ? "" : "s") on it · \(using.reduce(0) { $0 + ($1.mac.sessions ?? 0) }) sessions")
                        .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                }
                Spacer()
                if let f = u.fable?.pct {
                    Text("Fable \(Int(f.rounded()))%").font(DS.font(10.5, .semibold)).foregroundStyle(Meter.color(f, tint: DS.muted))
                }
            }
            Meter(label: nil, used: u.sevenDay?.pct, pace: u.sevenDay?.expectedPct, tint: DS.main(c), big: false)
            if !using.isEmpty {
                section("USING IT NOW")
                ForEach(using, id: \.mac.id) { e in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Circle().fill(DS.main(c)).frame(width: 8, height: 8)
                            Text(e.mac.displayName).font(DS.font(12, .bold))
                            Text("\(e.mac.busy ?? 0)/\(e.mac.sessions ?? 0) busy").font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                            Spacer()
                            if let d = e.acct?.loginExpiresAt?.date { Text("login to \(Fmt.day(d))").font(DS.font(10, .medium)).foregroundStyle(DS.faint) }
                        }
                        if suspect.contains(e.mac.name) {
                            Label("Its live login reads another account: the switch there didn't take", systemImage: "exclamationmark.triangle.fill")
                                .font(DS.font(10.5, .bold)).foregroundStyle(DS.bad)
                        }
                    }
                }
            }
            if !signedIn.isEmpty {
                section("SIGNED IN, NOT USING")
                Text(signedIn.map { e in e.mac.displayName + (e.acct?.loginExpiresAt?.date).map { " (to \(Fmt.day($0)))" }.orEmpty }.joined(separator: " · "))
                    .font(DS.font(11, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
            }
            if !dead.isEmpty {
                section("NEEDS A NEW LOGIN")
                ForEach(dead, id: \.mac.id) { e in
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(DS.bad)
                        Text(e.mac.displayName).font(DS.font(11.5, .bold)).foregroundStyle(DS.bad)
                        if e.acct?.active == true {
                            // The account in use there: swap-guard login refuses it.
                            Text("in use: /login in Claude Code there").font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                        } else if let n = e.acct?.number {
                            Text("swap-guard login \(n)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(DS.muted)
                            Spacer(minLength: 4)
                            CopyButton(text: "swap-guard login \(n)")
                        } else {
                            Text("sign in again there").font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                        }
                    }
                }
            }
            if !absent.isEmpty {
                Text("Not signed in on " + absent.map(\.mac.displayName).joined(separator: ", "))
                    .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
            }
        }
        .padding(Space.stack)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardChrome(stroke: using.isEmpty ? DS.line : DS.main(c).opacity(0.55), fill: using.isEmpty ? DS.canvas : DS.card,
                    radius: DS.radiusInner, lineWidth: using.isEmpty ? 1 : 1.5)
    }

    private func section(_ t: String) -> some View {
        GroupLabel(text: t).padding(.top, 2)
    }

    // MARK: accounts × Macs

    private func matrix(_ s: FleetStatus) -> some View {
        let macs = s.allMacs
        let accts = Rules.sortedAccounts(s)
        return Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                Text("")
                ForEach(macs) { m in macHeader(m) }
            }
            ForEach(accts) { u in
                GridRow {
                    HStack(spacing: 8) {
                        Face(character: model.character(u.alias), mood: Rules.mood(u, in: s, now: model.now), size: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(u.title).font(DS.font(12, .bold))
                            Text("\(Fmt.pct(u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct)) used").font(DS.font(10, .semibold)).foregroundStyle(Meter.color(u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct, tint: DS.muted))
                        }
                    }
                    .frame(width: 150, alignment: .leading)
                    ForEach(macs) { m in
                        if u.usesWindows {
                            let note = gridNote(u, m)
                            Text(note).font(DS.font(11, .medium)).foregroundStyle(note == "Set up" || note.hasPrefix("Set up (") ? DS.muted : DS.faint).lineLimit(2)
                                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                .help(note)
                        } else { cell(u, m) }
                    }
                }
            }
        }
    }

    /// A Codex/Grok cell in the grid, in the card's words.
    private func gridNote(_ u: UsageEntry, _ m: MacStatus) -> String {
        guard u.isCodex else { return "–" }
        switch codexSetup(u, m) {
        case nil: return "Not set up"
        case "unknown"?: return "Can't check"
        case ""?: return "Set up"
        case let n?: return "Set up (\(n))"
        }
    }

    private func macHeader(_ m: MacStatus) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Circle().fill(m.online == false ? DS.bad : DS.good).frame(width: 7, height: 7)
                Text(m.displayName).font(DS.font(12, .heavy))
            }
            Text(macLine(m)).font(DS.font(10, .medium)).foregroundStyle(DS.muted).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func macLine(_ m: MacStatus) -> String {
        let age = m.dataAge(now: model.now, checkedAt: model.status?.checkedAt?.date)
        if m.online == false { return "not answering" + (age.map { " · last read \(Fmt.age($0)) ago" } ?? "") }
        var parts = ["\(m.busy ?? 0)/\(m.sessions ?? 0) busy"]
        if let k = m.kit { parts.append(k) }
        if let age, age > 300 { parts.append("\(Fmt.age(age)) old") }
        return parts.joined(separator: " · ")
    }

    private func cell(_ u: UsageEntry, _ m: MacStatus) -> some View {
        let acct = (m.accounts ?? []).first { u.email != nil && $0.isAccount(u) }
            ?? (m.accounts ?? []).first { $0.alias == u.alias }
        let c = model.character(u.alias)
        let now = model.now
        let active = m.activeAlias == u.alias && m.online != false
        let dead = acct.map { $0.status == "relogin_required" || ($0.loginExpiresAt.map { $0.date <= now } ?? false) } ?? false
        let ends = acct?.loginExpiresAt?.date
        let soon = ends.map { $0.timeIntervalSince(now) < Rules.loginSoon } ?? false
        let text: String
        let color: Color
        if acct == nil { text = "not signed in"; color = DS.faint }
        else if dead { text = "sign in again"; color = DS.bad }
        else if active && (u.suspectOn ?? []).contains(m.name) { text = "says on it · reads another"; color = DS.bad }
        else if active { text = "on it · \(m.sessions ?? 0) session\(m.sessions == 1 ? "" : "s")"; color = DS.ink(c) }
        else if let e = ends { text = "login to \(Fmt.day(e))"; color = soon ? DS.warn : DS.muted }
        else { text = "signed in"; color = DS.muted }
        return HStack(spacing: 5) {
            if active { Circle().fill(DS.main(c)).frame(width: 8, height: 8) }
            else if dead { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9)).foregroundStyle(DS.bad) }
            Text(text).font(DS.font(11, active || dead ? .bold : .medium)).foregroundStyle(color).lineLimit(1)
        }
        .padding(.horizontal, 9).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DS.radiusChip, style: .continuous).fill(active ? DS.wash(c) : DS.card))
        .help(ends.map { "Login ends \(Fmt.day($0))" } ?? "")
    }

    // MARK: sessions

    private func sessionsSub(_ s: FleetStatus) -> String {
        let all = s.allMacs.flatMap { $0.sessionList ?? [] }
        let busy = all.filter(\.isBusy).count
        return "\(all.count) open, \(busy) busy · recent Codex sessions may have ended"
    }

    private func sessions(_ s: FleetStatus, _ w: CGFloat) -> some View {
        let macs = s.allMacs
        let cols = Space.wide(w) ? max(1, min(3, macs.count)) : 1
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.gutter, alignment: .top), count: cols),
                         alignment: .leading, spacing: Space.gutter) {
            ForEach(macs) { m in macSessions(m) }
        }
    }

    private func macSessions(_ m: MacStatus) -> some View {
        let list = m.sessionList ?? []
        let recent = (m.codexSessions ?? []).filter { model.now.timeIntervalSince1970 - $0.updatedAt < 86400 }.sorted { $0.updatedAt > $1.updatedAt }
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Circle().fill(m.online == false ? DS.bad : DS.good).frame(width: 7, height: 7)
                Text(m.displayName).font(DS.font(12.5, .heavy))
                if let a = m.activeAlias {
                    Text(a).font(DS.font(10, .bold)).foregroundStyle(DS.ink(model.character(a)))
                        .padding(.horizontal, 7).frame(height: 18)
                        .background(Capsule().fill(DS.wash(model.character(a))))
                }
                Spacer(minLength: 4)
                Text("\(list.filter(\.isBusy).count)/\(list.count) busy").font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                if !m.isThisMac, m.online != false {
                    SmallButton("Restart…") { animate(Motion.soft) { model.askRestart(m) } }
                        .disabled(model.restart?.running == true)
                        .help("Restart \(m.displayName) and follow it until Claude works there again")
                }
            }
            .padding(.bottom, 8)
            Divider().overlay(DS.line)
            if list.isEmpty && recent.isEmpty {
                EmptyLine(text: m.online == false ? "Not answering" : "No sessions open").padding(.top, 10)
            }
            ForEach(Array(list.enumerated()), id: \.offset) { i, x in
                HStack(spacing: 8) {
                    Circle().strokeBorder(DS.ink.opacity(0.7), lineWidth: 1.3)
                        .background(Circle().fill(x.isBusy ? DS.ink.opacity(0.7) : .clear))
                        .frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(x.label).font(DS.font(11.5, .semibold)).lineLimit(1).truncationMode(.tail)
                        if x.name != nil, let f = x.cwd ?? Optional(x.folder), f != "~", !f.isEmpty {
                            Text(f).font(DS.font(10, .medium)).foregroundStyle(DS.faint).lineLimit(1).truncationMode(.head)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    ZStack(alignment: .leading) {
                        Capsule().fill(DS.row)
                        Capsule().fill(Meter.color(x.ctxPct, tint: DS.faint)).frame(width: max(2, 56 * min(1, (x.ctxPct ?? 0) / 100)))
                    }
                    .frame(width: 56, height: 5)
                    Text(x.ctxPct.map { "\(Int($0))%" } ?? "–").font(DS.font(10.5, .bold)).foregroundStyle(DS.muted).monospacedDigit()
                        .frame(width: 32, alignment: .trailing)
                }
                .padding(.vertical, 7)
                .help("\(x.label)\n\(x.cwd ?? "")\n\(x.isBusy ? "Working now" : "Idle") · \(x.ctxPct.map { "\(Int($0))% of its context used" } ?? "context unknown")")
                if i < list.count - 1 { Divider().overlay(DS.line.opacity(0.6)) }
            }
            ForEach(Array(recent.prefix(6).enumerated()), id: \.offset) { i, session in
                if i > 0 || !list.isEmpty { Divider().overlay(DS.line.opacity(0.6)) }
                HStack(spacing: 8) {
                    Circle().strokeBorder(DS.ink.opacity(0.7), lineWidth: 1.3).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(CodexDisplayName.forProfile(session.profile)).font(DS.font(11.5, .semibold)).lineLimit(1)
                        Text("Codex session · \(String(session.file.replacingOccurrences(of: ".jsonl", with: "").suffix(8)))")
                            .font(DS.font(10, .medium)).foregroundStyle(DS.faint).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Text(Fmt.when(Date(timeIntervalSince1970: session.updatedAt), now: model.now))
                        .font(DS.font(10.5, .bold)).foregroundStyle(DS.muted).lineLimit(1)
                }
                .padding(.vertical, 7)
                .help("Last updated \(Fmt.when(Date(timeIntervalSince1970: session.updatedAt), now: model.now)); it may have ended")
            }
        }
    }

    // MARK: log

    private func log(_ s: FleetStatus) -> some View {
        let now = model.now
        var items: [(Date, String, String, Bool)] = []   // when, title, detail, ahead
        for e in model.history?.swaps(since: now.addingTimeInterval(-7 * 86400)) ?? [] {
            items.append((e.at, "\(e.mac): \(e.from) → \(e.to)", e.by.map { "by \($0)" } ?? "swap", false))
        }
        for u in s.accounts {
            if let r = u.sevenDay?.resetsAt?.date, r > now, r.timeIntervalSince(now) < 3 * 86400 {
                items.append((r, "\(u.displayName) resets", "week back to 0%", true))
            }
            if let e = Rules.loginEnds(u.email, org: u.organizationUuid, in: s), e.date > now, e.date.timeIntervalSince(now) < 14 * 86400 {
                items.append((e.date, "\(u.displayName) login ends", "on \(e.mac)", true))
            }
        }
        // Codex and Grok: one row, for the window that binds, like Claude's week.
        for u in s.windowAccounts {
            if let w = u.codexWindow, let r = w.resetsAt?.date, r > now, r.timeIntervalSince(now) < 3 * 86400 {
                items.append((r, "\(u.displayName) resets", "\(w.label ?? "limit") back to 0%", true))
            }
            if u.couponsLeftText(now: now) != nil, let e = u.resetCoupons?.expiresAt?.date, e.timeIntervalSince(now) < 14 * 86400 {
                items.append((e, "\(u.displayName) reset coupon expires", "\(Fmt.count(u.resetCoupons?.left ?? 1, "coupon")) not used yet", true))
            }
        }
        let ahead = items.filter(\.3).sorted { $0.0 < $1.0 }
        let past = items.filter { !$0.3 }.sorted { $0.0 > $1.0 }
        return VStack(alignment: .leading, spacing: 8) {
            if !ahead.isEmpty { GroupLabel(text: "Coming up") }
            ForEach(Array(ahead.prefix(4).enumerated()), id: \.offset) { _, i in logRow(i.0, i.1, i.2, now) }
            GroupLabel(text: "Swaps").padding(.top, ahead.isEmpty ? 0 : 8)
            if past.isEmpty { Text("None in the last 7 days.").font(DS.font(11, .medium)).foregroundStyle(DS.muted) }
            ForEach(Array(past.prefix(max(2, 6 - min(4, ahead.count))).enumerated()), id: \.offset) { _, i in logRow(i.0, i.1, i.2, now) }
            if past.count > max(2, 6 - min(4, ahead.count)) {
                Button {
                    model.show(.history)
                } label: {
                    HStack(spacing: 3) {
                        Text("All swaps in History")
                        Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                    }
                    .font(DS.font(11, .bold)).foregroundStyle(DS.muted)
                }
                .buttonStyle(.press)
            }
        }
    }

    private func logRow(_ at: Date, _ title: String, _ detail: String, _ now: Date) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(Fmt.when(at, now: now)).font(DS.font(10.5, .bold)).foregroundStyle(DS.muted).frame(width: 96, alignment: .leading)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(DS.font(12, .bold)).lineLimit(1)
                Text(detail).font(DS.font(10, .medium)).foregroundStyle(DS.muted)
            }
        }
    }

    // MARK: when you work

    private var heatSub: String {
        guard let f = model.history?.firstReading else { return "Busy sessions on this Mac by hour" }
        return "Busy sessions on this Mac by hour · readings since \(Fmt.day(f))"
    }

    private var heat: some View {
        let g = model.history?.busyGrid(since: model.now.addingTimeInterval(-7 * 86400)) ?? Array(repeating: Array(repeating: nil, count: 24), count: 7)
        let peak = max(1, g.flatMap { $0.compactMap { $0 } }.max() ?? 1)
        let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        return VStack(alignment: .leading, spacing: 3) {
            ForEach(0..<7, id: \.self) { d in
                HStack(spacing: 3) {
                    Text(days[d]).font(DS.font(10.5, .bold)).foregroundStyle(DS.muted).frame(width: 32, alignment: .leading)
                    ForEach(0..<24, id: \.self) { h in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(heatColor(g[d][h], peak: peak))
                            .frame(height: 16)
                            .help(g[d][h].map { String(format: "%@ %02d:00 · %.1f busy", days[d], h, $0) } ?? "no reading")
                    }
                }
            }
            HStack(spacing: 3) {
                Text("").frame(width: 32)
                ForEach(0..<24, id: \.self) { h in
                    Text(h % 6 == 0 ? "\(h)" : "").font(DS.font(9.5, .semibold)).foregroundStyle(DS.faint).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func heatColor(_ v: Double?, peak: Double) -> Color {
        guard let v else { return DS.card }
        let f = v / peak
        if v <= 0 { return DS.line }
        if f < 0.4 { return DS.heat[0] }
        if f < 0.7 { return DS.heat[1] }
        if f < 1 { return DS.heat[2] }
        return DS.heat[3]
    }

}

private extension Optional where Wrapped == String {
    var orEmpty: String { self ?? "" }
}

/// Session folders as small chips that wrap (filled dot = busy).
struct FlowText: View {
    let items: [(String, Bool)]
    var body: some View {
        FlowLayout(spacing: 5) {
            ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                HStack(spacing: 4) {
                    Circle().strokeBorder(DS.ink.opacity(0.7), lineWidth: 1.2)
                        .background(Circle().fill(it.1 ? DS.ink.opacity(0.7) : .clear)).frame(width: 6, height: 6)
                    Text(it.0).font(DS.font(10.5, .semibold)).lineLimit(1)
                }
                .padding(.horizontal, 7).frame(height: 20)
                .background(Capsule().fill(DS.row))
            }
        }
    }
}

/// Lays children out left to right, wrapping to new lines.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: min(widest, maxW), height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

/// The dashboard's sidebar: the app's name under the window buttons, the pages, and at
/// the bottom when the numbers were read (with Refresh) and Settings. Icons only when
/// the window is narrow (each with its name as a tooltip).
struct Sidebar: View {
    @ObservedObject var model: AppModel
    let compact: Bool

    var body: some View {
        VStack(alignment: compact ? .center : .leading, spacing: 2) {
            // The window's close / minimise / zoom buttons sit in the top 40 pt.
            Color.clear.frame(height: 40)
            if !compact {
                Text("Huddle").font(DS.font(15, .heavy)).padding(.horizontal, 10).padding(.bottom, 12)
            } else {
                Color.clear.frame(height: 8)
            }
            ForEach(DashboardPage.allCases.filter { $0 != .settings }) { p in item(p) }
            Spacer(minLength: 16)
            updated
            item(.settings)
        }
        .padding(.horizontal, compact ? 12 : 12)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DS.card)
    }

    private func item(_ p: DashboardPage) -> some View {
        let on = model.page == p
        return Button { animate(Motion.soft) { model.show(p) } } label: {
            HStack(spacing: 9) {
                Image(systemName: p.icon).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(on ? DS.ink : DS.muted)
                    .frame(width: 20)
                if !compact {
                    Text(p.title).font(DS.font(13, on ? .heavy : .semibold)).foregroundStyle(on ? DS.ink : DS.muted)
                    Spacer(minLength: 4)
                    Text("⌘" + String(p.key)).font(DS.font(10.5, .semibold)).foregroundStyle(DS.faint.opacity(on ? 1 : 0.7))
                }
            }
            .padding(.horizontal, compact ? 0 : 10)
            .frame(maxWidth: compact ? 44 : .infinity, minHeight: 32)
            .frame(width: compact ? 44 : nil)
            .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(on ? DS.row : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverRow(radius: DS.radiusSmall, inset: 0)
        .keyboardShortcut(KeyEquivalent(p.key), modifiers: .command)
        .help(compact ? p.title + "  ⌘" + String(p.key) : "")
        .accessibilityLabel(p.title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    /// When the Macs were last read, and Refresh: one place for every page.
    private var updated: some View {
        let busy = model.loading || model.loadingInsights || model.loadingBurn
        let failed = model.error != nil && model.status != nil && !model.loading
        let age = model.lastRead.map { "Updated \(Fmt.age(model.now.timeIntervalSince($0))) ago" } ?? "Not read yet"
        let tip = failed ? "Couldn't update: \(model.error ?? "")" : age
        return VStack(alignment: .leading, spacing: 6) {
            if !compact {
                HStack(spacing: 5) {
                    if failed { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)) }
                    Text(failed ? "Couldn't update" : age).lineLimit(1)
                }
                .font(DS.font(11, .semibold)).foregroundStyle(failed ? DS.warn : DS.muted)
                .help(tip)
            }
            Button { model.refreshAll() } label: {
                HStack(spacing: 6) {
                    SpinningIcon(name: "arrow.clockwise", spinning: busy, size: 10.5)
                    if !compact { Text("Refresh").font(DS.font(11.5, .bold)) }
                }
                .foregroundStyle(failed && compact ? DS.warn : DS.ink)
                .padding(.horizontal, compact ? 0 : 11).frame(width: compact ? 32 : nil, height: 26)
                .background(Capsule().fill(DS.card)).overlay(Capsule().strokeBorder(DS.line))
            }
            .buttonStyle(.press)
            .help(compact ? tip + " · Refresh ⌘R" : "Refresh ⌘R")
        }
        .padding(.horizontal, compact ? 0 : 10)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
    }
}
