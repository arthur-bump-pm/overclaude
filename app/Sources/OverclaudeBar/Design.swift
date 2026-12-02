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
    static let faint = Color(hex: 0x7F8693)   // 3.7:1 on white, still quieter than muted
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

    /// Numbered robot characters extend the illustrated crew for larger fleets.
    private static func robot(_ c: OverclaudeCore.Character, _ mood: Mood, monochrome: Bool = false) -> NSImage? {
        guard let number = c.robotNumber else { return nil }
        let key = "\(c.rawValue)-\(mood.rawValue)-\(monochrome)"
        if let cached = cache[key] { return cached }
        let img = NSImage(size: NSSize(width: 64, height: 64), flipped: true) { _ in
            let ink = monochrome ? NSColor.black : NSColor(DS.main(c))
            ink.setFill()
            NSBezierPath(roundedRect: NSRect(x: 7, y: 13, width: 50, height: 44), xRadius: 9, yRadius: 9).fill()
            NSBezierPath(rect: NSRect(x: 30, y: 6, width: 4, height: 9)).fill()
            NSBezierPath(ovalIn: NSRect(x: 27, y: 2, width: 10, height: 10)).fill()
            NSColor.white.setFill()
            for x in [18, 39] {
                let h = mood == .sleepy ? 2 : mood == .worried ? 11 : 8
                NSBezierPath(ovalIn: NSRect(x: x, y: 22, width: 8, height: h)).fill()
            }
            let label = NSAttributedString(string: String(number), attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .bold), .foregroundColor: NSColor.white
            ])
            label.draw(at: NSPoint(x: (64 - label.size().width) / 2, y: 36))
            return true
        }
        cache[key] = img
        return img
    }

    static func face(_ c: OverclaudeCore.Character, _ m: Mood) -> NSImage? { robot(c, m) ?? image("face-\(c.rawValue)-\(m.rawValue)") }
    static func crew(_ c: OverclaudeCore.Character, _ m: Mood) -> NSImage? { robot(c, m) ?? image("crew-\(c.rawValue)-\(m.rawValue)") }
    static func silhouette(_ c: OverclaudeCore.Character) -> NSImage? { robot(c, .happy, monochrome: true) ?? image("sil-\(c.rawValue)") }
    static func glyph(_ c: OverclaudeCore.Character) -> NSImage? { robot(c, .happy) ?? image("glyph-\(c.rawValue)") }

    private static var masks: [OverclaudeCore.Character: CGImage] = [:]
    /// The menu bar glyph as a mask: the drawing's dark parts are the shape, its light
    /// parts (eyes, mouth, headband…) are holes, so any colour can fill it.
    static func glyphMask(_ c: OverclaudeCore.Character) -> CGImage? {
        if let m = masks[c] { return m }
        guard let img = silhouette(c) else { return nil }
        let px = 96
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: px * 4, bitsPerPixel: 32),
              let d = rep.bitmapData else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        img.draw(in: NSRect(x: 0, y: 0, width: px, height: px))
        NSGraphicsContext.restoreGraphicsState()
        for i in 0..<(px * px) {
            let p = d + i * 4
            let a = Double(p[3]) / 255
            guard a > 0 else { continue }
            let light = min(1, (Double(p[0]) + Double(p[1]) + Double(p[2])) / 3 / 255 / a)
            p[0] = 0; p[1] = 0; p[2] = 0; p[3] = UInt8((a * (1 - light) * 255).rounded())
        }
        guard let cg = rep.cgImage else { return nil }
        masks[c] = cg
        return cg
    }
}

struct Face: View {
    let character: OverclaudeCore.Character
    let mood: Mood
    var size: CGFloat = 34
    /// Moves on its own (breathes, fidgets or dozes, by mood). Only for the one big
    /// face on screen; small faces move only when pointed at or when they change.
    var live = false

    var body: some View {
        ZStack {
            Circle().fill(DS.tint(character))
            if let img = Art.face(character, mood) {
                Image(nsImage: img).resizable().interpolation(.high).scaledToFit()
                    .drawingGroup()
                    .characterIdle(mood, on: live)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .characterReact(key: "\(character.rawValue)-\(mood.rawValue)")
        .accessibilityLabel("\(character.displayName), \(mood.rawValue)")
    }
}

// MARK: - character motion

/// How a character moves. All of it is whole-figure motion (the art is one drawing per
/// mood): a happy one breathes, a worried one fidgets now and then, a sleepy one sways.
/// Pointing at one makes it hop; a new mood or a new character pops in. Nothing moves
/// with Reduce motion on or in a rendered image.
extension View {
    func characterIdle(_ mood: Mood, on: Bool) -> some View { modifier(CharacterIdle(mood: mood, on: on)) }
    func characterReact(key: String) -> some View { modifier(CharacterReact(key: key)) }
}

private struct CharacterIdle: ViewModifier {
    let mood: Mood
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.motionOff) private var off

    enum Fidget: CaseIterable { case rest, left, right, settle }

    @ViewBuilder func body(content: Content) -> some View {
        if !on || reduce || off || CommandLine.arguments.contains("--still-characters") {
            content
        } else {
            switch mood {
            case .happy:
                // Breathing: a slow rise and fall from the feet.
                content.phaseAnimator([false, true]) { v, up in
                    v.scaleEffect(x: up ? 1.015 : 1, y: up ? 1.04 : 1, anchor: .bottom)
                } animation: { _ in .easeInOut(duration: 1.7) }
            case .worried:
                // A quick glance left and right every few seconds.
                content.phaseAnimator(Fidget.allCases) { v, f in
                    v.rotationEffect(.degrees(f == .left ? -4 : f == .right ? 3.5 : f == .settle ? -1 : 0), anchor: .bottom)
                        .offset(x: f == .left ? -1 : f == .right ? 1 : 0)
                } animation: { f in
                    f == .left ? .easeOut(duration: 0.16).delay(2.6) : .spring(response: 0.22, dampingFraction: 0.6)
                }
            case .sleepy:
                // Dozing: a slow sway.
                content.phaseAnimator([false, true]) { v, s in
                    v.rotationEffect(.degrees(s ? 3 : -3), anchor: .bottom).offset(y: s ? 1 : 0)
                } animation: { _ in .easeInOut(duration: 2.6) }
            }
        }
    }
}

private struct CharacterReact: ViewModifier {
    let key: String
    @State private var hops = 0
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.motionOff) private var off

    struct Pose { var y: CGFloat = 0; var sx: CGFloat = 1; var sy: CGFloat = 1 }

    @ViewBuilder func body(content: Content) -> some View {
        if reduce || off {
            content
        } else {
            content
                // A hop: crouch, jump, land with a little squash.
                .keyframeAnimator(initialValue: Pose(), trigger: hops) { v, p in
                    v.scaleEffect(x: p.sx, y: p.sy, anchor: .bottom).offset(y: p.y)
                } keyframes: { _ in
                    KeyframeTrack(\.y) {
                        CubicKeyframe(0, duration: 0.07)
                        CubicKeyframe(-5, duration: 0.14)
                        CubicKeyframe(0, duration: 0.13)
                        SpringKeyframe(0, duration: 0.2)
                    }
                    KeyframeTrack(\.sy) {
                        CubicKeyframe(0.9, duration: 0.07)
                        CubicKeyframe(1.06, duration: 0.14)
                        CubicKeyframe(0.94, duration: 0.13)
                        SpringKeyframe(1, duration: 0.2)
                    }
                    KeyframeTrack(\.sx) {
                        CubicKeyframe(1.08, duration: 0.07)
                        CubicKeyframe(0.96, duration: 0.14)
                        CubicKeyframe(1.05, duration: 0.13)
                        SpringKeyframe(1, duration: 0.2)
                    }
                }
                // A pop when the mood or the character changes.
                .keyframeAnimator(initialValue: CGFloat(1), trigger: key) { v, s in
                    v.scaleEffect(s)
                } keyframes: { _ in
                    KeyframeTrack {
                        CubicKeyframe(0.82, duration: 0.08)
                        SpringKeyframe(1, duration: 0.45, spring: .bouncy)
                    }
                }
                .onHover { h in
                    if h && !hover { hops += 1 }
                    hover = h
                }
        }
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
