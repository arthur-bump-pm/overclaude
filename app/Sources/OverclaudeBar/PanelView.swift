import AppKit
import OverclaudeCore
import SwiftUI

struct PanelView: View {
    @ObservedObject var model: AppModel
    var openSettings: () -> Void = {}
    var openDashboard: () -> Void = {}

    /// When set, the Macs and accounts scroll inside this height (see `tallest`).
    var maxHeight: CGFloat? = nil

    static let width: CGFloat = 360
    /// The panel never grows past this, however many Macs and accounts there are: the
    /// lists scroll between the headline and the footer.
    static let tallest: CGFloat = 620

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
                    ScrollView(.vertical) { lists(s) }.frame(height: h)
                } else {
                    lists(s)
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

    private func summary(_ s: FleetStatus) -> some View {
        let issues = Rules.loginIssues(s, now: model.now)
        return VStack(alignment: .leading, spacing: 10) {
            headline(s).padding(.horizontal, 4)
            if let i = issues.first { loginLine(i, more: issues.count - 1) }
        }
        .padding(.horizontal, 10).padding(.top, 12)
    }

    /// The lead: what to do with this Mac's account, until when, and what is wrong with
    /// it if something is. The numbers themselves are in its row below.
    @ViewBuilder
    private func headline(_ s: FleetStatus) -> some View {
        let now = model.now
        if let a = model.activeHere {
            let st = status(a, s)
            let d = Rules.advice(s, now: now)
            HStack(spacing: 11) {
                Face(character: model.character(a.alias), mood: mood(a), size: 38, live: model.panelVisible)
                VStack(alignment: .leading, spacing: 1.5) {
                    Text(verdict(d, a)).font(DS.font(14.5, .heavy)).lineLimit(1).minimumScaleFactor(0.85)
                    Text(until(d, a)).font(DS.font(11.5, .semibold)).foregroundStyle(DS.muted).lineLimit(1)
                    if st.color != DS.good {
                        Text(st.text).font(DS.font(11, .bold)).foregroundStyle(st.color).lineLimit(1).minimumScaleFactor(0.85)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)
        } else {
            Text("This Mac isn't on a Claude account Huddle knows.").font(DS.font(13, .bold))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func verdict(_ d: Rules.Advice?, _ a: UsageEntry) -> String {
        switch d?.kind {
        case .stay: return "Stay on \(a.displayName)"
        case .move: return "Move to \(d?.alias ?? "")"
        case .stuck: return "No better account for \(model.thisMac?.displayName ?? "this Mac")"
        case nil: return "On \(a.displayName)"
        }
    }

    private func until(_ d: Rules.Advice?, _ a: UsageEntry) -> String {
        let now = model.now
        if d?.kind == .stuck { return "\(a.displayName) resets \(Fmt.when(a.resetsAt, now: now))" }
        let left = d?.left ?? Rules.room(a)
        let resets = d?.resets ?? a.resetsAt
        return [left.map { "\(Int($0.rounded()))% of week left" }, resets.map { "resets \(Fmt.when($0, now: now))" }]
            .compactMap { $0 }.joined(separator: " · ")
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

    // MARK: Macs and accounts

    private func lists(_ s: FleetStatus) -> some View {
        VStack(spacing: 8) {
            macsCard(s)
            accountsCard(s)
        }
        .padding(.horizontal, 10).padding(.top, 10).padding(.bottom, 10)
    }

    /// Opens or closes a row's details; the panel then takes its new height.
    private func toggle(_ item: AppModel.PanelItem) {
        animate(Motion.soft) { model.panelOpen = model.panelOpen == item ? nil : item }
        model.onChange?()
    }

    /// Every Mac of the fleet on one line: what it runs Claude and Codex on, and how
    /// many of its sessions are working.
    private func macsCard(_ s: FleetStatus) -> some View {
        let codex = !s.codex.isEmpty
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Col.gap) {
                Text("Macs").font(DS.font(12, .heavy)).frame(maxWidth: .infinity, alignment: .leading)
                colLabel("Claude").frame(width: Col.on, alignment: .leading)
                if codex { colLabel("Codex").frame(width: Col.on, alignment: .leading) }
                colLabel("Busy").frame(width: Col.busy, alignment: .trailing)
            }
            .padding(.horizontal, 12).padding(.top, 9).padding(.bottom, 3)
            ForEach(s.allMacs) { m in macRow(m, s, codex: codex) }
        }
        .padding(.bottom, 5)
        .panelCard(padding: 0)
    }

    private func macRow(_ m: MacStatus, _ s: FleetStatus, codex: Bool) -> some View {
        let open = model.panelOpen == .mac(m.id)
        let age = m.dataAge(now: model.now, checkedAt: s.checkedAt?.date)
        return VStack(alignment: .leading, spacing: 0) {
            Button { toggle(.mac(m.id)) } label: {
                HStack(spacing: Col.gap) {
                    HStack(spacing: 6) {
                        Circle().fill(m.online == false ? DS.bad : DS.good).frame(width: 6, height: 6)
                        Text(m.displayName).font(DS.font(12, m.isThisMac ? .heavy : .bold)).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if m.online == false {
                        Text("Not answering" + (age.map { " · read \(Fmt.age($0)) ago" } ?? ""))
                            .font(DS.font(10.5, .semibold)).foregroundStyle(DS.muted).lineLimit(1)
                    } else {
                        onAccount(m.activeAlias.flatMap { s.usage(alias: $0) }, s).frame(width: Col.on, alignment: .leading)
                        if codex { onAccount(s.codexAccount(on: m), s).frame(width: Col.on, alignment: .leading) }
                        Text("\(m.busy ?? 0)/\(m.sessions ?? 0)").font(DS.font(11, .bold)).monospacedDigit()
                            .foregroundStyle((m.busy ?? 0) > 0 ? DS.ink : DS.muted)
                            .frame(width: Col.busy, alignment: .trailing)
                    }
                }
                .padding(.horizontal, 12).frame(height: 25).contentShape(Rectangle())
            }
            .buttonStyle(.plain).hoverRow(radius: 7, inset: -5).pointingHand()
            .help(m.online == false ? "\(m.displayName) isn't answering" : "\(Fmt.count(m.sessions ?? 0, "Claude session")), \(m.busy ?? 0) busy · click for the list")
            if open {
                SessionList(mac: m, age: age, codex: codexLine(m, s)).padding(.horizontal, 12).padding(.top, 2).padding(.bottom, 6)
                    .transition(.opacity)
            }
        }
    }

    /// The account a Mac is on: its face and name.
    @ViewBuilder
    private func onAccount(_ u: UsageEntry?, _ s: FleetStatus) -> some View {
        if let u {
            HStack(spacing: 4) {
                Face(character: model.character(u.alias), mood: mood(u), size: 16)
                // The column already says Codex.
                Text(u.isCodex && u.displayName.hasPrefix("codex-") ? String(u.displayName.dropFirst(6)) : u.displayName)
                    .font(DS.font(11, .semibold)).lineLimit(1)
                    .foregroundStyle(!PanelList.hasRoom(u) ? DS.bad : DS.ink)
            }
        } else {
            Text("–").font(DS.font(11, .semibold)).foregroundStyle(DS.faint)
        }
    }

    /// "Codex: codex-work last used today 14:06" for a Mac's details.
    private func codexLine(_ m: MacStatus, _ s: FleetStatus) -> String? {
        let last = s.codex.compactMap { u in
            s.codexSeats(u).filter { $0.mac.id == m.id }.compactMap(\.seat.usedAt?.date).max().map { (u.displayName, $0) }
        }.max { $0.1 < $1.1 }
        return last.map { "Codex: \($0.0) last used \(Fmt.when($0.1, now: model.now))" }
    }

    /// Every account of every company in one table: how much is used and when it resets.
    private func accountsCard(_ s: FleetStatus) -> some View {
        let groups = PanelList.groups(s, fullAt: model.fullAt, open: model.panelUnfolded)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(groups.enumerated()), id: \.element.id) { i, g in
                if i > 0 { Divider().overlay(DS.line).padding(.horizontal, 12).padding(.top, 5) }
                // A company with one account needs no heading: its row says it all.
                if i == 0 || g.total > 1 { HStack(spacing: Col.gap) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(g.title).font(DS.font(12, .heavy))
                        Text(g.roomText).font(DS.font(10.5, .semibold)).foregroundStyle(g.withRoom == 0 ? DS.warn : DS.muted).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    if i == 0 {
                        colLabel("Used").frame(width: Col.pct, alignment: .trailing)
                        colLabel("Resets").frame(width: Col.reset, alignment: .trailing)
                    }
                }
                .padding(.horizontal, 12).padding(.top, i == 0 ? 9 : 8).padding(.bottom, 3) } else { Color.clear.frame(height: 4) }
                ForEach(g.rows) { u in accountRow(u, s) }
                if !g.folded.isEmpty { foldLine(g) }
            }
        }
        .padding(.bottom, 5)
        .panelCard(padding: 0)
    }

    private func accountRow(_ u: UsageEntry, _ s: FleetStatus) -> some View {
        let c = model.character(u.alias)
        let using = s.macsUsing(u)
        let here = u.alias == model.activeHere?.alias
        let dead = !Rules.deadOn(u.email, org: u.organizationUuid, in: s, now: model.now).isEmpty
        let old = isOld(u, s)
        return VStack(alignment: .leading, spacing: 0) {
            Button { toggle(.account(u.alias)) } label: {
                HStack(spacing: Col.gap) {
                    Face(character: c, mood: mood(u), size: 20)
                    HStack(spacing: 5) {
                        Text(u.displayName).font(DS.font(12, here ? .heavy : .bold)).lineLimit(1)
                        if !using.isEmpty {
                            HStack(spacing: 2) {
                                Image(systemName: "laptopcomputer").font(.system(size: 8.5, weight: .semibold))
                                if using.count > 1 { Text("\(using.count)").font(DS.font(9.5, .bold)) }
                            }
                            .foregroundStyle(DS.muted).fixedSize()
                            .help("In use on \(using.map(\.displayName).joined(separator: ", "))")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    TwinBar(used: u.usedPct, other: u.otherLimit?.pct, pace: using.isEmpty ? nil : u.sevenDay?.expectedPct, tint: DS.main(c))
                        .frame(width: Col.bar)
                        .opacity(old ? 0.45 : 1)
                    Text(u.usedPct.map { "\(Int($0.rounded()))%" } ?? "–").font(DS.font(12, .heavy)).monospacedDigit()
                        .foregroundStyle(old ? DS.faint : !PanelList.hasRoom(u) ? DS.bad : DS.ink)
                        .frame(width: Col.pct, alignment: .trailing)
                    Text(dead ? "Sign in" : Fmt.short(u.resetsAt, now: model.now))
                        .font(DS.font(10.5, dead ? .heavy : .semibold)).monospacedDigit().lineLimit(1)
                        .foregroundStyle(dead ? DS.bad : DS.muted)
                        .frame(width: Col.reset, alignment: .trailing)
                }
                .padding(.horizontal, 12).frame(height: 27)
                // This Mac's account, picked out in its own colour.
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(here ? DS.wash(c) : .clear).padding(.horizontal, 5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).hoverRow(radius: 8, inset: -5).pointingHand()
            .help(rowHelp(u))
            if model.panelOpen == .account(u.alias) {
                details(u, s, using).padding(.horizontal, 12).padding(.top, 3).padding(.bottom, 6).transition(.opacity)
            }
        }
    }

    private func isOld(_ u: UsageEntry, _ s: FleetStatus) -> Bool {
        !u.isGrok && (u.readAge(now: model.now, checkedAt: s.checkedAt?.date) ?? 0) > PanelList.oldReading
    }

    /// The two bars in words.
    private func rowHelp(_ u: UsageEntry) -> String {
        let main = u.usesWindows ? UsageEntry.windowName(u.codexWindow?.label) : "Week"
        return ["\(main) \(Fmt.pct(u.usedPct)) used", u.otherLimit.map { "\($0.label) \(Fmt.pct($0.pct)) (the thin bar)" }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    /// What a row leaves out: the plan, both limits, how long it lasts, where it is used,
    /// its reset coupon, and how old an old reading is.
    private func details(_ u: UsageEntry, _ s: FleetStatus, _ using: [MacStatus]) -> some View {
        let c = model.character(u.alias)
        let now = model.now
        let st = u.usesWindows ? nil : status(u, s)
        let seats = s.codexSeats(u).map(\.mac)
        let idle = seats.filter { m in !using.contains { $0.id == m.id } }.map(\.displayName)
        let usedOn = using.isEmpty ? nil : (u.isCodex ? "New sessions on " : "In use on ") + using.map(\.displayName).joined(separator: ", ")
        let lines: [String] = [
            usedOn,
            idle.isEmpty ? nil : "Signed in on " + idle.joined(separator: ", "),
            u.earlyResetText(now: now) ?? u.couponsLeftText(now: now),
            u.isGrok ? u.grokFreshness(now: now, checkedAt: s.checkedAt?.date)
                : isOld(u, s) ? u.readAge(now: now, checkedAt: s.checkedAt?.date).map { "Last read \(Fmt.age($0)) ago" } : nil,
        ].compactMap { $0 }
        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text((u.plan ?? "").isEmpty ? "Plan unknown" : u.planLabel).font(DS.font(11, .heavy))
                Spacer()
                Text(u.resetsAt.map { "Resets \(Fmt.when($0, now: now))" } ?? "Reset unknown").foregroundStyle(DS.muted)
            }
            Meter(label: u.usesWindows ? UsageEntry.windowName(u.codexWindow?.label) : "Week", used: u.usedPct,
                  pace: u.sevenDay?.expectedPct, tint: DS.main(c), big: false, track: DS.card)
            if let o = u.otherLimit {
                Meter(label: o.label, used: o.pct, pace: nil, tint: DS.main(c), big: false, light: true, track: DS.card)
            }
            if let st, st.color != DS.good || !using.isEmpty { Text(st.text).foregroundStyle(st.color == DS.good ? DS.muted : st.color) }
            ForEach(lines, id: \.self) { Text($0).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true) }
        }
        .font(DS.font(10.5, .semibold))
        .padding(.horizontal, 9).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: DS.radiusChip, style: .continuous).fill(DS.row))
    }

    /// The used-up accounts of a company on one line; a click shows their rows.
    private func foldLine(_ g: PanelList.Group) -> some View {
        let open = model.panelUnfolded.contains(g.id)
        return Button {
            animate(Motion.soft) { if open { model.panelUnfolded.remove(g.id) } else { model.panelUnfolded.insert(g.id) } }
            model.onChange?()
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: -7) {
                    ForEach(g.folded.prefix(4)) { u in
                        Face(character: model.character(u.alias), mood: .sleepy, size: 18)
                            .overlay(Circle().strokeBorder(DS.card, lineWidth: 1.5))
                    }
                }
                Text(open ? "Hide \(g.folded.count) used up"
                     : "\(g.folded.count) used up" + (g.firstBack.map { " · first back \(Fmt.when($0, now: model.now))" } ?? ""))
                    .font(DS.font(11, .semibold)).foregroundStyle(DS.muted).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(DS.faint)
                    .rotationEffect(.degrees(open ? 180 : 0))
            }
            .padding(.horizontal, 12).frame(height: 27).contentShape(Rectangle())
        }
        .buttonStyle(.plain).hoverRow(radius: 8, inset: -5).pointingHand()
        .help(g.folded.map(\.displayName).joined(separator: ", "))
    }

    private func colLabel(_ t: String) -> some View {
        Text(t).font(DS.font(10, .semibold)).foregroundStyle(DS.faint).lineLimit(1)
    }

    /// The tables' columns.
    private enum Col {
        static let gap: CGFloat = 8
        static let bar: CGFloat = 60, pct: CGFloat = 40, reset: CGFloat = 60
        static let on: CGFloat = 88, busy: CGFloat = 32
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
    /// The empty part: DS.row, or a lighter one on a grey card.
    var track: Color = DS.row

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
                    Capsule().fill(track)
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

/// A row's bar: the limit that counts, and its other limit as a thin line under it
/// (Fable, or Codex's 5-hour window), each in the usual colours.
struct TwinBar: View {
    let used: Double?
    let other: Double?
    let pace: Double?
    let tint: Color

    var body: some View {
        VStack(spacing: 2) {
            line(used, height: 5, faded: false)
            if other != nil { line(other, height: 2, faded: true) }
        }
        .accessibilityHidden(true)
    }

    private func line(_ v: Double?, height: CGFloat, faded: Bool) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(DS.ink.opacity(0.09))
                if let v, v > 0 {
                    Capsule().fill(Meter.color(v, tint: tint.opacity(faded ? 0.6 : 1)))
                        .frame(width: max(height, g.size.width * min(1, v / 100)))
                }
                if !faded, let p = pace, p > 0 {
                    Capsule().fill(DS.ink.opacity(0.55)).frame(width: 1.5, height: height + 3)
                        .offset(x: g.size.width * min(1, p / 100) - 0.75)
                }
            }
        }
        .frame(height: height)
    }
}

/// The sessions on one Mac, with context %.
struct SessionList: View {
    let mac: MacStatus
    /// How old its data is now (MacStatus.dataAge), for "last read X ago".
    var age: Double? = nil
    /// Its last Codex use, in words.
    var codex: String? = nil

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
                     : "No Claude sessions open").foregroundStyle(DS.faint)
            }
            if let codex { Text(codex).foregroundStyle(DS.muted).padding(.top, 2) }
        }
        .font(DS.font(10.5, .medium))
        .padding(7)
        .background(RoundedRectangle(cornerRadius: DS.radiusChip, style: .continuous).fill(DS.row))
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
