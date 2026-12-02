import Charts
import OverclaudeCore
import SwiftUI

/// The dashboard's Burn tab: where the usage went on every Mac and what wasted it.
/// Reads top to bottom as a story: how much was used and where (a summary with split
/// bars), what to fix first (one card per costly habit, with its share of the total),
/// where it went in detail (a donut and a table for project, branch, kind of work,
/// model, agent or account), which sessions cost the most, and what in the setup is
/// loaded but never used.
struct BurnView: View {
    @ObservedObject var model: AppModel
    let width: CGFloat
    @State private var by: By = .project
    @State private var metric: Metric = .tokens
    @State private var unifiedBy: UnifiedBy = .project

    enum Metric: String, CaseIterable { case tokens = "Tokens", cost = "Claude cost" }
    enum UnifiedBy: String, CaseIterable { case project = "Project", model = "Model", account = "Account" }

    enum By: String, CaseIterable { case project = "Project", branch = "Branch", kind = "Kind of work", model = "Model", agent = "Agent", account = "Account" }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gutter) {
            toolbar
            if model.burnFailed {
                ReadFailed(title: "Couldn't read \(model.insightsDays) days of session logs",
                           detail: "The read came back without numbers. A Mac reading its logs for the first time can take several minutes; trying again picks up where it left off. If it keeps failing, run “swap-guard burn --days \(model.insightsDays)” in Terminal to see why." + (model.burn.map { $0.days == model.insightsDays ? "" : " Below: the last \($0.days) days." } ?? ""),
                           retry: { model.loadBurn(force: true) },
                           back: model.burn.flatMap { old in old.days == model.insightsDays ? nil : ("Back to \(old.days) days", { model.insightsDays = old.days }) })
            }
            if let b = model.burn {
                VStack(alignment: .leading, spacing: Space.gutter) {
                Segmented(options: Metric.allCases.map { ($0, $0.rawValue) }, selection: $metric, height: 28, track: DS.card)
                if metric == .tokens, let unified = b.unified {
                    unifiedDashboard(unified).arrive(0)
                } else {
                summary(b).arrive(0)
                DashCard(title: "What to fix first", sub: "Claude habits that cost the most, with how much of Claude usage each one took") { findings(b) }.arrive(1)
                DashCard(title: "Where Claude usage went", sub: "Claude usage at API prices, and the Mac and account each part ran on") {
                    Segmented(options: By.allCases.map { ($0, label(for: $0, b)) }, selection: $by, height: 26, track: DS.row)
                } content: { breakdown(b) }
                .arrive(2)
                Pair(width: width, lead: 0.6) {
                    DashCard(title: "Costliest Claude sessions", sub: "Where each ran, its peak context and compactions") { sessions(b) }
                } b: {
                    DashCard(title: "Setup", sub: "Loaded into sessions; unused in \(b.days) days") { setup(b) }
                }
                .arrive(3)
                }
                }
                .stale(b.days != model.insightsDays && !model.burnFailed)
                Footnote(text: "Tokens combine recorded input (including cached input) and output for Claude and Codex. Claude cost is what its calls would cost at API list prices. Codex models reflect the most common model in each session. 1% of a week is measured from Claude week % readings and turns usage into weeks of one account. Each Claude call's account comes from the switch log on its Mac. Branches come from the log, or from the repo's git reflog for sessions that moved into it. Kind of work is read from the tools each call used and the words of your request.")
            } else if !model.burnFailed {
                loading
            }
        }
        .padding(Space.page(width))
        .onAppear { model.burnShown = true; model.loadBurn() }
    }

    private var loading: some View {
        FirstLoad(width: width, title: "Reading the session logs on every Mac", since: model.burnSince,
                  macs: (model.status?.allMacs ?? []).map { ($0.displayName, false) })
    }

    // MARK: toolbar

    private var toolbar: some View {
        let b = model.burn
        let missing = (b?.macs ?? []).filter { $0.answered == false }.map { m in
            m.readAt.map { "\(m.name) shows numbers from \(Fmt.age(model.now.timeIntervalSince1970 - $0)) ago" }
                ?? "\(m.name) is still reading its logs"
        }
        let age = b?.generatedAt.map { "read \(Fmt.age(model.now.timeIntervalSince1970 - $0)) ago" } ?? ""
        let note = b == nil ? "" : (missing.isEmpty ? "\((b?.macs ?? []).count) Macs · \(age)" : "\(missing.joined(separator: " · ")) · \(age)")
        return TabToolbar(leading: {
            Segmented(options: [7, 14, 30].map { ($0, "\($0) days") },
                      selection: Binding(get: { model.insightsDays }, set: { model.insightsDays = $0 }),
                      height: 28, track: DS.card)
        }, note: note, warn: !missing.isEmpty,
           reading: model.loadingBurn ? (b == nil || b?.days != model.insightsDays ? "Reading \(model.insightsDays) days" : "Refreshing") : nil,
           since: model.burnSince)
    }

    // MARK: summary

    private func unifiedDashboard(_ u: Burn.Unified) -> some View {
        let rows: [Burn.Unified.Row] = {
            switch unifiedBy {
            case .project: return u.byProject ?? []
            case .model: return u.byModel ?? []
            case .account: return u.byAccount ?? []
            }
        }()
        let total = (u.byProject ?? []).reduce(0) { $0 + ($1.tokens ?? 0) }
        let top = max(rows.first?.tokens ?? 0, 1)
        return VStack(alignment: .leading, spacing: Space.gutter) {
            DashCard(title: "Usage across Claude and Codex", sub: "Recorded input and output tokens · cached input included") {
                VStack(alignment: .leading, spacing: 18) {
                    Text("\(Burn.tokens(total)) tokens").font(DS.font(36, .heavy)).monospacedDigit()
                    splitBar("By project", (u.byProject ?? []).prefix(5).enumerated().map { i, row in
                        Part(name: "\(short(row.name ?? "?")) · \(row.source ?? "")", share: (row.tokens ?? 0) / max(total, 1), color: Self.palette[i % Self.palette.count])
                    } + ((u.byProject ?? []).dropFirst(5).reduce(0) { $0 + ($1.tokens ?? 0) } > 0 ? [Part(name: "Other", share: (u.byProject ?? []).dropFirst(5).reduce(0) { $0 + ($1.tokens ?? 0) } / max(total, 1), color: Self.other)] : []))
                }
            }
            DashCard(title: "Where usage went", sub: "Tokens by provider and \(unifiedBy.rawValue.lowercased())") {
                Segmented(options: UnifiedBy.allCases.map { ($0, $0.rawValue) }, selection: $unifiedBy, height: 26, track: DS.row)
            } content: {
                RankTable(first: unifiedBy.rawValue, columns: [("Share", 48), ("Tokens", 80)],
                          rows: rows.enumerated().map { i, row in
                              let value = row.tokens ?? 0
                              let name = unifiedBy == .project ? short(row.name ?? "?") : unifiedBy == .account ? accountName(row.name ?? "?", codex: row.source == "Codex") : (row.name ?? "?")
                              return RankRow(id: "u\(i)", title: name, detail: row.source ?? "", share: value / top,
                                             tint: Self.palette[i % Self.palette.count], values: [pct(value, max(total, 1)), Burn.tokens(value)], sortKeys: [value, value])
                          }, limit: unifiedBy == .account ? max(rows.count, 1) : 8, numbered: false, bar: Space.wide(width) ? 90 : 0, dot: true)
            }
            DashCard(title: "Sessions by tokens", sub: "Recorded usage by session") {
                let sessions = u.sessions ?? []
                let peak = max(sessions.first?.tokens ?? 0, 1)
                RankTable(first: "Session", columns: [("Tokens", 80)], rows: sessions.enumerated().map { i, session in
                    let value = session.tokens ?? 0
                    return RankRow(id: "us\(i)", title: short(session.project ?? "?"),
                                   detail: "\(session.source ?? "") · \(session.mac ?? "") · \((session.accounts ?? []).joined(separator: "+"))",
                                   share: value / peak, tint: DS.button, values: [Burn.tokens(value)], sortKeys: [value], help: session.session ?? "")
                }, limit: 7, numbered: true, bar: Space.wide(width) ? 72 : 0)
            }
        }
    }

    /// The headline (weeks of one account), then where it went as split bars: by
    /// project and by account, and how much of it carried a context over 200k.
    private func summary(_ b: Burn) -> some View {
        let tot = max(b.totalUsd ?? 0, 0.01)
        let w = { (id: String) in (b.waste ?? []).first { $0.id == id } }
        let big = w("big-context")
        let bigShare = (big?.usd ?? 0) / tot
        let accts = (b.byAccount ?? []).count
        let headline = VStack(alignment: .leading, spacing: 6) {
            GroupLabel(text: "Claude usage in \(b.days) days")
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                // Lead with the dollar figure: it is read straight from the logs. The
                // weeks figure depends on the %-to-dollars calibration, so it stays a
                // labelled estimate beside it.
                Text(money(b.totalUsd)).font(DS.font(44, .heavy)).contentTransition(.numericText())
                Text("at API prices").font(DS.font(15, .bold)).foregroundStyle(DS.muted)
            }
            Text("\(Burn.count(b.calls ?? 0)) calls · \((b.macs ?? []).count) Macs · \(accts) accounts"
                 + (b.weeks(b.totalUsd).map { " · about \($0.replacingOccurrences(of: " wk", with: "")) weeks of one account (estimate)" } ?? ""))
                .font(DS.font(12, .medium)).foregroundStyle(DS.muted)
            FlowLayout(spacing: 8) {
                pill("\(pct(big?.usd, tot)) over 200k context", warn: bigShare > 0.3)
                if let r = w("cache-rewrite"), (r.usd ?? 0) > 0 { pill("\(money(r.usd)) paid again after pauses", warn: (r.usd ?? 0) / tot > 0.05) }
                if let s = w("setup"), let a = s.aux { pill("\(Burn.tokens(a)) setup per call", warn: false) }
            }
            .padding(.top, 6)
        }
        let bars = VStack(alignment: .leading, spacing: 18) {
            splitBar("By project", parts(b.byProject ?? [], tot: tot, name: { short($0.name ?? "?") }, color: { i, _ in Self.palette[i % Self.palette.count] }))
            splitBar("By account", parts(b.byAccount ?? [], tot: tot, name: { accountName($0.name ?? "?", codex: false) }, color: { _, r in color(r.name ?? "") }))
            splitBar("By model", parts(b.byModel ?? [], tot: tot, name: { ($0.name ?? "?").capitalized }, color: { i, _ in Self.palette[i % Self.palette.count] }))
        }
        return DashCard(title: "", padding: 24) {
            if Space.wide(width) {
                HStack(alignment: .top, spacing: 40) {
                    headline.frame(width: (Space.inner(width) - 48) * 0.4, alignment: .leading)
                    bars.frame(maxWidth: .infinity)
                }
            } else {
                VStack(alignment: .leading, spacing: 24) { headline; bars }
            }
        }
    }

    private func pill(_ t: String, warn: Bool) -> some View {
        Text(t).font(DS.font(11, .bold)).foregroundStyle(warn ? DS.warn : DS.muted)
            .padding(.horizontal, 9).frame(height: 24)
            .background(Capsule().fill(warn ? DS.warn.opacity(0.1) : DS.row))
    }

    private struct Part { let name: String; let share: Double; let color: Color }

    /// The first five rows and "Other", as shares of the total.
    private func parts(_ rows: [Burn.Row], tot: Double, name: (Burn.Row) -> String, color: (Int, Burn.Row) -> Color) -> [Part] {
        let top = rows.prefix(5)
        var out = top.enumerated().map { Part(name: name($1), share: ($1.usd ?? 0) / tot, color: color($0, $1)) }
        let rest = 1 - out.reduce(0) { $0 + $1.share }
        if rest > 0.005 { out.append(Part(name: "Other", share: rest, color: Self.other)) }
        return out
    }

    private func splitBar(_ label: String, _ parts: [Part]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            GroupLabel(text: label)
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                        Rectangle().fill(p.color).frame(width: max(2, (g.size.width - CGFloat(parts.count - 1) * 2) * p.share))
                            .help("\(p.name) \(Int((p.share * 100).rounded()))%")
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
            }
            .frame(height: 14)
            FlowLayout(spacing: 12) {
                ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(p.color).frame(width: 8, height: 8)
                        Text(p.name).font(DS.font(10.5, .semibold)).foregroundStyle(DS.ink).lineLimit(1)
                        Text(p.share < 0.01 ? "<1%" : "\(Int((p.share * 100).rounded()))%").font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).monospacedDigit()
                    }
                }
            }
        }
    }

    // MARK: findings

    /// Costly habits as cards (icon, cost, share of the usage, what to do); the
    /// unpriced ones below as a compact list.
    private func findings(_ b: Burn) -> some View {
        let tot = max(b.totalUsd ?? 0, 0.01)
        let list = b.findings
        let cols = Space.inner(width) >= 980 ? 3 : Space.inner(width) >= 600 ? 2 : 1
        // Whole rows of cards only (3 or 2 per row, at most 6); the rest join the list below.
        let costly = list.filter { ($0.usd ?? 0) >= 1 }
        let fit = min(costly.count, cols * 2)
        let n = costly.count <= cols ? costly.count : fit - fit % cols
        let priced = Array(costly.prefix(n))
        let seen = Array(costly.dropFirst(n)) + list.filter { ($0.usd ?? 0) < 1 }
        return VStack(alignment: .leading, spacing: 20) {
            if list.isEmpty { Text("Nothing stands out.").font(DS.font(12, .medium)).foregroundStyle(DS.muted) }
            let rows = stride(from: 0, to: priced.count, by: cols).map { Array(priced[$0..<min($0 + cols, priced.count)]) }
            VStack(spacing: 12) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(r) { f in findingCard(f, tot: tot) }
                        ForEach(0..<(cols - r.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !seen.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    GroupLabel(text: "Also worth a look")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .top), count: cols == 1 ? 1 : 2),
                              alignment: .leading, spacing: 10) {
                        ForEach(Array(seen.prefix(10))) { f in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: icon(f.id)).font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.faint).frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(f.usd.map { "\(f.title) · \(money($0))" } ?? f.title).font(DS.font(12, .bold)).lineLimit(1)
                                    Text(f.advice).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).lineLimit(2)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }

    private func findingCard(_ f: Burn.Finding, tot: Double) -> some View {
        let share = min(1, (f.usd ?? 0) / tot)
        let hot = share >= 0.1
        let tint = hot ? DS.warn : DS.muted
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: icon(f.id)).font(.system(size: 13, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 30, height: 30).background(Circle().fill(tint.opacity(0.12)))
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(money(f.usd)).font(DS.font(20, .heavy)).foregroundStyle(hot ? DS.warn : DS.ink).monospacedDigit()
                    Text("\(pct(f.usd, tot)) of usage").font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                }
            }
            ZStack(alignment: .leading) {
                Capsule().fill(DS.row)
                GeometryReader { g in Capsule().fill(tint.opacity(0.85)).frame(width: max(4, g.size.width * share)) }
            }
            .frame(height: 6)
            Text(f.title).font(DS.font(12.5, .bold)).fixedSize(horizontal: false, vertical: true)
            Text(f.advice).font(DS.font(11, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(DS.canvas))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(DS.line, lineWidth: 1))
        .help(f.advice)
    }

    private func icon(_ id: String) -> String {
        switch id {
        case "big-context": return "square.stack.3d.up.fill"
        case "cache-rewrite": return "pause.circle.fill"
        case "fable": return "sparkles"
        case "compaction-cost", "compactions": return "arrow.down.right.and.arrow.up.left"
        case "retries": return "arrow.counterclockwise"
        case "no-edit-sessions": return "doc.text.magnifyingglass"
        case "one-hour-cache": return "clock.fill"
        case "setup": return "shippingbox.fill"
        case "repeat-reads": return "doc.on.doc.fill"
        default:
            if id.hasPrefix("images") { return "photo.fill" }
            if id.hasPrefix("big-output") { return "text.alignleft" }
            if id.hasPrefix("tool-errors") { return "exclamationmark.triangle.fill" }
            return "circle.fill"
        }
    }

    // MARK: breakdown

    /// "Project 30": the choice and how many rows it has.
    private func label(for by: By, _ b: Burn) -> String {
        let n: Int
        switch by {
        case .project: n = (b.byProject ?? []).count
        case .branch: n = (b.byBranch ?? []).count
        case .kind: n = (b.byKind ?? []).count
        case .model: n = (b.byModel ?? []).count
        case .agent: n = (b.byAgent ?? []).count
        case .account: n = (b.byAccount ?? []).count
        }
        return n > 0 ? "\(by.rawValue) \(n)" : by.rawValue
    }

    private func breakdown(_ b: Burn) -> some View {
        let tot = max(b.totalUsd ?? 0, 0.01)
        let src: [(String, String, Burn.Row)]
        switch by {
        case .project: src = (b.byProject ?? []).map { (short($0.name ?? "?"), Burn.whereText($0.where), $0) }
        case .branch: src = (b.byBranch ?? []).map { ($0.branch ?? "?", short($0.project ?? "") + " · " + Burn.whereText($0.where, limit: 2), $0) }
        case .account: src = (b.byAccount ?? []).map { (accountName($0.name ?? "?", codex: false), "", $0) }
        case .kind: src = (b.byKind ?? []).map { (($0.name ?? "?").capitalized, "", $0) }
        case .model: src = (b.byModel ?? []).map { (($0.name ?? "?").capitalized, "", $0) }
        case .agent: src = (b.byAgent ?? []).map { (($0.name ?? "?") == "main" ? "Main sessions" : ($0.name ?? "?"), "", $0) }
        }
        let tint: (Int, String) -> Color = { i, n in
            self.by == .account ? self.color(src[i].2.name ?? n) : (i < 6 ? Self.palette[i] : Self.other)
        }
        let top = max(src.first?.2.usd ?? 1, 0.01)
        let wks = b.week?.usdPerPct != nil
        let wideT = Space.inner(width) >= 980
        let cols: [(String, CGFloat)] = (wideT ? [("Calls", 70), ("Avg context", 80)] : []) + (wks ? [("Weeks", 56)] : []) + [("Share", 48), ("Usage", 72)]
        let table = RankTable(first: by.rawValue, columns: cols,
                              rows: src.enumerated().map { i, x in
                                  let r = x.2
                                  let vals = (wideT ? [Burn.count(r.calls ?? 0), Burn.tokens(r.avgCtx ?? 0)] : [])
                                      + (wks ? [b.weeks(r.usd)?.replacingOccurrences(of: " wk", with: "") ?? "–"] : [])
                                      + [pct(r.usd, tot), money(r.usd)]
                                  let keys = (wideT ? [Double(r.calls ?? 0), r.avgCtx ?? 0] : []) + (wks ? [r.usd ?? 0] : []) + [r.usd ?? 0, r.usd ?? 0]
                                  return RankRow(id: "\(by.rawValue)\(i)", title: x.0, detail: x.1, share: (r.usd ?? 0) / top,
                                                 tint: tint(i, x.0), values: vals, sortKeys: keys, help: x.1)
                              }, limit: by == .account ? max(src.count, 1) : 8, numbered: false, bar: Space.wide(width) ? 90 : 0, dot: true)
        let slices: [(String, Double, Color)] = {
            var out = src.prefix(6).enumerated().map { i, x in (x.0, x.2.usd ?? 0, tint(i, x.0)) }
            let rest = (b.totalUsd ?? 0) - out.reduce(0) { $0 + $1.1 }
            if rest > tot * 0.005 { out.append(("Other", rest, Self.other)) }
            return out
        }()
        let donut = ZStack {
            Chart(Array(slices.enumerated()), id: \.offset) { _, s in
                SectorMark(angle: .value("usd", s.1), innerRadius: .ratio(0.62), angularInset: 1.2)
                    .foregroundStyle(s.2).cornerRadius(3)
            }
            .chartLegend(.hidden)
            VStack(spacing: 0) {
                Text(pct(src.first?.2.usd, tot)).font(DS.font(22, .heavy)).monospacedDigit()
                Text(src.first?.0 ?? "").font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted).lineLimit(1).frame(maxWidth: 110)
            }
        }
        .frame(width: 190, height: 190)
        return Group {
            if Space.wide(width) {
                HStack(alignment: .top, spacing: 32) { donut.padding(.top, 24); table }
            } else {
                VStack(alignment: .center, spacing: 16) { donut; table }
            }
        }
        .id(by)
        .animation(Motion.soft, value: by)
    }

    // MARK: sessions

    private func sessions(_ b: Burn) -> some View {
        let list = b.sessions ?? []
        let top = max(list.first?.usd ?? 1, 0.01)
        return RankTable(first: "Session", columns: [("Peak", 54), ("Usage", 70)],
                         rows: list.enumerated().map { i, s in
                             let peak = s.maxCtx ?? 0
                             let al = s.accounts ?? []
                             let accts = al.count > 2 ? "\(al.count) accounts" : al.joined(separator: "+")
                             return RankRow(id: "s\(i)", title: short(s.project ?? "?"),
                                            detail: "\(s.mac ?? "")\(accts.isEmpty ? "" : " · " + accts) · \(Burn.count(s.compactions ?? 0)) compactions",
                                            share: (s.usd ?? 0) / top, tint: DS.button,
                                            values: [Burn.tokens(peak), money(s.usd)],
                                            valueColors: [peak > 400_000 ? DS.warn : nil, nil],
                                            sortKeys: [peak, s.usd ?? 0],
                                            help: "\(s.session ?? "") · \(Burn.count(s.edits ?? 0)) edits · \(Burn.count(s.calls ?? 0)) calls")
                         }, limit: 7, numbered: true, bar: Space.wide(width) ? 72 : 0)
    }

    // MARK: setup

    private func setup(_ b: Burn) -> some View {
        let unused = Dictionary(grouping: b.unused ?? [], by: { "\($0.mac ?? "")|\($0.kind ?? "")" })
            .sorted { $0.key < $1.key }
        let big = (b.files ?? []).filter { ($0.bytes ?? 0) > 8000 }
        let files = Array(big.prefix(4))
        return VStack(alignment: .leading, spacing: Space.stack) {
            if !files.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    GroupLabel(text: "Large files in every session")
                    ForEach(files.indices, id: \.self) { i in
                        let f = files[i]
                        HStack(spacing: 8) {
                            Text(short(f.path ?? "")).font(DS.font(12, .semibold)).lineLimit(1).truncationMode(.head)
                            Spacer(minLength: 6)
                            Text(f.mac ?? "").font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
                            Text("\(Burn.count(Int((f.bytes ?? 0) / 1024))) KB").font(DS.font(11.5, .bold)).foregroundStyle(DS.warn).monospacedDigit()
                                .frame(width: 52, alignment: .trailing)
                        }
                    }
                    if big.count > files.count {
                        Text("and \(big.count - files.count) more over 8 KB").font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
                    }
                }
            }
            if !unused.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    GroupLabel(text: "Installed, never used")
                    ForEach(unused, id: \.key) { _, v in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                Text(v.first?.mac ?? "").font(DS.font(11.5, .bold))
                                Text("\(v.count) \(label(v.first?.kind ?? "", v.count))").font(DS.font(11, .medium)).foregroundStyle(DS.muted)
                            }
                            Text(v.compactMap(\.name).joined(separator: ", ")).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                                .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            if unused.isEmpty && files.isEmpty {
                Text("Nothing unused.").font(DS.font(12, .medium)).foregroundStyle(DS.muted)
            }
            let ac = (b.macs ?? []).filter { $0.autoCompact != nil }
            if !ac.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    GroupLabel(text: "Auto-compact")
                    HStack(spacing: 6) {
                        ForEach(ac) { m in
                            Text("\(m.name) \(m.autoCompact.flatMap { Double($0) }.map { Burn.tokens($0) } ?? (m.autoCompact ?? ""))")
                                .font(DS.font(11, .semibold)).padding(.horizontal, 8).frame(height: 22)
                                .background(Capsule().fill(DS.row))
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            Text("Fix with swap-guard burn fix list, apply and undo.").font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
        }
    }

    // MARK: helpers

    /// Categorical colours for projects, models and the like: distinct in hue and
    /// lightness, readable on white; "Other" is a quiet grey.
    static let palette: [Color] = [0x2F6FDE, 0x22A39A, 0xE59A2F, 0xD8576B, 0x8A6BD8, 0x7A8496].map { Color(hex: $0) }
    static let other = Color(hex: 0xD5D9E0)

    private func color(_ alias: String) -> Color { DS.main(model.character(alias)) }

    private func accountName(_ name: String, codex: Bool) -> String {
        let alias = codex ? (name == "primary" ? "codex" : "codex-" + name) : name
        if let entry = model.status?.usage?.first(where: { $0.alias == alias && $0.isCodex == codex }) {
            return "\(entry.displayName) · \(entry.planLabel)"
        }
        return codex && name == "primary" ? CodexDisplayName.primary(fallback: "Codex") : name
    }

    private func label(_ kind: String, _ n: Int) -> String {
        switch kind {
        case "mcp": return n == 1 ? "MCP server" : "MCP servers"
        case "skill": return n == 1 ? "skill" : "skills"
        case "agent": return n == 1 ? "agent" : "agents"
        case "command": return n == 1 ? "command" : "commands"
        default: return kind
        }
    }

    /// ~/Documents/Aloud → Aloud; keeps the last two parts of deeper paths.
    private func short(_ p: String) -> String {
        if p == "~" { return "Home folder" }
        let parts = p.split(separator: "/")
        return parts.count <= 2 ? String(parts.last ?? Substring(p)) : parts.suffix(2).joined(separator: "/")
    }

    private func money(_ v: Double?) -> String {
        guard let v else { return "–" }
        if v >= 10_000 { return String(format: "$%.1fk", v / 1000) }
        return "$" + Burn.count(Int(v.rounded()))
    }

    private func pct(_ v: Double?, _ tot: Double) -> String {
        let p = (v ?? 0) / tot * 100
        return p < 1 ? "<1%" : "\(Int(p.rounded()))%"
    }
}
