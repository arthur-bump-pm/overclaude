import AppKit
import OverclaudeCore
import SwiftUI

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: alpha)
    }
}

/// The Buddy look: white card, navy ink, soft grey rows, one warm accent per state.
enum DS {
    static let ink = Color(hex: 0x1D2330)
    static let muted = Color(hex: 0x646B78)
    static let faint = Color(hex: 0x9AA0AB)
    static let row = Color(hex: 0xF2F3F5)
    static let line = Color(hex: 0xE6E8EC)
    static let card = Color.white
    static let button = Color(hex: 0x222A38)
    static let good = Color(hex: 0x0B8A5E)
    static let warn = Color(hex: 0xC66A0A)
    static let bad = Color(hex: 0xE23A52)

    static func font(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    static func main(_ c: OverclaudeCore.Character) -> Color { Color(hex: c.colorHex.main) }
    static func ink(_ c: OverclaudeCore.Character) -> Color { Color(hex: c.colorHex.ink) }
    static func tint(_ c: OverclaudeCore.Character) -> Color { Color(hex: c.colorHex.tint) }
}

/// The character art (SVG, drawn by macOS).
enum Art {
    private static var cache: [String: NSImage] = [:]

    /// The art folder: Contents/Resources/Art in the app; SwiftPM's resource bundle
    /// next to the binary under `swift run`. Never Bundle.module, which traps when the
    /// build folder is gone.
    private static let folder: URL? = {
        var candidates: [URL] = []
        if let r = Bundle.main.resourceURL { candidates.append(r.appendingPathComponent("Art")) }
        let exeDir = Bundle.main.executableURL?.deletingLastPathComponent()
        for base in [Bundle.main.bundleURL, exeDir].compactMap({ $0 }) {
            candidates.append(base.appendingPathComponent("OverclaudeBar_OverclaudeBar.bundle/Art"))
            candidates.append(base.appendingPathComponent("OverclaudeBar_OverclaudeBar.bundle/Contents/Resources/Art"))
        }
        return candidates.first { FileManager.default.fileExists(atPath: $0.appendingPathComponent("sil-kapi.svg").path) }
    }()

    static func image(_ name: String) -> NSImage? {
        if let i = cache[name] { return i }
        guard let url = folder?.appendingPathComponent("\(name).svg"), let img = NSImage(contentsOf: url) else { return nil }
        cache[name] = img
        return img
    }

    static func face(_ c: OverclaudeCore.Character, _ m: Mood) -> NSImage? { image("face-\(c.rawValue)-\(m.rawValue)") }
    static func crew(_ c: OverclaudeCore.Character, _ m: Mood) -> NSImage? { image("crew-\(c.rawValue)-\(m.rawValue)") }
    static func silhouette(_ c: OverclaudeCore.Character) -> NSImage? { image("sil-\(c.rawValue)") }
}

struct Face: View {
    let character: OverclaudeCore.Character
    let mood: Mood
    var size: CGFloat = 34

    var body: some View {
        ZStack {
            Circle().fill(DS.tint(character))
            if let img = Art.face(character, mood) {
                Image(nsImage: img).resizable().interpolation(.high).scaledToFit()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityLabel("\(character.displayName), \(mood.rawValue)")
    }
}

/// A Mac tag: its name and one dot per session (filled = busy, ring = idle).
struct MacTag: View {
    let mac: MacStatus
    var selected = false
    var stale = false

    var body: some View {
        HStack(spacing: 5) {
            Text(mac.displayName).font(DS.font(11.5, .bold))
            let list = mac.sessionList ?? []
            if !list.isEmpty {
                HStack(spacing: 2.5) {
                    ForEach(Array(list.prefix(8).enumerated()), id: \.offset) { _, s in
                        Circle()
                            .strokeBorder(DS.ink.opacity(0.75), lineWidth: 1.2)
                            .background(Circle().fill(s.isBusy ? DS.ink.opacity(0.75) : .clear))
                            .frame(width: 6, height: 6)
                    }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 3.5)
        .background(Capsule().fill(selected ? DS.ink.opacity(0.12) : Color.white))
        .overlay(Capsule().strokeBorder(stale ? DS.bad.opacity(0.6) : DS.line, lineWidth: 1))
        .foregroundStyle(stale ? DS.bad : DS.ink)
        .opacity(mac.online == false ? 0.55 : 1)
    }
}
