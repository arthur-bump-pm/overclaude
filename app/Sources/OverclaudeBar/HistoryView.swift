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
    @State private var hoverDay: Date? = nil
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
            if let ins = model.insights {
                VStack(alignment: .leading, spacing: Space.gutter) {
                tiles(ins).arrive(0)
                DashCard(title: "Week used, every account", sub: weekSub(ins)) { weekChart(ins) }.arrive(1)
                Pair(width: width, lead: 0.62) {
                    DashCard(title: "Work per day", sub: "What each day's work would cost at API prices") {
                        Segmented(options: [(0, "By account"), (1, "By Mac")], selection: $dailyBy, height: 26, track: DS.row)
                    } content: { daily(ins) }
                } b: {
                    DashCard(title: "Time on each account", sub: "Hours with work, per Mac") { timeOnAccounts(ins) }
                }
                .arrive(2)
                DashCard(title: "Where the usage went", sub: "The sessions that did the most work, and the accounts they ran on") { sessions(ins) }.arrive(3)
                Pair(width: width, lead: 0.62) {
                    DashCard(title: "When you work", sub: "Work by weekday and hour") {
                        Segmented(options: [(String?.none, "All Macs")] + (ins.macs ?? []).map { (Optional($0.name), $0.name) },
                                  selection: $heatMac, height: 26, track: DS.row)
                    } content: { heat(ins) }
                } b: {
                    DashCard(title: "Swaps", sub: "Account switches in this range") { swaps(ins) }
                }
                .arrive(4)
                }
                .stale(ins.days != model.insightsDays && !model.insightsFailed)
                Footnote(text: "Work is measured as what the messages would cost at API list prices, the only figure the logs give for every session. Week % comes from the usage history, which starts when overclaude 1.11 was installed.")
            } else if !model.insightsFailed {
                FirstLoad(width: width, title: "Reading the history on every Mac", since: model.insightsSince,
                          macs: (model.status?.allMacs ?? []).map { ($0.displayName, false) }, tiles: 5)
            }
        }
        .padding(Space.page(width))
        .onAppear { model.loadInsights() }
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

    private func tiles(_ ins: Insights) -> some View {
        let tot = max(ins.totalUsd ?? 0, 0.01)
        let accts = (ins.accounts ?? []).filter { $0.alias != "unknown" }
        let topA = accts.max { ($0.usd ?? 0) < ($1.usd ?? 0) }
        let topM = (ins.macs ?? []).max { ($0.usd ?? 0) < ($1.usd ?? 0) }
        let hours = (ins.macs ?? []).reduce(0) { $0 + ($1.activeHours ?? 0) }
        let topS = ins.sessions?.first
        return EqualRow(width: width, count: 5) {
            StatTile(label: "Work in \(ins.days) days", value: money(ins.totalUsd), sub: "at API prices")
            StatTile(label: "Hours with work", value: "\(hours) h", sub: "summed over \((ins.macs ?? []).filter { $0.readAt != nil || $0.answered != false }.count) Macs")
            StatTile(label: "Most used account", value: topA?.alias ?? "–", sub: topA.map { "\(pct($0.usd, tot)) of the work · \($0.activeHours ?? 0) h" } ?? "",
                     tint: topA.map { DS.main(model.character($0.alias)) })
            StatTile(label: "Busiest Mac", value: topM?.name ?? "–", sub: topM.map { "\(pct($0.usd, tot)) of the work · \($0.activeHours ?? 0) h" } ?? "")
            StatTile(label: "Biggest session", value: topS?.name ?? "–", sub: topS.map { "\($0.mac) · \(pct($0.usd, tot)) of the work" } ?? "")
        }
    }

    // MARK: week chart

    private func weekSub(_ ins: Insights) -> String {
        let first = (ins.accounts ?? []).compactMap { $0.series?.first?.date }.min()
        return first.map { "Each account's week %, as read every hour since \(Fmt.day($0))" } ?? "No readings yet"
    }

    private func weekChart(_ ins: Insights) -> some View {
        let accts = (ins.accounts ?? []).filter { !($0.series ?? []).isEmpty }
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
                            Text("No week readings before \(Fmt.day(f))")
                                .font(DS.font(10.5, .semibold)).foregroundStyle(DS.faint)
                                .multilineTextAlignment(.center).padding(.horizontal, 6)
                        }
                }
                ForEach(accts) { a in
                    ForEach(Array((a.series ?? []).enumerated()), id: \.offset) { _, p in
                        if let w = p.w {
                            LineMark(x: .value("t", p.date), y: .value("week", w), series: .value("a", a.alias))
                                .foregroundStyle(color(a.alias))
                                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                                .interpolationMethod(.stepEnd)
                        }
                    }
                }
                ForEach(accts) { a in
                    ForEach(Array(Insights.drops(a.series ?? []).enumerated()), id: \.offset) { _, d in
                        PointMark(x: .value("t", d.at), y: .value("week", d.to))
                            .symbol(symbol: { resetDot(color(a.alias), kind: d.kind) })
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
                legend(accts.map(\.alias))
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
                    Circle().fill(color(r.0)).frame(width: 7, height: 7)
                    Text(r.0).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                    Spacer(minLength: 10)
                    Text("\(Int(r.1.rounded()))%").font(DS.font(10.5, .bold)).monospacedDigit()
                }
            }
        }
        .padding(9).frame(width: 160, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.card).shadow(color: .black.opacity(0.12), radius: 10, y: 4))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.line))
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

    // MARK: daily

    private func daily(_ ins: Insights) -> some View {
        let days = ins.daily ?? []
        let keys: [String] = dailyBy == 0
            ? (ins.accounts ?? []).map(\.alias)
            : (ins.macs ?? []).map(\.name)
        return VStack(alignment: .leading, spacing: 8) {
            Chart {
                ForEach(days) { d in
                    let parts = dailyBy == 0 ? (d.byAccount ?? [:]) : (d.byMac ?? [:])
                    ForEach(keys, id: \.self) { k in
                        if let v = parts[k], v > 0, let date = d.date {
                            BarMark(x: .value("day", date, unit: .day), y: .value("usd", v))
                                .foregroundStyle(dailyBy == 0 ? color(k) : macColor(k, in: keys))
                                .cornerRadius(3)
                                .opacity(hoverDay.map { Calendar.current.isDate($0, inSameDayAs: date) ? 1 : 0.35 } ?? 1)
                        }
                    }
                }
            }
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { Text(money(v.as(Double.self))) } } }
            .chartXAxis { AxisMarks(values: .stride(by: .day, count: days.count > 14 ? 3 : 1)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .chartXSelection(value: $hoverDay)
            .overlay(alignment: .topLeading) { dayTip(days, keys: keys) }
            .frame(height: 220)
            Spacer(minLength: 0)
            if dailyBy == 0 { legend(keys) } else { macLegend(keys) }
        }
    }

    /// The day under the pointer: its total and each part, in a small card.
    @ViewBuilder private func dayTip(_ days: [Insights.Day], keys: [String]) -> some View {
        let cal = Calendar.current
        if let h = hoverDay, let d = days.first(where: { $0.date.map { cal.isDate($0, inSameDayAs: h) } ?? false }) {
            let parts = (dailyBy == 0 ? d.byAccount : d.byMac) ?? [:]
            VStack(alignment: .leading, spacing: 4) {
                Text(d.date.map { $0.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)) } ?? d.day).font(DS.font(11, .heavy))
                Text(money(d.usd)).font(DS.font(16, .heavy)).monospacedDigit()
                ForEach(keys.filter { (parts[$0] ?? 0) > 0 }.sorted { (parts[$0] ?? 0) > (parts[$1] ?? 0) }, id: \.self) { k in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(dailyBy == 0 ? color(k) : macColor(k, in: keys)).frame(width: 8, height: 8)
                        Text(k).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                        Spacer(minLength: 10)
                        Text(money(parts[k])).font(DS.font(10.5, .bold)).monospacedDigit()
                    }
                }
            }
            .padding(10).frame(width: 190, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.card).shadow(color: .black.opacity(0.12), radius: 10, y: 4))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(DS.line))
            .padding(6)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
    }

    // MARK: time on each account

    private func timeOnAccounts(_ ins: Insights) -> some View {
        let macs = ins.macs ?? []
        let maxH = max(1, macs.map { ($0.byAccount ?? []).reduce(0) { $0 + ($1.hours ?? 0) } }.max() ?? 1)
        return VStack(alignment: .leading, spacing: 14) {
            ForEach(macs) { m in
                let parts = (m.byAccount ?? []).sorted { ($0.hours ?? 0) > ($1.hours ?? 0) }
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(m.name).font(DS.font(12, .heavy))
                        Spacer()
                        Text("\(m.activeHours ?? 0) h with work").font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                    }
                    GeometryReader { g in
                        HStack(spacing: 2) {
                            ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                                let w = CGFloat(p.hours ?? 0) / CGFloat(maxH) * g.size.width
                                RoundedRectangle(cornerRadius: 4).fill(color(p.acct ?? "unknown"))
                                    .frame(width: max(2, w - 2))
                                    .help("\(p.acct ?? "?"): \(p.hours ?? 0) h")
                            }
                        }
                    }
                    .frame(height: 14)
                    Text(parts.prefix(4).map { "\($0.acct ?? "?") \($0.hours ?? 0) h" }.joined(separator: " · "))
                        .font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).lineLimit(2)
                }
            }
            Text("An hour with work on two accounts counts for both.").font(DS.font(10, .medium)).foregroundStyle(DS.faint)
        }
    }

    // MARK: sessions and folders

    private func sessions(_ ins: Insights) -> some View {
        let list = ins.sessions ?? []
        let tot = max(ins.totalUsd ?? 0, 0.01)
        let top = max(list.first?.usd ?? 1, 0.01)
        let wide = Space.wide(width)
        return RankTable(first: "Session", columns: (wide ? [("Mac", 80), ("Hours", 60), ("Fable", 56)] : []) + [("Share", 56)],
                         rows: list.enumerated().map { i, x in
                             let accts = (x.accounts ?? []).sorted { ($0.usd ?? 0) > ($1.usd ?? 0) }
                             let fable = x.fableUsd.flatMap { f in x.usd.map { $0 > 0 ? "\(Int((f / $0 * 100).rounded()))%" : "–" } } ?? "–"
                             return RankRow(id: "\(i)\(x.session)", title: x.name,
                                            detail: accts.map { "\($0.acct ?? "?") \(money($0.usd))" }.joined(separator: " · "),
                                            split: accts.map { (($0.usd ?? 0) / top, color($0.acct ?? "unknown")) },
                                            values: (wide ? [x.mac, "\(x.hours ?? 0) h", fable] : []) + [pct(x.usd, tot)],
                                            sortKeys: (wide ? [0, Double(x.hours ?? 0), (x.fableUsd ?? 0) / max(x.usd ?? 1, 0.01)] : []) + [x.usd ?? 0],
                                            help: "\(x.folder.map(Self.shortFolder) ?? "") · \(x.session)")
                         }, limit: 10, numbered: true)
    }

    private func sessionLine(_ x: Insights.Session) -> String {
        var parts = [x.mac]
        parts.append("\(x.hours ?? 0) h")
        let accts = (x.accounts ?? []).compactMap(\.acct)
        parts.append(accts.count == 1 ? accts[0] : "\(accts.count) accounts")
        if let f = x.fableUsd, let u = x.usd, u > 0, f / u >= 0.05 { parts.append("Fable \(Int((f / u * 100).rounded()))%") }
        return parts.joined(separator: " · ")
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

    private func heat(_ ins: Insights) -> some View {
        let g = ins.hourGrid(mac: heatMac)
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
                            .help(String(format: "%@ %02d:00 · %@", days[d], h, money(g[d][h])))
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

    private func legend(_ aliases: [String]) -> some View {
        FlowLayout(spacing: 10) {
            ForEach(aliases, id: \.self) { a in
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 3).fill(color(a)).frame(width: 10, height: 10)
                    Text(a == "unknown" ? "unknown account" : a).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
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

    private func pct(_ v: Double?, _ tot: Double) -> String {
        let p = (v ?? 0) / tot * 100
        return p < 1 ? "<1%" : "\(Int(p.rounded()))%"
    }

}
