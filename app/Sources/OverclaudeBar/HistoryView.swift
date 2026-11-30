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

    var body: some View {
        VStack(spacing: 14) {
            toolbar
            if let ins = model.insights {
                tiles(ins).arrive(0)
                block("Week used, every account", sub: weekSub(ins)) { weekChart(ins) }.arrive(1)
                DashboardView.pair(width, side: 400) {
                    block("Work per day", sub: "What each day's work would cost at API prices") { daily(ins) }
                } _: {
                    block("Time on each account", sub: "Hours with work, per Mac") { timeOnAccounts(ins) }
                }
                .arrive(2)
                block("Where the usage went", sub: "The sessions that did the most work") { sessions(ins) }.arrive(3)
                DashboardView.pair(width, side: 340) {
                    block("When you work", sub: "Work by weekday and hour") { heat(ins) }
                } _: {
                    block("Swaps", sub: "Account switches in this range") { swaps(ins) }
                }
                .arrive(4)
                Text("Work is measured as what the messages would cost at API list prices, the only figure the logs give for every session. It shows where the work went; it is not a % of a week's limit. Week % comes from the usage history, which starts when overclaude 1.11 was installed.")
                    .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 8) {
                    SpinningIcon(name: "arrow.triangle.2.circlepath", spinning: model.loadingInsights, size: 20)
                        .foregroundStyle(DS.faint).padding(.bottom, 4)
                    Text(model.loadingInsights ? "Reading the session logs on every Mac… the first time can take a few minutes." : "No history yet.")
                        .font(DS.font(12, .medium)).foregroundStyle(DS.muted).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 80)
            }
        }
        .padding(width < 600 ? 12 : 18)
        .onAppear { model.loadInsights() }
    }

    // MARK: toolbar

    private var toolbar: some View {
        HStack(spacing: 10) {
            Segmented(options: [7, 14, 30].map { ($0, "\($0) days") },
                      selection: Binding(get: { model.insightsDays }, set: { model.insightsDays = $0 }),
                      track: DS.row)
            Spacer()
            if let ins = model.insights {
                let missing = (ins.macs ?? []).filter { $0.answered == false }.map { m in
                    m.readAt.map { "\(m.name) shows numbers from \(Fmt.age(model.now.timeIntervalSince1970 - $0)) ago" }
                        ?? "\(m.name) is still reading its logs, it will show up on its own"
                }
                Text(missing.isEmpty ? "\((ins.macs ?? []).count) Macs · \(age(ins))"
                                     : "\(missing.joined(separator: " · ")) · \(age(ins))")
                    .font(DS.font(11, .semibold)).foregroundStyle(missing.isEmpty ? DS.muted : DS.warn)
                    .lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(Motion.soft, value: missing.isEmpty)
            }
        }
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
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: width < 600 ? 150 : 200), spacing: 12)], spacing: 12) {
            tile("Work in \(ins.days) days", money(ins.totalUsd), "at API prices")
            tile("Hours with work", "\(hours) h", "summed over \((ins.macs ?? []).filter { $0.readAt != nil || $0.answered != false }.count) Macs")
            tile("Most used account", topA?.alias ?? "–", topA.map { "\(pct($0.usd, tot)) of the work · \($0.activeHours ?? 0) h" } ?? "",
                 tint: topA.map { DS.main(model.character($0.alias)) })
            tile("Busiest Mac", topM?.name ?? "–", topM.map { "\(pct($0.usd, tot)) of the work · \($0.activeHours ?? 0) h" } ?? "")
            if let topS { tile("Biggest session", topS.name, "\(topS.mac) · \(pct(topS.usd, tot)) of the work") }
        }
    }

    private func tile(_ label: String, _ value: String, _ sub: String, tint: Color? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(DS.font(9.5, .bold)).tracking(0.5).foregroundStyle(DS.faint)
            HStack(spacing: 6) {
                if let tint { Circle().fill(tint).frame(width: 9, height: 9) }
                Text(value).font(DS.font(20, .heavy)).lineLimit(1).minimumScaleFactor(0.6)
            }
            Text(sub).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted).lineLimit(2)
        }
        .padding(14).frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(DS.row))
        .hoverLift(1.015)
    }

    // MARK: week chart

    private func weekSub(_ ins: Insights) -> String {
        let first = (ins.accounts ?? []).compactMap { $0.series?.first?.date }.min()
        return first.map { "Each account's week %, as read every hour since \(Fmt.day($0))" } ?? "No readings yet"
    }

    private func weekChart(_ ins: Insights) -> some View {
        let accts = (ins.accounts ?? []).filter { !($0.series ?? []).isEmpty }
        return VStack(alignment: .leading, spacing: 8) {
            Chart {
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
                            .foregroundStyle(color(a.alias)).symbolSize(40)
                            .annotation(position: .top, spacing: 2) {
                                Text(d.early ? "early reset" : "reset").font(DS.font(9.5, .bold)).foregroundStyle(DS.muted)
                            }
                    }
                }
                RuleMark(y: .value("full", 100)).foregroundStyle(DS.bad.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            .chartYScale(domain: 0...100)
            .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
            .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.weekday(.abbreviated).day()) } }
            .frame(height: width < 600 ? 180 : 230)
            legend(accts.map(\.alias))
            Text("\u{201C}reset\u{201D} is the weekly reset; \u{201C}early reset\u{201D} is a drop with the reset date unchanged (the week was reset early).").font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
        }
    }

    // MARK: daily

    private func daily(_ ins: Insights) -> some View {
        let days = ins.daily ?? []
        let keys: [String] = dailyBy == 0
            ? (ins.accounts ?? []).map(\.alias)
            : (ins.macs ?? []).map(\.name)
        return VStack(alignment: .leading, spacing: 8) {
            Segmented(options: [(0, "By account"), (1, "By Mac")], selection: $dailyBy, height: 22, fontSize: 11)
            Chart {
                ForEach(days) { d in
                    let parts = dailyBy == 0 ? (d.byAccount ?? [:]) : (d.byMac ?? [:])
                    ForEach(keys, id: \.self) { k in
                        if let v = parts[k], v > 0, let date = d.date {
                            BarMark(x: .value("day", date, unit: .day), y: .value("usd", v))
                                .foregroundStyle(dailyBy == 0 ? color(k) : macColor(k, in: keys))
                                .cornerRadius(3)
                        }
                    }
                }
            }
            .chartYAxis { AxisMarks { v in AxisGridLine(); AxisValueLabel { Text(money(v.as(Double.self))) } } }
            .chartXAxis { AxisMarks(values: .stride(by: .day, count: days.count > 14 ? 3 : 1)) { _ in AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .frame(height: 200)
            if dailyBy == 0 { legend(keys) } else { macLegend(keys) }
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
        let list = Array((ins.sessions ?? []).prefix(width < 600 ? 10 : 15))
        let tot = max(ins.totalUsd ?? 0, 0.01)
        let top = max(list.first?.usd ?? 1, 0.01)
        return VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(list.enumerated()), id: \.offset) { i, x in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(i + 1)").font(DS.font(11, .heavy)).foregroundStyle(DS.faint).frame(width: 16, alignment: .trailing)
                        Text(x.name).font(DS.font(12, .bold)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(pct(x.usd, tot)).font(DS.font(12, .heavy)).monospacedDigit()
                    }
                    HStack(spacing: 6) {
                        Spacer().frame(width: 16)
                        GeometryReader { g in
                            HStack(spacing: 1) {
                                ForEach(Array((x.accounts ?? []).enumerated()), id: \.offset) { _, a in
                                    Rectangle().fill(color(a.acct ?? "unknown"))
                                        .frame(width: max(1, CGFloat((a.usd ?? 0) / top) * g.size.width))
                                }
                            }
                            .clipShape(Capsule())
                            .animation(Motion.fill, value: x.usd)
                        }
                        .frame(height: 6)
                    }
                    HStack(spacing: 6) {
                        Spacer().frame(width: 16)
                        Text(sessionLine(x)).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).lineLimit(1)
                    }
                }
                .hoverRow(radius: 10, inset: 8)
                .help("\(x.folder.map(Self.shortFolder) ?? "") · \(x.session)")
            }
        }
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
        let macs = (ins.macs ?? []).map(\.name)
        let g = ins.hourGrid(mac: heatMac)
        let peak = max(0.01, g.flatMap { $0 }.max() ?? 0.01)
        let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
        return VStack(alignment: .leading, spacing: 6) {
            Segmented(options: [(String?.none, "All Macs")] + macs.map { (Optional($0), $0) },
                      selection: $heatMac, height: 22, fontSize: 11)
            ForEach(0..<7, id: \.self) { d in
                HStack(spacing: 2) {
                    Text(days[d]).font(DS.font(10, .bold)).foregroundStyle(DS.muted).frame(width: 30, alignment: .leading)
                    ForEach(0..<24, id: \.self) { h in
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(heatColor(g[d][h] / peak))
                            .frame(height: 14)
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
        let list = Array((ins.swaps ?? []).prefix(10))
        return VStack(alignment: .leading, spacing: 7) {
            if list.isEmpty {
                Text("None recorded in this range. Swaps are logged from overclaude 1.11 on.")
                    .font(DS.font(11, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(list.enumerated()), id: \.offset) { _, e in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(e.t.map { Fmt.when(Date(timeIntervalSince1970: $0), now: model.now) } ?? "?")
                        .font(DS.font(10.5, .bold)).foregroundStyle(DS.muted).frame(width: 92, alignment: .leading)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(e.mac ?? "?"): \(e.from ?? "?") → \(e.to ?? "?")").font(DS.font(11.5, .bold))
                        Text(e.by.map { "by \($0)" } ?? "").font(DS.font(10, .medium)).foregroundStyle(DS.muted)
                    }
                }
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

    private func block<C: View>(_ title: String, sub: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.font(15, .heavy))
                Text(sub).font(DS.font(11.5, .semibold)).foregroundStyle(DS.muted)
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(DS.row))
    }
}
