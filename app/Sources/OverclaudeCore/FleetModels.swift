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

    public init(pct: Double?, resetsAt: Date? = nil, projectedExhaustionAt: Date? = nil, willLastToReset: Bool? = nil) {
        self.pct = pct
        self.resetsAt = resetsAt.map(FlexDate.init)
        self.projectedExhaustionAt = projectedExhaustionAt.map(FlexDate.init)
        self.willLastToReset = willLastToReset
    }

    public static func == (a: UsageWindow, b: UsageWindow) -> Bool {
        a.pct == b.pct && a.resetsAt == b.resetsAt && a.willLastToReset == b.willLastToReset
    }
}

public struct CodexWindow: Decodable, Sendable {
    @Lenient public var pct: Double?
    @Lenient public var resetsAt: FlexDate?
    @Lenient public var label: String?
}

/// One account (limits are per account), or Codex (`kind == "codex"`).
public struct UsageEntry: Decodable, Sendable, Identifiable {
    public var id: String { alias }
    public let alias: String
    @Lenient public var email: String?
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
    @Lenient public var limitReached: Bool?

    public var isCodex: Bool { kind == "codex" }

    /// For Codex, the window that binds (the fullest one).
    public var codexWindow: CodexWindow? {
        (windows ?? []).max { ($0.pct ?? 0) < ($1.pct ?? 0) }
    }

    public var resetsAt: Date? {
        isCodex ? codexWindow?.resetsAt?.date : sevenDay?.resetsAt?.date
    }
}

public struct MacAccount: Decodable, Sendable {
    @Lenient public var email: String?
    @Lenient public var alias: String?
    @Lenient public var number: Int?
    @Lenient public var active: Bool?
    @Lenient public var status: String?
    @Lenient public var loginExpiresAt: FlexDate?
    @Lenient public var sevenDay: UsageWindow?
    @Lenient public var source: String?

    public var name: String { alias ?? email.map { String($0.split(separator: "@").first ?? "") } ?? "?" }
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
}

public struct FleetStatus: Decodable, Sendable {
    @Lenient public var checkedAt: FlexDate?
    @Lenient public var schema: Int?
    @Lenient public var usage: [UsageEntry]?
    @Lenient public var macs: [MacStatus]?

    public var allMacs: [MacStatus] { macs ?? [] }
    public var accounts: [UsageEntry] { (usage ?? []).filter { !$0.isCodex } }
    public var codex: [UsageEntry] { (usage ?? []).filter { $0.isCodex } }
    public var thisMac: MacStatus? { allMacs.first { $0.isThisMac } }

    public func usage(alias: String) -> UsageEntry? { (usage ?? []).first { $0.alias == alias } }
    public func usage(email: String) -> UsageEntry? {
        (usage ?? []).first { ($0.email ?? "").lowercased() == email.lowercased() }
    }

    /// Macs currently on an account (by alias), from each Mac's own active account.
    public func macs(on alias: String) -> [MacStatus] {
        allMacs.filter { $0.online == true && $0.activeAlias == alias }
    }

    public static func decode(_ data: Data) throws -> FleetStatus {
        try JSONDecoder().decode(FleetStatus.self, from: data)
    }
}
