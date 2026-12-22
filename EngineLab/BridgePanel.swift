import SwiftUI
import VisionKit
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
    @State private var scanning = false
    @State private var scanned: LabComputerInvite?
    @State private var confirmPair = false
    @State private var reviewTask = false
    @State private var clearUncertain = false
    @State private var reviewedText = ""
    @State private var reviewedLink: String?
    private func ticketKey(_ link:LabComputerInvite) -> String {
        "lab.cloud.task." + owner.uuidString + "." + link.id
    }
    @State private var lastCheck: Date?
    @State private var statusText = ""
    @State private var failure = ""
    @State private var busy = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Form {
            if pc == nil {
                Section("Forbind med din PC") {
                    Text("Åbn FadedAI-parring på PC’en. Slå Tailscale til på begge enheder.")
                    Button("Scan QR-kode", systemImage: "qrcode.viewfinder") {
                        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                            scanning = true
                        } else { failure = "Kameraet er ikke tilgængeligt. Brug engangskoden." }
                    }
                    DisclosureGroup("Indtast kode manuelt") {
                        TextField("Tailscale-adresse", text: $address).keyboardType(.decimalPad)
                        SecureField("Engangskode", text: $code).textInputAutocapitalization(.never)
                        Button("Par denne bot") { send("pair") }
                    }
                }
            } else {
                Section {
                    if let lastCheck {
                        Label("PC’en svarede", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                        Text(lastCheck, style: .time).font(.caption)
                        ForEach(["LocalAI", "Cloudroom"], id: \.self) { service in
                            let ready = statusText.contains(service == "LocalAI" ? "LocalAI · " : "Cloudroom klar")
                            LabeledContent(service, value: ready ? "Klar" : "Intet svar")
                        }
                        DisclosureGroup("Modeller og adresse") {
                            Text(pc?.address ?? "")
                            Text(statusText)
                        }
                    } else {
                        Label(busy ? "Tjekker PC’en…" : "Parret · forbindelse ikke bekræftet", systemImage: "desktopcomputer")
                    }
                    Button("Tjek forbindelse igen") { send("status") }
                }
                Section("Kør en opgave på PC’en") {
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
                        Button(cloud ? "Start ny Codex-opgave på PC’en" : "Kør på PC’en") {
                            if cloud {
                                if let link = pc, UserDefaults.standard.bool(forKey:ticketKey(link) + ".pending") {
                                    clearUncertain = true
                                    return
                                }
                                reviewedText = text
                                reviewedLink = pc?.id
                                reviewTask = true
                            } else { send(mode) }
                        }
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    if cloud { Button("Tjek seneste opgave") { send("check") } }
                }
                Button("Ophæv parring", role: .destructive) { send("unlink") }
            }
            if busy { ProgressView() }
            if !failure.isEmpty { Text(failure).foregroundStyle(.orange) }
            if !result.isEmpty {
                Text(result).textSelection(.enabled)
                if let useAnswer { Button("Brug som kladde") { useAnswer(result) } }
            }
            if let image { Image(uiImage: image).resizable().scaledToFit() }
            if let player { Button("Afspil") { player.currentTime = 0; player.play() } }
        }
        .navigationTitle(cloud ? "Cloudroom" : "LocalAI")
        .disabled(busy)
        .alert("Den sidste opgave er ikke bekræftet", isPresented:$clearUncertain) {
            Button("Tjek status") { send("check") }
            Button("Jeg har kontrolleret PC’en",role:.destructive) {
                if let link = pc { UserDefaults.standard.removeObject(forKey:ticketKey(link) + ".pending") }
            }
            Button("Annuller",role:.cancel) {}
        } message: { Text("Et nyt forsøg kan oprette en ekstra opgave. Tjek den første, før du fortsætter.") }
        .confirmationDialog("Start en ny opgave på den parrede PC?", isPresented:$reviewTask,titleVisibility:.visible) {
            Button("Start ny opgave") {
                guard let link = pc, link.id == reviewedLink, text == reviewedText, !busy else {
                    failure = "Opgaven eller forbindelsen er ændret. Gennemgå igen."
                    return
                }
                send("cloud")
            }
            Button("Annuller",role:.cancel) {}
        } message: { Text("Hvis du allerede har sendt opgaven, så vælg Tjek seneste opgave i stedet.\n\n" + reviewedText) }
        .sheet(isPresented: $scanning, onDismiss: { confirmPair = scanned != nil }) {
            NavigationStack {
                LabPCScanner { outcome in
                    do {
                        let raw = try outcome.get()
                        guard raw.hasPrefix("faded-bridge-v1:") else { throw LabComputerError("Vælg QR-koden fra FadedAI-parring på PC’en.") }
                        let invite = try LabComputerInvite.parse(String(raw.dropFirst("faded-bridge-v1:".count)))
                        guard invite.address.hasPrefix("100.") else { throw LabComputerError("Brug PC’ens Tailscale-adresse.") }
                        scanned = invite
                    } catch { failure = error.localizedDescription }
                    scanning = false
                }.navigationTitle("Scan PC’ens kode").toolbar { Button("Luk") { scanning = false } }
            }
        }
        .alert("Forbind denne bot til PC’en?", isPresented: $confirmPair) {
            Button("Forbind") { send("pair", invite: scanned); scanned = nil }
            Button("Annuller", role: .cancel) { scanned = nil }
        } message: { Text(scanned?.address ?? "") }
        .onAppear {
            do { pc = try LabComputerPairing.load(owner: owner, bridge: true) }
            catch { failure = error.localizedDescription }
            if pc != nil && !busy { send("status") }
        }
        .onChange(of: phase) { if phase == .active && pc != nil && !busy { send("status") } }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.wav]) { choice in
            do {
                let url = try choice.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: url)
                defer { try? handle.close() }
                guard let bytes = try handle.read(upToCount: 4000001), bytes.count <= 4000000 else { throw DirectError.large }
                send("whisper", audio: bytes)
            } catch { failure = error.localizedDescription }
        }
    }

    private func send(_ action: String, audio: Data? = nil, invite: LabComputerInvite? = nil) {
        guard !busy else { return }
        let submittedText = text
        let ticket = action == "cloud" ? UUID().uuidString.lowercased() : pc.flatMap { UserDefaults.standard.string(forKey:ticketKey($0)) }
        if action == "cloud", let link = pc {
            guard !UserDefaults.standard.bool(forKey:ticketKey(link) + ".pending") else { clearUncertain = true; return }
            UserDefaults.standard.set(ticket,forKey:ticketKey(link))
            UserDefaults.standard.set(true,forKey:ticketKey(link) + ".pending")
        }
        busy = true
        failure = ""
        if action == "status" || action == "pair" {
            lastCheck = nil
        } else {
            result = ""
            image = nil
            player?.stop()
            player = nil
        }
        Task { @MainActor in
            defer { busy = false }
            do {
                if action == "pair" {
                    let ticket = try invite ?? LabComputerPairing.manual(address: address, code: code)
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
                if ["chat","code","write","image","tts","rag","cloud"].contains(action) { fields["text"] = submittedText }
                if action == "cloud" || action == "check", let ticket { fields["taskID"] = ticket }
                if action == "rag" { fields["document"] = document }
                let reply = try await LabComputerPairing.request(link, owner: owner, action: action == "pair" ? "status" : action, fields: fields, bridge: true)
                if action == "cloud" || action == "check", let ticket {
                    guard reply["taskID"] as? String == ticket, let state = reply["state"] as? String, !state.isEmpty else {
                        failure = "Ingen matchende kvittering. Kontrollér Cloudroom på PC’en før en ny opgave."
                        return
                    }
                    guard UserDefaults.standard.string(forKey:ticketKey(link)) == ticket else { return }
                    let uncertain = UserDefaults.standard.bool(forKey:ticketKey(link) + ".pending")
                    UserDefaults.standard.removeObject(forKey:ticketKey(link) + ".pending")
                    if uncertain && action == "cloud" && text == submittedText { text = "" }
                }
                if action == "unlink" {
                    UserDefaults.standard.removeObject(forKey:ticketKey(link) + ".pending")
                    UserDefaults.standard.removeObject(forKey:ticketKey(link))
                    try LabComputerPairing.purge(owner: owner, bridge: true)
                    UserDefaults.standard.removeObject(forKey: "lab.pc.chat.v1." + owner.uuidString)
                    pc = nil
                    lastCheck = nil
                    statusText = ""
                    return
                }
                if action == "status" || action == "pair" {
                    statusText = reply["text"] as? String ?? ""
                    lastCheck = Date()
                    return
                }
                result = reply["text"] as? String ?? ""
                if let value = reply["image"] as? String, let bytes = Data(base64Encoded: value) { image = UIImage(data: bytes) }
                if let value = reply["audio"] as? String, let bytes = Data(base64Encoded: value) { player = try AVAudioPlayer(data: bytes) }
            } catch { failure = error.localizedDescription }
        }
    }
}
