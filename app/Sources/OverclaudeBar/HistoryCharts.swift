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

/// Week % per account over the range: step lines, reset markers, a crosshair readout.
struct QuotaChart: View {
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
    let onRange: ((Date, Date)?) -> Void
    let onPick: (String, Bool) -> Void

    @State private var hover: Date? = nil
    @State private var drag: (Date, Date)? = nil

    private func off(_ a: Insights.Account) -> Bool { !picked.isEmpty && !picked.contains(a.chartAccount ?? a.alias) }

    var body: some View {
        let first = accts.compactMap { $0.series?.first?.date }.min()
        let step = days <= 7 ? 1 : days <= 14 ? 2 : 5
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                if let f = first, f > start.addingTimeInterval(3600) {
                    RectangleMark(xStart: .value("from", start), xEnd: .value("to", f), yStart: .value("lo", 0), yEnd: .value("hi", 100))
                        .foregroundStyle(DS.row.opacity(0.8))
                        .annotation(position: .overlay, alignment: .center) {
                            Text("No quota readings before \(Fmt.day(f))")
                                .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                                .multilineTextAlignment(.center).padding(.horizontal, 6)
                        }
                }
                if let r = drag ?? range {
                    RectangleMark(xStart: .value("from", max(r.0, start)), xEnd: .value("to", min(r.1, end)), yStart: .value("lo", 0), yEnd: .value("hi", 100))
                        .foregroundStyle(DS.ink.opacity(drag == nil ? 0.06 : 0.09))
                }
                ForEach(accts) { a in
                    let c = color(a.chartAccount ?? a.alias).opacity(off(a) ? 0.15 : 1)
                    if a.series?.count == 1, let p = a.series?.first, let w = p.w {
                        PointMark(x: .value("t", p.date), y: .value("week", w)).foregroundStyle(c)
                    }
                    ForEach(Array((a.series ?? []).enumerated()), id: \.offset) { _, p in
                        if let w = p.w {
                            LineMark(x: .value("t", p.date), y: .value("week", w), series: .value("a", a.alias))
                                .foregroundStyle(c)
                                .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round, dash: a.shortWindow == true ? [5, 4] : []))
                                .interpolationMethod(.stepEnd)
                        }
                    }
                }
                ForEach(accts) { a in
                    if !off(a) {
                        ForEach(Array((a.shortWindow == true ? [] : Insights.drops(a.series ?? [])).enumerated()), id: \.offset) { _, d in
                            PointMark(x: .value("t", d.at), y: .value("week", d.to))
                                .symbol(symbol: { ResetDot(color: color(a.chartAccount ?? a.alias), kind: d.kind) })
                        }
                    }
                }
                RuleMark(y: .value("full", fullAt)).foregroundStyle(DS.bad.opacity(0.35)).lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 4]))
                if let h = hover {
                    RuleMark(x: .value("at", h)).foregroundStyle(DS.ink.opacity(0.25)).lineStyle(StrokeStyle(lineWidth: 1))
                        .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) { tip(at: h) }
                }
            }
            .chartYScale(domain: 0...100)
            .chartXScale(domain: start...end)
            .chartYAxis { AxisMarks(values: [0, 25, 50, 75, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } } }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: step)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: days <= 7 ? .dateTime.weekday(.abbreviated).day() : .dateTime.month(.abbreviated).day())
                }
            }
            .chartOverlay { proxy in
                PointerLayer(proxy: proxy, hover: $hover, drag: $drag,
                             onDrag: { a, b in
                                 // Whole hours: the readings are hourly.
                                 let lo = (a.timeIntervalSince1970 / 3600).rounded(.down) * 3600
                                 let hi = (b.timeIntervalSince1970 / 3600).rounded(.up) * 3600
                                 if hi - lo >= 3600 { onRange((Date(timeIntervalSince1970: lo), Date(timeIntervalSince1970: hi))) }
                             },
                             onDoubleTap: { onRange(nil) })
            }
            .frame(height: height)
            HStack(alignment: .top, spacing: 16) {
                FlowLayout(spacing: 10) {
                    ForEach(accts) { a in
                        LegendKey(color: color(a.chartAccount ?? a.alias), dashed: a.shortWindow == true, bar: false,
                                  name: label(a), off: off(a), pick: { add in onPick(a.chartAccount ?? a.alias, add) })
                    }
                }
                Spacer(minLength: 8)
                HStack(spacing: 5) { Circle().fill(DS.muted).frame(width: 8, height: 8); Text("weekly reset") }
                HStack(spacing: 5) { Circle().strokeBorder(DS.muted, lineWidth: 1.6).frame(width: 8, height: 8); Text("reset coupon") }
                    .help("The week went back to 0% before its reset date: a weekly reset coupon was used.")
                HStack(spacing: 5) { ResetDot(color: DS.muted, kind: .fable).scaleEffect(0.9); Text("Fable reset") }
                    .help("The week dropped before its reset date but not to 0%: the Fable usage was reset and taken off the week.")
            }
            .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
        }
    }

    /// Each account's week % at the moment under the pointer, fullest first.
    private func tip(at t: Date) -> some View {
        let ts = t.timeIntervalSince1970
        let lines: [ChartTip.Line] = accts.compactMap { a -> (Double, ChartTip.Line)? in
            guard let p = (a.series ?? []).last(where: { $0.t <= ts && $0.w != nil }), let w = p.w else { return nil }
            return (w, ChartTip.Line(id: a.alias, color: color(a.chartAccount ?? a.alias), dashed: a.shortWindow == true,
                                     name: a.chartName ?? a.alias, value: "\(Int(w.rounded()))%", faded: off(a)))
        }.sorted { $0.0 > $1.0 }.map(\.1)
        return ChartTip(title: HistoryText.moment(t, now: Date()), lines: lines)
    }
}

/// Filled circle = weekly reset, open circle = reset coupon, open diamond = Fable reset.
struct ResetDot: View {
    let color: Color
    let kind: Insights.Drop.Kind
    var body: some View {
        if kind == .fable {
            RoundedRectangle(cornerRadius: 1.5).strokeBorder(color, lineWidth: 2)
                .background(RoundedRectangle(cornerRadius: 1.5).fill(Color.white))
                .frame(width: 8, height: 8).rotationEffect(.degrees(45))
        } else {
            Circle().strokeBorder(color, lineWidth: 2)
                .background(Circle().fill(kind == .coupon ? Color.white : color))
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

    @State private var hover: Date? = nil
    @State private var drag: (Date, Date)? = nil
    /// Legend picks when the chart has no page filter for its series (models).
    @State private var solo: Set<String> = []

    private var chosen: Set<String> { onPick == nil ? solo : picked }
    private func off(_ k: String) -> Bool { !chosen.isEmpty && !chosen.contains(k) }
    private func dayOf(_ d: Date) -> Date { calendar.startOfDay(for: d) }
    private func next(_ d: Date) -> Date { calendar.date(byAdding: .day, value: 1, to: d) ?? d.addingTimeInterval(86_400) }

    var body: some View {
        let hoverDay = hover.map(dayOf)
        VStack(alignment: .leading, spacing: 8) {
            Chart {
                if let r = drag.map({ (dayOf($0.0), next(dayOf($0.1))) }) ?? range {
                    RectangleMark(xStart: .value("from", r.0), xEnd: .value("to", r.1))
                        .foregroundStyle(DS.ink.opacity(drag == nil ? 0.06 : 0.09))
                }
                if let d = hoverDay {
                    RectangleMark(xStart: .value("from", d), xEnd: .value("to", next(d)))
                        .foregroundStyle(DS.ink.opacity(0.04))
                        .annotation(position: .top, spacing: 0, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) { tip(d) }
                }
                ForEach(columns) { col in
                    let total = share ? max(0.0001, keys.reduce(0) { $0 + (off($1) ? 0 : col.values[$1] ?? 0) }) : 1
                    ForEach(keys, id: \.self) { key in
                        if let n = col.values[key], n > 0, !(share && off(key)) {
                            BarMark(x: .value("Day", col.date, unit: .day), y: .value("Amount", share ? n / total * 100 : n))
                                .foregroundStyle(color(key).opacity(off(key) ? 0.18 : (hoverDay == nil || hoverDay == col.date ? 1 : 0.55)))
                        }
                    }
                }
            }
            .chartXScale(domain: domain)
            .chartYAxis {
                if share {
                    AxisMarks(values: [0, 50, 100]) { v in AxisGridLine(); AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") } }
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
        let lines = vals.map { k, v in
            ChartTip.Line(id: k, color: color(k), bar: true, name: name(k),
                          value: share ? "\(HistoryText.pct(v / max(total, 0.0001))) · \(value(v))" : value(v), faded: off(k))
        }
        return ChartTip(title: "\(HeatGrid.days[(calendar.component(.weekday, from: d) + 5) % 7]) \(Fmt.day(d))",
                        sub: vals.isEmpty ? "nothing" : value(total),
                        lines: lines, width: share ? 210 : 188)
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
        if f < 0.15 { return Color(hex: 0xD3EEFC) }
        if f < 0.4 { return Color(hex: 0x9FD8F8) }
        if f < 0.7 { return Color(hex: 0x5CBCF0) }
        return Color(hex: 0x2F86B8)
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
