import SwiftUI
import UIKit

/// Only decode visible results. Keep full-size files for editing and sharing.
@MainActor private struct AgentResultPreview: View {
    let file: URL
    @State private var preview: UIImage?
    @State private var missing = false

    var body: some View {
        Group {
            if let preview { Image(uiImage: preview).resizable().scaledToFit() }
            else if missing { Label("Billedet kunne ikke vises", systemImage: "photo") }
            else { ProgressView().frame(maxWidth: .infinity, minHeight: 180) }
        }
        .task(id: file) {
            missing = false
            let bitmap = await StudioGalleryThumbnailCache.shared.image(for: file, in: StudioImageFiles.library, size: .workbench)
            guard !Task.isCancelled else { return }
            preview = bitmap.map { UIImage(cgImage: $0) }
            missing = bitmap == nil
        }
        .onDisappear { preview = nil }
    }
}

@MainActor private struct AgentResultDeletion: View {
    let title: String
    let remove: () -> Void
    @State private var confirming = false
    var body: some View {
        Button("Slet", systemImage: "trash", role: .destructive) { confirming = true }
            .frame(minHeight: 44)
            .accessibilityLabel("Slet billede")
            .confirmationDialog("Slet dette billede?", isPresented: $confirming, titleVisibility: .visible) {
                Button("Slet billede", role: .destructive, action: remove)
                Button("Annuller", role: .cancel) {}
            } message: {
                Text("»\(String(title.prefix(90)))« fjernes fra chat og galleri med tilhørende billeddata. Dine andre versioner, kildefotos og eksporter bevares.")
            }
    }
}

@MainActor struct AgentImageWorkbench: View {
    let bot: VillageBot
    let api: LiveAPI?
    let created: (PrivateChatTurn) -> Void
    @State private var prompt: String
    @State private var imageCount = 1
    // Plan 11 Runde 04 (B): negativ prompt i værkstedet som i studiet.
    // Sendes med i telefon-renderen; PC-kaldet har ingen parameter til
    // den (se createImage og teksten under feltet).
    @State private var negativePrompt = ""
    @State private var first: Data?
    @State private var second: Data?
    @State private var firstLoading = false
    @State private var secondLoading = false
    @State private var model = StudioImageModel.fluxKlein
    @State private var onPC = false
    @State private var downloads = false
    @State private var task: Task<Void, Never>?
    @State private var progress = ""
    @State private var notice: String?
    @State private var results: [PrivateChatTurn] = []
    // Runde D (08B): før/efter-sammenligning mod den valgte reference.
    @State private var compareResult: PrivateChatTurn?
    // Plan 5 (S23): referencen, som den var, da "Sammenlign" blev trykket —
    // ikke det levende first-felt, som "Arbejd videre" kan skifte imens.
    @State private var compareReference: Data?
    // QoL 08-4 (Plan 5): skyderens position huskes mellem sammenligninger.
    @AppStorage("fadedai.workbench.compareFraction") private var compareFraction = 0.5
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @Environment(\.scenePhase) private var phase

    init(bot: VillageBot, api: LiveAPI?, prompt: String = "", reference: Data? = nil,
         created: @escaping (PrivateChatTurn) -> Void) {
        self.bot = bot; self.api = api; self.created = created
        _prompt = State(initialValue: prompt); _first = State(initialValue: reference)
    }
    static func request(_ text: String) -> String? {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let pattern = #"^(?:(?:kan|vil) du (?:lige )?)?(?:lav(?:e)?|generer(?:e)?|tegn(?:e)?) (?:mig )?(?:et )?(?:billede|foto|illustration)(?: af| med)?[ :]+(.+)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive),
              let match = regex.firstMatch(in: clean, range: NSRange(clean.startIndex..., in: clean)),
              let range = Range(match.range(at: 1), in: clean) else { return nil }
        return String(clean[range])
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    FadedCard {
                        VStack(alignment: .leading, spacing: 12) {
                            if palette.isNormal || palette.theme == .faded {
                                MuseIllustratedHeader("Billeder med \(bot.name)", pose: .studio)
                            } else {
                                Text("Billeder med \(bot.name)").font(.title2.bold())
                            }
                            MuseStudioDevice(onPC: $onPC).disabled(api == nil || task != nil)
                            if onPC, let api, first == nil, second == nil, !firstLoading, !secondLoading {
                                PCMediaProfiles(kind: .image, api: api, scope: PCBotToolScope(owner: bot.id, target: api.queueTargetID), initialPrompt: prompt).disabled(task != nil)
                            }
                            if !onPC {
                                Picker("Telefonmodel", selection: $model) {
                                    ForEach(StudioImageModel.allCases) { model in Text(model.title).tag(model) }
                                }.disabled(task != nil)
                                if !model.isInstalled { Button("Hent billedmodel", systemImage: "arrow.down.circle") { downloads = true } }
                            }
                            HStack {
                                Label("Beskrivelse", systemImage: "text.alignleft").font(.subheadline.bold())
                                Spacer()
                                StudioImageCountMenu(count: $imageCount).disabled(task != nil)
                            }
                            TextField("Beskriv billedet eller ændringen", text: $prompt, axis: .vertical).lineLimit(3...8)
                                .padding(14)
                                .background(palette.inputFill, in: .rect(cornerRadius: 16))
                            // Plan 11 Runde 04 (B): negativ prompt som i studiet.
                            TextField("Negativ prompt (valgfri) — hvad billedet ikke skal indeholde", text: $negativePrompt, axis: .vertical).lineLimit(1...3)
                                .padding(14)
                                .background(palette.inputFill, in: .rect(cornerRadius: 16))
                            if onPC && !negativePrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Text("Negativ prompt sendes ikke med på PC her: PC-kaldet har ingen parameter til den. Den bruges kun, når billedet laves på telefonen.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            }
                            ChatPhotoPicker(photo: $first, loading: $firstLoading, onError: { notice = $0 }, addTitle: "Reference 1", replaceTitle: "Skift reference 1")
                            if first != nil {
                                ChatPhotoPicker(photo: $second, loading: $secondLoading, onError: { notice = $0 }, addTitle: "Reference 2", replaceTitle: "Skift reference 2")
                            }
                            if onPC && first != nil {
                                Text("Denne PC-billedforbindelse understøtter tekst. Vælg iPhone og FLUX.2 Klein for at redigere med referencefotos her.")
                                    .font(.subheadline).foregroundStyle(.secondary)
                            } else if second != nil && model != .fluxKlein {
                                Text("To referencefotos kræver FLUX.2 Klein.").font(.subheadline)
                            }
                            Button(imageCount == 4 ? "Lav fire variationer" : "Lav billede",
                                   systemImage: imageCount == 4 ? "square.grid.2x2.fill" : "wand.and.stars") {
                                generate(imageCount)
                                imageCount = 1
                            }.buttonStyle(MuseStudioButtonStyle()).disabled(!ready)
                            if task != nil { ProgressView(progress); Button("Stop", systemImage: "stop.circle") { task?.cancel() } }
                            if let notice { Text(notice).font(.subheadline).foregroundStyle(.secondary) }
                        }
                    }
                    if !results.isEmpty { Text("Resultater · vælg et billede som udgangspunkt").font(.headline) }
                    if let compareResult, let reference = compareReference, let referenceImage = UIImage(data: reference),
                       let name = compareResult.imageName, let file = StudioImageFiles.savedImage(name),
                       let resultImage = UIImage(contentsOfFile: file.path) {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 10) {
                                Text("Før og efter").font(.headline)
                                GeometryReader { area in
                                    ZStack(alignment: .leading) {
                                        Image(uiImage: resultImage).resizable().scaledToFit()
                                            .frame(width: area.size.width)
                                        Image(uiImage: referenceImage).resizable().scaledToFit()
                                            .frame(width: area.size.width)
                                            .mask(alignment: .leading) {
                                                Rectangle().frame(width: area.size.width * CGFloat(compareFraction))
                                            }
                                    }
                                // Plan 5 (S23): resultatets eget sideforhold,
                                // ikke en fast 1,4-ramme, så masken dækker
                                // samme billedområde på begge billeder.
                                }.aspectRatio(resultImage.size.height > 0 ? resultImage.size.width / resultImage.size.height : 1.4, contentMode: .fit)
                                Slider(value: $compareFraction, in: 0...1) { Text("Sammenlign før og efter") }
                                    .accessibilityValue("\(Int(compareFraction * 100)) procent før")
                                HStack {
                                    Text("Før · din reference").font(.caption)
                                    Spacer()
                                    Text("Efter · ny version").font(.caption)
                                    Button("Luk") { self.compareResult = nil; self.compareReference = nil }.font(.caption.weight(.semibold))
                                }.foregroundStyle(.secondary)
                            }
                        }
                    }
                    ForEach(results.reversed()) { result in
                        if let name = result.imageName, let file = StudioImageFiles.savedImage(name) {
                            FadedCard {
                                VStack(alignment: .leading, spacing: 10) {
                                    // QoL 08-2 (Plan 5): "Brug som udgangspunkt"
                                    // direkte på selve resultatbilledet.
                                    AgentResultPreview(file: file).clipShape(.rect(cornerRadius: 18))
                                        .accessibilityLabel(result.prompt)
                                        .overlay(alignment: .bottomTrailing) {
                                            Button("Brug som udgangspunkt", systemImage: "pencil") { useAsStart(file) }
                                                .labelStyle(.iconOnly).buttonStyle(.bordered)
                                                .frame(width: 44, height: 44).padding(8)
                                                .accessibilityLabel("Brug som udgangspunkt")
                                                .disabled(task != nil)
                                        }
                                    Text(result.prompt).font(.caption).lineLimit(3)
                                    HStack {
                                        if first != nil {
                                            Button("Sammenlign", systemImage: "rectangle.lefthalf.inset.filled") {
                                                // Plan 5 (S23): frys referencen ved trykket.
                                                compareReference = first
                                                compareResult = result
                                            }
                                        }
                                        Button("Arbejd videre", systemImage: "pencil") { useAsStart(file) }
                                        ShareLink(item: file) { Image(systemName: "square.and.arrow.up") }.accessibilityLabel("Del billede")
                                        AgentResultDeletion(title: result.prompt) {
                                            guard task == nil, results.contains(where: { $0.id == result.id && $0.imageName == name }) else { return }
                                            delete(result, file: file)
                                        }.id(result.id)
                                    }.buttonStyle(.bordered).disabled(task != nil)
                                }
                            }
                        }
                    }
                }.padding()
            }
            .background { FadedBackground(variant: .studio) }
            .tint(palette.cyan)
            .navigationTitle("Billeder i chat")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tilbage til chat") { dismiss() } } }
            .sheet(isPresented: $downloads) { PhoneModelsView(initialImages: true) }
            .onAppear {
                results = MigratedAppData.shared.regularStudioTurns().filter { $0.botID == bot.id && $0.imageName != nil }
                // QoL 08-1 (Plan 5): gendan en ikke-sendt prompt-tekst for
                // denne bot (kun tekst — ingen billeddata gemmes her).
                if prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   let saved = UserDefaults.standard.string(forKey: "fadedai.workbench.prompt." + bot.id.uuidString), !saved.isEmpty {
                    prompt = saved
                }
            }
            .onChange(of: prompt) { _, value in
                UserDefaults.standard.set(value, forKey: "fadedai.workbench.prompt." + bot.id.uuidString)
            }
            .onChange(of: first) { _, value in if value == nil { second = nil } }
            .onChange(of: phase) { _, value in if value != .active { task?.cancel() } }
            .onDisappear { task?.cancel() }
        }
    }
    /// QoL 08-2 (Plan 5): én fælles vej til at gøre et resultat til nyt
    /// udgangspunkt — brugt både af knappen på billedet og i listen.
    private func useAsStart(_ file: URL) {
        first = try? Data(contentsOf: file); second = nil
        prompt = ""; onPC = false; model = .fluxKlein
        notice = "Billedet er valgt som reference. Beskriv ændringen ovenfor. Den tidligere version bliver bevaret."
    }
    private var ready: Bool {
        task == nil && !firstLoading && !secondLoading && (1...1_000).contains(prompt.trimmingCharacters(in: .whitespacesAndNewlines).count)
            && (onPC ? api != nil && first == nil : model.isInstalled && (second == nil || model == .fluxKlein))
    }
    static func createImage(bot: VillageBot, api: LiveAPI?, text: String, selected: StudioImageModel,
                            pc: Bool, reference: Data? = nil, reference2: Data? = nil,
                            negativePrompt: String = "") async throws -> PrivateChatTurn {
        guard !pc || api != nil else { throw PhoneModelError.unavailable }
        try Task.checkCancellation()
        try StudioImageFiles.prepare(StudioImageFiles.library)
        let negative = negativePrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let bytes: Data
        // Plan 11 Runde 04 (B): seed kendes kun for telefon-renderen og
        // gemmes i metadata nedenfor; PC-vejen har ingen kendt seed.
        var usedSeed: UInt32?
        if pc, let api {
            try PCBotToolScope(owner: bot.id, target: api.queueTargetID).require("generate_image", on: api.queueTargetID)
            // Ærlig grænse: LiveAPI.v2GenerateImage(prompt:) har ingen
            // negativ-prompt-parameter, så den negative prompt sendes
            // ikke med på PC her — kun på telefonen nedenfor.
            bytes = try await api.v2GenerateImage(prompt: text)
        }
        else {
            let seed = UInt32.random(in: 0...UInt32.max)
            usedSeed = seed
            let output = try await StudioImageGeneration.whileDeviceReady(model: selected, protectBattery: true) {
                try await StudioImageGeneration.render(model: selected, prompt: text, negative: negative, seed: seed,
                    source: reference, referenceMode: reference == nil ? nil : .edit, secondReference: reference2)
            }
            guard let output else { throw PhoneModelError.emptyResponse }; bytes = output
        }
        try Task.checkCancellation()
        guard UIImage(data: bytes) != nil else { throw PhoneModelError.emptyResponse }
        let file = try LocalFileStore.safeWriteURL(StudioImageFiles.destination(in: StudioImageFiles.library), within: StudioImageFiles.library)
        try LocalFileStore.writeBytes(bytes, to: file, within: StudioImageFiles.library)
        // Plan 11 Runde 04 (B): sidecar-metadata til værkstedsbilleder, så
        // de bliver fulde galleri-borgere (søgning på prompt/model/tags,
        // info-ark, favoritter). Samme StudioImageDetails-format og samme
        // .json-sidecar, som studiet og galleriet bruger — ingen ny model.
        // Model er kun kendt på telefonen; på PC er den server-side og
        // registreres derfor ikke. Fejl ved metadata må ikke vælte et
        // ellers færdigt billede, så de logges kun; sletning af billedet
        // fjerner også sidecar-filen (StudioImageFiles.deleteSavedImage).
        let details = StudioImageDetails(prompt: text,
                                         negativePrompt: negative.isEmpty ? nil : negative,
                                         seed: usedSeed,
                                         model: pc ? nil : selected.title)
        do {
            let metadata = try JSONEncoder().encode(details)
            guard metadata.count <= 32_768 else { throw LocalFileStore.Failure.tooLarge }
            try LocalFileStore.writeBytes(metadata, to: file.appendingPathExtension("json"),
                                          within: StudioImageFiles.library)
        } catch { AppDiagnostics.record(error) }
        let turn = PrivateChatTurn(prompt: text, reply: "Billede lavet.", imageName: file.lastPathComponent,
            source: pc ? "PC" : "iPhone", botID: bot.id, replyModelName: pc ? nil : selected.title)
        do { try MigratedAppData.shared.saveRegularStudioTurns(MigratedAppData.shared.regularStudioTurns() + [turn]) }
        catch { try? StudioImageFiles.deleteSavedImage(file); throw error }
        if bot.id != VillageBot.lumiID, MusicPlayer.shared.playing, let song = MusicPlayer.shared.current {
            do {
                try PersonalMediaLink.Store().remember(.init(id: turn.id, botID: bot.id, imageName: file.lastPathComponent,
                    prompt: text, musicID: song.id, musicTitle: song.title, musicArtist: song.artist, created: .now))
            } catch { AppDiagnostics.record(error) }
        }
        return turn
    }

    private func generate(_ count: Int) {
        guard ready else { return }
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let negative = negativePrompt
        let reference = first, reference2 = second, selected = model, pc = onPC
        notice = nil
        task = Task {
            var completed = 0
            defer { task = nil }
            do {
                for i in 0..<count {
                    try Task.checkCancellation()
                    progress = "Laver billede \(i + 1) af \(count)…"
                    let turn = try await Self.createImage(bot: bot, api: api, text: text,
                        selected: selected, pc: pc, reference: reference, reference2: reference2,
                        negativePrompt: negative)
                    results.append(turn); created(turn); completed += 1
                }
                notice = count == 1 ? "Billedet er også i chatten." : "Fire forslag er klar og gemt i chatten."
            } catch {
                notice = Task.isCancelled ? "Stoppet. \(completed) færdige billeder er bevaret."
                    : "Kunne ikke lave næste billede: \(error.localizedDescription). \(completed) færdige billeder er bevaret."
            }
        }
    }
    private func delete(_ turn: PrivateChatTurn, file: URL) {
        do {
            try StudioImageFiles.deleteSavedImage(file)
            try MigratedAppData.shared.saveRegularStudioTurns(MigratedAppData.shared.regularStudioTurns().filter { $0.id != turn.id })
            try PersonalMediaLink.Store().remove(turn.id)
            results.removeAll { $0.id == turn.id }
        } catch { notice = "Billedet kunne ikke slettes helt. Prøv igen." }
    }
}

extension AgentPhoneChat {
    @ViewBuilder func generatedImage(_ turn: PrivateChatTurn) -> some View {
        if let name = turn.imageName, let file = StudioImageFiles.savedImage(name), let image = UIImage(contentsOfFile: file.path) {
            ChatZoomPhoto(image: image, title: "Billede fra " + bot.name)
            if turn.imageParentName != nil { Text("Ny version · originalen ligger tidligere i chatten").font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Ret i chat", systemImage: "pencil") {
                    selectImageForRevision(name)
                }.disabled(!keepHistory)
                ShareLink(item: file) { Label("Hent", systemImage: "square.and.arrow.up") }
                AgentResultDeletion(title: turn.prompt) {
                    guard running == nil, turns.contains(where: { $0.id == turn.id && $0.imageName == name }) else { return }
                    do {
                        try StudioImageFiles.deleteSavedImage(file)
                        try MigratedAppData.shared.saveRegularStudioTurns(MigratedAppData.shared.regularStudioTurns().filter { $0.id != turn.id })
                        try PersonalMediaLink.Store().remove(turn.id)
                        turns.removeAll { $0.id == turn.id }
                    } catch { notice = "Billedet kunne ikke slettes helt. Prøv igen." }
                }.id(turn.id)
            }.buttonStyle(.bordered).disabled(running != nil)
        }
    }
}
