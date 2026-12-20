import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

struct BridgePanel: View {
    let owner: UUID
    let cloud: Bool
    @State var text: String
    let useAnswer: ((String) -> Void)?
    @State private var address = "100.103.69.83"
    @State private var code = ""
    @State private var pc: LabComputerInvite?
    @State private var mode = "chat"
    @State private var document = ""
    @State private var result = ""
    @State private var image: UIImage?
    @State private var player: AVAudioPlayer?
    @State private var picking = false
    @State private var busy = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Form {
            if pc == nil {
                Section("Åbn FadedAI-parring på PC’en") {
                    TextField("Tailscale-adresse", text: $address).keyboardType(.decimalPad)
                    SecureField("Engangskode", text: $code).textInputAutocapitalization(.never)
                    Button("Par denne bot") { send("pair") }
                }
            } else {
                Section("Parret · \(pc?.address ?? "")") {
                    Button("Test begge tjenester") { send("status") }
                    if !cloud {
                        Picker("Funktion", selection: $mode) {
                            Text("Assistent").tag("chat")
                            Text("Kode").tag("code")
                            Text("Redaktør").tag("write")
                            Text("Spørg et dokument").tag("rag")
                            Text("Billede · SD 1.5").tag("image")
                            Text("Oplæs engelsk · Kokoro").tag("tts")
                            Text("Transskriber · Whisper").tag("whisper")
                        }
                    }
                    if !cloud && mode == "rag" {
                        TextField("Indsæt dokumenttekst til dette spørgsmål", text: $document, axis: .vertical).lineLimit(2...5)
                    }
                    if !cloud && mode == "whisper" {
                        Button("Vælg og send WAV-fil (maks. 4 MB)") { picking = true }
                    } else {
                        TextField("Opgave", text: $text, axis: .vertical)
                        Button(cloud ? "Start ny Codex-opgave på PC’en" : "Kør på PC’en") { send(cloud ? "cloud" : mode) }
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if cloud { Button("Tjek seneste opgave") { send("check") } }
                }
                Button("Ophæv parring", role: .destructive) { send("unlink") }
            }
            if busy { ProgressView() }
            if !result.isEmpty {
                Text(result).textSelection(.enabled)
                if let useAnswer { Button("Brug som kladde") { useAnswer(result) } }
            }
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            if let player { Button("Afspil") { player.currentTime = 0; player.play() } }
        }
        .navigationTitle(cloud ? "Cloudroom" : "LocalAI")
        .disabled(busy)
        .onAppear {
            do { pc = try LabComputerPairing.load(owner: owner, bridge: true) }
            catch { result = error.localizedDescription }
            if pc != nil && !busy { send("status") }
        }
        .onChange(of: phase) { if phase == .active && pc != nil && !busy && result.isEmpty && image == nil && player == nil { send("status") } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.wav]) { choice in
            do {
                let url = try choice.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                guard let bytes = try handle.read(upToCount: 4000001), bytes.count <= 4000000 else { throw DirectError.large }
                send("whisper", audio: bytes)
            } catch { result = error.localizedDescription }
        }
    }

    private func send(_ action: String, audio: Data? = nil) {
        guard !busy else { return }
        busy = true
        result = ""
        image = nil
        player?.stop()
        player = nil
        Task { @MainActor in
            defer { busy = false }
            do {
                if action == "pair" {
                    let ticket = try LabComputerPairing.manual(address: address, code: code)
                    code = ""
                    pc = try await LabComputerPairing.pair(ticket, owner: owner, bridge: true)
                }
                guard let link = pc else { return }
                var fields: [String:Any] = [:]
                if let audio {
                    let upload = UUID().uuidString
                    for start in stride(from: 0, to: audio.count, by: 40000) {
                        let end = min(start + 40000, audio.count)
                        fields = ["audio": audio[start..<end].base64EncodedString(), "upload": upload, "offset": start]
                        if end < audio.count {
                            _ = try await LabComputerPairing.request(link, owner: owner, action: "chunk", fields: fields, bridge: true)
                        }
                    }
                }
                if ["chat","code","write","image","tts","rag","cloud"].contains(action) { fields["text"] = text }
                if action == "rag" { fields["document"] = document }
                let reply = try await LabComputerPairing.request(link, owner: owner, action: action == "pair" ? "status" : action, fields: fields, bridge: true)
                if action == "unlink" {
                    try LabComputerPairing.purge(owner: owner, bridge: true)
                    pc = nil
                }
                result = reply["text"] as? String ?? ""
                if let value = reply["image"] as? String, let bytes = Data(base64Encoded: value) { image = UIImage(data: bytes) }
                if let value = reply["audio"] as? String, let bytes = Data(base64Encoded: value) { player = try AVAudioPlayer(data: bytes) }
            } catch { result = error.localizedDescription }
        }
    }
}
