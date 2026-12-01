import AppKit
import SwiftUI

/// One set of movements for the whole app: quick springs that settle without
/// bouncing, so the app feels responsive but calm. Everything here stands still
/// when macOS "Reduce motion" is on, and when a view is rendered to an image.
enum Motion {
    /// Taps, toggles, pills sliding, hover.
    static let snappy = Animation.spring(response: 0.3, dampingFraction: 0.86)
    /// Panels opening, sections arriving, rows expanding.
    static let soft = Animation.spring(response: 0.45, dampingFraction: 0.9)
    /// Bars filling and numbers rolling.
    static let fill = Animation.spring(response: 0.75, dampingFraction: 0.88)
    /// Hover tints.
    static let quick = Animation.easeOut(duration: 0.14)
}

private struct MotionOffKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// True when the view is drawn once to an image (no time passes, nothing appears).
    var motionOff: Bool {
        get { self[MotionOffKey.self] }
        set { self[MotionOffKey.self] = newValue }
    }
}

/// Run a change with an animation unless Reduce motion is on.
func animate(_ a: Animation = Motion.snappy, _ body: () -> Void) {
    if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { body() } else { withAnimation(a, body) }
}

// MARK: - buttons

/// Every button in the app: it gives a little under the finger, brightens a touch on
/// hover, and shows the pointing hand.
struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.96

    func makeBody(configuration: Configuration) -> some View {
        PressBody(configuration: configuration, scale: scale)
    }

    private struct PressBody: View {
        let configuration: Configuration
        let scale: CGFloat
        @State private var hover = false
        @Environment(\.accessibilityReduceMotion) private var reduce
        @Environment(\.isEnabled) private var enabled

        var body: some View {
            configuration.label
                .opacity(!enabled ? 0.55 : (hover ? 0.86 : 1))
                .scaleEffect(configuration.isPressed && !reduce ? scale : 1)
                .animation(Motion.snappy, value: configuration.isPressed)
                .animation(Motion.quick, value: hover)
                .pointingHand(enabled)
                .onHover { hover = $0 }
        }
    }
}

extension ButtonStyle where Self == PressStyle {
    static var press: PressStyle { PressStyle() }
}

/// macOS 15 and later: the system's own pointer style, which nothing can leave behind.
/// macOS 14: the cursor is set, never pushed, so a panel hidden mid-hover (no
/// onDisappear) can't leave a push without its pop.
private struct PointingHand: ViewModifier {
    let on: Bool
    @State private var inside = false

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content.pointerStyle(on ? .link : nil)
        } else {
            content
                .onHover { now in
                    if now && on { NSCursor.pointingHand.set() }
                    else if !now && inside { NSCursor.arrow.set() }
                    inside = now
                }
                .onDisappear { if inside { NSCursor.arrow.set(); inside = false } }
        }
    }
}

extension View {
    /// The pointing-hand cursor over something clickable.
    func pointingHand(_ on: Bool = true) -> some View { modifier(PointingHand(on: on)) }

    /// A card that rises slightly toward the pointer.
    func hoverLift(_ amount: CGFloat = 1.006) -> some View { modifier(HoverLift(amount: amount)) }

    /// A row that tints under the pointer.
    func hoverRow(radius: CGFloat = 8, inset: CGFloat = 6) -> some View { modifier(HoverRow(radius: radius, inset: inset)) }

    /// Fades and rises into place, a beat after the one before it.
    func arrive(_ index: Int) -> some View { modifier(Arrive(index: index)) }

    /// A soft sheen moving across, for placeholders while something loads.
    func shimmer() -> some View { modifier(Shimmer()) }
}

private struct HoverLift: ViewModifier {
    let amount: CGFloat
    @State private var hover = false
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            .scaleEffect(hover && !reduce ? amount : 1)
            .shadow(color: .black.opacity(hover ? 0.07 : 0), radius: hover ? 12 : 0, y: hover ? 5 : 0)
            .animation(Motion.snappy, value: hover)
            .onHover { hover = $0 }
    }
}

private struct HoverRow: ViewModifier {
    let radius: CGFloat
    let inset: CGFloat
    @State private var hover = false

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(DS.ink.opacity(hover ? 0.045 : 0))
                    .padding(.horizontal, -inset).padding(.vertical, -3)
            )
            .animation(Motion.quick, value: hover)
            .onHover { hover = $0 }
    }
}

private struct Arrive: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.motionOff) private var off

    func body(content: Content) -> some View {
        let still = reduce || off
        content
            .opacity(still || shown ? 1 : 0)
            .offset(y: still || shown ? 0 : 10)
            .onAppear {
                guard !still, !shown else { return }
                withAnimation(Motion.soft.delay(Double(min(index, 8)) * 0.045)) { shown = true }
            }
    }
}

private struct Shimmer: ViewModifier {
    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduce

    func body(content: Content) -> some View {
        content
            .overlay(
                GeometryReader { g in
                    LinearGradient(colors: [.clear, .white.opacity(0.7), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.45)
                        .offset(x: phase * g.size.width * 1.5)
                }
                .mask(content)
                .allowsHitTesting(false)
            )
            .onAppear {
                guard !reduce else { return }
                withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1.2 }
            }
    }
}

// MARK: - segmented control

/// A row of choices with a pill that slides to the one picked.
struct Segmented<T: Hashable>: View {
    enum Look { case dark, light }

    let options: [(value: T, label: String)]
    @Binding var selection: T
    var look: Look = .dark
    var height: CGFloat = 24
    var fontSize: CGFloat = 11.5
    var track: Color = .white
    var onChange: ((T) -> Void)? = nil
    @Namespace private var ns
    /// The choice under the pointer: a soft pill glides to it.
    @State private var hovered: Int? = nil

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                let on = o.value == selection
                Button {
                    guard !on else { return }
                    animate { selection = o.value }
                    onChange?(o.value)
                } label: {
                    Text(o.label).font(DS.font(fontSize, .bold)).lineLimit(1)
                        .padding(.horizontal, height >= 26 ? 14 : 11).frame(height: height)
                        .foregroundStyle(on ? (look == .dark ? Color.white : DS.ink) : DS.muted)
                        .foregroundStyle(!on && hovered == i ? DS.ink : (on ? (look == .dark ? Color.white : DS.ink) : DS.muted))
                        .background {
                            if !on && hovered == i {
                                Capsule().fill(DS.ink.opacity(0.06))
                                    .matchedGeometryEffect(id: "hover", in: ns)
                            }
                        }
                        .background {
                            if on {
                                Capsule()
                                    .fill(look == .dark ? DS.button : Color.white)
                                    .shadow(color: .black.opacity(look == .light ? 0.09 : 0), radius: 2, y: 1)
                                    .matchedGeometryEffect(id: "pill", in: ns)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(SegmentPress())
                .onHover { h in withAnimation(Motion.snappy) { hovered = h ? i : (hovered == i ? nil : hovered) } }
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(track))
    }
}

/// A segment gives a little under the finger; hover is drawn by the control itself.
private struct SegmentPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(Motion.snappy, value: configuration.isPressed)
            .pointingHand()
    }
}

// MARK: - refresh icon

/// The refresh arrow: it turns while a read is running.
struct SpinningIcon: View {
    let name: String
    let spinning: Bool
    var size: CGFloat = 11.5
    @State private var angle: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduce

    var body: some View {
        Image(systemName: name).font(.system(size: size, weight: .semibold))
            .rotationEffect(.degrees(angle))
            .onChange(of: spinning) { _, on in spin(on) }
            // Reduce motion switched on (or off) mid-spin: stop (or start) right away.
            .onChange(of: reduce) { _, _ in spin(spinning) }
            .onAppear { spin(spinning) }
    }

    private func spin(_ on: Bool) {
        if on && !reduce {
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { angle = 360 }
        } else if reduce {
            // A new transaction without animation replaces the endless one.
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { angle = 0 }
        } else {
            withAnimation(Motion.snappy) { angle = 0 }
        }
    }
}
