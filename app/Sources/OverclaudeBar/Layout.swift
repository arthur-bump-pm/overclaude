import AppKit
import OverclaudeCore
import SwiftUI

/// One layout system for every dashboard tab, so margins, gaps, card sizes and type line
/// up everywhere. Structure follows analytics dashboards like Fingerprint's overview:
/// a light canvas, white hairline cards, rows of cards that share one height, and lists
/// as short tables (column headers, a tint bar behind the label, numbers right-aligned
/// in fixed columns, "Show all" instead of endless rows).
enum Space {
    /// Outer page margin.
    static func page(_ w: CGFloat) -> CGFloat { w < 700 ? 16 : 24 }
    /// Between cards, both ways.
    static let gutter: CGFloat = 16
    /// Inside a card.
    static let pad: CGFloat = 20
    /// Between a card's header and its body, and between blocks inside a body.
    static let stack: CGFloat = 16
    /// Width of the content area (inside the page margins).
    static func inner(_ w: CGFloat) -> CGFloat { max(0, w - page(w) * 2) }
    /// Side-by-side rows only when each card still gets a usable width.
    static func wide(_ w: CGFloat) -> Bool { inner(w) >= 860 }
}

extension DS {
    /// The page behind the cards.
    static let canvas = Color(hex: 0xF5F6F8)
    static let radius: CGFloat = 14
    /// Cards inside a card (per-Mac cards, finding cards, the hero picture).
    static let radiusInner: CGFloat = 12
    /// Small blocks inside a row: banners, notes, toasts.
    static let radiusSmall: CGFloat = 10
    /// Chips and row highlights.
    static let radiusChip: CGFloat = 8
    /// Categorical colours for charts (projects, models, Macs): distinct in hue and
    /// lightness, readable on white. "Other" is a quiet grey.
    static let chart: [Color] = [0x2F6FDE, 0x22A39A, 0xE59A2F, 0xD8576B, 0x8A6BD8, 0x7A8496].map { Color(hex: $0) }
    static let chartOther = Color(hex: 0xD5D9E0)
    static func chartColor(_ i: Int) -> Color { chart[((i % chart.count) + chart.count) % chart.count] }
}

extension View {
    /// The one card look: white (or `fill`) on a hairline, rounded.
    func cardChrome(stroke: Color = DS.line, fill: Color = DS.card, radius: CGFloat = DS.radius, lineWidth: CGFloat = 1) -> some View {
        self.background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(stroke, lineWidth: lineWidth))
    }

    /// The small caps label style ("TOP ACCOUNT", table headers, "COMING UP").
    func smallCaps() -> some View {
        self.font(DS.font(10, .bold)).tracking(0.6).foregroundStyle(DS.faint)
    }
}

/// A short fact in a soft capsule; orange when it needs a look.
struct Pill: View {
    let text: String
    var warn = false
    init(_ text: String, warn: Bool = false) { self.text = text; self.warn = warn }
    var body: some View {
        Text(text).font(DS.font(11, .bold)).foregroundStyle(warn ? DS.warn : DS.muted)
            .padding(.horizontal, 9).frame(height: 24)
            .background(Capsule().fill(warn ? DS.warn.opacity(0.1) : DS.row))
    }
}

/// Card title, its one-line explanation, and an optional control on the right.
struct CardHeader<Accessory: View>: View {
    let title: String
    var sub: String = ""
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        // The control sits on the right when it fits at its full size, else under the title.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 12) {
                titles.frame(minWidth: 220, alignment: .leading)
                Spacer(minLength: 8)
                accessory().fixedSize()
            }
            VStack(alignment: .leading, spacing: 12) {
                titles
                accessory().fixedSize()
            }
        }
    }

    private var titles: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(DS.font(14.5, .heavy))
            if !sub.isEmpty {
                Text(sub).font(DS.font(11.5, .medium)).foregroundStyle(DS.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The one card style. Fills the height its row gives it, so cards side by side end
/// on the same line.
struct DashCard<Accessory: View, Content: View>: View {
    let title: String
    var sub: String = ""
    var padding: CGFloat = Space.pad
    @ViewBuilder var accessory: () -> Accessory
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: Space.stack) {
            if !title.isEmpty { CardHeader(title: title, sub: sub, accessory: accessory) }
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardChrome()
    }
}

extension DashCard where Accessory == EmptyView {
    init(title: String, sub: String = "", padding: CGFloat = Space.pad, @ViewBuilder content: @escaping () -> Content) {
        self.init(title: title, sub: sub, padding: padding, accessory: { EmptyView() }, content: content)
    }
}

/// Two cards side by side with one height (the taller one's), the first taking `lead`
/// of the width; stacked when the window is narrow.
struct Pair<A: View, B: View>: View {
    let width: CGFloat
    var lead: CGFloat = 0.62
    @ViewBuilder var a: () -> A
    @ViewBuilder var b: () -> B

    var body: some View {
        if Space.wide(width) {
            let inner = Space.inner(width) - Space.gutter
            HStack(alignment: .top, spacing: Space.gutter) {
                a().frame(width: (inner * lead).rounded(.down))
                b().frame(maxWidth: .infinity)
            }
            .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: Space.gutter) { a(); b() }
        }
    }
}

/// Equal columns of equal height (tiles, per-Mac cards); wraps to two columns when narrow.
struct EqualRow<Content: View>: View {
    let width: CGFloat
    let count: Int
    @ViewBuilder var content: () -> Content

    var body: some View {
        if Space.wide(width) || count <= 2 {
            HStack(alignment: .top, spacing: Space.gutter) { content() }
                .fixedSize(horizontal: false, vertical: true)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: Space.gutter), GridItem(.flexible(), spacing: Space.gutter)],
                      alignment: .leading, spacing: Space.gutter) { content() }
        }
    }
}

/// A key number: small caps label, the value, one line of context.
struct StatTile: View {
    let label: String
    let value: String
    var sub: String = ""
    var tint: Color? = nil
    var valueColor: Color = DS.ink

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label.uppercased()).smallCaps().lineLimit(1)
            HStack(spacing: 7) {
                if let tint { Circle().fill(tint).frame(width: 9, height: 9) }
                Text(value).font(DS.font(22, .heavy)).foregroundStyle(valueColor).lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText())
            }
            if !sub.isEmpty {
                Text(sub).font(DS.font(11, .medium)).foregroundStyle(DS.muted).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, Space.pad).padding(.vertical, Space.stack)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardChrome()
    }
}

/// One row of a ranked table.
struct RankRow: Identifiable {
    var id: String
    var title: String
    var detail: String = ""
    /// 0…1: how much of the title column the tint bar fills.
    var share: Double = 0
    var tint: Color = DS.ink
    /// Small coloured pieces drawn under the title (an account split), as (fraction, colour).
    var split: [(Double, Color)] = []
    /// Right-hand values, one per column after the first.
    var values: [String] = []
    var valueColors: [Color?] = []
    /// One number per value column, for sorting by that column (empty = not sortable).
    var sortKeys: [Double] = []
    var help: String = ""
}

/// A ranked list as a table: header row, rows with a tint bar behind the title, values in
/// fixed right-aligned columns, the first `limit` rows and a "Show all" toggle.
struct RankTable: View {
    /// The first column's header, then (header, width) for each value column.
    let first: String
    let columns: [(String, CGFloat)]
    let rows: [RankRow]
    var limit = 8
    var numbered = false
    /// Width of the share bar column (0 = none).
    var bar: CGFloat = 0
    /// A colour dot before each title (the row's tint), to match a chart beside it.
    var dot = false
    /// Clicking a row (its id, and whether ⌘ or ⇧ was held). Nil: rows don't click.
    var tap: ((String, Bool) -> Void)? = nil
    /// Rows drawn as picked.
    var active: Set<String> = []
    /// The row opened under itself, and what it shows.
    var expanded: String? = nil
    var expansion: ((String) -> AnyView)? = nil
    @State private var all = false
    /// The column sorted by (nil = the order given, which is by usage), and its direction.
    @State private var sortCol: Int? = nil
    @State private var ascending = false

    private var sortable: Bool { rows.first.map { $0.sortKeys.count == columns.count } ?? false }

    private var ordered: [RankRow] {
        guard let c = sortCol, sortable else { return rows }
        return rows.sorted { a, b in
            let x = a.sortKeys[c], y = b.sortKeys[c]
            return ascending ? x < y : x > y
        }
    }

    var body: some View {
        let list = ordered
        let shown = all ? list : Array(list.prefix(limit))
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Text(first.uppercased()).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, numbered ? 26 : dot ? 18 : 0)
                if bar > 0 { Color.clear.frame(width: bar, height: 1) }
                ForEach(Array(columns.enumerated()), id: \.offset) { j, c in
                    header(c.0, j).frame(width: c.1, alignment: .trailing)
                }
            }
            .smallCaps()
            .padding(.bottom, 8)
            Divider().overlay(DS.line)
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, r in
                VStack(spacing: 0) {
                    clickable(row(r, i), r.id).hoverRow(radius: DS.radiusChip, inset: 8)
                        .background(
                            RoundedRectangle(cornerRadius: DS.radiusChip, style: .continuous)
                                .fill(DS.ink.opacity(active.contains(r.id) ? 0.06 : 0))
                                .padding(.horizontal, -8).padding(.vertical, -3)
                        )
                    if expanded == r.id, let expansion {
                        expansion(r.id)
                            .padding(.top, 6).padding(.bottom, 12)
                            .transition(.opacity.combined(with: .offset(y: -4)))
                    }
                    if i < shown.count - 1 { Divider().overlay(DS.line.opacity(0.7)) }
                }
                .transition(.opacity.combined(with: .offset(y: -6)))
            }
            if rows.count > limit {
                Divider().overlay(DS.line)
                Button { animate(Motion.soft) { all.toggle() } } label: {
                    Text(all ? "Show fewer" : "Show all \(rows.count)")
                        .font(DS.font(11.5, .bold)).foregroundStyle(DS.muted)
                        .frame(maxWidth: .infinity).padding(.top, 10)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
            }
        }
    }

    @ViewBuilder private func clickable(_ v: some View, _ id: String) -> some View {
        if let tap {
            v.onTapGesture {
                let m = NSEvent.modifierFlags
                animate(Motion.soft) { tap(id, m.contains(.command) || m.contains(.shift)) }
            }
            .pointingHand()
            .accessibilityAddTraits(.isButton)
            .accessibilityAddTraits(active.contains(id) ? .isSelected : [])
        } else {
            v
        }
    }

    @ViewBuilder private func header(_ t: String, _ j: Int) -> some View {
        if sortable {
            Button {
                animate(Motion.soft) {
                    if sortCol == j { if ascending { sortCol = nil; ascending = false } else { ascending = true } }
                    else { sortCol = j; ascending = false }
                }
            } label: {
                HStack(spacing: 3) {
                    if sortCol == j {
                        Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.system(size: 7, weight: .heavy))
                    }
                    Text(t.uppercased())
                }
                .foregroundStyle(sortCol == j ? DS.ink : DS.faint)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).pointingHand()
            .help("Sort by \(t.lowercased())")
        } else {
            Text(t.uppercased())
        }
    }

    private func row(_ r: RankRow, _ i: Int) -> some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(spacing: 8) {
                if numbered {
                    Text("\(i + 1)").font(DS.font(11, .heavy)).foregroundStyle(DS.faint).monospacedDigit()
                        .frame(width: 18, alignment: .trailing)
                }
                if dot { RoundedRectangle(cornerRadius: 3).fill(r.tint).frame(width: 10, height: 10) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title).font(DS.font(12.5, .bold)).lineLimit(1).truncationMode(.middle)
                    if !r.detail.isEmpty {
                        Text(r.detail).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).lineLimit(1).truncationMode(.tail)
                    }
                    if !r.split.isEmpty {
                        GeometryReader { g in
                            HStack(spacing: 1) {
                                ForEach(Array(r.split.enumerated()), id: \.offset) { _, p in
                                    Rectangle().fill(p.1).frame(width: max(1, g.size.width * p.0))
                                }
                            }
                            .clipShape(Capsule())
                        }
                        .frame(height: 4).padding(.top, 2)
                    }
                }
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if bar > 0 {
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.row)
                    Capsule().fill(r.tint.opacity(0.85)).frame(width: max(3, bar * min(1, max(0, r.share))))
                        .animation(Motion.fill, value: r.share)
                }
                .frame(width: bar, height: 6)
            }
            ForEach(Array(columns.enumerated()), id: \.offset) { j, c in
                Text(j < r.values.count ? r.values[j] : "")
                    .font(DS.font(12, j == columns.count - 1 ? .heavy : .semibold)).monospacedDigit()
                    .foregroundStyle((j < r.valueColors.count ? r.valueColors[j] : nil) ?? (j == columns.count - 1 ? DS.ink : DS.muted))
                    .lineLimit(1).fixedSize()
                    .contentTransition(.numericText())
                    .frame(width: c.1, alignment: .trailing)
            }
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
        // The full title (it may be cut short), then any detail.
        .help(r.help.isEmpty || r.help == r.title ? r.title : "\(r.title)\n\(r.help)")
    }
}

/// Small caps label for a group inside a card ("COMING UP").
/// The one-line empty state, the same in every card.
struct EmptyLine: View {
    let text: String
    var body: some View {
        Text(text).font(DS.font(12, .medium)).foregroundStyle(DS.muted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GroupLabel: View {
    let text: String
    var body: some View {
        Text(text.uppercased()).smallCaps()
    }
}

/// The note under a tab, in one place and one style.
struct Footnote: View {
    let text: String
    var body: some View {
        Text(text).font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

/// The toolbar row under the tabs: range picker on the left, data age on the right.
struct TabToolbar<Leading: View>: View {
    @ViewBuilder var leading: () -> Leading
    let note: String
    var warn = false
    /// While a read runs: what is being read and since when.
    var reading: String? = nil
    var since: Date? = nil
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                leading()
                Spacer(minLength: 8)
                if let reading {
                    ReadingNote(text: reading, since: since)
                } else {
                    Text(note).font(DS.font(11, .semibold)).foregroundStyle(warn ? DS.warn : DS.muted).lineLimit(1)
                        .help(note)
                        .transition(.opacity)
                }
            }
            .animation(Motion.soft, value: reading == nil)
            RefreshBar(active: reading != nil)
        }
    }
}

extension Fmt {
    /// 114775 → "114,775"
    static func count(_ n: Int) -> String {
        let f = NumberFormatter(); f.numberStyle = .decimal; f.locale = Locale(identifier: "en_US")
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }
}
