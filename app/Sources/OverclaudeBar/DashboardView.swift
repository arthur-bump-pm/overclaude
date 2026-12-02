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
    static let size = NSSize(width: 940, height: 720)

    /// Now = what to act on; History = how the past weeks went, across every Mac.
    @State private var tab: Tab = {
        CommandLine.arguments.contains("--dashboard-burn") ? .burn : CommandLine.arguments.contains("--dashboard-history") ? .history : .now
    }()
    enum Tab: String, CaseIterable { case now = "Now", history = "History", burn = "Burn" }
    /// Which way the content slides when the tab changes (History is to the right).
    @State private var slideFrom: Edge = .trailing
    /// When the window opened (the first read's timer counts from here).
    @State private var openedAt = Date()

    /// Set when rendered to an image: lay out at this width without measuring.
    var fixedWidth: CGFloat? = nil

    var body: some View {
        if let fw = fixedWidth {
            page(fw).frame(width: fw)
        } else {
            GeometryReader { g in page(g.size.width) }
                .frame(minWidth: 420, minHeight: 480)
        }
    }

    private func page(_ w: CGFloat) -> some View {
            VStack(spacing: 0) {
                header(w)
                Divider().overlay(DS.line)
                if let s = model.status {
                    let content = ZStack(alignment: .top) {
                        switch tab {
                        case .now:
                            nowView(s, w).transition(tabTransition)
                        case .history:
                            HistoryView(model: model, width: w).transition(tabTransition)
                        case .burn:
                            BurnView(model: model, width: w).transition(tabTransition)
                        }
                    }
                    if scrolls { ScrollView { content } } else { content }
                } else if let err = model.error, !model.loading {
                    VStack(spacing: 12) {
                        Image(systemName: "wifi.exclamationmark").font(.system(size: 22, weight: .semibold)).foregroundStyle(DS.warn)
                            .frame(width: 48, height: 48).background(Circle().fill(DS.warn.opacity(0.12)))
                        Text("Couldn't read your Macs").font(DS.font(15, .heavy))
                        Text(err).font(DS.font(12, .medium)).foregroundStyle(DS.muted).multilineTextAlignment(.center).frame(maxWidth: 420)
                        Button { Task { await model.refresh() } } label: {
                            Text("Try again").font(DS.font(12.5, .heavy)).foregroundStyle(.white)
                                .padding(.horizontal, 16).frame(height: 32).background(Capsule().fill(DS.button))
                        }
                        .buttonStyle(.press)
                    }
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
        .background(DS.canvas)
        .foregroundStyle(DS.ink)
        .environment(\.colorScheme, .light)
    }

    private var tabTransition: AnyTransition {
        .asymmetric(insertion: .opacity.combined(with: .offset(x: slideFrom == .trailing ? 14 : -14)),
                    removal: .opacity.animation(.easeOut(duration: 0.1)))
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

    // MARK: header

    private func header(_ w: CGFloat) -> some View {
        HStack(spacing: 10) {
            if w >= 560 { Text("Huddle").font(DS.font(15, .heavy)) }
            Segmented(options: Tab.allCases.map { ($0, $0.rawValue) },
                      selection: Binding(get: { tab }, set: { t in
                          let order = Tab.allCases
                          slideFrom = (order.firstIndex(of: t) ?? 0) > (order.firstIndex(of: tab) ?? 0) ? .trailing : .leading
                          tab = t
                          model.burnShown = t == .burn
                      }),
                      look: .light, height: 26, fontSize: 12, track: DS.row) { t in
                if t == .history { model.loadInsights() }
                if t == .burn { model.loadBurn() }
            }
            Spacer()
            if model.error != nil && model.status != nil && !model.loading {
                // A refresh failed while older numbers are on screen: say so, don't just
                // let "Updated" age.
                HStack(spacing: 5) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
                    Text(w >= 640 ? "Couldn't update · numbers from \(model.lastRead.map { Fmt.age(model.now.timeIntervalSince($0)) + " ago" } ?? "earlier")" : "Couldn't update")
                }
                .font(DS.font(11.5, .bold)).foregroundStyle(DS.warn)
                .help(model.error ?? "")
                .transition(.opacity)
            } else if w >= 640 {
                Text(model.lastRead.map { "Updated \(Fmt.age(model.now.timeIntervalSince($0)))" } ?? "")
                    .font(DS.font(11.5, .semibold)).foregroundStyle(DS.muted)
            }
            Button {
                Task { await model.refresh() }
                if tab == .history { model.loadInsights(force: true) }
                if tab == .burn { model.loadBurn(force: true) }
            } label: {
                HStack(spacing: 6) {
                    SpinningIcon(name: "arrow.clockwise", spinning: model.loading || model.loadingInsights || model.loadingBurn, size: 10.5)
                    Text("Refresh").font(DS.font(11.5, .bold))
                }
                .padding(.horizontal, 11).frame(height: 26)
                .background(Capsule().fill(.white)).overlay(Capsule().strokeBorder(DS.line))
            }
            .buttonStyle(.press)
        }
        .padding(.leading, fixedWidth == nil ? 84 : Space.page(w)).padding(.trailing, Space.page(w)).frame(height: 48)
        .background(DS.card)
    }

    // MARK: hero

    private func hero(_ s: FleetStatus, _ w: CGFloat) -> some View {
        let a = model.activeHere
        let c = a.map { model.character($0.alias) } ?? .kapi
        let mood = a.map { Rules.mood($0, in: s, now: model.now) } ?? .happy
        return HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                Text("\(s.thisMac?.displayName ?? "This Mac") is on \(a.map { "\($0.displayName) · \($0.planLabel)" } ?? "no account")")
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
                            Task { await model.move(macTarget: sug.moveTarget, mac: sug.mac, to: sug.to) }
                        } label: {
                            Text(model.moving != nil ? "Moving…" : "Move \(sug.mac) to \(sug.to)")
                                .font(DS.font(12.5, .heavy)).foregroundStyle(.white)
                                .padding(.horizontal, 16).frame(height: 32)
                                .background(Capsule().fill(DS.button))
                                .contentTransition(.opacity)
                        }
                        .buttonStyle(.press).disabled(model.moving != nil)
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
                    let bad = model.toastIsError
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: bad ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(bad ? DS.bad : DS.good)
                        Text(t).font(DS.font(11.5, .medium)).fixedSize(horizontal: false, vertical: true)
                        Button { animate { model.toast = nil } } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 16, height: 16).contentShape(Rectangle())
                        }
                        .buttonStyle(.press).foregroundStyle(DS.muted).help("Dismiss")
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill((bad ? DS.bad : DS.good).opacity(0.08)))
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            Spacer(minLength: 0)
            if w >= 760 { ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.tint(c))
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
                    .background(Capsule().fill(.white)).padding(12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(width: w >= 1000 ? 300 : 220, height: w >= 1000 ? 250 : 190)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .animation(Motion.soft, value: "\(c.rawValue)-\(mood.rawValue)")
            }
        }
        .padding(w < 600 ? 16 : 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DS.radius, style: .continuous).fill(DS.card))
        .overlay(RoundedRectangle(cornerRadius: DS.radius, style: .continuous).strokeBorder(DS.line, lineWidth: 1))
    }

    private func headline(_ a: UsageEntry, _ s: FleetStatus) -> String {
        let now = model.now
        if Rules.deadOn(a.email, in: s, now: now).contains(where: { $0 == s.thisMac?.displayName }) { return "Needs a login" }
        if let r = Rules.room(a), r <= 1 { return "Used up until \(Fmt.when(a.sevenDay?.resetsAt?.date, now: now))" }
        if a.sevenDay?.willLastToReset == false, let o = a.sevenDay?.projectedExhaustionAt?.date {
            return "Runs out \(Fmt.when(o, now: now))"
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
        let reset = a.sevenDay?.resetsAt?.date
        if a.sevenDay?.willLastToReset == false, let o = a.sevenDay?.projectedExhaustionAt?.date, let r = reset, o < r {
            t += " At this speed it runs out \(Fmt.when(o, now: now)), \(Fmt.left(r.timeIntervalSince(o))) before its \(Fmt.when(r, now: now)) reset."
        } else if let r = reset {
            t += " It resets \(Fmt.when(r, now: now))."
        }
        if let f = a.fable?.pct { t += " Fable is at \(Int(f.rounded()))%." }
        let elsewhere = Rules.deadOn(a.email, in: s, now: now).filter { $0 != s.thisMac?.displayName }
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
                            Text("Now \(Int(used.rounded()))%").font(DS.font(11, .heavy)).foregroundStyle(.white)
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
            Text("No week reading for this Mac's account yet.").font(DS.font(12)).foregroundStyle(DS.muted)
        }
    }

    // MARK: who runs out when

    private func lanesSub(_ s: FleetStatus) -> String {
        let now = model.now
        let outs = s.accounts.compactMap { u -> (String, Date)? in
            guard !s.macs(on: u.alias).isEmpty, u.sevenDay?.willLastToReset == false,
                  let o = u.sevenDay?.projectedExhaustionAt?.date, let r = u.sevenDay?.resetsAt?.date, o < r else { return nil }
            return (u.alias, o)
        }.sorted { $0.1 < $1.1 }
        if let f = outs.first { return "\(f.0) goes first, \(Fmt.when(f.1, now: now))" }
        return "Claude accounts in use have no projected early exhaustion"
    }

    private func lanes(_ s: FleetStatus) -> some View {
        let now = model.now
        let span: TimeInterval = 7 * 86400
        let rows = Rules.sortedAccounts(s)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(rows) { u in
                let c = model.character(u.alias)
                let reset = u.resetsAt
                let used = u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct
                let capped = (used ?? 0) >= 99
                let out: Date? = capped ? now : (!u.usesWindows && u.sevenDay?.willLastToReset == false ? u.sevenDay?.projectedExhaustionAt?.date : nil)
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(u.usesWindows && u.alias == "codex" ? CodexDisplayName.primary(fallback: "Codex") : u.displayName).font(DS.font(12, .bold))
                        Spacer()
                        Text(laneNote(u, out: out, reset: reset, capped: capped)).font(DS.font(10.5, .semibold))
                            .foregroundStyle(out != nil && !capped ? DS.bad : DS.muted)
                    }
                    GeometryReader { g in
                        let x: (Date?) -> CGFloat = { d in
                            guard let d else { return g.size.width }
                            return CGFloat(min(1, max(0, d.timeIntervalSince(now) / span))) * g.size.width
                        }
                        let rx = x(reset)
                        ZStack(alignment: .leading) {
                            Capsule().fill(DS.row).frame(width: g.size.width)
                            if let out, let reset, out < reset {
                                Capsule().fill(DS.main(c)).frame(width: max(8, x(out)))
                                Capsule().fill(DS.bad.opacity(0.22)).frame(width: max(0, rx - x(out))).offset(x: x(out))
                            } else if reset != nil {
                                Capsule().fill(DS.main(c).opacity(0.9)).frame(width: max(8, rx))
                            }
                            if reset != nil {
                                Circle().fill(.white).overlay(Circle().strokeBorder(DS.main(c), lineWidth: 2.5))
                                    .frame(width: 13, height: 13).offset(x: max(0, rx - 6.5))
                            }
                        }
                    }
                    .frame(height: 13)
                    .animation(Motion.fill, value: out)
                    .animation(Motion.fill, value: reset)
                    ForEach(Array((u.windows ?? []).enumerated()), id: \.offset) { _, window in
                        Meter(label: window.label ?? "Limit", used: window.pct, pace: nil, tint: DS.main(c), big: false)
                        Text(window.resetsAt.map { "Resets \(Fmt.when($0.date, now: now))" } ?? "Reset unknown")
                            .font(DS.font(10, .medium)).foregroundStyle(DS.muted)
                    }
                    if u.isGrok {
                        Text(u.grokFreshness(now: now, checkedAt: s.checkedAt?.date))
                            .font(DS.font(10, .medium)).foregroundStyle(DS.muted)
                    }
                }
                .help(laneNote(u, out: out, reset: reset, capped: capped))
            }
            HStack {
                Text("now"); Spacer(); Text("+3 days"); Spacer(); Text("+7 days")
            }
            .font(DS.font(10, .semibold)).foregroundStyle(DS.faint)
        }
    }

    private func laneNote(_ u: UsageEntry, out: Date?, reset: Date?, capped: Bool) -> String {
        let now = model.now
        if capped { return "used up · back \(Fmt.when(reset, now: now))" }
        if let out, let reset, out < reset {
            return "out \(Fmt.when(out, now: now)) · empty \(Fmt.left(reset.timeIntervalSince(out)))"
        }
        return "\(Fmt.pct(u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct)) · " + (reset.map { "resets \(Fmt.when($0, now: now))" } ?? "reset unknown")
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
            Text("Shows Claude logins on Macs in your fleet. Codex profiles show configuration, not running sessions or confirmed remote account identity. Use on claude.ai or the phone app counts toward an account's week but isn't listed here.")
                .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
        }
    }

    private func accountCards(_ s: FleetStatus, _ w: CGFloat) -> some View {
        let list = Rules.sortedAccounts(s)
        let per = Space.inner(w) >= 760 ? 2 : 1
        let rows = stride(from: 0, to: list.count, by: per).map { Array(list[$0..<min($0 + per, list.count)]) }
        return VStack(spacing: 12) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(alignment: .top, spacing: 12) {
                    ForEach(r) { u in
                        if u.usesWindows { codexDeviceCard(u, s) } else { accountCard(u, s) }
                    }
                    if r.count < per { Color.clear.frame(maxWidth: .infinity) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func codexDeviceCard(_ u: UsageEntry, _ s: FleetStatus) -> some View {
        let c = model.character(u.alias)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Face(character: c, mood: .happy, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(u.displayName) · \(u.planLabel)").font(DS.font(14, .heavy))
                    Text(u.isCodex ? "Profile configuration by Mac" : "Device information unavailable").font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                }
                Spacer()
            }
            Meter(label: u.codexWindow?.label, used: u.codexWindow?.pct, pace: nil, tint: DS.main(c), big: false)
            ForEach(s.allMacs) { mac in
                Text("\(mac.displayName): \(codexProfileNote(u, mac))")
                    .font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.canvas))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.line))
    }

    private func codexProfileNote(_ u: UsageEntry, _ mac: MacStatus) -> String {
        guard u.isCodex else { return "device information unavailable" }
        guard mac.online == true, let profiles = mac.codexProfiles else { return "profile information unavailable" }
        let name = u.alias == "codex" ? "primary" : String(u.alias.dropFirst("codex-".count))
        guard let profile = profiles.first(where: { $0.name == name }) else { return "no matching profile observed" }
        let selected = profile.selected ? " · selection marker for new CLI sessions" : ""
        return mac.isThisMac ? "profile configured\(selected)" : "same-named profile configured\(selected); identity unknown"
    }

    private func accountCard(_ u: UsageEntry, _ s: FleetStatus) -> some View {
        let c = model.character(u.alias)
        let now = model.now
        let entries: [(mac: MacStatus, acct: MacAccount?)] = s.allMacs.map { m in
            (m, (m.accounts ?? []).first { a in
                (u.email != nil && (a.email ?? "").lowercased() == (u.email ?? "").lowercased()) || a.alias == u.alias })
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
                    Text("\(u.displayName) · \(u.planLabel)").font(DS.font(14, .heavy))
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
                        if let n = e.acct?.number {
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
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(using.isEmpty ? DS.canvas : DS.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(using.isEmpty ? DS.line : DS.main(c).opacity(0.55), lineWidth: using.isEmpty ? 1 : 1.5))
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
                            Text("\(u.displayName) · \(u.planLabel)").font(DS.font(12, .bold))
                            Text("\(Fmt.pct(u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct)) used").font(DS.font(10, .semibold)).foregroundStyle(Meter.color(u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct, tint: DS.muted))
                        }
                    }
                    .frame(width: 150, alignment: .leading)
                    ForEach(macs) { m in
                        if u.usesWindows {
                            Text(codexProfileNote(u, m)).font(DS.font(11, .medium)).foregroundStyle(DS.muted).lineLimit(2)
                                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                .help(codexProfileNote(u, m))
                        } else { cell(u, m) }
                    }
                }
            }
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
        if m.online == false { return "not answering" }
        var parts = ["\(m.busy ?? 0)/\(m.sessions ?? 0) busy"]
        if let k = m.kit { parts.append(k) }
        if let age = m.dataAgeSec, age > 300 { parts.append("\(Fmt.age(age)) old") }
        return parts.joined(separator: " · ")
    }

    private func cell(_ u: UsageEntry, _ m: MacStatus) -> some View {
        let acct = (m.accounts ?? []).first { ($0.email ?? "").lowercased() == (u.email ?? "").lowercased() && u.email != nil }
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
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(active ? DS.tint(c) : Color.white))
        .help(ends.map { "Login ends \(Fmt.day($0))" } ?? "")
    }

    // MARK: sessions

    private func sessionsSub(_ s: FleetStatus) -> String {
        let all = s.allMacs.flatMap { $0.sessionList ?? [] }
        let busy = all.filter(\.isBusy).count
        return "\(all.count) open, \(busy) busy · recent files do not indicate running sessions"
    }

    private func sessions(_ s: FleetStatus, _ w: CGFloat) -> some View {
        let macs = s.allMacs
        let cols = Space.wide(w) ? max(1, min(3, macs.count)) : 1
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .top), count: cols),
                         alignment: .leading, spacing: 20) {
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
                        .background(Capsule().fill(DS.tint(model.character(a))))
                }
                Spacer(minLength: 4)
                Text("\(list.filter(\.isBusy).count)/\(list.count) busy").font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
            }
            .padding(.bottom, 8)
            Divider().overlay(DS.line)
            if list.isEmpty && recent.isEmpty {
                Text(m.online == false ? "Not answering" : "No sessions").font(DS.font(11, .medium)).foregroundStyle(DS.faint).padding(.top, 10)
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
            ForEach(Array(recent.prefix(6).enumerated()), id: \.offset) { _, session in
                HStack {
                    Text("\(session.profile == "primary" ? CodexDisplayName.primary(fallback: "Codex") : session.profile) · session \(String(session.file.replacingOccurrences(of: ".jsonl", with: "").suffix(8)))")
                        .font(DS.font(11.5, .semibold)).lineLimit(1)
                    Spacer()
                    Text("Updated \(Fmt.when(Date(timeIntervalSince1970: session.updatedAt), now: model.now))")
                        .font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                }.padding(.vertical, 7).help("Recently updated session file; running status is unknown")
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
                items.append((r, "\(u.alias) resets", "week back to 0%", true))
            }
            if let e = Rules.loginEnds(u.email, in: s), e.date > now, e.date.timeIntervalSince(now) < 14 * 86400 {
                items.append((e.date, "\(u.alias) login ends", "on \(e.mac)", true))
            }
        }
        for u in s.windowAccounts {
            for window in u.windows ?? [] {
                if let r = window.resetsAt?.date, r > now, r.timeIntervalSince(now) < 3 * 86400 {
                    items.append((r, "\(u.displayName) resets", "\(window.label ?? "Limit") reset", true))
                }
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
                    slideFrom = .trailing
                    tab = .history
                    model.loadInsights()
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
        guard let v else { return Color.white }
        let f = v / peak
        if v <= 0 { return Color(hex: 0xE6E8EC) }
        if f < 0.4 { return Color(hex: 0xD3EEFC) }
        if f < 0.7 { return Color(hex: 0x9FD8F8) }
        if f < 1 { return Color(hex: 0x5CBCF0) }
        return Color(hex: 0x2F86B8)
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
