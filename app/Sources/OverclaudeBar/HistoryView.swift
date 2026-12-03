import OverclaudeCore
import SwiftUI

/// The dashboard's History tab: how the past days went across every Mac. Answers, in
/// order: how much work and where (tiles), what to change, how each account's week
/// filled up, how the work spread over days and models, how each account used its
/// quota, which sessions used the most, and when the work happens.
///
/// Everything follows one filter (AppModel.historyFilter): drag across a time chart,
/// click a day, an account, a Mac or an hour, and every card narrows to it; the chips
/// at the top say what is picked and take it off again. A chart never hides what you
/// click in it: it fades the rest instead.
struct HistoryView: View {
    @ObservedObject var model: AppModel
    let width: CGFloat
    @State private var dailyBy = 0          // 0 = by account, 1 = by Mac
    @State private var allSwaps = false

    private var filter: HistoryFilter { model.historyFilter }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gutter) {
            toolbar
            if model.insightsFailed {
                ReadFailed(title: "Couldn't read \(model.insightsDays) days of history",
                           detail: "The read came back without numbers. A Mac reading its logs for the first time can take several minutes; trying again picks up where it left off." + (model.insights.map { $0.days == model.insightsDays ? "" : " Below: the last \($0.days) days." } ?? "") + " If it keeps failing, this shows why in Terminal:",
                           retry: { model.loadInsights(force: true) },
                           back: model.insights.flatMap { old in old.days == model.insightsDays ? nil : ("Back to \(old.days) days", { model.insightsDays = old.days }) },
                           command: "swap-guard insights --days \(model.insightsDays)")
            }
            if let ins = model.insights, let activity = model.activitySummary {
                VStack(alignment: .leading, spacing: Space.gutter) {
                    if !filter.isEmpty { chips(activity).transition(.opacity.combined(with: .offset(y: -4))) }
                    tiles(ins, activity).arrive(0)
                    if !model.historyFindings.isEmpty {
                        DashCard(title: "What to change", sub: "From the last \(ins.days) days. Click one to look at it.") { findings(model.historyFindings) }.arrive(1)
                    }
                    DashCard(title: "Quota used, every account", sub: weekSub(ins.weeklyAccounts)) { weekChart(ins) }.arrive(2)
                    Pair(width: width, lead: 0.62) {
                        DashCard(title: "Work per day", sub: "Session-hours · click a day or drag across days") {
                            Segmented(options: [(0, "By account"), (1, "By Mac")], selection: $dailyBy, height: 26, track: DS.row)
                        } content: { daily(ins) }
                    } b: {
                        DashCard(title: "Model mix", sub: "Each day's work value by model") { modelMix(ins) }
                    }.arrive(3)
                    DashCard(title: "Accounts", sub: "Left at reset: the week still unused when it reset. Time full: hours at \(Int(model.fullAt))% or more. Per 1%: work value for each 1% of the week.") {
                        accounts(ins)
                    }.arrive(4)
                    DashCard(title: "Where the usage went", sub: "Sessions ranked by active hours · click one for its details") { sessions(activity) }.arrive(5)
                    Pair(width: width, lead: 0.62) {
                        DashCard(title: "When you work", sub: "Session-hours by weekday and hour") {
                            Segmented(options: [(String?.none, "All Macs")] + (ins.macs ?? []).map { (Optional($0.name), $0.name) },
                                      selection: Binding(get: { filter.macs.count == 1 ? filter.macs.first : nil },
                                                         set: { m in model.historyFilter.macs = m.map { [$0] } ?? [] }),
                                      height: 26, track: DS.row)
                        } content: { heat() }
                    } b: {
                        DashCard(title: "Swaps", sub: "Account switches in this range") { swaps(ins) }
                    }.arrive(6)
                }
                .stale(ins.days != model.insightsDays && !model.insightsFailed)
                Footnote(text: "A session-hour is one session with recorded usage in an hour. Value is what the tokens would cost at API list prices (Codex prices from public listings; a dash where a model has no price or an older Mac sent no token count). Drag across a chart to look at a stretch of time; double-click it to see the whole range again.")
            } else if !model.insightsFailed {
                FirstLoad(width: width, title: "Reading the history on every Mac", since: model.insightsSince,
                          macs: (model.status?.allMacs ?? []).map { ($0.displayName, false) }, tiles: 5)
            }
        }
        .padding(Space.page(width))
        .onAppear { model.historyShown = true; model.loadInsights() }
        .onReceive(Timer.publish(every: 600, on: .main, in: .common).autoconnect()) { _ in
            model.loadInsights()
        }
    }

    // MARK: toolbar and filter chips

    private var toolbar: some View {
        let ins = model.insights
        let missing = (ins?.macs ?? []).filter { $0.answered == false }.map { m in
            m.readAt.map { "\(m.name) shows numbers from \(Fmt.age(model.now.timeIntervalSince1970 - $0)) ago" }
                ?? "\(m.name) is still reading its logs"
        }
        let note = ins.map { i in missing.isEmpty ? "\(Fmt.count((i.macs ?? []).count, "Mac")) · \(age(i))" : "\(missing.joined(separator: " · ")) · \(age(i))" } ?? ""
        return TabToolbar(leading: {
            Segmented(options: [7, 14, 30].map { ($0, "\($0) days") },
                      selection: Binding(get: { model.insightsDays }, set: { model.insightsDays = $0 }),
                      height: 28, track: DS.card)
        }, note: note, warn: !missing.isEmpty,
           reading: model.loadingInsights ? (ins == nil || ins?.days != model.insightsDays ? "Reading \(model.insightsDays) days" : "Refreshing") : nil,
           since: model.insightsSince)
    }

    private func age(_ ins: Insights) -> String {
        guard let g = ins.generatedAt else { return "" }
        return "read \(Fmt.age(model.now.timeIntervalSince1970 - g)) ago"
    }

    /// What the tab is narrowed to, one chip each; ✕ takes it off.
    private func chips(_ a: ActivitySummary) -> some View {
        let f = filter
        var n = f.accounts.count + f.macs.count
        if f.hasRange { n += 1 }
        if f.weekday != nil || f.hours != nil { n += 1 }
        return HStack(alignment: .center, spacing: 10) {
            GroupLabel(text: "Looking at")
            FlowLayout(spacing: 8) {
                if f.hasRange, let lo = f.from, let hi = f.to {
                    chip(HistoryText.range(lo, hi), icon: "calendar") { setRange(nil) }
                }
                ForEach(f.accounts.sorted(), id: \.self) { k in
                    chip(name(k), dot: color(k)) { model.historyFilter.accounts.remove(k) }
                }
                ForEach(f.macs.sorted(), id: \.self) { m in
                    chip(m, icon: "desktopcomputer") { model.historyFilter.macs.remove(m) }
                }
                if f.weekday != nil || f.hours != nil {
                    chip(hoursText(f), icon: "clock") { setHours(nil, nil) }
                }
                if n >= 2 {
                    Button { animate(Motion.soft) { model.historyFilter = HistoryFilter() } } label: {
                        Text("Clear all").font(DS.font(11, .bold)).foregroundStyle(DS.muted).frame(height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.press)
                }
            }
        }
    }

    private func chip(_ text: String, icon: String? = nil, dot: Color? = nil, clear: @escaping () -> Void) -> some View {
        Button { animate(Motion.soft) { clear() } } label: {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 8, height: 8) }
                if let icon { Image(systemName: icon).font(.system(size: 10, weight: .semibold)).foregroundStyle(DS.muted) }
                Text(text).font(DS.font(11, .bold)).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .heavy)).foregroundStyle(DS.faint)
            }
            .padding(.horizontal, 10).frame(height: 26)
            .cardChrome(radius: DS.radiusChip)
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .help("Show all again")
    }

    private func hoursText(_ f: HistoryFilter) -> String {
        let day = f.weekday.map { HeatGrid.days[$0] }
        let hours = f.hours.map { $0.count == 1 ? String(format: "%02d:00", $0.lowerBound) : "\($0.lowerBound)–\($0.upperBound)h" }
        return [day, hours].compactMap { $0 }.joined(separator: " ")
    }

    // MARK: tiles and findings

    private func tiles(_ ins: Insights, _ a: ActivitySummary) -> some View {
        let top = a.accountHours.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }
        let mac = a.hours.max { $0.value.values.reduce(0, +) < $1.value.values.reduce(0, +) }
        let session = a.sessions.first
        return EqualRow(width: width, count: 5) {
            StatTile(label: "Session-hours", value: "\(a.total) h", sub: filter.isEmpty ? "last \(ins.days) days" : "in this view")
            StatTile(label: "API value", value: Fmt.money(a.usd), sub: "Claude and Codex list prices")
            StatTile(label: "Top account", value: top.map { name($0.key) } ?? "–", sub: top.map { "\($0.value) h" } ?? "")
            StatTile(label: "Busiest Mac", value: mac?.key ?? "–", sub: mac.map { "\($0.value.values.reduce(0, +)) h" } ?? "")
            StatTile(label: "Top session", value: session.map(sessionTitle) ?? "–", sub: session.map { "\($0.hours.count) h · \($0.mac)" } ?? "")
        }
    }

    private func findings(_ list: [HistoryFinding]) -> some View {
        let cols = Space.inner(width) >= 600 ? 2 : 1
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.gutter, alignment: .top), count: cols),
                         alignment: .leading, spacing: 10) {
            ForEach(list) { f in finding(f) }
        }
    }

    private func finding(_ f: HistoryFinding) -> some View {
        let on = focused(f.focus)
        let icon = ["full": "gauge.with.dots.needle.100percent", "unused": "hourglass.bottomhalf.filled",
                    "value": "dollarsign.circle", "hours": "clock"][f.id] ?? "lightbulb"
        let tint = f.id == "full" || f.id == "unused" ? DS.warn : DS.muted
        return Button {
            animate(Motion.soft) {
                switch f.focus {
                case .account(let k)?: model.historyFilter.accounts = on ? [] : [k]
                case .hours(let r)?: setHours(nil, on ? nil : r)
                case nil: break
                }
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 28, height: 28).background(Circle().fill(tint.opacity(0.12)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(f.title).font(DS.font(12.5, .bold)).foregroundStyle(DS.ink).fixedSize(horizontal: false, vertical: true)
                    Text(f.detail).font(DS.font(11, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if f.focus != nil {
                    Image(systemName: on ? "xmark" : "arrow.down.right").font(.system(size: 9, weight: .heavy)).foregroundStyle(DS.faint).padding(.top, 4)
                }
            }
            .multilineTextAlignment(.leading)
            .padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .cardChrome(stroke: on ? DS.ink.opacity(0.5) : DS.line, fill: DS.canvas, radius: DS.radiusInner, lineWidth: on ? 1.5 : 1)
            .contentShape(RoundedRectangle(cornerRadius: DS.radiusInner))
        }
        .buttonStyle(PressStyle(scale: 0.985))
        .help(f.focus == nil ? "" : on ? "Show everything again" : "Look at just this")
    }

    private func focused(_ focus: HistoryFinding.Focus?) -> Bool {
        switch focus {
        case .account(let k)?: return filter.accounts == [k]
        case .hours(let r)?: return filter.hours == r && filter.weekday == nil
        case nil: return false
        }
    }

    // MARK: quota chart

    private func weekSub(_ accts: [Insights.Account]) -> String {
        let first = accts.compactMap { $0.series?.first?.date }.min()
        return first.map { "Week % for each account since \(Fmt.day($0)) · drag across to look at a stretch" } ?? "No readings yet"
    }

    private func weekChart(_ ins: Insights) -> some View {
        // The chart spans the picked range, so 7, 14 and 30 days look different even
        // where the week readings (kept since overclaude 1.11) start later; the part
        // before the first reading is shaded and says so.
        let end = model.now
        return QuotaChart(accts: ins.weeklyAccounts, start: end.addingTimeInterval(-Double(ins.days) * 86400), end: end,
                          days: ins.days, height: width < 600 ? 180 : 240, color: color,
                          label: { a in
                              let account = a.chartAccount ?? a.alias
                              let n = a.chartName ?? a.alias
                              return model.status?.usage(alias: account).map { ($0.plan ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? n : "\(n) · \($0.planLabel)" } ?? n
                          },
                          picked: filter.accounts, range: range, fullAt: model.fullAt,
                          onRange: setRange, onPick: { k, add in model.historyFilter.pick(account: k, add: add) })
    }

    private var range: (Date, Date)? {
        guard filter.hasRange else { return nil }
        return (filter.from ?? .distantPast, filter.to ?? model.now)
    }

    /// One change per pick (each change rebuilds the tab's numbers once).
    private func setRange(_ r: (Date, Date)?) {
        var f = filter; f.from = r?.0; f.to = r?.1
        animate(Motion.soft) { model.historyFilter = f }
    }

    private func setHours(_ weekday: Int?, _ hours: Range<Int>?) {
        var f = filter; f.weekday = weekday; f.hours = hours
        model.historyFilter = f
    }

    // MARK: days and models

    private func dayDomain(_ ins: Insights) -> ClosedRange<Date> {
        let cal = Calendar.current
        let last = cal.startOfDay(for: model.now)
        let first = cal.startOfDay(for: model.now.addingTimeInterval(-Double(ins.days) * 86400))
        return first...(cal.date(byAdding: .day, value: 1, to: last) ?? last)
    }

    private func daily(_ ins: Insights) -> some View {
        var f = filter.withoutRange
        if dailyBy == 0 { f.accounts = [] } else { f.macs = [] }
        let a = model.historyActivity(f)
        let byAccount = dailyBy == 0
        let cols = a.days.map { d in DayStack.Column(date: d.date, values: (byAccount ? d.byAccount : d.byMac).mapValues(Double.init)) }
        let macs = (ins.macs ?? []).map(\.name)
        var totals: [String: Double] = [:]
        for c in cols { for (k, v) in c.values { totals[k, default: 0] += v } }
        let keys = byAccount ? totals.keys.sorted { totals[$0] == totals[$1] ? $0 < $1 : totals[$0] ?? 0 > totals[$1] ?? 0 }
                             : macs.filter { totals[$0] != nil } + totals.keys.filter { !macs.contains($0) }.sorted()
        return Group {
            if keys.isEmpty { EmptyLine(text: "No work recorded in this range.") } else {
                DayStack(columns: cols, keys: keys, domain: dayDomain(ins),
                         color: { byAccount ? color($0) : DS.chartColor(macs.firstIndex(of: $0) ?? macs.count) },
                         name: { byAccount ? name($0) : $0 },
                         value: { "\(Int($0)) h" }, height: 220,
                         picked: byAccount ? filter.accounts : filter.macs, range: range, onRange: setRange,
                         onPick: { k, add in
                             if byAccount { model.historyFilter.pick(account: k, add: add) } else { model.historyFilter.pick(mac: k, add: add) }
                         })
                .id(dailyBy)
            }
        }
    }

    static let modelOrder = ["fable", "opus", "sonnet", "haiku", "codex", "other"]
    static func modelName(_ m: String) -> String { m == "other" ? "Other" : m.prefix(1).uppercased() + m.dropFirst() }
    /// Fixed per model, so a filter never repaints one; picked so neighbours in the
    /// stack stay apart for colour-blind eyes (checked with the dataviz validator).
    static func modelColor(_ m: String) -> Color {
        switch m {
        case "fable": return DS.chartColor(2)
        case "opus": return DS.chartColor(0)
        case "sonnet": return DS.chartColor(1)
        case "haiku": return DS.chartColor(4)
        case "codex": return DS.chartColor(3)
        default: return DS.chartOther
        }
    }

    private func modelMix(_ ins: Insights) -> some View {
        let a = model.historyActivity(filter.withoutRange)
        let cols = a.days.map { DayStack.Column(date: $0.date, values: $0.models) }
        let present = Set(cols.flatMap { $0.values.filter { $0.value > 0 }.keys })
        let keys = Self.modelOrder.filter(present.contains) + present.subtracting(Self.modelOrder).sorted()
        return Group {
            if keys.isEmpty {
                EmptyLine(text: "No model split yet: each Mac sends it from its next read.")
            } else {
                DayStack(columns: cols, keys: keys, domain: dayDomain(ins), share: true,
                         color: Self.modelColor, name: Self.modelName, value: { Fmt.money($0) }, height: 220,
                         picked: [], range: range, onRange: setRange)
            }
        }
    }

    // MARK: accounts

    private func accounts(_ ins: Insights) -> some View {
        var f = filter; f.accounts = []
        let a = model.historyActivity(f)
        let hours = a.accountHours
        let stats = Dictionary(model.quotaStats.map { ($0.account, $0) }, uniquingKeysWith: { first, _ in first })
        let keys = Set(hours.keys).union(stats.keys).sorted { x, y in
            let hx = hours[x] ?? 0, hy = hours[y] ?? 0
            return hx == hy ? x < y : hx > hy
        }
        let full = model.fullAt
        let rows: [RankRow] = keys.map { k in
            let s = stats[k]
            let left = s?.lastLeft
            let capped = (s?.cappedSeconds ?? 0) / 3600
            let resets = (s?.resets ?? []).map { "\(Fmt.day($0.at)): \(Int($0.left.rounded()))% unused" }
            var help = [String]()
            if !resets.isEmpty { help.append("Resets in this view:\n" + resets.joined(separator: "\n")) }
            if let s, s.cappedDays > 0 { help.append("Full (\(Int(full))% or more) on \(Fmt.count(s.cappedDays, "day"))") }
            if let s, s.usedPct > 0 { help.append("\(Int(s.usedPct.rounded()))% of a week used in this view") }
            return RankRow(id: k, title: name(k), tint: color(k),
                           values: [hours[k].map { "\($0) h" } ?? "–",
                                    a.accountUsd[k].map { Fmt.money($0) } ?? "–",
                                    left.map { "\(Int($0.rounded()))%" } ?? "–",
                                    capped >= 0.5 ? "\(Int(capped.rounded())) h" : (s == nil ? "–" : "0 h"),
                                    s?.perPct.map { Fmt.moneyFine($0) } ?? "–"],
                           valueColors: [nil, nil, (left ?? 0) >= 25 ? DS.warn : nil, capped >= 6 ? DS.warn : nil, nil],
                           sortKeys: [Double(hours[k] ?? 0), a.accountUsd[k] ?? -1, left ?? -1, capped, s?.perPct ?? -1],
                           help: help.joined(separator: "\n"))
        }
        return Group {
            if rows.isEmpty { EmptyLine(text: "No accounts in this range.") }
            else {
                RankTable(first: "Account", columns: [("Hours", 50), ("Value", 60), ("Left at reset", 84), ("Time full", 66), ("Per 1%", 56)],
                          rows: rows, limit: max(rows.count, 1), dot: true,
                          tap: { k, add in model.historyFilter.pick(account: k, add: add) }, active: filter.accounts)
            }
        }
    }

    // MARK: sessions

    private func sessionTitle(_ s: ActivitySummary.Session) -> String { s.title.isEmpty ? Self.shortFolder(s.folder) : s.title }

    private func sessions(_ a: ActivitySummary) -> some View {
        let top = Double(max(1, a.sessions.first?.hours.count ?? 0))
        let byId = Dictionary(a.sessions.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if a.sessions.isEmpty { return AnyView(EmptyLine(text: "No sessions in this range.")) }
        return AnyView(RankTable(first: "Session / folder", columns: [("Hours", 60), ("Tokens", 70), ("Value", 70)], rows: a.sessions.map { session in
            let accounts = session.accounts.sorted { $0.value.count > $1.value.count }
            return RankRow(id: session.id, title: sessionTitle(session),
                           detail: (accounts.map { name($0.key) } + [session.mac]).joined(separator: " · "),
                           split: accounts.map { (Double($0.value.count) / top, color($0.key)) },
                           values: ["\(session.hours.count) h", session.tokensKnown.map { Burn.tokens(Double($0)) } ?? "–", Fmt.money(session.usdKnown)],
                           sortKeys: [Double(session.hours.count), Double(session.tokensKnown ?? -1), session.usdKnown ?? -1], help: session.folder)
        }, limit: 10, numbered: true,
           tap: { id, _ in model.historyOpenSession = model.historyOpenSession == id ? nil : id },
           expanded: model.historyOpenSession,
           expansion: { id in AnyView(byId[id].map { sessionDetail($0) }) }))
    }

    /// A session opened under its row: when it ran, on which accounts, models, numbers.
    private func sessionDetail(_ s: ActivitySummary.Session) -> some View {
        let hours = s.hours.sorted()
        let first = hours.first ?? 0, last = hours.last ?? 0
        let accounts = s.accounts.sorted { $0.value.count > $1.value.count }
        let modelTotal = s.models.values.reduce(0, +)
        let models = s.models.filter { $0.value > 0 }.sorted { $0.value > $1.value }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                SessionStrip(hours: s.accounts.mapValues { $0 }, first: first, last: last, color: color)
                    .frame(height: 16)
                HStack {
                    Text(HistoryText.moment(Date(timeIntervalSince1970: first), now: model.now))
                    Spacer()
                    Text("\(Fmt.count(hours.count, "active hour")) over \(Fmt.age(last + 3600 - first))")
                    Spacer()
                    Text(HistoryText.moment(Date(timeIntervalSince1970: last + 3600), now: model.now))
                }
                .font(DS.font(10, .semibold)).foregroundStyle(DS.faint).monospacedDigit()
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 14, verticalSpacing: 7) {
                fact("Folder", s.folder.isEmpty ? "No folder" : s.folder)
                fact("Mac", s.mac)
                GridRow {
                    Text("ACCOUNTS").smallCaps()
                    FlowLayout(spacing: 10) {
                        ForEach(accounts, id: \.key) { k, v in
                            HStack(spacing: 5) {
                                SeriesKey(color: color(k), bar: true)
                                Text("\(name(k)) · \(v.count) h · \(HistoryText.pct(Double(v.count) / Double(max(1, hours.count))))")
                            }
                        }
                    }
                    .font(DS.font(11, .semibold))
                }
                if !models.isEmpty {
                    GridRow {
                        Text("MODELS").smallCaps()
                        FlowLayout(spacing: 10) {
                            ForEach(models, id: \.key) { m, v in
                                HStack(spacing: 5) {
                                    SeriesKey(color: Self.modelColor(m), bar: true)
                                    Text("\(Self.modelName(m)) · \(HistoryText.pct(v / max(modelTotal, 0.0001)))")
                                }
                            }
                        }
                        .font(DS.font(11, .semibold))
                    }
                }
                fact("Tokens", s.tokensKnown.map { Burn.tokens(Double($0)) } ?? "–")
                fact("Value", Fmt.money(s.usdKnown) + (s.usdMissing && s.usdKnown != nil ? " or more (some hours have no price)" : ""))
            }
            Button {
                setRange((Date(timeIntervalSince1970: first), Date(timeIntervalSince1970: last + 3600)))
            } label: {
                Label("Look at these hours", systemImage: "calendar").font(DS.font(11.5, .bold)).foregroundStyle(DS.ink)
                    .padding(.horizontal, 12).frame(height: 28).cardChrome(radius: DS.radiusChip)
            }
            .buttonStyle(.press)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardChrome(fill: DS.canvas, radius: DS.radiusInner)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label.uppercased()).smallCaps()
            Text(value).font(DS.font(11.5, .semibold)).textSelection(.enabled).lineLimit(2).truncationMode(.middle)
        }
    }

    /// The last two parts of a folder; a session scratchpad reads "scratchpad".
    static func shortFolder(_ f: String) -> String {
        if f.isEmpty { return "No folder" }
        if f == "~" { return "Home folder" }
        if f.contains("/scratchpad") || f.hasPrefix("/private/tmp") || f.hasPrefix("/tmp") { return "scratchpad" }
        let parts = f.split(separator: "/")
        return parts.count <= 2 ? f : "…/" + parts.suffix(2).joined(separator: "/")
    }

    // MARK: heat and swaps

    private func heat() -> some View {
        var f = filter; f.weekday = nil; f.hours = nil
        let a = model.historyActivity(f)
        return HeatGrid(grid: a.grid, weekday: filter.weekday, hours: filter.hours) { d, h in
            let on = filter.weekday == d && filter.hours == h..<(h + 1)
            setHours(on ? nil : d, on ? nil : h..<(h + 1))
        }
    }

    private func swaps(_ ins: Insights) -> some View {
        let all = ins.swaps(matching: filter)
        let total = all.count
        let list = allSwaps ? all : Array(all.prefix(6))
        return VStack(alignment: .leading, spacing: 0) {
            if list.isEmpty {
                EmptyLine(text: filter.isEmpty ? "No swaps in this range." : "No swaps in this view.")
            }
            ForEach(Array(list.enumerated()), id: \.offset) { i, e in
                HStack(alignment: .top, spacing: 10) {
                    Circle().fill(color(e.to ?? "unknown")).frame(width: 8, height: 8).padding(.top, 4)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(e.from ?? "?").foregroundStyle(DS.muted)
                            Image(systemName: "arrow.right").font(.system(size: 9, weight: .bold)).foregroundStyle(DS.faint)
                            Text(e.to ?? "?")
                        }
                        .font(DS.font(12, .bold)).lineLimit(1)
                        Text("\(e.mac ?? "?") · \(e.t.map { Fmt.when(Date(timeIntervalSince1970: $0), now: model.now) } ?? "?")\(e.by.map { " · by \($0)" } ?? "")")
                            .font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 7)
                if i < list.count - 1 { Divider().overlay(DS.line.opacity(0.7)) }
            }
            if total > 6 {
                // The same toggle as the tables' (RankTable).
                Divider().overlay(DS.line)
                Button { animate(Motion.soft) { allSwaps.toggle() } } label: {
                    Text(allSwaps ? "Show fewer" : "Show all \(total)")
                        .font(DS.font(11.5, .bold)).foregroundStyle(DS.muted)
                        .frame(maxWidth: .infinity).padding(.top, 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
            }
        }
    }

    // MARK: helpers

    private func color(_ alias: String) -> Color {
        alias == "unknown" ? DS.faint.opacity(0.6) : DS.main(model.character(alias))
    }

    /// An account's name as shown everywhere (Codex by its display name).
    private func name(_ key: String) -> String {
        if key == "unknown" { return "Unknown account" }
        if let n = model.activitySummary?.names[key] ?? model.historyActivity(HistoryFilter()).names[key] { return n }
        if let s = model.quotaStats.first(where: { $0.account == key }) { return s.name }
        return key
    }
}

/// A session's active hours on one line, each hour a tick in its account's colour.
struct SessionStrip: View {
    let hours: [String: Set<Double>]
    let first: Double
    let last: Double
    let color: (String) -> Color

    var body: some View {
        Canvas { ctx, size in
            let span = max(3600, last + 3600 - first)
            ctx.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4), with: .color(DS.row))
            for (k, set) in hours {
                for h in set {
                    let x = (h - first) / span * size.width
                    let w = max(2, 3600 / span * size.width - 1)
                    ctx.fill(Path(roundedRect: CGRect(x: x, y: 0, width: w, height: size.height), cornerRadius: 2), with: .color(color(k)))
                }
            }
        }
        .help("Each mark is an hour with work, in its account's colour")
    }
}
