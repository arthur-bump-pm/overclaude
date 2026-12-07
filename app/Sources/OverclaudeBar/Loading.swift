import AppKit
import SwiftUI

/// Loading, the same way on every tab:
/// - first read (nothing to show yet): placeholder cards in the page's own layout,
///   shimmering, with a status panel that counts the seconds and lists each Mac;
/// - a refresh or a new range (numbers already on screen): the numbers stay, dimmed
///   when they are for another range, under a thin moving bar and a timer in the
///   toolbar. Nothing ever jumps back to a blank page.

/// Seconds since `since`, ticking every tenth of a second ("4.2 s", then "1 min 05 s").
struct Elapsed: View {
    let since: Date?
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { t in
            Text(Self.text(since.map { t.date.timeIntervalSince($0) } ?? 0))
                .monospacedDigit().contentTransition(.numericText())
        }
    }
    static func text(_ s: Double) -> String {
        s < 60 ? String(format: "%.1f s", max(0, s)) : String(format: "%d min %02d s", Int(s) / 60, Int(s) % 60)
    }
}

/// A grey block standing in for text or a chart while loading.
struct Placeholder: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12
    var body: some View {
        RoundedRectangle(cornerRadius: min(6, height / 2), style: .continuous).fill(DS.row)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// The first read: a status panel (what is happening, for how long, each Mac's
/// state) above placeholder cards laid out like the real page.
struct FirstLoad: View {
    let width: CGFloat
    let title: String
    let since: Date?
    /// The Macs being read, and whether each has answered.
    let macs: [(name: String, done: Bool)]
    var tiles = 4

    var body: some View {
        VStack(alignment: .leading, spacing: Space.gutter) {
            DashCard(title: "") {
                HStack(alignment: .center, spacing: 16) {
                    PixelLoader()
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(DS.font(14, .heavy))
                        Text(macs.isEmpty ? "The first read of a Mac can take a few minutes; later ones reuse what it already read."
                             : "Asking \(macs.map { $0.name }.joined(separator: ", ")). The first read of a Mac can take a few minutes; later ones reuse what it already read.")
                            .font(DS.font(11.5, .medium)).foregroundStyle(DS.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Elapsed(since: since).font(DS.font(18, .heavy)).foregroundStyle(DS.ink)
                }
            }
            EqualRow(width: width, count: tiles) {
                ForEach(0..<tiles, id: \.self) { _ in
                    VStack(alignment: .leading, spacing: 10) {
                        Placeholder(width: 90, height: 9)
                        Placeholder(width: 120, height: 22)
                        Placeholder(width: 150, height: 9)
                    }
                    .padding(Space.pad).frame(maxWidth: .infinity, alignment: .leading)
                    .cardChrome()
                }
            }
            DashCard(title: "") {
                Placeholder(width: 180, height: 14)
                Placeholder(width: 260, height: 10)
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(0..<14, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(DS.row)
                            .frame(height: CGFloat([60, 90, 140, 110, 70, 95, 150, 170, 120, 80, 100, 130, 90, 60][i]))
                    }
                }
                .frame(height: 170, alignment: .bottom)
            }
            Pair(width: width) {
                DashCard(title: "") { ForEach(0..<6, id: \.self) { _ in Placeholder(height: 12) } }
            } b: {
                DashCard(title: "") { ForEach(0..<6, id: \.self) { _ in Placeholder(height: 12) } }
            }
        }
        .shimmer()
    }
}

/// A small turning arc, drawn by SwiftUI so it looks the same everywhere (and in
/// rendered images, where system progress controls don't draw).
struct Spinner: View {
    var size: CGFloat = 11
    /// The turning arc; white on a dark button.
    var tint: Color = DS.ink.opacity(0.7)
    @State private var turn = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        ZStack {
            Circle().stroke(tint == DS.ink.opacity(0.7) ? DS.line : tint.opacity(0.3), lineWidth: 1.8)
            Circle().trim(from: 0, to: 0.3).stroke(tint, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .rotationEffect(.degrees(turn ? 360 : 0))
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !reduce else { return }
            withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) { turn = true }
        }
    }
}

/// A small dot breathing in and out: work is under way.
struct PulseDot: View {
    @State private var on = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        ZStack {
            Circle().fill(DS.good.opacity(0.18)).frame(width: 26, height: 26).scaleEffect(on ? 1 : 0.6).opacity(on ? 0 : 1)
            Circle().fill(DS.good).frame(width: 10, height: 10)
        }
        .frame(width: 26, height: 26)
        .onAppear {
            guard !reduce else { return }
            withAnimation(.easeOut(duration: 1.4).repeatForever(autoreverses: false)) { on = true }
        }
    }
}

/// A thin bar sliding along the top of a tab while a refresh runs.
struct RefreshBar: View {
    let active: Bool
    @State private var phase: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduce
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(DS.line.opacity(active ? 0.8 : 0))
                if active {
                    Capsule().fill(DS.button.opacity(0.75))
                        .frame(width: g.size.width * 0.28)
                        .offset(x: reduce ? 0 : (phase * 1.28 - 0.28) * g.size.width)
                }
            }
        }
        .frame(height: 3)
        .clipShape(Capsule())
        .opacity(active ? 1 : 0)
        .animation(Motion.quick, value: active)
        .onAppear { start() }
        .onChange(of: active) { _, _ in start() }
    }
    private func start() {
        guard active, !reduce else { return }
        phase = 0
        withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: false)) { phase = 1 }
    }
}

/// The toolbar note while reading: "Reading 30 days · 4.2 s".
struct ReadingNote: View {
    let text: String
    let since: Date?
    var body: some View {
        HStack(spacing: 6) {
            Spinner()
            Text(text)
            Text("·")
            Elapsed(since: since)
        }
        .font(DS.font(11, .semibold)).foregroundStyle(DS.muted)
        .transition(.opacity.combined(with: .move(edge: .trailing)))
    }
}

extension View {
    /// Numbers that belong to another range stay readable but step back.
    func stale(_ on: Bool) -> some View {
        self.opacity(on ? 0.45 : 1).saturation(on ? 0.4 : 1)
            .allowsHitTesting(!on)
            .animation(Motion.soft, value: on)
    }
}

/// A 3×3 grid of dots lit in a wave, the loader for a first read (after the pixel-grid
/// loader on beautifului.dev). Stands still, half lit, with Reduce motion or in an image.
struct PixelLoader: View {
    var dot: CGFloat = 6
    var gap: CGFloat = 3
    var tint: Color = DS.button
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.motionOff) private var off

    var body: some View {
        let still = reduce || off
        TimelineView(.animation(minimumInterval: 1 / 30, paused: still)) { t in
            let phase = still ? 0.5 : t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
            VStack(spacing: gap) {
                ForEach(0..<3, id: \.self) { r in
                    HStack(spacing: gap) {
                        ForEach(0..<3, id: \.self) { c in
                            // The wave runs corner to corner.
                            let d = Double(r + c) / 4
                            let x = (phase - d).truncatingRemainder(dividingBy: 1)
                            let lit = still ? (r + c) % 2 == 0 : (x >= 0 && x < 0.35) || x < -0.65
                            RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                                .fill(tint.opacity(lit ? 0.9 : 0.14))
                                .frame(width: dot, height: dot)
                        }
                    }
                }
            }
        }
        .frame(width: dot * 3 + gap * 2, height: dot * 3 + gap * 2)
        .accessibilityLabel("Loading")
    }
}

/// A button that copies a line (a command to run) and says so: the label turns into
/// "Copied" with a check for a moment, then back.
struct CopyButton: View {
    let text: String
    var label = "Copy"
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            animate(Motion.snappy) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { animate(Motion.soft) { copied = false } }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc").font(.system(size: 9, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                Text(copied ? "Copied" : label).font(DS.font(10.5, .bold)).contentTransition(.opacity)
            }
            .foregroundStyle(copied ? DS.good : DS.ink)
            .padding(.horizontal, 8).frame(height: 24)
            .background(Capsule().fill(copied ? DS.good.opacity(0.1) : DS.card))
            .overlay(Capsule().strokeBorder(copied ? DS.good.opacity(0.35) : DS.line))
        }
        .buttonStyle(.press)
        .help("Copy: \(text)")
    }
}

/// The main action in a place: a dark capsule with white text. One size everywhere.
struct PrimaryButton: View {
    let title: String
    var busy = false
    let action: () -> Void
    init(_ title: String, busy: Bool = false, action: @escaping () -> Void) {
        self.title = title; self.busy = busy; self.action = action
    }
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if busy { Spinner(size: 10, tint: .white) }
                Text(title).font(DS.font(12, .bold)).lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).frame(height: 28)
            .background(Capsule().fill(DS.button))
            .contentShape(Capsule())
        }
        .buttonStyle(.press)
    }
}

/// A short note that something worked or failed, with a way to dismiss it.
struct Toast: View {
    let text: String
    let isError: Bool
    let onDismiss: () -> Void
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11)).foregroundStyle(isError ? DS.bad : DS.good)
            Text(text).font(DS.font(11.5, .semibold)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(action: onDismiss) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.press).foregroundStyle(DS.muted)
            .accessibilityLabel("Dismiss").help("Dismiss")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill((isError ? DS.bad : DS.good).opacity(0.08)))
    }
}

/// A read that came back empty: what happened, and a way on (try again, or go back to
/// the range that has numbers). `compact`: centred and small, for the menu bar panel.
struct ReadFailed: View {
    let title: String
    let detail: String
    let retry: () -> Void
    var back: (label: String, action: () -> Void)? = nil
    var compact = false
    /// A command that shows why, with a button to copy it.
    var command: String? = nil

    private var icon: some View {
        Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
            .font(.system(size: compact ? 14 : 16, weight: .semibold)).foregroundStyle(DS.warn)
            .frame(width: compact ? 34 : 38, height: compact ? 34 : 38).background(Circle().fill(DS.warn.opacity(0.12)))
    }
    private var words: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(DS.font(14, .heavy))
            Text(detail).font(DS.font(11.5, .medium)).foregroundStyle(DS.muted)
                .fixedSize(horizontal: false, vertical: true)
            if let command {
                HStack(spacing: 8) {
                    Text(command).font(.system(size: 11, design: .monospaced)).foregroundStyle(DS.muted).textSelection(.enabled)
                    CopyButton(text: command)
                }
                .padding(.top, 4)
            }
        }
    }
    private var buttons: some View {
        HStack(spacing: 8) {
            if let back { SmallButton(back.label, action: back.action) }
            PrimaryButton("Try again", action: retry)
        }
    }

    var body: some View {
        if compact {
            VStack(spacing: 8) {
                icon
                Text(title).font(DS.font(13, .heavy))
                Text(detail).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).multilineTextAlignment(.center)
                    .lineLimit(4).fixedSize(horizontal: false, vertical: true)
                buttons.padding(.top, 2)
            }
            .padding(.horizontal, 18)
            .transition(.opacity)
        } else {
            full
        }
    }

    private var full: some View {
        // Buttons beside the text when there is room, under it when not.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                icon
                words.frame(minWidth: 420, alignment: .leading)
                Spacer(minLength: 8)
                buttons
            }
            HStack(alignment: .top, spacing: 14) {
                icon
                VStack(alignment: .leading, spacing: 12) { words; buttons }
                Spacer(minLength: 0)
            }
        }
        .padding(Space.pad)
        .cardChrome(stroke: DS.warn.opacity(0.35))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }
}
