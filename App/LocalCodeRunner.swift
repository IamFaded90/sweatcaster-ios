import SwiftUI
import WebKit

@MainActor final class LocalCodeRunner: NSObject, ObservableObject, WKNavigationDelegate {
    @Published private(set) var ready = false
    @Published private(set) var screen = AgentComputerScreen()
    private(set) var web: WKWebView
    override init() {
        let configuration = WKWebViewConfiguration(); configuration.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.add(LocalComputerScreenHandler(self), name: "computerScreen")
        web.navigationDelegate = self; web.loadHTMLString(LocalCode.page, baseURL: URL(string: "https://fadedai.invalid"))
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { ready = true }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        if screen.phase.active { screen.phase = .failed; screen.error = "Det lokale miljø blev lukket. Prøv opgaven igen." }
        web.loadHTMLString(LocalCode.page, baseURL: URL(string: "https://fadedai.invalid"))
    }
    @discardableResult func beginScreen(title: String, code: String, phase: AgentComputerScreen.Phase) -> String {
        screen = AgentComputerScreen(title: String(title.prefix(100)), phase: phase, code: String(code.prefix(8_000)))
        return screen.id
    }
    func receiveScreen(_ frame: [String: Any]) { screen.receive(frame) }
    func resetScreen() {
        guard !screen.phase.active else { return }
        screen = AgentComputerScreen()
    }
    func finishScreen(id: String, result: String? = nil, error: Error? = nil) {
        guard screen.id == id else { return }
        if let error {
            screen.phase = (error is CancellationError || Task.isCancelled || screen.phase == .stopped) ? .stopped : .failed
            screen.error = error.localizedDescription
        } else {
            screen.phase = .completed
            screen.text = AgentComputerScreen.visibleText(result ?? "")
        }
    }
    func stop() {
        if screen.phase.active { screen.phase = .stopped }
        web.evaluateJavaScript("window.cancelRun?.(); window.cancelLinux?.()", completionHandler: nil)
    }
    func execute(_ recipe: LocalCode.Recipe, input: String) async throws -> String {
        guard ready, recipe.code.utf8.count <= 8_000, input.utf8.count <= 160_000 else { throw LocalCode.Failure.invalid }
        let runID = beginScreen(title: recipe.name, code: recipe.code, phase: .running)
        do {
            let result = try await withTaskCancellationHandler {
                let value = try await web.callAsyncJavaScript("return await window.runCode(code, input)", arguments: ["code": recipe.code, "input": input], in: nil, contentWorld: .page)
                try Task.checkCancellation()
                guard let raw = value as? String else { throw LocalCode.Failure.invalid }; return try LocalCode.output(raw)
            } onCancel: { Task { @MainActor in if self.screen.id == runID { self.stop() } } }
            finishScreen(id: runID, result: result)
            return result
        } catch { finishScreen(id: runID, error: error); throw error }
    }
}

/// WKUserContentController retains its handlers; the proxy must not retain the
/// runner (which owns the web view), or closing an agent would leak the guest.
@MainActor private final class LocalComputerScreenHandler: NSObject, WKScriptMessageHandler {
    weak var runner: LocalCodeRunner?
    init(_ runner: LocalCodeRunner) { self.runner = runner }
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame, let runner, message.webView === runner.web,
              let frame = message.body as? [String: Any] else { return }
        runner.receiveScreen(frame)
    }
}

struct LocalCodeHost: UIViewRepresentable {
    let runner: LocalCodeRunner
    func makeUIView(context: Context) -> WKWebView { runner.web }
    func updateUIView(_ view: WKWebView, context: Context) {}
}
