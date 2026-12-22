#if canImport(UIKit)
import AVFAudio
import FadedAICloneRuntime
import SwiftUI

@MainActor private final class DanishDownloads: ObservableObject {
    static let shared = DanishDownloads()
    @Published var active: LabDanishWeight?
    @Published var message: String?
    private var task: Task<Void,Never>?
    func install(_ weight:LabDanishWeight) {
        guard active == nil, !weight.present else { return }
        active = weight
        message = nil
        task = Task {
            defer { active = nil; task = nil }
            do { try await weight.install() }
            catch { message = Task.isCancelled ? "Hentning stoppet." : "Hentning eller kontrol mislykkedes. Tjek plads og internet." }
        }
    }
    func cancel() { task?.cancel() }
    func remove(_ weight:LabDanishWeight) {
        guard !LabVoiceGate.busy, active == nil else { message = "Stop først den aktive opgave."; return }
        active = weight
        Task {
            defer { active = nil }
            await LabClone.unload()
            guard !LabVoiceGate.busy else { message = "Afslut først afspilningen."; return }
            do { try FileManager.default.removeItem(at:weight.file); message = "Vægtene er fjernet." }
            catch { message = "Kunne ikke slette vægtene." }
        }
    }
}

@MainActor private struct LabVoiceReview: View {
    let take: LabVoiceTake
    let phrase: String
    let language: String
    @State private var result = "Kontrollerer ord lokalt…"
    var body: some View {
        Text(result).font(.caption).foregroundStyle(.secondary).task {
            let hint = await LabLocalListen.check(take.audio, expected:LabPronunciation.read(phrase, language:language), language:language)
            if !Task.isCancelled { result = hint }
        }
    }
}

@MainActor struct LabVoiceStudio: View {
    private enum Source: String, Identifiable {
        case clone, supertonic, eleven
        var id: String { rawValue }
    }
    @ObservedObject var chat: LabChat
    let owner: UUID
    @Environment(\.scenePhase) private var phase
    @Environment(\.dismiss) private var dismiss
    @StateObject private var speech = LabSpeech()
    @ObservedObject private var pocket = LabPicoPack.pocket
    @ObservedObject private var danish = DanishDownloads.shared
    @State private var removeDanish: LabDanishWeight?
    @State private var openPacks = Set<String>()
    @State private var removePocket = false
    @ObservedObject private var pico = LabPicoPack.shared
    @State private var removePico = false
    @ObservedObject private var turbo = LabCloneModels.turbo
    @State private var removeTurbo = false
    @State private var reviewAudio = false
    @State private var choices: [LabVoiceSettings]
    @State private var index = 0
    @State private var phrase: String
    @State private var takes: [Int:LabVoiceTake] = [:]
    @State private var auditionIDs: [Int:UUID] = [:]
    @State private var saved = Set<UUID>()
    @State private var source: Source?
    @State private var sample: URL?
    @State private var openImported = false
    @State private var clips: [LabAudioShelf.Clip] = []
    @State private var deleting: LabAudioShelf.Clip?
    @State private var status = ""
    private let accent = Color(red:0.76,green:0.68,blue:1)
    private static let da = "Hej! Jeg er klar til at hjælpe dig. Skal vi tage et kig på dagen sammen?"
    private static let en = "Hi! I’m ready to help. Shall we take a look at your day together?"

    init(chat: LabChat, bot: LabBot, text: String? = nil) {
        self.chat = chat
        owner = bot.id
        var first = bot.speech
        if first.choice.kind == .system, !first.choice.id.isEmpty,
           let voice = AVSpeechSynthesisVoice(identifier:first.choice.id) {
            first.language = voice.language
            first.select(.init(kind:.system,id:voice.identifier,name:voice.name))
        }
        _choices = State(initialValue:[first,LabVoiceSettings(language:first.language),LabVoiceSettings(language:first.language)])
        _phrase = State(initialValue:text ?? (first.language == "en-US" ? Self.en : Self.da))
    }

    private var bot: LabBot? { chat.directory.bots.first { $0.id == owner } }
    private var shelf: LabAudioShelf { LabAudioShelf(owner:owner) }
    private var draft: LabVoiceSettings { choices[index] }
    private var canUseCloud: Bool { bot?.access.cloud == true && bot?.access.services == true }
    private var maximum: Int { LabVoicePlan.clipLimit(draft.choice.kind) }

    var body: some View {
        Group {
            if let bot {
                studio(bot)
                    .sheet(item:$speech.consent) { pending in
                        LabVoiceConsent(speech:speech,request:pending,bot:bot,voice:draft)
                    }
            } else {
                ContentUnavailableView("Botten findes ikke længere",systemImage:"person.slash")
            }
        }
        .navigationTitle("Stemmestudie").navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement:.confirmationAction) {
            Button("Brug til bot") { apply() }.disabled(chat.busy || bot == nil || (!draft.choice.local && !canUseCloud))
        }}
        .preferredColorScheme(.dark).tint(accent)
        .sheet(item:$source,onDismiss:returnedFromSource) { item in
            NavigationStack { picker(item) }.preferredColorScheme(.dark).tint(accent)
        }
        .alert("Slet denne lydfil?",isPresented:Binding(get:{ deleting != nil },set:{ if !$0 { deleting = nil } }),
               presenting:deleting) { clip in
            Button("Slet",role:.destructive) {
                do { try shelf.remove(clip.id); reload() } catch { speech.error = error.localizedDescription }
            }
            Button("Annuller",role:.cancel) {}
        } message: { clip in Text("Fjerner \(clip.name) fra denne bot. Din originale fil bevares.") }
        .voiceEvents(speech)
        .onAppear { reload() }
        .onChange(of:phase) { _,state in if state != .active { speech.stop() } }
        .onChange(of:chat.busy) { _,busy in if busy { speech.stop() } }
        .onChange(of:speech.take?.id) { _,_ in
            if let take = speech.take, let slot = auditionIDs.first(where:{ $0.value == take.id })?.key {
                takes[slot] = take
            }
            speech.take = nil
        }
        .onDisappear {
            speech.stop()
            Task { await LabVoiceGate.releaseIfIdle() }
            if source == nil && !openImported { cleanSample() }
        }
    }

    private func studio(_ bot: LabBot) -> some View {
        List {
            Section {
                HStack(spacing:16) {
                    LabSpeakingPortrait(meter:speech.meter,bot:bot,mood:speech.playing ? .speaking : .idle,
                                        animate:source == nil && speech.consent == nil)
                        .frame(width:68,height:76)
                    VStack(alignment:.leading,spacing:4) {
                        Text(bot.name).font(.subheadline).foregroundStyle(.secondary)
                        Text(draft.choice.name).font(.headline)
                        Label(draft.choice.local ? "På iPhone" : "ElevenLabs · kræver internet",
                              systemImage:draft.choice.local ? "iphone" : "cloud").font(.caption).foregroundStyle(accent)
                    }
                }.listRowBackground(LinearGradient(colors:[.indigo.opacity(0.52),.purple.opacity(0.19)],
                                                  startPoint:.topLeading,endPoint:.bottomTrailing))
                Picker("Sammenlign",selection:Binding(get:{ index },set:{ new in
                    speech.stop(); speech.error = nil; index = new; status = ""
                })) {
                    Text("A · \(choices[0].choice.name)").tag(0)
                    Text("B · \(choices[1].choice.name)").tag(1)
                    Text("C · \(choices[2].choice.name)").tag(2)
                }.pickerStyle(.segmented)
            } footer: {
                Text("Prøv tre stemmer med samme tekst. Kun den valgte stemme gemmes, når du trykker på Brug til bot.")
            }
            Toggle("Kontrollér nye lokale prøver på iPhone", isOn:$reviewAudio)
            audition(bot)
            favorites(bot)
            danishPacks
            englishPack
            packSection("Plapre Pico", "Dansk", ready: pico.ready, partial: pico.partial, busy: pico.progress != nil) {
                Text("Fem faste danske stemmer · ca. 693 MB. Lokal tale uden PC. Kan ikke klone din optagelse.").font(.caption)
                if let progress = pico.progress {
                    ProgressView(value:progress)
                    Button("Stop hentning") { pico.stop() }
                } else {
                    if pico.ready {
                        ForEach(["tor","ida","liv","ask","kaj"],id:\.self) { speaker in
                            Button("Vælg " + speaker.capitalized) {
                                modify {
                                    $0.select(.init(kind:.pico,id:speaker,name:"Pico · " + speaker.capitalized))
                                    $0.language = "da-DK"; $0.style = nil
                                }
                                updatePrompt("da-DK")
                            }
                        }
                    } else { Button(pico.partial ? "Fortsæt med gemte filer" : "Hent Plapre Pico") { pico.start() } }
                    if pico.ready || pico.partial {
                        Button("Slet kun Plapre Pico",role:.destructive) { removePico = true }
                            .confirmationDialog("Fjern model og delvise filer? Gemte lydklip bevares.",isPresented:$removePico) {
                                Button("Slet Pico",role:.destructive) { pico.remove() }
                            }
                    }
                }
                if let notice = pico.notice { Text(notice) }
                Link("syvai og 42futures · tilpasset fra Core ML-udgaven · CC BY 4.0",destination:URL(string:"https://huggingface.co/42futures/plapre-pico-coreml")!)
            }
            packSection("Chatterbox Turbo", "Engelsk", ready: turbo.installed, partial: turbo.partial, busy: turbo.progress != nil) {
                Text("Vælg en godkendt egen stemme og Engelsk (USA). Vælg derefter Turbo under Motor og udtryk. Turbo bruges også af Røst 350M. Accenten afhænger af din optagelse.").font(.caption)
                if let progress = turbo.progress {
                    ProgressView(value:progress)
                    Button("Sæt hentning på pause") { turbo.pause() }
                } else {
                    if !turbo.installed {
                        Button(turbo.partial ? "Genoptag Turbo" : "Hent Turbo") { turbo.download() }
                    }
                    if turbo.installed || turbo.partial {
                        Button("Slet kun Turbo",role:.destructive) { removeTurbo = true }
                            .confirmationDialog("Kun Turbo-filer fjernes. Stemmer og den flersprogede model bevares.",isPresented:$removeTurbo) {
                                Button("Slet Turbo",role:.destructive) { Task { await turbo.removeModel() } }
                            }
                    }
                }
                if let notice = turbo.notice { Text(notice) }
            }.disabled(turbo.removing)
            sources
            settings
            library
        }
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge:.bottom) {
            if speech.active != nil {
                Button(speech.playing ? "Stop oplæsning" : "Stop klargøring",systemImage:"stop.fill") {
                    speech.stop()
                }.buttonStyle(.borderedProminent).controlSize(.large).padding(10)
                    .frame(maxWidth:.infinity).labGlass(in: Rectangle())
            }
        }
    }

    private func audition(_ bot: LabBot) -> some View {
        Section("Prøvelyt") {
            TextField("Skriv en kort tekst",text:Binding(get:{ phrase },set:{ value in
                speech.stop(); speech.take = nil; takes.removeAll(); auditionIDs.removeAll(); saved.removeAll()
                phrase = value; status = ""; speech.error = nil
            }),axis:.vertical).lineLimit(2...6)
            HStack {
                Button(draft.choice.local ? "Lav og afspil" : "Godkend oplæsning…",systemImage:"waveform") {
                    status = ""
                    let request = UUID()
                    auditionIDs[index] = request
                    speech.request(id:request,bot:bot,text:phrase,voice:draft,studio:true)
                }.disabled(chat.busy || speech.active != nil || phrase.count > maximum ||
                           phrase.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty ||
                           (!draft.choice.local && !canUseCloud))
                Spacer()
                Text("\(phrase.count)/\(maximum)").font(.caption.monospacedDigit())
                    .foregroundStyle(phrase.count > maximum ? Color.orange : Color.secondary)
            }
            if phrase.count > maximum {
                Text("Forkort teksten for at gemme ét klip. Lokale stemmer kan læse længere svar direkte fra chatten.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ForEach([0,1,2],id:\.self) { slot in
                if let take = takes[slot] {
                    HStack {
                        Button {
                            speech.replay(take.audio,id:take.id,owner:owner,rate:choices[slot].rate)
                        } label: {
                            VStack(alignment:.leading) {
                                Label((["A · ","B · ","C · "][slot])+take.name,systemImage:"play.fill").lineLimit(1)
                                Text("Klar på \(take.seconds, specifier:"%.1f") sek. · genafspil lokalt")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer()
                        Button(saved.contains(take.id) ? "Gemt" : "Gem") {
                            do {
                                try save(take.audio,name:take.name)
                                saved.insert(take.id)
                            } catch { speech.error = error.localizedDescription }
                        }.disabled(saved.contains(take.id))
                    }.buttonStyle(.borderless)
                    if reviewAudio && choices[slot].choice.local {
                        LabVoiceReview(take:take, phrase:phrase, language:choices[slot].language).id(take.id)
                    }
                }
            }
            if let error = speech.error {
                Label(error,systemImage:"exclamationmark.triangle").font(.callout).foregroundStyle(.orange)
            } else if !status.isEmpty {
                Label(status,systemImage:"checkmark.circle").font(.callout).foregroundStyle(.mint)
            }
        }
    }

    private func modify(_ change: (inout LabVoiceSettings) -> Void) {
        speech.stop()
        speech.error = nil
        speech.take = nil
        status = ""
        let original = draft
        change(&choices[index])
        if original.choice != draft.choice || original.language != draft.language || original.pitch != draft.pitch || original.style != draft.style {
            auditionIDs.removeValue(forKey:index)
            takes.removeValue(forKey:index)
        }
    }

    private func setting<T>(_ key: WritableKeyPath<LabVoiceSettings,T>) -> Binding<T> {
        Binding(get:{ draft[keyPath:key] },set:{ value in modify { $0[keyPath:key] = value } })
    }

    private func packSection<Rows: View>(_ title: String, _ language: String, ready: Bool,
                                        partial: Bool = false, busy: Bool, detail: String? = nil, @ViewBuilder rows: () -> Rows) -> some View {
        let content = rows()
        return Section {
            DisclosureGroup(isExpanded: Binding(get: { openPacks.contains(title) }, set: { expand in
                if expand { openPacks.insert(title) } else { openPacks.remove(title) }
            })) {
                content.buttonStyle(.borderless)
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title).font(.headline)
                        Text(language).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if busy {
                        ProgressView().accessibilityLabel("Henter")
                    } else if ready {
                        Label("Hentet", systemImage: "checkmark.circle.fill").font(.caption).foregroundStyle(.mint)
                    } else if let detail {
                        Text(detail).font(.caption).foregroundStyle(.secondary)
                    } else if partial {
                        Text("Delvist hentet").font(.caption).foregroundStyle(.secondary)
                    }
                }.padding(.vertical, 4)
            }
        }
    }

    private var danishPacks: some View {
        packSection("Røst V3", "Dansk · forsøg", ready: LabDanishWeight.allCases.allSatisfy { $0.present },
                    partial: false, busy: danish.active != nil, detail: LabDanishWeight.allCases.contains { $0.present } ? "1 af 2 hentet" : nil) {
            Text("Vælg en godkendt egen stemme, Dansk og derefter Motor og udtryk. Lokal CPU-afspilning kan være langsom. Stop andre lokale modeller først.").font(.caption)
            ForEach(LabDanishWeight.allCases,id:\.self) { weight in
                VStack(alignment:.leading,spacing:6) {
                    Text(weight.rawValue).bold()
                    Text(weight == .small ? "1,92 GB ekstra · kræver Chatterbox Turbo" : "2,14 GB ekstra · kræver Chatterbox flersproget").font(.caption)
                    if weight == .small && !turbo.available {
                        Text("Hent grundpakken under Chatterbox Turbo.").font(.caption)
                    } else if weight == .large && !LabCloneModels.shared.available {
                        Text("Hent grundpakken under Min egen stemme.").font(.caption)
                    }
                    if danish.active == weight {
                        ProgressView("Henter og kontrollerer…")
                        Button("Annuller hentning") { danish.cancel() }
                    } else if weight.present {
                        Button("Slet kun " + weight.rawValue,role:.destructive) { removeDanish = weight }
                    } else {
                        Button("Hent " + weight.rawValue) { danish.install(weight) }.disabled(danish.active != nil)
                    }
                }.buttonStyle(.borderless)
            }
            if let message = danish.message { Text(message).font(.caption) }
            Link("CoRal · Røst V3 · modeller og OpenRAIL-vilkår",destination:URL(string:"https://huggingface.co/collections/CoRal-project/rost-v3")!)
        }.confirmationDialog("Fjern kun de valgte danske vægte? Stemmer og grundpakke bevares.",isPresented:Binding(get:{removeDanish != nil},set:{if !$0 {removeDanish = nil}}),presenting:removeDanish) { weight in
            Button("Slet " + weight.rawValue,role:.destructive) { danish.remove(weight) }
        }
    }

    private var englishPack: some View {
            packSection("Pocket TTS", "Engelsk", ready: pocket.ready, partial: pocket.partial, busy: pocket.progress != nil) {
                Text("Seks engelske stemmer til lokal oplæsning uden PC. Vurdér selv accenten. Pakkestørrelsen er ikke målt.").font(.caption)
                if pocket.progress != nil {
                    ProgressView("Henter stemmepakken…")
                    Button("Stop hentning") { pocket.stop() }
                } else {
                    if pocket.ready {
                        ForEach(PocketSpeech.voices,id:\.self) { speaker in
                            Button("Vælg " + speaker.capitalized) {
                                modify {
                                    $0.select(.init(kind:.pocket,id:speaker,name:"Pocket · " + speaker.capitalized))
                                    $0.language = "en-US"; $0.style = nil
                                }
                                updatePrompt("en-US")
                            }
                        }
                    } else { Button(pocket.partial ? "Fortsæt med gemte filer" : "Hent Pocket TTS") { pocket.start() } }
                    if pocket.ready || pocket.partial {
                        Button("Slet kun Pocket TTS",role:.destructive) { removePocket = true }
                            .confirmationDialog("Fjern model og delvise filer? Gemte lydklip bevares.",isPresented:$removePocket) {
                                Button("Slet Pocket",role:.destructive) { pocket.remove() }
                            }
                    }
                }
                if let notice = pocket.notice { Text(notice) }
                Link("Kyutai · Pocket TTS og stemmelicenser",destination:URL(string:"https://huggingface.co/kyutai/pocket-tts")!)
            }
    }

    private func favorites(_ bot: LabBot) -> some View {
        let list = bot.voiceFavorites ?? []
        return Section("Mine favoritter") {
            Button("Gem denne indstilling som favorit", systemImage:"star") {
                changeFavorite(draft, adding:true)
            }.disabled(!draft.choice.local || list.contains(draft) || chat.busy)
            ForEach(list.indices, id:\.self) { i in
                let item = list[i]
                HStack {
                    Button {
                        do {
                            try validate(item)
                            modify { $0 = item }
                            updatePrompt(item.language)
                        } catch { speech.error = error.localizedDescription }
                    } label: {
                        VStack(alignment:.leading) {
                            Text(item.choice.name)
                            Text("\(item.language) · \(item.rate,specifier:"%.2f")× · \(item.style ?? "Standard")").font(.caption)
                        }
                    }
                    Spacer()
                    Button("Fjern kun favorit", systemImage:"star.slash",role:.destructive) {
                        changeFavorite(item, adding:false)
                    }.labelStyle(.iconOnly)
                }.buttonStyle(.borderless)
            }
        }
    }

    private func changeFavorite(_ item: LabVoiceSettings, adding: Bool) {
        if !chat.navigate({ directory in try directory.editBot(owner) { bot in
            var list = bot.voiceFavorites ?? []
            list.removeAll { $0 == item }
            if adding { list.append(item) }
            bot.voiceFavorites = list
        } }) { speech.error = chat.notice }
    }

    private func updatePrompt(_ language: String) {
        guard phrase == Self.da || phrase == Self.en else { return }
        let next = language == "en-US" ? Self.en : Self.da
        guard next != phrase else { return }
        speech.stop(); speech.take = nil; phrase = next
        auditionIDs.removeAll(); takes.removeAll(); saved.removeAll()
    }

    private func select(_ choice: LabVoiceChoice) {
        modify { $0.select(choice) }
        source = nil
    }

    private func show(_ item: Source) {
        speech.stop()
        speech.error = nil
        status = ""
        source = item
    }

    private var sources: some View {
        Section {
            Picker(selection:Binding(get:{
                draft.choice.kind == .system ? draft.choice.id : "#other"
            },set:{ id in
                if id.isEmpty { select(.standard) }
                else if let voice = AVSpeechSynthesisVoice(identifier:id) {
                    select(.init(kind:.system,id:id,name:voice.name))
                }
            })) {
                if draft.choice.kind != .system { Text("Vælg Apple").tag("#other") }
                Text("Standard").tag("")
                ForEach(AVSpeechSynthesisVoice.speechVoices().filter { $0.language == draft.language },id:\.identifier) { voice in
                    Text(voice.name).tag(voice.identifier)
                }
            } label: { Label("Apple",systemImage:"iphone") }
            Button("Min egen stemme",systemImage:"mic.badge.plus") { show(.clone) }
            Text("Egen stemme bruger Chatterbox til dansk og engelsk. Supertonic tilbyder faste stemmer. Begge kan bruges lokalt efter hentning.").font(.caption)
            Button("Supertonic 3",systemImage:"waveform.path") { show(.supertonic) }
            Button("ElevenLabs",systemImage:"cloud") { show(.eleven) }
        } header: { Text("Stemmer og downloads") }
        footer: {
            Text(canUseCloud
                 ? "Optag, vælg en lydfil eller hent en tilgængelig originaloptagelse. Hent lokale modeller én gang. ElevenLabs bruger internet."
                 : "ElevenLabs kræver både Cloud og Forbindelser under botprofilens Rettigheder. Du kan stadig fjerne nøglen lokalt.")
        }
    }

    private var settings: some View {
        Section {
            if draft.choice.local {
                Picker("Sprog",selection:Binding(get:{ draft.language },set:{ value in
                    modify { v in
                        v.language = value
                        if value != "da-DK" && LabDanishWeight(rawValue:v.style ?? "") != nil { v.style = nil }
                        if value != "en-US" && v.style == "Turbo" { v.style = nil }
                        if v.choice.kind == .system { v.select(.standard) }
                    }
                    updatePrompt(value)
                })) {
                    Text("Dansk").tag("da-DK")
                    Text("Engelsk (USA)").tag("en-US")
                }.disabled(draft.choice.kind == .pico || draft.choice.kind == .pocket)
                if draft.choice.kind != .system {
                    Text("Den lokale models udtale afhænger af stemmen. Vælg en amerikansk Apple-stemme for en fast amerikansk accent.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if draft.choice.kind == .clone {
                    Picker("Motor og udtryk", selection: Binding(get:{ draft.style ?? "Standard" },set:{ value in
                        modify { $0.style = value }
                    })) {
                        ForEach(["Standard","Rolig","Livlig"], id:\.self) { Text($0) }
                        if draft.language == "da-DK" {
                            ForEach(LabDanishWeight.allCases,id:\.self) { weight in
                                if weight.present || draft.style == weight.rawValue {
                                    Text(weight.rawValue).tag(weight.rawValue)
                                }
                            }
                        }
                        if draft.language == "en-US" && (turbo.available || draft.style == "Turbo") {
                            Text("Turbo · engelsk").tag("Turbo")
                        }
                    }
                }
                Toggle("Læs nye chatsvar op",isOn:setting(\.automatic))
            } else {
                Label("Manuel godkendelse pr. oplæsning · automatisk sprog",systemImage:"hand.raised")
                    .font(.footnote)
            }
            VStack(alignment:.leading) {
                Text("Afspilningstempo · \(draft.rate,specifier:"%.2f")×")
                Slider(value:setting(\.rate),in:0.7...1.35,step:0.05).accessibilityLabel("Tempo")
            }
            if draft.choice.kind == .system {
                VStack(alignment:.leading) {
                    Text("Tonehøjde · \(draft.pitch,specifier:"%.2f")×")
                    Slider(value:setting(\.pitch),in:0.75...1.25,step:0.05).accessibilityLabel("Tonehøjde")
                }
            }
        } header: { Text("Oplæsning") }
        footer: { Text("Tempoet gælder afspilning. Gemte filer beholder stemmens oprindelige tempo.") }
    }

    private var library: some View {
        Section {
            if clips.isEmpty {
                Text("Dine gemte klip og hentede oplæsninger vises her.").foregroundStyle(.secondary)
            }
            ForEach(clips) { clip in
                HStack(spacing:16) {
                    Button {
                        do { speech.replay(try shelf.read(clip.id),id:clip.id,owner:owner,rate:draft.rate) }
                        catch { speech.error = error.localizedDescription }
                    } label: {
                        HStack {
                            Image(systemName:"play.circle.fill").font(.title2)
                            VStack(alignment:.leading) {
                                Text(clip.name).lineLimit(1)
                                Text(clip.date,style:.date).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Spacer()
                    ShareLink(item:clip.url) { Image(systemName:"square.and.arrow.up") }.accessibilityLabel("Del lydfil")
                    Button(role:.destructive) {
                        speech.stop()
                        deleting = clip
                    } label: { Image(systemName:"trash") }.accessibilityLabel("Slet lydfil")
                }.buttonStyle(.borderless)
            }
        } header: { Text("På denne iPhone · \(clips.count)") }
    }

    @ViewBuilder private func picker(_ item: Source) -> some View {
        switch item {
        case .clone: LabCloneView(owner:owner,imported:sample,language:draft.language) { voice, language in
            modify { $0.select(voice); $0.language = language; $0.style = nil }
            updatePrompt(language)
            source = nil
        }
        case .supertonic: LabSuperView(choose:select)
        case .eleven:
            LabElevenView(owner:owner,choose:select,useSample:{ url in
                sample = url
                openImported = true
                source = nil
            },saveAudio:{ data,name in try save(data,name:name) },onlineAllowed:canUseCloud)
        }
    }

    private func cleanSample() {
        guard let sample else { return }
        let tmp = FileManager.default.temporaryDirectory.standardizedFileURL
        if sample.deletingLastPathComponent().standardizedFileURL.path == tmp.path,
           sample.lastPathComponent.hasPrefix("FadedAI-reference-") {
            try? FileManager.default.removeItem(at:sample)
        }
        self.sample = nil
    }

    private func returnedFromSource() {
        if openImported {
            openImported = false
            source = .clone
        } else {
            cleanSample()
            do { try validate(draft) }
            catch { speech.error = error.localizedDescription }
        }
        reload()
    }

    private func reload() {
        do { clips = try shelf.list() }
        catch { clips = []; speech.error = error.localizedDescription }
    }

    private func save(_ data: Data,name: String) throws {
        guard bot != nil else { throw LabVoiceFailure.missing }
        let clip = try shelf.save(data,title:name)
        clips.insert(clip,at:0)
        status = "Gemt på iPhone · " + clip.name
    }

    private func validate(_ chosen: LabVoiceSettings) throws {
        switch chosen.choice.kind {
        case .eleven:
            guard canUseCloud else { throw LabVoiceFailure.restricted }
            try LabEleven.validate(owner:owner,id:chosen.choice.id)
        case .clone:
            let roest = LabDanishWeight(rawValue:chosen.style ?? "")
            if let roest { guard roest.present && chosen.language == "da-DK" else { throw LabVoiceFailure.unavailable } }
            guard ((chosen.style == "Turbo" || roest == .small) ? turbo.available : LabCloneModels.shared.available), let id = UUID(uuidString:chosen.choice.id) else {
                throw LabVoiceFailure.unavailable
            }
            _ = try LabCloneStore.Store(owner:owner).playback(id)
        case .pocket:
            guard pocket.ready, chosen.language == "en-US" else { throw LabVoiceFailure.unavailable }
        case .pico:
            guard pico.ready, chosen.language == "da-DK" else { throw LabVoiceFailure.unavailable }
        case .supertonic: try LabSuper.validate(id:chosen.choice.id)
        case .system:
            let id = chosen.choice.id
            guard (id.isEmpty ? AVSpeechSynthesisVoice(language:chosen.language) : AVSpeechSynthesisVoice(identifier:id)) != nil else {
                throw LabVoiceFailure.unavailable
            }
        }
    }

    private func apply() {
        speech.stop()
        let chosen = draft
        do { try validate(chosen) }
        catch { speech.error = error.localizedDescription; return }
        if chat.navigate({ directory in try directory.editBot(owner) { $0.setSpeech(chosen) } }) {
            dismiss()
        } else {
            speech.error = chat.notice.isEmpty ? "Afslut den aktive opgave først." : chat.notice
        }
    }
}
#endif
