#if canImport(UIKit)
import AVFAudio
import SwiftUI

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
        _choices = State(initialValue:[first,LabVoiceSettings(language:first.language)])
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
                }.pickerStyle(.segmented)
            } footer: {
                Text("Prøv to stemmer med samme tekst. Kun den valgte stemme gemmes, når du trykker på Brug til bot.")
            }
            audition(bot)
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
                    .frame(maxWidth:.infinity).background(.ultraThinMaterial)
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
            ForEach([0,1],id:\.self) { slot in
                if let take = takes[slot] {
                    HStack {
                        Button {
                            speech.replay(take.audio,id:take.id,owner:owner,rate:choices[slot].rate)
                        } label: {
                            VStack(alignment:.leading) {
                                Label((slot == 0 ? "A · " : "B · ")+take.name,systemImage:"play.fill").lineLimit(1)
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
        if original.choice != draft.choice || original.language != draft.language || original.pitch != draft.pitch {
            auditionIDs.removeValue(forKey:index)
            takes.removeValue(forKey:index)
        }
    }

    private func setting<T>(_ key: WritableKeyPath<LabVoiceSettings,T>) -> Binding<T> {
        Binding(get:{ draft[keyPath:key] },set:{ value in modify { $0[keyPath:key] = value } })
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
                        if v.choice.kind == .system { v.select(.standard) }
                    }
                    if phrase == Self.da || phrase == Self.en {
                        phrase = value == "en-US" ? Self.en : Self.da
                        auditionIDs.removeAll()
                        takes.removeAll()
                    }
                })) {
                    Text("Dansk").tag("da-DK")
                    Text("Engelsk (USA)").tag("en-US")
                }
                if draft.choice.kind != .system {
                    Text("Den lokale models udtale afhænger af stemmen. Vælg en amerikansk Apple-stemme for en fast amerikansk accent.")
                        .font(.footnote).foregroundStyle(.secondary)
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
        case .clone: LabCloneView(owner:owner,imported:sample,choose:select)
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
            guard LabCloneModels.shared.available, let id = UUID(uuidString:chosen.choice.id) else {
                throw LabVoiceFailure.unavailable
            }
            _ = try LabCloneStore.Store(owner:owner).playback(id)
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
