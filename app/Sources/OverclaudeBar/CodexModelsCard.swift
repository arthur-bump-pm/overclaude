import OverclaudeCore
import SwiftUI

/// Which Codex models ran and exactly how much each used, on History and Burn. Tokens come
/// from Codex's own logs; the value is those tokens at OpenAI's list prices.
struct CodexModelsCard: View {
    let models: CodexModels
    let days: Int
    let width: CGFloat

    var body: some View {
        if models.tokens > 0 {
            DashCard(title: "Codex by model", sub: sub) {
                if models.rows.isEmpty {
                    EmptyLine(text: "The Macs haven't sent which models yet; they do from their next read.")
                } else {
                    RankTable(first: "Model", columns: columns, rows: rows, limit: max(models.rows.count, 1), bar: Space.wide(width) ? 90 : 0, dot: true)
                }
            }
        }
    }

    private var columns: [(String, CGFloat)] {
        Space.wide(width) ? [("New input", 70), ("Cached", 70), ("Output", 70), ("Tokens", 70), ("Share", 52), ("Value", 70)]
                          : [("Tokens", 70), ("Share", 52), ("Value", 70)]
    }

    private var rows: [RankRow] {
        let total = Double(max(models.tokens, 1))
        return models.rows.map { r in
            let u = r.use, fresh = max(0, u.input - u.cached), share = Double(u.tokens) / total
            let n = { (v: Int) in Burn.tokens(Double(v)) }
            let all = [(n(fresh), Double(fresh)), (n(u.cached), Double(u.cached)), (n(u.output), Double(u.output)),
                       (n(u.tokens), Double(u.tokens)), (HistoryText.pct(share), share), (u.usd.map { $0 < 100 ? Fmt.moneyFine($0) : Fmt.money($0) } ?? "no price", u.usd ?? -1)]
            let shown = Space.wide(width) ? all : Array(all.suffix(3))
            return RankRow(id: r.model, title: CodexModels.name(r.model), detail: "\(r.model) · \(Fmt.count(r.sessions.count, "session"))",
                           share: share, tint: DS.modelColor(r.model), values: shown.map(\.0), sortKeys: shown.map(\.1),
                           help: "\(r.model)\n\(fresh) new input, \(u.cached) cached input, \(u.output) output tokens")
        }
    }

    private var sub: String {
        var t = "Last \(days) days · \(Burn.tokens(Double(models.tokens))) tokens · \(Fmt.money(models.usd)) at OpenAI's list prices"
        let left = models.unpriced
        if !left.isEmpty {
            t += ", without \(left.map { CodexModels.name($0.model) }.joined(separator: ", ")) (no public price)"
        }
        if models.unsplit > 0 { t += " · \(Burn.tokens(Double(models.unsplit))) tokens came without a model" }
        return t
    }
}
