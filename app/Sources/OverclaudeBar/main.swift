import AppKit
import OverclaudeCore
import SwiftUI

/// Menu bar item + its panel. `--preview <fleet.json>` opens the panel in a window
/// with that data (for screenshots); `--replay-alerts <fleet.json>` posts every alert
/// rule from it once.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var item: NSStatusItem!
    let panel = FloatingPanel()
    var host: NSHostingController<PanelView>!
    var outsideClick: Any?
    var model: AppModel!
    var settingsWindow: NSWindow?
    var previewWindow: NSWindow?
    var dashboardWindow: NSWindow?

    func applicationDidFinishLaunching(_ note: Notification) {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--glyph"), i + 2 < args.count {
            renderGlyph(fixture: args[i + 1], out: args[i + 2])
            NSApp.terminate(nil)
            return
        }
        if let i = args.firstIndex(of: "--shots"), i + 2 < args.count {
            // Debug: the panel (and its confirm-in-place) in light and dark, from a fixture,
            // to PNGs in a folder. Nothing live runs: a preview model, no reads, no writes.
            Self.renderShots(fixture: args[i + 1], dir: args[i + 2])
            NSApp.terminate(nil)
            return
        }
        if let i = args.firstIndex(of: "--preview"), i + 1 < args.count {
            showPreview(path: args[i + 1])
            return
        }
        model = AppModel()
        if args.contains("--actions-selftest") {
            // Debug: every action once, with actions off (each prints what it would run).
            Task { @MainActor in await Self.actionsSelftest(model); NSApp.terminate(nil) }
            return
        }
        installMenu()
        Notifier.shared.model = model
        Notifier.shared.onOpen = { [weak self] in self?.showPopover() }
        Notifier.shared.onOpenDashboard = { [weak self] in self?.openDashboard() }
        Notifier.shared.setUp()
        if let i = args.firstIndex(of: "--replay-alerts"), i + 1 < args.count,
           let d = FileManager.default.contents(atPath: args[i + 1]), let s = try? FleetStatus.decode(d) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self.model.replayAlerts(s) }
        }

        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        host = NSHostingController(rootView: PanelView(model: model, openSettings: { [weak self] in self?.openSettings() },
                                                        openDashboard: { [weak self] in self?.openDashboard() }))
        host.sizingOptions = []          // the panel's frame is set in layoutPanel()
        panel.contentViewController = host
        panel.onCancel = { [weak self] in self?.closePanel() }
        panel.onResignKey = { [weak self] in self?.closePanel() }
        model.onChange = { [weak self] in
            self?.updateItem()
            if self?.panel.isVisible == true { self?.layoutPanel() }
        }
        updateItem()
        model.start()
        // Debug: `--test-notification` posts the sample alert at launch.
        if CommandLine.arguments.contains("--test-notification") { Notifier.test() }
        // Debug: open the panel or Settings once the first reading is in.
        if args.contains("--open-panel") { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.showPopover() } }
        if args.contains("--open-settings") { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { self.openSettings() } }
        if args.contains("--connect-grok-usage") { DispatchQueue.main.asyncAfter(deadline: .now() + 6) { GrokUsageWindow.show(model: self.model) } }
        if let i = args.firstIndex(of: "--dashboard-png"), i + 1 < args.count {
            // Debug: the whole dashboard, unscrolled, to a PNG once the data is in.
            model.dashboardOpen = true
            Task { @MainActor in
                let hist = args.contains("--dashboard-history"), burn = args.contains("--dashboard-burn")
                // --dashboard-loading: the Burn tab as it looks during its first read.
                let fake = args.contains("--dashboard-loading")
                if let j = args.firstIndex(of: "--dashboard-days"), j + 1 < args.count, let d = Int(args[j + 1]) { model.insightsDays = d }
                if hist || burn { model.loadInsights() }  // Burn's time chart reads History's hours
                let accounts = model.page == .accounts
                if accounts { model.loadControls() }
                // --burn-json <file>: the Burn tab from a saved `swap-guard burn` answer (no read).
                if let j = args.firstIndex(of: "--burn-json"), j + 1 < args.count,
                   let d = try? Data(contentsOf: URL(fileURLWithPath: args[j + 1])), let saved = try? Burn.decode(d) {
                    model.burn = saved; model.insightsDays = saved.days; model.loadInsights()
                }
                if burn && !fake && model.burn == nil { model.burnShown = true; model.loadBurn() }
                if burn && !fake { model.burnShown = true }
                for _ in 0..<420 where model.status == nil || model.history == nil || model.loading || (hist && model.insights == nil) || (burn && !fake && (model.burn == nil || model.insights == nil)) {
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                    if !model.loading && model.history == nil { model.dashboardOpened() }
                }
                for _ in 0..<30 where accounts && model.controls.instant == nil && model.controls.error == nil {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                // --dashboard-confirm: the confirm card for switching this Mac to the first
                // other account signed in here (its check runs for real; it only reads).
                if args.contains("--dashboard-confirm"), let s = model.status, let here = s.thisMac,
                   let u = s.accounts.first(where: { u in u.alias != here.activeAlias && (here.accounts ?? []).contains { $0.isAccount(u) } }) {
                    model.askMove(here, to: u)
                    for _ in 0..<60 where model.pendingMove?.verdict == nil { try? await Task.sleep(nanoseconds: 500_000_000) }
                }
                // --dashboard-renew: the renew card for the most urgent login (it only shows steps).
                if args.contains("--dashboard-renew"), let s = model.status, let i = Rules.loginIssues(s, now: Date()).first {
                    model.renewing = i
                }
                // --dashboard-renew-remote <idle|running|done|failed|oldkit>: the renew card
                // for a made-up dead login on another Mac, in that phase (nothing is run).
                if let j = args.firstIndex(of: "--dashboard-renew-remote"), j + 1 < args.count {
                    let phase = args[j + 1]
                    let i = LoginIssue(mac: "studio", isThisMac: false, alias: "work", email: "name@example.com", number: 3,
                                       ends: Date().addingTimeInterval(-3600), dead: true, active: false,
                                       host: "studio", kit: phase == "oldkit" ? "1.15.0" : "1.16.0")
                    model.renewing = i
                    switch phase {
                    case "running": model.remoteLogin = RemoteLoginState(issue: i, phase: .running)
                    case "done": model.remoteLogin = RemoteLoginState(issue: i, phase: .done)
                    case "failed": model.remoteLogin = RemoteLoginState(issue: i, phase: .failed("Nobody signed in within 10 minutes. Nothing was changed."))
                    default: break
                    }
                }
                // --dashboard-restart <ask|running|login|done|failed>: the Restart card for a
                // made-up Mac, in that phase (nothing is run).
                if let j = args.firstIndex(of: "--dashboard-restart"), j + 1 < args.count {
                    model.restart = Self.sampleRestart(args[j + 1])
                }
                if fake { model.burnShown = true; model.burn = nil; model.loadingBurn = true; model.burnSince = Date().addingTimeInterval(-12.4) }
                // --dashboard-failed: the tab's read came back empty (no numbers at all);
                // --dashboard-failed-range: a new range failed while the old one is on screen;
                // --dashboard-update-failed: a refresh failed with numbers on screen.
                if args.contains("--dashboard-failed") || args.contains("--dashboard-failed-range") { model.holdLoads = true }
                if args.contains("--dashboard-failed") {
                    if burn { model.burn = nil; model.loadingBurn = false; model.burnFailed = true }
                    if hist { model.insights = nil; model.loadingInsights = false; model.insightsFailed = true }
                }
                if args.contains("--dashboard-failed-range") {
                    model.holdLoads = true
                    model.insightsDays = 30
                    model.loadingBurn = false; model.loadingInsights = false; model.burnFailed = true; model.insightsFailed = true
                }
                if args.contains("--dashboard-update-failed") { model.error = "Couldn't read fleet status: timed out after 60 s" }
                // --history-filter "account=work,mac=hub,days=2,hours=13-18,weekday=Tue": the
                // History tab narrowed as if picked by hand (days=N: the last N whole days).
                // --history-open-session: the top session opened under its row.
                if let j = args.firstIndex(of: "--history-filter"), j + 1 < args.count {
                    model.historyFilter = Self.historyFilter(args[j + 1], now: Date())
                }
                if args.contains("--history-open-session") { model.historyOpenSession = model.activitySummary?.sessions.first?.id }
                var width = DashboardView.size.width
                if let j = args.firstIndex(of: "--dashboard-width"), j + 1 < args.count, let v = Double(args[j + 1]) { width = v }
                // --dashboard-dark: the same render in dark mode.
                let dark = args.contains("--dashboard-dark")
                NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                    let r = ImageRenderer(content: DashboardView(model: model, scrolls: false, fixedWidth: width)
                        .environment(\.colorScheme, dark ? .dark : .light).environment(\.motionOff, true))
                    r.scale = 2
                    if let img = r.nsImage, let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t) {
                        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
                    }
                }
                NSApp.terminate(nil)
            }
        }
        if let i = args.firstIndex(of: "--panel-png"), i + 1 < args.count {
            // Debug: the panel to a PNG (--panel-error: as it looks when the read failed).
            Task { @MainActor in
                for _ in 0..<120 where model.status == nil || model.loading { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                if args.contains("--panel-error") { model.status = nil; model.error = "Couldn't read fleet status: timed out after 60 s" }
                if args.contains("--panel-update-failed") { model.error = "Couldn't read fleet status: timed out after 60 s" }
                let r = ImageRenderer(content: PanelView(model: model).environment(\.motionOff, true))
                r.scale = 2
                if let img = r.nsImage, let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
                }
                NSApp.terminate(nil)
            }
        }
        if let i = args.firstIndex(of: "--settings-png"), i + 1 < args.count {
            Task { @MainActor in
                for _ in 0..<120 where model.status == nil || model.loading { try? await Task.sleep(nanoseconds: 1_000_000_000) }
                let r = ImageRenderer(content: SettingsView(model: model).environment(\.motionOff, true))
                r.scale = 2
                if let img = r.nsImage, let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t) {
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[i + 1]))
                }
                NSApp.terminate(nil)
            }
        }
        if args.contains("--open-dashboard") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { self.openDashboard() } }
    }

    /// Opening the app again (Finder, Spotlight, `open`) shows the dashboard, since the
    /// menu bar icon may be hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if model != nil { openDashboard() }
        return false
    }

    func openDashboard() {
        closePanel()
        if dashboardWindow == nil {
            let host = NSHostingController(rootView: DashboardView(model: model))
            host.sizingOptions = []
            let w = NSWindow(contentViewController: host)
            w.title = "Huddle"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            // Follows the system appearance, like the panel (U37).
            w.backgroundColor = DS.canvasNS
            w.setContentSize(DashboardView.size)
            w.isReleasedWhenClosed = false
            w.center()
            dashboardWindow = w
            // Closing drops the window and the history, so nothing is kept while it's shut.
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.model.dashboardOpen = false
                    self?.dashboardWindow?.contentViewController = nil
                    self?.dashboardWindow = nil
                }
            }
            model.dashboardOpened()
        }
        NSApp.activate(ignoringOtherApps: true)
        dashboardWindow?.makeKeyAndOrderFront(nil)
        dashboardWindow?.orderFrontRegardless()
    }

    /// A small menu so the usual keys work in the windows: ⌘, Settings, ⌘R refresh,
    /// ⌘W close, ⌘M minimize, ⌘Q quit, and undo/cut/copy/paste/select all in text. Not shown (the app has no Dock
    /// icon), only listened to.
    func installMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem(); main.addItem(appItem)
        let app = NSMenu()
        app.addItem(withTitle: "Settings…", action: #selector(menuSettings), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Dashboard", action: #selector(menuDashboard), keyEquivalent: "d").target = self
        app.addItem(withTitle: "Refresh", action: #selector(menuRefresh), keyEquivalent: "r").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Quit Huddle", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = app
        let editItem = NSMenuItem(); main.addItem(editItem)
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        let winItem = NSMenuItem(); main.addItem(winItem)
        let win = NSMenu(title: "Window")
        win.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        win.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        winItem.submenu = win
        NSApp.mainMenu = main
    }
    @objc func menuSettings() { openSettings() }
    @objc func menuDashboard() { openDashboard() }
    @objc func menuRefresh() { model?.refreshAll() }

    func applicationWillTerminate(_ notification: Notification) {
        SwapGuard.clearHeartbeat()
    }

    @objc func toggle() {
        panel.isVisible ? closePanel() : showPopover()
    }

    /// Where the panel hangs from: the menu bar icon when it is on a screen; when a
    /// menu bar manager keeps it off-screen, the right end of the menu bar of the
    /// screen under the pointer.
    private func anchor() -> (rect: NSRect, screen: NSScreen?) {
        if let b = item?.button, let w = b.window {
            let r = w.convertToScreen(b.convert(b.bounds, to: nil))
            if let sc = NSScreen.screens.first(where: { $0.frame.contains(NSPoint(x: r.midX, y: r.midY)) }) {
                return (r, sc)
            }
        }
        let mouse = NSEvent.mouseLocation
        let sc = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let f = sc?.frame ?? .zero, v = sc?.visibleFrame ?? .zero
        return (NSRect(x: f.maxX - 200, y: v.maxY, width: 1, height: f.maxY - v.maxY), sc)
    }

    /// Sizes the panel to its content and hangs it under the icon, kept on screen;
    /// content taller than the room below the menu bar scrolls.
    func layoutPanel() {
        let (a, sc) = anchor()
        let visible = sc?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let room = min(a.minY - 6 - visible.minY - 8, PanelView.tallest)
        let natural = NSHostingView(rootView: PanelView(model: model)).fittingSize.height
        let open: () -> Void = { [weak self] in self?.openSettings() }
        let dash: () -> Void = { [weak self] in self?.openDashboard() }
        var maxH: CGFloat? = nil
        if natural > room {
            // The headline and the footer stay; the Macs and accounts scroll in what's left.
            let chrome = NSHostingView(rootView: PanelView(model: model, maxHeight: 0)).fittingSize.height
            maxH = max(120, room - chrome)
        }
        if host.rootView.maxHeight != maxH { host.rootView = PanelView(model: model, openSettings: open, openDashboard: dash, maxHeight: maxH) }
        let size = NSSize(width: PanelView.width, height: min(natural, room))
        var x = a.midX - size.width / 2
        x = min(max(x, visible.minX + 8), visible.maxX - size.width - 8)
        panel.setFrame(NSRect(x: x, y: a.minY - size.height - 6, width: size.width, height: size.height), display: true)
    }

    func showPopover() {
        guard !panel.isVisible else { panel.makeKeyAndOrderFront(nil); return }
        model.panelOpened()
        model.panelVisible = true
        layoutPanel()
        panel.makeKeyAndOrderFront(nil)
        item?.button?.highlight(true)
        if outsideClick == nil {
            outsideClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in self?.closePanel() }
            }
        }
    }

    func closePanel() {
        panel.orderOut(nil)
        // A confirm opened in the panel goes with it (one already switching keeps going).
        model?.cancelMove(origin: .panel)
        if model?.panelVisible == true { model.panelVisible = false }
        model?.panelOpen = nil
        model?.panelUnfolded = []
        item?.button?.highlight(false)
        if let m = outsideClick { NSEvent.removeMonitor(m); outsideClick = nil }
    }

    /// Settings is a page of the dashboard (⌘, and the panel's gear open it there).
    func openSettings() {
        model.show(.settings)
        openDashboard()
    }

    /// The old small Settings window (kept for `--settings-png`'s look; not opened).
    func openSettingsWindow() {
        closePanel()
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView(model: model))
            let w = NSWindow(contentViewController: host)
            w.title = "Huddle Settings"
            w.styleMask = [.titled, .closable, .miniaturizable, .fullSizeContentView]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.backgroundColor = DS.cardNS
            w.setContentSize(NSSize(width: 420, height: 470))
            w.isReleasedWhenClosed = false
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        if let w = settingsWindow, let sc = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main {
            let v = sc.visibleFrame
            w.setFrameOrigin(NSPoint(x: v.midX - w.frame.width / 2, y: v.midY - w.frame.height / 2))
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
        settingsWindow?.orderFrontRegardless()
    }

    /// The menu bar item: the active account's silhouette and its % used, an arrow to
    /// the suggested account when there is a move to make, a red dot when something
    /// needs you.
    func updateItem() {
        guard let b = item?.button else { return }
        let a = model.activeHere
        var c = a.map { model.character($0.alias) }
        // Debug: `--menu-character pip [--menu-plain]` shows that character in the menu bar (nothing is saved).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--menu-character"), i + 1 < args.count,
           let o = OverclaudeCore.Character(rawValue: args[i + 1]) { c = o }
        let used = a.flatMap { $0.sevenDay?.pct }
        let sug = model.suggestion
        // The arrow is for this Mac's own move; a move elsewhere shows as the red dot.
        let target = sug.flatMap { $0.moveTarget == "local" ? model.character($0.to) : nil }
        // The meter fills with the week left, like a battery draining (or with the week used).
        let usedMode = args.contains("--meter-used")
        let left = used.map { max(0, 100 - $0) }
        let shown = usedMode || !model.menuMeter ? used : left
        let meter = model.menuMeter ? (usedMode ? used : left).map { $0 / 100 } : nil
        b.image = MenuGlyph.image(active: c, text: shown.map { "\(Int($0.rounded()))%" } ?? (model.error != nil ? "!" : "…"),
                                  target: target, dot: model.needsYou, plain: model.plainMenuIcon || args.contains("--menu-plain"),
                                  meter: meter, used: used)
        b.toolTip = a.map { "\($0.displayName): \(shown.map { "\(Int($0.rounded()))%" } ?? "–") of the week \(shown == used ? "used" : "left")" + (sug.map { " · move \($0.mac) → \($0.to)" } ?? "") } ?? "Huddle"
    }

    /// Writes the menu bar item, light and dark, to a PNG (for checking the glyph).
    func renderGlyph(fixture: String, out: String) {
        model = AppModel(preview: true)
        guard let d = FileManager.default.contents(atPath: fixture), let s = try? FleetStatus.decode(d) else { return }
        model.load(fixture: s)
        let a = model.activeHere
        let sug = model.suggestion
        let img = MenuGlyph.image(active: a.map { model.character($0.alias) }, text: a.flatMap { $0.sevenDay?.pct }.map { "\(Int($0.rounded()))%" } ?? "…",
                                  target: sug.flatMap { $0.moveTarget == "local" ? model.character($0.to) : nil }, dot: model.needsYou,
                                  plain: CommandLine.arguments.contains("--menu-plain"))
        let scale: CGFloat = 4
        let w = Int((img.size.width + 16) * scale), h = Int((img.size.height + 8) * scale)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h * 2, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (i, name) in [NSAppearance.Name.darkAqua, .aqua].enumerated() {
            NSAppearance(named: name)!.performAsCurrentDrawingAppearance {
                (i == 0 ? NSColor.black : NSColor(white: 0.93, alpha: 1)).setFill()
                NSRect(x: 0, y: CGFloat(i * h), width: CGFloat(w), height: CGFloat(h)).fill()
                img.draw(in: NSRect(x: 8 * scale, y: CGFloat(i * h) + 4 * scale, width: img.size.width * scale, height: img.size.height * scale))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))
    }

    /// `--shots <fleet.json> <dir>`: light.png, dark.png, confirm-light.png, confirm-dark.png
    /// (the panel's confirm-in-place, with a busy check), plus a refused confirm, the undo
    /// banner and the dashboard's Now and Accounts pages, each in both appearances. With an
    /// insights.json (`swap-guard insights`) beside the fixture the History page too, and
    /// a usage-history.json (`swap-guard usage-history`) fills in the swaps on Now.
    static func renderShots(fixture: String, dir: String) {
        guard let d = FileManager.default.contents(atPath: fixture), let s = try? FleetStatus.decode(d) else {
            FileHandle.standardError.write(Data("can't read \(fixture)\n".utf8)); return
        }
        let model = AppModel(preview: true)
        model.holdLoads = true
        model.load(fixture: s)
        model.now = Date()
        func png<V: View>(_ v: V, _ name: String) {
            for dark in [false, true] {
                NSAppearance(named: dark ? .darkAqua : .aqua)!.performAsCurrentDrawingAppearance {
                    let r = ImageRenderer(content: v.environment(\.colorScheme, dark ? .dark : .light).environment(\.motionOff, true))
                    r.scale = 2
                    let file = URL(fileURLWithPath: dir).appendingPathComponent("\(name)\(name.isEmpty ? "" : "-")\(dark ? "dark" : "light").png")
                    if let img = r.nsImage, let t = img.tiffRepresentation, let rep = NSBitmapImageRep(data: t) {
                        try? rep.representation(using: .png, properties: [:])?.write(to: file)
                    }
                }
            }
        }
        // The panel sits on a backdrop like the desktop under it, so its edge shows.
        func panel() -> some View { PanelView(model: model).padding(16).background(Color(light: 0xDADDE3, dark: 0x0C0D10)) }
        png(panel(), "")
        // More than fits: the panel at its full height, as the menu bar shows it (a scrolling
        // list isn't drawn by ImageRenderer, so this one comes from an off-screen view).
        let natural = NSHostingView(rootView: PanelView(model: model)).fittingSize.height
        if natural > PanelView.tallest {
            let chrome = NSHostingView(rootView: PanelView(model: model, maxHeight: 0)).fittingSize.height
            let v = NSHostingView(rootView: PanelView(model: model, maxHeight: PanelView.tallest - chrome).environment(\.motionOff, true))
            v.frame = NSRect(x: 0, y: 0, width: PanelView.width, height: PanelView.tallest)
            let w = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w.contentView = v
            v.layoutSubtreeIfNeeded()
            if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("full.png"))
            }
        }
        // A row's details: this Mac's account, a Codex account, this Mac.
        for (name, item) in [("open-account", model.activeHere.map { AppModel.PanelItem.account($0.alias) }),
                             ("open-codex", s.codex.last.map { .account($0.alias) }), ("open-mac", s.thisMac.map { .mac($0.id) })] {
            guard let item else { continue }
            model.panelOpen = item
            png(panel(), name)
        }
        model.panelOpen = nil
        if let here = s.thisMac, let sug = model.suggestion, let u = s.usage(alias: sug.to) {
            var r = MoveRequest(origin: .panel, mac: here, to: u)
            r.verdict = "busy"; r.detail = MoveCheck.plain("busy", raw: nil, busy: r.busy)
            model.pendingMove = r
            png(panel(), "confirm")
            var ok = MoveRequest(origin: .panel, mac: here, to: u)
            ok.verdict = "ok"; ok.detail = MoveCheck.plain("ok", raw: nil, busy: 0)
            model.pendingMove = ok
            png(panel(), "confirm-ok")
            var refused = MoveRequest(origin: .panel, mac: here, to: u)
            refused.verdict = "relogin-required"; refused.detail = MoveCheck.plain("relogin-required", raw: nil, busy: 0)
            model.pendingMove = refused
            png(panel(), "confirm-refused")
            model.pendingMove = nil
            model.undo = UndoRecord(mac: here.displayName, moveTarget: "local", from: sug.from, to: sug.to, fromEmail: "", toEmail: "",
                                    sessions: here.sessions ?? 0, until: Date() + 512)
            png(panel(), "undo")
            model.undo = nil
        }
        model.page = .now
        let beside = URL(fileURLWithPath: fixture).deletingLastPathComponent()
        model.history = (try? Data(contentsOf: beside.appendingPathComponent("usage-history.json"))).flatMap { try? History.decode($0) }
        png(DashboardView(model: model, scrolls: false, fixedWidth: 1000), "dashboard-now")
        model.page = .accounts
        png(DashboardView(model: model, scrolls: false, fixedWidth: 1000), "dashboard-accounts")
        if let i = (try? Data(contentsOf: beside.appendingPathComponent("insights.json"))).flatMap({ try? Insights.decode($0) }) {
            model.insightsDays = i.days
            model.insights = i
            model.page = .history
            png(DashboardView(model: model, scrolls: false, fixedWidth: 1000), "dashboard-history")
        }
    }

    func showPreview(path: String) {
        model = AppModel(preview: true)
        if let d = FileManager.default.contents(atPath: path), let s = try? FleetStatus.decode(d) {
            model.load(fixture: s)
        } else {
            model.error = "Couldn't read \(path)"
        }
        let host = NSHostingController(rootView: PanelView(model: model))
        let w = NSWindow(contentViewController: host)
        w.title = "Huddle preview"
        w.styleMask = [.titled, .closable, .resizable]
        w.setContentSize(host.view.fittingSize)
        w.center()
        w.makeKeyAndOrderFront(nil)
        previewWindow = w
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}

/// A borderless panel with rounded corners that can take the keyboard without
/// making the app active.
final class FloatingPanel: NSPanel {
    var onCancel: (() -> Void)?
    var onResignKey: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .statusBar
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        isMovable = false
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override func resignKey() { super.resignKey(); onResignKey?() }
}

enum MenuGlyph {
    /// `meter`: how full to draw the battery-style meter (0…1), nil for none. `used` (0…100) picks its colour.
    static func image(active: OverclaudeCore.Character?, text: String, target: OverclaudeCore.Character?, dot: Bool, plain: Bool = false,
                      meter: Double? = nil, used: Double? = nil) -> NSImage {
        // The same size and weight as the battery percentage beside it.
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let textSize = (text as NSString).size(withAttributes: [.font: font])
        // The character is drawn at nearly the full menu bar height so it reads beside the number.
        let g: CGFloat = 21, h: CGFloat = 22
        var w: CGFloat = g + 3 + ceil(textSize.width)
        let mw: CGFloat = 24   // the meter: a 21 pt body and its nub, like the battery's
        if meter != nil { w += 4 + mw }
        if target != nil { w += 4 + 10 + 3 + g }
        let size = NSSize(width: w, height: h)
        return NSImage(size: size, flipped: false) { _ in
            let ink = NSColor.labelColor
            var x: CGFloat = 0
            func glyph(_ c: OverclaudeCore.Character?, at x: CGFloat) {
                let r = NSRect(x: x, y: (h - g) / 2, width: g, height: g)
                if let c, !plain, let img = Art.glyph(c) {
                    // A small flat drawing of the character in its own colours.
                    img.draw(in: r)
                } else if let c, let m = Art.glyphMask(c), let ctx = NSGraphicsContext.current?.cgContext {
                    // Plain: the character's shape in the menu bar's ink, eyes and the rest cut out.
                    ctx.saveGState()
                    ctx.clip(to: r, mask: m)
                    ink.setFill()
                    r.fill()
                    ctx.restoreGState()
                } else {
                    ink.setFill()
                    NSBezierPath(ovalIn: r.insetBy(dx: 2, dy: 2)).fill()
                }
            }
            // Like the battery: the percentage first, then the character and its meter.
            (text as NSString).draw(at: NSPoint(x: x, y: (h - textSize.height) / 2), withAttributes: [.font: font, .foregroundColor: ink])
            x += ceil(textSize.width) + 3
            glyph(active, at: x)
            if dot {
                NSColor.systemRed.setFill()
                NSBezierPath(ovalIn: NSRect(x: x + g - 6.5, y: h - 7, width: 6.5, height: 6.5)).fill()
            }
            x += g
            if let meter {
                x += 4
                let body = NSRect(x: x + 0.5, y: (h - 11) / 2, width: mw - 2.5, height: 11)
                let rim = NSBezierPath(roundedRect: body, xRadius: 3.2, yRadius: 3.2)
                rim.lineWidth = 1
                ink.withAlphaComponent(0.45).setStroke(); rim.stroke()
                ink.withAlphaComponent(0.45).setFill()
                NSBezierPath(roundedRect: NSRect(x: body.maxX + 0.8, y: h / 2 - 2, width: 1.6, height: 4), xRadius: 0.8, yRadius: 0.8).fill()
                let inner = body.insetBy(dx: 2, dy: 2)
                let f = max(0, min(1, meter))
                if f > 0 {
                    // White (the menu bar's ink) like the battery; orange near the limit, red at it.
                    let u = used ?? 0
                    (u >= 95 ? NSColor.systemRed : u >= 85 ? NSColor.systemOrange : ink).setFill()
                    NSBezierPath(roundedRect: NSRect(x: inner.minX, y: inner.minY, width: max(2, inner.width * f), height: inner.height),
                                 xRadius: 1.6, yRadius: 1.6).fill()
                }
                x += mw
            }
            if let target {
                x += 4
                let arrow = NSBezierPath()
                let m = h / 2
                arrow.move(to: NSPoint(x: x, y: m)); arrow.line(to: NSPoint(x: x + 9, y: m))
                arrow.move(to: NSPoint(x: x + 5.5, y: m + 3.5)); arrow.line(to: NSPoint(x: x + 9, y: m)); arrow.line(to: NSPoint(x: x + 5.5, y: m - 3.5))
                arrow.lineWidth = 1.6; arrow.lineCapStyle = .round; arrow.lineJoinStyle = .round
                ink.setStroke(); arrow.stroke()
                x += 10 + 3
                glyph(target, at: x)
            }
            return true
        }
    }
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    withExtendedLifetime(delegate) { app.run() }
}

extension AppDelegate {
    static func sampleRestart(_ phase: String) -> RestartRun {
        var r = RestartRun(host: "studio.sample", name: "studio")
        r.check = RestartCheck(host: "studio", ok: true, user: "name", filevault: true, busy: 2, backup: "hub", ask: "The team said it is ready")
        if phase == "ask" { return r }
        var lines = [("check", "done", "studio can be restarted and unlocks its own disk."), ("password", "done", "The password is right."),
                     ("restart", "done", "The restart was sent.")]
        switch phase {
        case "running": lines.append(("wait", "running", "Waiting for studio to come back (up to 10 minutes)…"))
        case "failed": lines.append(("wait", "failed", "studio did not come back within 10 minutes. On hub (same network), sign in to studio over SSH and type the password."))
        default:
            lines += [("wait", "done", "studio is back after 79 seconds."), ("claude", "needs-user", "The keychain on studio is still locked. In a terminal there (T3's, if Claude runs in T3), run the unlock command."),
                      phase == "login" ? ("login", "needs-user", "Log in on the screen of studio: its scheduled jobs and apps start with that.") : ("login", "done", "name is logged in on the screen.")]
            if phase == "done" { lines.append(("summary", "done", "studio restarted. Back: T3, Scheduled jobs (40 of 40). Not back yet: Docker.")) }
        }
        var p = RestartProgress()
        for (s, st, d) in lines {
            var o: [String: Any] = ["step": s, "state": st, "detail": d]
            if s == "claude" { o["copy"] = "security unlock-keychain" }
            if s == "login" && st == "needs-user" { o["open"] = "vnc://name@studio" }
            if s == "summary" { o["back"] = ["T3"]; o["missing"] = ["Docker"] }
            if let j = try? JSONSerialization.data(withJSONObject: o), let e = RestartEvent.decode(j) { p.apply(e) }
        }
        if phase == "done" || phase == "failed" { p.end() }
        r.progress = p
        return r
    }

    /// `--actions-selftest`: runs each Accounts-page action with actions off and prints
    /// what it would have run, then the four read-only switch readings.
    static func actionsSelftest(_ model: AppModel) async {
        print("actions off: \(SwapGuard.dryRun)")
        for a in [["fleet", "status"], ["fleet", "move", "local", "--to", "x"], ["burn", "--days", "7"], ["burn", "fix", "apply"],
                  ["auto", "status"], ["auto", "install"], ["auto", "instant", "status"], ["auto", "instant", "off"],
                  ["checkpoint", "status"], ["checkpoint", "off"], ["burn-guard", "status"], ["burn-guard", "off"], ["login", "3"], ["preflight", "x"],
                  ["fleet", "restart", "x", "--check"], ["fleet", "restart", "x", "--yes", "--json", "--password-stdin"]] {
            print("  reads only? \(SwapGuard.isRead(a) ? "yes" : "no ")  swap-guard \(a.joined(separator: " "))")
        }
        guard SwapGuard.dryRun else { return }
        let r = await SwapGuard.move(mac: "local", to: "to@example.invalid", expect: "from@example.invalid", by: "panel")
        print("  move answered: switched=\(r.switched ?? false) from=\(r.from ?? "") to=\(r.to ?? "")")
        let pause = { try? await Task.sleep(nanoseconds: 400_000_000) }
        model.controls.autoSwap = true
        model.setThreshold(95); await pause()
        model.setAutoSwap(false); await pause()
        model.setAutoSwap(true); await pause()
        model.setInstant(false); await pause()
        model.setInstant(true); await pause()
        model.setCheckpoint(false); await pause()
        model.setCheckpoint(true); await pause()
        model.setBurnGuard(false); await pause()
        model.setBurnGuard(true); await pause()
        SwapGuard.openInTerminal("swap-guard login 3")
        // Seals a made-up password for Touch ID, and takes it away again (never opened: no prompt).
        do {
            try RestartVault.save("not a real password", for: "selftest.invalid", owner: "nobody|none")
            print("  Touch ID: available=\(RestartVault.available) sealed=\(RestartVault.has("selftest.invalid"))")
        } catch { print("  Touch ID: could not seal: \(error)") }
        RestartVault.forget("selftest.invalid")
        print("reads (real):")
        for a in [["auto", "status"], ["auto", "instant", "status"], ["checkpoint", "status"], ["burn-guard", "status"]] {
            let j = await SwapGuard.json(a)
            print("  swap-guard \(a.joined(separator: " ")) → \(j.map { o in o.filter { $0.key != "recent" && $0.key != "plist" && $0.key != "log" }.map { "\($0.key)=\($0.value)" }.sorted().joined(separator: " ") } ?? "no answer")")
        }
        let parsed = AppModel.autoArguments()
        print("  auto-swap agent: installed=\(parsed.installed) threshold=\(parsed.threshold.map { "\($0)" } ?? "default") interval=\(parsed.interval.map { "\($0)" } ?? "?") options=\(parsed.rest)")
    }

    /// Reads a debug filter spec ("account=work,mac=hub,days=2,hours=13-18,weekday=Tue").
    static func historyFilter(_ spec: String, now: Date) -> HistoryFilter {
        var f = HistoryFilter()
        let cal = Calendar.current
        for part in spec.split(separator: ",") {
            let kv = part.split(separator: "=", maxSplits: 1).map(String.init)
            guard kv.count == 2 else { continue }
            switch kv[0] {
            case "account": f.accounts.insert(kv[1])
            case "mac": f.macs.insert(kv[1])
            case "days":
                if let n = Int(kv[1]), n > 0 {
                    let end = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now)) ?? now
                    f.from = cal.date(byAdding: .day, value: -n, to: end); f.to = end
                }
            case "hours":
                let b = kv[1].split(separator: "-").compactMap { Int($0) }
                if b.count == 2, b[0] < b[1] { f.hours = b[0]..<b[1] } else if b.count == 1 { f.hours = b[0]..<(b[0] + 1) }
            case "weekday":
                f.weekday = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"].firstIndex(of: kv[1].lowercased().prefix(3).description)
            default: break
            }
        }
        return f
    }
}
