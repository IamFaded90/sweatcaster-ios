import SwiftUI
import UIKit

enum AgentWindowIntent {
    // In Danish a PC screen may be written as one word, e.g. "pcskærmen".
    static func mentionsComputer(_ text: String) -> Bool {
        text.range(of: #"\b(?:(?:pc|computer|windows)(?:[ -]?(?:skærm(?:en)?|vindue(?:t)?))?|vindue(?:t)?)\b"#,
                   options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func matches(_ prompt: String) -> Bool {
        let text = prompt.lowercased()
        // A question about the current display opens the existing consent UI.
        // Never treat hypothetical troubleshooting questions as invitations.
        if mentionsComputer(text),
           text.range(of: #"^\s*(?:(?:kan|vil)\s+du\s+(?:lige\s+)?)?(?:(?:vis|vise|tjek|tjekke|se|læs|læse)\s+(?:mig\s*)?,?\s*)?hvad\s+(?:(?:sker|står|vises)\s+der|der\s+(?:sker|står|vises)|kan\s+du\s+se)\s+på\s+(?:min\s+(?:pc|computer)(?:[ -]?skærm)?|(?:pc|computer)[ -]?skærmen|skærmen\s+på\s+min\s+(?:pc|computer))(?:\s+lige\s+nu)?[.?!\s]*$"#,
                      options: .regularExpression) != nil { return true }
        let patterns = [
            #"\b(?:se|kig|kikke|kigge|tjek|tjekke|vis|vise|læs|læse|del)(?:\s+(?:lige|på|til|mig|hvad|der|står|er|sker)){0,6}\s+(?:(?:min|mit|dette|det|den|et)\s+(?:(?:pc|computer|windows)[ -]?)?(?:skærm|vindue)|(?:pc|computer)[ -]?skærmen|skærmen\s+på\s+min\s+(?:pc|computer))\b"#,
            #"\b(?:vis|åbn|start)\s+skærmhjælp\b"#,
            #"\b(?:look at|check|read|see|inspect)\s+(?:my|this)\s+(?:screen|window)\b"#
        ]
        for pattern in patterns {
            guard let match = text.range(of: pattern, options: .regularExpression) else { continue }
            let preceding = String(text[..<match.lowerBound].suffix(36))
            if preceding.range(of: #"\b(?:ikke|aldrig|never|don't|do not|lad være med at)\b[^.!?]*$"#,
                               options: .regularExpression) == nil { return true }
        }
        return false
    }
}

private struct WindowChoice: Decodable, Identifiable {
    let id: String
    let title: String
}

private struct WindowObservation: Decodable {
    let title: String
    let summary: String
    let reading: String?
    let labels: [String]
    let approval: String?
    let jpeg: Data?
}

private struct PCBrowserTab: Decodable, Identifiable {
    let id, title: String
    let selected: Bool
}

struct AgentWindowHelp: View {
    let api: LiveAPI?
    let botName: String
    // Slutgennemgang punkt 4 (PC-2): selve botten føres med (ikke kun navnet),
    // så fjernskrivebordets statusboble kan vise bottens egen figur.
    let bot: VillageBot
    let prompt: String
    var onResult: (String) -> Void = { _ in }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var windows: [WindowChoice] = []
    @State private var choice: WindowChoice?
    @State private var observation: WindowObservation?
    @State private var message: String?
    @State private var operation: Task<Void, Never>?
    @State private var busy = false
    @State private var confirmRestore = false
    @State private var approved = false
    @State private var followup = ""
    @State private var search = ""
    @State private var browserTabs: [PCBrowserTab] = []
    @State private var livePreview = false
    @State private var lastFrame: Date?
    @State private var showLivePC = false
    @Environment(\.fadedPalette) private var palette

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    FadedCard {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Din PC · med " + botName, systemImage: "desktopcomputer").font(.title2.bold())
                            Text("Se og styr PC’en med livevideo, eller vælg ét vindue til agentens skærmhjælp.").font(.subheadline).foregroundStyle(palette.secondary)
                            if api != nil {
                                FadedPrimaryButton("Live PC · video og fjernstyring", icon: "play.desktopcomputer") {
                                    livePreview = false; showLivePC = true
                                }
                            }
                        }
                    }
                    if let observation, let choice {
                        Text(observation.title).font(.headline)
                        if let api {
                            NavigationLink {
                                AgentWindowControl(api: api, token: choice.id, botName: botName,
                                                   initialGoal: prompt == "Se lige min skærm" ? "" : prompt, onResult: onResult)
                            } label: { Label("Arbejd i dette PC-vindue", systemImage: "cursorarrow.click") }
                                .buttonStyle(FadedButtonStyle(kind: .primary))
                        }
                        Text(observation.summary)
                        if let data = observation.jpeg, let image = UIImage(data: data) {
                            Image(uiImage: image).resizable().scaledToFit()
                                .clipShape(.rect(cornerRadius: 18))
                                .accessibilityLabel("Nyt billede af \(observation.title)")
                        }
                        Toggle("Opdatér billedet løbende", isOn: $livePreview)
                        if let lastFrame {
                            Text("Seneste billede · " + lastFrame.formatted(date: .omitted, time: .standard)).font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                        }
                        Text("Billedet fornyes cirka hvert andet sekund. Video og beskyttet indhold kan afhænge af, hvad programmet deler med Windows.").font(.caption).foregroundStyle(palette.secondary)
                        MusePanel("Browserfaner i dette vindue", icon: "safari") {
                            VStack(alignment: .leading, spacing: 10) {
                                FadedSecondaryButton("Hent browserfaner", icon: "rectangle.on.rectangle") { loadTabs(choice) }
                                ForEach(browserTabs) { tab in
                                    Button { selectTab(tab, in: choice) } label: {
                                        Label(tab.title, systemImage: tab.selected ? "checkmark.circle.fill" : "rectangle.on.rectangle")
                                            .lineLimit(2).frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.vertical, 8)
                        }
                        if let reading = observation.reading { Text(reading) }
                        if !observation.labels.isEmpty {
                            Text("Tekst fra vinduet").font(.headline)
                            ForEach(Array(observation.labels.enumerated()), id: \.offset) { _, label in Text(verbatim: label) }
                        }
                        if observation.approval != nil && !approved {
                            FadedPrimaryButton("Gendan vinduet", icon: "macwindow") { confirmRestore = true }
                        }
                        TextField("Spørg om dette vindue", text: $followup, axis: .vertical)
                            .textFieldStyle(.plain).padding(14).fadedGlassSurface(radius: 16)
                        if !followup.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            FadedSecondaryButton("Spørg \(botName)", icon: "text.bubble") {
                                inspect(choice, question: followup)
                            }
                        }
                        FadedSecondaryButton("Hent nyt billede", icon: "arrow.clockwise") { inspect(choice, analyze: false) }
                        FadedSecondaryButton("Lad \(botName) læse vinduet", icon: "text.viewfinder") { inspect(choice) }
                        FadedSecondaryButton("Vælg et andet vindue", icon: "rectangle.on.rectangle") { refresh() }
                    } else if api == nil {
                        Text("Forbind din iPhone til FadedAI på PC’en for at bruge skærmhjælp.")
                    } else {
                        Text("Hvilket vindue må \(botName) se?").font(.headline)
                        Text("Vinduet deles først, når du vælger det. Andre vinduer kommer ikke med på billedet.")
                            .foregroundStyle(.secondary)
                        TextField("Find program, video eller vindue", text: $search)
                            .textFieldStyle(.plain).padding(14).fadedGlassSurface(radius: 16)
                        ForEach(windows.filter { search.isEmpty || $0.title.localizedCaseInsensitiveContains(search) }) { window in
                            Button { inspect(window, analyze: false) } label: {
                                FadedCard {
                                    HStack(spacing: 12) {
                                        Image(systemName: "macwindow").foregroundStyle(palette.cyan)
                                        Text(window.title).lineLimit(2)
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(palette.secondary)
                                    }.frame(minHeight: 44)
                                }
                            }.buttonStyle(.plain)
                        }
                        FadedSecondaryButton("Hent vinduer fra PC’en", icon: "arrow.clockwise") { refresh() }
                    }
                    if busy { ProgressView("Arbejder på PC’en …") }
                    if let message { Text(message).accessibilityLabel(message) }
                }
                .disabled(busy)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .scrollDismissesKeyboard(.interactively)
            .background { FadedBackground() }
            .navigationTitle("Skærmhjælp")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { dismiss() } } }
            .confirmationDialog("Gendan det valgte vindue på PC’en?", isPresented: $confirmRestore) {
                if let choice, let approval = observation?.approval {
                    Button("Ja, gendan vinduet") { restore(choice, approval: approval) }
                }
                Button("Annuller", role: .cancel) {}
            }
        }
        .privacySensitive()
        .fullScreenCover(isPresented: $showLivePC) {
            if let api { AgentRemoteDesktop(api: api, botName: botName, bot: bot).id(bot.id) }
        }
        .onAppear { if api != nil { refresh() } }
        .task(id: "\(choice?.id ?? ""):\(livePreview):\(phase == .active)") {
            guard livePreview, phase == .active, let choice, let api else { return }
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: .seconds(2))
                    guard !busy else { continue }
                    let body = try JSONEncoder().encode(["token": choice.id])
                    let reply: WindowObservation = try await api.moduleJSON("window-help/frame", upload: body, timeout: 8)
                    try Task.checkCancellation()
                    guard self.choice?.id == choice.id, !busy else { continue }
                    observation = reply; lastFrame = .now
                } catch is CancellationError { return }
                catch { livePreview = false; message = "Billedopdateringen er sat på pause. Hent vinduet igen for at fortsætte."; return }
            }
        }
        .onDisappear { clear() }
        .onChange(of: phase) { _, newPhase in
            if newPhase != .active {
                operation?.cancel()
                operation = nil
                busy = false
            }
        }
    }

    private func clear() {
        operation?.cancel()
        operation = nil
        windows = []
        observation = nil
        choice = nil
        message = nil
        approved = false
        followup = ""
        confirmRestore = false
        busy = false
        livePreview = false; browserTabs = []; lastFrame = nil
    }

    private func run(_ action: @escaping @MainActor (LiveAPI) async throws -> Void) {
        guard let api, !busy else { return }
        busy = true
        message = nil
        operation = Task { @MainActor in
            defer { if !Task.isCancelled { busy = false } }
            do {
                try await action(api)
            } catch {
                guard !Task.isCancelled else { return }
                if case .http(404, _)? = error as? APIError {
                    message = "Opdatér FadedAI på PC’en for at bruge skærmhjælp."
                } else if case .http(409, let problem)? = error as? APIError {
                    message = problem?.message ?? "Vælg vinduet igen."
                } else {
                    message = (error as? APIError)?.title ?? "PC’en kunne ikke læse vinduet. Prøv igen."
                }
            }
        }
    }

    private func refresh() {
        livePreview = false; browserTabs = []; lastFrame = nil
        choice = nil
        observation = nil
        windows = []
        followup = ""
        run { api in
            struct Response: Decodable { let windows: [WindowChoice] }
            let reply: Response = try await api.moduleJSON("window-help/windows")
            try Task.checkCancellation()
            windows = reply.windows
            if windows.isEmpty { message = "Åbn et vindue på din Windows-PC, og hent listen igen." }
        }
    }

    private func inspect(_ window: WindowChoice, question: String? = nil, analyze: Bool = true) {
        if choice?.id != window.id { browserTabs = []; livePreview = false }
        choice = window
        observation = nil
        approved = false
        run { api in
            let body = try JSONEncoder().encode(["token": window.id, "question": String((question ?? prompt).prefix(500))])
            let reply: WindowObservation = try await api.moduleJSON(analyze ? "window-help/inspect" : "window-help/frame", upload: body, timeout: analyze ? 65 : 8)
            try Task.checkCancellation()
            observation = reply
            lastFrame = .now
        }
    }

    private func loadTabs(_ window: WindowChoice) {
        run { api in
            struct Tabs: Decodable { let tabs: [PCBrowserTab] }
            let reply: Tabs = try await api.moduleJSON("window-help/windows/" + window.id + "/tabs", timeout: 12)
            try Task.checkCancellation()
            browserTabs = reply.tabs
            if browserTabs.isEmpty { message = "Programmet viser ingen browserfaner. Du kan stadig betjene vinduet direkte." }
        }
    }

    private func selectTab(_ tab: PCBrowserTab, in window: WindowChoice) {
        livePreview = false
        run { api in
            struct Receipt: Decodable { let selected: Bool }
            let body = try JSONEncoder().encode(["token": window.id, "tab": tab.id])
            let reply: Receipt = try await api.moduleJSON("window-help/select-tab", upload: body, timeout: 12)
            guard reply.selected else { throw APIError.malformed }
            let frameBody = try JSONEncoder().encode(["token": window.id])
            let frame: WindowObservation = try await api.moduleJSON("window-help/frame", upload: frameBody, timeout: 8)
            try Task.checkCancellation()
            observation = frame; lastFrame = .now; browserTabs = []
            message = "Fanen er valgt. Hent fanerne igen for at se det aktuelle valg."
        }
    }

    private func restore(_ window: WindowChoice, approval: String) {
        run { api in
            struct Receipt: Decodable { let message: String }
            approved = true
            let body = try JSONEncoder().encode(["token": window.id, "approval": approval])
            let result: Receipt = try await api.moduleJSON("window-help/restore", upload: body)
            try Task.checkCancellation()
            message = result.message
        }
    }
}
