import SwiftUI

@MainActor struct LabModelLibrary: View {
    @ObservedObject var chat: LabChat
    let onSelect: (GGUFPhoneModel) -> Void
    let onDelete: (GGUFPhoneModel) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var category = "Alle"
    @State private var chatModels = false
    @State private var privateStudio = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Picker("Modelkategori", selection: $category) {
                        ForEach(["Alle", "Chat", "Billede", "Lyd"], id: \.self) { Text($0) }
                    }.pickerStyle(.segmented)
                    if category == "Alle" || category == "Billede" {
                        Button { privateStudio = true } label: {
                            entry("Billedstudie", detail: LabImageModel.allCases.map(\.rawValue).joined(separator: " · "), symbol: "photo.on.rectangle")
                        }
                    }
                    if category == "Alle" || category == "Lyd" {
                        NavigationLink {
                            LabVoiceStudio(chat: chat, bot: chat.bot)
                        } label: {
                            entry("Stemmestudie", detail: "Dansk og amerikansk engelsk", symbol: "waveform")
                        }
                    }
                    if category == "Alle" || category == "Chat" {
                        Button { chatModels = true } label: {
                            entry("Chatmodeller", detail: "Find og hent en model til iPhone", symbol: "arrow.down.circle")
                        }
                    }
                }.padding()
            }
            .background(LabPalette.dusk.ignoresSafeArea())
            .navigationTitle("Bibliotek")
            .toolbar { Button("Færdig") { dismiss() } }
            .sheet(isPresented: $chatModels) { LabDownloadsView(onSelect: onSelect, onDelete: onDelete) }
            .fullScreenCover(isPresented: $privateStudio) { LabPrivateChat(imagesOnly: true) }
        }
    }

    private func entry(_ title: String, detail: String, symbol: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).font(.title2)
            VStack(alignment: .leading) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption)
        }.foregroundStyle(.primary).padding(18)
         .labGlass(in: RoundedRectangle(cornerRadius: 18))
    }
}

@MainActor struct LabDownloadsView: View {
    private let downloads = LabDownloads.shared
    private let onSelect: (GGUFPhoneModel) -> Void
    private let onDelete: ((GGUFPhoneModel) -> Void)?
    @Environment(\.dismiss) private var dismiss
    @State private var models = GGUFPhoneModel.installed
    @State private var search = ""
    @State private var results: [GGUFHub.Repository] = []
    @State private var detail: GGUFHub.Detail?
    @State private var message = ""
    @State private var request: String?
    @State private var key = ""
    @State private var keySaved = false
    @State private var keyMessage = ""
    @State private var removeKey = false
    @State private var cancelID: UUID?
    @State private var removing: GGUFPhoneModel?

    init(onSelect: @escaping (GGUFPhoneModel) -> Void = { _ in },
         onDelete: ((GGUFPhoneModel) -> Void)? = nil) {
        self.onSelect = onSelect
        self.onDelete = onDelete
    }

    var body: some View {
        NavigationStack {
            List {
                NavigationLink("Afprøv Swiftlet MoE på iPhone") { LabMoEView() }
                transfer
                Section {
                    Text("Begge modeller har 9 milliarder parametre. XXS fylder mindst. Q4 gemmer flere detaljer i vægtene. En større fil er ingen garanti for bedre svar.").font(.subheadline)
                    fileRow(LabDownloads.xxs, title: "Qwen3.5 9B · IQ3_XXS")
                    fileRow(GGUFHub.qwenHauhau, title: "Qwen3.5 9B · HauhauCS Q4_K_M")
                } header: {
                    Text("Lokale modeller")
                } footer: {
                    Text("Hentes direkte fra Hugging Face til din iPhone. Vi kontrollerer filens størrelse og SHA‑256. Den ledige RAM ved start afgør, om modellen kan køre.")
                }
                discovery
                access
            }
            .navigationTitle("Hent model")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Færdig") { dismiss() } }
            .onAppear { keySaved = GGUFHubKey.load() != nil }
            .onReceive(NotificationCenter.default.publisher(for: .labModelInstalled)) { _ in
                models = GGUFPhoneModel.installed
            }
            .task(id: request) { if let request { await load(request) } }
            .alert("Slet ufærdig hentning?", isPresented: shown($cancelID)) {
                Button("Stop og slet", role: .destructive) {
                    if let cancelID, downloads.pending?.uuid == cancelID { downloads.cancel() }
                }
                Button("Annuller", role: .cancel) {}
            } message: { Text("Kun den ufærdige hentning og dens genoptagelsesdata fjernes. Installerede modeller bevares.") }
            .alert("Slet lokal model?", isPresented: shown($removing)) {
                Button("Slet lokal kopi", role: .destructive) {
                    if let removing, downloads.pending?.installationID != removing.uuid {
                        onDelete?(removing)
                        models = GGUFPhoneModel.installed
                        if models.contains(where: { $0.uuid == removing.uuid }) {
                            message = "Modellen kunne ikke fjernes. Prøv igen, når den er ledig."
                        }
                    }
                }
                Button("Annuller", role: .cancel) {}
            } message: { Text("Testappens kopi, målinger og vurderinger fjernes. Samtaler og originalen bevares.") }
            .alert("Fjern læsenøgle?", isPresented: $removeKey) {
                Button("Fjern fra iPhone", role: .destructive) {
                    GGUFHubKey.remove()
                    keySaved = GGUFHubKey.load() != nil
                    keyMessage = keySaved ? "Nøglen kunne ikke fjernes." : "Nøglen er fjernet fra testappen."
                }
                Button("Annuller", role: .cancel) {}
            } message: { Text("Din konto og dine hentede modeller påvirkes ikke.") }
        }
    }

    private func shown<T>(_ value: Binding<T?>) -> Binding<Bool> {
        Binding(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }

    @ViewBuilder private var transfer: some View {
        if let item = downloads.pending {
            Section("Hentning på iPhone") {
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.file.name).font(.subheadline)
                    if let value = downloads.progress {
                        ProgressView(value: value)
                        Text(value >= 1 ? "Kontrollerer filen…" : "\(value.formatted(.percent)) af \(size(item.file))")
                            .font(.caption).monospacedDigit()
                    } else if !downloads.interrupted {
                        ProgressView("Forbereder hentning…")
                    }
                    if let notice = downloads.notice { Text(notice).font(.caption) }
                }
                HStack {
                    if downloads.interrupted {
                        Button("Fortsæt", systemImage: "play.fill") { downloads.resume() }
                    } else {
                        Button("Pause", systemImage: "pause.fill") { downloads.pause() }
                            .disabled(downloads.isPausing || downloads.progress == 1)
                    }
                    Spacer()
                    Button("Stop og slet", systemImage: "trash", role: .destructive) { cancelID = item.uuid }
                }.buttonStyle(.borderless)
            }
        } else if let notice = downloads.notice {
            Section { Text(notice).font(.subheadline) }
        }
    }

    private func size(_ file: GGUFHub.File) -> String {
        ByteCountFormatter.string(fromByteCount: file.bytes, countStyle: .file)
    }

    private func information(_ file: GGUFHub.File) -> some View {
        let small = file.id == LabDownloads.xxs.id
        let larger = file.id == GGUFHub.qwenHauhau.id
        let measured = LabMetrics.shared.rows.first { row in
            row.code == .ok && ((small && row.engine == .xxs) || (larger && row.engine == .hauhau9))
        }
        let family = file.name.uppercased()
        let quant = family.firstMatch(of: #/(?:^|[-_. ])((?:I?Q[1-8]|F16|BF16|F32)(?:_[A-Z0-9]+)*)\./#)
        let free = try? URL.applicationSupportDirectory.resourceValues(forKeys:[.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage
        return DisclosureGroup("Om modellen") {
            VStack(alignment:.leading,spacing:9) {
                Text(small ? "Den mindste af de to 9B-filer. Godt udgangspunkt til lokal chat, når plads og RAM er begrænset." :
                    larger ? "En anden variant af Qwen3.5 med mindre komprimering end XXS. Kræver mere plads. Sammenlign selv tekst og værktøjskald." :
                    (detail?.repository.purpose ?? "Tekstmodel")).font(.subheadline)
                if let quant { LabeledContent("Filformat",value:"GGUF · " + String(quant.1)) }
                LabeledContent("Lager på iPhone",value:size(file))
                if let free {
                    LabeledContent("Ledig plads",value:ByteCountFormatter.string(fromByteCount:free,countStyle:.file))
                    if free < file.bytes && !models.contains(where: { $0.url.lastPathComponent == file.name }) {
                        Text("Der er mindre ledig plads end filens størrelse.").foregroundStyle(.orange)
                    }
                }
                if let measured {
                    Text("Seneste vellykkede kørsel med denne variant").font(.caption.bold())
                    if let first = measured.firstTokenMS { LabeledContent("Første tekst",value:"\(first) ms") }
                    if let peak = measured.peakMiB { LabeledContent("Appens målte RAM-top",value:"\(peak) MiB") }
                    LabeledContent("Hele kørslen",value:"\(measured.milliseconds) ms")
                } else {
                    Text("Ingen gemte målinger for denne variant.")
                }
                Text("RAM og hastighed afhænger af samtalens længde og andre apps.")
                Text("Lokal tekst med PC’en slukket. Søgning og eksterne tjenester kan kræve internet. Værktøjer og dansk er ikke garanteret.")
                if let repo = detail?.repository, repo.id == file.repository, let license = repo.license {
                    LabeledContent("Licens",value:license)
                }
                if let url = GGUFHub.modelCardURL(file.repository) { Link("Se udgiverens modelkort",destination:url) }
            }.font(.caption).foregroundStyle(.secondary)
        }.font(.subheadline)
    }

    private func fileRow(_ file: GGUFHub.File, title: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title ?? file.name).font(.headline).textSelection(.enabled)
            Text("\(size(file)) · \(file.repository)").font(.caption).foregroundStyle(.secondary)
            information(file)
            if let model = models.first(where: { $0.url.lastPathComponent == file.name }) {
                if model.bytes == file.bytes {
                    HStack {
                        Button("Brug lokal kopi", systemImage: "checkmark.circle") {
                            guard let installed = GGUFPhoneModel.installed(model.uuid) else {
                                models = GGUFPhoneModel.installed
                                return
                            }
                            onSelect(installed)
                            dismiss()
                        }.buttonStyle(.bordered)
                        Spacer()
                        deleteButton(model)
                    }
                } else {
                    Text("En anden fil har samme navn. Fjern den først.").font(.caption)
                    deleteButton(model)
                }
            } else if downloads.pending?.file.id == file.id {
                Text(downloads.interrupted ? "På pause" : "Hentes…").font(.subheadline)
            } else {
                Button("Hent model", systemImage: "arrow.down.circle.fill") { downloads.start(file) }
                    .buttonStyle(.borderedProminent).disabled(downloads.pending != nil)
            }
        }.padding(.vertical, 4)
    }

    @ViewBuilder private func deleteButton(_ model: GGUFPhoneModel) -> some View {
        if onDelete != nil {
            Button("Slet", systemImage: "trash", role: .destructive) { removing = model }
                .buttonStyle(.borderless).disabled(downloads.pending?.installationID == model.uuid)
        } else {
            Text("Administrér i Mine modeller").font(.caption)
        }
    }

    private var discovery: some View {
        Section {
            TextField("Modelnavn eller modelkortets URL", text: $search)
                .textInputAutocapitalization(.never).autocorrectionDisabled().submitLabel(.search)
                .onSubmit { submit() }
            if request != nil {
                Button("Afbryd søgning", role: .cancel) { request = nil }
            } else {
                Button("Søg på Hugging Face", systemImage: "magnifyingglass") { submit() }
                    .disabled(search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if request != nil { ProgressView("Henter modeloplysninger…") }
            if !message.isEmpty { Text(message).font(.subheadline) }
            if let detail {
                if !results.isEmpty {
                    Button("Vis søgeresultater", systemImage: "chevron.left") { self.detail = nil; message = "" }
                }
                if let url = detail.repository.cardURL { Link(detail.repository.id, destination: url) }
                if detail.repository.offersTextOnly { Text("Denne testapp bruger kun modellens tekstdel.").font(.caption) }
                if detail.repository.requiresAccess { Text("Kræver adgang hos Hugging Face og en læsenøgle.").font(.caption) }
                ForEach(detail.files) { file in fileRow(file) }
            } else {
                ForEach(results) { repo in
                    Button { request = repo.id } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(repo.id)
                            Text(repo.purpose).foregroundStyle(.secondary).font(.caption)
                            if let license = repo.license { Text(license).font(.caption2) }
                            if repo.requiresAccess { Label("Kræver adgang",systemImage:"key").font(.caption) }
                        }
                    }.disabled(request != nil)
                }
            }
        } header: {
            Text("Find flere modeller")
        } footer: {
            Text("Kun dit søgeord eller modelnavn sendes ved søgning. Vælg en samlet GGUF-fil. Ikke alle modeller passer til motoren eller telefonens RAM.")
        }
    }

    private func submit() {
        let term = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        detail = nil
        results = []
        message = ""
        guard term.utf8.count <= 400 else { message = "Forkort din søgning."; return }
        request = term
    }

    private func load(_ term: String) async {
        defer { if !Task.isCancelled, request == term { request = nil } }
        message = ""
        do {
            if term.contains("/") {
                let repository = try GGUFHub.modelCardRepository(term)
                let model = try await GGUFHub.model(in: repository)
                try Task.checkCancellation()
                detail = model
                if model.files.isEmpty { message = "Ingen egnede GGUF-filer med kontrolsum. Prøv et andet modelkort." }
            } else {
                let matches = try await GGUFHub.search(term).filter(\.canTryTextGGUF)
                try Task.checkCancellation()
                results = matches
                if matches.isEmpty { message = "Ingen tekstmodeller fundet. Prøv en anden søgning." }
            }
        } catch {
            if !Task.isCancelled { message = (error as? GGUFHub.Failure)?.message ?? GGUFHub.Failure.request.message }
        }
    }

    private var access: some View {
        Section {
            SecureField(keySaved ? "Ny læsenøgle" : "hf_…", text: $key)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(keySaved ? "Udskift læsenøgle" : "Gem læsenøgle") {
                do {
                    try GGUFHubKey.save(key)
                    key = ""
                    keySaved = true
                    keyMessage = "Nøglen er gemt. Adgangen kontrolleres ved brug."
                } catch { keyMessage = "Kunne ikke gemme læsenøglen. Tjek, at den begynder med hf_." }
            }.disabled(key.isEmpty)
            if keySaved { Button("Fjern læsenøgle", role: .destructive) { removeKey = true } }
            if !keyMessage.isEmpty { Text(keyMessage).font(.caption) }
        } header: {
            Text("Hugging Face · valgfrit")
        } footer: {
            Text("Offentlige modeller kræver ingen nøgle. Testappen gemmer en læsenøgle i iPhones nøglering og sender den kun til Hugging Face ved adgangskrav.")
        }
    }
}
