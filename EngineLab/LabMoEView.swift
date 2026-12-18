import SwiftUI
import UniformTypeIdentifiers
import FadedAILlamaRuntime

@MainActor struct LabMoEView: View {
    @State private var picking = false
    @State private var ready = LabMoEPack.ready
    @State private var job: Task<Void, Never>?
    @State private var question = ""
    @State private var reply = ""
    @State private var status = ""

    var body: some View {
        Form {
            Section("Qwen3.6 35B A3B · Heretic") {
                if ready {
                    Label("Modelpakken er kontrolleret", systemImage: "checkmark.circle")
                } else {
                    Button("Vælg QPack-mappe i Filer") { picking = true }
                        .disabled(job != nil)
                    Link("Find den understøttede modelpakke", destination: URL(string: "https://huggingface.co/jbenzaquen/Qwen3.6-35B-A3B-Uncensored-Heretic-QPack/tree/15d6c8355e798f312417b460eb116f623f3b81fe")!)
                }
            }
            if ready {
                Section("Prøv motoren") {
                    TextField("Skriv et spørgsmål", text: $question, axis: .vertical)
                    Button("Spørg modellen") { ask() }
                        .disabled(job != nil || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !reply.isEmpty { Text(reply).textSelection(.enabled) }
                }
            }
            if !status.isEmpty { Text(status) }
            if job != nil { Button("Stop") { job?.cancel() } }
        }
        .navigationTitle("Swiftlet MoE")
        .onDisappear { job?.cancel() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            do {
                let folder = try result.get()
                status = "Kontrollerer og kopierer modelpakken…"
                job = Task {
                    defer { job = nil }
                    do {
                        try await LabMoEPack.install(folder) { count in
                            status = "Kontrolleret " + String(count) + " af " + String(LabMoEPack.fileCount) + " filer"
                        }
                        ready = LabMoEPack.ready
                        NotificationCenter.default.post(name:.labModelInstalled,object:nil)
                        status = ""
                    } catch { status = error.localizedDescription }
                }
            } catch { status = error.localizedDescription }
        }
    }

    private func ask() {
        let prompt = question
        status = "Indlæser modellen…"
        reply = ""
        job = Task {
            defer { job = nil }
            do {
                try await LabVoiceGate.beginInference()
                defer { LabVoiceGate.endInference() }
                GGUFPhoneRuntime.releaseIdleWeights()
                reply = try await FlashMoEPhone.stream(modelDir: LabMoEPack.folder,
                    messages: [["role":"user","content":prompt]], maxTokens: 512,
                    onReady: { await MainActor.run { status = "Skriver svar…" } }, onText: { _ in })
                status = ""
            } catch { status = error.localizedDescription }
        }
    }
}
