import SwiftUI
import WebKit

struct ArcadeBrowser: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser = ArcadeWebSession()
    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                HStack {
                    Button { browser.web.goBack() } label: {
                        Label("Tilbage", systemImage: "chevron.left")
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }.disabled(!browser.canGoBack)
                    Text(browser.host).font(.caption).lineLimit(1).frame(maxWidth: .infinity)
                    Button { browser.web.reload() } label: {
                        Label("Genindlæs", systemImage: "arrow.clockwise")
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                }.padding(.horizontal).labelStyle(.iconOnly).buttonStyle(MusePress())
                if let progress = browser.progress {
                    ProgressView(value: progress).padding(.horizontal)
                    HStack {
                        MuseControlLabel(title: "Henter spil · \(Int(progress * 100)) %", icon: "gamecontroller")
                        Button { browser.cancel() } label: {
                            Text("Stop").frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                        }.buttonStyle(MusePress())
                    }.padding(.horizontal)
                }
                if let message = browser.message { Text(message).font(.callout).padding(.horizontal) }
                ArcadeWebView(session: browser)
            }.navigationTitle("Find spil").navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Færdig") { dismiss() } } }
                .background { FadedBackground() }
        }.interactiveDismissDisabled(browser.progress != nil)
            .onDisappear { browser.cancel() }
    }
}

private struct ArcadeWebView: UIViewRepresentable {
    let session: ArcadeWebSession
    func makeUIView(context: Context) -> WKWebView { session.web }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

@MainActor private final class ArcadeWebSession: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    let web = WKWebView(frame: .zero)
    @Published var host = "romsgames.net"
    @Published var canGoBack = false
    @Published var progress: Double?
    @Published var message: String?
    private var download: WKDownload?
    private var observation: NSKeyValueObservation?
    private var destination: URL?
    private var filename: String?
    override init() {
        super.init()
        web.navigationDelegate = self; web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        if let url = URL(string: "https://www.romsgames.net/") { web.load(URLRequest(url: url)) }
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        host = webView.url?.host ?? "Find spil"; canGoBack = webView.canGoBack
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if (error as NSError).code != NSURLErrorCancelled { message = "Siden kunne ikke åbnes. Prøv Genindlæs. " + error.localizedDescription }
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { message = "Browseren blev lukket af iOS. Tryk Genindlæs for at prøve igen." }
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, ["https", "http", "blob"].contains(url.scheme?.lowercased() ?? "") else { decisionHandler(.cancel); return }
        if action.shouldPerformDownload { decisionHandler(download == nil ? .download : .cancel) }
        else { decisionHandler(.allow) }
    }
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse, decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let name = response.response.suggestedFilename ?? response.response.url?.lastPathComponent ?? ""
        if ArcadeFilePolicy.isAcceptedDownload(name) || !response.canShowMIMEType {
            decisionHandler(download == nil ? .download : .cancel)
        } else { decisionHandler(.allow) }
    }
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let scheme = action.request.url?.scheme, ["http", "https"].contains(scheme) { webView.load(action.request) }
        return nil
    }
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { begin(download) }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { begin(download) }
    private func begin(_ next: WKDownload) {
        guard download == nil else { next.cancel(nil); return }
        download = next; next.delegate = self; progress = 0; message = "Henter filen …"
        observation = next.progress.observe(\.completedUnitCount, options: [.initial, .new]) { [weak self, weak next] value, _ in
            let fraction = value.fractionCompleted
            let bytes = value.completedUnitCount
            Task { @MainActor in
                guard let self, self.download === next else { return }
                if bytes > ArcadeFilePolicy.maximumROMBytes { self.cancel(); self.message = ArcadeError.tooLarge.localizedDescription }
                else { self.progress = fraction }
            }
        }
    }
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
        guard ArcadeFilePolicy.isAcceptedDownload(suggestedFilename), response.expectedContentLength <= ArcadeFilePolicy.maximumROMBytes else {
            completionHandler(nil); cancel(); message = "Vælg en ROM eller ZIP-fil. Denne download kan ikke importeres som et spil."; return
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("arcade-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let target = folder.appendingPathComponent("download." + URL(fileURLWithPath: suggestedFilename).pathExtension.lowercased())
            filename = suggestedFilename; destination = target; completionHandler(target)
        } catch { completionHandler(nil); cancel(); message = error.localizedDescription }
    }
    func downloadDidFinish(_ download: WKDownload) {
        guard self.download === download, let file = destination else { return }
        let name = filename
        self.download = nil; observation = nil; progress = nil; destination = nil; filename = nil
        message = "Importerer til Mit bibliotek …"
        Task {
            await ArcadeLibrary.shared.importGame(file, named: name)
            try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            message = ArcadeLibrary.shared.notice
        }
    }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard self.download === download else { return }
        cancel(); message = "Downloaden blev ikke færdig. Prøv linket igen. " + error.localizedDescription
    }
    func cancel() {
        let previous = download; download = nil; observation = nil; progress = nil
        if previous != nil { message = "Downloaden blev afbrudt." }
        let file = destination; destination = nil; filename = nil
        previous?.cancel { _ in
            if let file { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        }
    }
}
