import Foundation

/// The menu bar panel's account list: one group per company, one short row per account.
/// It stays short as accounts are added: past `foldOver` accounts, the used-up ones that
/// no Mac is on fold into one line per company ("4 used up · first back Sat 00:00").
public enum PanelList {
    /// Up to this many accounts every one has its own row.
    public static let foldOver = 8
    /// A reading older than this is shown as old.
    public static let oldReading: Double = 30 * 60

    public struct Group: Identifiable, Sendable {
        public let id: String
        public let title: String
        public let total: Int
        public let withRoom: Int
        public let rows: [UsageEntry]
        /// Used up and out of the way, the first one back first. Empty: nothing folded.
        public let folded: [UsageEntry]
        /// When the first folded account is back.
        public var firstBack: Date? { folded.compactMap(\.resetsAt).min() }

        /// "3 of 4 have room", "all 4 have room", "none of 2 has room".
        public var roomText: String {
            if total == 1 { return withRoom == 1 ? "has room" : "no room" }
            if withRoom == 0 { return "none of \(total) has room" }
            return withRoom == total ? "all \(total) have room" : "\(withRoom) of \(total) \(withRoom == 1 ? "has" : "have") room"
        }
    }

    /// Room worth counting on: below the point where the bars turn red.
    public static func hasRoom(_ u: UsageEntry) -> Bool { !u.atLimit && (u.usedPct ?? 0) < 95 }

    /// Used up: at its limit, or at the point where the kit moves off an account.
    public static func usedUp(_ u: UsageEntry, fullAt: Double) -> Bool {
        u.atLimit || (u.usedPct ?? 0) >= min(fullAt, 100)
    }

    /// `open`: the groups (by id) whose folded accounts are shown.
    public static func groups(_ s: FleetStatus, fullAt: Double, open: Set<String> = []) -> [Group] {
        let all = Rules.sortedAccounts(s)
        let kinds: [(String, String, (UsageEntry) -> Bool)] = [
            ("claude", "Claude", { !$0.usesWindows }),
            ("codex", "Codex", { $0.isCodex }),
            ("grok", "Grok", { $0.isGrok }),
        ]
        return kinds.compactMap { id, title, mine in
            let list = all.filter(mine)
            guard !list.isEmpty else { return nil }
            let out = list.filter { usedUp($0, fullAt: fullAt) }
            let idle = out.filter { s.macsUsing($0).isEmpty }
                .sorted { ($0.resetsAt ?? .distantFuture) < ($1.resetsAt ?? .distantFuture) }
            // One used-up account takes as much space as the line that would hide it.
            let folds = all.count > foldOver && idle.count > 1
            let hidden = folds ? Set(idle.map(\.id)) : []
            let shown = list.filter { !hidden.contains($0.id) }
            return Group(id: id, title: title, total: list.count, withRoom: list.filter(hasRoom).count,
                         rows: folds && open.contains(id) ? shown + idle : shown, folded: folds ? idle : [])
        }
    }
}
