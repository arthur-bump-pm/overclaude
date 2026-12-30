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
    @State private var metric: Metric = CommandLine.arguments.contains("--burn-cost") ? .cost : .tokens
    @State private var unifiedBy: UnifiedBy = .project
    @State private var moreFindings = false
    /// The week-by-week trend of what 1% of a week is: in dollars or in tokens.
    @State private var rateUnit: RateUnit = CommandLine.arguments.contains("--burn-rate-tokens") ? .tokens : .usd

    enum RateUnit: String, CaseIterable { case usd = "$", tokens = "Tokens" }
    /// The time chart: one bar per day of the read, or per hour of the last 24 hours.
    @State private var scale: Scale = CommandLine.arguments.contains("--burn-hours") ? .hours : .days
    enum Scale: String, CaseIterable { case days = "Days", hours = "Last 24h" }

    enum Metric: String, CaseIterable { case tokens = "Tokens", cost = "Cost" }
    enum UnifiedBy: String, CaseIterable { case project = "Project", model = "Model", account = "Account" }

    enum By: String, CaseIterable { case project = "Project", branch = "Branch", kind = "Kind of work", model = "Model", agent = "Agent", account = "Account" }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gutter) {
            toolbar
            if model.burnFailed {
                ReadFailed(title: "Couldn't read \(model.insightsDays) days of session logs",
                           detail: "The read came back without numbers. A Mac reading its logs for the first time can take several minutes; trying again picks up where it left off." + (model.burn.map { $0.days == model.insightsDays ? "" : " Below: the last \($0.days) days." } ?? "") + " If it keeps failing, this shows why in Terminal:",
                           retry: { model.loadBurn(force: true) },
                           back: model.burn.flatMap { old in old.days == model.insightsDays ? nil : ("Back to \(old.days) days", { model.insightsDays = old.days }) },
                           command: "swap-guard burn --days \(model.insightsDays)")
            }
            if let b = model.burn {
                VStack(alignment: .leading, spacing: Space.gutter) {
                // Tokens only when the logs carry them; else the Cost view is the one view.
                if metric == .tokens, let unified = b.unified {
                    unifiedDashboard(unified, b).arrive(0)
                } else {
                summary(b).arrive(0)
                timeline(b, .cost).arrive(1)
                codexCard(b).arrive(1)
                if let mix = b.byType { mixCard(mix, b).arrive(1) }
                percentCard(b).arrive(1)
                DashCard(title: "What to fix first", sub: "Claude habits to change, ordered by what could be avoided. Dollars are API-price equivalents, not money billed.") { findings(b) }.arrive(1)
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
                Footnote(text: "Tokens combine recorded input (including cached input) and output for Claude and Codex. In the Cost view, the top tiles cover Claude and Codex at API list prices; what to fix first, the sessions, the setup and the project, branch and other breakdowns are Claude only, because only Claude's logs record each call. Codex models reflect the most common model in each session. 1% of a week is measured from Claude week % readings and turns usage into weeks of one account. Each Claude call's account comes from the switch log on its Mac. Branches come from the log, or from the repo's git reflog for sessions that moved into it. Kind of work is read from the tools each call used and the words of your request. The time chart comes from History's hourly read of the same days, so its totals can differ a little from the tiles. Cache saved is what cache reads cost less than the input price, less what cache writes cost over it, at API prices: a measure of how well the cache works, not money saved on a plan.")
            } else if !model.burnFailed {
                loading
            }
        }
        .padding(Space.page(width))
        .onAppear { model.burnShown = true; model.loadBurn(); model.loadInsights() }
    }

    private var loading: some View {
        FirstLoad(width: width, title: "Reading the session logs on every Mac", since: model.burnSince,
                  macs: (model.status?.allMacs ?? []).map { ($0.displayName, false) })
    }

    // MARK: toolbar

    private var toolbar: some View {
        let b = model.burn
        // Pending only counts while a read runs (a snapshot left from a read that
        // stopped is just old numbers).
        let reading = model.loadingBurn
        let behind = (b?.macs ?? []).filter { $0.answered == false }
        let missing = behind.map { m in
            let from = m.readAt.map { "numbers from \(Fmt.age(model.now.timeIntervalSince1970 - $0)) ago" }
            // Pending: the read is still going there (the rest have answered).
            if m.pending == true && reading { return "\(m.name) still reading" + (from.map { " (\($0))" } ?? "") }
            return from.map { "\(m.name) shows \($0)" } ?? "\(m.name) is still reading its logs"
        }
        let stale = behind.contains { $0.pending != true || !reading }
        let age = b?.generatedAt.map { "read \(Fmt.age(model.now.timeIntervalSince1970 - $0)) ago" } ?? ""
        let note = b == nil ? "" : (missing.isEmpty ? "\(Fmt.count((b?.macs ?? []).count, "Mac")) · \(age)" : "\(missing.joined(separator: " · ")) · \(age)")
        return TabToolbar(leading: {
            HStack(spacing: 8) {
                PageTitle("Burn").padding(.trailing, 6)
                // The same dates control as History (both tabs read the same period).
                FilterDropdown(icon: "calendar", text: "Last \(model.insightsDays) days", width: 210) { _ in
                    FilterSection(text: "Read")
                    ForEach([7, 14, 30], id: \.self) { d in
                        FilterOption(text: "Last \(d) days", on: model.insightsDays == d) { model.insightsDays = d }
                    }
                }
                if b?.unified != nil {
                    Segmented(options: Metric.allCases.map { ($0, $0.rawValue) }, selection: $metric, height: 28, track: DS.card)
                }
            }
        }, note: note, warn: stale,
           reading: model.loadingBurn ? (b == nil || b?.days != model.insightsDays ? "Reading \(model.insightsDays) days" : "Refreshing") : nil,
           since: model.burnSince)
    }

    // MARK: summary

    private func unifiedDashboard(_ u: Burn.Unified, _ b: Burn) -> some View {
        let rows: [Burn.Unified.Row] = {
            switch unifiedBy {
            case .project: return u.byProject ?? []
            case .model: return u.byModel ?? []
            case .account: return u.byAccount ?? []
            }
        }()
        let total = (u.byProject ?? []).reduce(0) { $0 + ($1.tokens ?? 0) }
        let projects = u.byProject ?? []
        var projectParts: [Part] = projects.prefix(5).enumerated().map { i, row in
            Part(name: joined(short(row.name ?? "?"), row.source), share: (row.tokens ?? 0) / max(total, 1), color: DS.chartColor(i))
        }
        let restTokens = projects.dropFirst(5).reduce(0) { $0 + ($1.tokens ?? 0) }
        if restTokens > 0 { projectParts.append(Part(name: "Other", share: restTokens / max(total, 1), color: DS.chartOther)) }
        let unifiedRows: [RankRow] = rows.enumerated().map { (i: Int, row: Burn.Unified.Row) -> RankRow in
            let value: Double = row.tokens ?? 0
            let raw: String = row.name ?? "?"
            let name: String
            switch unifiedBy {
            case .project: name = short(raw)
            case .account: name = accountName(raw, codex: row.source == "Codex")
            case .model: name = CodexModels.name(raw)
            }
            let values: [String] = [pct(value, max(total, 1)), Burn.tokens(value)]
            // The bar shows the Share column: of the whole, not of the largest row.
            return RankRow(id: "u\(i)", title: name, detail: row.source ?? "", share: value / max(total, 1),
                           tint: unifiedBy == .model ? DS.modelColor(raw) : DS.chartColor(i), values: values, sortKeys: [value, value])
        }
        let sessions: [Burn.Unified.Session] = u.sessions ?? []
        let titles: [String: String] = Dictionary((model.insights?.claudeActivity ?? []).filter { !$0.title.isEmpty }.map { ($0.session, $0.title) },
                                                  uniquingKeysWith: { a, _ in a })
        let accountsAll = u.byAccount ?? []
        let claudeTok = accountsAll.filter { $0.source != "Codex" }.reduce(0) { $0 + ($1.tokens ?? 0) }
        let codexTok = accountsAll.filter { $0.source == "Codex" }.reduce(0) { $0 + ($1.tokens ?? 0) }
        let byAcct: [Part] = accountsAll.prefix(7).map { r in
            Part(name: accountName(r.name ?? "?", codex: r.source == "Codex"), share: (r.tokens ?? 0) / max(total, 1),
                 color: color(accountAlias(r.name ?? "?", codex: r.source == "Codex")))
        }
        let models = u.byModel ?? []
        let byModel: [Part] = models.prefix(5).enumerated().map { i, r in
            Part(name: CodexModels.name(r.name ?? "?"), share: (r.tokens ?? 0) / max(total, 1), color: DS.modelColor(r.name ?? ""))
        }
        let peak: Double = max(sessions.first?.tokens ?? 0, 1)
        let sessionRows: [RankRow] = sessions.enumerated().map { (i: Int, session: Burn.Unified.Session) -> RankRow in
            let value: Double = session.tokens ?? 0
            let codex: Bool = session.source == "Codex"
            let accounts: [String] = (session.accounts ?? []).map { codex ? CodexDisplayName.forProfile($0) : $0 }
            // The session's name where it has one (same as History and the cost view).
            let name = codex ? "" : (titles[session.session ?? ""] ?? "")
            return RankRow(id: "us\(i)", title: name.isEmpty ? short(session.project ?? "?") : name,
                           detail: joined(session.source, name.isEmpty ? nil : short(session.project ?? "?"), session.mac, Fmt.accounts(accounts)),
                           share: value / peak, tint: DS.button, values: [Burn.tokens(value)], sortKeys: [value], help: session.session ?? "")
        }
        return VStack(alignment: .leading, spacing: Space.gutter) {
            EqualRow(width: width, count: 4) {
                StatTile(label: "Tokens", value: Burn.tokens(total), sub: "Claude and Codex, cached input included")
                StatTile(label: "Claude", value: Burn.tokens(claudeTok), sub: "\(pct(claudeTok, max(total, 1))) of tokens")
                StatTile(label: "Codex", value: Burn.tokens(codexTok), sub: "\(pct(codexTok, max(total, 1))) of tokens")
                // `sessions` is only the top of the list: the count comes from every hour read.
                StatTile(label: "Sessions", value: sessionCount(b).map { Burn.count($0) } ?? "–", sub: "with recorded tokens")
            }
            DashCard(title: "Share of the usage", sub: "Of \(Burn.tokens(total)) tokens · click a bar to list it in full below") {
                VStack(alignment: .leading, spacing: Space.stack) {
                    if projectParts.isEmpty { emptyLine("No token usage recorded in this range.") }
                    else {
                        tokenBar("By project", .project, projectParts)
                        if !byAcct.isEmpty { tokenBar("By account", .account, byAcct) }
                        if !byModel.isEmpty { tokenBar("By model", .model, byModel) }
                    }
                }
            }
            timeline(b, .tokens)
            codexCard(b)
            percentCard(b)
            DashCard(title: "Where usage went", sub: "Tokens by provider and \(unifiedBy.rawValue.lowercased())") {
                Segmented(options: UnifiedBy.allCases.map { ($0, $0.rawValue) }, selection: $unifiedBy, height: 26, track: DS.row)
            } content: {
                if rows.isEmpty { emptyLine("Nothing recorded in this range.") } else {
                RankTable(first: unifiedBy.rawValue, columns: [("Share", 48), ("Tokens", 80)], rows: unifiedRows,
                          limit: unifiedBy == .account ? max(rows.count, 1) : 8, numbered: false, bar: Space.wide(width) ? 90 : 0, dot: true)
                }
            }
            DashCard(title: "Sessions by tokens", sub: "Recorded usage by session") {
                if sessionRows.isEmpty { emptyLine("No sessions in this range.") } else {
                RankTable(first: "Session", columns: [("Tokens", 80)], rows: sessionRows,
                          limit: 7, numbered: true, bar: Space.wide(width) ? 72 : 0)
                }
            }
        }
    }

    /// The parts that have something in them, joined with " · ".
    private func joined(_ parts: String?...) -> String {
        parts.compactMap { $0?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The one-line empty state, the same in every card.
    private func emptyLine(_ t: String) -> some View { EmptyLine(text: t) }

    /// The big number at the top of a summary, the same size in both views.
    static let headlineSize: CGFloat = 40

    /// The headline (weeks of one account), then where it went as split bars: by
    /// project and by account, and how much of it carried a context over 200k.
    private func summary(_ b: Burn) -> some View {
        let tot = max(b.totalUsd ?? 0, 0.01)
        let w = { (id: String) in (b.waste ?? []).first { $0.id == id } }
        let big = w("big-context")
        let bigShare = (big?.usd ?? 0) / tot
        let plans = planCost(b)
        // Codex value comes from History's read of the same days (priced per hour).
        let codexLoaded = model.insights?.days == b.days
        let codexRows = codexLoaded ? (model.insights?.codexActivity ?? []) : []
        let codexUsd = codexRows.reduce(0) { $0 + ($1.usd ?? 0) }
        let codexPriced = codexRows.filter { plans?.aliases.contains($0.alias) ?? false }.reduce(0) { $0 + ($1.usd ?? 0) }
        let claudeUsd = b.totalUsd ?? 0
        // Claude's value as a part of one account's week, kept short for the tile.
        let cw = b.weekShare(claudeUsd)?.replacingOccurrences(of: " weeks of one account", with: " wk")
        let tiles = EqualRow(width: width, count: 4) {
            // Until History's read of the same days is in, the total is Claude's alone.
            StatTile(label: codexLoaded ? "API value" : "API value · so far", value: money(claudeUsd + codexUsd),
                     sub: !codexLoaded ? "Claude only" + (cw.map { " (\($0))" } ?? "") + " · Codex still loading"
                        : "Claude \(money(claudeUsd))" + (cw.map { " \($0)" } ?? "") + " · Codex \(money(codexUsd)) at list prices",
                     valueColor: codexLoaded ? DS.ink : DS.muted)
            StatTile(label: "Your plans", value: plans.map { money($0.usd) } ?? "–",
                     sub: plans.map { $0.text + ($0.unpriced.isEmpty ? "" : " · \($0.unpriced.joined(separator: ", ")) not priced") } ?? "plan not known")
            StatTile(label: "Value per $1", value: plans.map { "\(Int(((claudeUsd + codexPriced) / max($0.usd, 1)).rounded()))×" } ?? "–",
                     sub: "API value ÷ what the priced plans cost")
            StatTile(label: "Over 200k context", value: pct(big?.usd, tot),
                     sub: "Claude calls · \(money(big?.usd)) of the API value", valueColor: bigShare > 0.3 ? DS.warn : DS.ink)
        }
        let bars = VStack(alignment: .leading, spacing: Space.stack) {
            splitBar("By project", .project, parts(b.byProject ?? [], tot: tot, name: { short($0.name ?? "?") }, color: { i, _ in DS.chartColor(i) }))
            splitBar("By account", .account, parts(b.byAccount ?? [], tot: tot, name: { accountName($0.name ?? "?", codex: false) }, color: { _, r in color(r.name ?? "") }))
            splitBar("By model", .model, parts(b.byModel ?? [], tot: tot, name: { Fmt.model($0.name) }, color: { _, r in DS.modelColor(r.name ?? "") }))
        }
        return VStack(alignment: .leading, spacing: Space.gutter) {
            tiles
            DashCard(title: "Share of Claude usage", sub: "Of \(money(b.totalUsd))" + (b.weekShare(b.totalUsd).map { " (\($0))" } ?? "") + " · click a bar to list it in full below") { bars }
        }
    }

    /// What every account's plan costs for the read's days, priced the way
    /// `swap-guard spend` prices them: a per-slot price in plans.json wins, then the
    /// plan's list price (Claude Max with no size counts as Max 5×), pro-rated by
    /// 12 months over 364 days. Plans without a price we know are named, not guessed.
    private func planCost(_ b: Burn) -> (usd: Double, text: String, aliases: Set<String>, unpriced: [String])? {
        // Monthly list prices (3 Dec 2026): Claude Pro, Max (5×), Ultra (was Max 20×);
        // ChatGPT Plus, Pro Lite (Pro 5×), Pro (20×).
        let claude: [String: Double] = ["Pro": 20, "Max": 100, "Max 5×": 100, "Max 20×": 200, "Ultra": 200]
        let codex: [String: Double] = ["Plus": 20, "Pro Lite": 100, "Pro": 200]
        let grok: [String: Double] = ["Premium": 30]  // the owner's price for Grok Premium
        let overrides: [String: Double] = {
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude-swap-backup/plans.json")
            guard let d = try? Data(contentsOf: url), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [:] }
            return o.compactMapValues { ($0 as? NSNumber)?.doubleValue ?? Double(($0 as? String) ?? "") }
        }()
        var total = 0.0, aliases = Set<String>(), unpriced: [String] = []
        var byProvider: [String: Double] = [:]
        // This Mac's accounts first: plans.json is keyed by this Mac's slot numbers.
        let macs = model.status?.allMacs ?? []
        let macAccounts = (macs.filter(\.isThisMac) + macs.filter { !$0.isThisMac }).flatMap { $0.accounts ?? [] }
        for u in model.status?.usage ?? [] {
            let acct = u.isCodex || u.isGrok ? nil : macAccounts.first { $0.alias == u.alias }
            if let st = acct?.status, st == "disabled" || st == "api_key" { continue }
            let label = u.isCodex ? "Codex \(u.planLabel)" : u.isGrok ? "Grok \(u.planLabel)" : u.planLabel
            let slot = acct?.number
            let price = slot.flatMap { overrides[String($0)] } ?? (u.isGrok ? grok : (u.isCodex ? codex : claude))[u.planLabel]
            guard let price, price > 0 else { unpriced.append(label); continue }
            total += price; aliases.insert(u.alias)
            byProvider[u.isCodex ? "ChatGPT" : u.isGrok ? "Grok" : "Claude", default: 0] += price
        }
        guard total > 0 else { return nil }
        let k = Double(b.days) * 12 / 364
        let text = byProvider.sorted { $0.value > $1.value }.map { "\($0.key) \(Burn.money($0.value * k))" }.joined(separator: " · ")
        return (total * Double(b.days) * 12 / 364, text, aliases, unpriced)
    }

    private struct Part { let name: String; let share: Double; let color: Color }

    /// The first five rows and "Other", as shares of the total.
    private func parts(_ rows: [Burn.Row], tot: Double, name: (Burn.Row) -> String, color: (Int, Burn.Row) -> Color) -> [Part] {
        let top = rows.prefix(5)
        var out = top.enumerated().map { Part(name: name($1), share: ($1.usd ?? 0) / tot, color: color($0, $1)) }
        let rest = 1 - out.reduce(0) { $0 + $1.share }
        if rest > 0.005 { out.append(Part(name: "Other", share: rest, color: DS.chartOther)) }
        return out
    }

    private func splitBar(_ label: String, _ target: By, _ parts: [Part]) -> some View {
        Button { animate(Motion.soft) { by = target } } label: { splitBarBody(label, selected: by == target, parts).contentShape(Rectangle()) }
            .buttonStyle(.plain).help("List every \(target.rawValue.lowercased()) below")
    }

    private func tokenBar(_ label: String, _ target: UnifiedBy, _ parts: [Part]) -> some View {
        Button { animate(Motion.soft) { unifiedBy = target } } label: {
            splitBarBody(label, selected: unifiedBy == target, parts).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("List every \(target.rawValue.lowercased()) below")
    }

    private func splitBarBody(_ label: String, selected: Bool, _ parts: [Part]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                GroupLabel(text: label)
                if selected { Text("· listed below").font(DS.font(10, .bold)).foregroundStyle(DS.faint) }
            }
            GeometryReader { g in
                HStack(spacing: 2) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, p in
                        Rectangle().fill(p.color).frame(width: max(2, (g.size.width - CGFloat(parts.count - 1) * 2) * p.share))
                            .help("\(p.name) \(sharePct(p.share))")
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
                        Text(sharePct(p.share)).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).monospacedDigit()
                    }
                }
            }
        }
    }

    // MARK: over time

    /// API value (by model) or tokens (by provider) per day of the read, or per hour of
    /// the last 24 hours, from History's read of the same days.
    private func timeline(_ b: Burn, _ metric: UsageTimeline.Metric) -> some View {
        let ins = model.insights.flatMap { $0.days == b.days ? $0 : nil }
        let hourly = scale == .hours
        let t = ins.map { UsageTimeline($0, metric: metric, hourly: hourly, now: model.now) }
        let fmt: (Double) -> String = metric == .cost ? { Fmt.money($0) } : { Burn.tokens($0) }
        let what = metric == .cost ? "API value" : "Tokens"
        let per = hourly ? "per hour, last 24 hours" : "per day, last \(b.days) days"
        let sub: String = {
            guard let t, t.total > 0 else { return "\(what) \(per)" }
            let n = Double(max(1, hourly ? 24 : b.days))
            let peak = t.peak.map { c in (hourly ? HistoryText.clock(c.date) : Fmt.day(c.date)) + " " + fmt(c.values.values.reduce(0, +)) }
            return "\(what) \(per) · \(fmt(t.total / n)) a\(hourly ? "n hour" : " day") on average" + (peak.map { " · busiest \($0)" } ?? "")
        }()
        return DashCard(title: metric == .cost ? "API value over time" : "Tokens over time", sub: sub) {
            Segmented(options: Scale.allCases.map { ($0, $0.rawValue) }, selection: $scale, height: 26, track: DS.row)
        } content: {
            if let t, !t.keys.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    DayStack(columns: t.columns.map { DayStack.Column(date: $0.date, values: $0.values) }, keys: t.keys, domain: t.domain,
                             color: metric == .cost ? { DS.modelColor($0, among: t.keys) } : { $0 == "codex" ? DS.modelColor("codex") : DS.chartColor(0) },
                             name: { metric == .cost ? CodexModels.name($0, among: t.keys) : $0 == "claude" ? "Claude" : "Codex" },
                             value: fmt, height: 200, picked: [], range: nil, onRange: { _ in }, unit: hourly ? .hour : .day, formatAxis: true, lines: true)
                    if metric == .cost, t.unsplitUsd >= 0.5 {
                        Text("\(Fmt.money(t.unsplitUsd)) came from a Mac on an older kit that doesn't split it by model; it shows as Other.")
                            .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
                    }
                }
            } else if ins == nil {
                EmptyLine(text: model.loadingInsights ? "Reading the hours of the last \(b.days) days…" : "Open History once to read the hours of the last \(b.days) days.")
            } else {
                EmptyLine(text: hourly ? "Nothing recorded in the last 24 hours." : "Nothing recorded in this range.")
            }
        }
    }

    private func sessionCount(_ b: Burn) -> Int? {
        guard let ins = model.insights, ins.days == b.days else { return nil }
        return Set((ins.claudeActivity ?? []).filter { ($0.tokens ?? 0) > 0 }.map { "c" + $0.session }
            + (ins.codexActivity ?? []).filter { $0.tokens > 0 }.map { "x" + $0.session }).count
    }

    @ViewBuilder private func codexCard(_ b: Burn) -> some View {
        if let ins = model.insights, ins.days == b.days { CodexModelsCard(models: CodexModels(ins), days: b.days, width: width) }
    }

    // MARK: what it is made of

    /// The cheap-to-dear ramp of the four kinds of tokens (one ink, lighter to darker), so
    /// it never borrows a model's colour.
    private static let typeShade: [(String, Double)] = [("Cache read", 0.3), ("Input", 0.5), ("Cache write", 0.72), ("Output", 1)]
    private func typeParts(_ s: Burn.Split) -> [Part] {
        let tot = max(s.total, 1e-9)
        return zip(Self.typeShade, [s.cacheRead, s.input, s.cacheWrite, s.output]).compactMap { k, v in
            v > 0 ? Part(name: k.0, share: v / tot, color: DS.ink.opacity(k.1)) : nil
        }
    }

    /// Claude's API value and tokens by type: how much of the input came from the cache,
    /// what that saved, the price of a million tokens, fast mode; then each model.
    private func mixCard(_ mix: Burn.Mix, _ b: Burn) -> some View {
        let missing = mix.missing(from: (b.macs ?? []).map(\.name))
        let rows: [RankRow] = (mix.byModel ?? []).filter { $0.totalTokens > 0 }.enumerated().map { i, m in
            let name = m.model ?? "other"
            return RankRow(id: "mx\(i)", title: Fmt.model(name), detail: "\(Burn.count(m.calls ?? 0)) calls · \(Burn.tokens(m.totalTokens)) tokens",
                           share: m.totalUsd / max(mix.usd.total, 1e-9), tint: DS.modelColor(name),
                           values: [m.usdPerMillion.map { Fmt.moneyFine($0) } ?? "–",
                                    m.tokens?.cacheHit.map { sharePct($0) } ?? "–",
                                    m.totalUsd > 0 ? money(m.totalUsd) : "no price"],
                           sortKeys: [m.usdPerMillion ?? 0, m.tokens?.cacheHit ?? 0, m.totalUsd],
                           help: m.fastUsd.map { $0 > 0 ? "Fast mode \(money($0)), \(money(m.fastPremiumUsd)) over standard speed" : "" } ?? "")
        }
        let net = mix.cacheNetUsd
        return DashCard(title: "What the API value is made of",
                        sub: "Claude's tokens by type and what each cost at API prices"
                            + (mix.unpricedTokens > 0 ? " · \(Burn.tokens(mix.unpricedTokens)) tokens of models without a price left out" : "")
                            + (missing.isEmpty ? "" : " · without \(missing.joined(separator: ", ")) (older kit or a saved read)")) {
            VStack(alignment: .leading, spacing: Space.stack) {
                EqualRow(width: width, count: 4) {
                    StatTile(label: "Cache hit", value: mix.cacheHit.map { sharePct($0) } ?? "–",
                             sub: "of input tokens read from the cache")
                    StatTile(label: "Less than with no cache", value: money(max(net, 0)),
                             sub: "reads \(money(mix.cacheSavedUsd)) under the input price, writes \(money(mix.cacheWriteExtraUsd)) over it (API prices)")
                    StatTile(label: "Per 1M tokens", value: mix.usdPerMillion.map { Fmt.moneyFine($0) } ?? "–",
                             sub: "API value per million tokens, cache included")
                    if mix.fastUsd > 0 {
                        StatTile(label: "Fast mode", value: money(mix.fastPremiumUsd),
                                 sub: "extra over standard speed, of \(money(mix.fastUsd)) in fast calls", valueColor: DS.warn)
                    } else {
                        StatTile(label: "Output", value: sharePct(mix.usd.output / max(mix.usd.total, 1e-9)),
                                 sub: "of the API value, from \(sharePct(mix.tokens.output / max(mix.tokens.total, 1e-9))) of the tokens")
                    }
                }
                splitBarBody("API value by type", selected: false, typeParts(mix.usd))
                splitBarBody("Tokens by type", selected: false, typeParts(mix.tokens))
                if !rows.isEmpty {
                    RankTable(first: "Model", columns: [("Per 1M", 64), ("Cache hit", 66), ("API value", 76)], rows: rows,
                              limit: max(rows.count, 1), numbered: false, bar: Space.wide(width) ? 90 : 0, dot: true)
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
        return VStack(alignment: .leading, spacing: Space.gutter) {
            if list.isEmpty { Text("Nothing stands out.").font(DS.font(12, .medium)).foregroundStyle(DS.muted) }
            let rows = stride(from: 0, to: priced.count, by: cols).map { Array(priced[$0..<min($0 + cols, priced.count)]) }
            VStack(spacing: Space.gutter) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                    HStack(alignment: .top, spacing: Space.gutter) {
                        ForEach(r) { f in findingCard(f, tot: tot, b: b) }
                        ForEach(0..<(cols - r.count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !seen.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    GroupLabel(text: "Also worth a look")
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Space.gutter, alignment: .top), count: cols == 1 ? 1 : 2),
                              alignment: .leading, spacing: 10) {
                        ForEach(Array(seen.prefix(moreFindings ? 12 : 4))) { f in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Image(systemName: icon(f.id)).font(.system(size: 11, weight: .semibold)).foregroundStyle(DS.faint).frame(width: 16)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(f.title).font(DS.font(12, .bold)).lineLimit(1)
                                    Text(f.advice + (f.usd.map { u in " API value affected: \(money(u))" + (b.weekShare(u, model: f.id == "fable" ? "fable" : nil).map { " (\($0))" } ?? "") + "." } ?? "")).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).lineLimit(3)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    if seen.count > 4 {
                        Button { animate(Motion.soft) { moreFindings.toggle() } } label: {
                            Text(moreFindings ? "Show fewer" : "Show \(min(seen.count, 12) - 4) more")
                                .font(DS.font(11.5, .bold)).foregroundStyle(DS.muted).frame(height: 26).contentShape(Rectangle())
                        }
                        .buttonStyle(.press)
                    }
                }
            }
        }
    }

    /// One habit: what to change first, then the API value it touched, and the part
    /// that could be avoided as the headline (a share for Fable, which is a choice).
    private func findingCard(_ f: Burn.Finding, tot: Double, b: Burn) -> some View {
        let share = min(1, (f.usd ?? 0) / tot)
        let saving = f.avoidable.map { min(1, $0 / tot) }
        let hot = (saving ?? 0) >= 0.05 || (f.shareOnly && share >= 0.25)
        let tint = hot ? DS.warn : DS.muted
        let head: (String, String) = f.avoidable.map { (money($0), f.estimate ? "could be avoided (estimate)" : "could be avoided") }
            ?? (f.shareOnly ? (pct(f.usd, tot), "of the API value") : (money(f.usd), "API value affected"))
        // The headline as a part of one account's week (Fable's by Fable's own rate).
        let ofWeek = f.avoidable.flatMap { b.weekShare($0) } ?? (f.shareOnly ? b.weekShare(f.usd, model: f.id == "fable" ? "fable" : nil) : b.weekShare(f.usd))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: icon(f.id)).font(.system(size: 13, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 30, height: 30).background(Circle().fill(tint.opacity(0.12)))
                Spacer(minLength: 4)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(head.0).font(DS.font(20, .heavy)).foregroundStyle(hot ? DS.warn : DS.ink).monospacedDigit()
                    Text(head.1).font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                    if let ofWeek { Text(ofWeek).font(DS.font(10.5, .semibold)).foregroundStyle(DS.faint).lineLimit(1) }
                }
            }
            Text(f.title).font(DS.font(12.5, .bold)).fixedSize(horizontal: false, vertical: true)
            if f.avoidable != nil || f.shareOnly {
                // The calls it touched, as a bar of all Claude API value.
                VStack(alignment: .leading, spacing: 4) {
                    ZStack(alignment: .leading) {
                        Capsule().fill(DS.row)
                        GeometryReader { g in
                            Capsule().fill(DS.muted.opacity(0.35)).frame(width: max(4, g.size.width * share))
                            if let saving { Capsule().fill(tint.opacity(0.9)).frame(width: max(4, g.size.width * saving)) }
                        }
                    }
                    .frame(height: 6)
                    Text("API value affected: \(money(f.usd)) · \(pct(f.usd, tot)) of all")
                        .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                }
            }
            Text(f.advice).font(DS.font(11, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(Space.stack)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardChrome(fill: DS.canvas, radius: DS.radiusInner)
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
        case .branch: src = (b.byBranch ?? []).map { ($0.branch ?? "?", joined(short($0.project ?? ""), Burn.whereText($0.where, limit: 2)), $0) }
        case .account: src = (b.byAccount ?? []).map { (accountName($0.name ?? "?", codex: false), "", $0) }
        case .kind: src = (b.byKind ?? []).map { (Fmt.model($0.name), "", $0) }
        case .model: src = (b.byModel ?? []).map { (Fmt.model($0.name), "", $0) }
        case .agent: src = (b.byAgent ?? []).map { (($0.name ?? "?") == "main" ? "Main sessions" : ($0.name ?? "?"), "", $0) }
        }
        let tint: (Int, String) -> Color = { i, n in
            self.by == .account ? self.color(src[i].2.name ?? n)
                : self.by == .model ? DS.modelColor(src[i].2.name ?? n)
                : (i < DS.chart.count ? DS.chartColor(i) : DS.chartOther)
        }
        let wks = b.week?.usdPerPct != nil
        let wideT = Space.inner(width) >= 980
        // Built step by step: one long expression is too much for older type checkers.
        var cols: [(String, CGFloat)] = []
        if wideT { cols.append(("Calls", 70)); cols.append(("Avg context", 80)) }
        if wks { cols.append(("Of a week", 72)) }
        cols.append(("Share", 48)); cols.append(("Usage", 72))
        let tableRows: [RankRow] = src.enumerated().map { (i: Int, x: (String, String, Burn.Row)) -> RankRow in
            let r: Burn.Row = x.2
            var vals: [String] = []
            var keys: [Double] = []
            if wideT {
                vals.append(Burn.count(r.calls ?? 0)); vals.append(Burn.tokens(r.avgCtx ?? 0))
                keys.append(Double(r.calls ?? 0)); keys.append(r.avgCtx ?? 0)
            }
            if wks {
                // A model's row by that model's own rate, when it is measured.
                let perPct = (by == .model ? r.name.flatMap { b.week?.rate($0)?.usdPerPct } : nil) ?? b.week?.usdPerPct
                vals.append(ofWeek(r.usd, perPct))
                keys.append(r.usd ?? 0)
            }
            vals.append(pct(r.usd, tot)); vals.append(money(r.usd))
            keys.append(r.usd ?? 0); keys.append(r.usd ?? 0)
            // The bar shows the Share column: of the whole, not of the largest row.
            let share: Double = (r.usd ?? 0) / tot
            return RankRow(id: "\(by.rawValue)\(i)", title: x.0, detail: x.1, share: share,
                           tint: tint(i, x.0), values: vals, sortKeys: keys, help: x.1)
        }
        let table = RankTable(first: by.rawValue, columns: cols, rows: tableRows,
                              limit: by == .account ? max(src.count, 1) : 8, numbered: false, bar: Space.wide(width) ? 90 : 0, dot: true)
        let slices: [(String, Double, Color)] = {
            var out = src.prefix(6).enumerated().map { i, x in (x.0, x.2.usd ?? 0, tint(i, x.0)) }
            let rest = (b.totalUsd ?? 0) - out.reduce(0) { $0 + $1.1 }
            if rest > tot * 0.005 { out.append(("Other", rest, DS.chartOther)) }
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
                Text((src.first?.0 ?? "").split(separator: "/").last.map(String.init) ?? "")
                    .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted)
                    .lineLimit(2).multilineTextAlignment(.center).frame(maxWidth: 104)
            }
            .help(src.first.map { "\($0.0): \(pct($0.2.usd, tot)) of Claude usage" } ?? "")
        }
        .frame(width: 190, height: 190)
        return Group {
            if src.isEmpty {
                emptyLine("Nothing recorded in this range.")
            } else if Space.wide(width) {
                HStack(alignment: .top, spacing: Space.gutter * 2) { donut.padding(.top, Space.pad); table }
            } else {
                VStack(alignment: .center, spacing: Space.stack) { donut; table }
            }
        }
        .id(by)
        .animation(Motion.soft, value: by)
    }

    // MARK: sessions

    private func sessions(_ b: Burn) -> some View {
        let list = b.sessions ?? []
        let top = max(list.first?.usd ?? 1, 0.01)
        // Session names (your /rename title, else Claude Code's) from the History read.
        let titles: [String: String] = Dictionary((model.insights?.claudeActivity ?? []).filter { !$0.title.isEmpty }.map { ($0.session, $0.title) },
                                                  uniquingKeysWith: { a, _ in a })
        if list.isEmpty { return AnyView(emptyLine("No Claude sessions in this range.")) }
        return AnyView(RankTable(first: "Session", columns: [("Peak", 54), ("Usage", 70)],
                         rows: list.enumerated().map { i, s in
                             let peak = s.maxCtx ?? 0
                             let al = s.accounts ?? []
                             let accts = Fmt.accounts(al)
                             let name = titles[s.session ?? ""] ?? ""
                             return RankRow(id: "s\(i)", title: name.isEmpty ? short(s.project ?? "?") : name,
                                            detail: joined(name.isEmpty ? nil : short(s.project ?? "?"), s.mac, accts, Fmt.count(s.compactions ?? 0, "compaction")),
                                            share: (s.usd ?? 0) / top, tint: DS.button,
                                            values: [Burn.tokens(peak), money(s.usd)],
                                            valueColors: [peak > 400_000 ? DS.warn : nil, nil],
                                            sortKeys: [peak, s.usd ?? 0],
                                            help: "\(s.session ?? "") · \(Burn.count(s.edits ?? 0)) edits · \(Burn.count(s.calls ?? 0)) calls")
                         }, limit: 7, numbered: true, bar: Space.wide(width) ? 72 : 0))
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
                            Text(fileLabel(f.path ?? "")).font(DS.font(12, .semibold)).lineLimit(1).truncationMode(.head)
                                .help(f.path ?? "")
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
                    FlowLayout(spacing: 6) {
                        ForEach(ac) { m in
                            Pill("\(m.name) \(m.autoCompact.flatMap { Double($0) }.map { Burn.tokens($0) } ?? (m.autoCompact ?? ""))")
                        }
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text("To fix:").font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                Text("swap-guard burn fix list").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(DS.muted)
                    .lineLimit(1).textSelection(.enabled)
                CopyButton(text: "swap-guard burn fix list")
            }
            .help("Then swap-guard burn fix apply, and swap-guard burn fix undo to put it back.")
        }
    }

    // MARK: helpers

    private func color(_ alias: String) -> Color { DS.main(model.character(alias)) }

    /// The key an account's colour goes by (Codex by its profile, not its shown name).
    private func accountAlias(_ name: String, codex: Bool) -> String {
        codex ? (name == "primary" ? "codex" : "codex-" + name) : name
    }

    private func accountName(_ name: String, codex: Bool) -> String {
        let alias = accountAlias(name, codex: codex)
        if let entry = model.status?.usage?.first(where: { $0.alias == alias && $0.isCodex == codex }) {
            return entry.displayName
        }
        return codex ? CodexDisplayName.forProfile(name) : name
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

    /// A setup file by name: Claude memory files say which file they are.
    private func fileLabel(_ p: String) -> String {
        if p.contains(".claude/projects/") { return "Claude memory · " + (p.split(separator: "/").last.map(String.init) ?? "") }
        return short(p)
    }

    /// ~/Documents/Aloud → Aloud; keeps the last two parts of deeper paths.
    private func short(_ p: String) -> String {
        if p == "~" { return "Home folder" }
        // Claude's own memory folders live under an encoded path (-Users-name/memory).
        if p.contains(".claude/projects/") { return "Claude memory" }
        let parts = p.split(separator: "/")
        return parts.count <= 2 ? String(parts.last ?? Substring(p)) : parts.suffix(2).joined(separator: "/")
    }

    /// A table cell: usage as a part of one account's week ("62%", "1.4 wk").
    private func ofWeek(_ usd: Double?, _ perPct: Double?) -> String {
        guard let usd, usd > 0, let perPct, perPct > 0 else { return "–" }
        let p = usd / perPct
        return p >= 99.5 ? String(format: "%.1f wk", p / 100) : p < 0.1 ? "<0.1%" : p < 10 ? String(format: "%.1f%%", p) : "\(Int(p.rounded()))%"
    }

    // MARK: what 1% of a week costs

    /// "$26", "$9.2"
    private func rateMoney(_ v: Double?) -> String {
        guard let v else { return "–" }
        if v == 0 { return "$0" }
        return v >= 10 ? "$\(Int(v.rounded()))" : String(format: "$%.1f", v)
    }
    /// "$25–28", "$8.0–10"
    private func rateRange(_ lo: Double?, _ hi: Double?) -> String? {
        guard let lo, let hi, hi.isFinite else { return nil }
        let h = rateMoney(hi)
        return rateMoney(lo) + "–" + h.dropFirst()
    }

    /// Per model: how much API value and how many tokens 1% of one account's week is,
    /// the separate Fable limit, and week by week whether 1% is still worth the same.
    @ViewBuilder
    private func percentCard(_ b: Burn) -> some View {
        if let w = b.week, w.byModel != nil || w.series != nil {
            let weeks = w.measuredWeeks
            DashCard(title: "What 1% of a week costs",
                     sub: "Per model, in API value and tokens · measured from week % readings and usage on every Mac") {
                if weeks.count >= 2 {
                    Segmented(options: RateUnit.allCases.map { ($0, $0.rawValue) }, selection: $rateUnit, height: 26, track: DS.row)
                }
            } content: {
                VStack(alignment: .leading, spacing: Space.stack) {
                    if let v = w.verdict, let t = v.text { verdictLine(v.state ?? "", t) }
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array((w.byModel ?? []).enumerated()), id: \.offset) { i, r in
                            if i > 0 { Divider().overlay(DS.line) }
                            rateRow(name: Fmt.model(r.model), color: DS.modelColor(r.model ?? ""), r, lead: nil)
                        }
                        if let f = w.fableLimit {
                            Divider().overlay(DS.line)
                            rateRow(name: "Fable limit", color: DS.modelColor("fable"), f, lead: "1% of the Fable limit")
                        }
                    }
                    if let t = w.takeaway {
                        Text(t).font(DS.font(12, .semibold)).foregroundStyle(DS.ink).fixedSize(horizontal: false, vertical: true)
                    }
                    if weeks.count >= 2 {
                        let fams = ["opus", "fable", "sonnet", "haiku"].filter { f in weeks.filter { $0.rate(f)?.measured == true }.count >= 2 }
                        EqualRow(width: width, count: max(fams.count, 1)) {
                            ForEach(fams, id: \.self) { f in trend(f, weeks) }
                        }
                    } else {
                        Text(weeks.count == 1
                             ? "Week by week: one week of readings so far (week of \(weekLabel(weeks[0]))). The trend shows from the second week."
                             : "Week by week: no week has enough readings yet. The trend shows once two weeks are measured.")
                            .font(DS.font(11, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    if let off = b.macs?.filter({ $0.answered == false }).map(\.name), !off.isEmpty {
                        Text("\(off.joined(separator: ", ")) didn't answer this read, so its newest usage is missing and these figures may read low.")
                            .font(DS.font(11, .semibold)).foregroundStyle(DS.warn).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("Measured from the week % readings and Claude usage on every Mac over the last \(b.days) days, in \(Int(w.windowHours ?? 3))-hour windows\(w.windows.map { " (\($0))" } ?? ""); the range is the middle 80% of 200 resamples. Tokens are context + output, as in the Tokens view; they do not move when a price is corrected. Weeks run Monday to Sunday, UTC.")
                        .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func verdictLine(_ state: String, _ text: String) -> some View {
        let (icon, tint): (String, Color) = state == "changed" ? ("arrow.left.arrow.right", DS.warn) : state == "same" ? ("equal", DS.good) : ("hourglass", DS.muted)
        return HStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(tint)
                .frame(width: 22, height: 22).background(Circle().fill(tint.opacity(0.12)))
            Text(text).font(DS.font(12.5, .bold)).foregroundStyle(state == "early" ? DS.muted : DS.ink).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func rateRow(name: String, color: Color, _ r: Burn.Rate, lead: String?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            HStack(spacing: 7) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(name).font(DS.font(12.5, .bold)).lineLimit(1)
            }
            .frame(width: 110, alignment: .leading)
            if r.measured == true, let usd = r.usdPerPct {
                Text("\(lead.map { $0 + " ≈ " } ?? "")\(rateMoney(usd)) of \(lead == nil ? "API value" : "Fable")")
                    .font(DS.font(12.5, .heavy)).monospacedDigit().lineLimit(1)
                if let t = r.tokensPerPct {
                    Text("≈ \(Burn.tokens(t)) tokens" + (r.outPerPct.map { " (≈ \(Burn.tokens($0)) output)" } ?? ""))
                        .font(DS.font(11.5, .medium)).foregroundStyle(DS.muted).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 6)
                if let range = rateRange(r.lo, r.hi) {
                    Text(range).font(DS.font(11, .medium)).foregroundStyle(DS.faint).monospacedDigit().lineLimit(1)
                        .help("80% of resamples fall in this range")
                }
            } else {
                Text(r.reason ?? "not enough use yet").font(DS.font(11.5, .medium)).foregroundStyle(DS.faint).lineLimit(1)
                Spacer(minLength: 6)
                if let u = r.usd, u > 0 {
                    Text("\(money(u)) used").font(DS.font(11, .medium)).foregroundStyle(DS.faint).monospacedDigit().lineLimit(1)
                }
            }
        }
        .padding(.vertical, 9)
    }

    private func weekLabel(_ p: Burn.WeekPoint) -> String {
        guard let d = p.date else { return p.weekStart ?? "?" }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_GB"); f.timeZone = TimeZone(identifier: "UTC"); f.dateFormat = "d MMM"
        return f.string(from: d)
    }

    /// One model's week-by-week rate with its range as a band, in $ or tokens.
    private func trend(_ fam: String, _ weeks: [Burn.WeekPoint]) -> some View {
        let tok = rateUnit == .tokens
        let pts: [(Date, Double, Double, Double)] = weeks.compactMap { p in
            guard let r = p.rate(fam), r.measured == true, let d = p.date else { return nil }
            let v = tok ? r.tokensPerPct : r.usdPerPct
            guard let v else { return nil }
            return (d, v, (tok ? r.tokensLo : r.lo) ?? v, (tok ? r.tokensHi : r.hi) ?? v)
        }
        let c = DS.modelColor(fam)
        let hi = (pts.map(\.3).max() ?? 1) * 1.15
        let fmt: (Double) -> String = { tok ? Burn.tokens($0) : rateMoney($0) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(c).frame(width: 8, height: 8)
                Text("\(Fmt.model(fam)) · 1% of a week, week by week").font(DS.font(11.5, .bold)).lineLimit(1)
                Spacer(minLength: 4)
                if let last = pts.last {
                    Text("Week of \(last.0.formatted(Date.FormatStyle(timeZone: TimeZone(identifier: "UTC")!).day().month(.abbreviated)))").font(DS.font(11, .medium)).foregroundStyle(DS.muted)
                    Text(fmt(last.1)).font(DS.font(11.5, .heavy))
                }
            }
            Chart {
                ForEach(Array(pts.enumerated()), id: \.offset) { _, p in
                    AreaMark(x: .value("week", p.0), yStart: .value("lo", p.2), yEnd: .value("hi", p.3))
                        .foregroundStyle(c.opacity(0.14))
                    LineMark(x: .value("week", p.0), y: .value("rate", p.1))
                        .foregroundStyle(c).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    PointMark(x: .value("week", p.0), y: .value("rate", p.1)).foregroundStyle(c).symbolSize(28)
                }
            }
            .chartYScale(domain: 0...max(hi, 0.001))
            // Half a week either side, so the first and last week labels fit.
            .chartXScale(domain: (pts.first?.0 ?? Date()).addingTimeInterval(-302_400)...(pts.last?.0 ?? Date()).addingTimeInterval(302_400))
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { v in
                AxisGridLine()
                AxisValueLabel { Text(v.as(Double.self).map(fmt) ?? "") }
            } }
            .chartXAxis { AxisMarks(values: pts.map(\.0)) { _ in AxisGridLine(); AxisValueLabel(format: .dateTime.day().month(.abbreviated)) } }
            .frame(height: 110)
        }
        .padding(Space.stack)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .cardChrome(fill: DS.canvas, radius: DS.radiusInner)
    }

    private func money(_ v: Double?) -> String { Fmt.money(v) }

    /// 0…1 as a percentage; under 1% reads "<1%".
    private func sharePct(_ f: Double) -> String { f < 0.01 ? "<1%" : "\(Int((f * 100).rounded()))%" }

    private func pct(_ v: Double?, _ tot: Double) -> String {
        let p = (v ?? 0) / tot * 100
        return p < 1 ? "<1%" : "\(Int(p.rounded()))%"
    }
}
