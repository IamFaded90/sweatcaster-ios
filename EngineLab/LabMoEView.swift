import SwiftUI
import UniformTypeIdentifiers
import FadedAILlamaRuntime

@MainActor struct LabMoEView: View {
    @State private var picking = false
    @State private var ready = LabMoEPack.ready
    @State private var partial = LabMoEPack.partial
    @State private var installed = LabMoEPack.installedFiles
    @State private var confirmDelete = false
    @State private var completed: Int64?
    @State private var job: Task<Void, Never>?
    @State private var question = ""
    @State private var reply = ""
    @State private var status = ""

    var body: some View {
        Form {
            Section("Qwen3.6 35B A3B · Heretic") {
                if ready {
                    Label("Modelpakken er kontrolleret", systemImage: "checkmark.circle")
                } else if installed {
                    Text("Pakken er ufuldstændig. Slet den, og hent den igen.")
                } else {
                    if let completed {
                        ProgressView(value: Double(completed), total: Double(LabMoEPack.packageBytes))
                        Button("Sæt på pause") { job?.cancel() }
                    } else {
                        Button(partial ? "Fortsæt hentning" : "Hent modelpakke", systemImage: "arrow.down.circle") {
                            transfer(nil)
                        }.disabled(job != nil)
                    }
                    Text(ByteCountFormatter.string(fromByteCount: LabMoEPack.packageBytes, countStyle: .file)
                         + " i alt · Brug Wi-Fi. Hold siden åben. Hvis du går tilbage, gemmes færdige filer, og den aktuelle fil hentes forfra næste gang.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !partial {
                        Button("Vælg QPack-mappe i Filer") { picking = true }.disabled(job != nil)
                    }
                    Link("Se modelkilden", destination: URL(string: "https://huggingface.co/jbenzaquen/Qwen3.6-35B-A3B-Uncensored-Heretic-QPack/tree/15d6c8355e798f312417b460eb116f623f3b81fe")!)
                }
                if installed || partial {
                    Button(installed ? "Slet modelpakke" : "Slet delvis hentning", role: .destructive) {
                        confirmDelete = true
                    }.disabled(job != nil)
                    .confirmationDialog("Slet Swiftlet-pakken og dens delvise filer fra appen? Originalen i Filer og dine samtaler bevares.", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Slet fra iPhone", role: .destructive) {
                            do {
                                try LabMoEPack.removeLocal()
                                reply = ""
                                status = ""
                            } catch { status = error.localizedDescription }
                            refresh()
                        }
                    }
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
            if job != nil && completed == nil { Button("Stop") { job?.cancel() } }
        }
        .navigationTitle("Swiftlet MoE")
        .onDisappear { job?.cancel() }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            do { transfer(try result.get()) }
            catch { status = error.localizedDescription }
        }
        .onAppear { syncFiles() }
        .onReceive(NotificationCenter.default.publisher(for: .labModelInstalled)) { _ in syncFiles() }
    }

    private func syncFiles() {
        ready = LabMoEPack.ready
        partial = LabMoEPack.partial
        installed = LabMoEPack.installedFiles
    }

    private func refresh() {
        syncFiles()
        NotificationCenter.default.post(name: .labModelInstalled, object: nil)
    }

    private func transfer(_ source: URL?) {
        guard job == nil, !LabMoEPack.changing else { status = "En anden overførsel er i gang."; return }
        LabMoEPack.changing = true
        status = "Klargør pakken…"
        if source == nil { completed = 0 }
        job = Task {
            defer {
                LabMoEPack.changing = false
                job = nil
                completed = nil
                refresh()
            }
            do {
                if let source {
                    try await LabMoEPack.install(source) { count in
                        status = "Kontrolleret \(count) af \(LabMoEPack.fileCount) filer"
                    }
                } else {
                    try await LabMoEPack.download { index, bytes in
                        completed = bytes
                        status = "Henter og kontrollerer · \(index) af \(LabMoEPack.fileCount) filer færdige"
                    }
                }
                status = ""
            } catch {
                status = Task.isCancelled ? (source == nil ? "Hentning sat på pause" : "Import stoppet") : error.localizedDescription
            }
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
