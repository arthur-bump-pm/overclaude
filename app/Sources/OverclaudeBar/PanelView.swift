import AppKit
import OverclaudeCore
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: AppModel
    var openSettings: () -> Void = {}
    var openDashboard: () -> Void = {}

    /// When set, the account list scrolls inside this height (a short screen).
    var maxHeight: CGFloat? = nil

    static let width: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let s = model.status {
                summary(s).padding(14)
                Group {
                    if let u = model.undo {
                        undoBanner(u).padding(.horizontal, 10).padding(.bottom, 10)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                    } else if let sug = model.suggestion {
                        suggestionCard(sug).padding(.horizontal, 10).padding(.bottom, 10)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    if let t = model.toast {
                        toastView(t).padding(.horizontal, 10).padding(.bottom, 10)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(Motion.soft, value: model.undo?.mac)
                .animation(Motion.soft, value: model.suggestion?.to)
                .animation(Motion.soft, value: model.toast)
                Divider().overlay(DS.line)
                if let h = maxHeight {
                    ScrollView(.vertical, showsIndicators: false) { accounts(s) }.frame(height: h)
                } else {
                    accounts(s)
                }
                Divider().overlay(DS.line)
                footer(s)
            } else {
                Group {
                    if let e = model.error, !model.loading {
                        VStack(spacing: 8) {
                            Image(systemName: "wifi.exclamationmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(DS.warn)
                                .frame(width: 34, height: 34).background(Circle().fill(DS.warn.opacity(0.12)))
                            Text("Couldn't read your Macs").font(DS.font(13, .heavy))
                            Text(e).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted).multilineTextAlignment(.center)
                                .lineLimit(4).padding(.horizontal, 18)
                            Button { Task { await model.refresh() } } label: {
                                Text("Try again").font(DS.font(12, .heavy)).foregroundStyle(.white)
                                    .padding(.horizontal, 14).frame(height: 26).background(Capsule().fill(DS.button))
                            }.buttonStyle(.press).padding(.top, 2)
                        }
                    } else {
                        VStack(spacing: 10) {
                            PixelLoader(dot: 5, gap: 2.5)
                            Text("Reading your Macs…").font(DS.font(12.5, .semibold)).foregroundStyle(DS.muted)
                        }
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 24)
                .transition(.opacity)
                Divider().overlay(DS.line)
                footer(nil)
            }
        }
        .frame(width: Self.width)
        .background(DS.card)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.black.opacity(0.08)))
        .foregroundStyle(DS.ink)
        .environment(\.colorScheme, .light)
    }

    private func mood(_ u: UsageEntry) -> Mood {
        guard let s = model.status else { return .happy }
        return Rules.mood(u, in: s, now: model.now)
    }

    // MARK: this Mac

    @ViewBuilder
    private func summary(_ s: FleetStatus) -> some View {
        VStack(alignment: .leading, spacing: 10) {
        if let a = model.activeHere {
            let c = model.character(a.alias)
            let m = mood(a)
            let st = status(a, s)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Face(character: c, mood: m, size: 36, live: model.panelVisible)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(a.displayName) · \(a.planLabel)").font(DS.font(15, .heavy)).lineLimit(1)
                        HStack(spacing: 5) {
                            Circle().fill(st.color).frame(width: 6, height: 6)
                            Text(st.text).font(DS.font(11.5, .semibold)).foregroundStyle(st.color == DS.good ? DS.muted : st.color)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                    Text(model.thisMac?.displayName ?? "This Mac")
                        .font(DS.font(10, .bold)).foregroundStyle(DS.muted)
                        .padding(.horizontal, 7).frame(height: 18)
                        .background(Capsule().fill(DS.row))
                }
                VStack(spacing: 7) {
                    Meter(label: "Week", used: a.sevenDay?.pct, pace: a.sevenDay?.expectedPct, tint: DS.main(c), big: true)
                    if let f = a.fable?.pct {
                        Meter(label: "Fable", used: f, pace: nil, tint: DS.main(c), big: true, light: true)
                    }
                }
                Text("Resets \(Fmt.when(a.sevenDay?.resetsAt?.date, now: model.now))"
                     + ((a.sevenDay?.expectedPct).map { " · even pace would be \(Int($0))%" } ?? ""))
                    .font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
            }
        } else {
            Text("This Mac isn't on a Claude account overclaude knows.").font(DS.font(13, .bold))
        }

        }
    }

    /// One short line on how an account is doing, with its colour.
    private func status(_ a: UsageEntry, _ s: FleetStatus) -> (text: String, color: Color) {
        let now = model.now
        let dead = Rules.deadOn(a.email, in: s, now: now)
        if dead.contains(where: { $0 == s.thisMac?.displayName }) { return ("Needs a login", DS.bad) }
        if let r = Rules.room(a), r <= 1 { return ("Used up until \(Fmt.when(a.sevenDay?.resetsAt?.date, now: now))", DS.bad) }
        if a.sevenDay?.willLastToReset == false, let out = a.sevenDay?.projectedExhaustionAt?.date {
            return ("Runs out \(Fmt.when(out, now: now)), before its reset", DS.bad)
        }
        if let m = dead.first { return ("Needs a login on \(m)", DS.bad) }
        if Rules.mood(a, in: s, now: now) == .worried { return ("Login ends soon", DS.warn) }
        return ("Lasts to its reset", DS.good)
    }

    // MARK: move / undo

    private func suggestionCard(_ s: Suggestion) -> some View {
        HStack(spacing: 9) {
            Face(character: model.character(s.to), mood: .happy, size: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(s.moveTarget == "local" ? "Switch to \(s.to)" : "Move \(s.mac) to \(s.to)")
                    .font(DS.font(12.5, .bold)).lineLimit(1)
                Text(s.why).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                    .lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button {
                Task { await model.move(macTarget: s.moveTarget, mac: s.mac, to: s.to) }
            } label: {
                Group {
                    if model.moving != nil { ProgressView().controlSize(.mini).tint(.white) }
                    else { Text("Move").font(DS.font(12, .heavy)) }
                }
                .frame(width: 52, height: 26)
                .background(Capsule().fill(DS.button))
                .foregroundStyle(.white)
            }
            .buttonStyle(.press)
            .disabled(model.moving != nil)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.tint(model.character(s.to))))
    }

    private func undoBanner(_ u: UndoRecord) -> some View {
        let left = max(0, u.until.timeIntervalSince(model.now))
        return HStack(spacing: 9) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.good)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(u.mac) moved to \(u.to)").font(DS.font(12.5, .bold)).lineLimit(1)
                Text("From each session's next message").font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
            }
            Spacer(minLength: 4)
            Button {
                Task { await model.undoMove() }
            } label: {
                Text("Undo \(Int(left) / 60):\(String(format: "%02d", Int(left) % 60))")
                    .font(DS.font(11.5, .heavy)).monospacedDigit()
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Capsule().fill(.white)).overlay(Capsule().strokeBorder(DS.line))
                    .contentTransition(.numericText(countsDown: true))
            }.buttonStyle(.press).disabled(model.moving != nil)
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.row))
    }

    private func toastView(_ t: String) -> some View {
        let bad = model.toastIsError
        return HStack(alignment: .top, spacing: 7) {
            Image(systemName: bad ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.system(size: 11)).foregroundStyle(bad ? DS.bad : DS.good)
            Text(t).font(DS.font(11.5, .semibold)).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Button { animate { model.toast = nil } } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).frame(width: 16, height: 16).contentShape(Rectangle())
            }
            .buttonStyle(.press).foregroundStyle(DS.muted).help("Dismiss")
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: 10).fill((bad ? DS.bad : DS.good).opacity(0.08)))
    }

    // MARK: accounts

    private func accounts(_ s: FleetStatus) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("ALL ACCOUNTS")
                Spacer()
                Text("LIMIT USED")
            }
            .font(DS.font(9.5, .bold)).tracking(0.6).foregroundStyle(DS.faint)
            .padding(.horizontal, 14).padding(.top, 9).padding(.bottom, 2)
            ForEach(Rules.sortedAccounts(s)) { u in accountRow(u, s) }
        }
        .padding(.bottom, 4)
    }

    private func accountRow(_ u: UsageEntry, _ s: FleetStatus) -> some View {
        let c = model.character(u.alias)
        let macs = u.usesWindows ? [] : s.macs(on: u.alias)
        let idle = macs.isEmpty && !u.usesWindows
        let m = Rules.mood(u, in: s, now: model.now)
        let used = u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct
        let note = rowNote(u, s, macs)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 9) {
                Face(character: c, mood: m, size: 26)
                VStack(alignment: .leading, spacing: 4) {
                    // Chips beside the name when they fit; otherwise on their own line,
                    // so every Mac stays clickable.
                    ViewThatFits(in: .horizontal) {
                        nameLine(u, note) { chips(macs, dots: true) }
                        nameLine(u, note) { chips(macs, dots: false) }
                        VStack(alignment: .leading, spacing: 4) {
                            nameLine(u, note) { EmptyView() }
                            ViewThatFits(in: .horizontal) {
                                chips(macs, dots: true)
                                chips(macs, dots: false)
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Meter(label: nil, used: used, pace: nil, tint: DS.main(c), big: false)
                        if u.usesWindows {
                            Text(u.codexWindow?.label ?? "").font(DS.font(10, .semibold)).foregroundStyle(DS.muted)
                                .frame(width: 58, alignment: .leading)
                        } else {
                            Text(u.fable?.pct.map { "Fable \(Int($0.rounded()))%" } ?? "")
                                .font(DS.font(10, .semibold)).foregroundStyle(Meter.color(u.fable?.pct, tint: DS.muted))
                                .frame(width: 58, alignment: .leading)
                        }
                    }
                }
            }
            if u.usesWindows {
                ForEach(Array((u.windows ?? []).enumerated()), id: \.offset) { _, window in
                    HStack {
                        Meter(label: window.label ?? "Limit", used: window.pct, pace: nil, tint: DS.main(c), big: false)
                        Text(window.resetsAt.map { "resets \(Fmt.when($0.date, now: model.now))" } ?? "reset unknown")
                            .font(DS.font(10, .medium)).foregroundStyle(DS.muted)
                    }.padding(.leading, 35)
                }
            }
            if u.isGrok {
                Text(u.grokFreshness(now: model.now, checkedAt: s.checkedAt?.date))
                    .font(DS.font(10, .medium)).foregroundStyle(DS.muted).padding(.leading, 35)
            }
            if let open = macs.first(where: { $0.id == model.expandedMac }) {
                SessionList(mac: open).padding(.leading, 35)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .topLeading)),
                                            removal: .opacity))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .opacity(idle ? 0.6 : 1)
        // A row with Macs on it opens its first Mac's sessions (the chips pick others);
        // a row with none has nothing to open, so it doesn't light up.
        .modifier(RowOpen(on: macs.first.map { first in {
            animate(Motion.soft) {
                model.expandedMac = macs.contains { $0.id == model.expandedMac } ? nil : first.id
            }
        } }))
    }

    private func nameLine<C: View>(_ u: UsageEntry, _ note: (text: String, color: Color), @ViewBuilder chips: () -> C) -> some View {
        HStack(spacing: 5) {
            Text("\(u.displayName) · \(u.planLabel)").font(DS.font(12.5, .bold)).lineLimit(1)
            chips()
            Spacer(minLength: 4)
            Text(note.text).font(DS.font(10.5, note.color == DS.muted ? .medium : .bold))
                .foregroundStyle(note.color).lineLimit(1).fixedSize()
        }
    }

    private func chips(_ macs: [MacStatus], dots: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(macs) { mac in
                Button {
                    animate(Motion.soft) { model.expandedMac = model.expandedMac == mac.id ? nil : mac.id }
                } label: {
                    MacChip(mac: mac, selected: model.expandedMac == mac.id, dots: dots)
                }.buttonStyle(PressStyle(scale: 0.93))
            }
        }.fixedSize()
    }

    /// The one date that matters for a row: when it runs out (red), when it's back,
    /// or when it resets.
    private func rowNote(_ u: UsageEntry, _ s: FleetStatus, _ macs: [MacStatus]) -> (text: String, color: Color) {
        let now = model.now
        if u.usesWindows { return (u.resetsAt.map { "resets \(Fmt.when($0, now: now))" } ?? "reset unknown", DS.muted) }
        if !Rules.deadOn(u.email, in: s, now: now).isEmpty { return ("needs a login", DS.bad) }
        if let r = Rules.room(u), r <= 1 { return ("back \(Fmt.when(u.sevenDay?.resetsAt?.date, now: now))", DS.muted) }
        if u.sevenDay?.willLastToReset == false, let o = u.sevenDay?.projectedExhaustionAt?.date, !macs.isEmpty {
            return ("out \(Fmt.when(o, now: now))", DS.bad)
        }
        return ("resets \(Fmt.when(u.sevenDay?.resetsAt?.date, now: now))", DS.muted)
    }

    // MARK: footer

    private func footer(_ s: FleetStatus?) -> some View {
        let now = model.now
        var line = ""
        var ok = true
        var detail = ""
        if let s {
            let dead = s.accounts.flatMap { u in Rules.deadOn(u.email, in: s, now: now).map { "\(u.alias) on \($0)" } }
            let online = s.allMacs.filter { $0.online == true }.count
            let wrong = Rules.wrongLogins(s)
            ok = dead.isEmpty && wrong.isEmpty
            line = !dead.isEmpty ? "Needs a login: \(dead.joined(separator: ", "))"
                : !wrong.isEmpty ? "\(wrong[0].mac) isn't really on \(wrong[0].alias)"
                : "\(online)/\(s.allMacs.count) Macs · logins OK"
            let next = s.accounts.compactMap { u in Rules.loginEnds(u.email, in: s).map { (u.alias, $0.date) } }
                .filter { $0.1 > now }.min { $0.1 < $1.1 }
            detail = wrong.map { "\($0.mac) says \($0.alias), but its live login reads another account: a switch there didn't reach its keychain. Switch it on that Mac, or Move it again once it runs overclaude 1.12.\n" }.joined()
                + (next.map { "Next login end: \($0.0) \(Fmt.day($0.1))\n" } ?? "") + "Data: " + s.allMacs.map { m in
                m.online == false ? "\(m.displayName) offline" : "\(m.displayName) \(Fmt.age(m.dataAgeSec ?? 0)) old"
            }.joined(separator: ", ")
        }
        return HStack(spacing: 6) {
            if s != nil {
                if model.error != nil && !model.loading {
                    Button { Task { await model.refresh() } } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 9))
                            Text("Couldn't update · Try again").lineLimit(1)
                        }.foregroundStyle(DS.warn)
                    }.buttonStyle(.press).help(model.error ?? "")
                } else if ok {
                    Circle().fill(DS.good).frame(width: 6, height: 6)
                    Text(line).lineLimit(1).foregroundStyle(DS.muted).help(detail)
                } else {
                    // A problem line leads to where it can be fixed.
                    Button(action: openDashboard) {
                        HStack(spacing: 5) {
                            Circle().fill(DS.bad).frame(width: 6, height: 6)
                            Text(line).lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                        }.foregroundStyle(DS.bad)
                    }.buttonStyle(.press).help(detail + "\nClick for how to fix it")
                }
            }
            Spacer(minLength: 4)
            Button { Task { await model.refresh() } } label: {
                SpinningIcon(name: "arrow.clockwise", spinning: model.loading)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.press).foregroundStyle(DS.muted).help("Refresh")
            iconButton("chart.bar.xaxis", "Dashboard", action: openDashboard)
            iconButton("gearshape", "Settings", action: openSettings)
            iconButton("power", "Quit Huddle") { NSApp.terminate(nil) }
        }
        .font(DS.font(10.5, .medium))
        .padding(.leading, 14).padding(.trailing, 8).frame(height: 32)
    }

    private func iconButton(_ name: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: 11.5, weight: .semibold))
                .frame(width: 24, height: 24).contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.88)).foregroundStyle(DS.muted).help(help)
    }
}

/// A bar that fills as an account is used, like the statusline: the character's
/// colour, orange from 80%, red from 95%. `pace` draws a tick at an even pace.
struct Meter: View {
    let label: String?
    let used: Double?
    let pace: Double?
    let tint: Color
    let big: Bool
    /// A lighter fill, for the bar under the main one (Fable under Week).
    var light = false

    static func color(_ used: Double?, tint: Color) -> Color {
        guard let u = used else { return tint }
        return u >= 95 ? DS.bad : (u >= 80 ? DS.warn : tint)
    }

    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduce
    @Environment(\.motionOff) private var off

    var body: some View {
        // Grows in from empty the first time it shows, then follows the value.
        let still = reduce || off
        let u = (still || shown) ? min(100, max(0, used ?? 0)) / 100 : 0
        HStack(spacing: 8) {
            if let label {
                Text(label).font(DS.font(11, .semibold)).foregroundStyle(DS.muted).frame(width: 36, alignment: .leading)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(DS.row)
                    Capsule().fill(Self.color(used, tint: tint).opacity(light ? 0.5 : 1)).frame(width: used == nil ? 0 : max(big ? 6 : 4, g.size.width * u))
                    if let p = pace, p > 0 {
                        Capsule().fill(DS.ink.opacity(0.55)).frame(width: 2, height: big ? 12 : 8)
                            .offset(x: g.size.width * min(1, p / 100) - 1)
                    }
                }
            }
            .frame(height: big ? 8 : 5)
            .animation(still ? nil : Motion.fill, value: u)
            Text(used.map { "\(Int($0.rounded()))%" } ?? "–")
                .font(DS.font(big ? 13 : 12, .heavy)).monospacedDigit()
                .foregroundStyle((used ?? 0) >= 95 ? DS.bad : DS.ink)
                .contentTransition(.numericText(value: used ?? 0))
                .animation(still ? nil : Motion.fill, value: used)
                .frame(width: big ? 42 : 38, alignment: .trailing)
        }
        .onAppear { if !still { DispatchQueue.main.async { shown = true } } }
    }
}

/// A small Mac chip: name and one dot per session (filled = busy).
struct MacChip: View {
    let mac: MacStatus
    var selected = false
    var dots = true

    var body: some View {
        let list = mac.sessionList ?? []
        HStack(spacing: 3) {
            Text(mac.displayName).font(DS.font(9.5, .bold))
            if dots {
                ForEach(Array(list.prefix(5).enumerated()), id: \.offset) { _, s in
                    Circle().strokeBorder(DS.ink.opacity(0.7), lineWidth: 1)
                        .background(Circle().fill(s.isBusy ? DS.ink.opacity(0.7) : .clear))
                        .frame(width: 5, height: 5)
                }
                if list.count > 5 { Text("+\(list.count - 5)").font(DS.font(9, .bold)).foregroundStyle(DS.muted) }
            } else if !list.isEmpty {
                Text("\(list.filter(\.isBusy).count)/\(list.count)").font(DS.font(9, .bold)).foregroundStyle(DS.muted)
            }
        }
        .padding(.horizontal, 5).frame(height: 15)
        .background(Capsule().fill(selected ? DS.ink.opacity(0.12) : DS.row))
        .foregroundStyle(mac.online == false ? DS.bad : DS.ink)
        .opacity(mac.online == false ? 0.6 : 1)
        .help(mac.online == false ? "\(mac.displayName) isn't answering" : "\(mac.sessions ?? 0) sessions · click for details")
    }
}

/// The sessions on one Mac, with context %.
struct SessionList: View {
    let mac: MacStatus

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(mac.sessionList ?? []) { s in
                HStack(spacing: 5) {
                    Circle().strokeBorder(DS.ink.opacity(0.7), lineWidth: 1)
                        .background(Circle().fill(s.isBusy ? DS.ink.opacity(0.7) : .clear))
                        .frame(width: 5, height: 5)
                    Text(s.label).font(DS.font(10.5, .bold)).lineLimit(1).help(s.cwd ?? "")
                    Spacer()
                    Text(s.ctxPct.map { "\(Int($0))% ctx" } ?? "–").foregroundStyle(DS.muted)
                }
            }
            if (mac.sessionList ?? []).isEmpty {
                Text(mac.online == false
                     ? "Not answering" + (mac.dataAgeSec.map { " · last read \(Fmt.age($0)) ago" } ?? "")
                     : "No sessions open").foregroundStyle(mac.online == false ? DS.bad : DS.muted)
            }
        }
        .font(DS.font(10.5, .medium))
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 8).fill(DS.row))
    }
}


/// A row that does something when clicked: it tints under the pointer and shows the
/// pointing hand. Without an action it is left plain.
private struct RowOpen: ViewModifier {
    let on: (() -> Void)?
    func body(content: Content) -> some View {
        if let on {
            content.hoverRow(radius: 10, inset: -6)
                .contentShape(Rectangle())
                .onTapGesture(perform: on)
                .pointingHand()
        } else {
            content
        }
    }
}
