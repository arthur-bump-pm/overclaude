import Charts
import OverclaudeCore
import SwiftUI

/// History's "Weeks" card: each Claude account's week from reset to reset — the hours
/// of use it took to become full, how long it then sat full, and the trend of both.
struct WeeksCard: View {
    enum View_: String, CaseIterable { case lanes = "Timeline", hours = "Hours to full", days = "Days full" }

    let weeks: [WeekUse]
    /// Clock hours with work, per account key (hour starts).
    let hours: [String: Set<Double>]
    let now: Date
    let fullAt: Double
    let readDays: Int
    let color: (String) -> Color
    let name: (String) -> String
    let picked: Set<String>
    let onPick: (String, Bool) -> Void
    @Binding var view: View_

    private func off(_ k: String) -> Bool { !picked.isEmpty && !picked.contains(k) }

    private var accounts: [String] {
        var seen: [String] = []
        for w in weeks.sorted(by: { $0.account < $1.account }) where !seen.contains(w.account) { seen.append(w.account) }
        return seen
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch view {
            case .lanes: WeekLanes(weeks: weeks, accounts: accounts, hours: hours, now: now, color: color, name: name, off: off).zIndex(1)
            case .hours, .days: WeekTrend(weeks: weeks, accounts: accounts, days: view == .days, now: now, color: color, name: name, off: off).zIndex(1)
            }
            legend
            table
            if readDays < 30 {
                Text("Reading \(readDays) days shows about \(max(1, readDays / 7)) week\(readDays >= 14 ? "s" : "") per account; pick Last 30 days above for the trend.")
                    .font(DS.font(10.5, .semibold)).foregroundStyle(DS.faint)
            }
        }
    }

    private var legend: some View {
        FlowLayout(spacing: 12) {
            ForEach(accounts, id: \.self) { k in
                LegendKey(color: color(k), name: name(k), off: off(k), pick: { onPick(k, $0) })
            }
            if view == .lanes {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).fill(DS.muted.opacity(0.3)).frame(width: 14, height: 8)
                        .overlay(Hatch(color: DS.muted).clipShape(RoundedRectangle(cornerRadius: 2)))
                    Text("full until it reset").font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                }
                if weeks.contains(where: \.afterCoupon) {
                    HStack(spacing: 5) {
                        Circle().strokeBorder(DS.muted, lineWidth: 1.6).frame(width: 8, height: 8)
                        Text("reset coupon").font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                    }
                    .help("A reset coupon emptied the week before its date: a new round starts there, up to the week's own reset.")
                }
            } else if view == .hours {
                HStack(spacing: 5) {
                    Circle().strokeBorder(DS.muted, lineWidth: 1.5).frame(width: 8, height: 8)
                    Text("never full (hours used, peak %)").font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                }
            }
        }
    }

    private var table: some View {
        let ordered = accounts.flatMap { k in weeks.filter { $0.account == k }.sorted { $0.end > $1.end } }
        let rows: [RankRow] = ordered.map { w in
            let full = w.daysFull(now: now)
            var detail = "week to \(Self.weekEnd(w.resetsAt))"
            if w.endedByCoupon { detail += " · before coupon" } else if w.afterCoupon { detail += " · after coupon" }
            if w.fableBack > 0 { detail += " · Fable reset" }
            if w.inProgress { detail += " · so far" }
            if w.partial { detail += " · logs cover part of it" } else if w.doubtful { detail += " · most use not in these logs" }
            let toFull: String = w.hoursToFull.map { "\($0) h" } ?? (w.inProgress ? "\(Int(w.peak))% so far" : "never (\(Int(w.peak))%)")
            return RankRow(id: w.id, title: name(w.account), detail: detail, tint: color(w.account),
                           values: [toFull,
                                    w.fullAt.map { HistoryText.moment($0, now: now) } ?? "–",
                                    full.map { String(format: "%.1f d", $0) } ?? "–",
                                    "\(w.hours) h · \(w.days) d",
                                    "\(w.sessionHours)",
                                    Fmt.money(w.usd)],
                           valueColors: [w.unsure ? DS.faint : nil, nil, (full ?? 0) >= 3 ? DS.warn : nil, nil, nil, nil],
                           sortKeys: [Double(w.hoursToFull ?? -1), w.fullAt?.timeIntervalSince1970 ?? -1, full ?? -1,
                                      Double(w.hours), Double(w.sessionHours), w.usd],
                           help: w.partial ? "The logs read start after this week began, or the readings start with the week already used: its hours undercount."
                               : w.doubtful ? "Far less work is recorded than its week % stands for: most of its use is not in these logs."
                               : w.fableBack > 0 ? "A Fable reset gave \(Int(w.fableBack.rounded()))% of the week back before it was full, so it took more use than a whole week: left out of the trend."
                               : w.endedByCoupon ? "A reset coupon emptied this week on \(Fmt.day(w.end)), before its date: its use up to then."
                               : w.afterCoupon ? "The same week after its reset coupon of \(Fmt.day(w.start)): its use from 0% again, up to the week's own reset."
                               : "")
        }
        return RankTable(first: "Account · week", columns: [("To full", 74), ("Became full", 104), ("Full for", 56),
                                                            ("Hours used", 84), ("Session-h", 64), ("Value", 60)],
                         rows: rows, limit: 12, dot: true, tap: { k, add in
                             if let w = weeks.first(where: { $0.id == k }) { onPick(w.account, add) }
                         }, active: Set(weeks.filter { picked.contains($0.account) }.map(\.id)))
    }

    /// "to Fri 25 Dec", or "to its coupon, Tue 22 Dec" for a round a coupon ended.
    static func until(_ w: WeekUse) -> String { (w.endedByCoupon ? "to its coupon, " : "to ") + weekEnd(w.end) }
    static func fullName(_ w: WeekUse) -> String { w.endedByCoupon ? "full before its coupon" : "full before it reset" }

    static func weekEnd(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "EEE d MMM"
        return f.string(from: d)
    }
}

/// Diagonal lines: the stretch an account sat full.
struct Hatch: View {
    let color: Color
    var body: some View {
        Canvas { ctx, size in
            var p = Path()
            var x = -size.height
            while x < size.width { p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0)); x += 5 }
            ctx.stroke(p, with: .color(color.opacity(0.55)), lineWidth: 1)
        }
    }
}

/// One lane per account, its weeks laid along the calendar: each hour with work a tick
/// in the account's colour, the stretch it sat full hatched, and the hours it took.
struct WeekLanes: View {
    let weeks: [WeekUse]
    let accounts: [String]
    let hours: [String: Set<Double>]
    let now: Date
    let color: (String) -> Color
    let name: (String) -> String
    let off: (String) -> Bool
    @State private var hover: (account: String, x: CGFloat)? = nil

    private let laneH: CGFloat = 38, gap: CGFloat = 8, nameW: CGFloat = 92, axisH: CGFloat = 16

    private var span: (lo: Double, hi: Double) {
        let lo = weeks.map(\.start.timeIntervalSince1970).min() ?? now.timeIntervalSince1970 - 7 * 86_400
        let hi = max(weeks.map(\.end.timeIntervalSince1970).max() ?? now.timeIntervalSince1970, now.timeIntervalSince1970)
        return (lo, max(hi, lo + 86_400))
    }

    var body: some View {
        let height = CGFloat(accounts.count) * (laneH + gap) + axisH
        GeometryReader { geo in
            let plotW = max(10, geo.size.width - nameW)
            ZStack(alignment: .topLeading) {
                names
                Canvas { ctx, size in draw(ctx, plotW: plotW) }
                    .frame(width: plotW, height: height).offset(x: nameW)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let p):
                            let i = Int(p.y / (laneH + gap))
                            hover = i >= 0 && i < accounts.count && p.y.truncatingRemainder(dividingBy: laneH + gap) <= laneH ? (accounts[i], p.x) : nil
                        case .ended: hover = nil
                        }
                    }
                if let h = hover, let i = accounts.firstIndex(of: h.account), let w = week(h.account, x: h.x, plotW: plotW) {
                    // Under the lane in the top half, above it in the bottom half (the card's next rows stay clear).
                    let below = i < (accounts.count + 1) / 2
                    tip(w).fixedSize()
                        .alignmentGuide(.top) { d in below ? 0 : d.height }
                        .offset(x: min(nameW + h.x + 12, geo.size.width - 230), y: CGFloat(i) * (laneH + gap) + (below ? laneH + 4 : -4))
                }
            }
        }
        .frame(height: height)
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: gap) {
            ForEach(accounts, id: \.self) { k in
                HStack(spacing: 6) {
                    Circle().fill(color(k)).frame(width: 8, height: 8)
                    Text(name(k)).font(DS.font(11, .bold)).lineLimit(1)
                }
                .frame(width: nameW - 6, height: laneH, alignment: .leading)
            }
        }
    }

    private func x(_ t: Double, _ w: CGFloat) -> CGFloat { CGFloat((t - span.lo) / (span.hi - span.lo)) * w }

    private func week(_ k: String, x px: CGFloat, plotW: CGFloat) -> WeekUse? {
        let t = span.lo + Double(px / plotW) * (span.hi - span.lo)
        return weeks.first { $0.account == k && $0.start.timeIntervalSince1970 <= t && t < $0.end.timeIntervalSince1970 }
    }

    private func draw(_ ctx: GraphicsContext, plotW: CGFloat) {
        let nowT = now.timeIntervalSince1970
        for (i, k) in accounts.enumerated() {
            let y = CGFloat(i) * (laneH + gap)
            let c = color(k)
            for w in weeks where w.account == k {
                let a = w.start.timeIntervalSince1970, b = w.end.timeIntervalSince1970
                let x0 = x(a, plotW) + 1, x1 = x(b, plotW) - 1
                let track = CGRect(x: x0, y: y, width: max(2, x1 - x0), height: laneH)
                var g = ctx
                g.opacity = (w.unsure ? 0.5 : 1) * (off(k) ? 0.3 : 1)
                g.fill(Path(roundedRect: track, cornerRadius: 5), with: .color(DS.row))
                // The stretches it sat full, hatched (a Fable reset can end one early).
                for s in w.fullSpans {
                    let fx = x(s.lowerBound.timeIntervalSince1970, plotW), ex = x(min(s.upperBound.timeIntervalSince1970, nowT), plotW)
                    let r = CGRect(x: fx, y: y + 16, width: max(0, ex - fx), height: laneH - 16)
                    var h = g
                    h.clip(to: Path(roundedRect: r, cornerRadius: 3))
                    h.fill(Path(r), with: .color(c.opacity(0.16)))
                    var p = Path(), sx = r.minX - r.height
                    while sx < r.maxX { p.move(to: CGPoint(x: sx, y: r.maxY)); p.addLine(to: CGPoint(x: sx + r.height, y: r.minY)); sx += 5 }
                    h.stroke(p, with: .color(c.opacity(0.6)), lineWidth: 1)
                }
                // Each hour with work: a tick.
                let hw = max(1.5, x(a + 3600, plotW) - x(a, plotW))
                for t in hours[k] ?? [] where t >= a && t < b {
                    let after = w.fullSpans.contains { t > $0.lowerBound.timeIntervalSince1970 && t < $0.upperBound.timeIntervalSince1970 }
                    g.fill(Path(CGRect(x: x(t, plotW), y: y + 18, width: hw, height: laneH - 22)), with: .color(c.opacity(after ? 0.35 : 1)))
                }
                // The label, clear of a coupon's ring at either end: the longest that fits.
                let left: CGFloat = w.afterCoupon ? 9 : 5, right: CGFloat = w.endedByCoupon ? 8 : 3
                for l in labels(w) {
                    let text = g.resolve(Text(l).font(DS.font(10, .bold)).foregroundColor(DS.ink))
                    guard text.measure(in: CGSize(width: 1_000, height: 14)).width <= track.width - left - right else { continue }
                    g.draw(text, at: CGPoint(x: x0 + left, y: y + 3), anchor: .topLeading)
                    break
                }
            }
            // A ring where a reset coupon emptied the week, on top of both rounds.
            for w in weeks where w.account == k && w.afterCoupon {
                let r = CGRect(x: x(w.start.timeIntervalSince1970, plotW) - 4.5, y: y + 4, width: 9, height: 9)
                var g = ctx
                g.opacity = off(k) ? 0.3 : 1
                g.fill(Path(ellipseIn: r), with: .color(DS.card))
                g.stroke(Path(ellipseIn: r.insetBy(dx: 1, dy: 1)), with: .color(c), lineWidth: 2)
            }
        }
        // Now, and the day marks.
        let top = CGFloat(accounts.count) * (laneH + gap)
        let nx = x(nowT, plotW)
        ctx.stroke(Path { $0.move(to: CGPoint(x: nx, y: 0)); $0.addLine(to: CGPoint(x: nx, y: top - gap)) },
                   with: .color(DS.ink.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        let cal = Calendar.current
        var d = cal.startOfDay(for: Date(timeIntervalSince1970: span.lo))
        let step = (span.hi - span.lo) / 86_400 > 21 ? 7 : 2
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.dateFormat = "d MMM"
        while d.timeIntervalSince1970 < span.hi {
            if d.timeIntervalSince1970 >= span.lo {
                let t = ctx.resolve(Text(f.string(from: d)).font(DS.font(9.5, .semibold)).foregroundColor(DS.faint))
                ctx.draw(t, at: CGPoint(x: x(d.timeIntervalSince1970, plotW), y: top), anchor: .top)
            }
            d = cal.date(byAdding: .day, value: step, to: d) ?? d.addingTimeInterval(Double(step) * 86_400)
        }
    }

    /// The hours it took to fill, or how far it got; longest first.
    private func labels(_ w: WeekUse) -> [String] {
        let q = w.unsure ? " ?" : ""
        if let n = w.hoursToFull {
            let full = w.daysFull(now: now).map { String(format: " · full %.1f d", $0) } ?? ""
            return ["\(n) h to full\(full)\(q)", "\(n) h to full\(q)", "\(n) h\(q)"]
        }
        let peak = "\(Int(w.peak))%", far = w.inProgress ? " so far" : ""
        return ["\(peak)\(far) · \(w.hours) h\(q)", "\(peak)\(far)\(q)", peak + q]
    }

    private func tip(_ w: WeekUse) -> some View {
        var lines: [ChartTip.Line] = [
            .init(id: "p", color: color(w.account), name: w.inProgress ? "used so far" : "highest", value: "\(Int(w.peak))%"),
            .init(id: "h", color: color(w.account), name: "hours of use on \(w.days) d", value: "\(w.hours) h"),
            .init(id: "s", color: color(w.account), name: "session-hours · \(Fmt.money(w.usd))", value: "\(w.sessionHours)"),
        ]
        if let n = w.hoursToFull, let f = w.fullAt {
            lines.insert(.init(id: "f", color: color(w.account), name: "to full, \(HistoryText.moment(f, now: now))", value: "\(n) h"), at: 0)
            if let d = w.daysFull(now: now) { lines.insert(.init(id: "d", color: color(w.account), name: WeeksCard.fullName(w), value: String(format: "%.1f d", d)), at: 1) }
        }
        return ChartTip(title: name(w.account), sub: WeeksCard.until(w), lines: lines, width: 218)
    }
}

/// Week by week, per account: the hours of use it took to become full, or the days it
/// then sat full. Weeks that never got full show as an open ring at their hours of use;
/// uncertain weeks, weeks a Fable reset made longer to fill and the week still running
/// stay out of the line. A reset coupon ends a round, so a week with one has two points.
struct WeekTrend: View {
    let weeks: [WeekUse]
    let accounts: [String]
    let days: Bool
    let now: Date
    let color: (String) -> Color
    let name: (String) -> String
    let off: (String) -> Bool
    @State private var hover: String? = nil

    private struct Pt: Identifiable { let id: String; let account: String; let date: Date; let y: Double; let full: Bool; let label: String }

    private var points: [Pt] {
        weeks.filter { !$0.unsure && !$0.inProgress && (days || $0.fableBack == 0) }.compactMap { w in
            if days {
                guard let d = w.daysFull(now: now) else { return nil }
                return Pt(id: w.id, account: w.account, date: w.end, y: d, full: true, label: String(format: "%.1f d", d))
            }
            if let n = w.hoursToFull { return Pt(id: w.id, account: w.account, date: w.end, y: Double(n), full: true, label: "\(n) h") }
            return Pt(id: w.id, account: w.account, date: w.end, y: Double(w.hours), full: false, label: "\(w.hours) h · \(Int(w.peak))%")
        }
    }

    var body: some View {
        let pts = points
        Group {
            if pts.isEmpty {
                EmptyLine(text: "No finished week in this range yet: pick Last 30 days above.")
            } else {
                chart(pts).frame(height: 200)
            }
        }
    }

    private func chart(_ pts: [Pt]) -> some View {
        // The latest week of each account carries its value (the table has the rest).
        let last = Set(accounts.compactMap { k in pts.filter { $0.account == k }.max { $0.date < $1.date }?.id })
        let lo = (pts.map(\.date).min() ?? now).addingTimeInterval(-2 * 86_400)
        let hi = (pts.map(\.date).max() ?? now).addingTimeInterval(2 * 86_400)
        return Chart {
            ForEach(pts.filter(\.full)) { p in line(p) }
            ForEach(pts) { p in dot(p, label: last.contains(p.id)) }
        }
        .chartXScale(domain: lo...hi)
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let at) = phase, let plot = proxy.plotFrame else { hover = nil; return }
                        let o = geo[plot].origin
                        // The nearest point within 24 pt.
                        let near = pts.compactMap { p -> (String, CGFloat)? in
                            guard let x = proxy.position(forX: p.date), let y = proxy.position(forY: p.y) else { return nil }
                            return (p.id, hypot(x + o.x - at.x, y + o.y - at.y))
                        }.min { $0.1 < $1.1 }
                        hover = near.flatMap { $0.1 <= 24 ? $0.0 : nil }
                    }
                if let id = hover, let p = pts.first(where: { $0.id == id }), let w = weeks.first(where: { $0.id == id }),
                   let plot = proxy.plotFrame, let x = proxy.position(forX: p.date), let y = proxy.position(forY: p.y) {
                    let o = geo[plot].origin
                    tip(w).fixedSize()
                        .offset(x: min(o.x + x + 12, geo.size.width - 220), y: max(0, o.y + y - 40))
                        .allowsHitTesting(false)
                }
            }
        }
        .chartForegroundStyleScale(domain: accounts, range: accounts.map(color))
        .chartLegend(.hidden)
        .chartYAxis { AxisMarks(position: .leading) { v in
            AxisGridLine().foregroundStyle(DS.line)
            AxisValueLabel { if let d = v.as(Double.self) { Text(days ? "\(Int(d)) d" : "\(Int(d)) h").font(DS.font(9.5)) } }
        } }
        .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in
            AxisValueLabel(format: .dateTime.day().month(.abbreviated)).font(DS.font(9.5))
        } }
    }

    private func tip(_ w: WeekUse) -> some View {
        var lines: [ChartTip.Line] = []
        if let n = w.hoursToFull { lines.append(.init(id: "f", color: color(w.account), name: "hours of use to full", value: "\(n) h")) }
        else { lines.append(.init(id: "p", color: color(w.account), name: "highest, never full", value: "\(Int(w.peak))%")) }
        if let d = w.daysFull(now: now) { lines.append(.init(id: "d", color: color(w.account), name: WeeksCard.fullName(w), value: String(format: "%.1f d", d))) }
        lines.append(.init(id: "h", color: color(w.account), name: "hours of use on \(w.days) d", value: "\(w.hours) h"))
        lines.append(.init(id: "s", color: color(w.account), name: "session-hours · \(Fmt.money(w.usd))", value: "\(w.sessionHours)"))
        return ChartTip(title: name(w.account), sub: WeeksCard.until(w), lines: lines, width: 210)
    }

    @ChartContentBuilder private func line(_ p: Pt) -> some ChartContent {
        LineMark(x: .value("Week", p.date), y: .value(days ? "Days" : "Hours", p.y), series: .value("Account", p.account))
            .foregroundStyle(by: .value("Account", p.account))
            .opacity(off(p.account) ? 0.25 : 1)
            .lineStyle(StrokeStyle(lineWidth: 2)).interpolationMethod(.monotone)
    }

    @ChartContentBuilder private func dot(_ p: Pt, label: Bool) -> some ChartContent {
        PointMark(x: .value("Week", p.date), y: .value(days ? "Days" : "Hours", p.y))
            .symbol { dotSymbol(p).opacity(off(p.account) ? 0.25 : 1) }
            .annotation(position: .trailing, spacing: 4) {
                if label { Text(p.label).font(DS.font(9.5, .bold)).foregroundStyle(DS.muted) }
            }
    }

    private func dotSymbol(_ p: Pt) -> some View {
        Group {
            if p.full { Circle().fill(color(p.account)).overlay(Circle().stroke(DS.card, lineWidth: 2)).frame(width: 9, height: 9) }
            else { Circle().strokeBorder(color(p.account), lineWidth: 2).background(Circle().fill(DS.card)).frame(width: 9, height: 9) }
        }
    }
}
