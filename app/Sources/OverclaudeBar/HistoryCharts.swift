import AppKit
import Charts
import OverclaudeCore
import SwiftUI

/// The History tab's charts. Each keeps its own pointer state, so moving the pointer
/// redraws one chart, not the page. Every chart works the same way:
/// hover = the exact values under the pointer; drag across = look at that stretch of
/// time (the whole tab follows); double-click = the whole range again; click a legend
/// key = only that one (⌘ or ⇧ click = add or remove it).

/// ⌘ or ⇧ held: a click adds to the pick instead of replacing it.
func addingToPick() -> Bool {
    let m = NSEvent.modifierFlags
    return m.contains(.command) || m.contains(.shift)
}

/// The hover card on every chart: the moment, then one line per series, value first.
struct ChartTip: View {
    struct Line: Identifiable {
        var id: String
        var color: Color
        var dashed = false
        var bar = false
        var name: String
        var value: String
        var faded = false
    }
    let title: String
    var sub: String = ""
    let lines: [Line]
    var width: CGFloat = 188

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(DS.font(10.5, .heavy))
                Spacer(minLength: 6)
                if !sub.isEmpty { Text(sub).font(DS.font(10.5, .bold)).foregroundStyle(DS.muted).monospacedDigit() }
            }
            ForEach(lines) { l in
                HStack(spacing: 6) {
                    SeriesKey(color: l.color, dashed: l.dashed, bar: l.bar)
                    Text(l.value).font(DS.font(10.5, .heavy)).monospacedDigit()
                    Text(l.name).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .opacity(l.faded ? 0.45 : 1)
            }
        }
        .padding(Space.pad / 2).frame(width: width, alignment: .leading)
        .cardChrome(radius: DS.radiusInner)
    }
}

/// A series' key: a short stroke for lines (dashed for a 5-hour window), a small
/// square for bars.
struct SeriesKey: View {
    let color: Color
    var dashed = false
    var bar = false
    var body: some View {
        if bar {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 10, height: 10)
        } else {
            Path { p in p.move(to: CGPoint(x: 0, y: 4)); p.addLine(to: CGPoint(x: 16, y: 4)) }
                .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: dashed ? [4, 3] : []))
                .frame(width: 16, height: 8)
        }
    }
}

/// One clickable legend key. Off (another one is picked): faded.
struct LegendKey: View {
    let color: Color
    var dashed = false
    var bar = true
    let name: String
    var off = false
    var help = ""
    var pick: ((Bool) -> Void)? = nil

    var body: some View {
        let label = HStack(spacing: 5) {
            SeriesKey(color: color, dashed: dashed, bar: bar)
            Text(name).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
        }
        .opacity(off ? 0.4 : 1)
        if let pick {
            Button { animate(Motion.soft) { pick(addingToPick()) } } label: { label.contentShape(Rectangle()) }
                .buttonStyle(.press)
                .help(help.isEmpty ? "Show only \(name) (⌘-click to add or remove)" : help)
        } else {
            label
        }
    }
}

/// Pointer layer over a chart's plot: hover, drag across, click and double-click, in
/// the chart's own dates.
struct PointerLayer: View {
    let proxy: ChartProxy
    @Binding var hover: Date?
    @Binding var drag: (Date, Date)?
    var onDrag: (Date, Date) -> Void
    var onTap: (() -> Void)? = nil
    var onDoubleTap: () -> Void

    var body: some View {
        GeometryReader { geo in
            let plot = proxy.plotFrame.map { geo[$0] } ?? CGRect(origin: .zero, size: geo.size)
            let at = { (x: CGFloat) -> Date? in
                proxy.value(atX: min(max(x, plot.minX), plot.maxX) - plot.minX, as: Date.self)
            }
            Rectangle().fill(Color.clear).contentShape(Rectangle())
                .onContinuousHover { phase in
                    switch phase {
                    case .active(let p): hover = p.x >= plot.minX - 4 && p.x <= plot.maxX + 4 ? at(p.x) : nil
                    case .ended: hover = nil
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 4)
                        .onChanged { v in
                            if let a = at(v.startLocation.x), let b = at(v.location.x) { drag = (min(a, b), max(a, b)); hover = nil }
                        }
                        .onEnded { _ in
                            if let d = drag { onDrag(d.0, d.1) }
                            drag = nil
                        }
                )
                .onTapGesture(count: 2) { onDoubleTap() }
                .simultaneousGesture(TapGesture().onEnded { onTap?() })
        }
    }
}

// MARK: - quota lines

/// Week % per account over the range, three ways: a lane per account (nothing hides
/// anything), every account on one chart (a reset is a faded drop), or a running total
/// that never resets (weeks of quota used: the slope is the pace). All three share
/// the crosshair readout, the legend picks and dragging across a stretch.
struct QuotaChart: View {
    enum Mode: String, CaseIterable { case lanes = "Lanes", together = "Together", total = "Running total" }

    let accts: [Insights.Account]
    let start: Date
    let end: Date
    let days: Int
    let height: CGFloat
    let color: (String) -> Color
    /// The name with its plan ("work · Max 20x").
    let label: (Insights.Account) -> String
    let picked: Set<String>
    let range: (Date, Date)?
    let fullAt: Double
    var mode: Mode = .lanes
    let onRange: ((Date, Date)?) -> Void
    let onPick: (String, Bool) -> Void

    @State private var hover: Date? = nil
    @State private var drag: (Date, Date)? = nil

    private func off(_ a: Insights.Account) -> Bool { !picked.isEmpty && !picked.contains(a.chartAccount ?? a.alias) }
    private func tint(_ a: Insights.Account) -> Color { color(a.chartAccount ?? a.alias) }

    private struct LinePoint: Identifiable {
        let id: String
        /// The account and piece: a reset starts a new piece.
        let series: String
        let seg: Int
        let date: Date
        let y: Double
    }

    /// Everything the three views draw, worked out once per body.
    private struct Lines {
        var week: [String: [(t: Double, w: Double, seg: Int)]] = [:]
        var total: [String: [(t: Double, weeks: Double)]] = [:]
    }
    private func lines() -> Lines {
        var l = Lines()
        for a in accts {
            let w = Insights.quotaLine(a.series ?? [])
            l.week[a.alias] = w
            l.total[a.alias] = Insights.quotaTotal(w, drops: Insights.drops(a.series ?? []))
        }
        return l
    }
    private func points(_ a: Insights.Account, _ l: Lines, total: Bool) -> [LinePoint] {
        let w = l.week[a.alias] ?? [], tot = l.total[a.alias] ?? []
        return w.indices.map { i in
            LinePoint(id: "\(a.alias)|\(i)", series: total ? a.alias : "\(a.alias)|\(w[i].seg)", seg: w[i].seg,
                      date: Date(timeIntervalSince1970: w[i].t), y: total ? (tot[i].weeks) : w[i].w)
        }
    }
    /// The value a line shows at a moment, in the view's units.
    private func value(_ a: Insights.Account, at d: Date, _ l: Lines, total: Bool) -> Double? {
        let t = d.timeIntervalSince1970
        if total {
            let tot = (l.total[a.alias] ?? []).map { (t: $0.t, w: $0.weeks, seg: 0) }
            return Insights.quotaValue(at: t, line: tot)
        }
        return Insights.quotaValue(at: t, line: l.week[a.alias] ?? [])
    }

    private var step: Int { days <= 7 ? 1 : days <= 14 ? 2 : 5 }
    private var dayFormat: Date.FormatStyle { days <= 7 ? .dateTime.weekday(.abbreviated).day() : .dateTime.month(.abbreviated).day() }
    private var first: Date? { accts.compactMap { $0.series?.first?.date }.min() }

    var body: some View {
        let l = lines()
        VStack(alignment: .leading, spacing: 8) {
            if mode == .lanes { lanes(l) } else { together(l, total: mode == .total).frame(height: height) }
            legend
        }
    }

    // MARK: one chart

    private func together(_ l: Lines, total: Bool) -> some View {
        let top = total ? max(1, (l.total.values.compactMap { $0.last?.weeks }.max() ?? 1) * 1.08) : 100
        // In pieces: one big builder is too slow for older Swift compilers to type-check.
        return Chart {
            before(top)
            ForEach(accts) { a in accountLine(a, l, total: total) }
            ForEach(accts.filter { !off($0) && $0.shortWindow != true }) { a in resets(a, l, total: total) }
            if hover == nil {
                ForEach(accts.filter { !off($0) }) { a in latest(a, l, total: total) }
            }
            stretch(top)
            if !total {
                RuleMark(y: .value("full", fullAt)).foregroundStyle(DS.bad.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }
            if let h = hover { crosshair(h, l, total: total) }
        }
        .chartYScale(domain: 0...top)
        .chartXScale(domain: start...end)
        .chartYAxis {
            if total {
                AxisMarks(values: .automatic(desiredCount: 4)) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6)).foregroundStyle(DS.ink.opacity(0.08))
                    AxisValueLabel { Text(Self.weeks(v.as(Double.self) ?? 0)) }
                }
            } else {
                AxisMarks(values: [0, 25, 50, 75, 100]) { v in
                    AxisGridLine(stroke: StrokeStyle(lineWidth: 0.6)).foregroundStyle(DS.ink.opacity(0.08))
                    AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") }
                }
            }
        }
        .chartXAxis { dayAxis }
        .chartOverlay { proxy in pointer(proxy) }
    }

    @ChartContentBuilder private func before(_ top: Double) -> some ChartContent {
        if let f = first, f > start.addingTimeInterval(3600) {
            RectangleMark(xStart: .value("from", start), xEnd: .value("to", f), yStart: .value("lo", 0), yEnd: .value("hi", top))
                .foregroundStyle(DS.row.opacity(0.8))
                .annotation(position: .overlay, alignment: .center) {
                    Text("No quota readings before \(Fmt.day(f))")
                        .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                        .multilineTextAlignment(.center).padding(.horizontal, 6)
                }
        }
    }

    @ChartContentBuilder private func accountLine(_ a: Insights.Account, _ l: Lines, total: Bool) -> some ChartContent {
        let c = tint(a).opacity(off(a) ? 0.15 : 1)
        let line = points(a, l, total: total)
        let dash: [CGFloat] = a.shortWindow == true ? [5, 4] : []
        if line.count == 1, let p = line.first {
            PointMark(x: .value("t", p.date), y: .value("v", p.y)).foregroundStyle(c)
        }
        ForEach(line) { p in
            LineMark(x: .value("t", p.date), y: .value("v", p.y), series: .value("a", p.series))
                .foregroundStyle(c)
                .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round, dash: dash))
                .interpolationMethod(.monotone)
        }
        // A reset, on the week view: a faded drop from where the week ended to where the
        // next began, so no line just stops.
        if !total { drops(a, line, c) }
    }

    @ChartContentBuilder private func drops(_ a: Insights.Account, _ line: [LinePoint], _ c: Color) -> some ChartContent {
        let pairs: [(LinePoint, LinePoint)] = Array(zip(line, line.dropFirst())).filter { $0.0.seg != $0.1.seg }
        ForEach(pairs, id: \.1.id) { pair in
            let key = "\(a.alias)|drop|\(pair.1.seg)"
            ForEach([pair.0, pair.1], id: \.id) { p in
                LineMark(x: .value("t", p.date), y: .value("v", p.y), series: .value("a", key))
                    .foregroundStyle(c.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [2, 3]))
            }
        }
    }

    @ChartContentBuilder private func resets(_ a: Insights.Account, _ l: Lines, total: Bool) -> some ChartContent {
        let line = points(a, l, total: total)
        let at: [Date: Double] = Dictionary(line.map { ($0.date, $0.y) }, uniquingKeysWith: { _, b in b })
        let marks: [Insights.Drop] = Insights.drops(a.series ?? [])
        let c = tint(a)
        ForEach(Array(marks.enumerated()), id: \.offset) { _, d in
            PointMark(x: .value("t", d.at), y: .value("v", total ? (at[d.at] ?? 0) : d.to))
                .symbol(symbol: { ResetDot(color: c, kind: d.kind) })
        }
    }

    @ChartContentBuilder private func latest(_ a: Insights.Account, _ l: Lines, total: Bool) -> some ChartContent {
        if let p = points(a, l, total: total).last, (l.week[a.alias]?.count ?? 0) > 1 {
            PointMark(x: .value("t", p.date), y: .value("v", p.y)).symbol { HoverDot(color: tint(a)) }
        }
    }

    @ChartContentBuilder private func stretch(_ top: Double) -> some ChartContent {
        if let r = drag ?? range {
            RectangleMark(xStart: .value("from", max(r.0, start)), xEnd: .value("to", min(r.1, end)), yStart: .value("lo", 0), yEnd: .value("hi", top))
                .foregroundStyle(DS.ink.opacity(drag == nil ? 0.06 : 0.09))
        }
    }

    @ChartContentBuilder private func crosshair(_ h: Date, _ l: Lines, total: Bool) -> some ChartContent {
        RuleMark(x: .value("at", h)).foregroundStyle(DS.ink.opacity(0.22)).lineStyle(StrokeStyle(lineWidth: 1))
            .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) { tip(at: h, l) }
        ForEach(accts.filter { !off($0) }) { a in
            if let v = value(a, at: h, l, total: total) {
                PointMark(x: .value("t", h), y: .value("v", v)).symbol { HoverDot(color: tint(a)) }
            }
        }
    }

    static func weeks(_ w: Double) -> String {
        w == 0 ? "0" : w < 10 ? String(format: "%.1f wk", w) : String(format: "%.0f wk", w)
    }

    private var dayAxis: some AxisContent {
        AxisMarks(values: .stride(by: .day, count: step)) { _ in
            AxisTick(length: 4, stroke: StrokeStyle(lineWidth: 0.8)).foregroundStyle(DS.ink.opacity(0.2))
            AxisValueLabel(format: dayFormat)
        }
    }

    private func pointer(_ proxy: ChartProxy) -> some View {
        PointerLayer(proxy: proxy, hover: $hover, drag: $drag,
                     onDrag: { a, b in
                         // Whole hours: the readings are hourly.
                         let lo = (a.timeIntervalSince1970 / 3600).rounded(.down) * 3600
                         let hi = (b.timeIntervalSince1970 / 3600).rounded(.up) * 3600
                         if hi - lo >= 3600 { onRange((Date(timeIntervalSince1970: lo), Date(timeIntervalSince1970: hi))) }
                     },
                     onDoubleTap: { onRange(nil) })
    }

    // MARK: lanes

    /// A row per account: its own filled week line from 0 to 100%, the % now (or at the
    /// pointer) on the right. One crosshair runs through every row.
    private func lanes(_ l: Lines) -> some View {
        let laneH: CGFloat = accts.count > 6 ? 30 : 38
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(hover.map { HistoryText.moment($0, now: Date()) } ?? "Now")
                    .font(DS.font(10.5, .bold)).foregroundStyle(hover == nil ? DS.faint : DS.ink)
                Spacer()
            }
            .padding(.leading, 132)
            ForEach(Array(accts.enumerated()), id: \.element.id) { i, a in
                lane(a, l, height: laneH, last: i == accts.count - 1)
            }
        }
    }

    private func lane(_ a: Insights.Account, _ l: Lines, height: CGFloat, last: Bool) -> some View {
        let c = tint(a)
        let faded = off(a)
        let line = points(a, l, total: false)
        let now = (hover.flatMap { value(a, at: $0, l, total: false) }) ?? (hover == nil ? line.last?.y : nil)
        return HStack(spacing: 8) {
            Button { onPick(a.chartAccount ?? a.alias, NSEvent.modifierFlags.contains(.command)) } label: {
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1.5).fill(c).frame(width: 3, height: 14)
                    Text(a.chartName ?? a.alias).font(DS.font(11, .bold)).foregroundStyle(faded ? DS.faint : DS.ink)
                        .lineLimit(1).truncationMode(.middle)
                }
                .frame(width: 124, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(label(a))
            .padding(.bottom, last ? 18 : 0)
            Chart {
                if let f = a.series?.first?.date, f > start.addingTimeInterval(3600) {
                    RectangleMark(xStart: .value("from", start), xEnd: .value("to", f), yStart: .value("lo", 0), yEnd: .value("hi", 100))
                        .foregroundStyle(DS.row.opacity(0.7))
                }
                RuleMark(y: .value("full", 100)).foregroundStyle(DS.ink.opacity(0.06)).lineStyle(StrokeStyle(lineWidth: 0.6))
                ForEach(line) { p in
                    AreaMark(x: .value("t", p.date), y: .value("v", p.y), series: .value("a", p.series), stacking: .unstacked)
                        .interpolationMethod(.monotone)
                        .foregroundStyle(LinearGradient(colors: [c.opacity(faded ? 0.05 : 0.28), c.opacity(faded ? 0.01 : 0.04)], startPoint: .top, endPoint: .bottom))
                    LineMark(x: .value("t", p.date), y: .value("v", p.y), series: .value("a", p.series))
                        .interpolationMethod(.monotone)
                        .foregroundStyle(c.opacity(faded ? 0.25 : 1))
                        .lineStyle(StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round, dash: a.shortWindow == true ? [4, 3] : []))
                }
                // In a lane a reset is a clean drop: a thin line from the old % to the new.
                ForEach(Array(zip(line, line.dropFirst())).filter { $0.0.seg != $0.1.seg }, id: \.1.id) { a0, b0 in
                    RuleMark(x: .value("t", b0.date), yStart: .value("lo", b0.y), yEnd: .value("hi", a0.y))
                        .foregroundStyle(c.opacity(faded ? 0.15 : 0.5))
                        .lineStyle(StrokeStyle(lineWidth: 1))
                }
                if let r = drag ?? range {
                    RectangleMark(xStart: .value("from", max(r.0, start)), xEnd: .value("to", min(r.1, end)), yStart: .value("lo", 0), yEnd: .value("hi", 100))
                        .foregroundStyle(DS.ink.opacity(drag == nil ? 0.06 : 0.09))
                }
                if let h = hover {
                    RuleMark(x: .value("at", h)).foregroundStyle(DS.ink.opacity(0.25)).lineStyle(StrokeStyle(lineWidth: 1))
                    if let v = value(a, at: h, l, total: false) {
                        PointMark(x: .value("t", h), y: .value("v", v)).symbol { HoverDot(color: c) }
                    }
                }
            }
            .chartYScale(domain: 0...100)
            .chartXScale(domain: start...end)
            .chartYAxis(.hidden)
            .chartXAxis { if last { dayAxis } }
            .chartOverlay { proxy in pointer(proxy) }
            .frame(height: height + (last ? 18 : 0))
            Text(now.map { "\(Int($0.rounded()))%" } ?? "–")
                .font(DS.font(12, .heavy)).monospacedDigit()
                .foregroundStyle(faded ? DS.faint : (now ?? 0) >= fullAt ? DS.bad : DS.ink)
                .frame(width: 40, alignment: .trailing)
                .padding(.bottom, last ? 18 : 0)
        }
    }

    // MARK: legend and readout

    private var legend: some View {
        HStack(alignment: .top, spacing: 16) {
            if mode != .lanes {
                FlowLayout(spacing: 10) {
                    ForEach(accts) { a in
                        LegendKey(color: tint(a), dashed: a.shortWindow == true, bar: false,
                                  name: label(a), off: off(a), pick: { add in onPick(a.chartAccount ?? a.alias, add) })
                    }
                }
            } else {
                Text("Click a name to look at just that account · the number is the week % now, or under the pointer")
                    .foregroundStyle(DS.faint)
            }
            Spacer(minLength: 8)
            if mode != .lanes {
                HStack(spacing: 5) { Circle().fill(DS.muted).frame(width: 8, height: 8); Text("weekly reset") }
                HStack(spacing: 5) { Circle().strokeBorder(DS.muted, lineWidth: 1.6).frame(width: 8, height: 8); Text("reset coupon") }
                    .help("The week went back to about 0% before its reset date: a reset coupon was used. On Codex a reset given to everyone looks the same.")
                HStack(spacing: 5) { ResetDot(color: DS.muted, kind: .fable).scaleEffect(0.9); Text("Fable reset") }
                    .help("The week dropped before its reset date but not to 0%: the Fable usage was reset and taken off the week.")
            }
        }
        .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
    }

    /// Each account at the moment under the pointer, fullest first (with the running
    /// total in that view).
    private func tip(at t: Date, _ l: Lines) -> some View {
        let ts = t.timeIntervalSince1970
        let rows: [ChartTip.Line] = accts.compactMap { a -> (Double, ChartTip.Line)? in
            guard let p = (a.series ?? []).last(where: { $0.t <= ts && $0.w != nil }), let w = p.w else { return nil }
            let tot = mode == .total ? value(a, at: t, l, total: true) : nil
            let key = tot ?? w
            return (key, ChartTip.Line(id: a.alias, color: tint(a), dashed: a.shortWindow == true, name: a.chartName ?? a.alias,
                                       value: tot.map { "\(Self.weeks($0)) · \(Int(w.rounded()))% now" } ?? "\(Int(w.rounded()))%", faded: off(a)))
        }.sorted { $0.0 > $1.0 }.map(\.1)
        return ChartTip(title: HistoryText.moment(t, now: Date()), lines: rows, width: mode == .total ? 230 : 188)
    }
}

/// A line's dot at the pointer or at its latest reading: the line's colour in a ring
/// of the card's, so it reads on top of other lines.
struct HoverDot: View {
    let color: Color
    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
            .padding(2).background(Circle().fill(DS.card))
    }
}

/// Filled circle = weekly reset, open circle = reset coupon, open diamond = Fable reset.
struct ResetDot: View {
    let color: Color
    let kind: Insights.Drop.Kind
    var body: some View {
        if kind == .fable {
            RoundedRectangle(cornerRadius: 1.5).strokeBorder(color, lineWidth: 2)
                .background(RoundedRectangle(cornerRadius: 1.5).fill(DS.card))
                .frame(width: 8, height: 8).rotationEffect(.degrees(45))
        } else {
            Circle().strokeBorder(color, lineWidth: 2)
                .background(Circle().fill(kind == .coupon ? DS.card : color))
                .frame(width: 9, height: 9)
        }
    }
}

// MARK: - stacked day bars

/// One bar per day, stacked by series: session-hours by account or Mac, or each
/// day's value split by model (as shares of the day).
struct DayStack: View {
    struct Column: Identifiable {
        var id: Date { date }
        let date: Date
        let values: [String: Double]
    }
    let columns: [Column]
    /// Series in drawing order (bottom first) and legend order.
    let keys: [String]
    let domain: ClosedRange<Date>
    var share = false
    let color: (String) -> Color
    let name: (String) -> String
    let value: (Double) -> String
    let height: CGFloat
    /// Picked series: the rest fade (a filter on the page, or this chart's own).
    let picked: Set<String>
    let range: (Date, Date)?
    let onRange: ((Date, Date)?) -> Void
    var onPick: ((String, Bool) -> Void)? = nil
    var calendar = Calendar.current
    /// One bar per day, or per hour (Burn's last 24 hours).
    var unit: Calendar.Component = .day
    /// Label the value axis with `value` ($, tokens) instead of bare numbers.
    var formatAxis = false
    /// One smooth line per series, each from zero (not stacked), with a light fill under
    /// it: for amounts over time. Empty days or hours count as zero.
    var lines = false

    @State private var hover: Date? = nil
    @State private var drag: (Date, Date)? = nil
    /// Legend picks when the chart has no page filter for its series (models).
    @State private var solo: Set<String> = []

    private var chosen: Set<String> { onPick == nil ? solo : picked }
    private func off(_ k: String) -> Bool { !chosen.isEmpty && !chosen.contains(k) }
    private func dayOf(_ d: Date) -> Date { calendar.dateInterval(of: unit, for: d)?.start ?? d }
    private func next(_ d: Date) -> Date { calendar.date(byAdding: unit, value: 1, to: d) ?? d.addingTimeInterval(unit == .hour ? 3600 : 86_400) }

    private struct Point: Identifiable {
        let id: String
        let key: String
        let start: Date
        let x: Date
        let v: Double
    }
    private func mid(_ d: Date) -> Date { Date(timeIntervalSince1970: (d.timeIntervalSince1970 + next(d).timeIntervalSince1970) / 2) }
    /// Every bucket of the window for every series, largest series first so the small
    /// ones are drawn on top of it.
    private var points: [Point] {
        let by = Dictionary(columns.map { ($0.date, $0.values) }, uniquingKeysWith: { a, _ in a })
        let total = Dictionary(uniqueKeysWithValues: keys.map { k in (k, columns.reduce(0) { $0 + ($1.values[k] ?? 0) }) })
        let starts = TimeBuckets.starts(in: domain, unit: unit, calendar: calendar)
        return keys.sorted { (total[$0] ?? 0) > (total[$1] ?? 0) }.flatMap { k in
            starts.map { s in Point(id: "\(k)|\(s.timeIntervalSince1970)", key: k, start: s, x: mid(s), v: by[s]?[k] ?? 0) }
        }
    }

    var body: some View {
        let hoverDay = hover.map(dayOf)
        let pts = lines ? points : []
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                if let d = hoverDay {
                    if lines {
                        RuleMark(x: .value("at", mid(d)))
                            .foregroundStyle(DS.ink.opacity(0.22))
                            .lineStyle(StrokeStyle(lineWidth: 1))
                            .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) { tip(d) }
                    } else {
                        RectangleMark(xStart: .value("from", d), xEnd: .value("to", next(d)))
                            .foregroundStyle(DS.ink.opacity(0.04))
                            .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) { tip(d) }
                    }
                }
                if lines {
                    ForEach(pts) { p in
                        AreaMark(x: .value("Time", p.x), y: .value("Amount", p.v), series: .value("Series", p.key), stacking: .unstacked)
                            .interpolationMethod(.monotone)
                            .foregroundStyle(color(p.key).opacity(off(p.key) ? 0.03 : 0.12))
                    }
                    ForEach(pts) { p in
                        LineMark(x: .value("Time", p.x), y: .value("Amount", p.v), series: .value("Series", p.key))
                            .interpolationMethod(.monotone)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .foregroundStyle(color(p.key).opacity(off(p.key) ? 0.18 : 1))
                    }
                    if let d = hoverDay {
                        ForEach(pts.filter { $0.start == d && !off($0.key) }) { p in
                            PointMark(x: .value("Time", p.x), y: .value("Amount", p.v))
                                .symbolSize(30)
                                .foregroundStyle(color(p.key))
                        }
                    }
                } else {
                ForEach(columns) { col in
                    let total = share ? max(0.0001, keys.reduce(0) { $0 + (off($1) ? 0 : col.values[$1] ?? 0) }) : 1
                    ForEach(keys, id: \.self) { key in
                        if let n = col.values[key], n > 0, !(share && off(key)) {
                            BarMark(x: .value("Day", col.date, unit: unit), y: .value("Amount", share ? n / total * 100 : n))
                                .foregroundStyle(color(key).opacity(off(key) ? 0.18 : (hoverDay == nil || hoverDay == col.date ? 1 : 0.55)))
                        }
                    }
                }
                }
                if let r = drag.map({ (dayOf($0.0), next(dayOf($0.1))) }) ?? range {
                    RectangleMark(xStart: .value("from", r.0), xEnd: .value("to", r.1))
                        .foregroundStyle(DS.ink.opacity(drag == nil ? 0.06 : 0.09))
                }
            }
            .chartXScale(domain: domain)
            .modifier(HourAxis(on: unit == .hour))
            .chartYAxis {
                if share {
                    AxisMarks(values: [0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } }
                } else if formatAxis {
                    AxisMarks(values: .automatic(desiredCount: 4)) { v in AxisGridLine(); AxisValueLabel { Text(value(v.as(Double.self) ?? 0)) } }
                } else {
                    AxisMarks { _ in AxisGridLine(); AxisValueLabel() }
                }
            }
            .chartOverlay { proxy in
                PointerLayer(proxy: proxy, hover: $hover, drag: $drag,
                             onDrag: { a, b in onRange((dayOf(a), next(dayOf(b)))) },
                             onTap: {
                                 // A click on a day looks at that day; again shows the whole range.
                                 guard let h = hover else { return }
                                 let d = dayOf(h)
                                 animate(Motion.soft) { onRange(range.map { $0.0 == d && $0.1 == next(d) } == true ? nil : (d, next(d))) }
                             },
                             onDoubleTap: { onRange(nil) })
            }
            .frame(height: height)
            FlowLayout(spacing: 10) {
                ForEach(keys, id: \.self) { k in
                    LegendKey(color: color(k), name: name(k), off: off(k),
                              help: onPick == nil ? "Show only \(name(k)) (⌘-click to add or remove)" : "",
                              pick: { add in
                                  if let onPick { onPick(k, add) } else { solo = HistoryFilter.toggled(solo, k, add: add) }
                              })
                }
            }
        }
    }

    private func tip(_ d: Date) -> some View {
        let col = columns.first { $0.date == d }
        let vals = keys.compactMap { k -> (String, Double)? in (col?.values[k]).flatMap { $0 > 0 ? (k, $0) : nil } }
            .sorted { $0.1 > $1.1 }
        let total = vals.reduce(0) { $0 + $1.1 }
        let rows = vals.map { k, v in
            ChartTip.Line(id: k, color: color(k), bar: !lines, name: name(k),
                          value: share ? "\(HistoryText.pct(v / max(total, 0.0001))) · \(value(v))" : value(v), faded: off(k))
        }
        let day = "\(HeatGrid.days[(calendar.component(.weekday, from: d) + 5) % 7]) \(Fmt.day(d))"
        return ChartTip(title: unit == .hour ? "\(day) · \(HistoryText.clock(d))–\(HistoryText.clock(next(d)))" : day,
                        sub: vals.isEmpty ? "nothing" : value(total),
                        lines: rows, width: share ? 210 : 188)
    }
}

/// Hour bars read their times as the rest of the app does ("15:00"), every 6 hours.
private struct HourAxis: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on {
            content.chartXAxis {
                AxisMarks(values: .stride(by: .hour, count: 6)) { v in
                    AxisGridLine(); AxisTick()
                    AxisValueLabel { Text(v.as(Date.self).map(HistoryText.clock) ?? "") }
                }
            }
        } else { content }
    }
}

// MARK: - heat map

/// Session-hours by weekday and hour. Hover reads a cell; click narrows the tab to
/// that hour (click it again for all hours).
struct HeatGrid: View {
    let grid: [[Double]]
    let weekday: Int?
    let hours: Range<Int>?
    let onPick: (Int, Int) -> Void
    @State private var hover: (Int, Int)? = nil
    static let days = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    private func picked(_ d: Int, _ h: Int) -> Bool {
        guard weekday != nil || hours != nil else { return false }
        return (weekday == nil || weekday == d) && (hours?.contains(h) ?? true)
    }

    var body: some View {
        let peak = max(0.01, grid.flatMap { $0 }.max() ?? 0.01)
        let total = grid.flatMap { $0 }.reduce(0, +)
        VStack(alignment: .leading, spacing: 6) {
            ForEach(0..<7, id: \.self) { d in
                HStack(spacing: 2) {
                    Text(Self.days[d]).font(DS.font(10, .bold)).foregroundStyle(weekday == d ? DS.ink : DS.muted).frame(width: 30, alignment: .leading)
                    ForEach(0..<24, id: \.self) { h in
                        let on = hover.map { $0 == (d, h) } ?? false
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(Self.color(grid[d][h] / peak))
                            .overlay(
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .strokeBorder(DS.ink.opacity(picked(d, h) ? 0.75 : on ? 0.4 : 0), lineWidth: 1.5)
                            )
                            .frame(height: 22)
                            .contentShape(Rectangle())
                            .onHover { inside in
                                if inside { hover = (d, h) } else if hover.map({ $0 == (d, h) }) == true { hover = nil }
                            }
                            .onTapGesture { animate(Motion.soft) { onPick(d, h) } }
                            .pointingHand()
                    }
                }
            }
            HStack(spacing: 2) {
                Text("").frame(width: 30)
                ForEach(0..<24, id: \.self) { h in
                    Text(h % 6 == 0 ? "\(h)" : "").font(DS.font(9, .semibold)).foregroundStyle(DS.faint).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            // The readout: the cell under the pointer, else how to use the grid.
            Group {
                if let (d, h) = hover {
                    let v = grid[d][h]
                    Text("\(Self.days[d]) \(String(format: "%02d:00–%02d:00", h, (h + 1) % 24)) · \(Fmt.count(Int(v), "session-hour"))"
                         + (total > 0 && v > 0 ? " · \(HistoryText.pct(v / total)) of the week's work" : ""))
                        .foregroundStyle(DS.ink)
                } else {
                    Text("Click an hour to look at just that hour.").foregroundStyle(DS.faint)
                }
            }
            .font(DS.font(10.5, .semibold)).monospacedDigit().lineLimit(1)
        }
    }

    static func color(_ f: Double) -> Color {
        if f <= 0 { return DS.row }
        if f < 0.15 { return DS.heat[0] }
        if f < 0.4 { return DS.heat[1] }
        if f < 0.7 { return DS.heat[2] }
        return DS.heat[3]
    }
}

/// Small text helpers shared by the History cards.
enum HistoryText {
    static func clock(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
    /// "today 14:00", "Thu 14:00", "26 Nov 14:00": a moment with its time of day.
    static func moment(_ d: Date, now: Date) -> String {
        let w = Fmt.when(d, now: now)
        return w.contains(":") ? w : "\(w) \(clock(d))"
    }
    static func pct(_ f: Double) -> String { f > 0 && f < 0.01 ? "<1%" : "\(Int((f * 100).rounded()))%" }
    /// "13 Nov 14:00 – 15 Nov 09:00", or whole days as "13 – 15 Nov" style ("13 Nov – 15 Nov").
    static func range(_ a: Date, _ b: Date, calendar: Calendar = .current) -> String {
        let whole = calendar.startOfDay(for: a) == a && calendar.startOfDay(for: b) == b
        if whole {
            let last = b.addingTimeInterval(-1)
            return calendar.isDate(a, inSameDayAs: last) ? Fmt.day(a) : "\(Fmt.day(a)) – \(Fmt.day(last))"
        }
        if calendar.isDate(a, inSameDayAs: b) { return "\(Fmt.day(a)) \(clock(a))–\(clock(b))" }
        return "\(Fmt.day(a)) \(clock(a)) – \(Fmt.day(b)) \(clock(b))"
    }
}
