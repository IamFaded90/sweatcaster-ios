import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

@MainActor final class GamingSoundtrack: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var mix = GamingAudioMix()
    @Published private(set) var title = "Ingen musik valgt"
    @Published private(set) var voiceTitle = "Ingen ekstra speak"
    @Published private(set) var seconds = 0.0
    @Published private(set) var busy = false
    @Published private(set) var recording = false
    @Published var notice: String?
    private var scratch: [URL] = []
    private var musicID = UUID()

    var chatMusic: GamingClip.ChatMusic? {
        guard let file = mix.music else { return nil }
        return .init(id: musicID, ext: file.pathExtension.isEmpty ? "audio" : file.pathExtension,
                     title: String(title.prefix(240)), start: mix.musicStart, length: mix.musicLength,
                     volume: mix.musicVolume, fade: mix.fadeSeconds, duration: seconds)
    }

    func restoreMusic(_ clip: GamingClip) {
        guard mix.music == nil, !busy, let saved = clip.chatMusic else { return }
        guard saved.valid else { notice = "Vælg musikken igen."; return }
        let url = GamingClipStorage.shared.folder(clip).appendingPathComponent(saved.fileName)
        guard FileManager.default.fileExists(atPath: url.path) else {
            notice = "Lydfilen til den gemte plan mangler. Vælg musikken igen."
            return
        }
        musicID = saved.id
        title = saved.title
        seconds = saved.duration
        mix.music = url
        mix.musicStart = saved.start
        mix.musicLength = saved.length
        mix.musicVolume = saved.volume
        mix.fadeSeconds = saved.fade
        if let plan = clip.chatPlan { mix.gameVolume = Float(plan.gameVolume) }
    }
    func removeMusic() {
        stopPreview()
        mix.music = nil
        title = "Ingen musik valgt"
        seconds = 0
    }
    private var player: AVAudioPlayer?
    private var previewEnd: Task<Void, Never>?
    private var recorder: AVAudioRecorder?
    private var recordingRequest = UUID()
    deinit { for file in scratch { try? FileManager.default.removeItem(at: file) } }

    func choose(_ url: URL, title: String, voice: Bool = false) {
        guard !busy, !recording else { return }
        stopPreview(); busy = true; notice = nil
        Task {
            defer { busy = false }
            do {
                let target = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension(url.pathExtension)
                scratch.append(target)
                try await Task.detached {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    guard url.isFileURL, let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
                          size > 0, size <= 512_000_000 else { throw GamingClipError.invalidAudio }
                    try FileManager.default.copyItem(at: url, to: target)
                }.value
                try await accept(target, title: title, voice: voice)
            } catch { notice = error.localizedDescription }
        }
    }
    private func accept(_ file: URL, title: String, voice: Bool) async throws {
        let asset = AVURLAsset(url: file)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw GamingClipError.invalidAudio }
        let length = try await track.load(.timeRange).duration.seconds
        guard length.isFinite, length > 0 else { throw GamingClipError.invalidAudio }
        if voice { mix.voice = file; voiceTitle = title }
        else { musicID = UUID(); mix.music = file; seconds = length; mix.musicStart = 0; mix.musicLength = min(30, length); self.title = title }
    }
    func stopPreview() { previewEnd?.cancel(); player?.stop(); player = nil }
    func preview() {
        guard let file = mix.music else { return }
        stopPreview(); MusicPlayer.shared.pause()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            player = try AVAudioPlayer(contentsOf: file)
            player?.currentTime = mix.musicStart; player?.volume = mix.musicVolume
            guard player?.play() == true else { throw GamingClipError.invalidAudio }
            previewEnd = Task { do { try await Task.sleep(for: .seconds(mix.musicLength)); stopPreview() } catch {} }
        } catch { notice = error.localizedDescription }
    }
    func toggleRecording() {
        if recording { recorder?.stop(); return }
        guard !busy else { return }
        stopPreview(); MusicPlayer.shared.pause(); busy = true; notice = nil
        let request = UUID(); recordingRequest = request
        Task {
            defer { busy = false }
            let allowed = await AVAudioApplication.requestRecordPermission()
            guard recordingRequest == request else { return }
            guard allowed else { notice = "Tillad mikrofonen i Indstillinger for at optage speak."; return }
            do {
                try AVAudioSession.sharedInstance().setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
                try AVAudioSession.sharedInstance().setActive(true)
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("speak-\(UUID().uuidString).m4a")
                scratch.append(file)
                let audio = try AVAudioRecorder(url: file, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1])
                audio.delegate = self; recorder = audio
                guard audio.record(forDuration: 300) else { throw GamingClipError.invalidAudio }
                recording = true
            } catch { notice = error.localizedDescription; recorder = nil; try? AVAudioSession.sharedInstance().setCategory(.playback) }
        }
    }
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        let file = recorder.url
        Task { @MainActor in
            recording = false; self.recorder = nil; busy = true
            defer { busy = false }
            do {
                try AVAudioSession.sharedInstance().setCategory(.playback)
                guard flag else { throw GamingClipError.invalidAudio }
                try await accept(file, title: "Min speak", voice: true)
            } catch { notice = error.localizedDescription }
        }
    }
    func leave() { recordingRequest = UUID(); stopPreview(); if recording { recorder?.stop() } }
}

struct GamingSoundtrackView: View {
    @ObservedObject var audio: GamingSoundtrack
    @ObservedObject private var music = MusicLibrary.shared
    @Environment(\.scenePhase) private var phase
    @State private var showFiles = false
    @State private var importingVoice = false
    @State private var showSongs = false
    private var songs: [MusicTrack] { music.saved.downloads.filter { music.localURL($0) != nil } }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(audio.title).font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)]) {
                MusicPictureButton(title: "Mine sange", art: .vinyl, symbol: "music.note.list", height: 94) { showSongs = true }
                MusicPictureButton(title: "Lydfil", art: .headphones, symbol: "folder", height: 94) { importingVoice = false; showFiles = true }
            }
            if audio.mix.music != nil {
                Text("Start ved \(audio.mix.musicStart, specifier: "%.1f") sek.").font(.caption)
                Slider(value: $audio.mix.musicStart, in: 0...max(0.01, audio.seconds - 0.1))
                Text("Brug \(audio.mix.musicLength, specifier: "%.1f") sek.").font(.caption)
                Slider(value: $audio.mix.musicLength, in: 0.1...max(0.11, audio.seconds - audio.mix.musicStart))
                HStack {
                    Button("Hør uddrag", systemImage: "play.fill") { audio.preview() }
                    Button("Fjern musik", role: .destructive) { audio.removeMusic() }
                }
                Text("Musik · \(Int(audio.mix.musicVolume * 100)) %").font(.caption)
                Slider(value: $audio.mix.musicVolume, in: 0...1)
                Text("Fade ind/ud · \(audio.mix.fadeSeconds, specifier: "%.1f") sek.").font(.caption)
                Slider(value: $audio.mix.fadeSeconds, in: 0...5)
            }
            Text("Lyd i klippene · \(Int(audio.mix.gameVolume * 100)) %").font(.caption)
            Slider(value: $audio.mix.gameVolume, in: 0...1)
            Divider()
            Text(audio.voiceTitle).font(.subheadline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), spacing: 10)]) {
                MusicPictureButton(title: audio.recording ? "Stop speak" : "Optag speak", art: .mic, symbol: "mic", height: 94) {
                    audio.toggleRecording()
                }
                MusicPictureButton(title: "Speak fra fil", art: .radio, symbol: "folder", height: 94) {
                    importingVoice = true; showFiles = true
                }.disabled(audio.recording)
            }
            if audio.mix.voice != nil {
                Text("Ekstra speak · \(Int(audio.mix.voiceVolume * 100)) %").font(.caption)
                Slider(value: $audio.mix.voiceVolume, in: 0...1)
                Button("Fjern speak", role: .destructive) { audio.mix.voice = nil }
            }
            if audio.busy { ProgressView("Åbner lyd …") }
            if let notice = audio.notice { Text(notice).font(.caption).foregroundStyle(.secondary) }
            Text("Musik og speak starter ved 0 og gentages ikke. Indbygget tale følger klippets lydstyrke.").font(.caption).foregroundStyle(.secondary)
        }.disabled(audio.busy)
        .onChange(of: audio.mix.musicStart) { _, value in audio.mix.musicLength = min(audio.mix.musicLength, max(0.1, audio.seconds - value)); audio.stopPreview() }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.audio]) { result in
            do { let url = try result.get(); audio.choose(url, title: url.deletingPathExtension().lastPathComponent, voice: importingVoice) }
            catch { audio.notice = error.localizedDescription }
        }
        .sheet(isPresented: $showSongs) {
            NavigationStack {
                List {
                    if songs.isEmpty { Text("Hent eller lav en sang i Musik først. Du kan også vælge en lydfil.") }
                    ForEach(songs) { track in
                        Button(track.title) {
                            if let file = music.localURL(track) { audio.choose(file, title: track.title) }
                            showSongs = false
                        }
                    }
                }.musePageSurface().navigationTitle("Musik på din iPhone")
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Luk") { showSongs = false } } }
            }
        }
        .onChange(of: phase) { _, phase in if phase == .background { audio.leave() } }
        .onDisappear { audio.leave() }
    }
}
