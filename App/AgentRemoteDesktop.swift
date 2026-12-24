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
    /// F110 (Plan 8): Botten, denne session er åbnet for. Forslag bindes
    /// til den ved modtagelsen, og decide() afviser, hvis sessionens bot
    /// ikke længere er den samme — et forslag må aldrig kunne godkendes
    /// i en anden bots session.
    let botName: String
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
    struct Proposal {
        /// Godkendelsens levetid i sekunder. Samme 20 sekunder som sidens
        /// eget `pendingAction`-ur i RemoteDesktopPage (`until`/`setTimeout`),
        /// så app og side udløber på samme tidspunkt.
        static let lifetime: TimeInterval = 20
        /// What the page actually reported about attachments. The bridge never
        /// guesses: a missing field stays .unknown and is never shown as "Ingen".
        enum Attachments {
            case unknown
            case none
            case items([String])
        }
        let id: Int
        let kind: String
        let detail: String
        let screen: String
        let screenTitle: String?
        let coordinates: String?
        var crop: Data? = nil
        /// Only set when the page itself supplies a recipient. A recipient is
        /// never derived from coordinates or from the text proposal.
        let recipient: String?
        let attachments: Attachments
        let receivedAt: Date
        /// Sessionens generation, da forslaget blev vist. Et forslag fra en
        /// tidligere session kan derfor aldrig godkendes i en ny session,
        /// selv hvis handlings-id'et skulle gå igen.
        let generation: UUID
        /// F110 (Plan 8): Målpositionen som normaliserede koordinater
        /// (0…1 i billedet), regnet ved modtagelsen fra sidens
        /// pixelkoordinater og den valgte skærms pixelstørrelse. Det er
        /// dem, markøren på skærmen bindes til — ikke rå pixeltal.
        /// nil, når handlingen ingen position har (fx rent tastetryk),
        /// eller når skærmens størrelse ikke kendes; så findes der intet
        /// billedgrundlag, og en positionshandling kan ikke godkendes.
        let targetX: Double?
        let targetY: Double?
        /// Skærmens pixelstørrelse, da forslaget blev vist. Ændrer den
        /// sig (ny opløsning eller rotation på PC-skærmen), er billedet
        /// et andet, og forslaget er forældet (se decide()).
        let frameWidth: Int?
        let frameHeight: Int?
        /// Botten, forslaget blev vist for. decide() afviser ved skift.
        let botName: String
        var expiresAt: Date { receivedAt.addingTimeInterval(Self.lifetime) }
        /// Målet som grounding-mål med præcis én kandidat: den position,
        /// der blev oplyst med denne handling. Ingen model har fundet
        /// den, og den kan ikke flyttes fra godkendelseskortet — vil
        /// brugeren ramme et andet sted, annullerer de og trykker igen.
        var groundingTarget: ClaudeGroundingTarget? {
            guard let targetX, let targetY else { return nil }
            let kindLabel = ["click": "Klik her", "rightClick": "Højreklik her",
                             "scroll": "Rul her", "down": "Tryk her"][kind]
            let label = detail.isEmpty ? (kindLabel ?? "Handling her") : detail
            let candidate = ClaudeGroundingCandidate(x: targetX, y: targetY,
                                                     label: label, confidence: nil, source: .reported)
            return ClaudeGroundingTarget(targetDescription: label,
                                         candidates: [candidate],
                                         chosenCandidateID: candidate.id)
        }
        /// Hele sekunder tilbage, rundet op, så kortet viser 20 ved start og
        /// først når 0 i det øjeblik, godkendelsen udløber.
        func remainingSeconds(at now: Date) -> Int {
            max(0, Int(expiresAt.timeIntervalSince(now).rounded(.up)))
        }
        func isExpired(at now: Date = Date()) -> Bool { now >= expiresAt }
    }
    @Published var proposal: Proposal?
    @Published var guarded = true
    @Published var marker = true
    /// 12A (Runde B): senest BEKRÆFTEDE handling, adskilt fra det
    /// forventede mål på et ventende forslag. Sættes kun i decide(), når
    /// brugeren godkender, og siden får besked — aldrig ved et forslag.
    @Published var lastConfirmed: String?
    private var awaitingInput: (id: Int, run: UUID, label: String)?
    /// 12F (Runde B): hvornår der sidst kom et billede/statistik fra
    /// PC'en, og seneste billedhastighed. Bruges til at vise billedets
    /// alder ved dårlig forbindelse i stedet for et frosset billede.
    @Published var lastFrameAt: Date?
    /// S08: seneste statistikbesked — adskilt fra lastFrameAt (billeder).
    @Published var lastStatsAt: Date?
    @Published var lastFPS: Int?
    func decide(_ id: Int, allow: Bool) {
        // Id-tjek bevaret: kun den handling, der faktisk vises, kan afgøres.
        guard let current = proposal, current.id == id else { return }
        // 12D: skærmskift ugyldiggør forslaget. Forslaget husker, hvilken
        // skærm det blev vist for; er den valgte skærm en anden nu,
        // afvises der, og sidens ventende handling annulleres aktivt.
        guard current.screen == "Skærm \(display)" else {
            proposal = nil
            evaluate("window.livePC.decide(\(id),false);")
            message = "Skærmen skiftede, så forslaget blev annulleret. Vælg handlingen igen på den nye skærm."
            return
        }
        // F110: botskift ugyldiggør forslaget. Forslaget er bundet til
        // botten, det blev vist for; er sessionens bot en anden nu,
        // afvises der på samme måde som ved skærmskift.
        guard current.botName == botName else {
            proposal = nil
            evaluate("window.livePC.decide(\(id),false);")
            message = "Botten skiftede, så forslaget blev annulleret. Vælg handlingen igen hos den rigtige bot."
            return
        }
        // Forbindelsen/sessionen skal stadig være den samme som da forslaget
        // blev vist: samme generation, stadig forbundet og bevogtet, og både
        // websiden og PC-sessionen skal stadig findes. Ellers afvises der,
        // og sidens ventende handling annulleres aktivt.
        guard current.generation == generation, connected, guarded,
              webView != nil, sessionID != nil else {
            proposal = nil
            evaluate("window.livePC.decide(\(id),false);")
            return
        }
        // F110: billedet skal stadig være det samme. Forslaget husker
        // skærmens pixelstørrelse fra modtagelsen; melder PC'ens
        // tjeneste en anden størrelse nu (ny opløsning eller rotation
        // på PC-skærmen), peger positionen ikke længere på det samme
        // sted, og forslaget afvises. (Sidens egen decide() tjekker
        // desuden videoens faktiske bredde/højde — dette er appens
        // tilsvarende værn med de data, appen har.)
        if let frameWidth = current.frameWidth, let frameHeight = current.frameHeight,
           let now = capabilities?.displays.first(where: { $0.id == display }),
           now.width != frameWidth || now.height != frameHeight {
            proposal = nil
            evaluate("window.livePC.decide(\(id),false);")
            message = "Skærmens opløsning ændrede sig, så forslaget blev annulleret. Vælg handlingen igen på det nye billede."
            return
        }
        // F110: en positionshandling uden brugbar billedposition kan
        // ikke godkendes. Viste siden en position, men skærmens
        // størrelse ikke kendes, findes der intet billedgrundlag at
        // binde markøren og godkendelsen til — så udføres intet.
        if (current.coordinates != nil || ["click","rightClick","scroll","down"].contains(current.kind)), current.groundingTarget == nil {
            proposal = nil
            evaluate("window.livePC.decide(\(id),false);")
            message = "Forslagets position kunne ikke bindes til skærmbilledet, så handlingen blev ikke udført. Vælg den igen på PC-skærmen."
            return
        }
        // Udløbne godkendelser (ældre end 20 sekunder) afvises altid, også
        // selv om nedtællingen på kortet endnu ikke har nået at fjerne det.
        guard !current.isExpired() else {
            proposal = nil
            evaluate("window.livePC.decide(\(id),false);")
            message = "Godkendelsen udløb efter 20 sekunder. Handlingen blev ikke udført — vælg den igen på PC-skærmen."
            return
        }
        // 12A: kun en godkendelse, der faktisk sendes videre til siden,
        // må registreres som bekræftet. Et afvist eller udløbet forslag
        // rører aldrig lastConfirmed.
        let approved = allow && connected && guarded
        if approved {
            let kindLabel = ["click": "Klik", "rightClick": "Højreklik", "key": "Tastetryk",
                             "type": "Indsæt tekst", "scroll": "Rul", "send": "Afsendelse",
                             "submit": "Afsendelse"][current.kind] ?? "Handling"
            lastConfirmed = nil
            awaitingInput = (id,generation,"\(kindLabel) · \(current.coordinates ?? "uden position")")
            message = "Godkendt. Afventer svar fra PC’en."

        }
        proposal = nil
        evaluate("window.livePC.decide(\(id),\(approved));")
    }
    /// 12C (Runde B): fast nødstop. Et ventende forslag afvises FØRST
    /// aktivt på siden, derefter stoppes sessionen. "Stoppet" meldes
    /// først tilbage, når PC'en bekræfter stoppet (se stop()).
    func emergencyStop() {
        if let current = proposal {
            proposal = nil
            evaluate("window.livePC.decide(\(current.id),false);")
        }
        stop()
    }
    /// Fjerner kortet, når nedtællingen når 0, og annullerer sidens ventende
    /// handling, så den ikke kan udføres derfra bagefter.
    func expireProposal(id: Int) {
        guard let current = proposal, current.id == id, current.isExpired() else { return }
        proposal = nil
        evaluate("window.livePC.decide(\(id),false);")
        message = "Godkendelsen udløb efter 20 sekunder. Handlingen blev ikke udført — vælg den igen på PC-skærmen."
    }
    /// Ved afbrydelse af forbindelsen skal godkendelseskortet væk med det
    /// samme: forslaget slettes, og sidens ventende handling annulleres.
    /// (Lukning/fejl går allerede gennem fail()/stop(), som også sletter
    /// forslaget; dette dækker WebRTC-tilstanden "disconnected".)
    private func dropProposalOnDisconnect() {
        guard let current = proposal else { return }
        proposal = nil
        evaluate("window.livePC.decide(\(current.id),false);")
    }
    func changeMode(_ enabled: Bool) {
        guard proposal == nil else { return }
        guarded = enabled
        evaluate("window.livePC.guard(\(enabled));")
    }
    func changeMarker(_ enabled: Bool) {
        marker = enabled
        evaluate("window.livePC.marker(\(enabled));")
    }
    weak var webView: WKWebView?
    private var sessionID: String?
    private var operation: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var deadline: Task<Void, Never>?
    private var generation = UUID()
    private var ownsAudio = false
    private var audioLease: UUID?

    init(api: LiveAPI, botName: String) { self.api = api; self.botName = botName }

    func load() async {
        do {
            let reply: Capabilities = try await api.moduleJSON("window-help/live", timeout: 8)
            try Task.checkCancellation()
            capabilities = reply
            // QoL 12.2: forvælg sidst brugte skærm, hvis den stadig findes.
            let savedDisplay = UserDefaults.standard.object(forKey: "remoteDesktop.preferredDisplayID") as? Int
            if let savedDisplay, reply.displays.contains(where: { $0.id == savedDisplay }) { display = savedDisplay }
            else if let first = reply.displays.first { display = first.id }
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
        awaitingInput = nil; lastConfirmed = nil; generation = UUID(); connecting = true; hasFrame = false; muted = false; message = nil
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
        case "inputReceipt":
            guard let pending = awaitingInput, pending.run == generation, connected,
                  let id = value["id"] as? Int, id == pending.id else { return }
            awaitingInput = nil
            if value["ok"] as? Bool == true {
                lastConfirmed = pending.label + " · " + Date().formatted(date: .omitted, time: .shortened)
                message = "PC’en bekræftede inputtet. Tjek resultatet på skærmen."
            } else {
                message = "Intet bekræftet resultat. Tjek PC’en, før du prøver igen."
            }
        case "clearAction": proposal = nil
        case "reviewAction":
            guard connected, guarded, let id = value["id"] as? Int, let kind = value["kind"] as? String else { return }
            var coordinates: String?
            if let x = value["x"] as? Int, let y = value["y"] as? Int {
                coordinates = "Position \(x), \(y)"
            }
            let shownDisplay = capabilities?.displays.first(where: { $0.id == display })
            var targetX: Double?
            var targetY: Double?
            if let px = value["x"] as? Int, let py = value["y"] as? Int,
               let w = value["frameWidth"] as? Int, let h = value["frameHeight"] as? Int,
               w > 1, h > 1, (0..<w).contains(px), (0..<h).contains(py), shownDisplay != nil {
                targetX = Double(px) / Double(w - 1)
                targetY = Double(py) / Double(h - 1)
            }
            let attachments: Proposal.Attachments
            if let names = value["attachments"] as? [String] {
                attachments = names.isEmpty ? .none : .items(names)
            } else {
                attachments = .unknown
            }
            proposal = Proposal(id: id, kind: kind, detail: value["detail"] as? String ?? "",
                                screen: "Skærm \(display)",
                                screenTitle: shownDisplay?.title,
                                coordinates: coordinates,
                                crop: (value["crop"] as? String).flatMap { $0.utf8.count <= 65536 ? Data(base64Encoded: $0) : nil },
                                recipient: value["recipient"] as? String,
                                attachments: attachments,
                                receivedAt: Date(),
                                generation: generation,
                                targetX: targetX,
                                targetY: targetY,
                                frameWidth: targetX == nil ? nil : shownDisplay?.width,
                                frameHeight: targetY == nil ? nil : shownDisplay?.height,
                                botName: botName)
        case "ready": pageReady = true
        case "offer":
            guard connecting, let sdp = value["sdp"] as? String, sdp.utf8.count <= 64000 else { return }
            negotiate(sdp)
        case "frame":
            guard connecting || connected else { return }
            hasFrame = true; deadline?.cancel(); lastFrameAt = Date()
        case "state":
            guard connecting || connected else { return }
            let state = value["state"] as? String
            if state == "connected" { connecting = false; connected = true }
            else if state == "disconnected" {
                // WebRTC kan genoprette samme session. Afvent en ny connected-besked.
                connected = false
                connecting = true
                dropProposalOnDisconnect()
            } else if state == "closed" || state == "failed" { fail("Liveforbindelsen blev afbrudt. Start igen.") }
        case "stats":
            if let fps = value["fps"] as? Int, let kbps = value["kbps"] as? Int {
                stats = "\(max(0, fps)) billeder/s · \(max(0, kbps)) kbit/s"
                // S08: lastFrameAt sættes KUN i "frame"-grenen ovenfor, så
                // billedets alder måler billeder — ikke statistik. Statistik
                // har sit eget livstegn her, så et frosset billede ikke
                // skjules af fortsat statistik.
                lastFPS = max(0, fps); lastStatsAt = Date()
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
        proposal = nil; guarded = true; marker = true
        awaitingInput = nil; lastConfirmed = nil; generation = UUID(); operation?.cancel(); heartbeat?.cancel(); deadline?.cancel()
        operation = nil; heartbeat = nil; deadline = nil
        if let sessionID {
            // 12C: "stoppet" vises først som bekræftet, når PC'ens
            // tjeneste svarer på stop-kaldet. Indtil da står der kun, at
            // stoppet er sendt. Svaret ignoreres, hvis en ny session er
            // startet i mellemtiden (generationstjek).
            let run = generation
            message = "Stop sendt til PC’en — venter på bekræftelse…"
            Task {
                let reply: StopReply? = try? await api.moduleJSON("window-help/live/" + sessionID + "/stop", upload: Data("{}".utf8), timeout: 8)
                guard generation == run, !connected, !connecting else { return }
                message = reply?.stopped == true
                    ? "Live PC er stoppet — bekræftet af PC’en."
                    : "Live PC er stoppet på telefonen. PC’en bekræftede ikke stoppet."
            }
        }
        sessionID = nil; connecting = false; connected = false; hasFrame = false; actualAudio = false; stats = ""
        lastFrameAt = nil; lastStatsAt = nil; lastFPS = nil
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
    // Slutgennemgang punkt 4 (PC-2): botten selv, ført igennem fra kalderne
    // via AgentWindowHelp, så statusboblen kan vise bottens egen figur.
    let bot: VillageBot
    @StateObject private var session: RemoteDesktopSession
    @State private var text = ""
    @State private var showKeyboard = false
    @State private var controlsVisible = true
    /// 12E (Runde B): forstørret målområde på godkendelseskortet.
    @State private var enlargeTarget = false
    @FocusState private var typing: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.fadedPalette) private var palette
    init(api: LiveAPI, botName: String, bot: VillageBot) {
        self.botName = botName
        self.bot = bot
        _session = StateObject(wrappedValue: RemoteDesktopSession(api: api, botName: botName))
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
                                Picker("PC-skærm", selection: Binding(get: { session.display }, set: { value in
                                    session.display = value
                                    UserDefaults.standard.set(value, forKey: "remoteDesktop.preferredDisplayID")
                                })) {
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
                if session.connected || session.connecting {
                    HStack(spacing: 8) {
                        // Visuel runde (22.12.2026): statusboblen med den lille
                        // Young YN erstatter prik + statustekst. Status kommer
                        // fra den faktiske sessionstilstand — aldrig gættet.
                        // Slutgennemgang punkt 4 (PC-2): boblen bærer nu selve
                        // botten, og tonen er rettet til sessionens betydning:
                        // en levende PC-forbindelse er .pc (ikke .ready, som er
                        // et bekræftet resultat), og under opkobling vises
                        // portrættet (.waiting) i stedet for arbejder-klippet.
                        FadedStatusBubble(status: session.connected ? "Forbundet" : "Forbinder…",
                                          tone: session.connected ? .pc : .waiting, bot: bot)
                        Text(session.capabilities?.displays.first(where: { $0.id == session.display })?.title ?? "Din PC")
                            .font(.caption).foregroundStyle(palette.secondary).lineLimit(1)
                        Spacer()
                    }
                    .accessibilityElement(children: .combine)
                }
                ZStack {
                    RemoteDesktopWebView(session: session)
                    // F110 (Plan 8): Markøren for det ventende forslags
                    // præcise position, oven på den levende skærm og
                    // regnet i det viste billede med skalering og sorte
                    // kanter (ClaudeGroundingGeometry). Samme markør-
                    // indstilling som sidens eget mærke: Er markøren slået
                    // fra, vises ingen af dem. Laget er ren visning —
                    // godkendelsen sker kun på kortet herunder, og
                    // markøren kan ikke flyttes herfra.
                    if let action = session.proposal, let target = action.groundingTarget, session.marker,
                       let frameWidth = action.frameWidth, let frameHeight = action.frameHeight {
                        ClaudeGroundingMarkerLayer(target: target,
                                                   imageSize: CGSize(width: frameWidth, height: frameHeight))
                    }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // Board 08, screen 02: the app-side video area follows the
                    // selected display's real aspect, so the page's crosshair
                    // sits in the shown video image instead of in black bars.
                    // The page itself already rejects taps outside the video.
                    .aspectRatio(displayAspect, contentMode: .fit)
                    .clipShape(.rect(cornerRadius: 18))
                    .overlay(alignment: .topLeading) {
                        if session.connecting { ProgressView("Forbinder…").padding(12).fadedGlassSurface(radius: FadedRadius.card).padding(8) }
                    }
                if session.connected {
                    // 12A + 12F: senest bekræftede handling og billedets
                    // alder står fast under videoen — adskilt fra et
                    // ventende forslags forventede mål på kortet nedenfor.
                    VStack(alignment: .leading, spacing: 4) {
                        if let lastConfirmed = session.lastConfirmed {
                            Label("Senest bekræftede input: \(lastConfirmed)", systemImage: "checkmark.circle")
                                .font(.caption).foregroundStyle(palette.secondary)
                        }
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            if let lastFrameAt = session.lastFrameAt {
                                let age = max(0, Int(context.date.timeIntervalSince(lastFrameAt)))
                                if age >= 3 || (session.lastFPS ?? 1) == 0 {
                                    Label("Fjernbilledet er \(age) sek. gammelt — forbindelsen er dårlig. Vent på et nyt billede, før du godkender.",
                                          systemImage: "wifi.exclamationmark")
                                        .font(.caption.bold()).foregroundStyle(palette.warning)
                                }
                            } else {
                                Text("Venter på første billede fra PC’en…")
                                    .font(.caption).foregroundStyle(palette.secondary)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                if session.connected, let action = session.proposal {
                    approval(action)
                } else if session.connected && controlsVisible {
                    Toggle("Godkend hver handling", isOn: Binding(get: { session.guarded }, set: { session.changeMode($0) }))
                        .font(.subheadline)
                    if session.guarded {
                        Toggle("Vis markør på fjernskærmen", isOn: Binding(get: { session.marker }, set: { session.changeMarker($0) }))
                            .font(.footnote)
                    } else {
                        Text("Direkte fjernstyring · Tryk og tastetryk sendes straks.").font(.caption)
                    }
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
                // 12C: nødstoppet sidder fast i bunden, mens der er en
                // forbindelse — også mens et godkendelseskort vises, og
                // uden at man skal åbne værktøjslinjen først. Det afviser
                // et ventende forslag, før sessionen stoppes.
                .safeAreaInset(edge: .bottom) {
                    if session.connected || session.connecting {
                        Button(role: .destructive) { session.emergencyStop() } label: {
                            Label("Nødstop — afvis alt og stop", systemImage: "octagon.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity, minHeight: 50)
                        }
                        .buttonStyle(.borderedProminent)
                        // UX S9: destruktiv farve fra paletten i stedet for rå .red.
                        .tint(palette.coral)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        // UX S7: ingen rå materialer — samme baggrund som resten af skærmen.
                        .background { FadedBackground() }
                    }
                }
                .task { await session.load() }
                .onChange(of: phase) { _, value in if value != .active { session.stop() } }
                .onDisappear { session.stop() }
                .privacySensitive()
        }
    }
    private var displayAspect: CGFloat? {
        guard let selected = session.capabilities?.displays.first(where: { $0.id == session.display }),
              selected.width > 0, selected.height > 0 else { return nil }
        return CGFloat(selected.width) / CGFloat(selected.height)
    }
    private func approval(_ action: RemoteDesktopSession.Proposal) -> some View {
        let click = action.kind == "click" || action.kind == "rightClick"
        let isText = action.kind == "type"
        // Afsendelse skilles tydeligt ud: broen sender i dag ingen selvstændig
        // "send"-handling, så en eksplicit send/submit behandles som
        // afsendelse, hvis den en dag kommer, og et Enter-tastetryk markeres
        // særskilt, fordi Enter i mange programmer afsender beskeden. Et
        // almindeligt klik kaldes aldrig en afsendelse — det ved appen ikke.
        let isSend = action.kind == "send" || action.kind == "submit"
        let isEnterKey = action.kind == "key" && ["enter", "return"].contains(action.detail.lowercased())
        let sendLike = isSend || isEnterKey
        let label = isSend ? "Afsendelse" : isEnterKey ? "Enter-tast — kan afsende" :
            (["click": "Venstreklik", "rightClick": "Højreklik", "key": "Tastetryk",
              "type": "Indsæt tekst", "scroll": "Rul på skærmen"][action.kind] ?? "Handling")
        // Hver kategori har eget ikon og egen farve, så man kan se forskel
        // uden at læse: klik = cyan markør, tekst = lilla tastatur,
        // afsendelse = koral papirfly.
        let categoryIcon = click ? "cursorarrow.click" : isText ? "text.cursor" : sendLike ? "paperplane.fill" : "hand.tap"
        let categoryTint = click ? palette.cyan : isText ? palette.purple : sendLike ? palette.coral : palette.secondary
        let categoryNote = click ? "Kun et klik på positionen herunder — der indsættes og sendes ingen tekst."
            : isText ? "Teksten sættes kun ind på PC'en — denne godkendelse sender ikke beskeden."
            : isSend ? "Godkender du, bliver indholdet sendt til modtageren herunder."
            : isEnterKey ? "Enter afsender beskeden i mange programmer. Kontrollér mål og tekst, før du godkender."
            : "Kontrollér handlingen herunder, før du godkender."
        // Levende nedtælling fra de 20 sekunder, regnet fra receivedAt —
        // samme TimelineView-mønster (.periodic med 1 sekund) som resten af
        // appen bruger til sekundvisninger.
        return TimelineView(.periodic(from: action.receivedAt, by: 1)) { context in
            let remaining = action.remainingSeconds(at: context.date)
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Næste handling").font(.headline)
                    Spacer()
                    Text(action.receivedAt, format: .dateTime.hour().minute().second())
                        .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                }
                HStack(spacing: 8) {
                    Text("Venter på din godkendelse").font(.caption).foregroundStyle(palette.secondary)
                    Spacer()
                    Label(remaining > 0 ? "Udløber om \(remaining) sek." : "Udløbet",
                          systemImage: "timer")
                        .font(.caption.bold().monospacedDigit())
                        .foregroundStyle(remaining <= 5 ? palette.coral : palette.secondary)
                }
                ProgressView(value: Double(remaining),
                             total: Double(RemoteDesktopSession.Proposal.lifetime))
                    .tint(remaining <= 5 ? palette.coral : categoryTint)
                    .accessibilityLabel("Tid tilbage før godkendelsen udløber")
                    .accessibilityValue("\(remaining) sekunder")
                Label(label, systemImage: categoryIcon)
                    .font(.subheadline.bold()).foregroundStyle(categoryTint)
                Text(categoryNote).font(.caption).foregroundStyle(palette.secondary)
                approvalRow("Mål", action.screenTitle.map { "\(action.screen) · \($0)" } ?? action.screen)
                approvalRow("Position", action.coordinates ?? "Ikke oplyst")
                // F110: Kortet siger ærligt, om positionen er bundet til
                // det viste billede. Er den det, viser markøren på
                // skærmen præcis punktet. Er den ikke (skærmens størrelse
                // kendes ikke), kan handlingen ikke godkendes — knappen
                // er spærret, og decide() afviser desuden som værn.
                if action.coordinates != nil {
                    if action.groundingTarget != nil {
                        Label("Markøren på skærmen viser præcis dette punkt i billedet. Godkendelsen gælder det punkt — ikke et koordinattal.",
                              systemImage: "scope")
                            .font(.caption).foregroundStyle(palette.secondary)
                    } else {
                        Label("Positionen kan ikke bindes til skærmbilledet, fordi skærmens størrelse ikke kendes. Handlingen kan ikke godkendes.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(palette.warning)
                    }
                }
                // 12E: målområdet kan forstørres før godkendelse, så
                // position og skærm kan kontrolleres i stor skrift.
                // Udsnittet gemmes kun sammen med det aktuelle forslag.
                Toggle("Forstør målområdet", isOn: $enlargeTarget)
                    .font(.footnote)
                if enlargeTarget {
                    VStack(alignment: .leading, spacing: 6) {
                        if let data = action.crop, let image = UIImage(data: data), image.size == CGSize(width:192,height:108) {
                            Image(uiImage:image).resizable().scaledToFit().accessibilityLabel("Målområdet ved forespørgslen")
                        }
                        Text(action.screenTitle.map { "\(action.screen) · \($0)" } ?? action.screen)
                            .font(.title3.bold())
                        Text(action.coordinates ?? "Position ikke oplyst")
                            .font(.title2.bold().monospacedDigit())
                        Text("Det farvede mærke på fjernskærmen viser præcis dette punkt. Sammenlign med skærmen, før du godkender.")
                            .font(.caption).foregroundStyle(palette.secondary)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // UX S7: glas-token (FadedRadius.medium = 14) i stedet for rå .thinMaterial.
                    .fadedGlassSurface(radius: FadedRadius.medium)
                    .accessibilityElement(children: .combine)
                }
                if isText || sendLike {
                    if (isText || isSend) && !action.detail.isEmpty {
                        ScrollView {
                            Text(action.detail).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                        }
                        .frame(maxHeight: 180).padding(10).fadedGlassSurface(radius: FadedRadius.medium)
                    } else if isEnterKey && !action.detail.isEmpty {
                        approvalRow("Detalje", action.detail)
                    }
                    approvalRow("Modtager", action.recipient ?? "Ikke oplyst")
                    approvalRow("Bilag", attachmentsText(action.attachments))
                    if isText && action.recipient == nil {
                        Label("Modtageren er ikke oplyst. Godkendelse indsætter kun teksten på PC'en — den sender ikke beskeden.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(palette.warning)
                    }
                    if sendLike && action.recipient == nil {
                        Label("Modtageren er ikke oplyst. Kontrollér på PC-skærmen, hvem der modtager det, før du godkender en afsendelse.",
                              systemImage: "exclamationmark.triangle")
                            .font(.caption).foregroundStyle(palette.warning)
                    }
                } else {
                    if !action.detail.isEmpty {
                        approvalRow("Detalje", action.detail)
                    }
                    if click {
                        Toggle("Vis markør på fjernskærmen",
                               isOn: Binding(get: { session.marker }, set: { session.changeMarker($0) }))
                            .font(.footnote)
                    }
                }
                HStack(spacing: 10) {
                    FadedPrimaryButton(click ? "Bekræft klik" : isText ? "Indsæt tekst" : isSend ? "Send nu" : isEnterKey ? "Bekræft Enter" : "Fortsæt") {
                        session.decide(action.id, allow: true)
                    }
                    // F110: Uden binding til billedet (position vist, men
                    // ingen markør kan regnes) er der intet at godkende.
                    .disabled(remaining <= 0 || (action.coordinates != nil && action.groundingTarget == nil))
                    FadedSecondaryButton(isText ? "Stop" : sendLike ? "Send ikke" : "Annuller", role: .cancel) {
                        session.decide(action.id, allow: false)
                    }
                }
                Label("Kontrollér målet. Godkendelsen udløber efter 20 sekunder.", systemImage: "lock").font(.caption)
            }.padding(12).fadedGlassSurface(radius: 20, tint: FadedBoardTheme.glassTint)
                .onChange(of: remaining) { _, seconds in
                    // Når nedtællingen når 0, fjernes kortet, og sidens
                    // ventende handling annulleres (decide afviser desuden
                    // selv enhver udløbet godkendelse som ekstra værn).
                    if seconds <= 0 { session.expireProposal(id: action.id) }
                }
        }
    }
    private func approvalRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(title).font(.caption.bold()).foregroundStyle(palette.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value).font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
        }.accessibilityElement(children: .combine)
    }
    private func attachmentsText(_ attachments: RemoteDesktopSession.Proposal.Attachments) -> String {
        switch attachments {
        case .unknown: "Ikke oplyst"
        case .none: "Ingen"
        case .items(let names): names.joined(separator: ", ")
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
