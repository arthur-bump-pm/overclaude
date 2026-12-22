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
                // Above the banners, so they slide out from under the This Mac card
                // instead of across it (and the toast from under the banner).
                summary(s).zIndex(2)
                Group {
                    if let u = model.undo {
                        undoBanner(u).padding(.horizontal, 10).padding(.top, 8)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                            .zIndex(1)
                    } else if let r = model.pendingMove, r.origin == .panel {
                        // From the request, not the suggestion: a refresh can change that
                        // while the confirm is open.
                        confirmCard(r).padding(.horizontal, 10).padding(.top, 8)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                            .zIndex(1)
                    } else if let sug = model.suggestion {
                        suggestionCard(sug).padding(.horizontal, 10).padding(.top, 8)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                            .zIndex(1)
                    }
                    if let t = model.toast {
                        Toast(text: t, isError: model.toastIsError) { animate { model.toast = nil } }
                            .padding(.horizontal, 10).padding(.top, 8)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .animation(Motion.soft, value: model.undo?.mac)
                .animation(Motion.soft, value: model.suggestion?.to)
                .animation(Motion.soft, value: model.pendingMove)
                .animation(Motion.soft, value: model.toast)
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
                        ReadFailed(title: "Couldn't read your Macs", detail: e, retry: { Task { await model.refresh() } }, compact: true)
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
        .background(DS.canvas)
        .clipShape(RoundedRectangle(cornerRadius: DS.radiusInner, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusInner, style: .continuous).strokeBorder(DS.line))
        .foregroundStyle(DS.ink)
        // No forced appearance: the panel follows the system, light or dark (U37).
    }

    private func mood(_ u: UsageEntry) -> Mood {
        guard let s = model.status else { return .happy }
        return Rules.mood(u, in: s, now: model.now)
    }

    // MARK: this Mac

    @ViewBuilder
    private func summary(_ s: FleetStatus) -> some View {
        VStack(alignment: .leading, spacing: 8) {
        if let d = Rules.advice(s, now: model.now) { decision(d).padding(.horizontal, 4).padding(.bottom, 2) }
        let issues = Rules.loginIssues(s, now: model.now)
        if let i = issues.first { loginLine(i, more: issues.count - 1) }
        if let a = model.activeHere {
            let c = model.character(a.alias)
            let m = mood(a)
            let st = status(a, s)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("This Mac").font(DS.font(12.5, .heavy))
                    Spacer()
                    Text(model.thisMac?.displayName ?? "").font(DS.font(11, .semibold)).foregroundStyle(DS.muted)
                }
                HStack(spacing: 10) {
                    Face(character: c, mood: m, size: 36, live: model.panelVisible)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.title).font(DS.font(15, .heavy)).lineLimit(1)
                        HStack(spacing: 5) {
                            Circle().fill(st.color).frame(width: 6, height: 6)
                            Text(st.text).font(DS.font(11.5, .semibold)).foregroundStyle(st.color == DS.good ? DS.muted : st.color)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                VStack(spacing: 7) {
                    Meter(label: "Week", used: a.sevenDay?.pct, pace: a.sevenDay?.expectedPct, tint: DS.main(c), big: true)
                    if let f = a.fable?.pct {
                        Meter(label: "Fable", used: f, pace: nil, tint: DS.main(c), big: true, light: true)
                    }
                }
                // The headline already gives the reset; say it here only when it doesn't.
                let headlineSaysReset = Rules.advice(s, now: model.now).map { $0.kind != .stuck && $0.alias == a.alias } ?? false
                let pace = (a.sevenDay?.expectedPct).map { "Even pace would be \(Int($0))% by now" }
                let reset = headlineSaysReset ? nil : "Resets \(Fmt.when(a.sevenDay?.resetsAt?.date, now: model.now))"
                if let line = [reset, pace, a.earlyResetText(now: model.now)].compactMap({ $0 }).joined(separator: " · ").nilIfEmpty {
                    Text(line).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                }
            }
            .panelCard()
        } else {
            Text("This Mac isn't on a Claude account Huddle knows.").font(DS.font(13, .bold))
                .frame(maxWidth: .infinity, alignment: .leading).panelCard()
        }

        }
        .padding(.horizontal, 10).padding(.top, 12)
    }

    /// The lead: what to do with this Mac's account, and until when.
    private func decision(_ d: Rules.Advice) -> some View {
        let now = model.now
        let verb: String
        let icon: String
        let color: Color
        switch d.kind {
        case .stay: verb = "Stay on \(d.alias)"; icon = "checkmark.circle.fill"; color = DS.good
        case .move: verb = "Move to \(d.alias)"; icon = "arrow.right.circle.fill"; color = DS.warn
        case .stuck: verb = "No better account for \(model.thisMac?.displayName ?? "this Mac")"; icon = "exclamationmark.circle.fill"; color = DS.bad
        }
        let parts = [verb]
            + (d.kind == .stuck ? [] : [d.left.map { "\(Int($0.rounded()))% of week left" }].compactMap { $0 })
            + [d.resets.map { (d.kind == .stuck ? "\(d.alias) resets " : "resets ") + Fmt.when($0, now: now) }].compactMap { $0 }
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundStyle(color)
            Text(parts.joined(separator: " · ")).font(DS.font(12.5, .heavy)).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    /// The most urgent login problem: which Mac, which account, when, and the way to renew it.
    private func loginLine(_ i: LoginIssue, more: Int) -> some View {
        let now = model.now
        let text = i.dead ? "Needs a new login"
            : "Login ends \(i.ends.map { Fmt.when($0, now: now) } ?? "soon")"
        let color = i.dead ? DS.bad : DS.warn
        return HStack(spacing: 8) {
            Circle().fill(color).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(i.isThisMac ? "This Mac" : i.mac) · \(i.alias)").font(DS.font(11.5, .heavy)).foregroundStyle(color).lineLimit(1)
                Text(text + (more > 0 ? " · +\(more) more" : "")).font(DS.font(10.5, .semibold)).foregroundStyle(color)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer(minLength: 4)
            SmallButton("Renew…") { model.askRenew(i); openDashboard() }
                .help("Shows the steps to renew it on \(i.mac)")
        }
        .padding(.leading, 12).padding(.trailing, 7).padding(.vertical, 7)
        // The tint sits under the text and the Renew button: as an overlay it washed
        // them and, being a filled shape, took their clicks.
        .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(DS.card)
            .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(color.opacity(0.07))))
        .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).strokeBorder(color.opacity(0.25)))
    }

    /// One short line on how an account is doing, with its colour.
    private func status(_ a: UsageEntry, _ s: FleetStatus) -> (text: String, color: Color) {
        let now = model.now
        let dead = Rules.deadOn(a.email, org: a.organizationUuid, in: s, now: now)
        if dead.contains(where: { $0 == s.thisMac?.displayName }) { return ("Needs a login", DS.bad) }
        if let r = Rules.room(a), r <= 1 { return ("Used up until \(Fmt.when(a.sevenDay?.resetsAt?.date, now: now))", DS.bad) }
        if a.sevenDay?.willLastToReset == false, let out = a.sevenDay?.projectedExhaustionAt?.date,
           out < (a.sevenDay?.resetsAt?.date ?? .distantFuture) {
            // With instant swap on, running out is planned for: it moves on then.
            if s.thisMac?.instantSwap != false { return ("Runs out \(Fmt.roughly(out, now: now)), then instant swap moves on", DS.warn) }
            return ("Runs out \(Fmt.roughly(out, now: now)), before its reset", DS.bad)
        }
        if let m = dead.first { return ("Needs a login on \(m)", DS.bad) }
        // This Mac's own login only: one ending on another Mac is named in the login line above.
        if let e = s.thisMac?.activeAccount?.loginExpiresAt?.date, e.timeIntervalSince(now) < Rules.loginSoon {
            return ("Login here ends \(Fmt.when(e, now: now))", DS.warn)
        }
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
                // Confirmed right here (U36), with the Accounts page's check and switch.
                animate(Motion.soft) { model.askSuggestedInPanel(s) }
            } label: {
                Group {
                    if model.moving != nil { Spinner(size: 12, tint: .white) }
                    else { Text(s.moveTarget == "local" ? "Switch…" : "Move…").font(DS.font(12, .heavy)) }
                }
                .frame(width: 64, height: 26)
                .background(Capsule().fill(DS.button))
                .foregroundStyle(.white)
            }
            .buttonStyle(.press)
            .disabled(model.moving != nil || model.pendingMove != nil)
            .help("Asks once here, then switches")
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(DS.wash(model.character(s.to))))
    }

    /// The suggestion card opened into its one confirm: the question, what it moves,
    /// the check's word when it isn't a plain yes, and Cancel / Switch. The check, the
    /// refusals and the switch are the Accounts page's own (MoveCheck, askMove, confirmMove).
    private func confirmCard(_ r: MoveRequest) -> some View {
        let p = MoveCheck.prompt(r)
        let week = model.status?.usage(alias: r.to).flatMap { MoveCheck.weekWarning($0, now: model.now) }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 9) {
                Face(character: model.character(r.to), mood: .happy, size: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(p.question).font(DS.font(12.5, .bold)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    if !r.refused { Text(p.moves).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted) }
                }
                Spacer(minLength: 0)
            }
            // A plain yes on this Mac needs no line; another Mac's yes is from its last
            // reading, which the line says.
            if r.tone != .ok || !r.isThisMac {
                HStack(alignment: .top, spacing: 6) {
                    if r.tone == .checking { Spinner(size: 10).padding(.top, 1) }
                    else { Image(systemName: r.tone.icon).font(.system(size: 10.5)).foregroundStyle(r.tone.color).padding(.top, 1) }
                    Text(r.tone == .checking ? (r.isThisMac ? "Checking this Mac…" : "Checking…") : (r.detail ?? ""))
                        .font(DS.font(10.5, .semibold))
                        .foregroundStyle(r.tone == .checking ? DS.muted : r.tone == .refused ? DS.bad : DS.ink)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let week {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10.5)).foregroundStyle(DS.warn).padding(.top, 1)
                    Text(week).font(DS.font(10.5, .semibold)).foregroundStyle(DS.warn).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack(spacing: 6) {
                Spacer(minLength: 0)
                SmallButton("Cancel") { animate(Motion.soft) { model.cancelMove(origin: .panel) } }
                    .disabled(r.running).opacity(r.running ? 0.5 : 1)
                if !r.refused {
                    Button { model.confirmMove() } label: {
                        HStack(spacing: 5) {
                            if r.running { Spinner(size: 10, tint: .white) }
                            Text(r.running ? "Switching…" : r.verb).font(DS.font(12, .heavy))
                        }
                        .padding(.horizontal, 14).frame(height: 26)
                        .background(Capsule().fill(DS.button))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.press)
                    .disabled(!r.canConfirm)
                    .opacity(r.verdict == nil ? 0.5 : 1)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(9)
        .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(DS.wash(model.character(r.to))))
    }

    private func undoBanner(_ u: UndoRecord) -> some View {
        let left = max(0, u.until.timeIntervalSince(model.now))
        return HStack(spacing: 9) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(DS.good)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(u.mac) moved to \(u.to)").font(DS.font(12.5, .bold)).lineLimit(1)
                Text("Sessions pick it up on their next message").font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
            }
            Spacer(minLength: 4)
            Button {
                Task { await model.undoMove() }
            } label: {
                Text("Undo \(Int(left) / 60):\(String(format: "%02d", Int(left) % 60))")
                    .font(DS.font(11.5, .heavy)).monospacedDigit()
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Capsule().fill(DS.card)).overlay(Capsule().strokeBorder(DS.line))
                    .contentTransition(.numericText(countsDown: true))
            }.buttonStyle(.press).disabled(model.moving != nil)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .panelCard(padding: 0)
    }

    // MARK: accounts

    private func accounts(_ s: FleetStatus) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // One group per company, each in the usual order (most room first).
            let all = Rules.sortedAccounts(s)
            let groups: [(String, [UsageEntry])] = [
                ("Claude", all.filter { !$0.isCodex && !$0.isGrok }),
                ("Codex", all.filter(\.isCodex)),
                ("Grok · via Cursor", all.filter(\.isGrok)),
            ].filter { !$0.1.isEmpty }
            ForEach(Array(groups.enumerated()), id: \.offset) { i, g in
                let room = g.1.filter { u in ((u.usesWindows ? u.codexWindow?.pct : u.sevenDay?.pct) ?? 0) < 100 && u.limitReached != true }.count
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(g.0).font(DS.font(12.5, .heavy))
                        Spacer()
                        Text(g.1.count == 1 ? (room == 1 ? "has room" : "used up")
                             : room == g.1.count ? "all \(g.1.count) have room" : "\(room) of \(g.1.count) \(room == 1 ? "has" : "have") room")
                            .font(DS.font(11, .semibold)).foregroundStyle(room == 0 ? DS.warn : DS.muted)
                    }
                    .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
                    ForEach(g.1) { u in accountRow(u, s).padding(.horizontal, -2) }
                }
                .padding(.bottom, 4)
                .panelCard(padding: 0)
                .padding(.horizontal, 10).padding(.top, 8)
            }
        }
        .padding(.bottom, 10)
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
                    // Every row reads the same: one meter (the week for Claude, the binding
                    // window for Codex and Grok) and one short label beside it.
                    HStack(spacing: 8) {
                        Meter(label: nil, used: used, pace: nil, tint: DS.main(c), big: false)
                        Text(u.sideLabel).font(DS.font(10, .semibold))
                            .foregroundStyle(Meter.color(u.sidePct, tint: DS.muted))
                            .frame(width: 58, alignment: .leading)
                    }
                    .help(u.isGrok ? u.grokFreshness(now: model.now, checkedAt: s.checkedAt?.date) : "")
                }
            }
            if let open = macs.first(where: { $0.id == model.expandedMac }) {
                SessionList(mac: open, age: open.dataAge(now: model.now, checkedAt: model.status?.checkedAt?.date)).padding(.leading, 35)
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
            Text(u.title).font(DS.font(12.5, .bold)).lineLimit(1)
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
        if u.usesWindows {
            if let r = Rules.room(u), r <= 1 { return ("Back \(Fmt.when(u.resetsAt, now: now))", DS.muted) }
            return (u.resetsAt.map { "Resets \(Fmt.when($0, now: now))" } ?? "Reset unknown", DS.muted)
        }
        if !Rules.deadOn(u.email, org: u.organizationUuid, in: s, now: now).isEmpty { return ("Needs a login", DS.bad) }
        if let r = Rules.room(u), r <= 1 { return ("Back \(Fmt.when(u.sevenDay?.resetsAt?.date, now: now))", DS.muted) }
        if u.sevenDay?.willLastToReset == false, let o = u.sevenDay?.projectedExhaustionAt?.date, !macs.isEmpty {
            return ("Out \(Fmt.roughly(o, now: now))", DS.bad)
        }
        return ("Resets \(Fmt.when(u.sevenDay?.resetsAt?.date, now: now))", DS.muted)
    }

    // MARK: footer

    private func footer(_ s: FleetStatus?) -> some View {
        let now = model.now
        var line = ""
        var ok = true
        var detail = ""
        if let s {
            let dead = s.accounts.flatMap { u in Rules.deadOn(u.email, org: u.organizationUuid, in: s, now: now).map { "\(u.alias) on \($0)" } }
            let online = s.allMacs.filter { $0.online == true }.count
            let wrong = Rules.wrongLogins(s)
            ok = dead.isEmpty && wrong.isEmpty
            line = !dead.isEmpty ? "Needs a login: \(dead.joined(separator: ", "))"
                : !wrong.isEmpty ? "\(wrong[0].mac) isn't really on \(wrong[0].alias)"
                : "\(online)/\(s.allMacs.count) Macs answering"
            let next = s.accounts.compactMap { u in Rules.loginEnds(u.email, org: u.organizationUuid, in: s).map { (u.alias, $0.date) } }
                .filter { $0.1 > now }.min { $0.1 < $1.1 }
            detail = wrong.map { "\($0.mac) says \($0.alias), but its live login reads another account: a switch there didn't reach its keychain. Switch it on that Mac, or Move it again once that Mac is updated.\n" }.joined()
                + (next.map { "Next login end: \($0.0) \(Fmt.day($0.1))\n" } ?? "") + "Data: " + s.allMacs.map { m in
                m.online == false ? "\(m.displayName) offline" : "\(m.displayName) \(Fmt.age(m.dataAge(now: now, checkedAt: s.checkedAt?.date) ?? 0)) old"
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
        .help(pace.map { "The tick: an even pace through the week would be at \(Int($0))% by now. It is not the auto-swap point." } ?? "")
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
    /// How old its data is now (MacStatus.dataAge), for "last read X ago".
    var age: Double? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(mac.sessionList ?? []) { s in
                HStack(spacing: 5) {
                    Circle().strokeBorder(DS.ink.opacity(0.7), lineWidth: 1)
                        .background(Circle().fill(s.isBusy ? DS.ink.opacity(0.7) : .clear))
                        .frame(width: 5, height: 5)
                    Text(s.label).font(DS.font(10.5, .bold)).lineLimit(1).help(s.cwd ?? "")
                    Spacer()
                    Text(s.ctxPct.map { "\(Int($0))% context" } ?? "–").foregroundStyle(DS.muted)
                }
            }
            if (mac.sessionList ?? []).isEmpty {
                Text(mac.online == false
                     ? "Not answering" + ((age ?? mac.dataAgeSec).map { " · last read \(Fmt.age($0)) ago" } ?? "")
                     : "No sessions open").foregroundStyle(DS.faint)
            }
        }
        .font(DS.font(10.5, .medium))
        .padding(7)
        .background(RoundedRectangle(cornerRadius: DS.radiusChip, style: .continuous).fill(DS.row))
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

extension View {
    /// A white card on the panel's grey canvas: the panel's one card style.
    func panelCard(padding: CGFloat = 12) -> some View {
        self.padding(padding)
            .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(DS.card))
            .overlay(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).strokeBorder(DS.line))
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
