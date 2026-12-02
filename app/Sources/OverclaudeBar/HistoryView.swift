import Charts
import OverclaudeCore
import SwiftUI

/// The dashboard's History tab: how the past days went across every Mac. Answers, in
/// order: how much work and where (tiles), how each account's week filled up, how the
/// work spread over days, how long each Mac spent on each account, which sessions and
/// folders used the most, and when the work happens.
struct HistoryView: View {
    @ObservedObject var model: AppModel
    let width: CGFloat
    @State private var dailyBy = 0          // 0 = by account, 1 = by Mac
    @State private var heatMac: String? = nil
    /// The day or moment under the pointer on a chart.
    @State private var hoverWeek: Date? = nil
    @State private var allSwaps = false

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gutter) {
            toolbar
            if model.insightsFailed {
                ReadFailed(title: "Couldn't read \(model.insightsDays) days of history",
                           detail: "The read came back without numbers. A Mac reading its logs for the first time can take several minutes; trying again picks up where it left off. If it keeps failing, run “swap-guard insights --days \(model.insightsDays)” in Terminal to see why." + (model.insights.map { $0.days == model.insightsDays ? "" : " Below: the last \($0.days) days." } ?? ""),
                           retry: { model.loadInsights(force: true) },
                           back: model.insights.flatMap { old in old.days == model.insightsDays ? nil : ("Back to \(old.days) days", { model.insightsDays = old.days }) })
            }
            if let ins = model.insights, let activity = model.activitySummary {
                VStack(alignment: .leading, spacing: Space.gutter) {
                tiles(ins, activity).arrive(0)
                let weekly = ins.weeklyAccounts
                DashCard(title: "Quota used, every account", sub: weekSub(weekly)) { weekChart(ins, weekly) }.arrive(1)
                Pair(width: width, lead: 0.62) {
                    DashCard(title: "Work per day", sub: "Session-hours by account or Mac") {
                        Segmented(options: [(0, "By account"), (1, "By Mac")], selection: $dailyBy, height: 26, track: DS.row)
                    } content: { unifiedDaily(activity) }
                } b: {
                    DashCard(title: "Time on each account", sub: "Total session-hours across all Macs") { unifiedHours(activity) }
                }.arrive(2)
                DashCard(title: "Where the usage went", sub: "Sessions ranked by active hours") { unifiedSessions(activity) }.arrive(3)
                Pair(width: width, lead: 0.62) {
                    DashCard(title: "When you work", sub: "Session-hours by weekday and hour") {
                        Segmented(options: [(String?.none, "All Macs")] + (ins.macs ?? []).map { (Optional($0.name), $0.name) },
                                  selection: $heatMac, height: 26, track: DS.row)
                    } content: { heat(heatMac.map { activity.macGrids[$0] ?? Array(repeating: Array(repeating: 0.0, count: 24), count: 7) } ?? activity.grid) }
                } b: {
                    DashCard(title: "Claude swaps", sub: "Account switches in this range") { swaps(ins) }
                }.arrive(4)
                }
                .stale(ins.days != model.insightsDays && !model.insightsFailed)
                Footnote(text: "A session-hour is one session with recorded usage in an hour. Claude value uses API list prices; Codex tokens come from session logs.")
            } else if !model.insightsFailed {
                FirstLoad(width: width, title: "Reading the history on every Mac", since: model.insightsSince,
                          macs: (model.status?.allMacs ?? []).map { ($0.displayName, false) }, tiles: 5)
            }
        }
        .padding(Space.page(width))
        .onAppear { model.loadInsights() }
        .onReceive(Timer.publish(every: 600, on: .main, in: .common).autoconnect()) { _ in
            model.loadInsights()
        }
    }

    // MARK: toolbar

    private var toolbar: some View {
        let ins = model.insights
        let missing = (ins?.macs ?? []).filter { $0.answered == false }.map { m in
            m.readAt.map { "\(m.name) shows numbers from \(Fmt.age(model.now.timeIntervalSince1970 - $0)) ago" }
                ?? "\(m.name) is still reading its logs"
        }
        let note = ins.map { i in missing.isEmpty ? "\((i.macs ?? []).count) Macs · \(age(i))" : "\(missing.joined(separator: " · ")) · \(age(i))" } ?? ""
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

    // MARK: tiles

    private func tiles(_ ins: Insights, _ a: ActivitySummary) -> some View {
        let accounts = a.hours.values.flatMap { $0 }.reduce(into: [String: Int]()) { $0[$1.key, default: 0] += $1.value }
        let top = accounts.max { $0.value < $1.value }
        let mac = a.hours.max { $0.value.values.reduce(0, +) < $1.value.values.reduce(0, +) }
        let session = a.sessions.first
        return EqualRow(width: width, count: 5) {
            StatTile(label: "Session-hours · \(ins.days) days", value: "\(a.total) h", sub: "across providers")
            StatTile(label: "API value", value: money(ins.totalUsd), sub: "Claude list prices")
            StatTile(label: "Top account", value: top.map { a.names[$0.key] ?? $0.key } ?? "–", sub: top.map { "\($0.value) h" } ?? "")
            StatTile(label: "Busiest Mac", value: mac?.key ?? "–", sub: mac.map { "\($0.value.values.reduce(0, +)) h" } ?? "")
            StatTile(label: "Top session", value: session.map { $0.title.isEmpty ? Self.shortFolder($0.folder) : $0.title } ?? "–", sub: session.map { "\($0.hours.count) h · \($0.mac)" } ?? "")
        }
    }

    private func unifiedDaily(_ a: ActivitySummary) -> some View {
        let keys = Array(Set(a.days.flatMap { (dailyBy == 0 ? $0.byAccount : $0.byMac).keys })).sorted()
        return VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(a.days) { day in
                    ForEach(keys, id: \.self) { key in
                        if let n = (dailyBy == 0 ? day.byAccount : day.byMac)[key] {
                            BarMark(x: .value("Day", day.date, unit: .day), y: .value("Session-hours", n))
                                .foregroundStyle(dailyBy == 0 ? color(key) : macColor(key, in: keys))
                        }
                    }
                }
            }.frame(height: 220)
            if dailyBy == 0 { legend(keys) { a.names[$0] ?? $0 } } else { macLegend(keys) }
        }
    }

    private func unifiedHours(_ a: ActivitySummary) -> some View {
        let totals = a.hours.values.flatMap { $0 }.reduce(into: [String: Int]()) { $0[$1.key, default: 0] += $1.value }
        let ranked = totals.sorted { lhs, rhs in
            lhs.value == rhs.value ? lhs.key < rhs.key : lhs.value > rhs.value
        }
        let maximum = CGFloat(max(1, ranked.first?.value ?? 0))
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(ranked, id: \.key) { alias, count in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(a.names[alias] ?? alias).font(DS.font(12, .heavy))
                        Spacer()
                        Text("\(count) h").font(DS.font(11, .medium)).foregroundStyle(DS.muted)
                    }
                    GeometryReader { g in
                        RoundedRectangle(cornerRadius: 3).fill(color(alias))
                            .frame(width: g.size.width * CGFloat(count) / maximum)
                    }.frame(height: 10)
                }
            }
        }
    }

    private func unifiedSessions(_ a: ActivitySummary) -> some View {
        let top = Double(max(1, a.sessions.first?.hours.count ?? 0))
        return RankTable(first: "Session / folder", columns: [("Hours", 60), ("Usage", 90)], rows: a.sessions.map { session in
            let accounts = session.accounts.sorted { $0.value.count > $1.value.count }
            return RankRow(id: session.id, title: session.title.isEmpty ? Self.shortFolder(session.folder) : session.title,
                           detail: (accounts.map { a.names[$0.key] ?? $0.key } + [session.mac]).joined(separator: " · "),
                           split: accounts.map { (Double($0.value.count) / top, color($0.key)) },
                           values: ["\(session.hours.count) h", session.id.hasPrefix("codex|") ? "\(Burn.tokens(Double(session.tokens))) tokens" : money(session.usd)],
                           sortKeys: [Double(session.hours.count), session.id.hasPrefix("codex|") ? Double(session.tokens) : session.usd], help: session.folder)
        }, limit: 10, numbered: true)
    }

    // MARK: week chart

    private func weekSub(_ accts: [Insights.Account]) -> String {
        let first = accts.compactMap { $0.series?.first?.date }.min()
        return first.map { "Quota used by account and window · readings since \(Fmt.day($0))" } ?? "No readings yet"
    }

    private func weekChart(_ ins: Insights, _ accts: [Insights.Account]) -> some View {
        // The chart spans the picked range, so 7, 14 and 30 days look different even
        // where the week readings (kept since overclaude 1.11) start later; the part
        // before the first reading is shaded and says so.
        let end = model.now
        let start = end.addingTimeInterval(-Double(ins.days) * 86400)
        let first = accts.compactMap { $0.series?.first?.date }.min()
        let step = ins.days <= 7 ? 1 : ins.days <= 14 ? 2 : 5
        return VStack(alignment: .leading, spacing: 8) {
            Chart {
                if let f = first, f > start.addingTimeInterval(3600) {
                    RectangleMark(xStart: .value("from", start), xEnd: .value("to", f), yStart: .value("lo", 0), yEnd: .value("hi", 100))
                        .foregroundStyle(DS.row.opacity(0.8))
                        .annotation(position: .overlay, alignment: .center) {
                            Text("No quota readings before \(Fmt.day(f))")
                                .font(DS.font(10.5, .semibold)).foregroundStyle(DS.faint)
                                .multilineTextAlignment(.center).padding(.horizontal, 6)
                        }
                }
                ForEach(accts) { a in
                    if a.series?.count == 1, let p = a.series?.first, let w = p.w {
                        PointMark(x: .value("t", p.date), y: .value("week", w)).foregroundStyle(color(a.chartAccount ?? a.alias))
                    }
                    ForEach(Array((a.series ?? []).enumerated()), id: \.offset) { _, p in
                        if let w = p.w {
                            LineMark(x: .value("t", p.date), y: .value("week", w), series: .value("a", a.alias))
                                .foregroundStyle(color(a.chartAccount ?? a.alias))
                                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: a.shortWindow == true ? [5, 4] : []))
                                .interpolationMethod(.stepEnd)
                        }
                    }
                }
                ForEach(accts) { a in
                    ForEach(Array((a.shortWindow == true ? [] : Insights.drops(a.series ?? [])).enumerated()), id: \.offset) { _, d in
                        PointMark(x: .value("t", d.at), y: .value("week", d.to))
                            .symbol(symbol: { resetDot(color(a.chartAccount ?? a.alias), kind: d.kind) })
                    }
                }
                RuleMark(y: .value("full", 100)).foregroundStyle(DS.bad.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                if let h = hoverWeek {
                    RuleMark(x: .value("at", h)).foregroundStyle(DS.ink.opacity(0.25)).lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) { weekTip(accts, at: h) }
                }
            }
            .chartXSelection(value: $hoverWeek)
            .chartYScale(domain: 0...100)
            .chartXScale(domain: start...end)
            .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: step)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: ins.days <= 7 ? .dateTime.weekday(.abbreviated).day() : .dateTime.month(.abbreviated).day())
                }
            }
            .frame(height: width < 600 ? 180 : 240)
            HStack(spacing: 16) {
                FlowLayout(spacing: 10) {
                    ForEach(accts) { a in
                        let account = a.chartAccount ?? a.alias
                        let name = a.chartName ?? a.alias
                        HStack(spacing: 5) {
                            quotaKey(color(account), dashed: a.shortWindow == true)
                            Text(model.status?.usage(alias: account).map { "\(name) · \($0.planLabel)" } ?? name)
                                .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                        }
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) { Circle().fill(DS.muted).frame(width: 8, height: 8); Text("weekly reset") }
                HStack(spacing: 5) { Circle().strokeBorder(DS.muted, lineWidth: 1.6).frame(width: 8, height: 8); Text("reset coupon") }
                    .help("The week went back to 0% before its reset date: a weekly reset coupon was used.")
                HStack(spacing: 5) { resetDot(DS.muted, kind: .fable).scaleEffect(0.9); Text("Fable reset") }
                    .help("The week dropped before its reset date but not to 0%: the Fable usage was reset and taken off the week.")
            }
            .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
        }
    }

    /// Each account's week % at the moment under the pointer.
    private func weekTip(_ accts: [Insights.Account], at t: Date) -> some View {
        let ts = t.timeIntervalSince1970
        let rows: [(String, Double)] = accts.compactMap { a in
            guard let p = (a.series ?? []).last(where: { $0.t <= ts && $0.w != nil }), let w = p.w else { return nil }
            return (a.alias, w)
        }.sorted { $0.1 > $1.1 }
        return VStack(alignment: .leading, spacing: 4) {
            Text(t.formatted(.dateTime.weekday(.abbreviated).day().hour().minute())).font(DS.font(10.5, .heavy))
            ForEach(rows, id: \.0) { r in
                HStack(spacing: 6) {
                    let a = accts.first { $0.alias == r.0 }
                    quotaKey(color(a?.chartAccount ?? r.0), dashed: a?.shortWindow == true)
                    Text(accts.first { $0.alias == r.0 }?.chartName ?? r.0).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                    Spacer(minLength: 10)
                    Text("\(Int(r.1.rounded()))%").font(DS.font(10.5, .bold)).monospacedDigit()
                }
            }
        }
        .padding(9).frame(width: 160, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.card).shadow(color: .black.opacity(0.12), radius: 10, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.line))
    }

    private func quotaKey(_ color: Color, dashed: Bool) -> some View {
        Path { path in path.move(to: CGPoint(x: 0, y: 4)); path.addLine(to: CGPoint(x: 16, y: 4)) }
            .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: dashed ? [4, 3] : []))
            .frame(width: 16, height: 8)
    }

    /// Filled circle = weekly reset, open circle = reset coupon, open diamond = Fable reset.
    @ViewBuilder private func resetDot(_ c: Color, kind: Insights.Drop.Kind) -> some View {
        if kind == .fable {
            RoundedRectangle(cornerRadius: 1.5).strokeBorder(c, lineWidth: 2)
                .background(RoundedRectangle(cornerRadius: 1.5).fill(Color.white))
                .frame(width: 8, height: 8).rotationEffect(.degrees(45))
        } else {
            Circle().strokeBorder(c, lineWidth: 2)
                .background(Circle().fill(kind == .coupon ? Color.white : c))
                .frame(width: 9, height: 9)
        }
    }

    /// The last two parts of a folder; a session scratchpad reads "scratchpad".
    static func shortFolder(_ f: String) -> String {
        if f.isEmpty { return "no folder" }
        if f == "~" { return "home folder" }
        if f.contains("/scratchpad") || f.hasPrefix("/private/tmp") || f.hasPrefix("/tmp") { return "scratchpad" }
        let parts = f.split(separator: "/")
        return parts.count <= 2 ? f : "…/" + parts.suffix(2).joined(separator: "/")
    }

    // MARK: heat and swaps

    private func heat(_ g: [[Double]]) -> some View {
        let peak = max(0.01, g.flatMap { $0 }.max() ?? 0.01)
        let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(0..<7, id: \.self) { d in
                HStack(spacing: 2) {
                    Text(days[d]).font(DS.font(10, .bold)).foregroundStyle(DS.muted).frame(width: 30, alignment: .leading)
                    ForEach(0..<24, id: \.self) { h in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(heatColor(g[d][h] / peak))
                            .frame(height: 22)
                            .help(String(format: "%@ %02d:00 · %@", days[d], h, "\(Int(g[d][h])) session-hours"))
                    }
                }
            }
            HStack(spacing: 2) {
                Text("").frame(width: 30)
                ForEach(0..<24, id: \.self) { h in
                    Text(h % 6 == 0 ? "\(h)" : "").font(DS.font(9, .semibold)).foregroundStyle(DS.faint).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func heatColor(_ f: Double) -> Color {
        if f <= 0 { return Color.white }
        if f < 0.15 { return Color(hex: 0xD3EEFC) }
        if f < 0.4 { return Color(hex: 0x9FD8F8) }
        if f < 0.7 { return Color(hex: 0x5CBCF0) }
        return Color(hex: 0x2F86B8)
    }

    private func swaps(_ ins: Insights) -> some View {
        let list = allSwaps ? (ins.swaps ?? []) : Array((ins.swaps ?? []).prefix(6))
        return VStack(alignment: .leading, spacing: 0) {
            if list.isEmpty {
                Text("None recorded in this range. Swaps are logged from overclaude 1.11 on.")
                    .font(DS.font(11.5, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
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
            if (ins.swaps ?? []).count > 6 {
                Button { animate(Motion.soft) { allSwaps.toggle() } } label: {
                    Text(allSwaps ? "Show fewer" : "Show \((ins.swaps ?? []).count - 6) earlier")
                        .font(DS.font(11, .bold)).foregroundStyle(DS.muted)
                }
                .buttonStyle(.press).padding(.top, 8)
            }
        }
    }

    // MARK: helpers

    private func color(_ alias: String) -> Color {
        alias == "unknown" ? DS.faint.opacity(0.6) : DS.main(model.character(alias))
    }

    private func macColor(_ mac: String, in all: [String]) -> Color {
        let palette = [Color(hex: 0x232B3A), Color(hex: 0x2F86B8), Color(hex: 0x9FD8F8), Color(hex: 0x7A8496)]
        return palette[(all.firstIndex(of: mac) ?? 0) % palette.count]
    }

    private func legend(_ aliases: [String], name: @escaping (String) -> String = { $0 }) -> some View {
        FlowLayout(spacing: 10) {
            ForEach(aliases, id: \.self) { a in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3).fill(color(a)).frame(width: 10, height: 10)
                    Text(a == "unknown" ? "unknown account" : name(a)).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                }
            }
        }
    }

    private func macLegend(_ macs: [String]) -> some View {
        FlowLayout(spacing: 10) {
            ForEach(macs, id: \.self) { m in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3).fill(macColor(m, in: macs)).frame(width: 10, height: 10)
                    Text(m).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                }
            }
        }
    }


    private func money(_ v: Double?) -> String {
        guard let v else { return "–" }
        if v >= 1000 { return String(format: "$%.1fk", v / 1000) }
        return String(format: "$%.0f", v)
    }



}
