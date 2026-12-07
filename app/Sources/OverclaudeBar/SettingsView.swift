import AppKit
import OverclaudeCore
import SwiftUI
import UserNotifications

/// Settings in the panel's look: three tabs, short rows on soft cards.
struct SettingsView: View {
    @ObservedObject var model: AppModel
    /// Shown as the dashboard's Settings page (every section at once, in cards), not
    /// in its own small window with tabs.
    var page = false
    var width: CGFloat = 0
    @State private var tab: Tab = {
        // Debug: `--settings-tab characters` opens on that tab (for screenshots).
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--settings-tab"), i + 1 < a.count,
           let t = Tab.allCases.first(where: { $0.rawValue.lowercased() == a[i + 1] }) { return t }
        return .alerts
    }()
    @State private var login = false
    @State private var notifications: Bool?

    enum Tab: String, CaseIterable { case alerts = "Alerts", characters = "Characters", general = "General" }

    var body: some View {
        Group {
            if page { pageBody } else { windowBody }
        }
        .task { await checkNotifications() }
        // Back from System Settings: show the new notification state, not the old one.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await checkNotifications() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await checkNotifications() }
        }
        .onAppear { login = model.launchAtLogin }
    }

    /// The dashboard page: the same rows, each section in its own card.
    private var pageBody: some View {
        VStack(alignment: .leading, spacing: Space.gutter) {
            TabToolbar(leading: { PageTitle("Settings") }, note: "Changes save as you make them")
            Pair(width: width, lead: 0.5) {
                DashCard(title: "Alerts", sub: "What reaches you as a notification, and when") { alerts }
            } b: {
                DashCard(title: "General", sub: "How often the app reads your Macs, and how it shows") { general }
            }
            DashCard(title: "Characters", sub: "One per account, in the menu bar, the panel and here") { characters }
            HStack(spacing: 10) {
                Footnote(text: "Switching settings (auto-swap, instant swap, the wrap-up warning and the burn guard) are on the Accounts page, beside the accounts they move.")
                SmallButton("Open Accounts") { model.show(.accounts) }
            }
        }
        .padding(Space.page(width))
        .foregroundStyle(DS.ink)
    }

    private var windowBody: some View {
        VStack(spacing: 0) {
            tabs.padding(.top, 34).padding(.bottom, 14)
            Group {
                switch tab {
                case .alerts: alerts
                case .characters: characters
                case .general: general
                }
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 18)
        }
        .frame(width: 420, height: 470)
        .background(DS.card)
        .foregroundStyle(DS.ink)
        .controlSize(.small)
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases, id: \.self) { t in
                Button { tab = t } label: {
                    Text(t.rawValue).font(DS.font(12, .bold))
                        .padding(.horizontal, 14).frame(height: 26)
                        .background(Capsule().fill(tab == t ? DS.raised : .clear)
                            .shadow(color: .black.opacity(tab == t ? 0.08 : 0), radius: 2, y: 1))
                        .foregroundStyle(tab == t ? DS.ink : DS.muted)
                        .contentShape(Capsule())
                }.buttonStyle(.press)
            }
        }
        .padding(3)
        .background(Capsule().fill(DS.row))
    }

    // MARK: alerts

    private var alerts: some View {
        VStack(alignment: .leading, spacing: 12) {
            if notifications == false { notificationsOff }
            Card {
                Row("Show alerts", "Dead or ending logins, a stuck swap, a Mac that stops, and Macs sharing an account only once it won't last to its reset (sharing alone is fine)") {
                    DSSwitch(isOn: $model.settings.enabled)
                }
            }
            Card {
                Row("Quiet hours", "Only urgent ones come through; the rest wait for the summary") {
                    DSSwitch(isOn: $model.settings.quietEnabled)
                }
                Divider().overlay(DS.line)
                HStack(spacing: 8) {
                    Text("From").foregroundStyle(DS.muted)
                    TimeField(minutes: $model.settings.quietStart)
                    Text("to").foregroundStyle(DS.muted)
                    TimeField(minutes: $model.settings.quietEnd)
                    Spacer()
                }
                .font(DS.font(12, .medium))
                .disabled(!model.settings.quietEnabled)
                // Dimmed once, whichever switch turned it off.
                .opacity(model.settings.quietEnabled && model.settings.enabled ? 1 : 0.45)
            }
            .disabled(!model.settings.enabled)
            Card {
                Row("Daily summary", "Which account to use first, overnight swaps, today's resets") {
                    DSSwitch(isOn: $model.settings.summaryEnabled)
                }
                Divider().overlay(DS.line)
                HStack(spacing: 8) {
                    Text("At").foregroundStyle(DS.muted)
                    TimeField(minutes: $model.settings.summaryAt)
                    Spacer()
                }
                .font(DS.font(12, .medium))
                .disabled(!model.settings.summaryEnabled)
                .opacity(model.settings.summaryEnabled && model.settings.enabled ? 1 : 0.45)
            }
            .disabled(!model.settings.enabled)
        }
    }

    private var notificationsOff: some View {
        HStack(spacing: 9) {
            Image(systemName: "bell.slash.fill").foregroundStyle(DS.bad)
            VStack(alignment: .leading, spacing: 1) {
                Text("Notifications are off").font(DS.font(12.5, .bold))
                Text("No alerts reach you until you allow them.").font(DS.font(11, .medium)).foregroundStyle(DS.muted)
            }
            Spacer()
            SmallButton("Allow…") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(DS.bad.opacity(0.07)))
    }

    // MARK: characters

    private var characters: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !page {
                Text("Pick a character for each account. It shows in the menu bar and the panel.")
                    .font(DS.font(11.5, .medium)).foregroundStyle(DS.muted)
            }
            if let s = model.status {
                Card(spacing: 0) {
                    let aliases = Rules.sortedAccounts(s).map(\.alias)
                    ForEach(Array(aliases.enumerated()), id: \.element) { i, alias in
                        if i > 0 { Divider().overlay(DS.line) }
                        HStack(spacing: 10) {
                            let entry = s.usage(alias: alias)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry?.displayName ?? alias).font(DS.font(12.5, .bold)).lineLimit(1)
                                Text(entry?.planLabel ?? "Plan unknown").font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                            }
                            Spacer(minLength: 6)
                            FlowLayout(spacing: 5) {
                                ForEach(OverclaudeCore.Character.builtIns + Set(model.crew.values).filter { $0.robotNumber != nil }.sorted { $0.rawValue < $1.rawValue }, id: \.self) { c in
                                    let on = model.character(alias) == c
                                    Button { model.chooseCharacter(c, for: alias) } label: {
                                        Face(character: c, mood: .happy, size: 26)
                                            .overlay(Circle().strokeBorder(on ? DS.ink : .clear, lineWidth: 2).padding(-3))
                                            .opacity(on ? 1 : 0.55)
                                    }
                                    .buttonStyle(.press)
                                    .help(c.displayName)
                                }
                            }
                        }
                        .padding(.vertical, 8)
                    }
                }
            } else {
                Card {
                    HStack(spacing: 10) {
                        if model.loading { PixelLoader(dot: 4, gap: 2) }
                        Text(model.loading ? "Reading your accounts…" : (model.error != nil ? "Couldn't read your accounts yet." : "Your accounts show here once the first reading is in."))
                            .font(DS.font(12, .medium)).foregroundStyle(DS.muted)
                        Spacer()
                        if !model.loading { SmallButton("Read now") { Task { await model.refresh() } } }
                    }
                }
            }
        }
    }

    // MARK: general

    private var general: some View {
        VStack(alignment: .leading, spacing: 12) {
            Card {
                Row("Check every", "How often the app reads all your Macs") {
                    Segmented(options: [(1.0, "1 min"), (2.0, "2 min"), (5.0, "5 min")], selection: $model.pollMinutes, height: 26)
                        .fixedSize()
                }
            }
            Card {
                Row("Menu bar icon", "The active account's character") {
                    Segmented(options: [(false, "Colour"), (true, "Plain")], selection: $model.plainMenuIcon, height: 26)
                        .fixedSize()
                }
                Divider().overlay(DS.line)
                Row("Menu bar shows", model.menuMeter ? "The week left, as a % and a draining meter" : "The week used, as a %") {
                    Segmented(options: [(true, "Week left"), (false, "Week used")], selection: $model.menuMeter, height: 26, track: DS.row)
                        .fixedSize()
                }
            }
            Card {
                let connected = GrokDashboardSync.shared.connected || (model.status?.windowAccounts.contains { $0.isGrok } ?? false)
                Row("Grok usage", connected ? "Its weekly use (read from Cursor) shows beside your accounts" : "Show Grok's weekly use, read from Cursor, beside your accounts") {
                    SmallButton(connected ? "Manage…" : "Connect…") { GrokUsageWindow.show(model: model) }
                }
            }
            Card {
                Row("Open at login", nil) {
                    DSSwitch(isOn: $login)
                        .onChange(of: login) { _, v in if v != model.launchAtLogin { model.launchAtLogin = v } }
                }
            }
            Card {
                Row("Notifications", notifications == true ? "Allowed" : (notifications == false ? "Off: alerts can't reach you" : "Checking…")) {
                    HStack(spacing: 6) {
                        if notifications == true { SmallButton("Send test") { Notifier.test() } }
                        SmallButton("Open") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                        }
                    }
                }
            }
            Text("Huddle \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · reads all your Macs over the network")
                .font(DS.font(10.5, .medium)).foregroundStyle(DS.faint)
                .frame(maxWidth: .infinity)
        }
    }

    private func checkNotifications() async {
        notifications = await Notifier.authorized()
    }
}

/// A soft grey card holding rows.
struct Card<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: Content
    init(spacing: CGFloat = 10, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: spacing) { content }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: DS.radiusSmall, style: .continuous).fill(DS.row))
    }
}

/// A title, an optional line under it, and a control on the right.
struct Row<Control: View>: View {
    let title: String
    let detail: String?
    @ViewBuilder var control: Control
    init(_ title: String, _ detail: String?, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }
    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(DS.font(12.5, .bold))
                if let detail {
                    Text(detail).font(DS.font(10.5, .medium)).foregroundStyle(DS.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            control
        }
    }
}

struct SmallButton: View {
    let title: String
    let action: () -> Void
    init(_ title: String, action: @escaping () -> Void) { self.title = title; self.action = action }
    var body: some View {
        Button(action: action) {
            Text(title).font(DS.font(11.5, .bold)).padding(.horizontal, 11).frame(height: 24)
                .background(Capsule().fill(DS.card)).overlay(Capsule().strokeBorder(DS.line))
        }.buttonStyle(.press)
    }
}

/// Minutes after midnight, edited as a time.
struct TimeField: View {
    @Binding var minutes: Int
    @Environment(\.motionOff) private var picture

    var body: some View {
        // A picture of the page can't draw the system time field: the time as text.
        if picture {
            Text(String(format: "%02d:%02d", minutes / 60, minutes % 60)).font(DS.font(12, .bold)).monospacedDigit()
                .padding(.horizontal, 8).frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(DS.card))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(DS.line))
        } else {
            picker
        }
    }

    private var picker: some View {
        DatePicker("", selection: Binding(
            get: { Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date() },
            set: { d in
                let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                minutes = (c.hour ?? 0) * 60 + (c.minute ?? 0)
            }), displayedComponents: .hourAndMinute)
        .labelsHidden()
        .datePickerStyle(.stepperField)
        .fixedSize()
    }
}
