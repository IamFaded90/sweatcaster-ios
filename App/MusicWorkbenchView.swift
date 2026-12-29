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
    @State private var showLink = false
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calmMotion = false
    @State private var tracksToDelete: [String: URL]?
    @State private var previewID: UUID?
    @State private var savedMixResult: URL?
    @State private var confirmCloseMix = false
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
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
                        MusicPictureButton(title: "Fra Filer", art: .vinyl, symbol: "folder", height: 138) {
                            linkFocused = false; importAudio = true
                        }
                        MusicPictureButton(title: showLink ? "Luk link" : "YouTube-link", art: .headphones,
                                           symbol: "link", height: 138) {
                            showLink.toggle()
                            if !showLink { linkFocused = false }
                        }
                    }.disabled(bench.busy)
                    if showLink {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 12) {
                                TextField("https://youtu.be/…", text: $bench.link)
                                    .focused($linkFocused)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                                    .textFieldStyle(.plain).padding(14).fadedInputSurface(focused: linkFocused)
                                Button("Hent lyden", systemImage: "arrow.down.circle") { linkFocused = false; bench.downloadLink() }
                                    .buttonStyle(MuseStudioButtonStyle())
                                    .disabled((try? YouTubeSongLink(bench.link)) == nil)
                                Text("Egen video · højst 15 min. Mix op til tre minutter ad gangen.")
                                    .font(.caption).foregroundStyle(palette.secondary)
                            }.disabled(bench.busy)
                        }
                    }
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
                        DisclosureGroup(bench.stemsMatch ? "Vokal og instrumenter · 4 spor" : "Del i lydspor") {
                            separationCard.disabled(bench.busy)
                        }
                        effectsCard.disabled(bench.busy)
                    }
                    if let result = bench.result {
                        FadedCard {
                            VStack(alignment: .leading, spacing: 14) {
                                Label("Dit nye mix", systemImage: "waveform").font(.headline)
                                MuseStudioWave(url: result).id(result)
                                if let original = bench.sourceURL {
                                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 10)], spacing: 10) {
                                        MusicPictureButton(title: bench.playing == original ? "Stop A" : "A · Original",
                                                           art: .vinyl, symbol: "play.fill", height: 96) {
                                            compare(original: original, mix: result, playOriginal: true)
                                        }
                                        MusicPictureButton(title: bench.playing == result ? "Stop B" : "B · Mit mix",
                                                           art: .turntable, symbol: "play.fill", height: 96) {
                                            compare(original: original, mix: result, playOriginal: false)
                                        }
                                    }
                                    Text("Skift mellem A og B samme sted i musikken.")
                                        .font(.caption).foregroundStyle(palette.secondary)
                                } else {
                                    Button(bench.playing == result ? "Stop mix" : "Hør mix", systemImage: bench.playing == result ? "stop.fill" : "play.fill") { preview(result) }
                                }
                                Button("Gem i Mit bibliotek", systemImage: "music.note.list") { saveMixFromView() }
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 124), spacing: 10)], spacing: 10) {
                                    MusicPictureButton(title: "Inspiration", art: .feather, symbol: "lightbulb", height: 96) {
                                        bench.reference(.inspiration, onPhone: onPhone, useMix: true) { dismiss() }
                                    }
                                    MusicPictureButton(title: "Remix", art: .headphones, symbol: "waveform", height: 96) {
                                        bench.reference(.remix, onPhone: onPhone, useMix: true) { dismiss() }
                                    }
                                }.disabled(bench.clipSeconds < 10)
                                if bench.clipSeconds < 10 {
                                    Text("Vælg mindst 10 sekunders lyd til inspiration eller remix.")
                                        .font(.caption).foregroundStyle(palette.secondary)
                                }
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
                .animation(reducedMotion || calmMotion ? nil : .easeInOut(duration: 0.18), value: showLink)
            }.foregroundStyle(palette.text).tint(MusicEdition.accent(palette))
                .background { MusicBackdrop() }.navigationTitle("Lydværksted").navigationBarTitleDisplayMode(.inline)
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Luk") { if unsavedMix { confirmCloseMix = true } else { dismiss() } }
                    }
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
        .interactiveDismissDisabled(unsavedMix)
        .confirmationDialog("Gem mixet først?", isPresented: $confirmCloseMix, titleVisibility: .visible) {
            Button("Gem i Mit bibliotek") { saveMixFromView(); if !unsavedMix { dismiss() } }
            Button("Luk alligevel", role: .destructive) { dismiss() }
            Button("Bliv", role: .cancel) { }
        } message: {
            Text("Dit færdige mix er ikke gemt i Mit bibliotek. Det ligger kun som arbejdsfil i lydværkstedet og forsvinder, hvis du rydder værktøjet eller laver et nyt mix.")
        }
    }

    /// Et færdigt mix, der endnu ikke er gemt i Mit bibliotek: resultatet
    /// findes, og hverken modellens gem-besked eller denne visnings eget
    /// gem-stempel siger, at netop dette resultat er gemt.
    private var unsavedMix: Bool {
        guard let result = bench.result else { return false }
        return result != savedMixResult && bench.notice != "Gemt i Mit bibliotek."
    }

    /// Gemmer det færdige mix fra visningen. Succes-haptikken gives kun,
    /// når modellen bagefter melder mixet gemt.
    private func saveMixFromView() {
        bench.saveMix()
        if bench.notice == "Gemt i Mit bibliotek." {
            savedMixResult = bench.result
            FadedHaptics.success()
        }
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 8)], spacing: 8) {
                    MusicPictureButton(title: "Inspiration", art: .feather, symbol: "lightbulb", height: 90) {
                        bench.reference(.inspiration, onPhone: onPhone) { dismiss() }
                    }
                    MusicPictureButton(title: "Remix", art: .turntable, symbol: "waveform", height: 90) {
                        bench.reference(.remix, onPhone: onPhone) { dismiss() }
                    }
                }.disabled(bench.clipSeconds < 10)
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
                    MusicPictureButton(title: "Del i fire spor", art: .turntable, symbol: "waveform.path", height: 104) {
                        bench.separate()
                    }
                    Text("Vokal, trommer, bas og øvrige instrumenter. Start gerne med 30 sekunder.").font(.caption).foregroundStyle(palette.secondary)
                } else {
                    Button("Slet de fire spor", systemImage: "trash", role: .destructive) {
                        tracksToDelete = bench.stems
                    }.disabled(bench.busy)
                    .confirmationDialog("Slet sporene og behold originalen?", isPresented: Binding(
                        get: { tracksToDelete != nil }, set: { if !$0 { tracksToDelete = nil } }
                    ), presenting: tracksToDelete) { files in
                        Button("Slet spor", role: .destructive) { bench.deleteSeparatedTracks(files) }
                    }
                    stem("Vokal", key: "vocals", value: $bench.mix.vocals)
                    stem("Trommer", key: "drums", value: $bench.mix.drums)
                    stem("Bas", key: "bass", value: $bench.mix.bass)
                    stem("Øvrige instrumenter", key: "other", value: $bench.mix.other)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                        MusicPictureButton(title: "Kun vokal", art: .mic, symbol: "mic", height: 92) {
                            selectTracks(vocals: 1, instruments: 0)
                        }
                        MusicPictureButton(title: "Uden vokal", art: .headphones, symbol: "mic.slash", height: 92) {
                            selectTracks(vocals: 0, instruments: 1)
                        }
                        MusicPictureButton(title: "Alle 100 %", art: .rock, symbol: "slider.horizontal.3", height: 92) {
                            selectTracks(vocals: 1, instruments: 1)
                        }
                    }
                    Text("Lyt til ét spor ad gangen. Mixet bruger de valgte lydstyrker.")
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
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), spacing: 8)], spacing: 8) {
                    toneButtons
                }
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
        tone("Naturlig", .garden, 0, 0)
        tone("Klarere", .dawn, 0, -2)
        tone("Fyldigere", .rock, 2, 1)
    }

    private func tone(_ title: String, _ art: MuseTool, _ bass: Double, _ warmth: Double) -> some View {
        let active = bench.mix.bassDB == bass && bench.mix.warmthDB == warmth && !bench.mix.compression && bench.mix.reverb == 0
        return MusicPictureButton(title: title, art: art, symbol: "waveform", height: 102) {
            bench.mix.bassDB = bass; bench.mix.warmthDB = warmth
            bench.mix.compression = false; bench.mix.reverb = 0
        }
        .overlay(alignment: .topTrailing) {
            if active {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .black)
                    .padding(8).accessibilityHidden(true).allowsHitTesting(false)
            }
        }
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}
