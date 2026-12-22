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
    // --history-quota together|total: debug renders open the quota chart on that view.
    // --history-weeks lanes|hours|days: debug renders open the Weeks card on that view.
    @State private var weeksView: WeeksCard.View_ = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--history-weeks"), i + 1 < args.count else { return .lanes }
        return ["hours": .hours, "days": .days][args[i + 1]] ?? .lanes
    }()
    @State private var quotaView: QuotaChart.Mode = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--history-quota"), i + 1 < args.count else { return .lanes }
        return args[i + 1] == "together" ? .together : args[i + 1] == "total" ? .total : .lanes
    }()
    // --history-mix share|hours: debug renders open the model mix on that view.
    @State private var mixView: MixView = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--history-mix"), i + 1 < args.count else { return .money }
        return args[i + 1] == "hours" ? .hours : args[i + 1] == "share" ? .share : .money
    }()

    /// The model mix as $ per day, each day's share, or $ per hour over the last 24 hours.
    enum MixView: String, CaseIterable { case money = "$ per day", share = "Share", hours = "Last 24h" }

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
                    if activity.total == 0 && !filter.isEmpty {
                        DashCard(title: "Nothing matches these filters", sub: "No recorded work for \(filterSummary). Take a filter off above, or start again.") {
                            Button { animate(Motion.soft) { model.historyFilter = HistoryFilter() } } label: {
                                Text("Clear filters").font(DS.font(11.5, .heavy)).foregroundStyle(.white)
                                    .padding(.horizontal, 14).frame(height: 28).background(Capsule().fill(DS.button))
                            }
                            .buttonStyle(.press)
                        }
                    }
                    tiles(ins, activity).arrive(0)
                    if !model.historyFindings.isEmpty {
                        DashCard(title: "What to change", sub: filter.isEmpty ? "From the last \(ins.days) days. Click one to look at it."
                                 : "All accounts and Macs · last \(ins.days) days, not the filters. Click one to look at it.") { findings(model.historyFindings) }.arrive(1)
                    }
                    DashCard(title: "Quota used, every account", sub: quotaView == .total ? "Weeks of quota used since the first reading: a reset or a coupon adds on top, so the slope is the pace" : weekSub(model.weeklyAccounts)) {
                        Segmented(options: QuotaChart.Mode.allCases.map { ($0, $0.rawValue) }, selection: $quotaView, height: 26, track: DS.row)
                    } content: { weekChart(ins) }.arrive(2)
                    Pair(width: width, lead: 0.62) {
                        DashCard(title: "Work per day", sub: "Session-hours · click a day or drag across days") {
                            Segmented(options: [(0, "By account"), (1, "By Mac")], selection: $dailyBy, height: 26, track: DS.row)
                        } content: { daily(ins) }
                    } b: {
                        DashCard(title: "Model mix", sub: modelMixSub(ins)) {
                            Segmented(options: MixView.allCases.map { ($0, $0.rawValue) }, selection: $mixView, height: 26, track: DS.row)
                        } content: { modelMix(ins) }
                    }.arrive(3)
                    DashCard(title: filter.accounts.isEmpty ? "Accounts" : "Every account, compared", sub: "Left at reset: the week still unused when it reset. Time full: hours at \(Int(model.fullAt))% or more. Per 1%: work value for each 1% of the week.") {
                        accounts(ins)
                    }.arrive(4)
                    if !model.weekUse.isEmpty {
                        DashCard(title: "Weeks: hours of use until full",
                                 sub: "Each Claude account's week, reset to reset. Full = \(Int(model.weekFullAt))% or more (readings are whole percents). Hours of use = clock hours with work on any Mac (sessions at once count once). A reset coupon empties the week, so a week with one is two rounds.") {
                            Segmented(options: WeeksCard.View_.allCases.map { ($0, $0.rawValue) }, selection: $weeksView, height: 26, track: DS.row)
                        } content: {
                            WeeksCard(weeks: model.weekUse, hours: model.weekHours, now: model.now, fullAt: model.weekFullAt, readDays: ins.days,
                                      color: color, name: name, picked: filter.accounts,
                                      onPick: { k, add in model.historyFilter.pick(account: k, add: add) }, view: $weeksView)
                        }.arrive(4)
                    }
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
        // Pending only counts while a read runs (a snapshot left from a read that
        // stopped is just old numbers).
        let reading = model.loadingInsights
        let behind = (ins?.macs ?? []).filter { $0.answered == false }
        let missing = behind.map { m in
            let from = m.readAt.map { "numbers from \(Fmt.age(model.now.timeIntervalSince1970 - $0)) ago" }
            // Pending: the read is still going there (the rest have answered).
            if m.pending == true && reading { return "\(m.name) still reading" + (from.map { " (\($0))" } ?? "") }
            return from.map { "\(m.name) shows \($0)" } ?? "\(m.name) is still reading its logs"
        }
        let stale = behind.contains { $0.pending != true || !reading }
        let note = ins.map { i in missing.isEmpty ? "\(Fmt.count((i.macs ?? []).count, "Mac")) · \(age(i))" : "\(missing.joined(separator: " · ")) · \(age(i))" } ?? ""
        return TabToolbar(leading: { HStack(spacing: 14) { PageTitle("History"); filterBar } }, note: note, warn: stale,
           reading: model.loadingInsights ? (ins == nil || ins?.days != model.insightsDays ? "Reading \(model.insightsDays) days" : "Refreshing") : nil,
           since: model.insightsSince)
    }

    private func age(_ ins: Insights) -> String {
        guard let g = ins.generatedAt else { return "" }
        return "read \(Fmt.age(model.now.timeIntervalSince1970 - g)) ago"
    }

    // One row of filters, always there: every chart click sets these same menus, and
    // the whole tab follows them. Dates hold both the period read (7/14/30 days) and
    // any narrower stretch inside it, so there is one date control, not two.

    private var filterBar: some View {
        let f = filter
        let all = model.historyActivity(HistoryFilter())
        // Each menu counts hours under the other filters, so a pick that leads to
        // nothing shows 0 h before you make it.
        var noAcc = f; noAcc.accounts = []
        var noMac = f; noMac.macs = []
        let accHours = model.historyActivity(noAcc).accountHours
        let macHours = model.historyActivity(noMac).hours.mapValues { $0.values.reduce(0, +) }
        let accounts = Set(all.accountHours.keys).union(model.quotaStats.map(\.account))
            .sorted { (all.accountHours[$0] ?? 0, name($1).lowercased()) > (all.accountHours[$1] ?? 0, name($0).lowercased()) }
        let allMac = all.hours.mapValues { $0.values.reduce(0, +) }
        let macs = ((model.insights?.macs ?? []).map(\.name)).sorted { (allMac[$0] ?? 0) > (allMac[$1] ?? 0) }
        let today = dayRange(0, 0), yesterday = dayRange(1, 1), three = dayRange(2, 0)
        let isRange: ((Date, Date)) -> Bool = { r in f.from == r.0 && f.to == r.1 }
        return FlowLayout(spacing: 8) {
            FilterDropdown(icon: "calendar", text: datesText(f), active: f.hasRange, onClear: { setRange(nil) }) { close in
                FilterSection(text: "Read")
                ForEach([7, 14, 30], id: \.self) { d in
                    FilterOption(text: "Last \(d) days", on: model.insightsDays == d) { setRange(nil); model.insightsDays = d }
                }
                FilterSection(text: "Look at")
                FilterOption(text: "All \(model.insightsDays) days", on: !f.hasRange) { setRange(nil) }
                FilterOption(text: "Today", on: isRange(today)) { setRange(today) }
                FilterOption(text: "Yesterday", on: isRange(yesterday)) { setRange(yesterday) }
                FilterOption(text: "Last 3 days", on: isRange(three)) { setRange(three) }
                if f.hasRange, !isRange(today), !isRange(yesterday), !isRange(three), let lo = f.from, let hi = f.to {
                    FilterOption(text: HistoryText.range(lo, hi), note: "from a chart", on: true) {}
                }
                Text("Or drag across a chart to pick any stretch.")
                    .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint).padding(.horizontal, 6).padding(.top, 6)
            }
            FilterDropdown(icon: "person.2", text: accountsText(f, accounts),
                           active: !f.accounts.isEmpty, onClear: { model.historyFilter.accounts = [] }) { _ in
                FilterOption(text: "All accounts", on: f.accounts.isEmpty) { model.historyFilter.accounts = [] }
                // Whole providers at once: pick-one shortcuts for the ticks below.
                let groups: [(String, [String])] = [("All Claude", accounts.filter { kind($0) == "claude" }),
                                                    ("All Codex", accounts.filter { kind($0) == "codex" }),
                                                    ("Grok", accounts.filter { kind($0) == "grok" })].filter { !$0.1.isEmpty }
                FilterSection(text: "By provider")
                ForEach(groups, id: \.0) { label, keys in
                    let hours = keys.reduce(0) { $0 + (accHours[$1] ?? 0) }
                    FilterOption(text: label, note: "\(hours) h", dim: hours == 0, on: f.accounts == Set(keys)) {
                        model.historyFilter.accounts = f.accounts == Set(keys) ? [] : Set(keys)
                    }
                }
                FilterSection(text: "Accounts")
                ForEach(accounts, id: \.self) { k in
                    FilterOption(text: name(k), note: "\(accHours[k] ?? 0) h", dot: color(k), dim: (accHours[k] ?? 0) == 0,
                                 on: f.accounts.contains(k), many: true) {
                        if f.accounts.contains(k) { model.historyFilter.accounts.remove(k) } else { model.historyFilter.accounts.insert(k) }
                    }
                }
            }
            FilterDropdown(icon: "desktopcomputer", text: f.macs.isEmpty ? "All Macs" : f.macs.count == 1 ? f.macs.first! : "\(f.macs.count) Macs",
                           active: !f.macs.isEmpty, onClear: { model.historyFilter.macs = [] }) { _ in
                FilterOption(text: "All Macs", on: f.macs.isEmpty) { model.historyFilter.macs = [] }
                FilterSection(text: "Macs")
                ForEach(macs, id: \.self) { m in
                    FilterOption(text: m, note: "\(macHours[m] ?? 0) h", dim: (macHours[m] ?? 0) == 0, on: f.macs.contains(m), many: true) {
                        if f.macs.contains(m) { model.historyFilter.macs.remove(m) } else { model.historyFilter.macs.insert(m) }
                    }
                }
            }
            FilterDropdown(icon: "clock", text: (f.weekday == nil && f.hours == nil) ? "Any time" : hoursText(f),
                           active: f.weekday != nil || f.hours != nil, onClear: { setHours(nil, nil) }) { _ in
                FilterSection(text: "Day")
                FilterOption(text: "Any day", on: f.weekday == nil) { setHours(nil, f.hours) }
                ForEach(0..<7, id: \.self) { d in
                    FilterOption(text: HeatGrid.days[d], on: f.weekday == d) { setHours(d, f.hours) }
                }
                FilterSection(text: "Time of day")
                FilterOption(text: "Any hour", on: f.hours == nil) { setHours(f.weekday, nil) }
                ForEach([("Night", "0–6h", 0..<6), ("Morning", "6–12h", 6..<12), ("Afternoon", "12–18h", 12..<18), ("Evening", "18–24h", 18..<24)], id: \.0) { label, note, r in
                    FilterOption(text: label, note: note, on: f.hours == r) { setHours(f.weekday, r) }
                }
                if let h = f.hours, ![0..<6, 6..<12, 12..<18, 18..<24].contains(h) {
                    FilterOption(text: hoursText(HistoryFilter(hours: h)), note: "from the heat map", on: true) {}
                }
            }
            if !f.isEmpty {
                Button { animate(Motion.soft) { model.historyFilter = HistoryFilter() } } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "xmark").font(.system(size: 8.5, weight: .heavy))
                        Text("Clear filters").font(DS.font(11.5, .bold))
                    }
                    .foregroundStyle(DS.muted).padding(.horizontal, 6).frame(height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.press).help("Show everything in the last \(model.insightsDays) days")
            }
        }
    }

    /// The filters in words, for the empty state.
    private var filterSummary: String {
        let f = filter
        var parts = [datesText(f)]
        if !f.accounts.isEmpty { parts.append(f.accounts.map(name).sorted().joined(separator: ", ")) }
        if !f.macs.isEmpty { parts.append(f.macs.sorted().joined(separator: ", ")) }
        if f.weekday != nil || f.hours != nil { parts.append(hoursText(f)) }
        return parts.joined(separator: " · ")
    }

    private func accountsText(_ f: HistoryFilter, _ all: [String]) -> String {
        if f.accounts.isEmpty { return "All accounts" }
        if f.accounts.count == 1 { return name(f.accounts.first!) }
        for (k, label) in [("claude", "All Claude"), ("codex", "All Codex")] where f.accounts == Set(all.filter { kind($0) == k }) { return label }
        return "\(f.accounts.count) accounts"
    }

    /// Which provider an account key belongs to (the kit's alias convention).
    private func kind(_ key: String) -> String {
        key.hasPrefix("codex") ? "codex" : key.hasPrefix("grok") ? "grok" : "claude"
    }

    private func datesText(_ f: HistoryFilter) -> String {
        if f.hasRange, let lo = f.from, let hi = f.to { return HistoryText.range(lo, hi) }
        return "Last \(model.insightsDays) days"
    }

    /// Whole days from `first` days ago through `last` days ago (0 = today).
    private func dayRange(_ first: Int, _ last: Int) -> (Date, Date) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: model.now)
        let day: (Int) -> Date = { cal.date(byAdding: .day, value: $0, to: today) ?? today }
        return (day(-first), day(1 - last))
    }


    private func hoursText(_ f: HistoryFilter) -> String {
        let day = f.weekday.map { HeatGrid.days[$0] }
        let blocks: [Range<Int>: String] = [0..<6: "Night", 6..<12: "Morning", 12..<18: "Afternoon", 18..<24: "Evening"]
        let hours = f.hours.map { blocks[$0] ?? ( $0.count == 1 ? String(format: "%02d:00", $0.lowerBound) : "\($0.lowerBound)–\($0.upperBound)h") }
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
        let icon = ["full": "gauge.with.dots.needle.100percent", "coupon": "ticket", "unused": "hourglass.bottomhalf.filled",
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
        return QuotaChart(accts: model.weeklyAccounts, start: QuotaStats.start(days: ins.days, before: end), end: end,
                          days: ins.days, height: width < 600 ? 180 : 240, color: color,
                          label: { a in
                              let account = a.chartAccount ?? a.alias
                              let n = a.chartName ?? a.alias
                              return model.status?.usage(alias: account).map { ($0.plan ?? "").trimmingCharacters(in: .whitespaces).isEmpty ? n : "\(n) · \($0.planLabel)" } ?? n
                          },
                          picked: filter.accounts, range: range, fullAt: model.fullAt, mode: quotaView,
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
    static func modelColor(_ m: String) -> Color { DS.modelColor(m) }

    /// The columns the model mix draws: days in the page's range, or the last 24 hours.
    private func modelMixData(_ ins: Insights) -> (cols: [DayStack.Column], keys: [String], domain: ClosedRange<Date>) {
        let a = model.historyActivity(filter.withoutRange)
        let cols: [DayStack.Column]
        let domain: ClosedRange<Date>
        if mixView == .hours {
            let day = a.lastDay(now: model.now)
            cols = day.hours.map { DayStack.Column(date: $0.date, values: $0.models) }
            domain = day.domain
        } else {
            cols = a.days.map { DayStack.Column(date: $0.date, values: $0.models) }
            domain = dayDomain(ins)
        }
        let present = Set(cols.flatMap { $0.values.filter { $0.value > 0 }.keys })
        let keys = Self.modelOrder.filter(present.contains) + present.subtracting(Self.modelOrder).sorted()
        return (cols, keys, domain)
    }

    private func modelMixSub(_ ins: Insights) -> String {
        let d = modelMixData(ins)
        let hourly = mixView == .hours
        let sums = d.cols.map { ($0.date, $0.values.values.reduce(0, +)) }
        let total = sums.reduce(0) { $0 + $1.1 }
        let lead: String
        switch mixView {
        case .money: lead = "Work value by model, each day"
        case .share: lead = "Each day's work value split by model"
        case .hours: lead = "Work value by model, each hour"
        }
        guard total > 0, let peak = sums.max(by: { $0.1 < $1.1 }) else { return lead }
        let when = hourly ? HistoryText.clock(peak.0) : Fmt.day(peak.0)
        // An average, not a total: the API value tile also counts hours sent without a model split.
        let n = Double(max(1, hourly ? 24 : ins.days))
        let avg = mixView == .share ? "" : " · \(Fmt.money(total / n)) a\(hourly ? "n hour" : " day") on average"
        return "\(lead)\(avg) · busiest \(when) \(Fmt.money(peak.1))"
    }

    private func modelMix(_ ins: Insights) -> some View {
        let d = modelMixData(ins)
        let hourly = mixView == .hours
        return Group {
            if d.keys.isEmpty {
                EmptyLine(text: hourly ? "No model split in the last 24 hours." : "No model split yet: each Mac sends it from its next read.")
            } else {
                DayStack(columns: d.cols, keys: d.keys, domain: d.domain, share: mixView == .share,
                         color: Self.modelColor, name: Self.modelName, value: { Fmt.money($0) }, height: 220,
                         picked: [], range: hourly ? nil : range, onRange: hourly ? { _ in } : setRange,
                         unit: hourly ? .hour : .day, formatAxis: mixView != .share, lines: mixView != .share)
                .id(mixView)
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
            let resets = (s?.resets ?? []).map { "\(Fmt.day($0.at)): \(Int($0.left.rounded()))% unused" + ($0.coupon == nil ? "" : " (after an early reset)") }
            var help = [String]()
            if !resets.isEmpty { help.append("Resets in this view:\n" + resets.joined(separator: "\n")) }
            for e in s?.early ?? [] {
                let what = e.kind == .fable ? "Fable reset" : k.hasPrefix("codex") ? "Early reset (a coupon, or one given to everyone)" : "Reset coupon"
                help.append("\(what), +\(Int(e.back.rounded()))%: \(e.story(now: model.now))")
            }
            if let s, s.cappedDays > 0 { help.append("Full (\(Int(full))% or more) on \(Fmt.count(s.cappedDays, "day"))") }
            if let s, s.usedPct > 0 { help.append("\(Int(s.usedPct.rounded()))% of a week used in this view") }
            return RankRow(id: k, title: name(k), detail: couponDetail(s), tint: color(k),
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

    /// Under an account's name: the coupons it used in this view and how much of them it used.
    private func couponDetail(_ s: QuotaStats?) -> String {
        let used = (s?.early ?? []).filter { $0.kind == .coupon }
        guard let last = used.last else { return "" }
        let what = s?.account.hasPrefix("codex") == true ? "early reset" : "reset coupon"
        return (used.count == 1 ? what : "\(used.count) \(what)s, last") + " \(Fmt.day(last.at)): \(last.usedText)"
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
