import SwiftUI
import WebKit
import AVFAudio

@MainActor private final class RemoteDesktopSession: ObservableObject {
    struct Display: Decodable, Identifiable { let id: Int; let title: String; let width, height: Int }
    struct Capabilities: Decodable { let ready: Bool; let displays: [Display]; let audio: Bool; let message: String? }
    private struct Answer: Decodable { let id, type, sdp: String; let audio: Bool; let notice: String? }
    private struct StateReply: Decodable { let state: String }
    private struct StopReply: Decodable { let stopped: Bool }
    let api: LiveAPI
    @Published var capabilities: Capabilities?
    @Published var display = 1
    @Published var audio = true
    @Published var pageReady = false
    @Published var connecting = false
    @Published var connected = false
    @Published var hasFrame = false
    @Published var actualAudio = false
    @Published var message: String?
    @Published var stats = ""
    @Published var muted = false { didSet { evaluate("window.livePC.mute(\(muted));") } }
    weak var webView: WKWebView?
    private var sessionID: String?
    private var operation: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var generation = UUID()
    private var ownsAudio = false
    private var audioLease: UUID?

    init(api: LiveAPI) { self.api = api }

    func load() async {
        do {
            let reply: Capabilities = try await api.moduleJSON("window-help/live", timeout: 8)
            try Task.checkCancellation()
            capabilities = reply
            if let first = reply.displays.first { display = first.id }
            message = reply.message
        } catch {
            if !Task.isCancelled { message = "Opdatér FadedAI på PC’en for at få Live PC. Tjek også PC-forbindelsen." }
        }
    }

    func start() {
        guard pageReady, capabilities?.ready == true, !connecting, !connected else { return }
        stop()
        if audio {
            do {
                NotificationCenter.default.post(name: Notification.Name("FadedAILocalVideoPlaying"), object: nil)
                let sound = AVAudioSession.sharedInstance()
                try sound.setCategory(.playback, mode: .moviePlayback)
                try sound.setActive(true)
                ownsAudio = true
                audioLease = UUID()
            } catch { message = "iPhone kunne ikke åbne lyden. Prøv igen, eller slå PC-lyd fra."; return }
        }
        generation = UUID(); connecting = true; hasFrame = false; muted = false; message = nil
        evaluate("window.livePC.start(\(audio));")
        let run = generation
        deadline = Task {
            do { try await Task.sleep(for: .seconds(30)) } catch { return }
            guard generation == run, !hasFrame else { return }
            fail("Livevideoen kom ikke frem. Tjek, at PC og iPhone kan nå hinanden på Wi-Fi eller Tailscale.")
        }
    }

    func receive(_ value: [String: Any]) {
        guard let type = value["type"] as? String else { return }
        switch type {
        case "ready": pageReady = true
        case "offer":
            guard connecting, let sdp = value["sdp"] as? String, sdp.utf8.count <= 64000 else { return }
            negotiate(sdp)
        case "frame":
            guard connecting || connected else { return }
            hasFrame = true; deadline?.cancel()
        case "state":
            guard connecting || connected else { return }
            let state = value["state"] as? String
            if state == "connected" { connecting = false; connected = true }
            else if state == "closed" || state == "failed" { fail("Liveforbindelsen blev afbrudt. Start igen.") }
        case "stats":
            if let fps = value["fps"] as? Int, let kbps = value["kbps"] as? Int {
                stats = "\(max(0, fps)) billeder/s · \(max(0, kbps)) kbit/s"
            }
        case "notice": message = value["message"] as? String
        case "error": fail((value["message"] as? String) ?? "Live PC kunne ikke åbnes.")
        case "ended": stop()
        default: break
        }
    }

    private func negotiate(_ sdp: String) {
        let run = generation
        operation = Task {
            do {
                struct Offer: Encodable { let sdp: String; let display: Int; let audio: Bool }
                let input = try JSONEncoder().encode(Offer(sdp: sdp, display: display, audio: audio))
                let reply: Answer = try await api.moduleJSON("window-help/live", upload: input, timeout: 20)
                guard !Task.isCancelled, generation == run else { closeRemote(reply.id); return }
                sessionID = reply.id
                actualAudio = reply.audio
                message = reply.notice
                let data = try JSONEncoder().encode(["type": reply.type, "sdp": reply.sdp])
                evaluate("window.livePC.accept(\(String(decoding: data, as: UTF8.self)));")
                beginHeartbeat(reply.id, run: run)
            } catch {
                if !Task.isCancelled, generation == run {
                    fail(AgentPCFeedback.message(error, fallback: "PC’en kunne ikke starte livevideoen."))
                }
            }
        }
    }

    private func beginHeartbeat(_ id: String, run: UUID) {
        heartbeat?.cancel()
        heartbeat = Task {
            while !Task.isCancelled, generation == run {
                do {
                    let reply: StateReply = try await api.moduleJSON("window-help/live/" + id + "/heartbeat", upload: Data("{}".utf8), timeout: 8)
                    try Task.checkCancellation()
                    if reply.state == "closed" || reply.state == "failed" { fail("Live PC er stoppet på computeren."); return }
                    try await Task.sleep(for: .seconds(5))
                } catch {
                    if !Task.isCancelled, generation == run { fail("Forbindelsen til PC’en blev afbrudt. Start igen.") }
                    return
                }
            }
        }
    }

    func command(_ command: [String: String]) {
        guard connected, let data = try? JSONEncoder().encode(command) else { return }
        evaluate("window.livePC.command(\(String(decoding: data, as: UTF8.self)));")
    }
    private func evaluate(_ script: String) { webView?.evaluateJavaScript(script, completionHandler: nil) }
    private func fail(_ text: String) { stop(); message = text }
    private func closeRemote(_ id: String) {
        Task { let _: StopReply? = try? await api.moduleJSON("window-help/live/" + id + "/stop", upload: Data("{}".utf8), timeout: 8) }
    }
    func stop() {
        generation = UUID(); operation?.cancel(); heartbeat?.cancel(); deadline?.cancel()
        operation = nil; heartbeat = nil; deadline = nil
        if let sessionID { closeRemote(sessionID) }
        sessionID = nil; connecting = false; connected = false; hasFrame = false; actualAudio = false; stats = ""
        let hadAudio = ownsAudio, lease = audioLease
        ownsAudio = false
        let deactivate = { [weak self] in
            guard hadAudio, let self, self.audioLease == lease, !self.ownsAudio else { return }
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            self.audioLease = nil
        }
        if let webView { webView.evaluateJavaScript("window.livePC.stop();") { _, _ in deactivate() } }
        else { deactivate() }
    }
}

@MainActor private struct RemoteDesktopWebView: UIViewRepresentable {
    @ObservedObject var session: RemoteDesktopSession
    func makeCoordinator() -> Coordinator { Coordinator(session) }
    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.userContentController.add(context.coordinator, name: "livePC")
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.isOpaque = false; view.backgroundColor = .clear
        view.scrollView.isScrollEnabled = false
        view.allowsLinkPreview = false
        session.webView = view
        view.loadHTMLString(RemoteDesktopPage.html, baseURL: URL(string: "https://fadedai.invalid/"))
        return view
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
    static func dismantleUIView(_ uiView: WKWebView, coordinator: Coordinator) {
        coordinator.session.stop()
        uiView.configuration.userContentController.removeScriptMessageHandler(forName: "livePC")
        uiView.navigationDelegate = nil; uiView.stopLoading()
    }
    @MainActor final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        let session: RemoteDesktopSession
        init(_ session: RemoteDesktopSession) { self.session = session }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard message.name == "livePC", message.frameInfo.isMainFrame, let body = message.body as? [String: Any] else { return }
            session.receive(body)
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            // Only the app's local HTML is allowed here; never open a remote site in this bridge.
            let initial = !session.pageReady && navigationAction.navigationType == .other
            let url = navigationAction.request.url
            decisionHandler(initial && (url?.host == "fadedai.invalid" || url?.scheme == "about") ? .allow : .cancel)
        }
    }
}

@MainActor struct AgentRemoteDesktop: View {
    let botName: String
    @StateObject private var session: RemoteDesktopSession
    @State private var text = ""
    @State private var showKeyboard = false
    @State private var controlsVisible = true
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.fadedPalette) private var palette
    init(api: LiveAPI, botName: String) {
        self.botName = botName
        _session = StateObject(wrappedValue: RemoteDesktopSession(api: api))
    }
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                if controlsVisible {
                    ScreenHelpHeader(title: session.capabilities?.displays.first(where: { $0.id == session.display })?.title ?? "Din PC",
                        picture: session.hasFrame && session.connected ? "Livevideo fra PC’en" : session.connecting ? "Forbinder til livevideo…" : "Ingen aktiv skærmdeling",
                        control: session.connected ? "Du styrer PC’en fra iPhone" : "Du vælger, hvornår forbindelsen starter",
                        audio: session.actualAudio && !session.muted, microphone: false,
                        detail: "Stop eller Luk afslutter forbindelsen. Denne visning bruger ikke din mikrofon.")
                }
                if !session.connected && !session.connecting {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Din PC, direkte på iPhone", systemImage: "desktopcomputer").font(.title2.bold())
                        Text("Se hele den valgte skærm med livevideo, betjen dine programmer, og hør PC-lyden. PC’en skal være tændt.")
                            .font(.subheadline).foregroundStyle(palette.secondary)
                        if let caps = session.capabilities {
                            if !caps.displays.isEmpty {
                                Picker("PC-skærm", selection: $session.display) {
                                    ForEach(caps.displays) { display in
                                        Text("\(display.title) · \(display.width) × \(display.height)").tag(display.id)
                                    }
                                }
                            }
                            Toggle("Lyd fra PC’en", isOn: $session.audio).disabled(!caps.audio)
                            Text("Lyden kommer fra PC’ens højttalerudgang. Din mikrofon bruges ikke.").font(.caption).foregroundStyle(palette.secondary)
                        }
                        FadedPrimaryButton("Start Live PC", icon: "play.rectangle.fill") { session.start() }
                            .disabled(session.capabilities?.ready != true || !session.pageReady)
                        if session.capabilities?.ready != true {
                            Button("Tjek PC’en igen", systemImage: "arrow.clockwise") { Task { await session.load() } }
                        }
                    }.padding(16).fadedGlassSurface(radius: 22)
                }
                RemoteDesktopWebView(session: session)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(.rect(cornerRadius: 18))
                    .overlay(alignment: .topLeading) {
                        if session.connecting { ProgressView("Forbinder…").padding(12).background(.regularMaterial, in: Capsule()).padding(8) }
                    }
                if session.connected && controlsVisible {
                    HStack {
                        Label("Live", systemImage: "circle.fill").font(.caption.bold()).foregroundStyle(palette.cyan)
                        Text(session.stats).font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                        Spacer()
                        if session.actualAudio {
                            Button(session.muted ? "Slå lyd til" : "Slå lyd fra", systemImage: session.muted ? "speaker.slash" : "speaker.wave.2") { session.muted.toggle() }
                                .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                        }
                        Button("Tastatur", systemImage: "keyboard") { showKeyboard.toggle(); typing = showKeyboard }.labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            key("Enter", "enter"); key("Tilbage", "backspace"); key("Esc", "escape")
                            key("Tab", "tab"); key("Adresse", "ctrl+l"); key("Skift app", "alt+tab"); key("Windows", "win")
                        }.buttonStyle(.bordered)
                    }
                    if showKeyboard {
                        HStack {
                            TextField("Skriv på PC’en", text: $text).textFieldStyle(.fadedTask).focused($typing)
                                .onSubmit { sendText() }
                            Button("Skriv", systemImage: "paperplane.fill") { sendText() }.labelStyle(.iconOnly)
                                .frame(minWidth: 44, minHeight: 44).disabled(text.isEmpty || text.count > 1000)
                        }
                    }
                    if !typing { Text("Tryk for klik · hold for højreklik · træk for at flytte · rul med to fingre.").font(.caption).foregroundStyle(palette.secondary) }
                }
                if let message = session.message { Text(message).font(.footnote).foregroundStyle(palette.secondary).textSelection(.enabled) }
            }.padding(12).background { FadedBackground() }
                .navigationTitle("Live PC").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Luk") { session.stop(); dismiss() } }
                    ToolbarItem(placement: .primaryAction) {
                        HStack {
                            if session.connected {
                                Button(controlsVisible ? "Større video" : "Vis betjening", systemImage: controlsVisible ? "arrow.up.left.and.arrow.down.right" : "keyboard") {
                                    controlsVisible.toggle()
                                    if !controlsVisible { showKeyboard = false; typing = false }
                                }
                            }
                            if session.connected || session.connecting { Button("Stop", systemImage: "stop.fill") { session.stop() } }
                        }
                    }
                }
                .task { await session.load() }
                .onChange(of: phase) { _, value in if value != .active { session.stop() } }
                .onDisappear { session.stop() }
                .privacySensitive()
        }
    }
    private func key(_ title: String, _ key: String) -> some View {
        Button(title) { session.command(["type": "key", "key": key]) }.frame(minHeight: 44)
    }
    private func sendText() {
        guard !text.isEmpty, text.count <= 1000 else { return }
        session.command(["type": "type", "text": text]); text = ""
    }
}
