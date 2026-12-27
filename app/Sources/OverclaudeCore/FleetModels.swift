import Foundation

/// A date that `swap-guard fleet status` writes in any of its three shapes:
/// ISO 8601 with microseconds and `+00:00`, plain `...Z`, or epoch seconds.
public struct FlexDate: Decodable, Equatable, Hashable, Sendable {
    public let date: Date

    public init(_ date: Date) { self.date = date }

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Double.self) {
            date = Date(timeIntervalSince1970: n)
            return
        }
        let s = try c.decode(String.self)
        guard let d = FlexDate.parse(s) else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "unreadable date \(s)")
        }
        date = d
    }

    /// Parses `2026-12-02T09:00:00.893555+00:00`, `2026-12-03T21:44:07Z` and friends.
    public static func parse(_ raw: String) -> Date? {
        var s = raw.trimmingCharacters(in: .whitespaces)
        // ISO8601DateFormatter takes at most millisecond fractions: trim longer ones.
        if let dot = s.firstIndex(of: ".") {
            let afterDot = s.index(after: dot)
            var end = afterDot
            while end < s.endIndex, s[end].isNumber { end = s.index(after: end) }
            let digits = s[afterDot..<end]
            if digits.count > 3 {
                s.replaceSubrange(afterDot..<end, with: digits.prefix(3))
            }
        }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: s) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)
    }
}

/// Decodes a value but turns a type mismatch into nil, so one odd field never
/// drops a whole Mac or account.
@propertyWrapper
public struct Lenient<T: Decodable & Sendable>: Decodable, Sendable {
    public var wrappedValue: T?
    public init(wrappedValue: T?) { self.wrappedValue = wrappedValue }
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        wrappedValue = c.decodeNil() ? nil : (try? c.decode(T.self))
    }
}

extension KeyedDecodingContainer {
    public func decode<T>(_ type: Lenient<T>.Type, forKey key: Key) throws -> Lenient<T> {
        try decodeIfPresent(type, forKey: key) ?? Lenient(wrappedValue: nil)
    }
}

public struct UsageWindow: Decodable, Sendable, Equatable {
    @Lenient public var pct: Double?
    @Lenient public var resetsAt: FlexDate?
    @Lenient public var projectedExhaustionAt: FlexDate?
    @Lenient public var willLastToReset: Bool?
    @Lenient public var aheadOfPace: Bool?
    @Lenient public var expectedPct: Double?
    /// Hours of use left at the pace an account burns while in use (fleet outlook).
    @Lenient public var hoursLeft: Double?

    public init(pct: Double?, resetsAt: Date? = nil, projectedExhaustionAt: Date? = nil, willLastToReset: Bool? = nil, hoursLeft: Double? = nil) {
        self.pct = pct
        self.hoursLeft = hoursLeft
        self.resetsAt = resetsAt.map(FlexDate.init)
        self.projectedExhaustionAt = projectedExhaustionAt.map(FlexDate.init)
        self.willLastToReset = willLastToReset
    }

    public static func == (a: UsageWindow, b: UsageWindow) -> Bool {
        a.pct == b.pct && a.resetsAt == b.resetsAt && a.willLastToReset == b.willLastToReset
            && a.projectedExhaustionAt == b.projectedExhaustionAt && a.hoursLeft == b.hoursLeft
    }
}

/// How `fleet status` worked out when accounts run out: "fleet" (the whole fleet's
/// pace over the last 3 days, with instant swap's moves) or "linear" (cswap's own
/// straight line, until there is enough history).
public struct Outlook: Decodable, Sendable {
    @Lenient public var method: String?
    /// % of one account-week the whole fleet uses an hour.
    @Lenient public var fleetPerHour: Double?
    /// % an hour while an account is in use.
    @Lenient public var inUsePerHour: Double?
    @Lenient public var historyHours: Double?
    /// When a Mac would have no account with room left (nil: not in the next 7 days).
    @Lenient public var lastsUntil: FlexDate?

    public init(method: String? = "fleet", fleetPerHour: Double? = nil, inUsePerHour: Double? = nil, lastsUntil: Date? = nil) {
        self.method = method
        self.fleetPerHour = fleetPerHour
        self.inUsePerHour = inUsePerHour
        self.lastsUntil = lastsUntil.map(FlexDate.init)
    }

    public var isFleet: Bool { method == "fleet" }
}

public struct CodexWindow: Decodable, Sendable {
    @Lenient public var pct: Double?
    @Lenient public var resetsAt: FlexDate?
    @Lenient public var label: String?
}

/// Whether an account is at its limit: Codex names the reason ("rate_limit_reached"),
/// a plain true/false is read too.
public struct LimitMark: Decodable, Sendable, Equatable {
    public let reached: Bool
    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let b = try? c.decode(Bool.self) { reached = b } else { reached = !(try c.decode(String.self)).isEmpty }
    }
}

/// One Mac's sign-in to a Codex account (`fleet status`'s codexOn).
public struct CodexSeat: Decodable, Sendable, Equatable {
    /// The Mac's fleet name (MacStatus.name), and the Codex folder's name there.
    public let mac: String
    @Lenient public var profile: String?
    /// New Codex sessions on that Mac use this account.
    @Lenient public var active: Bool?
    /// Its last session's last write, when there was one in the last day.
    @Lenient public var usedAt: FlexDate?

    public init(mac: String, profile: String?, active: Bool?, usedAt: Date?) {
        self.mac = mac; self.profile = profile; self.active = active; self.usedAt = usedAt.map(FlexDate.init)
    }

    public static func == (a: CodexSeat, b: CodexSeat) -> Bool {
        a.mac == b.mac && a.profile == b.profile && a.active == b.active && a.usedAt == b.usedAt
    }
}

/// One naming rule for Codex accounts everywhere: the primary account shows its set
/// name (or "codex", the CLI's own default), a named profile shows as "codex-<name>".
public enum CodexDisplayName {
    /// The primary account's name when none is set: the Codex CLI's default.
    public static let fallback = "codex"

    /// "codex-work" stays; "codex-codex-team" (a profile already named codex-…) reads "codex-team".
    public static func namedAlias(_ alias: String) -> String {
        alias.hasPrefix("codex-codex-") ? String(alias.dropFirst("codex-".count)) : alias
    }

    /// The primary account's name.
    public static func primary(_ defaults: UserDefaults = .standard) -> String {
        let set = defaults.string(forKey: "primaryCodexDisplayName")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return set.isEmpty ? fallback : set
    }

    /// A Codex account alias ("codex", "codex-work") as shown.
    public static func forAlias(_ alias: String, defaults: UserDefaults = .standard) -> String {
        alias == "codex" ? primary(defaults) : namedAlias(alias)
    }

    /// A Codex profile name from the logs ("primary", "work") as shown.
    public static func forProfile(_ name: String, defaults: UserDefaults = .standard) -> String {
        name == "primary" ? primary(defaults) : namedAlias("codex-" + name)
    }
}

/// Two cswap slots can share an email (a personal plan and a Team org; cswap keys a
/// slot on email + organization), so an account is its email and organization. When
/// either side was read without its organization (an older kit), the email decides.
public enum AccountKey {
    public static func same(_ e1: String?, _ o1: String?, _ e2: String?, _ o2: String?) -> Bool {
        guard let e1, let e2, e1.lowercased() == e2.lowercased() else { return false }
        guard let o1, let o2 else { return true }
        return o1 == o2
    }

    /// An alert key part: the email, and the organization when there is one (a
    /// personal slot, or one read without it, keeps the key it always had).
    public static func key(_ email: String, _ org: String?) -> String {
        let o = org ?? ""
        return email.lowercased() + (o.isEmpty ? "" : "|" + o)
    }
}

/// One account (limits are per account), or Codex (`kind == "codex"`).
public struct UsageEntry: Decodable, Sendable, Identifiable {
    public var id: String { alias }
    public let alias: String
    @Lenient public var email: String?
    /// cswap's organization for the slot ("" for a personal plan; nil when not read).
    @Lenient public var organizationUuid: String?
    @Lenient public var kind: String?
    @Lenient public var sevenDay: UsageWindow?
    @Lenient public var fable: UsageWindow?
    @Lenient public var usageAgeSeconds: Double?
    @Lenient public var room: Double?
    @Lenient public var activeOn: [String]?
    /// Macs whose reading of this account is really another account's (a switch over
    /// SSH that never reached the keychain there).
    @Lenient public var suspectOn: [String]?
    @Lenient public var best: Bool?
    @Lenient public var windows: [CodexWindow]?
    @Lenient public var limitReached: LimitMark?
    /// Codex: the Macs signed in to it (nil from a swap-guard before 1.20.4).
    @Lenient public var codexOn: [CodexSeat]?
    /// The last reset coupon or Fable reset of the running week (Claude), read off its
    /// week %: Claude does not say how many coupons are left.
    @Lenient public var earlyReset: EarlyReset?
    /// Reset coupons not used yet (Codex says how many).
    @Lenient public var resetCoupons: ResetCoupons?

    public struct EarlyReset: Decodable, Sendable {
        @Lenient public var at: FlexDate?
        /// The week % before it, and the points it gave back.
        @Lenient public var from: Double?
        @Lenient public var back: Double?
        /// "coupon" (the whole week) or "fable" (its Fable part).
        @Lenient public var kind: String?
        public var isCoupon: Bool { kind == "coupon" }
    }
    public struct ResetCoupons: Decodable, Sendable {
        @Lenient public var left: Int?
        /// The first one to expire.
        @Lenient public var expiresAt: FlexDate?
    }

    /// When a coupon emptied the running week: its even pace starts over there.
    public var couponAt: Date? { earlyReset?.isCoupon == true ? earlyReset?.at?.date : nil }

    /// "Reset coupon used today 10:53 (+100%)", nil when there was none this week.
    public func earlyResetText(now: Date) -> String? {
        guard let e = earlyReset, let at = e.at?.date else { return nil }
        let back = e.back.map { " (+\(Fmt.int($0.rounded()))%)" } ?? ""
        return (e.isCoupon ? "Reset coupon used " : "Fable reset ") + Fmt.when(at, now: now) + back
    }

    /// "1 reset coupon left, until Sat 14:07", nil when none is left or it is not known.
    public func couponsLeftText(now: Date) -> String? {
        guard let c = resetCoupons, let n = c.left, n > 0, (c.expiresAt?.date ?? .distantFuture) > now else { return nil }
        return "\(Fmt.count(n, "reset coupon")) left" + (c.expiresAt.map { ", until \(Fmt.when($0.date, now: now))" } ?? "")
    }

    public var displayName: String {
        guard isCodex else { return alias }
        return CodexDisplayName.forAlias(alias)
    }

    @Lenient public var plan: String?
    /// "name · plan", or just the name when the plan isn't known: one rule everywhere.
    public var title: String {
        (plan ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? displayName : "\(displayName) · \(planLabel)"
    }

    public var planLabel: String {
        guard let value = plan?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return "Plan unknown" }
        let tier = value.lowercased().replacingOccurrences(of: #"^(default_)?claude_"#, with: "", options: .regularExpression)
        switch tier {
        case "max_5x": return "Max 5×"
        case "max_20x": return "Max 20×"
        case "prolite": return "Pro Lite"
        case "plus","pro","free","ultra","max","business","enterprise","team","edu","go":
            return tier.capitalized
        case "teams": return "Teams"
        default: return value
        }
    }

    /// Its own service says it is at a limit, whatever the percentage reads.
    public var atLimit: Bool { limitReached?.reached == true }

    /// The % used of the window that counts: the week, or Codex's and Grok's fullest one.
    public var usedPct: Double? { usesWindows ? codexWindow?.pct : sevenDay?.pct }

    /// The account's other limit (Fable; Codex's 5-hour window), with its short name.
    public var otherLimit: (label: String, pct: Double)? {
        guard usesWindows else { return fable?.pct.map { ("Fable", $0) } }
        let bind = codexWindow
        guard let o = (windows ?? []).first(where: { $0.label != bind?.label }), let p = o.pct else { return nil }
        return (Self.windowName(o.label), p)
    }

    /// "Week", "5h": a window's label as shown.
    public static func windowName(_ label: String?) -> String {
        guard let label, let c = label.first else { return "Limit" }
        return c.isNumber ? label : label.capitalized
    }

    /// How old its reading is now.
    public func readAge(now: Date, checkedAt: Date?) -> Double? {
        usageAgeSeconds.map { $0 + (checkedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0) }
    }

    public var isCodex: Bool { kind == "codex" }
    public var isGrok: Bool { kind == "grok" }
    public var usesWindows: Bool { isCodex || isGrok }

    /// For Codex, the window that binds (the fullest one).
    public var codexWindow: CodexWindow? {
        (windows ?? []).max { ($0.pct ?? 0) < ($1.pct ?? 0) }
    }

    public var resetsAt: Date? {
        usesWindows ? codexWindow?.resetsAt?.date : sevenDay?.resetsAt?.date
    }

    /// The short label beside an account's one meter, the same on every row:
    /// Claude shows its Fable limit; Codex/Grok show their other window ("5h 12%"),
    /// or the binding window's name when there is only one ("Week").
    public var sideLabel: String {
        if let o = otherLimit { return "\(o.label) \(Fmt.int(o.pct.rounded()))%" }
        return usesWindows ? codexWindow?.label.map(Self.windowName) ?? "" : ""
    }

    /// The percentage the side label shows, for its colour (nil: a plain name).
    public var sidePct: Double? { otherLimit?.pct }

    /// Grok readings are recorded snapshots; their age grows between fleet polls.
    public func grokFreshness(now: Date, checkedAt: Date?) -> String {
        let elapsed = checkedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0
        let reading = usageAgeSeconds.map { "Recorded · read \(Fmt.age($0 + elapsed)) ago" } ?? "Recorded · read time unknown"
        let resetPassed = (windows ?? []).contains { $0.resetsAt.map { $0.date <= now } ?? false }
        return reading + (resetPassed ? " · refresh after reset" : "")
    }
}

public struct MacAccount: Decodable, Sendable {
    @Lenient public var email: String?
    @Lenient public var organizationUuid: String?
    @Lenient public var alias: String?
    @Lenient public var number: Int?
    @Lenient public var active: Bool?
    @Lenient public var status: String?
    @Lenient public var loginExpiresAt: FlexDate?
    @Lenient public var sevenDay: UsageWindow?
    @Lenient public var source: String?

    public var name: String { alias ?? email.map { String($0.split(separator: "@").first ?? "") } ?? "?" }

    /// This slot is that account (email and organization; see AccountKey).
    public func isAccount(_ u: UsageEntry) -> Bool { AccountKey.same(email, organizationUuid, u.email, u.organizationUuid) }
}

public struct SessionInfo: Decodable, Sendable, Identifiable {
    public var id: String { sessionId ?? "\(cwd ?? "?")|\(status ?? "")" }
    @Lenient public var sessionId: String?
    @Lenient public var cwd: String?
    /// The session's name (from /rename, Claude Code's title, or the first message).
    @Lenient public var name: String?
    @Lenient public var status: String?
    @Lenient public var ctxPct: Double?

    /// What to call the session: its name, else its folder.
    public var label: String {
        if let n = name?.trimmingCharacters(in: .whitespaces), !n.isEmpty { return n }
        return folder
    }

    public var isBusy: Bool { status == "busy" }
    public var folder: String {
        guard let cwd, !cwd.isEmpty else { return "?" }
        if cwd == "~" { return "~" }
        return String(cwd.split(separator: "/").last ?? Substring(cwd))
    }
}

public struct Deferred: Decodable, Sendable {
    @Lenient public var reason: String?
    @Lenient public var busySessions: Int?
    @Lenient public var to: String?
    @Lenient public var since: FlexDate?
}

public struct CodexRecentSession: Decodable, Sendable {
    public let profile: String
    public let file: String
    public let updatedAt: Double
}

public struct CodexProfile: Decodable, Sendable {
    public let name: String
    public let selected: Bool
}

public struct MacStatus: Decodable, Sendable, Identifiable {
    public var id: String { name }
    /// "this Mac" for the Mac the status was read on; its real name is `macName`.
    public let name: String
    @Lenient public var macName: String?
    @Lenient public var `self`: Bool?
    @Lenient public var online: Bool?
    @Lenient public var kit: String?
    @Lenient public var sessions: Int?
    @Lenient public var busy: Int?
    @Lenient public var accounts: [MacAccount]?
    @Lenient public var codexProfiles: [CodexProfile]?
    @Lenient public var codexSessions: [CodexRecentSession]?
    @Lenient public var activeAlias: String?
    @Lenient public var source: String?
    @Lenient public var reportedAt: FlexDate?
    @Lenient public var dataAgeSec: Double?
    @Lenient public var autoThreshold: Double?
    @Lenient public var instantSwap: Bool?
    @Lenient public var deferred: Deferred?
    @Lenient public var sessionList: [SessionInfo]?
    @Lenient public var bestTarget: String?

    /// The name to show and to address it by (`fleet move <name>`).
    public var displayName: String { macName ?? (name == "this Mac" ? "this Mac" : name) }
    public var isThisMac: Bool { name == "this Mac" || (self.`self` ?? false) }
    /// What `swap-guard fleet move` takes: `local` for this Mac.
    public var moveTarget: String { isThisMac ? "local" : name }

    public var activeAccount: MacAccount? { (accounts ?? []).first { $0.active == true } }

    /// How old its data is now: `dataAgeSec` was worked out when the status was read
    /// (`checkedAt`), so the time since then is added (a failing refresh keeps showing it).
    public func dataAge(now: Date, checkedAt: Date?) -> Double? {
        dataAgeSec.map { $0 + (checkedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0) }
    }
}

public struct FleetStatus: Decodable, Sendable {
    @Lenient public var checkedAt: FlexDate?
    @Lenient public var schema: Int?
    @Lenient public var usage: [UsageEntry]?
    @Lenient public var macs: [MacStatus]?
    @Lenient public var outlook: Outlook?

    public var allMacs: [MacStatus] { macs ?? [] }
    public var accounts: [UsageEntry] { (usage ?? []).filter { !$0.usesWindows } }
    public var codex: [UsageEntry] { (usage ?? []).filter { $0.isCodex } }
    public var windowAccounts: [UsageEntry] { (usage ?? []).filter { $0.usesWindows } }
    public var thisMac: MacStatus? { allMacs.first { $0.isThisMac } }

    public func usage(alias: String) -> UsageEntry? { (usage ?? []).first { $0.alias == alias } }
    /// The account with that email (and organization, when given: two slots can share
    /// an email).
    public func usage(email: String, org: String? = nil) -> UsageEntry? {
        accounts.first { AccountKey.same($0.email, $0.organizationUuid, email, org) }
    }

    /// The account a Mac's slot holds.
    public func usage(of a: MacAccount) -> UsageEntry? {
        a.email.flatMap { usage(email: $0, org: a.organizationUuid) }
    }

    /// Macs currently on an account (by alias), from each Mac's own active account.
    public func macs(on alias: String) -> [MacStatus] {
        allMacs.filter { $0.online == true && $0.activeAlias == alias }
    }

    /// Macs whose work goes to an account now: the Claude account each is on, or the
    /// Codex account its new sessions use.
    public func macsUsing(_ u: UsageEntry) -> [MacStatus] {
        guard u.usesWindows else { return macs(on: u.alias) }
        return u.isCodex ? codexSeats(u).filter { $0.seat.active == true }.map(\.mac) : []
    }

    /// The Macs signed in to a Codex account, with how each uses it. An older swap-guard
    /// only sends folder names, so there the name decides.
    public func codexSeats(_ u: UsageEntry) -> [(mac: MacStatus, seat: CodexSeat)] {
        guard u.isCodex else { return [] }
        if let on = u.codexOn {
            return allMacs.flatMap { m in on.filter { $0.mac == m.name }.map { (m, $0) } }
        }
        let name = u.alias == "codex" ? "primary" : String(u.alias.dropFirst("codex-".count))
        return allMacs.compactMap { m in
            (m.codexProfiles ?? []).first { $0.name == name }.map {
                (m, CodexSeat(mac: m.name, profile: $0.name, active: $0.selected, usedAt: nil))
            }
        }
    }

    /// The Codex account new sessions on a Mac use.
    public func codexAccount(on m: MacStatus) -> UsageEntry? {
        codex.first { codexSeats($0).contains { $0.mac.id == m.id && $0.seat.active == true } }
    }

    public struct NoMacs: Error, CustomStringConvertible {
        public let detail: String
        public var description: String { detail.isEmpty ? "no Macs in the answer" : detail }
    }

    /// Every field is lenient, so an error answer ({"error":"fleet-status-failed"}) would
    /// decode as an empty fleet read just now: an answer without `macs` is an error.
    public static func decode(_ data: Data) throws -> FleetStatus {
        let s = try JSONDecoder().decode(FleetStatus.self, from: data)
        guard s.macs != nil else {
            let e = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            throw NoMacs(detail: e ?? "")
        }
        return s
    }
}
