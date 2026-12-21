#if canImport(UIKit)
import SwiftUI
import Vision
import VisionKit
import PhotosUI

private struct LabPCStatus: Decodable {
    struct File: Decodable, Identifiable { let id: String; let name: String; let bytes: Int; let owned: Bool? }
    struct Job: Decodable, Identifiable {
        let id: String
        let status: String
        let prompt: String
        let result: String?
        let error: String?
        let fileID: String?
        let verified: Bool?
        let owned: Bool?
        var label: String {
            ["queued":"I kø", "running":"Arbejder", "completed":"Gemt", "cancelled":"Annulleret",
             "failed":"Fejl"][status] ?? status
        }
    }
    struct Backup: Decodable, Identifiable { let id: String; let created: TimeInterval }
    let status: String
    let existing: String?
    let message: String?
    let tools: [String]
    let peers: [String]
    let files: [File]
    let jobs: [Job]
    let snapshots: [Backup]
    var label: String {
        ["running":"Klar", "starting":"Starter", "stopped":"Stoppet", "unavailable":"Ikke klar"][status] ?? status
    }
}

struct LabPCScanner: UIViewControllerRepresentable {
    let completed: (Result<String, Error>) -> Void
    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let completed: (Result<String, Error>) -> Void
        var ended = false
        var started = false
        init(completed: @escaping (Result<String, Error>) -> Void) { self.completed = completed }
        func start(_ scanner: DataScannerViewController) {
            guard !started, !ended else { return }
            started = true
            do { try scanner.startScanning() }
            catch { finish(scanner, .failure(error)) }
        }
        func finish(_ scanner: DataScannerViewController, _ outcome: Result<String, Error>) {
            guard !ended else { return }
            ended = true
            scanner.stopScanning()
            completed(outcome)
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish(scanner, .failure(error))
        }
        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                if case let .barcode(code) = item, let payload = code.payloadStringValue {
                    finish(scanner, .success(payload))
                    return
                }
            }
        }
    }
    func makeCoordinator() -> Coordinator { Coordinator(completed: completed) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                               recognizesMultipleItems: false)
        scanner.delegate = context.coordinator
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {
        let coordinator = context.coordinator
        Task { @MainActor in coordinator.start(scanner) }
    }
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        coordinator.ended = true
        scanner.stopScanning()
    }
}

struct LabComputerView: View {
    let owner: UUID
    @State private var pc: LabComputerInvite?
    @State private var info: LabPCStatus?
    @State private var scanner = false
    @State private var pendingInvite: LabComputerInvite?
    @State private var manualMode = false
    @State private var address = ""
    @State private var code = ""
    @State private var status = ""
    @State private var prompt = ""
    @State private var source = ""
    @State private var candidate: LabCatalogPackage?
    @State private var fileText = ""
    @State private var busy = false
    @State private var confirmation = ""
    @State private var confirming = false
    @State private var confirmAction: (() -> Void)?
    @State private var operation: Task<Void, Never>?

    var body: some View {
        List {
            Section("Testcenter") {
                NavigationLink("Vælg testenhed") {
                    LabDeviceReview(pc: pc, owner: owner)
                }
            }
            Section("FadedAI Test · \(owner.uuidString.prefix(8))") {
                if let pc {
                    Label(pc.address + " · " + String(pc.id.prefix(8)), systemImage: "lock.shield")
                    if let existing = pc.existing {
                        Label("FadedAI · \(existing.prefix(8))", systemImage: "desktopcomputer")
                        Text("Samme skrivebord som i FadedAI. Skærm, åbne logins og ændringer er fælles. PC’en skal være tændt.")
                            .font(.footnote)
                    }
                    Button("Opdatér status") { refresh() }
                } else {
                    Text("Åbn Modelcenter → FadedAI Test på PC’en. Vælg Find eksisterende computer, skriv de otte tegn ovenfor, og vælg skrivebordet. Scan koden her.")
                    Text("Vil du starte med et tomt miljø, vælg Ny testcomputer på PC’en.").font(.footnote)
                    Button("Scan PC’ens QR-kode", systemImage: "qrcode.viewfinder") {
                        pendingInvite = nil
                        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
                            scanner = true
                        } else {
                            manualMode = true
                            status = "Kameraet er ikke klar. Giv kameraadgang i iPhone-indstillinger, eller brug engangskoden."
                        }
                    }
                    DisclosureGroup("Indtast kode manuelt", isExpanded: $manualMode) {
                        TextField("PC’ens IPv4-adresse", text: $address).keyboardType(.numbersAndPunctuation)
                        SecureField("Engangskode fra PC", text: $code)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Par denne bot") {
                            run {
                                let invite = try LabComputerPairing.manual(address: address, code: code)
                                code = ""
                                pc = try await LabComputerPairing.pair(invite, owner: owner)
                                try await update()
                            }
                        }.disabled(code.isEmpty || address.isEmpty)
                    }
                }
                if busy { ProgressView() }
                if !status.isEmpty { Text(status).font(.footnote).textSelection(.enabled) }
            }
            if pc != nil {
                transfers
                if let info {
                    desktop(info)
                    jobs(info)
                    files(info)
                }
                Section("Fjern adgang") {
                    Button("Glem PC på iPhone", role: .destructive) {
                        ask("Kun den lokale parring slettes. Bevar PC-filer og importerede nøgler. Fjern også parringen i Modelcenter på PC’en.") {
                            run { try disconnect() }
                        }
                    }
                    if pc?.existing != nil {
                        Button("Fjern kun testparring", role: .destructive) {
                            ask("Fjern testadgangen på PC og iPhone? Skrivebord, opgaver, filer og importerede nøgler bevares.") {
                                run {
                                    _ = try await request("detach", ["confirm": owner.uuidString.lowercased()])
                                    try disconnect()
                                }
                            }
                        }
                    } else {
                        Button("Slet denne bots computer", role: .destructive) {
                            ask("Fjern denne bots Docker-miljø, browserprofil, filer, opgaver, sikkerhedskopier og parring. Andre bots og deres kopier bevares.") {
                                run {
                                    _ = try await request("delete", ["confirm": owner.uuidString.lowercased()])
                                    try disconnect()
                                }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Bottens computer")
        .disabled(busy)
        .onAppear {
            do {
                pc = try LabComputerPairing.load(owner: owner)
                if pc != nil { refresh() }
            } catch { status = error.localizedDescription }
        }
        .onDisappear { operation?.cancel() }
        .confirmationDialog(confirmation, isPresented: $confirming, titleVisibility: .visible) {
            Button("Bekræft") { confirmAction?(); confirmAction = nil }
            Button("Annullér", role: .cancel) { confirmAction = nil }
        }
        .sheet(isPresented: $scanner, onDismiss: confirmScannedPairing) {
            NavigationStack {
                LabPCScanner { outcome in
                    do {
                        pendingInvite = try LabComputerInvite.parse(outcome.get())
                    } catch {
                        manualMode = true
                        status = "Kunne ikke scanne. \(error.localizedDescription) Brug engangskoden fra PC’en."
                    }
                    scanner = false
                }
                .navigationTitle("Scan QR på PC")
                .toolbar { Button("Luk") { scanner = false } }
            }
        }
    }

    private func confirmScannedPairing() {
        guard let invite = pendingInvite else { return }
        pendingInvite = nil
        guard invite.matches(owner: owner) else { status = "Koden er til en anden testbot."; return }
        let target = invite.existing.map { "det eksisterende FadedAI-skrivebord \($0.prefix(8)) på " } ?? ""
        ask("Par denne bot med \(target)\(invite.address)?") {
            run {
                pc = try await LabComputerPairing.pair(invite, owner: owner)
                try await update()
            }
        }
    }

    private var transfers: some View {
        Section("Kan bruges efter PC’en slukkes") {
            Text("Tjenester kræver internet. Godkend først en nøgle i Modelcenter på PC’en. Overførslen gælder kun denne bot i to minutter.")
                .font(.footnote)
            ForEach(["nvidia", "openrouter"], id: \.self) { provider in
                Button("Hent \(provider == "nvidia" ? "NVIDIA" : "OpenRouter")-nøgle") {
                    ask("Erstat denne bots nøgle til \(provider)? Hvis udbyderen bruges, skifter botten til iPhone, indtil du har kontrolleret nøglen.") {
                        run {
                            let data = try await request("credential", ["provider": provider])
                            guard let key = data["key"] as? String else { throw DirectError.invalid }
                            try LabCloud.importKey(owner: owner, provider: provider, key: key)
                            status = "Nøglen er gemt. Vælg udbyderen under Cloud, tryk på Kontrollér og hent modeller, og gem dit modelvalg."
                        }
                    }
                }
            }
            Button("Vis forbindelsespakke fra PC") {
                run {
                    candidate = nil
                    let result = try await request("catalog")
                    guard let obj = result["package"] as? [String:Any] else { throw DirectError.invalid }
                    candidate = try LabCatalogPackage.parse(JSONSerialization.data(withJSONObject: obj))
                    status = "Gennemgå tjenesterne. Der gives ingen adgang ved import."
                }
            }
            if let candidate {
                ForEach(candidate.services) { item in
                    VStack(alignment: .leading) {
                        Text(item.name)
                        Text(item.url).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button("Importér \(candidate.services.count) forslag") {
                    run {
                        let count = try LabCatalogStore.merge(candidate, owner: owner)
                        self.candidate = nil
                        status = "\(count) nye forslag under Forbindelser."
                    }
                }
            }
        }
    }

    @ViewBuilder private func desktop(_ info: LabPCStatus) -> some View {
        Section("Linux på PC · " + info.label) {
            if let message = info.message { Text(message).font(.footnote) }
            Text(info.existing == nil
                 ? "Privat Docker-miljø uden internet. Dvale efter 20 minutter uden aktivitet eller ventende opgaver. Browser og filer bevares."
                 : "Testappen sætter ikke den oprindelige computer i dvale. Du kan kun slette testbottens egne filer og opgaver her.")
                .font(.caption).foregroundStyle(.secondary)
            if info.status == "running", let pc {
                NavigationLink("Overtag skrivebordet") { LabComputerScreen(owner: owner, pc: pc) }
                Button("Åbn lokal browser") { send("browser") }
                Button("Vis ressourceforbrug") { send("resources") }
            }
            if ["running", "starting"].contains(info.status) {
                Button("Stop computer") {
                    if info.existing != nil { ask("Stop også skrivebordet i FadedAI?") { send("stop") } }
                    else { send("stop") }
                }
            } else if info.existing == nil || info.status == "stopped" {
                Button("Start eller genoptag") {
                    if info.existing != nil { ask("Genoptag det oprindelige skrivebord i FadedAI?") { send("start") } }
                    else { send("start") }
                }
            }
        }
    }

    private func jobs(_ info: LabPCStatus) -> some View {
        Section("Arbejd på PC") {
            TextField("Opgave eller tekst til værktøj", text: $prompt, axis: .vertical)
            ForEach(info.tools, id: \.self) { tool in
                Button(tool == "words" ? "Tæl ord og tegn på PC" : "Beregn SHA-256 på PC") {
                    send("tool", ["tool":tool, "text":prompt])
                }.disabled(prompt.isEmpty)
            }
            Picker("Vedhæft PC-fil", selection: $source) {
                Text("Ingen").tag("")
                ForEach(info.files) { file in Text(file.name).tag(file.id) }
            }
            Button("Send opgave til PC’ens lokale model") { enqueue(prompt, item: source) }
                .disabled(prompt.isEmpty || (info.existing != nil && info.status == "unavailable"))
            Button("Gem tekst som fil på PC") {
                send("upload", ["name":"Notat-\(UUID().uuidString.prefix(6)).txt", "text":prompt])
            }.disabled(prompt.isEmpty || (info.existing != nil && info.status == "unavailable"))
            ForEach(info.jobs) { job in
                DisclosureGroup(job.label + " · " + String(job.prompt.prefix(52))) {
                    Text("PC-opgave · " + job.id).font(.caption.monospaced()).textSelection(.enabled)
                    Text(job.prompt)
                    if let result = job.result { Text(result).textSelection(.enabled) }
                    if let verified = job.verified {
                        Label(verified ? "Filindhold bekræftet" : "Filindhold kunne ikke bekræftes",
                              systemImage: verified ? "checkmark.shield" : "exclamationmark.triangle")
                            .font(.footnote)
                    }
                    if let error = job.error { Text(error) }
                    if ["failed","cancelled"].contains(job.status) {
                        Button("Prøv opgaven igen") { enqueue(job.prompt, item: job.fileID ?? "") }
                            .disabled(info.existing != nil && info.status == "unavailable")
                    } else if ["running","queued"].contains(job.status) && (info.existing == nil || job.owned == true) {
                        Button("Annullér opgaven") { send("cancel", ["item":job.id]) }
                    }
                    if !["running", "queued"].contains(job.status) && (info.existing == nil || job.owned == true) {
                        Button("Slet opgave og resultat", role: .destructive) { remove(job.id) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func files(_ info: LabPCStatus) -> some View {
        Section("Botfiler på PC") {
            if !fileText.isEmpty { Text(fileText).textSelection(.enabled) }
            ForEach(info.files) { file in
                DisclosureGroup(file.name + " · \(file.bytes) B") {
                    Button("Læs den gemte tekst") {
                        run { fileText = try await request("file", ["item":file.id])["content"] as? String ?? "" }
                    }
                    Button("Kontrollér mod skrivebordet") { send("verify", ["item":file.id]) }
                    if info.existing == nil || file.owned == true {
                        Button("Slet denne fil", role: .destructive) { remove(file.id) }
                    }
                    ForEach(info.peers, id: \.self) { peer in
                        Button("Del kopi med bot \(peer.prefix(8))") {
                            ask("Send kun \(file.name) til bot \(peer)? Modtageren beholder en selvstændig kopi.") {
                                send("share", ["item": file.id, "peer":peer])
                            }
                        }
                    }
                }
            }
        }
        if info.existing == nil {
            Section("Sikkerhedskopier af gemte tekster") {
                Button("Gem en kopi af tekstfilerne") { send("snapshot") }.disabled(info.files.isEmpty)
                ForEach(info.snapshots) { snapshot in
                    DisclosureGroup(Date(timeIntervalSince1970: snapshot.created).formatted()) {
                        Button("Gendan manglende tekster") { send("restore", ["item":snapshot.id]) }
                        Button("Slet kopi", role: .destructive) {
                            ask("Fjern kun denne kopi fra PC’en?") { send("removeSnapshot", ["item":snapshot.id]) }
                        }
                    }
                }
            }
        }
    }

    private func ask(_ title: String, _ action: @escaping () -> Void) {
        confirmation = title
        confirmAction = action
        confirming = true
    }

    private func remove(_ id: String) {
        ask("Slet filen og dens eventuelle resultatopgave fra denne PC? Sikkerhedskopier og delte kopier bevares.") {
            run {
                _ = try await request("removeItem", ["item":id, "confirm":id])
                fileText = ""
                if source == id { source = "" }
                try await update()
            }
        }
    }

    private func disconnect() throws {
        try LabComputerPairing.purge(owner: owner)
        pc = nil
        info = nil
        candidate = nil
        fileText = ""
        source = ""
    }

    private func request(_ action: String, _ fields: [String:Any] = [:]) async throws -> [String:Any] {
        guard let pc else { throw DirectError.changed }
        return try await LabComputerPairing.request(pc, owner: owner, action: action, fields: fields)
    }

    private func run(_ action: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        status = ""
        operation = Task {
            defer { busy = false }
            do { try await action() }
            catch is CancellationError {}
            catch { status = error.localizedDescription }
        }
    }

    private func enqueue(_ text: String, item: String) {
        ask("Send opgaven og den valgte fil til den parrede PC? Dette kan starte Docker.") {
            send("job", ["text":text, "item":item, "requestID":UUID().uuidString.lowercased()])
        }
    }

    private func send(_ action: String, _ fields: [String:Any] = [:]) {
        run {
            let result = try await request(action, fields)
            status = result["message"] as? String ?? "PC’en har bekræftet handlingen."
            try await update()
        }
    }

    private func refresh() { run { try await update() } }

    private func update() async throws {
        let response = try await request("status")
        let result = try JSONDecoder().decode(LabPCStatus.self, from: JSONSerialization.data(withJSONObject: response))
        guard result.existing == pc?.existing else { throw DirectError.changed }
        info = result
    }
}
private struct MaskedDeviceFrame: View {
    let image: UIImage
    @State private var hidden = Set<Int>()
    var body: some View {
        VStack {
            Text("Tryk på en række for at skjule eller vise den. Masken gælder samme område, også når indholdet flytter sig.").font(.caption)
            Image(uiImage: image).resizable().scaledToFit().privacySensitive()
                .accessibilityHidden(true)
                .overlay {
                    VStack(spacing: 0) {
                        ForEach(0..<16, id: \.self) { row in
                            Rectangle().fill(hidden.contains(row) ? Color.black : Color.clear)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    if !hidden.insert(row).inserted { hidden.remove(row) }
                                }
                                .accessibilityLabel("Række " + String(row + 1))
                                .accessibilityValue(hidden.contains(row) ? "Skjult" : "Synlig")
                        }
                    }
                }
        }
    }
}

private struct LabAndroidMonitor: View {
    let owner: UUID
    @Environment(\.scenePhase) private var phase
    @State private var devices: [String] = []
    @State private var serial: String?
    @State private var session = ""
    @State private var frame: UIImage?
    @State private var status = ""
    @State private var refresh = UUID()
    @State private var reveal = false
    @State private var protectedRows: Set<Int> = [0,15]
    private var mask: String { (0..<16).map { protectedRows.contains($0) ? "1" : "0" }.joined() }

    var body: some View {
        List {
            Section("Fjern · Android via LocalAI-broen") {
                Text("Kun til testtelefoner. PC’en skjuler fundne tekstlinjer og dine valgte rækker før overførsel. Tekstgenkendelse kan overse værdier. Brug kun testdata. Stop afslutter billedhentning. Sessionen udløber efter 30 sekunders inaktivitet.").font(.caption)
                if let serial {
                    Text(serial + " · " + String(session.prefix(8)))
                    Button("Stop visning") { stop("Stoppet") }
                    Toggle("Vis skærmen", isOn: $reveal)
                    if phase == .active, reveal, let frame {
                        MaskedDeviceFrame(image: frame)
                    }
                } else {
                    DisclosureGroup("Skjul før overførsel · " + String(protectedRows.count) + " af 16") {
                        Text("Række 1 er øverst. Vælg mindst én række. Stop visningen for at ændre valget.")
                        ForEach(0..<16, id: \.self) { i in
                            Toggle("Skjul række " + String(i + 1), isOn: Binding(get: { protectedRows.contains(i) }, set: { value in
                                if value { protectedRows.insert(i) } else { protectedRows.remove(i) }
                            }))
                        }
                    }
                    ForEach(devices, id: \.self) { device in
                        Button("Start · " + device) { serial = device }.disabled(protectedRows.isEmpty)
                    }
                    Button("Find telefoner") { refresh = UUID() }
                }
                Text(status)
            }
        }
        .navigationTitle("Testtelefon")
        .onDisappear { stop("Stoppet") }
        .onChange(of: phase) { _, value in
            if value != .active { stop("Afbrudt") }
        }
        .task(id: refresh.uuidString + (serial ?? "")) {
            guard phase == .active else { return }
            do {
                guard let link = try LabComputerPairing.load(owner: owner, bridge: true) else {
                    status = "Par først LocalAI-broen."
                    return
                }
                guard let selected = serial else {
                    let result = try await LabComputerPairing.request(link, owner: owner, action: "phones", bridge: true)
                    try Task.checkCancellation()
                    devices = result["phones"] as? [String] ?? []
                    if let error = result["error"] as? String { status = error }
                    else if devices.isEmpty { status = "Ingen godkendte telefoner. Kontrollér ADB og LAB_ANDROID_SERIALS." }
                    return
                }
                status = "Forbinder…"
                let result = try await LabComputerPairing.request(link, owner: owner, action: "phoneStart", fields: ["serial":selected], bridge: true)
                try Task.checkCancellation()
                guard result["maskProtocol"] as? String == "rows16-ocr-v1", let token = result["session"] as? String else { throw DirectError.invalid }
                session = token
                while phase == .active && serial == selected {
                    let reply = try await LabComputerPairing.request(link, owner: owner, action: "phoneFrame", fields: ["session":token,"mask":mask], bridge: true)
                    try Task.checkCancellation()
                    guard reply["maskProtocol"] as? String == "rows16-ocr-v1", reply["session"] as? String == token, let raw = reply["image"] as? String,
                          let bytes = Data(base64Encoded: raw), let next = UIImage(data: bytes) else { throw DirectError.invalid }
                    if let frame, frame.size != next.size { reveal = false }
                    frame = next
                    status = "Seneste billede · " + Date().formatted(date: .omitted, time: .standard)
                    try await Task.sleep(for: .seconds(1))
                }
            } catch {
                if !Task.isCancelled { stop("Afbrudt · " + error.localizedDescription) }
            }
        }
    }

    private func stop(_ message: String) {
        serial = nil; frame = nil; session = ""; reveal = false; devices = []; status = message
    }
}

private struct LabDeviceReview: View {
    let pc: LabComputerInvite?
    let owner: UUID
    @Environment(\.scenePhase) private var phase
    @State private var remote = false
    @State private var selection: PhotosPickerItem?
    @State private var frame: UIImage?
    @State private var revealed = false
    @State private var problem = ""
    @State private var started = Date()
    @State private var results: [Bool] = []
    private let checks = ["Er hele skærmen synlig?", "Er næste handling tydelig?", "Er følsomme værdier skjult?"]

    var body: some View {
        List {
            Section("Testenhed") {
                NavigationLink("Fjern · Android") { LabAndroidMonitor(owner: owner) }
                Picker("Vælg kilde", selection: $remote) {
                    Text("Lokal · iPhone").tag(false)
                    Text("Fjern · Docker").tag(true)
                }.pickerStyle(.segmented)
            }
            if remote {
                Section("Fjern · PC via parring") {
                    if let pc {
                        NavigationLink("Åbn live-skrivebord") { LabComputerScreen(owner: owner, pc: pc) }
                        Text("Viser PC’ens Docker-skrivebord. Ingen fjernstyring af telefonen.")
                    } else { Text("Gå tilbage og par denne bot med PC’en først.") }
                }
            } else {
                Section("Manuel gennemgang · kun på iPhone") {
                    PhotosPicker(selection: $selection, matching: .screenshots) {
                        Label("Vælg skærmbillede", systemImage: "photo")
                    }
                    Text("Billedet bliver på telefonen. Resultaterne slettes, når du forlader visningen eller skifter kilde.")
                        .font(.footnote)
                    if !problem.isEmpty { Text(problem) }
                    if let frame {
                        Toggle("Vis skærmbillede", isOn: $revealed)
                        if revealed && phase == .active {
                            MaskedDeviceFrame(image: frame)
                                .accessibilityLabel("Valgt skærmbillede")
                        }
                    }
                }
                if frame != nil {
                    Section("Kontrol · " + started.formatted(date: .omitted, time: .standard)) {
                        ProgressView(value: Double(results.count), total: Double(checks.count))
                        ForEach(results.indices, id: \.self) { i in
                            Label(checks[i], systemImage: results[i] ? "checkmark.circle" : "exclamationmark.triangle")
                                .accessibilityValue(results[i] ? "Ja" : "Nej")
                        }
                        if results.count < checks.count {
                            Text(checks[results.count]).font(.headline)
                            Button("Ja") { record(true) }.disabled(!revealed)
                            Button("Nej · kræver rettelse") { record(false) }.disabled(!revealed)
                        } else {
                            Text("Gennemgået · " + String(results.filter { !$0 }.count) + " til rettelse")
                        }
                        Button("Fortryd seneste kontrol") { _ = results.popLast() }.disabled(results.isEmpty)
                    }
                }
            }
        }
        .navigationTitle("Testenhed")
        .onChange(of: phase) { _, value in if value != .active { revealed = false } }
        .onChange(of: remote) { _, _ in selection = nil; clear() }
        .task(id: selection) {
            clear()
            guard let item = selection, !remote else { return }
            do {
                guard let data = try await item.loadTransferable(type: Data.self),
                      data.count <= 25_000_000, let image = UIImage(data: data)
                else { throw DirectError.invalid }
                try Task.checkCancellation()
                frame = image
                started = Date()
            } catch {
                if !Task.isCancelled { problem = "Kunne ikke åbne billedet. Vælg et skærmbillede på højst 25 MB." }
            }
        }
    }

    private func clear() {
        frame = nil; results = []; problem = ""; revealed = false
    }

    private func record(_ value: Bool) {
        guard revealed, phase == .active, results.count < checks.count else { return }
        results.append(value)
        if results.count == checks.count { revealed = false }
    }
}
#endif
