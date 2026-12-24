import MusicWorkbenchRuntime
import SwiftUI
import UniformTypeIdentifiers

@MainActor struct MusicWorkbenchView: View {
    let onPhone: Bool
    @ObservedObject private var bench = MusicWorkbench.shared
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fadedPalette) private var palette
    @FocusState private var linkFocused: Bool
    @State private var importAudio = false
    @State private var previewID: UUID?
    private enum Removal {
        case mix(URL), model(String), workspace
        var button: String {
            switch self {
            case .mix: "Slet dette mix"
            case .model(let name): "Slet " + name
            case .workspace: "Ryd alle arbejdsfiler"
            }
        }
        var detail: String {
            switch self {
            case .mix: "Sletter dette mix fra lydværkstedet. Originalen og kopier i Musik bevares."
            case .model: "Fjerner den valgte model. Hent modellen igen for at adskille nye spor. Dine eksisterende spor og mix bevares."
            case .workspace: "Sletter hentet og importeret lyd, adskilte spor og mix fra lydværkstedet. Modeller, originaler i Filer og kopier i Musik bevares."
            }
        }
    }
    @State private var deletion: Removal?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Fra YouTube til dit eget mix").font(.title2.bold())
                    Text("Hent lyden fra YouTube, eller vælg en lydfil fra Filer. Lydmix og Demucs kører på iPhone.")
                        .font(.subheadline).foregroundStyle(palette.secondary)
                    FadedCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Label("YouTube-link", systemImage: "link").font(.headline)
                            TextField("https://youtu.be/…", text: $bench.link)
                                .focused($linkFocused)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                                .textFieldStyle(.plain).padding(14).fadedInputSurface(focused: linkFocused)
                            Button("Hent lyden", systemImage: "arrow.down.circle") { linkFocused = false; bench.downloadLink() }
                                .buttonStyle(.borderedProminent).frame(minHeight: 44)
                                .disabled((try? YouTubeSongLink(bench.link)) == nil)
                            Text("Én video · højst 15 minutter. Du arbejder med op til tre minutter ad gangen.")
                                .font(.caption).foregroundStyle(palette.secondary)
                        }.disabled(bench.busy)
                    }
                    Button("Vælg lydfil fra Filer", systemImage: "folder") {
                        linkFocused = false; importAudio = true
                    }.frame(minHeight: 44).disabled(bench.busy)
                    if bench.busy {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 12) {
                                if let value = bench.fraction { ProgressView(value: value) }
                                else { ProgressView() }
                                Text(bench.status).font(.subheadline)
                                if bench.mixContinues {
                                    Label("Ekstra baggrundstid er aktiv. iOS kan afbryde den.", systemImage: "lock.iphone")
                                        .font(.caption).foregroundStyle(palette.secondary)
                                } else {
                                    Text("Du kan skifte side i FadedAI. Hold appen åben, mens lyden behandles.").font(.caption).foregroundStyle(palette.secondary)
                                }
                                Button("Stop", systemImage: "stop.circle") { bench.cancel() }.frame(minHeight: 44)
                            }
                        }
                    }
                    if let notice = bench.notice { Text(notice).font(.subheadline).accessibilityIdentifier("musicWorkbenchNotice") }
                    if let source = bench.source, let file = bench.sourceURL {
                        sourceCard(source, file: file).disabled(bench.busy)
                        separationCard.disabled(bench.busy)
                        effectsCard.disabled(bench.busy)
                    }
                    if let result = bench.result {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 14) {
                                Label("Dit nye mix", systemImage: "waveform").font(.headline)
                                if let original = bench.sourceURL {
                                    HStack {
                                        Button(bench.playing == original ? "Stop A" : "A · Original") {
                                            compare(original: original, mix: result, playOriginal: true)
                                        }
                                        Button(bench.playing == result ? "Stop B" : "B · Mit mix") {
                                            compare(original: original, mix: result, playOriginal: false)
                                        }
                                    }.buttonStyle(.bordered).controlSize(.large)
                                    Text("Skift mellem A og B samme sted i uddraget. Positionen tilpasses mixets tempo.")
                                        .font(.caption).foregroundStyle(palette.secondary)
                                } else {
                                    Button(bench.playing == result ? "Stop mix" : "Hør mix", systemImage: bench.playing == result ? "stop.fill" : "play.fill") { preview(result) }
                                }
                                Button("Gem i Mit bibliotek", systemImage: "music.note.list") { bench.saveMix() }
                                Button("Brug mixet som inspiration", systemImage: "lightbulb") {
                                    bench.reference(.inspiration, onPhone: onPhone, useMix: true) { dismiss() }
                                }.disabled(bench.clipSeconds < 10)
                                Button("Brug mixet til remix", systemImage: "waveform") {
                                    bench.reference(.remix, onPhone: onPhone, useMix: true) { dismiss() }
                                }.disabled(bench.clipSeconds < 10)
                                ShareLink(item: result) { Label("Del lydfil", systemImage: "square.and.arrow.up") }
                                Button("Slet dette mix", systemImage: "trash", role: .destructive) { deletion = .mix(result) }
                            }.buttonStyle(.bordered).disabled(bench.busy)
                        }
                    }
                    Text("Lydmotor: AudioKit · spor: Demucs. Kvaliteten af de adskilte spor afhænger af indspilningen.")
                        .font(.caption).foregroundStyle(palette.secondary)
                    if bench.modelReady {
                        Button("Slet modellen · " + bench.quality.title, systemImage: "trash", role: .destructive) { deletion = .model(bench.quality.modelName) }.disabled(bench.busy)
                    }
                    Button("Ryd hentet lyd, spor og mix", systemImage: "trash", role: .destructive) { deletion = .workspace }
                        .frame(minHeight: 44).disabled(bench.busy)
                    Text("Rydder også ældre arbejdsfiler. Modeller og kopier gemt i Mit bibliotek bevares.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }.padding()
            }.foregroundStyle(palette.text).tint(MusicEdition.accent(palette))
                .background { MusicBackdrop() }.navigationTitle("Lydværksted").navigationBarTitleDisplayMode(.inline)
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Luk") { dismiss() } }
                }
                .onChange(of: bench.start) { bench.invalidateMix() }
                .onChange(of: bench.length) { bench.invalidateMix() }
                .onChange(of: bench.mix) { bench.invalidateMix() }
                .onDisappear { if let previewID { bench.stopPlayback(ifCurrent: previewID) } }
        }
        .fileImporter(isPresented: $importAudio, allowedContentTypes: [.audio]) { result in
            bench.importAudio(result)
        }
        .confirmationDialog("Slet fra lydværkstedet?", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }), titleVisibility: .visible,
            presenting: deletion) { target in
            Button(target.button, role: .destructive) {
                guard !bench.busy else { return }
                switch target {
                case .mix(let file): if file == bench.result { bench.deleteMix() }
                case .model(let name): if name == bench.quality.modelName { bench.removeModel() }
                case .workspace: bench.clearWorkFiles()
                }
            }
        } message: { target in Text(target.detail) }
    }

    private func preview(_ file: URL, excerpt: Bool = false) {
        if let id = bench.preview(file, excerpt: excerpt) { previewID = id }
        else if bench.playbackID == nil { previewID = nil }
    }

    private func compare(original: URL, mix: URL, playOriginal: Bool) {
        if bench.playing == (playOriginal ? original : mix) {
            bench.stopPlayback()
            previewID = nil
            return
        }
        if let id = bench.compare(original: original, version: mix, originalStart: bench.start,
                                  seconds: bench.clipSeconds, versionRate: bench.mix.effectiveTempo, playOriginal: playOriginal) {
            previewID = id
        }
    }
    private func sourceCard(_ source: MusicWorkbench.Source, file: URL) -> some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 14) {
                Text(source.title).font(.headline)
                if !bench.waveform.isEmpty {
                    // Runde D (04B): bølgeformen er bygget af den rigtige lyd
                    // (MusicWorkbench.waveform fra WorkbenchAudio.waveform).
                    // Tryk et sted på den for at flytte uddragets start dertil.
                    GeometryReader { proxy in
                        Path { path in
                            let width = proxy.size.width / CGFloat(bench.waveform.count)
                            for (index, peak) in bench.waveform.enumerated() {
                                let height = max(2, CGFloat(peak) * 48)
                                path.addRoundedRect(in: CGRect(x: CGFloat(index) * width, y: (52-height)/2, width: max(1, width-1), height: height), cornerSize: CGSize(width: 1, height: 1))
                            }
                        }.fill(MusicEdition.accent(palette))
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onEnded { drag in
                                guard proxy.size.width > 0, source.seconds > 11 else { return }
                                let fraction = min(1, max(0, drag.location.x / proxy.size.width))
                                bench.start = min(fraction * source.seconds, max(0, source.seconds - 10))
                            })
                    }.frame(height: 52)
                        .accessibilityLabel("Bølgeform for den hentede lyd. Tryk for at vælge start på uddraget.")
                        .accessibilityValue("Start ved \(Int(bench.start)) sekunder")
                    Text("Tryk på bølgeformen for at vælge, hvor uddraget starter.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
                Text("Uddrag · \(Int(bench.start))–\(Int(bench.start + bench.clipSeconds)) sek.").font(.subheadline.monospacedDigit())
                if source.seconds > 11 {
                    Slider(value: $bench.start, in: 0...max(1, source.seconds - 10), step: 1) { Text("Start på uddrag") }
                    Slider(value: $bench.length, in: 10...max(11, min(180, source.seconds)), step: 1) { Text("Uddragets længde") }
                }
                Button(bench.playing == file ? "Stop original" : "Hør valgt uddrag", systemImage: bench.playing == file ? "stop.fill" : "play.fill") { preview(file, excerpt: true) }
                    .frame(minHeight: 44)
                HStack {
                    Button("Brug som inspiration") { bench.reference(.inspiration, onPhone: onPhone) { dismiss() } }
                    Button("Brug til remix") { bench.reference(.remix, onPhone: onPhone) { dismiss() } }
                }.buttonStyle(.bordered).disabled(bench.clipSeconds < 10)
            }
        }
    }
    private var separationCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("Vokal og instrumenter", systemImage: "slider.horizontal.3").font(.headline)
                Picker("Kvalitet", selection: Binding(get: { bench.quality }, set: { bench.selectQuality($0) })) {
                    ForEach(StemQuality.allCases) { quality in Text(quality.title).tag(quality) }
                }.pickerStyle(.segmented)
                Text(bench.quality == .high
                    ? "Finjusteret adskillelse. Bruger mere tid på hvert spor og gemmer resultatet til næste gang."
                    : "Hurtigere adskillelse med den mindre model.")
                    .font(.caption).foregroundStyle(palette.secondary)
                if !StemSeparator.supported {
                    Text("Demucs kræver en rigtig iPhone eller en understøttet simulator.").font(.subheadline)
                } else if !bench.stemsMatch && !bench.modelReady {
                    Button("Hent \(bench.quality.title.lowercased()) · ca. \(bench.quality.downloadMB) MB", systemImage: "arrow.down.circle") { bench.downloadModel() }
                        .frame(minHeight: 44)
                } else if !bench.stemsMatch {
                    Button("Del uddraget i fire spor", systemImage: "waveform.path") { bench.separate() }
                        .frame(minHeight: 44)
                    Text("Vokal, trommer, bas og øvrige instrumenter. Start gerne med 30 sekunder.").font(.caption).foregroundStyle(palette.secondary)
                } else {
                    stem("Vokal", key: "vocals", value: $bench.mix.vocals)
                    stem("Trommer", key: "drums", value: $bench.mix.drums)
                    stem("Bas", key: "bass", value: $bench.mix.bass)
                    stem("Øvrige instrumenter", key: "other", value: $bench.mix.other)
                    Menu {
                        Button("Kun vokal", systemImage: "mic") { selectTracks(vocals: 1, instruments: 0) }
                        Button("Karaoke uden vokal", systemImage: "mic.slash") { selectTracks(vocals: 0, instruments: 1) }
                        Button("Alle spor på 100 %", systemImage: "slider.horizontal.3") { selectTracks(vocals: 1, instruments: 1) }
                    } label: {
                        Label("Vælg spor til mixet", systemImage: "music.note.list").frame(minHeight: 44)
                    }
                    Text("Afspil ét spor ad gangen med ▶. Lydstyrken og valget af spor bruges, når du laver mixet.")
                        .font(.caption).foregroundStyle(palette.secondary)
                }
            }
        }
    }
    private func selectTracks(vocals: Double, instruments: Double) {
        var settings = bench.mix
        settings.vocals = vocals
        settings.drums = instruments
        settings.bass = instruments
        settings.other = instruments
        bench.mix = settings
    }

    private func stem(_ name: String, key: String, value: Binding<Double>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading) {
                    Text(name)
                    Text(value.wrappedValue.formatted(.percent.precision(.fractionLength(0))))
                        .font(.caption.monospacedDigit()).foregroundStyle(palette.secondary)
                }
                Spacer()
                if let file = bench.stems[key] {
                    Button { preview(file) } label: { Image(systemName: bench.playing == file ? "stop.fill" : "play.fill").frame(width: 44, height: 44) }
                        .accessibilityLabel((bench.playing == file ? "Stop " : "Hør ") + name)
                    ShareLink(item: file) { Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44) }.accessibilityLabel("Del " + name)
                }
            }
            Slider(value: value, in: 0...1.5) { Text(name + " lydstyrke") }
        }
    }
    private var effectsCard: some View {
        FadedCard {
            VStack(alignment: .leading, spacing: 14) {
                Label("Finpuds lyden", systemImage: "waveform").font(.headline)
                Text("Bevar stemmens naturlige klang. Der tilføjes ingen rumklang.").font(.subheadline).foregroundStyle(palette.secondary)
                ViewThatFits(in: .horizontal) {
                    HStack { toneButtons }
                    VStack(alignment: .leading) { toneButtons }
                }.buttonStyle(.bordered)
                DisclosureGroup("Justér selv") {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Bas · \(Int(bench.mix.bassDB)) dB").font(.subheadline)
                        Slider(value: $bench.mix.bassDB, in: -6...6, step: 1) { Text("Bas") }
                        Text("Varme · \(Int(bench.mix.warmthDB)) dB").font(.subheadline)
                        Slider(value: $bench.mix.warmthDB, in: -4...4, step: 1) { Text("Varme") }
                        Toggle("Jævnere lydstyrke", isOn: $bench.mix.compression)
                        Text("Tempo · \(Int((bench.mix.effectiveTempo * 100).rounded())) %").font(.subheadline)
                        Slider(value: Binding(get: { bench.mix.effectiveTempo }, set: { bench.mix.tempoRate = $0 }), in: 0.8...1.4, step: 0.05) { Text("Tempo") }
                        Text("100 % bevarer timingen. Andre hastigheder ændrer hele mixet samlet med bevaret tonehøjde.").font(.caption).foregroundStyle(palette.secondary)
                        Button("Nulstil justeringer") { bench.mix = SongMixSettings() }.frame(minHeight: 44)
                    }.padding(.top, 12)
                }
                FadedPrimaryButton("Lav mit mix", icon: "waveform") { bench.render() }
                    .disabled(bench.stemsMatch && bench.mix.gains.values.allSatisfy { $0 == 0 })
                if bench.stemsMatch && bench.mix.gains.values.allSatisfy({ $0 == 0 }) {
                    Text("Alle spor er dæmpet. Skru op for mindst ét spor.").font(.footnote)
                }
                Text("Tryk Lav mit mix for at høre justeringerne. Din original ændres aldrig.").font(.caption).foregroundStyle(palette.secondary)
            }
        }
    }
    @ViewBuilder private var toneButtons: some View {
        Button("Naturlig") { bench.mix.bassDB = 0; bench.mix.warmthDB = 0; bench.mix.compression = false; bench.mix.reverb = 0 }
            .frame(minHeight: 44)
        Button("Klarere") { bench.mix.bassDB = 0; bench.mix.warmthDB = -2; bench.mix.compression = false; bench.mix.reverb = 0 }
            .frame(minHeight: 44)
        Button("Fyldigere") { bench.mix.bassDB = 2; bench.mix.warmthDB = 1; bench.mix.compression = false; bench.mix.reverb = 0 }
            .frame(minHeight: 44)
    }
}
