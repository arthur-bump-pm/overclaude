import AppKit
import OverclaudeCore
import SwiftUI
import UserNotifications

/// Settings in the panel's look: three tabs, short rows on soft cards.
struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var tab: Tab = {
        // Debug: `--settings-tab characters` opens on that tab (for screenshots).
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--settings-tab"), i + 1 < a.count,
           let t = Tab.allCases.first(where: { $0.rawValue.lowercased() == a[i + 1] }) { return t }
        return .alerts
    }()
    @State private var login = false
    @State private var notifications: Bool?
    @State private var showGrokUsage = CommandLine.arguments.contains("--connect-grok-usage")

    enum Tab: String, CaseIterable { case alerts = "Alerts", characters = "Characters", general = "General" }

    var body: some View {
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
        .environment(\.colorScheme, .light)
        .toggleStyle(.switch)
        .tint(DS.button)
        .controlSize(.small)
        .task { await checkNotifications() }
        // Back from System Settings: show the new notification state, not the old one.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await checkNotifications() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await checkNotifications() }
        }
        .onAppear { login = model.launchAtLogin }
        .sheet(isPresented: $showGrokUsage) {
            GrokUsageView(model: model).frame(minWidth: 760, minHeight: 560)
        }
    }

    private var tabs: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases, id: \.self) { t in
                Button { tab = t } label: {
                    Text(t.rawValue).font(DS.font(12, .bold))
                        .padding(.horizontal, 14).frame(height: 26)
                        .background(Capsule().fill(tab == t ? Color.white : .clear)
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
                Row("Show alerts", "Dead or ending logins, two Macs on one account, a stuck swap, a Mac that stops") {
                    Toggle("", isOn: $model.settings.enabled).labelsHidden()
                }
            }
            Card {
                Row("Quiet hours", "Only urgent ones come through; the rest wait for the summary") {
                    Toggle("", isOn: $model.settings.quietEnabled).labelsHidden()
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
                .opacity(model.settings.quietEnabled ? 1 : 0.45)
            }
            .disabled(!model.settings.enabled)
            .opacity(model.settings.enabled ? 1 : 0.5)
            Card {
                Row("Daily summary", "Which account to use first, overnight swaps, today's resets") {
                    Toggle("", isOn: $model.settings.summaryEnabled).labelsHidden()
                }
                Divider().overlay(DS.line)
                HStack(spacing: 8) {
                    Text("At").foregroundStyle(DS.muted)
                    TimeField(minutes: $model.settings.summaryAt)
                    Spacer()
                }
                .font(DS.font(12, .medium))
                .disabled(!model.settings.summaryEnabled)
                .opacity(model.settings.summaryEnabled ? 1 : 0.45)
            }
            .disabled(!model.settings.enabled)
            .opacity(model.settings.enabled ? 1 : 0.5)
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
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.bad.opacity(0.07)))
    }

    // MARK: characters

    private var characters: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Pick a character for each account. It shows in the menu bar and the panel.")
                .font(DS.font(11.5, .medium)).foregroundStyle(DS.muted)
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
                    Picker("", selection: $model.pollMinutes) {
                        Text("1 min").tag(1.0)
                        Text("2 min").tag(2.0)
                        Text("5 min").tag(5.0)
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 150)
                }
            }
            Card {
                Row("Menu bar icon", "The active account's character") {
                    Picker("", selection: $model.plainMenuIcon) {
                        Text("Colour").tag(false)
                        Text("Plain").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 150)
                }
                Divider().overlay(DS.line)
                Row("Battery meter", model.menuMeter ? "Shows the week left, draining like a battery" : "Shows the week used as a number") {
                    Toggle("", isOn: $model.menuMeter).labelsHidden()
                }
            }
            Card {
                Row((model.status?.windowAccounts.contains { $0.isGrok } ?? false) ? "Grok / Cursor usage" : "Connect Grok / Cursor", nil) {
                    SmallButton("Open") { showGrokUsage = true }
                }
            }
            Card {
                Row("Open at login", nil) {
                    Toggle("", isOn: $login).labelsHidden()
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
            Text("Huddle \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") · reads swap-guard fleet status")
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
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(DS.row))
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
                .background(Capsule().fill(.white)).overlay(Capsule().strokeBorder(DS.line))
        }.buttonStyle(.press)
    }
}

/// Minutes after midnight, edited as a time.
struct TimeField: View {
    @Binding var minutes: Int

    var body: some View {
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
