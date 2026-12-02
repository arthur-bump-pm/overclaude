import Foundation

/// Stored as a string so older character preferences continue to decode.
public struct Character: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    private init(_ name: String) { rawValue = name }
    public static let kapi = Self("kapi"), pip = Self("pip"), nibbi = Self("nibbi")
    public static let lulu = Self("lulu"), puck = Self("puck"), mochi = Self("mochi"), nova = Self("nova")
    public static let builtIns: [Self] = [.kapi, .pip, .nibbi, .lulu, .puck, .mochi, .nova]
    public init?(rawValue: String) {
        self.init(rawValue)
        guard Self.builtIns.contains(self) || robotNumber != nil else { return nil }
    }

    public var robotNumber: Int? {
        guard rawValue.hasPrefix("robot-"), let n = Int(rawValue.dropFirst(6)), n > 0,
              rawValue == "robot-\(n)" else { return nil }
        return n
    }
    static func robot(_ n: Int) -> Self { Self("robot-\(n)") }
    public var displayName: String {
        robotNumber.map { "Robot \($0)" } ?? rawValue.capitalized
    }

    /// Body colour, darker ink, and the light tint behind a face.
    public var colorHex: (main: UInt32, ink: UInt32, tint: UInt32) {
        switch self {
        case .kapi: return (0xF29A2E, 0x9A520A, 0xFDE8CC)
        case .pip: return (0xF26B7C, 0xB3263C, 0xFDDDE2)
        case .nibbi: return (0x1FB5A8, 0x0B6F67, 0xD5F3EF)
        case .lulu: return (0xB89CF7, 0x6A45C9, 0xEBE3FD)
        case .nova: return (0x80BC4B, 0x365826, 0xEBF6DC)
        case .mochi: return (0x4099DB, 0x205885, 0xDAEEFF)
        case .puck: return (0x232B3A, 0x232B3A, 0xDFE4EC)
        default:
            let colors: [UInt32] = [0x639837, 0xCB679D, 0x477AC5, 0xAB6449, 0x8874BF, 0x358E90]
            let main = colors[((robotNumber ?? 1) - 1) % colors.count]
            return (main, (main >> 1) & 0x7F7F7F, ((main >> 2) & 0x3F3F3F) + 0xC0C0C0)
        }
    }
}

public enum Mood: String, Sendable {
    case happy, worried, sleepy
}

public enum Crew {
    public static func assign(aliases: [String], codexAliases: [String], grokAliases: [String] = [], saved: [String: Character]) -> [String: Character] {
        let codex = codexAliases.sorted { ($0 == "codex" ? 0 : 1, $0) < ($1 == "codex" ? 0 : 1, $1) }
        let grok = grokAliases.sorted()
        let accounts = aliases + codex + grok
        var result: [String: Character] = [:]
        var used = Set<Character>()
        for alias in accounts {
            if let choice = saved[alias], used.insert(choice).inserted { result[alias] = choice }
        }
        // Reserve assignments for accounts missing from a partial refresh.
        for (alias, choice) in saved where !accounts.contains(alias) { used.insert(choice) }
        if let first = codex.first, result[first] == nil, used.insert(.puck).inserted {
            result[first] = .puck
        }
        if let first = grok.first, result[first] == nil, used.insert(.nova).inserted {
            result[first] = .nova
        }
        var nextRobot = 1
        for alias in accounts where result[alias] == nil {
            let character: Character
            if let available = Character.builtIns.first(where: { $0 != .nova && !used.contains($0) }) {
                character = available
            } else {
                while used.contains(.robot(nextRobot)) { nextRobot += 1 }
                character = .robot(nextRobot)
                nextRobot += 1
            }
            result[alias] = character
            used.insert(character)
        }
        return result
    }
}
