#if canImport(UIKit)
import SwiftUI

@MainActor struct LabTestCenter: View {
    private typealias Step = LabTestProgress.Step
    private typealias Status = LabTestProgress.Status
    @ObservedObject var chat: LabChat
    @StateObject private var speech = LabSpeech()
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var test = LabTestProgress()
    @State private var job: Task<Void,Never>?
    @State private var details: [Step:String] = [:]
    @State private var opened: Set<Step> = []
    @State private var accounts: [LabAccountDisplay] = []
    @State private var online: UUID?
    @State private var compare = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment:.leading,spacing:12) {
                        Label(chat.bot.name,systemImage:"person.crop.circle").font(.headline)
                        Text("Tester med fiktive data. Din chat og dine gemte minder forbliver uændrede. Lokale stemmer læser en kort sætning op.")
                            .foregroundStyle(.secondary).font(.subheadline)
                        Toggle("Sammenlign lokale stemmer",isOn:$compare).font(.subheadline).disabled(job != nil)
                        if compare {
                            Text("Prøver Apple, installeret Supertonic og din egen stemme, hvis du har valgt den. Dit stemmevalg ændres ikke.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        ProgressView(value:Double(test.finishedCount),total:Double(Step.allCases.count))
                        HStack {
                            Text("\(test.finishedCount) af \(Step.allCases.count) afklaret").font(.caption.monospacedDigit())
                            Spacer()
                            Button(test.active ? "Stop" : (online == nil ? "Kør lokal test" : "Kør med net"),
                                   systemImage:test.active ? "stop.fill" : "play.fill") {
                                if test.active { stop() } else { begin() }
                            }
                            .buttonStyle(.borderedProminent).foregroundStyle(.black)
                            .disabled(!test.active && (chat.busy || job != nil))
                        }
                    }.padding(.vertical,6)
                }
                if !accounts.isEmpty {
                    Section {
                        Picker("Forbindelse",selection:$online) {
                            Text("Kun på iPhone").tag(nil as UUID?)
                            ForEach(accounts) { row in
                                Text(row.label + " · " + row.mode).tag(Optional(row.id))
                            }
                        }.disabled(job != nil).privacySensitive()
                    } footer: {
                        Text("Valgfrit. Vælg én tjeneste for at kontrollere login eller værktøjsliste over nettet denne gang. Ingen indholdslæsning.")
                    }
                }
                Section("Resultater") {
                    ForEach(Step.allCases) { step in
                        DisclosureGroup(isExpanded:Binding(get:{ opened.contains(step) },set:{ value in
                            if value { opened.insert(step) } else { opened.remove(step) }
                        })) {
                            Text(details[step] ?? step.help).font(.subheadline).foregroundStyle(.secondary)
                        } label: { row(step) }
                    }
                }
                LabMemoryPanel()
                NavigationLink("Versioner af tekstworkflow") { LabWorkflowVersions(owner: chat.bot.id) }
                LabReportPanel(running:job != nil) {
                    test = LabTestProgress()
                    details = [:]
                    opened = []
                }
            }
            .navigationTitle("Testcenter")
            .toolbar { ToolbarItem(placement:.confirmationAction) { Button("Luk") { stop(); dismiss() } } }
        }
        .onAppear {
            if chat.bot.access.services {
                accounts = ((try? LabServices.accounts(chat.bot.id)) ?? []).map(LabAccountDisplay.init)
            }
        }
        .onDisappear { stop() }
        .voiceEvents(speech)
        .onChange(of:phase) { _,state in if state != .active { stop() } }
        .onChange(of:chat.bot.id) { _,_ in stop(); dismiss() }
    }

    private func row(_ step: Step) -> some View {
        let result = test.results[step]
        let state = result?.status ?? .waiting
        return HStack(spacing:12) {
            Image(systemName:step.icon).frame(width:26).foregroundStyle(.tint)
            VStack(alignment:.leading,spacing:3) {
                Text(step.title).font(.headline)
                Text(state.label).font(.caption).foregroundStyle(state.color)
            }
            Spacer()
            if state == .running { ProgressView() }
            else if let result, result.milliseconds > 0 {
                Text("\(result.milliseconds) ms").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }.padding(.vertical,4)
    }

    private func begin() {
        guard phase == .active, job == nil, !chat.busy, let id = test.begin() else { return }
        details = [:]; opened = []
        let owner = chat.bot.id
        job = Task { @MainActor in
            defer {
                test.end(id)
                if chat.bot.id == owner { LabMetrics.shared.remember(test) }
                online = nil
                job = nil
            }
            for step in Step.allCases {
                guard !Task.isCancelled, chat.bot.id == owner, phase == .active,
                      test.record(id,step,.running) else { return }
                let start = ProcessInfo.processInfo.systemUptime
                let result: (Status,String)
                do { result = try await check(step) }
                catch is CancellationError { return }
                catch { result = (.failed, step.failure) }
                guard !Task.isCancelled, chat.bot.id == owner,
                      test.record(id,step,result.0,ProcessInfo.processInfo.systemUptime-start) else { return }
                details[step] = result.1
                if result.0 == .failed || result.0 == .review { opened.insert(step) }
                await Task.yield()
            }
        }
    }

    private func stop() {
        job?.cancel()
        speech.stop()
        if let id = test.runID { test.end(id) }
    }

    private func check(_ step: Step) async throws -> (Status,String) {
        switch step {
        case .memory:
            try await LabHealthProbe.memory()
            return (.passed,"En prøvenote blev gemt og genåbnet i et separat testområde. Den anden testbot kunne ikke se den.")
        case .tools:
            try await LabHealthProbe.tools()
            return (.passed,"Den lokale lommeregner gav det forventede resultat.")
        case .services:
            guard chat.bot.access.services else { return (.skipped,"Tjenester er slået fra for denne bot.") }
            let rows = try LabServices.accounts(chat.bot.id)
            if let online {
                guard rows.contains(where:{ $0.id == online }) else { return (.failed,"Kontoen er ændret. Vælg igen.") }
                let status = try await LabIdentityProbe.run(owner:chat.bot.id,id:online)
                return (.passed,status)
            }
            guard !rows.isEmpty else { return (.skipped,"Ingen forbindelse er sat op for denne bot.") }
            return (.review,"\(rows.count) gemt lokalt. Vælg en konto i Forbindelser for at kontrollere adgangen. Ingen netværkskald i den lokale prøve.")
        case .model:
            guard chat.cloudLabel == nil, let model = chat.current else {
                return (.skipped,"Vælg en lokal iPhone-model for at afprøve generering.")
            }
            let value = Int.random(in:1000...9999)
            let reply = try await chat.probeLocal(value)
            guard LabTestProgress.matched(reply,value:value) else {
                return (.failed,"Modellen svarede, men gengav ikke tallet præcist.")
            }
            return (.passed,model.name + " gengav et tilfældigt firecifret tal uden ekstra tekst.")
        case .recognition:
            return (.review,LabListening.readiness(language:chat.bot.speech.language) + " Prøv mikrofonen i chatten. Testcenter optager ingen lyd.")
        case .voice:
            let voices = LabVoicePlan.testVoices(chat.bot.speech,compare:compare,installed:compare ? LabSuper.installedExample : nil)
            guard !voices.isEmpty else { return (.skipped,"Vælg en lokal stemme. Testen sender ingen tekst til ElevenLabs.") }
            var outcomes = [String]()
            var failed = false
            for voice in voices {
                try Task.checkCancellation()
                let id = UUID()
                let text = voice.language == "en-US" ? "This is a local voice test." : "Dette er en lokal stemmeprøve."
                speech.request(id:id,bot:chat.bot,text:text,voice:voice,studio:false)
                while speech.active == id { try await Task.sleep(nanoseconds:80_000_000) }
                try Task.checkCancellation()
                let played = speech.finishedPlayback == id && speech.error == nil
                outcomes.append(voice.choice.kind.label + (played ? " afspillet" : " afbrudt eller fejlet"))
                if !played {
                    failed = true
                    if speech.error == nil { break }
                }
            }
            return (failed ? .failed : .passed,outcomes.joined(separator:" · ") + ". Tjek selv, om lyden var tydelig.")
        }
    }
}

private extension LabTestProgress.Step {
    var title: String {
        switch self {
        case .memory: return "Hukommelse og adskillelse"
        case .tools: return "Lokalt værktøj"
        case .services: return "Forbindelser"
        case .model: return "Valgt iPhone-model"
        case .recognition: return "Talegenkendelse"
        case .voice: return "Lokale stemmer"
        }
    }
    var icon: String {
        switch self {
        case .memory: return "internaldrive"
        case .tools: return "function"
        case .services: return "link"
        case .model: return "cpu"
        case .recognition: return "mic"
        case .voice: return "waveform"
        }
    }
    var help: String {
        switch self {
        case .memory: return "Gemmer en prøvenote og tjekker to adskilte bots."
        case .tools: return "Afprøver lokal beregning i agentmotoren."
        case .services: return "Tjekker den valgte bots lokale opsætning."
        case .model: return "Tester kun den valgte model uden chathistorik."
        case .recognition: return "Tjekker det valgte sprog uden at tænde mikrofonen."
        case .voice: return "Afspiller en fast sætning med den valgte lokale stemme."
        }
    }
    var failure: String {
        switch self {
        case .memory: return "Kunne ikke bekræfte lagring og adskillelse. Kontrollér ledig plads."
        case .tools: return "Lommeregneren gav ikke det forventede resultat."
        case .services: return "Kunne ikke kontrollere opsætningen. Åbn Forbindelser."
        case .model: return "Lokalt modelkald fejlede. Se målingerne og kontrollér den valgte model."
        case .recognition: return "Det valgte talesprog er ikke tilgængeligt."
        case .voice: return "Stemmen kunne ikke afspilles. Tjek stemmepakken og lydudgangen."
        }
    }
}

private extension LabTestProgress.Status {
    var label: String {
        switch self {
        case .waiting: return "Afventer"
        case .running: return "Kører"
        case .passed: return "Bestået"
        case .skipped: return "Sprunget over"
        case .stopped: return "Stoppet"
        case .failed: return "Fejlede"
        case .review: return "Kontrollér selv"
        }
    }
    var color: Color {
        switch self {
        case .passed: return .green
        case .failed: return .red
        case .review: return .orange
        default: return .secondary
        }
    }
}
#endif
