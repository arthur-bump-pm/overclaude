import AppKit
import SwiftUI
import WebKit
import OverclaudeCore

@MainActor
final class GrokDashboardSync: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    static let shared = GrokDashboardSync()
    static let grok = URL(string: "https://grok.com/dashboard")!
    static let cursor = URL(string: "https://cursor.com/dashboard/usage")!
    private let key = "grokUsageDashboardURL"
    private let planKey = "grokUsageDashboardPlan"
    private let defaults = UserDefaults.standard
    /// How the last message reads: plain, it worked, or something to fix.
    enum MessageKind { case info, good, bad }
    @Published private(set) var message = ""
    @Published private(set) var messageKind: MessageKind = .info
    @Published private(set) var busy = false
    @Published private(set) var connected = false
    @Published private(set) var page = ""
    private weak var model: AppModel?
    private var timer: Timer?
    private var pending: Task<Void, Never>?
    private var scheduledLoad: WKNavigation?
    private var setupOpen = false
    private var connectionRevision = 0
    private var signInWindows: [ObjectIdentifier: NSWindow] = [:]

    lazy var browser: WKWebView = {
        let config = WKWebViewConfiguration()
        if #available(macOS 14, *) { config.preferences.inactiveSchedulingPolicy = .none }
        let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 760, height: 560), configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        view.allowsBackForwardNavigationGestures = true
        return view
    }()

    func start(model: AppModel) {
        self.model = model
        connected = savedURL != nil
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshPage() }
        }
        refreshPage()
    }

    var savedPlan: String { defaults.string(forKey: planKey) ?? "" }

    private var savedURL: URL? {
        guard let value = defaults.url(forKey: key), Self.usageURL(value) != nil else { return nil }
        return value
    }

    /// Persist only official dashboard routes. OAuth callback/query values
    /// never become usage sources.
    static func usageURL(_ url: URL?) -> URL? {
        guard let url, url.scheme == "https", let host = url.host?.lowercased(),
              ["grok.com","www.grok.com","cursor.com","www.cursor.com"].contains(host),
              url.user == nil, url.password == nil, url.port == nil,
              url.path == "/dashboard" || url.path.hasPrefix("/dashboard/") else { return nil }
        var c = URLComponents()
        c.scheme = "https"; c.host = host; c.path = url.path
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        c.queryItems = query.filter { ["tab","view"].contains($0.name) && $0.value == "usage" }
        if c.queryItems?.isEmpty == true { c.queryItems = nil }
        return c.url
    }

    func openSetup() {
        setupOpen = true
        cancelRead()
        if browser.url == nil { navigate(savedURL ?? Self.grok) }
    }

    func closeSetup() {
        setupOpen = false
        connectionRevision += 1
        for window in signInWindows.values { window.close() }
        signInWindows.removeAll()
        cancelRead()
    }

    func navigate(_ url: URL) {
        connectionRevision += 1
        cancelRead()
        browser.load(URLRequest(url: url))
    }

    private func cancelRead() {
        scheduledLoad = nil
        pending?.cancel()
        pending = nil
    }

    private func refreshPage() {
        guard !setupOpen, !busy, let url = savedURL else { return }
        cancelRead()
        scheduledLoad = browser.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
    }

    func disconnect() {
        connectionRevision += 1
        cancelRead()
        connected = false
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: planKey)
        say("Automatic readings stopped.")
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard webView === browser else { return }
        page = webView.url?.host ?? ""
        if CommandLine.arguments.contains("--diagnose-grok-sync") {
            NSLog("Grok usage navigation host=%@ dashboard=%d scheduled=%d", page, Self.usageURL(webView.url) == savedURL ? 1 : 0, scheduledLoad === navigation ? 1 : 0)
        }
        guard let scheduledLoad, scheduledLoad === navigation else { return }
        self.scheduledLoad = nil
        guard !setupOpen, Self.usageURL(webView.url) == savedURL else {
            say("Open your signed-in Usage page to resume automatic readings.", .bad)
            return
        }
        pending = Task { [weak self] in
            guard let self else { return }
            for _ in 0..<12 {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard !Task.isCancelled, !setupOpen, Self.usageURL(browser.url) == savedURL else { return }
                if let amount = await readPercent(), !Task.isCancelled, !setupOpen {
                    await record(amount, plan: savedPlan, reset: nil, dashboard: true)
                    return
                }
            }
            say("Weekly usage wasn't on the page at the last refresh.", .bad)
            if CommandLine.arguments.contains("--diagnose-grok-sync") { NSLog("Grok weekly card unavailable") }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { say("Couldn't load the dashboard. Check your connection, or enter a reading.", .bad) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = navigationAction.request.url?.scheme
        decisionHandler(scheme == "https" || scheme == "about" ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard setupOpen, navigationAction.targetFrame == nil,
              navigationAction.request.url?.scheme == "https" else { return nil }
        let child = WKWebView(frame: .zero, configuration: configuration)
        child.navigationDelegate = self
        child.uiDelegate = self
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 700),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = navigationAction.request.url?.host ?? "Sign in"
        window.isReleasedWhenClosed = false
        window.contentView = child
        signInWindows[ObjectIdentifier(child)] = window
        window.center()
        window.makeKeyAndOrderFront(nil)
        return child
    }

    func webViewDidClose(_ webView: WKWebView) {
        signInWindows.removeValue(forKey: ObjectIdentifier(webView))?.close()
    }

    private func readPercent() async -> Double? {
        guard let original = Self.usageURL(browser.url) else { return nil }
        // Extract just the weekly label and adjacent text on the Usage page.
        let script = #"""
        (() => {
          const lines = (document.body?.innerText || '').split(/\n/).map(x => x.trim()).filter(Boolean);
          const direction = /^(used|consumed|remaining|left)$/i;
          // The current dashboard puts its weekly label below the provider breakdown.
          // Walk only up to the nearest enclosing card with an explicit total.
          const totals = [];
          const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
          while (walker.nextNode()) {
            if (!/^weekly included usage$/i.test(walker.currentNode.textContent.trim())) continue;
            for (let box = walker.currentNode.parentElement; box && box !== document.body; box = box.parentElement) {
              const text = box.innerText || '';
              if (/additional usage|credit balance/i.test(text)) break;
              const values = [...text.matchAll(/(?:^|\s)(\d+(?:\.\d+)?)\s*%\s*(used|remaining)\b/gi)];
              if (values.length) {
                totals.push(...values.map(m => 'Weekly usage: ' + m[1] + '% ' + m[2]));
                break;
              }
            }
          }
          return totals.concat(lines.flatMap((line, i) =>
            /^(weekly (usage|limit|supergrok limit|grok bot limit|allowance)|week(ly)? usage pool)\b/i.test(line)
              ? [[line, lines[i+1] || '', direction.test(lines[i+2] || '') ? lines[i+2] : ''].join('\n')] : [])).join('\n');
        })()
        """#
        guard let text = try? await browser.evaluateJavaScript(script) as? String,
              Self.usageURL(browser.url) == original else { return nil }
        return GrokWeeklyReading.percent(in: text)
    }

    func connect(plan: String) async {
        guard !busy else { return }
        let revision = connectionRevision
        guard let url = Self.usageURL(browser.url), let amount = await readPercent(),
              setupOpen, revision == connectionRevision, Self.usageURL(browser.url) == url else {
            say("Open Usage in the signed-in dashboard. If it doesn't show weekly usage, enter a reading instead.", .bad)
            return
        }
        if await record(amount, plan: plan, reset: nil, dashboard: true),
           revision == connectionRevision, setupOpen {
            defaults.set(url, forKey: key)
            defaults.set(plan, forKey: planKey)
            connected = true
        }
    }

    private func say(_ text: String, _ kind: MessageKind = .info) {
        message = text
        messageKind = kind
    }

    @discardableResult
    func record(_ amount: Double, plan: String, reset: Date?, dashboard: Bool) async -> Bool {
        guard !busy, amount.isFinite, (0...100).contains(amount) else { return false }
        busy = true
        defer { busy = false }
        var args = ["grok-usage","record","--used-percent",String(amount),"--source",dashboard ? "dashboard" : "manual"]
        let plan = plan.trimmingCharacters(in: .whitespacesAndNewlines)
        if !plan.isEmpty { args += ["--plan",plan] }
        if let reset { args += ["--reset",ISO8601DateFormatter().string(from: reset)] }
        do {
            let data = try await SwapGuard.run(args)
            guard let response = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  response["error"] == nil, response["ok"] as? Bool != false, !response.isEmpty else {
                throw SwapGuard.Failure(description: "Reading could not be saved.")
            }
            say("Saved \(amount.formatted())% weekly usage.", .good)
            await model?.refresh()
            if model?.dashboardOpen == true { model?.loadInsights(force: true) }
            return true
        } catch {
            say("Couldn't save the reading. Check that overclaude is installed and try again.", .bad)
            return false
        }
    }
}

private struct GrokDashboardBrowser: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

/// The Grok usage window, opened from Settings. Its own window: the browser needs
/// more room than the Settings window has.
@MainActor
enum GrokUsageWindow {
    private static var window: NSWindow?

    static func show(model: AppModel) {
        if window == nil {
            let host = NSHostingController(rootView: GrokUsageView(model: model, onDone: { close() }))
            host.sizingOptions = []
            let w = NSWindow(contentViewController: host)
            w.title = "Grok usage"
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.appearance = NSAppearance(named: .aqua)
            w.backgroundColor = .white
            w.setContentSize(NSSize(width: 760, height: 640))
            w.contentMinSize = NSSize(width: 560, height: 480)
            w.isReleasedWhenClosed = false
            // Closing drops the view, so the setup ends (the browser goes back to timed reads).
            NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: w, queue: .main) { _ in
                MainActor.assumeIsolated {
                    // Ends the setup even if the view's onDisappear doesn't run, so timed reads resume.
                    GrokDashboardSync.shared.closeSetup()
                    window?.contentViewController = nil
                    window = nil
                }
            }
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    static func close() { window?.close() }
}

struct GrokUsageView: View {
    @ObservedObject var model: AppModel
    var onDone: (() -> Void)? = nil
    @ObservedObject private var sync = GrokDashboardSync.shared
    @Environment(\.dismiss) private var dismiss
    @State private var manual = false
    @State private var amount = ""
    @State private var plan = ""
    @State private var hasReset = false
    @State private var reset = Date().addingTimeInterval(86400)

    /// The typed percentage: "42", "42.5" or "42%"; nil when it isn't 0…100.
    private var reading: Double? {
        var t = amount.trimmingCharacters(in: .whitespaces)
        if t.hasSuffix("%") { t = String(t.dropLast()).trimmingCharacters(in: .whitespaces) }
        guard let n = Double(t), n.isFinite, (0...100).contains(n) else { return nil }
        return n
    }
    private var amountInvalid: Bool { !amount.trimmingCharacters(in: .whitespaces).isEmpty && reading == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.stack) {
            HStack {
                Text("Grok usage").font(DS.font(16, .heavy))
                Spacer()
                SmallButton("Done") { if let onDone { onDone() } else { dismiss() } }
            }
            Segmented(options: [(false, "Dashboard sync"), (true, "Enter a reading")], selection: $manual, height: 26, track: DS.row)
            if manual {
                note("Your Grok use shows on the Usage page of your Cursor dashboard. Copy its weekly percentage used here.")
                HStack(spacing: 8) {
                    SmallButton("Open Grok dashboard") { NSWorkspace.shared.open(GrokDashboardSync.grok) }
                    SmallButton("Open Cursor usage") { NSWorkspace.shared.open(GrokDashboardSync.cursor) }
                }
                VStack(alignment: .leading, spacing: 4) {
                    TextField("Weekly usage (%)", text: $amount).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                    if amountInvalid {
                        Text("Enter a number from 0 to 100").font(DS.font(11, .semibold)).foregroundStyle(DS.warn)
                    }
                }
                Toggle("Include reset date", isOn: $hasReset).font(DS.font(12, .medium))
                if hasReset { DatePicker("Weekly reset", selection: $reset).font(DS.font(12, .medium)).fixedSize() }
            } else {
                HStack(spacing: 8) {
                    SmallButton("Open Grok dashboard") { sync.navigate(GrokDashboardSync.grok) }
                    SmallButton("Open Cursor usage") { sync.navigate(GrokDashboardSync.cursor) }
                    Spacer()
                    Text(sync.page).font(DS.font(11, .medium)).foregroundStyle(DS.muted).lineLimit(1)
                }
                GrokDashboardBrowser(view: sync.browser)
                    .frame(minHeight: 270)
                    .clipShape(RoundedRectangle(cornerRadius: DS.radius, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: DS.radius, style: .continuous).strokeBorder(DS.line))
                note("Sign in and open Usage. Connecting saves the weekly percentage now and checks every 10 minutes while Huddle is running.")
            }
            TextField("Plan as shown on the account (optional)", text: $plan).textFieldStyle(.roundedBorder)
            HStack(alignment: .center, spacing: 10) {
                if manual {
                    PrimaryButton("Save reading", busy: sync.busy) {
                        if let n = reading { Task { await sync.record(n, plan: plan, reset: hasReset ? reset : nil, dashboard: false) } }
                    }
                    .disabled(sync.busy || reading == nil)
                } else {
                    PrimaryButton(sync.connected ? "Sync weekly usage" : "Connect weekly usage", busy: sync.busy) {
                        Task { await sync.connect(plan: plan) }
                    }
                    .disabled(sync.busy)
                    if sync.connected { SmallButton("Stop sync") { sync.disconnect() } }
                }
                if !sync.message.isEmpty {
                    Text(sync.message).font(DS.font(11.5, .medium))
                        .foregroundStyle(sync.messageKind == .good ? DS.good : sync.messageKind == .bad ? DS.bad : DS.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if manual { Spacer() }
        }
        .padding(Space.pad)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DS.card)
        .foregroundStyle(DS.ink)
        .environment(\.colorScheme, .light)
        .tint(DS.button)
        .toggleStyle(.switch)
        .controlSize(.small)
        .onAppear {
            plan = sync.savedPlan.isEmpty ? model.status?.usage(alias: "grok")?.plan ?? "" : sync.savedPlan
            sync.openSetup()
        }
        .task {
            guard CommandLine.arguments.contains("--connect-grok-usage"), !sync.connected else { return }
            for _ in 0..<30 {
                do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { return }
                guard !sync.connected else { return }
                await sync.connect(plan: plan)
            }
        }
        .onDisappear { sync.closeSetup() }
    }

    private func note(_ t: String) -> some View {
        Text(t).font(DS.font(11.5, .medium)).foregroundStyle(DS.muted).fixedSize(horizontal: false, vertical: true)
    }
}
