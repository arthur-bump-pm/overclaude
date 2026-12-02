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
    @Published private(set) var message = ""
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
        message = "Automatic readings stopped."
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
            message = "Open your signed-in Usage page to resume automatic readings."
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
            message = "Weekly usage was unavailable on the last refresh."
            if CommandLine.arguments.contains("--diagnose-grok-sync") { NSLog("Grok weekly card unavailable") }
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { message = "Couldn’t load the dashboard. Check your connection or enter a reading." }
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
            message = "Open Usage in the signed-in dashboard. If it doesn’t show weekly usage, enter the percentage from Grok Bot."
            return
        }
        if await record(amount, plan: plan, reset: nil, dashboard: true),
           revision == connectionRevision, setupOpen {
            defaults.set(url, forKey: key)
            defaults.set(plan, forKey: planKey)
            connected = true
        }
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
            message = "Saved \(amount.formatted())% weekly usage."
            await model?.refresh()
            if model?.dashboardOpen == true { model?.loadInsights(force: true) }
            return true
        } catch {
            message = "Couldn’t save the reading. Check that overclaude is installed and try again."
            return false
        }
    }
}

private struct GrokDashboardBrowser: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

struct GrokUsageView: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var sync = GrokDashboardSync.shared
    @Environment(\.dismiss) private var dismiss
    @State private var manual = false
    @State private var amount = ""
    @State private var plan = ""
    @State private var hasReset = false
    @State private var reset = Date().addingTimeInterval(86400)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Grok / Cursor usage").font(.title2.bold())
                Spacer()
                Button("Done") { dismiss() }
            }
            Picker("Reading source", selection: $manual) {
                Text("Dashboard sync").tag(false)
                Text("Enter a reading").tag(true)
            }.pickerStyle(.segmented)
            if manual {
                Text("Copy the weekly percentage used from Grok Bot → Settings → Usage & billing.")
                HStack {
                    Link("Open Grok dashboard", destination: GrokDashboardSync.grok)
                    Link("Open Cursor dashboard", destination: GrokDashboardSync.cursor)
                }
                TextField("Weekly usage (%)", text: $amount)
                Toggle("Include reset date", isOn: $hasReset)
                if hasReset { DatePicker("Weekly reset", selection: $reset) }
            } else {
                HStack {
                    Button("Grok dashboard") { sync.navigate(GrokDashboardSync.grok) }
                    Button("Cursor dashboard") { sync.navigate(GrokDashboardSync.cursor) }
                    Spacer()
                    Text(sync.page).foregroundStyle(.secondary)
                }
                GrokDashboardBrowser(view: sync.browser)
                    .frame(minHeight: 270)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(.quaternary))
                Text("Sign in and open Usage. Connecting saves the weekly percentage now and checks every 10 minutes while Huddle is running.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            TextField("Plan as shown on the account (optional)", text: $plan)
            HStack {
                if manual {
                    Button("Save reading") {
                        if let n = Double(amount) { Task { await sync.record(n, plan: plan, reset: hasReset ? reset : nil, dashboard: false) } }
                    }.disabled(sync.busy || Double(amount).map { !(0...100).contains($0) } != false)
                } else {
                    Button(sync.connected ? "Sync weekly usage" : "Connect weekly usage") {
                        Task { await sync.connect(plan: plan) }
                    }.disabled(sync.busy)
                    if sync.connected { Button("Stop sync") { sync.disconnect() } }
                }
                if sync.busy { ProgressView().controlSize(.small) }
                Text(sync.message).font(.callout).foregroundStyle(.secondary)
            }
            if manual { Spacer() }
        }
        .padding(20)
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
}
