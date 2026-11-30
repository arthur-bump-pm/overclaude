import Foundation

/// The five characters. Accounts get one each; which one is a local setting
/// (account names never go in the repo).
public enum Character: String, CaseIterable, Codable, Sendable {
    case kapi, pip, nibbi, lulu, puck

    public var displayName: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    /// Body colour, darker ink, and the light tint behind a face.
    public var colorHex: (main: UInt32, ink: UInt32, tint: UInt32) {
        switch self {
        case .kapi: return (0xF29A2E, 0x9A520A, 0xFDE8CC)
        case .pip: return (0xF26B7C, 0xB3263C, 0xFDDDE2)
        case .nibbi: return (0x1FB5A8, 0x0B6F67, 0xD5F3EF)
        case .lulu: return (0xB89CF7, 0x6A45C9, 0xEBE3FD)
        case .puck: return (0x232B3A, 0x232B3A, 0xDFE4EC)
        }
    }
}

public enum Mood: String, Sendable {
    case happy, worried, sleepy
}

public enum Crew {
    /// The assignment: saved choices first, then the free characters in order.
    /// Codex accounts get Puck unless a choice says otherwise.
    public static func assign(aliases: [String], codexAliases: [String], saved: [String: Character]) -> [String: Character] {
        var out: [String: Character] = [:]
        var used = Set<Character>()
        for a in aliases + codexAliases {
            if let c = saved[a] { out[a] = c; used.insert(c) }
        }
        for a in codexAliases where out[a] == nil {
            out[a] = .puck
            used.insert(.puck)
        }
        var free = Character.allCases.filter { $0 != .puck && !used.contains($0) }
        for a in aliases where out[a] == nil {
            // More accounts than characters: reuse from the start.
            if free.isEmpty { free = Character.allCases.filter { $0 != .puck } }
            out[a] = free.removeFirst()
        }
        return out
    }
}
