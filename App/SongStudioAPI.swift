import Foundation
import SwiftUI
import AVKit
import AVFoundation
import UIKit

struct MuseStudioBackground: View {
    var body: some View { FadedBackground(variant: .studio) }
}

struct MuseStudioDevice: View {
    @Binding var onPC: Bool
    @Environment(\.fadedPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduced
    @AppStorage(AppStorageKeys.qolReduceMotion) private var calm = false
    @Namespace private var selection
    var body: some View {
        HStack(spacing: 5) {
            option(false, "iPhone", "iphone")
            option(true, "PC", "desktopcomputer")
        }
        .padding(4).background(palette.raised, in: Capsule())
        .animation(reduced || calm ? nil : .easeInOut(duration: 0.2), value: onPC)
    }
    private func option(_ pc: Bool, _ title: String, _ symbol: String) -> some View {
        Button { onPC = pc } label: {
            Label(title, systemImage: symbol).font(.subheadline.bold())
                .frame(maxWidth: .infinity, minHeight: 44)
                .foregroundStyle(onPC == pc ? palette.onIris : palette.text)
                .background {
                    if onPC == pc {
                        Capsule().fill(palette.iris).matchedGeometryEffect(id: "device", in: selection)
                    }
                }
        }.buttonStyle(.plain)
            .accessibilityAddTraits(onPC == pc ? .isSelected : [])
    }
}

struct MuseStudioButtonStyle: ButtonStyle {
    @Environment(\.fadedPalette) private var palette
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration: Configuration) -> some View {
        let start = palette.isDark ? palette.cyan : palette.isNormal ? palette.sunset : palette.notebookAction
        let end = palette.theme == .faded ? Color(red: 0.63, green: 0.68, blue: 1) : start
        return configuration.label.font(.headline).multilineTextAlignment(.center)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(palette.theme == .day ? Color.white : FadedBrand.actionText)
            .background(LinearGradient(colors: [start, end], startPoint: .leading, endPoint: .trailing),
                        in: RoundedRectangle(cornerRadius: 15))
            .opacity(enabled ? (configuration.isPressed ? 0.72 : 1) : 0.45)
    }
}

struct MuseStudioWave: View {
    @Environment(\.fadedPalette) private var palette
    let url: URL
    @State private var values: [Float] = []
    var body: some View {
        HStack(spacing: 2) {
            ForEach(values.indices, id: \.self) { i in
                Capsule().fill(palette.cyan).frame(height: max(2, CGFloat(values[i]) * 48))
            }
        }
        .accessibilityHidden(true)
        .task(id: url) {
            values = []
            let read = await LocalAudioPeaks.peaks(file: url)
            if !Task.isCancelled { values = read }
        }
    }
}

@MainActor struct PCMediaProfiles: View {
    enum Kind: String {
        case image = "Billeder", video = "Video", song = "Sang"
        var choices: [(String, String)] {
            switch self {
            case .image: [("flux2_klein_4b", "FLUX.2 Klein 4B"), ("flux3_klein", "FLUX.3 Klein · PC"),
                          ("qwen_image_21_turbo_7B", "Qwen Image 2.1 Turbo 7B")]
            case .video: [("t2v_1.3B", "Wan 2.1 · 1.3B fra tekst"),
                          ("ti2v_2_2_fastwan", "FastWan 2.2 · 5B"),
                          ("ti2v_2_2", "Wan 2.2 · 5B · forsøg")]
            case .song: [("ace_step_v1_5_turbo_lm_1_7b", "ACE-Step 1.5 Turbo 2B · 1.7B LM"),
                         ("ace_music_v1_flash", "ACE Music V1 Flash")]
            }
        }
    }
    let kind: Kind
    let api: LiveAPI
    let scope: PCBotToolScope?
    let initialPrompt: String
    var initialLyrics = ""
    var songOptions: SongDraft? = nil
    @State private var show = false
    var body: some View {
        Button("Flere modeller på PC", systemImage: "desktopcomputer") { show = true }
            .buttonStyle(MuseStudioButtonStyle())
            .sheet(isPresented: $show) {
                PCProfileEditor(source: self, prompt: initialPrompt, lyrics: initialLyrics)
            }
    }
}

@MainActor private struct PCProfileEditor: View {
    struct Inventory: Decodable { let models: [String]; let songOptions: Bool?; let videoJobs: Bool? }
    struct Cancellation: Decodable { let cancelled: Bool }
    @State private var videoJobs = false
    @State private var jobID: String?
    @State private var stopping = false
    @State private var stoppedID: String?
    @State private var optionsReady = false
    @State private var length = 30
    @State private var language = "da"
    @State private var instrumental = false
    struct Output: Decodable { let ext: String; let data: Data }
    let source: PCMediaProfiles
    @State var prompt: String
    @State var lyrics: String
    @State private var available = [String]()
    @State private var selected = ""
    @State private var status = "Tjekker den parrede PC…"
    @State private var busy = false
    @State private var result: URL?
    @State private var player: AVPlayer?
    @Environment(\.dismiss) private var dismiss
    private func authorize() throws {
        if source.kind == .video {
            try source.scope?.require("studio_video_models", on: source.api.queueTargetID)
            try source.scope?.require("create_video", on: source.api.queueTargetID)
            try source.scope?.require("studio_video_status", on: source.api.queueTargetID)
        } else if source.kind == .image {
            try source.scope?.require("generate_image", on: source.api.queueTargetID)
        }
    }
    @State private var frames = "33"
    @State private var genre = ""
    @Environment(\.fadedPalette) private var palette
    private var descriptionText: String {
        genre.isEmpty || prompt.isEmpty ? genre + prompt : genre + ", " + prompt
    }
    private var details: String {
        switch selected {
        case "flux2_klein_4b": return "512 × 512 · 4 trin"
        case "flux3_klein": return "512 × 512 · 16 trin"
        case "qwen_image_21_turbo_7B": return "512 × 512 · 8 trin"
        case "ti2v_2_2": return "512 × 320 · 8 trin · Forsøg"
        case "ti2v_2_2_fastwan": return "768 × 448 · 3 trin"
        case "t2v_1.3B": return "768 × 448 · 24 trin"
        case "ace_music_v1_flash": return "Q4 · Fast længde på 30 sek. · Sprog og musikvalg bruges som tekstønsker."
        case "ace_step_v1_5_turbo_lm_1_7b": return "8 trin · 1,7B sprogmodel · Fast længde på 30 sek."
        default: return ""
        }
    }
    private var modelCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Model på PC", systemImage: "desktopcomputer").font(.caption.bold())
            if !available.isEmpty && !selected.isEmpty {
                Picker("Model", selection: $selected) {
                    ForEach(source.kind.choices, id: \.0) { choice in
                        Text(choice.1).tag(choice.0).disabled(!available.contains(choice.0))
                    }
                }.pickerStyle(.menu).labelsHidden().disabled(busy || result != nil)
                Text(details).font(.subheadline).foregroundStyle(palette.secondary)
                if source.kind == .video {
                    Picker("Længde", selection: $frames) {
                        Text("17 billeder").tag("17")
                        Text("33 billeder").tag("33")
                    }.pickerStyle(.segmented).disabled(busy || result != nil)
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding().fadedGlassSurface(radius: 18, tint: palette.raised)
    }
    private var inputs: some View {
        VStack(alignment: .leading, spacing: 14) {
            if source.kind == .song {
                Stepper("\(length) sek.", value: $length, in: 10...180, step: 5)
                Toggle("Instrumental", isOn: $instrumental)
                if !instrumental {
                    Picker("Sprog", selection: $language) {
                        Text("Dansk").tag("da")
                        Text("Engelsk").tag("en")
                    }.pickerStyle(.segmented)
                }
                if let song = source.songOptions {
                    let settings = [song.bpm.map { "\($0) BPM" }, song.musicalKey, song.timeSignature, song.vocalStylePrompt]
                        .compactMap { $0 }.joined(separator: " · ")
                    if !settings.isEmpty { Text(settings).font(.caption) }
                }
                Picker("Genre", selection: $genre) {
                    Text("Egen stil").tag("")
                    ForEach(["Pop", "Indie", "Lo-fi", "Elektronisk", "Rock"], id: \.self) { Text($0).tag($0) }
                }
            }
            Text(source.kind == .song ? "Musikstil" : "Beskrivelse").font(.headline)
            TextField("Beskriv det, du ønsker", text: $prompt, axis: .vertical)
                .lineLimit(2...6).padding().background(palette.inputFill, in: RoundedRectangle(cornerRadius: 14))
            if source.kind == .video { VideoPromptTranslator(text: $prompt) }
            if source.kind == .song && !instrumental {
                Text("Sangtekst").font(.headline)
                TextField("Din egen sangtekst", text: $lyrics, axis: .vertical)
                    .lineLimit(3...8).padding().background(palette.inputFill, in: RoundedRectangle(cornerRadius: 14))
            }
            Button("Start på PC", systemImage: "play.fill") {
                guard !busy else { return }
                busy = true
                Task { await run() }
            }.buttonStyle(MuseStudioButtonStyle())
                .disabled(selected.isEmpty || !valid(descriptionText, 1500) || (source.kind == .song && (!optionsReady || (!instrumental && !valid(lyrics, 6000)))))
        }.disabled(busy)
    }
    @ViewBuilder private func preview(_ url: URL) -> some View {
        if source.kind == .image, let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).resizable().scaledToFit().clipShape(.rect(cornerRadius: 16))
        } else {
            if source.kind == .song { MuseStudioWave(url: url) }
            VideoPlayer(player: player).frame(height: source.kind == .song ? 130 : 215)
                .clipShape(.rect(cornerRadius: 16))
        }
        ShareLink(item: url) { Label("Gem eller del", systemImage: "square.and.arrow.up") }
            .buttonStyle(MuseStudioButtonStyle())
        Button("Slet midlertidig fil", role: .destructive) { clear() }
        Text("Gem en kopi inden du lukker. Den midlertidige fil slettes, når du går tilbage.").font(.caption)
    }
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    modelCard
                    if busy { ProgressView("PC’en arbejder") }
                    if videoJobs && !busy {
                        Text("Videoer gemmes på din PC og kan hentes i Videostudiet.").font(.caption)
                    }
                    if busy, source.kind == .song, let id = jobID {
                        Button(stopping ? "Stopper…" : "Stop sang", role: .destructive) {
                            stopping = true
                            Task { await stopSong(id) }
                        }.disabled(stopping)
                    }
                    if let result { preview(result) } else { inputs }
                    Text(status).font(.subheadline).foregroundStyle(palette.secondary)
                }.padding().frame(maxWidth: 560)
            }
            .scrollDismissesKeyboard(.interactively)
            .background { FadedBackground(variant: .studio) }
            .foregroundStyle(palette.text).tint(palette.cyan)
            .navigationTitle(source.kind == .image ? "Billedstudie" : source.kind == .video ? "Videostudie" : "Sangstudie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Luk") { dismiss() }.disabled(busy) }
            .interactiveDismissDisabled(busy)
            .onDisappear { clear() }
            .task {
                do {
                    try authorize()
                    let reply: Inventory = try await source.api.moduleJSON("song-studio/pc-models", timeout: 10)
                    if source.kind == .song {
                        if let draft = source.songOptions {
                            length = draft.seconds.isFinite ? Int(min(180, max(10, draft.seconds))) : 30
                            language = draft.language
                            instrumental = draft.instrumental
                        }
                        optionsReady = reply.songOptions == true
                        guard optionsReady else {
                            status = "Opdatér PC-broen for at bruge længde og sprog. Ingen sang er startet."
                            return
                        }
                    }
                    videoJobs = source.kind == .video && source.scope?.owner != VillageBot.lumiID && reply.videoJobs == true
                    available = reply.models
                    selected = source.kind.choices.first { available.contains($0.0) }?.0 ?? ""
                    status = selected.isEmpty ? "Ingen af disse modeller er sat op på PC’en." : "Kun teksten sendes til din PC. Hold siden åben i op til fem minutter."
                } catch { status = "Tjek forbindelsen, tilladelserne og versionen af PC-broen." }
            }
        }
    }
    private func valid(_ text: String, _ limit: Int) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.unicodeScalars.count <= limit
    }
    private func clear() {
        player?.pause()
        player = nil
        if let result {
            do { try FileManager.default.removeItem(at: result) }
            catch { status = "Kunne ikke slette den midlertidige fil."; return }
            self.result = nil
            status = "Filen er slettet her. Gemte kopier er bevaret."
        }
    }
    private func stopSong(_ id: String) async {
        defer { if jobID == id { stopping = false } }
        do {
            let response: Cancellation = try await source.api.moduleJSON("song-studio/pc-models/" + id + "/cancel",
                upload: Data("{}".utf8), timeout: 15)
            guard jobID == id else { return }
            if response.cancelled { stoppedID = id; status = "PC’en stoppede sangen." }
            else { status = "Stop er ikke bekræftet." }
        } catch { if jobID == id { status = "Stop er ikke bekræftet. Tjek PC’en." } }
    }
    private func run() async {
        defer { busy = false; jobID = nil; stopping = false }
        status = "PC’en arbejder…"
        do {
            try authorize()
            let id = UUID().uuidString
            jobID = id
            var fields = ["model": selected, "prompt": descriptionText, "frames": source.kind == .video ? frames : "",
                          "lyrics": source.kind == .song && !instrumental ? lyrics : ""]
            if source.kind == .song {
                guard optionsReady else { throw APIError.input }
                fields["seconds"] = String(length)
                fields["language"] = language
                fields["instrumental"] = String(instrumental)
                fields["bpm"] = source.songOptions?.bpm.map { String($0) }
                fields["musicalKey"] = source.songOptions?.musicalKey
                fields["timeSignature"] = source.songOptions?.timeSignature
                if !instrumental { fields["vocalStylePrompt"] = source.songOptions?.vocalStylePrompt }
            }
            let body = try JSONEncoder().encode(fields)
            if videoJobs {
                let key = id.lowercased()
                let queued: PCStudioVideoJob = try await source.api.moduleJSON("studio-video/wan/" + key,
                    upload: body, timeout: 25, maximumBytes: 8_000)
                guard queued.id == key, queued.mode == selected else { throw APIError.malformed }
                status = queued.state == .failed ? (queued.message ?? "Videoen blev afbrudt.") :
                    "Videoen ligger i PC-køen. Følg den under Kø, og hent den i biblioteket."
                return
            }
            let reply: Output = try await source.api.moduleJSON("song-studio/pc-models/" + id, upload: body, timeout: 320,
                maximumBytes: source.kind == .song ? 94_000_000 : 44_000_000)
            guard stoppedID != id else { return }
            try authorize()
            guard !reply.data.isEmpty else { throw APIError.malformed }
            switch source.kind {
            case .image:
                guard ["png","jpg","jpeg","webp"].contains(reply.ext), UIImage(data: reply.data) != nil else { throw APIError.malformed }
            case .video, .song:
                guard reply.ext == (source.kind == .video ? "mp4" : "wav") else { throw APIError.malformed }
            }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(id + "." + reply.ext)
            try reply.data.write(to: url, options: [.atomic, .completeFileProtection])
            if source.kind != .image {
                do { try await AssistantMediaCheck.media(at: url, video: source.kind == .video) }
                catch { try? FileManager.default.removeItem(at: url); throw error }
                player = AVPlayer(url: url)
            }
            result = url
            status = "Klar til at gemme."
            if source.kind == .song {
                await JobNotifications.shared.completed(kind: "song", server: source.api.queueTargetID, id: id, title: "Din sang er klar på PC’en")
            }
        } catch where stoppedID != nil && stoppedID == jobID {
            status = "PC’en stoppede sangen."
        } catch APIError.http(422, let problem) {
            status = problem?.message ?? "Tjek længde og motorindstillinger."
        } catch APIError.http(504, _) {
            status = "PC’en nåede tidsgrænsen. Prøv en kortere længde eller en anden model."
        } catch APIError.http(409, _) {
            status = "PC’en har allerede en opgave. Vent til den er færdig."
        } catch APIError.http(502, let problem) {
            status = problem?.message ?? "PC’en kunne ikke levere en brugbar fil."
        } catch { status = "Ingen fil modtaget. Kontrollér PC’en før du prøver igen." }
    }
}

struct SongRemoval: Decodable {
    let removed: Bool
    let engineMayContinue: Bool?
    let cleanupPending: Bool?
}

enum SongReceiptLookupError: Error { case unsupported }

extension LiveAPI {
    func songStudio() async throws -> SongStudioCatalog { try await moduleJSON("song-studio", timeout: 8) }
    func createSong(_ draft: SongDraft) async throws -> SongJob {
        guard draft.problem == nil else { throw APIError.input }
        var outgoing = draft
        outgoing.preserveRecordedVocal = draft.keepsRecordedVocal
        outgoing.isolatedVocal = draft.usesIsolatedVocal ? true : nil
        if outgoing.mode == .remix {
            outgoing.coverStrength = draft.effectiveCoverStrength
            outgoing.lyricsChoice = draft.instrumental ? .original : (draft.lyricsChoice ?? .original)
        } else {
            outgoing.lyricsChoice = nil
        }
        // The advanced fields (bpm, toneart, taktart, vokalstil) reach the PC
        // engine through the prompt itself: the backend only reads its known
        // keys and ignores the raw fields, so promptWithMetadata() is what
        // gives them real effect on this route. The metadata is folded in
        // before expansion so it is part of the request the expansion sees;
        // the backend's 1.500-character prompt limit is then re-checked,
        // because a metadata line can push an already long prompt over it
        // (expansion only caps its own output when it appends text).
        let enriched = draft.promptWithMetadata()
        outgoing.prompt = draft.enhancePrompt ? SongPrompt.expanded(enriched, instrumental: draft.instrumental) : enriched
        if outgoing.prompt.count > 1_500 { outgoing.prompt = String(outgoing.prompt.prefix(1_500)) }
        var job: SongJob = try await moduleJSON("song-studio/jobs/" + draft.id.uuidString.lowercased(),
            upload: JSONEncoder().encode(outgoing), timeout: 45)
        // Every job returned here was just created through the paired PC's
        // ACE-Step route, whatever caller asked. Stamp that fact once, here
        // at the boundary; fetches (songStudio/songJob/findSongReceipt) are
        // deliberately not stamped, so older PC jobs keep engineLabel nil
        // and honestly show as "Ukendt motor".
        if job.engineLabel == nil { job.engineLabel = SongEngineLabel.pc }
        return job
    }
    func songJob(_ id: UUID) async throws -> SongJob {
        try await moduleJSON("song-studio/jobs/" + id.uuidString.lowercased())
    }
    func findSongReceipt(_ id: UUID) async throws -> SongJob? {
        do {
            let job: SongJob = try await moduleJSON("song-studio/jobs/" + id.uuidString.lowercased(), timeout: 8)
            guard job.id == id else { throw APIError.malformed }
            return job
        } catch APIError.http(404, let problem) where problem?.code == "SONG_JOB_MISSING" {
            return nil
        } catch APIError.http(422, let problem) where problem?.message == "Sangjobbet findes ikke." {
            return nil
        } catch APIError.http(404, _) {
            throw SongReceiptLookupError.unsupported
        }
    }
    func songAudio(_ id: UUID) async throws -> Data {
        struct Audio: Decodable { let audio: Data }
        let value: Audio = try await moduleJSON("song-studio/jobs/" + id.uuidString.lowercased() + "/audio", timeout: 100, maximumBytes: 94_000_000)
        return value.audio
    }
    func removeSong(_ id: UUID) async throws -> SongRemoval {
        let result: SongRemoval = try await moduleJSON("song-studio/jobs/" + id.uuidString.lowercased() + "/remove", upload: Data("{}".utf8))
        guard result.removed else { throw APIError.input }
        return result
    }
}
